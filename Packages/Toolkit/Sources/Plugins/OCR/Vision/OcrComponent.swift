import Contracts
import Foundation
import OCRCommon
import Selection

/// 识字。框选、剪贴板图片、别处交来的图都开一扇校对窗口；另给「截图翻译」一个不带界面的识别。
public final class OcrComponent: Component, OcrDesk {
    public nonisolated static let manifest = ComponentManifest(
        id: OcrID.component, title: "识字", enabledByDefault: true,
        actions: [
            ActionDescriptor(id: OcrID.region, title: "截图识字", aliases: ["OCR", "提取文字", "识别文字"], symbol: "text.viewfinder",
                             requires: [Capability.selection.id, Capability.clipboard.id], permissions: [.screenCapture], onRepeat: .reveal,
                             effects: [.capturesScreen, .writesClipboard], placement: .init(.more, 10), failureTitle: "没有识字"),
            ActionDescriptor(id: OcrID.quickCopy, title: "框选取字并复制", aliases: ["取字", "快速取字"], symbol: "doc.on.doc",
                             requires: [Capability.selection.id, Capability.clipboard.id, Capability.ocrQuickCopy.id], permissions: [.screenCapture], onRepeat: .reveal,
                             effects: [.capturesScreen, .writesClipboard], placement: .init(.more, 20), failureTitle: "没有识字"),
            ActionDescriptor(id: OcrID.clipboard, title: "识别剪贴板图片", aliases: ["剪贴板识字"], symbol: "clipboard",
                             requires: [Capability.clipboard.id], effects: [.readsClipboard], placement: .init(.more, 30), failureTitle: "没有识字"),
            ActionDescriptor(id: OcrID.recognize, title: "识字", symbol: "text.viewfinder", accepts: [.image, .file], followsSource: true,
                             entries: [.selectionToolbar, .editorToolbar, .pinMenu, .intake, .resultPanel], placement: .init(.primary, 50), failureTitle: "没有识字"),
            ActionDescriptor(id: OcrID.review, title: "校对", symbol: "text.viewfinder", accepts: [.lines], followsSource: true, entries: [.resultPanel]),
            ActionDescriptor(id: OcrID.lines, title: "识别文字", symbol: "text.viewfinder", accepts: [.image], produces: [.lines], followsSource: true, entries: [.pipeline]),
            // 只给「正在运行」页的那一行当按钮。
            ActionDescriptor(id: OcrID.stop, title: "取消识字", symbol: "xmark", entries: [.settings], role: .whileLive, entryTitles: [.settings: "取消"]),
            .fixedKey("ocr.text.key.copy", "复制", in: .ocrReview, KeyCombo(36, .command)),
        ],
        optional: [Capability.clipboard.id, Capability.imageFiles.id, Capability.handoff.id, Capability.preferences.id, Capability.workload.id,
                   Capability.notices.id, Capability.prompts.id, Capability.reveal.id, Capability.ocrEngines.id, Capability.ocrQuickCopy.id],
        provides: ["ocr.text"], permissions: [.screenCapture: "框选识字时才读取屏幕"], symbol: "text.viewfinder", scopeTitles: [.ocrReview: "识字校对"])

    private let owner: Owner, selection: (any SelectionService)?, files: (any ImageFiles)?, preferences: (any Preferences)?, handoff: (any ActionHandoff)?
    private let quick: (any QuickCopying)?, clipboardFlow: ClipboardFlow?, services: ReviewModel.Services
    private let runs: OcrRuns
    /// 正在框选。第二次触发不另开一个。
    private var isPicking = false
    private(set) var windows: [(model: ReviewModel, view: any ReviewPresenting)] = []
    /// 已关的窗口里还没停下的工作。停用要连它们一起等，否则账上有余。
    private var leaving: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// 建窗的地方。测试换成不建窗的替身。
    var present: (ReviewModel, _ cascade: Int, _ onClose: @escaping () -> Void) -> any ReviewPresenting = { ReviewController($0, cascade: $1, onClose: $2) }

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
        runs = OcrRuns(owner: context.owner)
        let clipboard = try? context.service(.clipboard)
        services = .init(owner: context.owner, runs: runs, system: system, clipboard: clipboard, handoff: handoff, reveal: try? context.service(.reveal), source: try? context.service(.ocrEngines))
        let notices = try? context.service(.notices)
        clipboardFlow = clipboard.map { [files] in ClipboardFlow(clipboard: $0, files: files, notices: notices) }
        runs.onChange = { [weak handoff] in handoff?.changes.send() }
        clipboardFlow?.open = { [weak self] image, origin in if let self { show(image, origin: origin) } else { image.release() } }
    }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case OcrID.region:
            guard let selection else { throw .missing(Capability.selection.id) }
            // 选区层盖着一切，再报「正忙」只会压在它下面。
            if isPicking { throw .cancelled }
            isPicking = true
            defer { isPicking = false }
            show(try await RegionFlow.pick(from: selection), origin: .screenshot)
        case OcrID.quickCopy:
            guard let quick else { throw .missing(Capability.ocrQuickCopy.id) }
            if isPicking { throw .cancelled }
            isPicking = true
            defer { isPicking = false }
            return try await quick.run(call, desk: self)
        case OcrID.clipboard:
            guard let clipboardFlow else { throw .missing(Capability.clipboard.id) }
            try await clipboardFlow.run()
        case OcrID.recognize:
            switch call.input {
            case .image(let image): show(image, origin: Self.origin(of: call.source), version: call.version)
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
            return try await recognize(image, following: call.version).content
        case OcrID.stop: runs.cancelLong()
        default: throw .notAccepted
        }
        return .empty
    }
    public func control(_ control: SessionControl, session: InvocationID) { if control == .reveal { quick?.reveal() } }
    private static func origin(of entry: EntryID) -> OcrOrigin {
        switch entry { case .selectionToolbar: .screenshot; case .editorToolbar: .editor; case .pinMenu: .pin; default: .other }
    }
    private var style: OcrPreferences.CopyStyle { OcrPreferences.load(from: preferences).copyStyle }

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
    private func open(_ model: ReviewModel, _ start: (ReviewModel) -> Void) {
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
    private func recognize(_ image: ImageRef, following version: ContentVersion?, progress: @escaping (_ done: Int, _ total: Int) -> Void = { _, _ in }) async throws(ActionError) -> Recognition {
        let result = await runs.recognize(image, with: services.system, following: version ?? ContentSource().current, progress: progress)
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
        repeat {
            for window in windows { window.view.close(); retire(window.model) }
            for work in leaving.values { await work.value }
        } while !windows.isEmpty
    }
}
