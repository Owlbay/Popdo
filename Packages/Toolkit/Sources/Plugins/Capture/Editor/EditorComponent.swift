import Contracts
import Foundation

/// 标注与裁剪。每张图一扇窗口，窗口就绪即返回；对外只交合成后的新图。
public final class EditorComponent: Component {
    public nonisolated static let manifest = ComponentManifest(
        id: "capture.editor", title: "编辑", summary: "标注、遮挡与裁剪图片", enabledByDefault: true,
        actions: toolActions + [
            ActionDescriptor(id: "capture.editor.open", title: "编辑", aliases: ["标注", "裁剪", "打码"], symbol: "pencil",
                             accepts: [.image, .file], entries: [.pinMenu, .intake], placement: .init(.primary, 5)),
            ActionDescriptor(id: "capture.editor.openClipboard", title: "编辑剪贴板图片", aliases: ["标注剪贴板", "打码", "遮挡", "裁剪"], symbol: "pencil",
                             requires: [Capability.clipboard.id], effects: [.readsClipboard]),
            ActionDescriptor(id: "capture.editor.openFile", title: "打开图片编辑…", aliases: ["标注图片", "打码", "遮挡", "裁剪"], symbol: "folder",
                             requires: [Capability.imageFiles.id]),
            .fixedKey("capture.editor.key.undo", "撤销", in: .canvas, KeyCombo(6, .command)),
            .fixedKey("capture.editor.key.redo", "重做", in: .canvas, KeyCombo(6, [.command, .shift])),
            .fixedKey("capture.editor.key.copy", "复制", in: .canvas, KeyCombo(8, .command)),
            .fixedKey("capture.editor.key.save", "保存", in: .canvas, KeyCombo(1, .command)),
            .fixedKey("capture.editor.key.pickImage", "选图片", in: .canvas, KeyCombo(31, .command), isListed: false),
            .fixedKey("capture.editor.key.copyAndClose", "复制并关闭", in: .canvas, KeyCombo(36, .command), isListed: false),
            .fixedKey("capture.editor.key.delete", "删除选中的标注", in: .canvas, KeyCombo(51), isListed: false),
            .fixedKey("capture.editor.key.crop", "确认裁剪，或修改选中的文字", in: .canvas, KeyCombo(36), isListed: false),
            .fixedKey("capture.editor.key.escape", "退出当前一步，或关闭", in: .canvas, KeyCombo(53), isListed: false),
            .fixedKey("capture.editor.key.actualSize", "实际大小", in: .canvas, KeyCombo(29, .command), isListed: false),
            .fixedKey("capture.editor.key.fit", "适合窗口", in: .canvas, KeyCombo(25, .command), isListed: false),
            .fixedKey("capture.editor.key.zoomIn", "放大", in: .canvas, KeyCombo(24, .command), isListed: false),
            .fixedKey("capture.editor.key.zoomOut", "缩小", in: .canvas, KeyCombo(27, .command), isListed: false),
        ] + arrowKeys + toolKeys,
        optional: [Capability.clipboard.id, Capability.imageFiles.id, Capability.handoff.id], symbol: "pencil")

    /// 截图选区上的入口：每个工具一个动作，在原位置打开画布并选好它。
    private nonisolated static let tools: [ActionID: Tool] = Dictionary(uniqueKeysWithValues: (Tool.primary + Tool.more).filter { $0 != .select }.map { ("capture.editor.\($0.rawValue)", $0) }.map { (ActionID($0.0), $0.1) })
    private nonisolated static let toolActions: [ActionDescriptor] = [Tool.primary, Tool.more].enumerated().flatMap { index, tools in
        tools.filter { $0 != .select }.enumerated().map { order, tool in
            ActionDescriptor(id: ActionID("capture.editor.\(tool.rawValue)"), title: tool.title, symbol: tool.symbol, accepts: [.image],
                             entries: [.selectionToolbar], placement: .init(index == 0 ? .primary : .more, (order + 1) * 10, .markup))
        }
    }

    private nonisolated static let arrowKeys: [ActionDescriptor] = [("left", "左", 123), ("right", "右", 124), ("down", "下", 125), ("up", "上", 126)].flatMap { id, name, code in [
        .fixedKey(ActionID("capture.editor.key.move.\(id)"), "向\(name)移动标注或裁剪范围（加 ⇧ 移 10 像素）", in: .canvas, KeyCombo(code), isListed: false),
        .fixedKey(ActionID("capture.editor.key.resize.\(id)"), "裁剪时把右下角向\(name)移", in: .canvas, KeyCombo(code, .option), isListed: false),
    ] }
    private nonisolated static let toolKeys: [ActionDescriptor] = Tool.allCases.map {
        .fixedKey(ActionID("capture.editor.key.tool.\($0.rawValue)"), "选用「\($0.title)」", in: .canvas, KeyCombo($0.key.code), isListed: false)
    }

    private let services: EditorController.Services
    private let styles = StyleBook()
    private(set) var editors: [EditorController] = []
    /// 已关的窗口里还没停下的工作（编码 PNG 停不下来）。停用要连它们一起等，否则账上有余。
    private var leaving: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var opened = 0

    public init(context: ComponentContext) throws(ActionError) {
        services = .init(owner: context.owner, clipboard: try? context.service(.clipboard), files: try? context.service(.imageFiles), handoff: try? context.service(.handoff))
    }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        var name: String?
        let image: ImageRef
        switch call.input {
        case .image(let given): image = given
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
                guard case .image(let read) = try await clipboard.read([.image]) else { throw .failed(.clipboard, "剪贴板里没有图片") }
                image = read
            }
        }
        // 贴图窗口的位置会变，不能当成可以重新采集的屏幕范围。
        try await open(image, name, tool: Self.tools[call.action] ?? .pen, target: call.source == .selectionToolbar ? call.target : nil)
        return .empty
    }
    /// 开一扇窗。`image` 从这里起归画布，没开成就放掉。
    private func open(_ image: ImageRef, _ name: String?, tool: Tool = .pen, target: ScreenTarget? = nil) async throws(ActionError) {
        do throws(ActionError) {
            let owner = services.owner
            let backdrop = try await owner.run("准备画布", work: { try Backdrop(image, owner: owner) }, commit: { $0 })
            opened += 1
            let canvas = Canvas(title: name ?? "图片 \(opened)", fileName: name.map { "\($0) 标注" } ?? Self.fileName(), backdrop: backdrop, tool: tool, target: target, styles: styles, owner: owner)
            let editor = EditorController(canvas, services: services)
            editor.onClose = { [weak self, weak editor] in if let editor { self?.retire(editor) } }
            editor.openAnother = { [weak self] image, name throws(ActionError) in
                guard let self else { image.release(); throw .cancelled }
                try await open(image, name)
            }
            editors.append(editor)
            editor.show(cascade: editors.count - 1)
        } catch { image.release(); throw error }
    }
    private static func fileName() -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")   // 不随系统历法变，文件名才能按时间排序
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "截图 \(format.string(from: Date()))"
    }

    private func retire(_ editor: EditorController) {
        editors.removeAll { $0 === editor }
        let id = ObjectIdentifier(editor)
        leaving[id] = Task { await editor.finishWork(); leaving[id] = nil }
    }

    public var unsaved: [UnsavedItem] {
        editors.filter(\.canvas.isDirty).map { editor in
            UnsavedItem(id: editor.canvas.source.current, title: editor.canvas.title, save: { () async throws(ActionError) in try await editor.saveImage() },
                        detail: "编辑中", thumbnail: editor.thumbnail(), savedLocation: { editor.canvas.isDirty ? nil : editor.savedURL })
        }
    }
    public func shutdown() async throws(ActionError) {
        // 先全部关上再逐个等：一扇卡住时，别的窗口不该还开着、露着没遮挡的底图。
        // 关的时候可能正有一张在打开，等完再看一遍有没有新开出来的。
        repeat {
            editors.forEach { $0.close() }
            for work in leaving.values { await work.value }
        } while !editors.isEmpty
    }
}
