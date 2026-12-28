import AppKit
import Contracts
import ExternalRequests
import OCRCommon
import OCRQuickCopy
import OCRTestSupport
@testable import OCRVision
import PluginRuntime
import Selection
import Testing
import ToolkitTestSupport

/// 真的 OCR 组件与真的框选取字拼在一起，只把窗口换成不显示的；给了替身引擎时才换掉系统识别。
@MainActor final class WholeOcr: Component {
    nonisolated static var manifest: ComponentManifest { OcrComponent.manifest }
    static var engine: FakeOcrEngine?
    let real: OcrComponent
    init(context: ComponentContext) throws(ActionError) {
        real = if let engine = Self.engine { try OcrComponent(context: context, system: engine) } else { try OcrComponent(context: context) }
        real.present = { model, _, onClose in Unshown(model, onClose) }
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await real.perform(call) }
    func control(_ control: SessionControl, session: InvocationID) { real.control(control, session: session) }
    var activities: [Activity] { real.activities }
    func shutdown() async throws(ActionError) { try await real.shutdown() }
}
@MainActor final class Unshown: ReviewPresenting {
    let model: ReviewModel, onClose: () -> Void
    init(_ model: ReviewModel, _ onClose: @escaping () -> Void) { self.model = model; self.onClose = onClose }
    func show() {}
    func close() {}
}
/// 一松手就选中整张给定的图。
@MainActor final class PictureSelection: SelectionService, SelectionSession {
    let picture: CGImage, changes = ChangeSignal()
    var owner: Owner?
    private(set) var isOpen = false
    private var isTaken = false, wake: CheckedContinuation<Void, Never>?
    init(_ picture: CGImage) { self.picture = picture }
    var target: ScreenTarget? { isOpen ? .region(CGRect(x: 0, y: 0, width: picture.width, height: picture.height), on: FakeSelection.display) : nil }
    func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession { isOpen = true; isTaken = false; return self }
    private let source = ContentSource()
    var version: ContentVersion { source.current }
    var accessory: ActionID? { nil }
    var isAside: Bool { false }
    func attach(_ toolbar: NSView) {}
    func dismissAccessory() {}
    func confirmed() async throws(ActionError) -> ScreenTarget {
        if isOpen, !isTaken { isTaken = true; return target! }
        await withTaskCancellationHandler { await withCheckedContinuation { if Task.isCancelled || !isOpen { $0.resume() } else { wake = $0 } } } onCancel: { Task { @MainActor in self.stopWaiting() } }
        throw .cancelled
    }
    private func stopWaiting() { wake?.resume(); wake = nil }
    func confirm() {}
    func image() async throws(ActionError) -> ImageRef { try ImageRef(copying: picture, scale: 2, owner: owner!) }
    func stepAside() -> @MainActor () -> Void { {} }
    func notify(_ text: String) -> Bool { false }
    func close() { isOpen = false; stopWaiting() }
}

/// 装上的只有 OCR 这一个组件：没有截图、没有剪贴板历史。外接服务配好了，还设成了首选，一次都不该用到。
@MainActor @Suite(.serialized) struct 框选取字全程 {
    private let cloud = FakeOcrEngine.external(), transport = FakeTransport(), reviewer = FakeReviewer(), clipboard = TextClipboard(), bench: Bench, fakes: HostFakes

    init() {
        bench = Bench([PluginManifest(id: "ocr", title: "OCR", components: [WholeOcr.manifest])], types: [WholeOcr.self], grace: .seconds(3))
        fakes = bench.addHostServices()
        _ = bench.addWorkload()
        bench.addExternal(FakeServices(), transport: transport, reviewer: reviewer)
        let source = FakeEngineSource([cloud], preferred: cloud.info.id)
        bench.capabilities.register(.ocrEngines) { _ in source }
        bench.capabilities.register(.clipboard) { [clipboard] in clipboard.owner = $0; return clipboard }
        bench.capabilities.register(.ocrQuickCopy) { [unowned capabilities = bench.capabilities] owner in
            QuickCopy(context: capabilities.context(for: owner, manifest: ComponentManifest(id: owner.component, title: "", enabledByDefault: true, actions: [], optional: QuickCopy.needs)))
        }
    }
    private var ocr: OcrComponent? { bench.instance(WholeOcr.self)?.real }
    private var isOffline: Bool { cloud.calls.isEmpty && transport.requests.isEmpty && reviewer.asked.isEmpty }
    private func select(_ picture: CGImage) {
        let selection = PictureSelection(picture)
        bench.capabilities.register(.selection) { selection.owner = $0; return selection }
    }

    @Test(.timeLimit(.minutes(2))) func 系统识别认清的单栏_复制一次_不外发() async throws {
        WholeOcr.engine = nil
        select(TextPicture.page(["Login failed", "Permission denied"]))
        try await bench.run(OcrID.quickCopy, from: .hotkey)
        #expect(clipboard.texts == ["Login failed\nPermission denied"] && fakes.notices.visible.map(\.title) == ["已复制"] && fakes.notices.visible.first?.detail == "2 行")
        #expect(isOffline && ocr?.windows.isEmpty == true && bench.ledger.entries().isEmpty && bench.failures.isEmpty)
    }
    /// 混排行的评分到不了直接复制的门槛，总是先校对。
    @Test(.timeLimit(.minutes(2))) func 系统识别中英混排_先校对_只复制勾的那行() async throws {
        WholeOcr.engine = nil
        let texts = ["登录失败：Login failed，请重试 3 次", "请把 Permission denied 发给管理员"]
        select(TextPicture.draw(width: 1200, height: 160, texts.enumerated().map { .init($1, x: 24, y: 20 + CGFloat($0) * 60) }, font: TextPicture.system(30)))
        try await bench.run(OcrID.quickCopy, from: .hotkey)
        let model = try #require(ocr?.windows.first?.model)
        #expect(clipboard.texts.isEmpty && model.phase == .ready && model.rows.count == 2)
        #expect(["登录失败", "Login failed"].allSatisfy(model.rows[0].text.contains) && ["Permission denied", "管理员"].allSatisfy(model.rows[1].text.contains), "\(model.rows.map(\.text))")
        model.setText(texts[1], of: 1)
        model.toggle(1)
        model.copy()
        #expect(await eventually { clipboard.texts == [texts[1]] } && isOffline)
        try await bench.runtime.disable([OcrID.component])
        #expect(bench.ledger.entries().isEmpty && bench.failures.isEmpty)
    }
    @Test(.timeLimit(.minutes(2))) func 系统识别认不出字_剪贴板不动() async throws {
        WholeOcr.engine = nil
        select(TestImage.make(width: 400, height: 200))
        try await bench.run(OcrID.quickCopy)
        #expect(clipboard.texts.isEmpty && fakes.notices.visible.map(\.title) == ["没有文字"] && isOffline && bench.ledger.entries().isEmpty)
    }
    @Test(.timeLimit(.minutes(2))) func 系统识别看出两栏_先校对() async throws {
        WholeOcr.engine = nil
        let lines = (0..<6).flatMap { row in [40.0, 900].map { TextPicture.Line("Same words here", x: $0, y: 40 + CGFloat(row) * 60) } }
        select(TextPicture.draw(width: 1400, height: 440, lines, font: TextPicture.mono(28)))
        try await bench.run(OcrID.quickCopy)
        #expect(clipboard.texts.isEmpty && ocr?.windows.first?.model.rows.count == 12 && isOffline)
    }
    @Test func 不可信_带着结果去校对_改好再复制() async throws {
        let engine = FakeOcrEngine()
        engine.result = .success(.of(["Perrnission denied", "retry"], confidence: 0.5))
        WholeOcr.engine = engine
        select(TestImage.make())
        try await bench.run(OcrID.quickCopy)
        let model = try #require(ocr?.windows.first?.model)
        #expect(clipboard.texts.isEmpty && fakes.notices.shown.isEmpty && model.origin == .screenshot && model.phase == .ready)
        #expect(model.rows.map(\.text) == ["Perrnission denied", "retry"] && engine.calls.count == 1)
        // 首选是外接的，但这份是本机认的：照系统逐行显示。
        #expect(model.engine.info.id == .system && model.engine.info.givesLines)
        model.setText("Permission denied", of: 0)
        model.toggle(0)
        model.copy()
        #expect(await eventually { clipboard.texts == ["Permission denied"] } && isOffline)
        try await bench.runtime.disable([OcrID.component])
        #expect(bench.ledger.entries().isEmpty)
    }
    @Test(.timeLimit(.minutes(2))) func 框到二维码_直接复制内容() async throws {
        WholeOcr.engine = nil
        let context = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        context.interpolationQuality = .none
        context.draw(try #require(TextPicture.code("https://example.com/a?b=1")), in: CGRect(x: 60, y: 60, width: 280, height: 280))
        select(try #require(context.makeImage()))
        try await bench.run(OcrID.quickCopy)
        #expect(clipboard.texts == ["https://example.com/a?b=1"] && isOffline && ocr?.windows.isEmpty == true)
    }

    // MARK: 公式

    private func formula(_ latex: String, _ confidence: Double) -> FakeOcrEngine {
        let engine = FakeOcrEngine(.init(id: .init("formula"), title: "公式", symbol: "function", isOnDevice: true, needsConfirmation: false, givesLines: true), .success(.of([latex], confidence: confidence)))
        bench.capabilities.register(.ocrFormula) { _ in engine }
        return engine
    }
    @Test func 公式认得准_复制LaTeX_只用公式引擎() async throws {
        let system = FakeOcrEngine(), engine = formula(#"\frac{a}{b}"#, 0.97)
        WholeOcr.engine = system
        select(TestImage.make())
        try await bench.run(OcrID.formula, from: .hotkey)
        #expect(clipboard.texts == [#"\frac{a}{b}"#] && engine.calls.count == 1 && system.calls.isEmpty && isOffline)
        #expect(fakes.notices.visible.map(\.title) == ["已复制"] && fakes.notices.visible.first?.detail == #"\frac{a}{b}"# && bench.ledger.entries().isEmpty)
    }
    @Test func 公式拿不准_带着原图去校对_不动剪贴板() async throws {
        let engine = formula("x^{2}", 0.4)
        WholeOcr.engine = FakeOcrEngine()
        select(TestImage.make())
        try await bench.run(OcrID.formula)
        let model = try #require(ocr?.windows.first?.model)
        #expect(clipboard.texts.isEmpty && model.rows.map(\.text) == ["x^{2}"] && model.hasPicture && engine.calls.count == 1)
        try await bench.runtime.disable([OcrID.component])
        #expect(bench.ledger.entries().isEmpty)
    }
    @Test func 没有公式引擎_那个动作用不了_取字照常() {
        select(TestImage.make())
        #expect(bench.router.availability(of: OcrID.formula, kind: nil, from: .menu) != nil && bench.router.availability(of: OcrID.quickCopy, kind: nil, from: .menu) == nil)
    }

    @Test func 取字框选时触发截图识字_不另开选区也不报忙() async throws {
        WholeOcr.engine = FakeOcrEngine()
        let selection = bench.addSelection(), task = try bench.router.start(Invocation(action: OcrID.quickCopy, source: .hotkey))
        #expect(await eventually { selection.isOpen })
        #expect(try await bench.router.start(Invocation(action: OcrID.region, source: .hotkey)).value == .failure(.cancelled))
        #expect(selection.begun == 1 && selection.isOpen)
        selection.pressEscape()
        #expect(await task.value == .failure(.cancelled))
        #expect(clipboard.texts.isEmpty && isOffline && bench.ledger.entries().isEmpty)
    }
}
