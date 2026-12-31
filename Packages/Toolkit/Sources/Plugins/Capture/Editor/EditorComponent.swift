import AppKit
import Contracts
import Foundation
import Words

/// 标注与裁剪。每张图一扇窗口，窗口就绪即返回；对外只交合成后的新图。
public final class EditorComponent: Component {
    public nonisolated static let manifest = ComponentManifest(
        id: "capture.editor", title: name("编辑"), summary: tr("标注、遮挡与裁剪图片"), enabledByDefault: true,
        actions: toolActions + [
            ActionDescriptor(id: "capture.editor.open", title: name("编辑"), aliases: synonyms("标注、裁剪、打码"), symbol: "pencil",
                             accepts: [.image, .file], entries: [.pinMenu, .resultPanel, .intake, .service], placement: .init(.primary, 5), entryTitles: [.pinMenu: tr("在窗口中编辑")]),
            ActionDescriptor(id: "capture.editor.inline", title: name("编辑"), symbol: "pencil", accepts: [.image], produces: [.image], entries: [.pinInline], placement: .init(.primary, 5)),
            ActionDescriptor(id: "capture.editor.openClipboard", title: name("编辑剪贴板图片"), aliases: synonyms("标注剪贴板、打码、遮挡、裁剪"), symbol: "pencil",
                             requires: [Capability.clipboard.id], effects: [.readsClipboard]),
            ActionDescriptor(id: "capture.editor.openFile", title: name("打开图片编辑…"), aliases: synonyms("标注图片、打码、遮挡、裁剪"), symbol: "folder",
                             requires: [Capability.imageFiles.id]),
            .fixedKey("capture.editor.key.undo", tr("撤销"), in: .canvas, KeyCombo(6, .command)),
            .fixedKey("capture.editor.key.redo", tr("重做"), in: .canvas, KeyCombo(6, [.command, .shift])),
            .fixedKey("capture.editor.key.copy", tr("复制"), in: .canvas, KeyCombo(8, .command)),
            .fixedKey("capture.editor.key.save", tr("保存"), in: .canvas, KeyCombo(1, .command)),
            .fixedKey("capture.editor.key.pickImage", tr("选图片"), in: .canvas, KeyCombo(31, .command), isListed: false),
            .fixedKey("capture.editor.key.copyAndClose", tr("复制并关闭"), in: .canvas, KeyCombo(36, .command), isListed: false),
            .fixedKey("capture.editor.key.copyAndContinue", tr("复制并继续编辑"), in: .canvas, KeyCombo(8, [.command, .option]), isListed: false),
            .fixedKey("capture.editor.key.delete", tr("删除选中的标注"), in: .canvas, KeyCombo(51), isListed: false),
            .fixedKey("capture.editor.key.crop", tr("确认裁剪，或修改选中的文字"), in: .canvas, KeyCombo(36), isListed: false),
            .fixedKey("capture.editor.key.escape", tr("退出当前一步，或关闭"), in: .canvas, KeyCombo(53), isListed: false),
            .fixedKey("capture.editor.key.actualSize", tr("实际大小"), in: .canvas, KeyCombo(29, .command), isListed: false),
            .fixedKey("capture.editor.key.fit", tr("适合窗口"), in: .canvas, KeyCombo(25, .command), isListed: false),
            .fixedKey("capture.editor.key.zoomIn", tr(key: .init("view.zoomIn", defaultValue: "放大", comment: "看图时放大")), in: .canvas, KeyCombo(24, .command), isListed: false),
            .fixedKey("capture.editor.key.zoomOut", tr(key: .init("view.zoomOut", defaultValue: "缩小", comment: "看图时缩小")), in: .canvas, KeyCombo(27, .command), isListed: false),
        ] + arrowKeys + toolKeys,
        optional: [Capability.clipboard.id, Capability.imageFiles.id, Capability.handoff.id, Capability.preferences.id], symbol: "pencil")

    /// 截图选区上的入口：每个工具一个动作，在原位置打开画布并选好它。
    private nonisolated static let tools: [ActionID: Tool] = Dictionary(uniqueKeysWithValues: (Tool.primary + Tool.more).filter { $0 != .select }.map { ("capture.editor.\($0.rawValue)", $0) }.map { (ActionID($0.0), $0.1) })
    private nonisolated static let toolActions: [ActionDescriptor] = [Tool.primary, Tool.more].enumerated().flatMap { index, tools in
        tools.filter { $0 != .select }.enumerated().map { order, tool in
            ActionDescriptor(id: ActionID("capture.editor.\(tool.rawValue)"), title: tool.title, symbol: tool.symbol, accepts: [.image],
                             entries: [.selectionToolbar], placement: .init(index == 0 ? .primary : .more, (order + 1) * 10, .markup))
        }
    }

    private nonisolated static let arrowKeys: [ActionDescriptor] = [
        ("left", 123, tr("向左移动标注或裁剪范围（加 ⇧ 移 10 像素）"), tr("裁剪时把右下角向左移")), ("right", 124, tr("向右移动标注或裁剪范围（加 ⇧ 移 10 像素）"), tr("裁剪时把右下角向右移")),
        ("down", 125, tr("向下移动标注或裁剪范围（加 ⇧ 移 10 像素）"), tr("裁剪时把右下角向下移")), ("up", 126, tr("向上移动标注或裁剪范围（加 ⇧ 移 10 像素）"), tr("裁剪时把右下角向上移")),
    ].flatMap { id, code, move, resize in [
        .fixedKey(ActionID("capture.editor.key.move.\(id)"), move, in: .canvas, KeyCombo(code), isListed: false),
        .fixedKey(ActionID("capture.editor.key.resize.\(id)"), resize, in: .canvas, KeyCombo(code, .option), isListed: false),
    ] }
    private nonisolated static let toolKeys: [ActionDescriptor] = Tool.allCases.map {
        .fixedKey(ActionID("capture.editor.key.tool.\($0.rawValue)"), tr("选用「\($0.title)」"), in: .canvas, KeyCombo($0.key.code), isListed: false)
    }

    private let services: EditorController.Services
    let styles = StyleBook()
    private(set) var editors: [EditorController] = []
    /// 窗口建好、上屏之前。测试在这里换掉 `bringForward`，不真的显示。
    var willShow: (EditorController) -> Void = { _ in }
    /// 正盖在贴图上的画布，以及它们各在哪扇窗口上：同一扇只开一层。
    private(set) var inlines: [InlineEditor] = []
    private var hosts: Set<ScreenTarget> = []
    /// 直接编辑时选好哪个工具：第一次是画笔，之后是上一次用的。
    private var inlineTool = Tool.pen
    /// 找贴图窗口。测试换成从不显示的替身。
    var locate: @MainActor (ScreenTarget) -> (window: NSWindow, area: CGRect)? = Placement.host
    /// 直接编辑的画布建好、上屏之前。用处同 `willShow`。
    var willShowInline: (InlineEditor) -> Void = { _ in }
    /// 已关的窗口里还没停下的工作（编码 PNG 停不下来）。停用要连它们一起等，否则账上有余。
    private var leaving: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var opened = 0

    public init(context: ComponentContext) throws(ActionError) {
        services = .init(owner: context.owner, clipboard: try? context.service(.clipboard), files: try? context.service(.imageFiles), handoff: try? context.service(.handoff))
        let preferences = try? context.service(.preferences)
        if let kept = try? preferences?.load(Watermark.self, migrate: { _, data in try JSONDecoder().decode(Watermark.self, from: data) }) { styles.watermark = kept.checked }
        styles.keepWatermark = { try? preferences?.save($0) }
    }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        var name: String?
        let image: ImageRef
        switch call.input {
        case .image(let given):
            if call.action == "capture.editor.inline" { return .image(try await edit(given, at: call.target)) }
            image = given
        case .file(let file):
            guard let files = services.files else { throw .missing(Capability.imageFiles.id) }
            image = try await files.load(file)
            name = file.url.deletingPathExtension().lastPathComponent
        default:
            if call.action == "capture.editor.openFile" {
                guard let files = services.files else { throw .missing(Capability.imageFiles.id) }
                image = try await files.pick()
            } else {
                guard let clipboard = services.clipboard else { throw .missing(Capability.clipboard.id) }
                guard case .image(let read) = try await clipboard.read([.image]) else { throw .failed(.clipboard, tr("剪贴板里没有图片")) }
                image = read
            }
        }
        // 贴图窗口的位置会变，不能当成可以重新采集的屏幕范围。
        try await open(image, name, tool: Self.tools[call.action] ?? .pen, target: call.source == .selectionToolbar ? call.target : nil)
        return .empty
    }
    /// 在贴图窗口上盖一层画布，等用户完成，返回合成好的图。没有标注抛 `.cancelled`。
    private func edit(_ image: ImageRef, at target: ScreenTarget?) async throws(ActionError) -> ImageRef {
        guard let target, locate(target) != nil else { image.release(); throw .stale }
        guard hosts.insert(target).inserted else {   // 连点了铅笔
            image.release()
            inlines.first { $0.canvas.target == target }?.bringForward()
            throw .cancelled
        }
        defer { hosts.remove(target) }
        let editor: InlineEditor
        do throws(ActionError) {
            let backdrop = try await backdrop(image)
            guard let place = locate(target) else { throw ActionError.stale }   // 准备期间贴图可能关了，也可能挪了位置
            opened += 1
            let canvas = Canvas(title: tr("图片 \(String(opened))"), fileName: Self.fileName(), backdrop: backdrop, tool: inlineTool, target: target, styles: styles, owner: services.owner)
            editor = InlineEditor(canvas, on: place.window, area: place.area, services: services)
        } catch { image.release(); throw error }
        editor.isInPlace = { [weak self, frame = editor.frame] in self?.locate(target)?.window.frame == frame }
        inlines.append(editor)
        willShowInline(editor)
        editor.show()
        do throws(ActionError) {
            let result = try await editor.result()
            retire(editor, after: .milliseconds(100))   // 盖到贴图换好图为止，中间不露出旧图
            return result
        } catch { retire(editor); throw error }
    }
    private func retire(_ editor: InlineEditor, after delay: Duration = .zero) {
        inlineTool = editor.canvas.tool
        inlines.removeAll { $0 === editor }
        if delay == .zero { editor.close() }
        let id = ObjectIdentifier(editor)
        leaving[id] = Task {
            try? await Task.sleep(for: delay)
            editor.close()
            await editor.finishWork()
            leaving[id] = nil
        }
    }
    private func backdrop(_ image: ImageRef) async throws(ActionError) -> Backdrop {
        try await services.owner.run(tr("准备画布"), work: { [owner = services.owner] in try Backdrop(image, owner: owner) }, commit: { $0 })
    }
    /// 开一扇窗。`image` 从这里起归画布，没开成就放掉。
    private func open(_ image: ImageRef, _ name: String?, tool: Tool = .pen, target: ScreenTarget? = nil) async throws(ActionError) {
        do throws(ActionError) {
            let owner = services.owner
            let backdrop = try await backdrop(image)
            opened += 1
            let canvas = Canvas(title: name ?? tr("图片 \(String(opened))"), fileName: name.map { tr("\($0) 标注") } ?? Self.fileName(), backdrop: backdrop, tool: tool, target: target, styles: styles, owner: owner)
            let editor = EditorController(canvas, services: services)
            editor.onClose = { [weak self, weak editor] in if let editor { self?.retire(editor) } }
            editor.openAnother = { [weak self] image, name throws(ActionError) in
                guard let self else { image.release(); throw .cancelled }
                try await open(image, name)
            }
            editors.append(editor)
            willShow(editor)
            editor.show(cascade: editors.count - 1)
        } catch { image.release(); throw error }
    }
    static func fileName() -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")   // 不随系统历法变，文件名才能按时间排序
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return tr("截图 \(format.string(from: Date()))")
    }

    private func retire(_ editor: EditorController) {
        editors.removeAll { $0 === editor }
        let id = ObjectIdentifier(editor)
        leaving[id] = Task { await editor.finishWork(); leaving[id] = nil }
    }

    public var unsaved: [UnsavedItem] { editors.compactMap(\.unsaved) + inlines.compactMap(\.unsaved) }
    public func shutdown() async throws(ActionError) {
        // 先全部关上再逐个等：一扇卡住时，别的窗口不该还开着、露着没遮挡的底图。
        // 关的时候可能正有一张在打开，等完再看一遍有没有新开出来的。
        repeat {
            editors.forEach { $0.close() }
            inlines.forEach { $0.close() }   // 它们的调用随即返回，自己从这里去掉
            for work in leaving.values { await work.value }
            if !inlines.isEmpty { await Task.yield() }
        } while !editors.isEmpty || !inlines.isEmpty
    }
}
