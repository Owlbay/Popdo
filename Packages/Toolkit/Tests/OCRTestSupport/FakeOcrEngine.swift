import Contracts
import CoreGraphics
import OCRCommon
import Synchronization
import ToolkitTestSupport

/// 识别引擎替身：结果、失败、进度与何时做完都由测试决定。
public final class FakeOcrEngine: OcrEngine {
    public struct Call: Sendable, Equatable {
        public let width: Int, height: Int, region: CGRect?
        public init(width: Int, height: Int, region: CGRect?) { self.width = width; self.height = height; self.region = region }
    }
    private struct State { var result: Result<Recognition, OcrFailure>; var gate: Gate?; var steps: [(Int, Int)] = []; var calls: [Call] = []; var finished = 0 }
    private let state: Mutex<State>
    public let info: OcrEngineInfo

    public init(_ info: OcrEngineInfo = .init(id: .system, title: "系统", symbol: "display", isOnDevice: true, needsConfirmation: false, givesLines: true),
                _ result: Result<Recognition, OcrFailure> = .success(.of([]))) {
        self.info = info; state = Mutex(State(result: result))
    }
    /// 视觉模型那样的外接引擎：先确认再发，只给一整段文字。
    public static func external(_ title: String = "视觉模型", givesLines: Bool = false, _ result: Result<Recognition, OcrFailure> = .success(.of([]))) -> FakeOcrEngine {
        FakeOcrEngine(.init(id: OcrEngineID("ext.\(title)"), title: title, symbol: "cube", isOnDevice: false, needsConfirmation: true, givesLines: givesLines), result)
    }
    public var result: Result<Recognition, OcrFailure> { get { state.withLock { $0.result } } set { state.withLock { $0.result = newValue } } }
    /// 设了就停在识别中，直到打开或被取消。
    public var gate: Gate? { get { state.withLock { $0.gate } } set { state.withLock { $0.gate = newValue } } }
    /// 停下之前报告的进度。
    public var steps: [(Int, Int)] { get { state.withLock { $0.steps } } set { state.withLock { $0.steps = newValue } } }
    public var calls: [Call] { state.withLock { $0.calls } }
    /// 返回或抛出过几次。
    public var finished: Int { state.withLock { $0.finished } }

    public func recognize(_ image: ImageRef, region: CGRect?, following version: ContentVersion,
                          progress: @escaping @Sendable (Int, Int) -> Void) async throws(OcrFailure) -> Recognition {
        let (gate, steps) = state.withLock { state in
            state.calls.append(Call(width: image.width, height: image.height, region: region))
            return (state.gate, state.steps)
        }
        defer { state.withLock { $0.finished += 1 } }
        for step in steps { progress(step.0, step.1) }
        // 停在闸上时照样响应取消，与正式引擎一致。
        if let gate {
            let (opened, open) = AsyncStream<Void>.makeStream()
            Task { await gate.wait(); open.yield() }
            for await _ in opened { break }
        }
        if Task.isCancelled { throw .cancelled }
        return try result.get()
    }
}

extension Recognition {
    /// 一行一个，从上往下排好位置。
    public static func of(_ texts: [String], confidence: Double? = 1, order: Order = .certain, hasFrames: Bool = true) -> Recognition {
        Recognition(lines: texts.enumerated().map { index, text in
            OcrLine(id: index, text, confidence: confidence, frame: hasFrames ? CGRect(x: 10, y: 10 + index * 20, width: 100, height: 14) : nil)
        }, order: order, engine: .system, engineVersion: "fake", isOnDevice: true)
    }
}

/// 外接引擎来源的替身。
@MainActor public final class FakeEngineSource: OcrEngineSource {
    public var engines: [any OcrEngine] { didSet { changes.send() } }
    public var preferred: OcrEngineID?
    public let changes = ChangeSignal()
    public init(_ engines: [any OcrEngine], preferred: OcrEngineID? = nil) { self.engines = engines; self.preferred = preferred }
}

/// 记得住文字的剪贴板替身，不碰系统剪贴板。
@MainActor public final class TextClipboard: Clipboard {
    /// 写过的文字，依次。
    public private(set) var texts: [String] = []
    /// 写过的不是文字的内容。
    public private(set) var others: [Content.Kind] = []
    /// 剪贴板里现有的图片。
    public var image: CGImage?
    public var error: ActionError?
    /// 设了就停在写入之前；取消后不写，与正式实现一致。
    public var gate: Gate?
    public var owner: Owner?
    public init() {}
    public func write(_ content: Content) async throws(ActionError) {
        await gate?.wait()
        if Task.isCancelled { throw .cancelled }
        if let error { throw error }
        if case .text(let text) = content { texts.append(text) } else { others.append(content.kind) }
    }
    public func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content {
        guard kinds.contains(.image), let image, let owner else { throw .failed(.clipboard, "剪贴板里没有可用内容") }
        return .image(try ImageRef(copying: image, scale: 1, owner: owner))
    }
}

/// 交接替身：给出哪些动作、对方怎么答，都由测试定。
@MainActor public final class FakeHandoff: ActionHandoff {
    public struct Call { public let action: ActionID, entry: EntryID, lines: [TextLine], version: ContentVersion? }
    public let changes = ChangeSignal()
    public var offers: [ActionDescriptor] { didSet { changes.send() } }
    public private(set) var calls: [Call] = []
    public var error: ActionError?
    /// 设了就停在对方做事的时候；调用方被取消立即放行，与正式实现一致。
    public var gate: Gate?
    public init(_ offers: [ActionDescriptor] = []) { self.offers = offers }
    /// 翻译组的那个动作，与也收识别行的「钉住」。
    public static let translate = ActionDescriptor(id: "translate.text", title: "翻译", accepts: [.lines], entries: [.resultPanel], placement: .init(.primary, 60))
    public static let pin = ActionDescriptor(id: "capture.pin.create", title: "钉住", accepts: [.lines], entries: [.resultPanel], placement: .init(.primary, 10))
    public func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] {
        offers.filter { $0.entries.contains(entry) && $0.accepts.contains(kind) }
    }
    public func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        if case .lines(let lines) = input { calls.append(Call(action: action, entry: entry, lines: lines, version: version)) }
        if let gate {
            let (opened, open) = AsyncStream<Void>.makeStream()
            Task { await gate.wait(); open.yield() }
            for await _ in opened { break }
            if Task.isCancelled { throw .cancelled }
        }
        if let error { throw error }
        return .empty
    }
}
