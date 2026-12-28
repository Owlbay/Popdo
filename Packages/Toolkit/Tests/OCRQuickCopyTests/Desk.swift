import AppKit
import Contracts
import OCRCommon
import OCRTestSupport
@testable import OCRQuickCopy
import PluginRuntime
import Selection
import ToolkitTestSupport

/// 代替 OCR 组件：识别结果由替身引擎给，校对只记下来。
@MainActor final class Reader: Component, OcrDesk {
    nonisolated static let manifest = ComponentManifest(id: OcrID.component, title: "OCR", enabledByDefault: true, actions: [
        ActionDescriptor(id: OcrID.quickCopy, title: "框选取字并复制", requires: [Capability.selection.id, Capability.clipboard.id, Capability.ocrQuickCopy.id],
                         permissions: [.screenCapture], onRepeat: .reveal),
    ], optional: QuickCopy.needs, permissions: [.screenCapture: "框选 OCR 时才读取屏幕"])
    static var engine = FakeOcrEngine()
    let owner: Owner, engine = Reader.engine, quick: any QuickCopying
    /// 转去校对的：来源与带过去的结果。
    private(set) var reviews: [(origin: OcrOrigin, result: Recognition?)] = []
    init(context: ComponentContext) throws(ActionError) { owner = context.owner; quick = try context.service(.ocrQuickCopy) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await quick.run(call, desk: self) }
    func control(_ control: SessionControl, session: InvocationID) { if control == .reveal { quick.reveal() } }
    func shutdown() async throws(ActionError) { await quick.stop() }

    func recognizeOnDevice(_ image: ImageRef, progress: @escaping (Int, Int) -> Void) async throws(ActionError) -> Recognition {
        let report: @MainActor @Sendable (Int, Int) -> Void = { progress($0, $1) }
        let result = try await owner.run("OCR", work: { [engine] in
            do throws(OcrFailure) {
                return Result<Recognition, OcrFailure>.success(try await engine.recognize(image, region: nil, following: ContentSource().current) { done, total in Task { @MainActor in report(done, total) } })
            } catch { return .failure(error) }
        }, commit: { $0 })
        switch result {
        case .success(let found): return found
        case .failure(.cancelled): throw .cancelled
        case .failure: throw .failed(.internalError, "识别失败")
        }
    }
    func openReview(_ image: ImageRef, origin: OcrOrigin, result: Recognition?) throws(ActionError) {
        image.release()
        reviews.append((origin, result))
    }
}

/// 只装了取字要用的几样：没有截图、没有剪贴板历史，也没有登记外接服务。
@MainActor struct Desk {
    let bench: Bench, engine: FakeOcrEngine, clipboard = TextClipboard(), selection: FakeSelection, fakes: HostFakes
    init(_ result: Recognition = .of(["Permission denied (publickey)"]), without missing: Set<CapabilityID> = []) {
        engine = FakeOcrEngine(); engine.result = .success(result)
        Reader.engine = engine
        bench = Bench([PluginManifest(id: "ocr", title: "OCR", components: [Reader.manifest])], types: [Reader.self], grace: .seconds(3))
        fakes = bench.addHostServices(without: missing)
        selection = bench.addSelection()
        bench.capabilities.register(.clipboard) { [clipboard] in clipboard.owner = $0; return clipboard }
        // 假的那块屏排在主屏右边。
        bench.capabilities.register(.ocrQuickCopy) { [unowned capabilities = bench.capabilities] owner in
            QuickCopy(context: capabilities.context(for: owner, manifest: Reader.manifest)) { _ in CGRect(x: 1000, y: 50, width: 100, height: 50) }
        }
    }
    var reader: Reader? { bench.instance(Reader.self) }
    var reviews: [(origin: OcrOrigin, result: Recognition?)] { reader?.reviews ?? [] }
    var notice: Notice? { fakes.notices.visible.last }
    var held: [String] { bench.ledger.entries(of: OcrID.component).map(\.label) }
    static func region(_ rect: CGRect) -> ScreenTarget { .region(rect, on: FakeSelection.display) }

    func start() async throws -> Task<Result<Content, ActionError>, Never> {
        let begun = selection.begun, task = try bench.router.start(Invocation(action: OcrID.quickCopy, source: .menu))
        _ = await eventually { selection.begun > begun && selection.isOpen }
        return task
    }
    /// 拖一块，松手。
    func drag(_ target: ScreenTarget = FakeSelection.region) { selection.select(target); selection.confirm() }
    /// 从头走到尾。
    @discardableResult func pick() async throws -> Result<Content, ActionError> {
        let task = try await start()
        drag()
        return await task.value
    }
    /// 停在识别中。
    func pause() async throws -> (Task<Result<Content, ActionError>, Never>, Gate) {
        let gate = Gate()
        engine.gate = gate
        let task = try await start()
        drag()
        _ = await eventually { gate.arrivals > 0 }
        return (task, gate)
    }
    /// 选区上那一条的文字。
    var strip: [String] { selection.toolbar.map { Self.all($0).compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty } } ?? [] }
    var views: [NSView] { selection.toolbar.map(Self.all) ?? [] }
    func pressCross() { selection.toolbar.map(Self.all)?.lazy.compactMap { $0 as? NSButton }.first?.performClick(nil) }
    private static func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
}

/// 照用替身选区，只多数一数「正在拖动」被看了几次。
@MainActor final class Hand: SelectionService, SelectionSession {
    let real: FakeSelection
    private(set) var looks = 0
    init(_ real: FakeSelection) { self.real = real }
    var isDragging: Bool { looks += 1; return real.isDragging }
    func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession { _ = try await real.begin(options); return self }
    var target: ScreenTarget? { real.target }
    var version: ContentVersion { real.version }
    var changes: ChangeSignal { real.changes }
    var accessory: ActionID? { real.accessory }
    var isAside: Bool { real.isAside }
    func dismissAccessory() { real.dismissAccessory() }
    func attach(_ toolbar: NSView) { real.attach(toolbar) }
    func confirmed() async throws(ActionError) -> ScreenTarget { try await real.confirmed() }
    func confirm() { real.confirm() }
    func image() async throws(ActionError) -> ImageRef { try await real.image() }
    func stepAside() -> @MainActor () -> Void { real.stepAside() }
    func notify(_ text: String) -> Bool { real.notify(text) }
    func close() { real.close() }
}
