import Contracts
import OCRCommon
import OCRTestSupport
@testable import OCRVision
import Selection
import ToolkitTestSupport

/// OCR 组件本身，只把系统识别换成替身、把窗口换成只记录的替身。
@MainActor final class OcrStandIn: Component {
    nonisolated static var manifest: ComponentManifest { OcrComponent.manifest }
    static var engine = FakeOcrEngine()
    let real: OcrComponent
    private(set) var windows: [FakeWindow] = []
    init(context: ComponentContext) throws(ActionError) {
        real = try OcrComponent(context: context, system: Self.engine)
        real.present = { [weak self] model, cascade, onClose in
            let window = FakeWindow(model: model, cascade: cascade, onClose: onClose)
            self?.windows.append(window)
            return window
        }
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await real.perform(call) }
    var activities: [Activity] { real.activities }
    func shutdown() async throws(ActionError) { try await real.shutdown() }
}
@MainActor final class FakeWindow: ReviewPresenting {
    let model: ReviewModel, cascade: Int, onClose: () -> Void
    private(set) var shows = 0, isClosed = false
    init(model: ReviewModel, cascade: Int, onClose: @escaping () -> Void) { self.model = model; self.cascade = cascade; self.onClose = onClose }
    func show() { shows += 1 }
    func close() { isClosed = true }
    /// 用户按了关闭。
    func pressClose() { isClosed = true; onClose() }
}

/// 一套装好的 OCR：真的路由、运行时与调度，其余都是替身。
@MainActor struct Desk {
    let bench: Bench, engine: FakeOcrEngine, clipboard = TextClipboard(), handoff: FakeHandoff, fakes: HostFakes
    let selection: FakeSelection?
    /// - Parameter hasSelection: 假即没有截图那一套，也没有剪贴板历史。
    /// - Parameter system: 系统引擎的替身。出图时用正式引擎的名字。
    init(_ result: Recognition = .of(["one", "two", "three"]), offers: [ActionDescriptor] = [], source: FakeEngineSource? = nil, hasSelection: Bool = true, system: FakeOcrEngine = FakeOcrEngine()) {
        engine = system; engine.result = .success(result)
        OcrStandIn.engine = engine
        // 别的套件同时在主线程上建窗口，默认的 200 毫秒机器忙时不够停用收场。
        bench = Bench([PluginManifest(id: "ocr", title: "ocr", components: [OcrStandIn.manifest])], types: [OcrStandIn.self], grace: .seconds(3))
        fakes = bench.addHostServices()
        _ = bench.addWorkload()
        selection = hasSelection ? bench.addSelection() : nil
        handoff = FakeHandoff(offers)
        bench.capabilities.register(.clipboard) { [clipboard] in clipboard.owner = $0; return clipboard }
        bench.capabilities.register(.handoff) { [handoff] _ in handoff }
        if let source { bench.capabilities.register(.ocrEngines) { _ in source } }
    }
    var stand: OcrStandIn? { bench.instance(OcrStandIn.self) }
    var windows: [FakeWindow] { stand?.windows ?? [] }
    var model: ReviewModel { windows.last!.model }
    var held: [String] { bench.ledger.entries(of: "ocr.text").map(\.label) }

    func image(width: Int = 200, height: Int = 100) throws -> ImageRef { try ImageRef(copying: TestImage.make(width: width, height: height), scale: 1, owner: bench.ledger.host) }
    /// 从贴图菜单交来一张图，等到窗口打开。
    @discardableResult func open(from entry: EntryID = .pinMenu, version: ContentVersion? = nil) async throws -> ReviewModel {
        let given = try image()
        defer { given.release() }
        try await bench.run(OcrID.recognize, from: entry, input: .image(given), version: version)
        return model
    }
    /// 打开并等到认完。
    @discardableResult func review(version: ContentVersion? = nil) async throws -> ReviewModel {
        let model = try await open(version: version)
        _ = await eventually { model.phase == .ready }
        return model
    }
}
