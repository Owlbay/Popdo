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
    private(set) var isOpen = false, begun = 0
    private var isTaken = false, wake: CheckedContinuation<Void, Never>?
    init(_ picture: CGImage) { self.picture = picture }
    var target: ScreenTarget? { isOpen ? .region(CGRect(x: 0, y: 0, width: picture.width, height: picture.height), on: FakeSelection.display) : nil }
    func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession { begun += 1; isOpen = true; isTaken = false; return self }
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

/// 公式模型的替身：在不在、好不好、下载成不成都由测试决定。
@MainActor private final class FakeFormula: FormulaReading {
    let fake: FakeOcrEngine, changes = ChangeSignal(), downloadSize = 29_873_560
    var model: FormulaModelState { didSet { changes.send() } }
    var isGood = true, failure: FormulaModelFailure?
    /// 设了就停在下载中，直到打开或被取消。
    var gate: Gate?
    private(set) var checks = 0, downloads = 0, finished = 0
    var engine: any OcrEngine { fake }
    init(_ engine: FakeOcrEngine, _ model: FormulaModelState) { fake = engine; self.model = model }
    func check() async -> Bool {
        checks += 1
        if !isGood { model = .missing }
        return isGood
    }
    func download() async throws(FormulaModelFailure) {
        downloads += 1
        model = .downloading(percent: 0)
        defer { finished += 1 }
        if let gate {
            let (opened, open) = AsyncStream<Void>.makeStream()
            Task { await gate.wait(); open.yield() }
            for await _ in opened { break }
        }
        if let failure = Task.isCancelled ? .cancelled : failure { model = .missing; throw failure }
        model = .ready
    }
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
    @discardableResult private func select(_ picture: CGImage) -> PictureSelection {
        let selection = PictureSelection(picture)
        bench.capabilities.register(.selection) { selection.owner = $0; return selection }
        return selection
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

    private func formula(_ latex: String = "x", _ confidence: Double = 0.97, model: FormulaModelState = .ready) -> FakeFormula {
        let formula = FakeFormula(FakeOcrEngine(.init(id: .init("formula"), title: "公式", symbol: "function", isOnDevice: true, needsConfirmation: false, givesLines: true), .success(.of([latex], confidence: confidence))), model)
        bench.capabilities.register(.ocrFormula) { _ in formula }
        return formula
    }
    private func agree() { fakes.prompts.answer = { _ in Answer(button: "download") } }
    private var activities: [Activity] { bench.router.activities.map(\.activity) }
    /// 停用之后什么也不剩。
    private func close() async throws {
        try await bench.runtime.disable([OcrID.component])
        #expect(bench.ledger.entries().isEmpty && activities.isEmpty && fakes.notices.visible.isEmpty, "\(bench.ledger.entries().map(\.label))")
    }

    @Test func 公式认得准_复制LaTeX_只用公式引擎_不问也不下载() async throws {
        let system = FakeOcrEngine(), formula = formula(#"\frac{a}{b}"#)
        WholeOcr.engine = system
        select(TestImage.make())
        try await bench.run(OcrID.formula, from: .hotkey)
        #expect(clipboard.texts == [#"\frac{a}{b}"#] && formula.fake.calls.count == 1 && system.calls.isEmpty && isOffline)
        #expect(fakes.notices.visible.map(\.title) == ["已复制"] && fakes.notices.visible.first?.detail == #"\frac{a}{b}"# && bench.ledger.entries().isEmpty)
        // 只在启用后的第一次核对。
        try await bench.run(OcrID.formula, from: .hotkey)
        #expect(clipboard.texts.count == 2 && formula.checks == 1 && formula.downloads == 0 && fakes.prompts.asked.isEmpty)
        try await close()
        try bench.runtime.enable([OcrID.component])
        try await bench.run(OcrID.formula, from: .hotkey)
        #expect(formula.checks == 2)
    }
    @Test func 公式拿不准_带着原图去校对_不动剪贴板() async throws {
        let formula = formula("x^{2}", 0.4)
        WholeOcr.engine = FakeOcrEngine()
        select(TestImage.make())
        try await bench.run(OcrID.formula)
        let model = try #require(ocr?.windows.first?.model)
        #expect(clipboard.texts.isEmpty && model.rows.map(\.text) == ["x^{2}"] && model.hasPicture && formula.fake.calls.count == 1)
        try await close()
    }
    @Test func 没有模型时先问_取消就什么也不做() async throws {
        let formula = formula(model: .missing), selection = select(TestImage.make())
        await #expect(throws: ActionError.cancelled) { try await bench.run(OcrID.formula) }
        let question = try #require(fakes.prompts.asked.first)
        #expect(question.title == "下载公式模型？" && question.detail == "29.9 MB，来自 GitHub，只需下载一次。框选的图片只在本机识别，不会上传。")
        #expect(question.buttons.map(\.title) == ["取消", "下载"] && question.buttons.map(\.role) == [.cancel, .primary])
        #expect(formula.downloads == 0 && selection.begun == 0 && clipboard.texts.isEmpty && fakes.notices.shown.isEmpty && bench.failures.isEmpty)
        try await close()
    }
    @Test func 同意后下载_好了不自动框_点提示才框() async throws {
        let formula = formula(model: .missing), selection = select(TestImage.make()), gate = Gate()
        WholeOcr.engine = FakeOcrEngine()
        formula.gate = gate
        agree()
        try await bench.run(OcrID.formula)   // 不等下载完
        #expect(fakes.notices.visible.map(\.title) == ["正在下载公式模型"] && fakes.notices.visible.first?.stays == false)
        #expect(await eventually { gate.arrivals == 1 })
        gate.open()
        #expect(await eventually { fakes.notices.visible.map(\.title) == ["公式模型已下载"] })
        #expect(selection.begun == 0 && clipboard.texts.isEmpty && activities.isEmpty && bench.ledger.entries().isEmpty)
        #expect(fakes.notices.press("框选公式"))
        #expect(await eventually { clipboard.texts == ["x"] })
        #expect(selection.begun == 1 && fakes.prompts.asked.count == 1 && formula.downloads == 1)
        try await close()
    }
    @Test func 下载中再点只有一次下载_看得到进度_能取消_取字照常() async throws {
        let formula = formula(model: .missing), selection = select(TestImage.make()), system = FakeOcrEngine()
        system.result = .success(.of(["字"]))
        WholeOcr.engine = system
        formula.gate = Gate()
        agree()
        try await bench.run(OcrID.formula)
        #expect(await eventually { formula.downloads == 1 })
        formula.model = .downloading(percent: 42)
        try await bench.run(OcrID.formula, from: .hotkey)
        #expect(fakes.notices.visible.map(\.title) == ["正在下载公式模型"] && fakes.notices.visible.first?.detail == "42%")
        #expect(formula.downloads == 1 && fakes.prompts.asked.count == 1 && selection.begun == 0)
        #expect(activities == [Activity(id: "formula", title: "下载公式模型", symbol: "arrow.down.circle", detail: "42%", fraction: 0.42, state: .running, control: OcrID.stopFormula)])
        try await bench.run(OcrID.quickCopy)
        #expect(clipboard.texts == ["字"] && formula.model == .downloading(percent: 42))

        try await bench.run(OcrID.stopFormula, from: .settings)
        #expect(await eventually { activities.isEmpty })
        #expect(formula.model == .missing && bench.ledger.entries().isEmpty && fakes.notices.visible.map(\.title) == ["已复制"])   // 取消的不再提示
        try await close()
    }
    @Test func 下载中关闭OCR_等它停下才算关好() async throws {
        let formula = formula(model: .missing)
        select(TestImage.make())
        formula.gate = Gate()
        agree()
        try await bench.run(OcrID.formula)
        #expect(await eventually { formula.downloads == 1 })
        #expect(!bench.ledger.entries().isEmpty)
        try await close()
        #expect(formula.model == .missing && formula.finished == 1 && fakes.notices.shown.map(\.title) == ["正在下载公式模型"])
    }
    @Test(arguments: [(FormulaModelFailure.offline, "没有网络"), (.noSpace("磁盘空间不足"), "磁盘空间不足"), (.rejected, "下载的文件没有通过核对，已删除"), (.unavailable, "现在下载不了，稍后再试")])
    func 下载不成写明原因_再试一次不再问(failure: FormulaModelFailure, reason: String) async throws {
        let formula = formula(model: .missing), selection = select(TestImage.make())
        formula.failure = failure
        agree()
        try await bench.run(OcrID.formula)
        #expect(await eventually { fakes.notices.visible.map(\.title) == ["公式模型没有下载"] })
        #expect(fakes.notices.visible.first?.detail == reason && fakes.notices.visible.first?.isOneLine == false && activities.isEmpty)
        formula.failure = nil
        #expect(fakes.notices.press("再试一次"))
        #expect(await eventually { fakes.notices.visible.map(\.title) == ["公式模型已下载"] })
        #expect(formula.downloads == 2 && fakes.prompts.asked.count == 1 && selection.begun == 0)
        try await close()
    }
    @Test func 磁盘上的模型坏了_照没有的来问() async throws {
        let formula = formula(), selection = select(TestImage.make())
        formula.isGood = false
        await #expect(throws: ActionError.cancelled) { try await bench.run(OcrID.formula) }
        #expect(fakes.prompts.asked.map(\.title) == ["下载公式模型？"] && selection.begun == 0 && formula.downloads == 0)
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
