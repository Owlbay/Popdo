import Contracts
import ToolkitTestSupport

/// OCR 与贴图替身的剧本：读出什么、何时读完、收到了什么。
@MainActor public final class ReaderScript {
    public var result: Result<[TextLine], ActionError> = .success([TextLine("one", confidence: 1), TextLine("two", confidence: 1)])
    /// 不放行就一直停在识别里。
    public var gate: Gate?
    public private(set) var reads = 0
    public fileprivate(set) var reviewed: [[TextLine]] = [], pinned: [[TextLine]] = []
    /// 校对、钉住失败的原因。
    public var handError: ActionError?
    public init() {}
    fileprivate func read() async throws(ActionError) -> [TextLine] {
        reads += 1
        let result = result
        await gate?.wait()
        return try result.get()
    }
}
extension Capability where Service == ReaderScript { fileprivate static var reader: Self { Self("test.reader") } }

/// OCR 替身：无界面的识别叫什么不重要，校对窗口按编号认。
public final class FakeReader: Component {
    public nonisolated static let manifest = ComponentManifest(id: "ocr.text", title: "OCR", enabledByDefault: true, actions: [
        ActionDescriptor(id: "test.read", title: "识别文字", accepts: [.image], produces: [.lines], followsSource: true, entries: [.pipeline]),
        ActionDescriptor(id: "ocr.text.review", title: "校对", accepts: [.lines], followsSource: true, entries: [.resultPanel]),
    ], optional: ["test.reader"], provides: ["ocr.text"])
    private let script: ReaderScript
    public init(context: ComponentContext) throws(ActionError) { script = try context.service(.reader) }
    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.input {
        case .image(let image):
            defer { image.release() }
            return .lines(try await script.read())
        case .lines(let lines):
            if let error = script.handError { throw error }
            script.reviewed.append(lines)
            return .empty
        default: throw .notAccepted
        }
    }
    public func shutdown() async throws(ActionError) {}
}
public final class FakePin: Component {
    public nonisolated static let manifest = ComponentManifest(id: "capture.pin", title: "贴图", enabledByDefault: true, actions: [
        ActionDescriptor(id: "capture.pin.pin", title: "钉住", accepts: [.lines], entries: [.resultPanel]),
    ], optional: ["test.reader"])
    private let script: ReaderScript
    public init(context: ComponentContext) throws(ActionError) { script = try context.service(.reader) }
    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard case .lines(let lines) = call.input else { throw .notAccepted }
        if let error = script.handError { throw error }
        script.pinned.append(lines)
        return .empty
    }
    public func shutdown() async throws(ActionError) {}
}
extension TranslateBench {
    /// 换上正式的交接，OCR 与贴图照剧本来。这两个组件要在建台子时一起装上。
    public func addReader() -> ReaderScript {
        let script = ReaderScript()
        bench.capabilities.register(.reader) { _ in script }
        bench.capabilities.register(.handoff) { [unowned router = bench.router] in router.handoff(for: $0) }
        return script
    }
}
