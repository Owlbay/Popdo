import Contracts
import Foundation
import OCRCommon
import Selection
import Words

/// OCR。框选与截图工具栏的结果留在选区里，剪贴板图片和其他地方交来的图开校对窗口；另给「截图翻译」一个不带界面的识别。
public final class OcrComponent: Component, OcrDesk {
    public nonisolated static let manifest = ComponentManifest(
        id: OcrID.component, title: name("OCR"), enabledByDefault: true,
        actions: [
            ActionDescriptor(id: OcrID.region, title: name("截图 OCR"), aliases: synonyms("识字、提取文字、识别文字、二维码、扫码"), symbol: "text.viewfinder",
                             requires: [Capability.selection.id, Capability.clipboard.id], permissions: [.screenCapture], onRepeat: .reveal,
                             effects: [.capturesScreen, .writesClipboard], placement: .init(.more, 10), failureTitle: tr("没有识别")),
            ActionDescriptor(id: OcrID.quickCopy, title: name("框选取字并复制"), aliases: synonyms("取字、快速取字"), symbol: "doc.on.doc",
                             requires: [Capability.selection.id, Capability.clipboard.id, Capability.ocrQuickCopy.id], permissions: [.screenCapture], onRepeat: .reveal,
                             effects: [.capturesScreen, .writesClipboard], placement: .init(.more, 20), failureTitle: tr("没有识别")),
            ActionDescriptor(id: OcrID.formula, title: name("框选公式转 LaTeX"), aliases: synonyms("公式识别、数学公式"), symbol: "function",
                             requires: [Capability.selection.id, Capability.clipboard.id, Capability.ocrQuickCopy.id, Capability.ocrFormula.id], permissions: [.screenCapture], onRepeat: .reveal,
                             effects: [.capturesScreen, .writesClipboard], placement: .init(.more, 25), failureTitle: tr("没有识别")),
            ActionDescriptor(id: OcrID.clipboard, title: name("识别剪贴板图片"), aliases: synonyms("剪贴板 OCR、剪贴板识字"), symbol: "clipboard",
                             requires: [Capability.clipboard.id], effects: [.readsClipboard], placement: .init(.more, 30), failureTitle: tr("没有识别")),
            ActionDescriptor(id: OcrID.recognize, title: name("OCR"), symbol: "text.viewfinder", accepts: [.image, .file], followsSource: true,
                             entries: [.selectionToolbar, .editorToolbar, .pinMenu, .intake, .service, .resultPanel], placement: .init(.primary, 50), failureTitle: tr("没有识别"), staysInSelection: true),
            ActionDescriptor(id: OcrID.review, title: name("校对"), symbol: "text.viewfinder", accepts: [.lines], followsSource: true, entries: [.resultPanel]),
            ActionDescriptor(id: OcrID.lines, title: name("识别文字"), symbol: "text.viewfinder", accepts: [.image], produces: [.lines], followsSource: true, entries: [.pipeline]),
            // 只给「正在运行」页的那一行当按钮。
            ActionDescriptor(id: OcrID.stop, title: name("取消 OCR"), symbol: "xmark", entries: [.settings], role: .whileLive, entryTitles: [.settings: tr("取消")]),
            .fixedKey("ocr.text.key.copy", tr("复制"), in: .ocrReview, KeyCombo(36, .command)),
        ],
        optional: [Capability.clipboard.id, Capability.imageFiles.id, Capability.handoff.id, Capability.preferences.id, Capability.workload.id,
                   Capability.notices.id, Capability.prompts.id, Capability.reveal.id, Capability.ocrEngines.id, Capability.ocrQuickCopy.id, Capability.ocrFormula.id, Capability.selectionAccessory.id],
        provides: ["ocr.text"], permissions: [.screenCapture: tr("框选 OCR 时才读取屏幕")], symbol: "text.viewfinder", scopeTitles: [.ocrReview: tr("OCR 校对")])

    private let owner: Owner, selection: (any SelectionService)?, files: (any ImageFiles)?, preferences: (any Preferences)?, handoff: (any ActionHandoff)?
    private let accessories: (any SelectionAccessories)?
    private let quick: (any QuickCopying)?, clipboardFlow: ClipboardFlow?, services: ReviewModel.Services
    private let runs: OcrRuns
    /// 公式也走取字那条路，只换引擎。取字从提示上重来时还要找它，所以留着。
    private var formulas: FormulaDesk?
    /// 正在框选。第二次触发不另开一个。
    private var isPicking = false
    private(set) var region: RegionFlow?
    /// 挂在截图选区里的那张结果卡。同时只有一个选区，所以最多一张。
    private(set) var inline: InlineFlow?
    private(set) var windows: [(model: ReviewModel, view: any ReviewPresenting)] = []
    /// 已关的窗口里还没停下的工作。停用要连它们一起等，否则账上有余。
    private var leaving: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// 建窗的地方。测试换成不建窗的替身。
    var present: (ReviewModel, _ cascade: Int, _ onClose: @escaping () -> Void) -> any ReviewPresenting = { ReviewController($0, cascade: $1, onClose: $2) }
    /// 选区里的卡怎样念给旁白。
    var voice = InlineFlow.Voice()

    public convenience init(context: ComponentContext) throws(ActionError) {
        try self.init(context: context, system: VisionEngine(workload: try? context.service(.workload)))
    }
    init(context: ComponentContext, system: any OcrEngine) throws(ActionError) {
        owner = context.owner
        selection = try? context.service(.selection)
        files = try? context.service(.imageFiles)
        preferences = try? context.service(.preferences)
        handoff = try? context.service(.handoff)
        quick = try? context.service(.ocrQuickCopy)
        accessories = try? context.service(.selectionAccessory)
        runs = OcrRuns(owner: context.owner)
        let clipboard = try? context.service(.clipboard)
        services = .init(owner: context.owner, runs: runs, system: system, clipboard: clipboard, handoff: handoff, reveal: try? context.service(.reveal), source: try? context.service(.ocrEngines))
        let formula = try? context.service(.ocrFormula), notices = try? context.service(.notices)
        clipboardFlow = clipboard.map { [files] in ClipboardFlow(clipboard: $0, files: files, notices: notices) }
        runs.onChange = { [weak handoff] in handoff?.changes.send() }
        formulas = formula.map { FormulaDesk(self, $0) }
        clipboardFlow?.open = { [weak self] image, origin in if let self { show(image, origin: origin) } else { image.release() } }
    }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case OcrID.region:
            guard let selection else { throw .missing(Capability.selection.id) }
            // 选区层盖着一切，再报「正忙」只会压在它下面。
            if isPicking { throw .cancelled }
            isPicking = true
            let region = RegionFlow(selection) { [unowned self] in inline($0, $1, $2) }
            self.region = region
            defer { isPicking = false; self.region = nil }
            try await region.run()
        case OcrID.quickCopy, OcrID.formula:
            guard let quick else { throw .missing(Capability.ocrQuickCopy.id) }
            let desk: any OcrDesk
            if call.action == OcrID.quickCopy { desk = self } else if let formulas { desk = formulas } else { throw .missing(Capability.ocrFormula.id) }
            if isPicking { throw .cancelled }
            isPicking = true
            defer { isPicking = false }
            return try await quick.run(call, desk: desk)
        case OcrID.clipboard:
            guard let clipboardFlow else { throw .missing(Capability.clipboard.id) }
            try await clipboardFlow.run()
        case OcrID.recognize:
            switch call.input {
            case .image(let image):
                if call.source == .selectionToolbar, let accessories { try hang(image, for: call, on: accessories) }
                else { show(image, origin: Self.origin(of: call.source), version: call.version) }
            case .file(let file):
                guard let files else { throw .missing(Capability.imageFiles.id) }
                show(try await files.load(file), origin: .file(file.url.lastPathComponent))
            default: throw .notAccepted
            }
        case OcrID.review:
            guard case .lines(let lines) = call.input else { throw .notAccepted }
            open(ReviewModel(nil, origin: .other, version: call.version, style: style, services: services)) { $0.show(lines) }
        case OcrID.lines:
            guard case .image(let image) = call.input else { throw .notAccepted }
            defer { image.release() }
            var found = try await recognize(image, following: call.version)
            found.lines.removeAll(where: \.isCode)   // 交给翻译的只要画面上的字
            return found.content
        case OcrID.stop: runs.cancelLong()
        default: throw .notAccepted
        }
        return .empty
    }
    public func control(_ control: SessionControl, session: InvocationID) { if control == .reveal { quick?.reveal(); region?.reveal() } }
    private static func origin(of entry: EntryID) -> OcrOrigin {
        switch entry { case .selectionToolbar: .screenshot; case .editorToolbar: .editor; case .pinMenu: .pin; default: .other }
    }
    private var style: OcrPreferences.CopyStyle { OcrPreferences.load(from: preferences).copyStyle }

    // MARK: 选区里的结果卡

    private func inline(_ image: ImageRef, _ version: ContentVersion?, _ door: InlineFlow.Door) -> InlineFlow {
        InlineFlow(ReviewModel(image, origin: .screenshot, version: version, style: style, services: services), door: door, voice: voice,
                   review: { [weak self] in self?.inline = nil; if let self { open($0) } else { $0.close() } },
                   retire: { [weak self] in self?.inline = nil; if let self { retire($0) } else { $0.close() } })
    }
    /// 挂到截图的选区里。图从这里起归卡；只是没有地方挂时归校对窗口。
    private func hang(_ image: ImageRef, for call: Invocation, on accessories: any SelectionAccessories) throws(ActionError) {
        var slot: (any AccessorySlot)?, watch: Subscription?
        let flow = inline(image, call.version, .init(aside: { slot?.stepAside() ?? {} }, dismiss: { slot?.detach() }, leave: { watch = nil; slot?.closeSelection() }))
        do throws(ActionError) { slot = try accessories.attach(flow.card, for: call) { [weak flow] in flow?.press() } } catch {
            // 选区已经改了或收了就到此为止；版本还新，说明只是不在那个选区里。
            guard error == .stale, call.version?.isCurrent != false else { flow.close(); throw error }
            return flow.review()
        }
        // 改选、换工具、Esc、选区收起。撤卡由选区做，这里只停下工作。
        watch = slot?.ended.observe { [weak flow] in flow?.close() }
        inline = flow
        flow.speak()
    }

    // MARK: 校对窗口

    /// 图从这里起归窗口。
    private func show(_ image: ImageRef, origin: OcrOrigin, version: ContentVersion? = nil, result: Recognition? = nil) {
        // 同一个来源只有一扇窗：接着看改过之后的那一版。
        if let version, let open = windows.first(where: { $0.model.version?.sharesSource(with: version) == true && $0.model.hasPicture }) {
            open.model.replace(image, version: version)
            return open.view.show()
        }
        open(ReviewModel(image, origin: origin, version: version, style: style, services: services)) { if let result { $0.show(result) } else { $0.begin() } }
    }
    private func open(_ model: ReviewModel, _ start: (ReviewModel) -> Void = { _ in }) {
        start(model)
        let view = present(model, windows.count) { [weak self, weak model] in if let model { self?.retire(model) } }
        windows.append((model, view))
        view.show()
    }
    private func retire(_ model: ReviewModel) {
        windows.removeAll { $0.model === model }
        model.close()
        let id = ObjectIdentifier(model)
        leaving[id] = Task { await model.finish(); leaving[id] = nil }
    }

    // MARK: 给框选取字

    public func recognizeOnDevice(_ image: ImageRef, progress: @escaping (_ done: Int, _ total: Int) -> Void) async throws(ActionError) -> Recognition {
        try await recognize(image, following: nil, progress: progress)
    }
    fileprivate func recognize(_ image: ImageRef, with engine: (any OcrEngine)? = nil, following version: ContentVersion?, progress: @escaping (_ done: Int, _ total: Int) -> Void = { _, _ in }) async throws(ActionError) -> Recognition {
        let result = await runs.recognize(image, with: engine ?? services.system, following: version ?? ContentSource().current, progress: progress)
        switch result {
        case .success(let found): return found
        case .failure(.cancelled): throw .cancelled
        case .failure(.stale): throw .stale
        case .failure: throw .failed(.internalError, Wording.failed)
        }
    }
    public func openReview(_ image: ImageRef, origin: OcrOrigin, result: Recognition?) throws(ActionError) {
        do throws(ActionError) { try owner.checkActive() } catch { image.release(); throw error }
        show(image, origin: origin, result: result)
    }

    public var activities: [Activity] { runs.activities }
    public func shutdown() async throws(ActionError) {
        await clipboardFlow?.stop()
        await quick?.stop()
        inline?.close()
        repeat {
            for window in windows { window.view.close(); retire(window.model) }
            for work in leaving.values { await work.value }
        } while !windows.isEmpty
    }
}
/// 认公式。拿不准的照样转去校对窗口，对着原图改。
@MainActor private final class FormulaDesk: OcrDesk {
    private weak var component: OcrComponent?
    private let engine: any OcrEngine
    init(_ component: OcrComponent, _ engine: any OcrEngine) { self.component = component; self.engine = engine }
    func recognizeOnDevice(_ image: ImageRef, progress: @escaping (_ done: Int, _ total: Int) -> Void) async throws(ActionError) -> Recognition {
        guard let component else { throw .cancelled }
        return try await component.recognize(image, with: engine, following: nil, progress: progress)
    }
    func openReview(_ image: ImageRef, origin: OcrOrigin, result: Recognition?) throws(ActionError) {
        guard let component else { image.release(); throw .cancelled }
        try component.openReview(image, origin: origin, result: result)
    }
}
