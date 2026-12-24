import Contracts
import OCRCommon

/// 识别剪贴板图片。没有图片不算失败：给一条提示，可以改选文件。
@MainActor final class ClipboardFlow {
    private static let key = "ocr.clipboard"
    private let clipboard: any Clipboard, files: (any ImageFiles)?, notices: (any Notices)?
    /// 图交给校对窗口，从此归它。
    var open: (ImageRef, OcrOrigin) -> Void = { image, _ in image.release() }
    private var picking: Task<Void, Never>?

    init(clipboard: any Clipboard, files: (any ImageFiles)?, notices: (any Notices)?) {
        self.clipboard = clipboard; self.files = files; self.notices = notices
    }
    func run() async throws(ActionError) {
        do {
            guard case .image(let image) = try await clipboard.read([.image]) else { throw ActionError.failed(.clipboard, Wording.noPicture) }
            if Task.isCancelled { image.release(); throw ActionError.cancelled }
            open(image, .clipboard)
        } catch ActionError.failed(.clipboard, _) {
            // 能力缺席时仍要让用户知道，交给宿主说。
            guard let notices else { throw .failed(.clipboard, Wording.noPicture) }
            notices.show(Notice(title: Wording.noPicture, button: files == nil ? nil : Wording.pickFile, key: Self.key, isOneLine: true, showsIcon: false)) { [weak self] in self?.pick() }
        } catch { throw error as? ActionError ?? .failed(.internalError, Wording.failed) }
    }
    private func pick() {
        guard let files, picking == nil else { return }
        notices?.dismiss(key: Self.key)
        picking = Task {
            defer { picking = nil }
            do throws(ActionError) {
                let picked = try await files.pickNamed()
                if Task.isCancelled { picked.image.release() } else { open(picked.image, picked.name.isEmpty ? .other : .file(picked.name)) }
            } catch {
                // 不在路由里，没有人替这里说原因。
                if let text = Wording.text(for: error) { notices?.show(Notice(title: text, tone: .warning, key: Self.key), onButton: nil) }
            }
        }
    }
    func stop() async {
        picking?.cancel()
        await picking?.value
    }
}
