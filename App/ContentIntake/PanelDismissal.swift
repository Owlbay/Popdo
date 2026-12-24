import AppKit
import Contracts

/// 搜索面板失去键盘后是收起还是留着。从别的应用拖东西过来，按下那一下就让面板失去了键盘，不能当成用户走开了。
struct PanelDismissal {
    enum Event {
        /// 失去键盘。`isMouseDown`：左键正在别的应用里按着。`keeps`：正显示交入的内容，用户可能去访达再拖一个，不收。
        case resigned(isMouseDown: Bool, keeps: Bool)
        case becameKey
        /// 拖着的东西进出面板。
        case entered, exited
        /// 左键松开。可能比系统通知放入还早，所以在面板上松手要再等一步。
        case released
        /// 面板接住了，或整个拖动结束了。
        case dropped, ended
    }
    private enum State { case idle, waiting, hovering, landing }
    private var state = State.idle
    /// 还在等左键松开。只有这时才听全局鼠标。
    var isWaiting: Bool { state == .waiting || state == .hovering }

    /// 返回 true 即该收起。
    mutating func receive(_ event: Event) -> Bool {
        let old = state
        switch event {
        case .resigned(let isMouseDown, let keeps):
            state = isMouseDown && !keeps ? .waiting : .idle
            return !isMouseDown && !keeps
        case .becameKey, .dropped: state = .idle
        case .entered: if old == .waiting { state = .hovering }
        case .exited:
            if old == .hovering { state = .waiting }
            if old == .landing { state = .idle; return true }
        case .released:
            if old == .hovering { state = .landing }
            if old == .waiting { state = .idle; return true }
        case .ended: state = .idle; return old != .idle
        }
        return false
    }
}

/// 左键此刻的状态。测试换成自己拨的，不碰真的鼠标。
@MainActor protocol MouseWatch: AnyObject {
    var isDown: Bool { get }
    /// 指针正压在本应用自己的窗口上。
    var isOverOwnWindow: Bool { get }
    /// 在别的应用里松开左键时通知，凭据结束就撤掉监听。本应用自己窗口里的松手，系统不会送来。
    func onRelease(_ body: @escaping @MainActor () -> Void) -> Subscription
}
@MainActor final class SystemMouse: MouseWatch {
    var isDown: Bool { NSEvent.pressedMouseButtons & 1 == 1 }
    /// 问系统这一点按下去会落到哪个窗口。不看 `currentEvent`：失去键盘可能早于那次按下送到。
    var isOverOwnWindow: Bool { NSApp.window(withWindowNumber: NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)) != nil }
    func onRelease(_ body: @escaping @MainActor () -> Void) -> Subscription {
        nonisolated(unsafe) let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in MainActor.assumeIsolated(body) }
        return Subscription { monitor.map(NSEvent.removeMonitor) }
    }
}
