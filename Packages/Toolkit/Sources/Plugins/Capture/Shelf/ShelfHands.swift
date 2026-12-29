import AppKit
import Contracts

/// 会碰到屏幕、键盘与系统拖放的几下，测试里全部换掉。
@MainActor struct ShelfHands {
    /// 把面板放上屏幕，不拿键盘。`below` 是要排在它后面的那扇窗的编号，没有就到最前。
    var show: (_ panel: NSPanel, _ below: Int?) -> Void
    var hide: (NSPanel) -> Void
    var takeKey: (NSPanel) -> Void
    var lift: (_ item: NSDraggingItem, _ event: NSEvent, _ view: NSView, _ source: any NSDraggingSource) -> Void
    /// 弹出菜单，收起后才返回。
    var popUp: (_ menu: NSMenu, _ point: CGPoint, _ view: NSView) -> Void
    /// 旁白念一句。
    var say: (String) -> Void
    var reducesMotion: () -> Bool
    /// 有询问窗或保存面板时给出要排在它后面的那扇窗的编号，都收起后给 nil。
    var watchDialogs: (@escaping @MainActor (Int?) -> Void) -> Subscription

    static var system: Self {
        Self(show: { panel, below in if let below { panel.order(.below, relativeTo: below) } else { panel.orderFrontRegardless() } },
             hide: { $0.orderOut(nil) },
             takeKey: { $0.makeKeyAndOrderFront(nil) },
             lift: { item, event, view, source in view.beginDraggingSession(with: [item], event: event, source: source) },
             popUp: { menu, point, view in menu.popUp(positioning: nil, at: point, in: view) },
             say: { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: $0, .priority: NSAccessibilityPriorityLevel.high.rawValue]) },
             reducesMotion: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
             watchDialogs: { tell in
                 let watch = DialogWatch(tell)
                 return Subscription { watch.stop() }
             })
    }
}

/// 询问窗都贴在某扇窗上（没有所属窗口时宿主借一扇看不见的），文件面板单独一扇。
@MainActor private final class DialogWatch {
    private let tell: @MainActor (Int?) -> Void
    /// 正挂着询问窗的窗口。
    private var parents: [Int]
    private var tokens: [any NSObjectProtocol] = []

    init(_ tell: @escaping @MainActor (Int?) -> Void) {
        self.tell = tell
        parents = NSApp.windows.filter { $0.attachedSheet != nil }.map(\.windowNumber)   // 第一张图可能正是在询问期间上架的
        on(NSWindow.willBeginSheetNotification) { $0.parents.append($1.windowNumber) }
        on(NSWindow.didEndSheetNotification) { me, window in me.parents.removeAll { $0 == window.windowNumber } }
        // 文件面板没有开始与结束的通知，看它拿到、交出键盘，和还看不看得见。
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification] { on(name, onlyPanels: true) { _, _ in } }
        look()
    }
    func stop() { tokens.forEach(NotificationCenter.default.removeObserver); tokens = [] }

    private func on(_ name: Notification.Name, onlyPanels: Bool = false, _ body: @escaping @MainActor (DialogWatch, NSWindow) -> Void) {
        tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
            nonisolated(unsafe) let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let window, !onlyPanels || window is NSSavePanel else { return }
                body(self, window)
                self.look()
            }
        })
    }
    /// 有几扇时取最靠后的。
    private func look() {
        let all = parents + NSApp.windows.filter { $0 is NSSavePanel && $0.isVisible }.map(\.windowNumber)
        tell(all.isEmpty ? nil : NSWindow.windowNumbers(options: [])?.lazy.map(\.intValue).last(where: all.contains) ?? all.last)
    }
}
