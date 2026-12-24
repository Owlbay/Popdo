import AppKit
import QuickLookUI

/// 搜索里的 Quick Look。不收键盘、不激活本应用：键盘一直在输入框里，↑↓ 照常换选中的一条，预览跟着换。
/// 不用能力 `.files` 的那扇：它会到前台来，搜索面板失去键盘就收起了，看完还得重新搜一遍。
@MainActor final class QuickLookPanel: NSPanel, NSWindowDelegate {
    private let content = QLPreviewView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), style: .normal)
    /// 用户点了红色的关闭按钮。
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        minSize = CGSize(width: 320, height: 240)
        content?.shouldCloseWithWindow = false   // 由 `finish()` 自己收，关两次会出错
        contentView = content
        delegate = self
    }
    override var canBecomeKey: Bool { false }

    /// 盖在搜索面板上面、同一块屏幕的中央。
    func show(_ file: URL, over panel: NSWindow) {
        if content?.previewItem?.previewItemURL != file { content?.previewItem = file as NSURL; title = file.lastPathComponent }
        guard !isVisible else { return }
        if let area = panel.screen?.visibleFrame {
            let size = CGSize(width: min(frame.width, area.width - 40), height: min(frame.height, area.height - 40))
            setFrame(CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height), display: false)
        }
        order(.above, relativeTo: panel.windowNumber)
    }
    /// 收起并放掉正在看的文件，之后不能再用。
    func finish() { delegate = nil; content?.close(); contentView = nil; close() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { onClose(); return false }
}
