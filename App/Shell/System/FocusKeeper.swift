import AppKit

/// 焦点归还的唯一出处（HST-03）。菜单栏应用关掉最后一个窗口后仍占着前台，用户得再点一次原应用才能继续打字，所以主动交还。
/// 只在有人占用前台期间监听应用切换，平时零活动。
/// 全应用一份，由 `AppDelegate` 造好往下传：分成两份就各记各的账，会提早交还。
@MainActor final class FocusKeeper {
    /// 一次占用。激活本应用之前取得，窗口关掉后结束。
    @MainActor final class Hold {
        fileprivate weak var window: NSWindow?
        fileprivate let isWindowBound: Bool
        fileprivate var closing: (any NSObjectProtocol)?
        private weak var keeper: FocusKeeper?
        fileprivate init(_ keeper: FocusKeeper, window: NSWindow?) { self.keeper = keeper; self.window = window; isWindowBound = window != nil }
        /// - Parameter returning: 接着要去别的应用（如系统设置）时传 false，免得把焦点又抢回来。外层的占用随后结束时同样不抢。
        func end(returning: Bool = true) { keeper?.end(self, returning: returning); keeper = nil }
    }

    private let front: () -> NSRunningApplication?, isActive: () -> Bool, give: (NSRunningApplication) -> Void, windows: () -> [NSWindow]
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
         windows: @escaping () -> [NSWindow] = { NSApp.windows },
         notifications: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.front = front; self.isActive = isActive; self.give = give; self.windows = windows; self.notifications = notifications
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
        hold.closing.map(NotificationCenter.default.removeObserver)
        holds.removeAll { $0 === hold || $0.isWindowBound && $0.window == nil }
        if !returning { previous = nil }
        // 正在关闭的窗口此刻仍是可见的，要排除。浮动面板（搜索、贴图）不能成为主窗口，不算「还有窗口在用」。
        let open = windows().filter { $0 !== hold.window && $0.isVisible && $0.canBecomeMain }
        // 不论结束的是哪种占用都接管：编辑窗口里再开的那扇不经过动作，先关掉原来那扇时账上就没人了。
        open.forEach(follow)
        // 但正在里面打字的面板要等它用完：交还焦点会让它失去键盘，搜索面板还会当场收起。
        let panel = isActive() ? typingPanel : nil
        if let panel { follow(panel) }
        let app = previous
        if holds.isEmpty {
            observer.map(notifications.removeObserver)
            observer = nil; previous = nil
        }
        guard open.isEmpty, panel == nil, !holds.contains(where: { !$0.isWindowBound }), isActive(), let app, !app.isTerminated else { return }
        give(app)
    }
    /// 占用还没结束就先交还，占用照旧。用于马上要出现别的程序的窗口时：事后再还会把那个窗口盖住。
    /// 本应用还有窗口或面板在用时不还。
    func giveBack() {
        let isInUse = windows().contains { $0.isVisible && ($0.canBecomeMain || $0.sheetParent != nil) } || typingPanel != nil
        guard !isInUse, isActive(), let app = previous, !app.isTerminated else { return }
        previous = nil   // 免得占用结束时再还一次；它真的到了前台会重新记上
        give(app)
    }
    /// 有键盘焦点、但不能成为主窗口的面板。提示窗除外，它有自己的占用。
    private var typingPanel: NSWindow? {
        NSApp.keyWindow.flatMap { $0.isVisible && !$0.canBecomeMain && $0.sheetParent == nil ? $0 : nil }
    }
    /// 动作留下的窗口（如编辑器）由组件自己开关，组件碰不到这里，所以替它占用到关闭为止；面板则到失去键盘为止。
    private func follow(_ window: NSWindow) {
        guard !holds.contains(where: { $0.window === window }) else { return }
        let hold = Hold(self, window: window)
        let isPanel = !window.canBecomeMain
        hold.closing = NotificationCenter.default.addObserver(forName: isPanel ? NSWindow.didResignKeyNotification : NSWindow.willCloseNotification,
                                                              object: window, queue: nil) { [weak hold] _ in
            MainActor.assumeIsolated {
                // 面板失去键盘时还不知道是收起了，还是用户点了别的应用、面板里的动作正要开窗口，等这一段执行完再判断。
                if isPanel { Task { hold?.end() } } else { hold?.end() }
            }
        }
        holds.append(hold)
    }
}
