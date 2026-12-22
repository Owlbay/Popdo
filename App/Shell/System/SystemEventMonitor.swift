import AppKit
import Contracts

/// 锁屏、休眠与显示器变化。首个订阅者到来才向系统注册，最后一个离开就全部撤掉。
@MainActor final class SystemEventMonitor: SystemEvents {
    private typealias Source = (center: NotificationCenter, name: Notification.Name, event: SystemEvent)
    private let sources: [Source]
    private let signal = ChangeSignal()
    private var last = SystemEvent.unlocked
    private var observers = 0
    private var tokens: [(NotificationCenter, any NSObjectProtocol)] = []
    var isListening: Bool { !tokens.isEmpty }

    /// 测试传入自己的通知中心。
    init(workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         distributed: NotificationCenter = DistributedNotificationCenter.default(), local: NotificationCenter = .default) {
        sources = [
            // 未公开依赖：系统没有公开的锁屏通知，这两个名字没有文档，可能随系统更新失效。
            (distributed, Notification.Name("com.apple.screenIsLocked"), .locked),
            (distributed, Notification.Name("com.apple.screenIsUnlocked"), .unlocked),
            // 上面失效时的公开兜底：熄屏、切换用户都按锁屏处理，宁可多藏一次。
            // 亮屏不等于已解锁，所以没有对应的 .unlocked。
            (workspace, NSWorkspace.screensDidSleepNotification, .locked),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, .locked),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, .unlocked),
            (workspace, NSWorkspace.willSleepNotification, .willSleep),
            (workspace, NSWorkspace.didWakeNotification, .didWake),
            (local, NSApplication.didChangeScreenParametersNotification, .displaysChanged),
        ]
    }

    func observe(_ body: @escaping @MainActor (SystemEvent) -> Void) -> Subscription {
        let inner = signal.observe { [weak self] in if let self { body(last) } }
        observers += 1
        if observers == 1 { startListening() }
        return Subscription { [weak self] in
            inner.cancel()
            guard let self else { return }
            observers -= 1
            if observers == 0 { stopListening() }
        }
    }
    private func startListening() {
        tokens = sources.map { source in
            let event = source.event
            return (source.center, source.center.addObserver(forName: source.name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.send(event) }
            })
        }
    }
    private func stopListening() {
        tokens.forEach { $0.0.removeObserver($0.1) }
        tokens = []
    }
    private func send(_ event: SystemEvent) { last = event; signal.send() }
}
