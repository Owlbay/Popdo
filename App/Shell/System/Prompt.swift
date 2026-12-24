import AppKit
import Contracts

/// 全应用提示窗与文件面板的唯一开法。都不阻塞：在主线程任务里开嵌套模态循环会冻结全部 `@MainActor` 任务。
/// Task 被取消时收起窗口并按「取消」返回，停用因此不会被一个没人理的弹窗拖住。
/// 收起后焦点交还原应用。接着还要开自己的窗口或去别的应用时，调用方先自己 `FocusKeeper.hold()`，做完再结束。
@MainActor enum Prompt {
    /// - Parameter window: 有所属窗口就贴在上面；没有（菜单栏应用常见）就借一个看不见的窗口居中显示。
    static func show(_ alert: NSAlert, on window: NSWindow? = nil, focus: FocusKeeper = .shared) async -> NSApplication.ModalResponse {
        let hold = focus.hold()
        defer { hold.end() }   // 先登记的后执行，此时借用的窗口已关掉
        let parent = window ?? makeAnchor()
        defer { if window == nil { parent.close() } }
        return await withTaskCancellationHandler {
            if Task.isCancelled { return .cancel }
            NSApp.comeForward()
            return await withCheckedContinuation { done in alert.beginSheetModal(for: parent) { done.resume(returning: $0) } }
        } onCancel: {
            Task { @MainActor in if alert.window.sheetParent === parent { parent.endSheet(alert.window, returnCode: .cancel) } }
        }
    }
    /// 保存面板，或它的子类打开面板。返回 nil 即取消。
    static func show(_ panel: NSSavePanel, focus: FocusKeeper = .shared) async -> URL? {
        let hold = focus.hold()
        defer { hold.end() }
        let response = await withTaskCancellationHandler {
            if Task.isCancelled { return NSApplication.ModalResponse.cancel }
            NSApp.comeForward()
            return await withCheckedContinuation { done in panel.begin { done.resume(returning: $0) } }
        } onCancel: { Task { @MainActor in panel.cancel(nil) } }
        return response == .OK ? panel.url : nil
    }
    private static func makeAnchor() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        // 录制的取景层与菜单同级、盖着整块屏，不比它高就点不着。
        if let cover = NSApp.windows.filter({ $0.isVisible && !$0.ignoresMouseEvents && $0.level >= .popUpMenu }).map(\.level.rawValue).max() { window.level = .init(cover + 1) }
        window.center(); window.orderFrontRegardless()
        return window
    }
}
