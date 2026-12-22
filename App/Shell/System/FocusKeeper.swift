import AppKit

/// 焦点归还的唯一出处（HST-03）。菜单栏应用关掉最后一个窗口后仍占着前台，用户得再点一次原应用才能继续打字，所以主动交还。
/// 只在有人占用前台期间监听应用切换，平时零活动。
@MainActor final class FocusKeeper {
    static let shared = FocusKeeper()

    /// 一次占用。激活本应用之前取得，窗口关掉后结束。
    @MainActor final class Hold {
        fileprivate weak var window: NSWindow?
        fileprivate let isWindowBound: Bool
        private weak var keeper: FocusKeeper?
        fileprivate init(_ keeper: FocusKeeper, window: NSWindow?) { self.keeper = keeper; self.window = window; isWindowBound = window != nil }
        /// - Parameter returning: 接着要去别的应用（如系统设置）时传 false，免得把焦点又抢回来。
        func end(returning: Bool = true) { keeper?.end(self, returning: returning); keeper = nil }
    }

    private let front: () -> NSRunningApplication?, isActive: () -> Bool, give: (NSRunningApplication) -> Void
    private let notifications: NotificationCenter
    private var holds: [Hold] = []
    private var observer: (any NSObjectProtocol)?
    /// 最近一次在前台的其他应用，不是首次打开窗口时的那个：设置窗口常会开着并来回切换。
    private var previous: NSRunningApplication?
    var isListening: Bool { observer != nil }

    /// 参数只为测试替换真实的前台状态。
    init(front: @escaping () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication },
         isActive: @escaping () -> Bool = { NSApp.isActive },
         give: @escaping (NSRunningApplication) -> Void = { NSApp.yieldActivation(to: $0); $0.activate() },
         notifications: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.front = front; self.isActive = isActive; self.give = give; self.notifications = notifications
    }

    /// - Parameter window: 长期开着的主窗口。它最小化或不可见时，不妨碍别的占用结束后归还焦点。
    func hold(_ window: NSWindow? = nil) -> Hold {
        if holds.isEmpty {
            previous = nil
            remember(front())
            observer = notifications.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] in
                let app = $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { self?.remember(app) }
            }
        }
        let hold = Hold(self, window: window)
        holds.append(hold)
        return hold
    }
    private func remember(_ app: NSRunningApplication?) { if let app, app != .current { previous = app } }

    private func end(_ hold: Hold, returning: Bool) {
        holds.removeAll { $0 === hold }
        let app = previous
        if holds.isEmpty {
            observer.map(notifications.removeObserver)
            observer = nil; previous = nil
        }
        // 浮动面板（搜索、贴图）不能成为主窗口，不算「还有窗口在用」。正在关闭的窗口此刻仍是可见的，要排除。
        let isBusy = holds.contains { !$0.isWindowBound } || NSApp.windows.contains { $0 !== hold.window && $0.isVisible && $0.canBecomeMain }
        guard returning, !isBusy, isActive(), let app, !app.isTerminated else { return }
        give(app)
    }
}
