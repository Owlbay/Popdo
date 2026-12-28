import Contracts
import Foundation

/// 全应用唯一的一份，在 App 的 `CommandHold+Registration.swift` 里登记。没有人订阅时没有监听、没有定时器，也不听系统事件。
@MainActor public final class CommandHoldCenter: CommandHoldSource {
    /// ⌘ 按住多久才算长按，秒。平常的组合键多在半秒内按完。
    static let holdSeconds = 0.8
    /// 显示期间隔多久核对一次 ⌘ 还在不在，秒。密码框会挡住修饰键事件，漏掉松开时靠它收场。
    static let checkSeconds = 0.5

    private struct Watcher { let body: @MainActor (CommandHold) -> Void; var hasBegun = false }
    private enum Phase { case idle, timing(since: Double), showing }

    private let system: any CommandHoldSystem, events: any SystemEvents, isTrusted: () -> Bool, trustChanges: () -> ChangeSignal?
    /// 按来的先后。
    private var watchers: [(id: UUID, watcher: Watcher)] = []
    private var phase = Phase.idle
    /// 上一次听到的样子。
    private var last: HeldModifiers = []
    /// 有人订阅才有。
    private var trust: Subscription?
    /// 有人订阅又有权限才有。
    private var monitor: Subscription?, interruptions: Subscription?
    /// 计时或核对，同时最多一个；空闲时没有。
    private var timer: Subscription?

    /// - Parameters:
    ///   - isTrusted: 有没有「辅助功能」权限，不弹窗。
    ///   - trustChanges: 授权可能变了的信号，与组件从 `PermissionGate.changes` 收到的是同一个。有人订阅时现取。
    public convenience init(events: any SystemEvents, isTrusted: @escaping () -> Bool, trustChanges: @escaping () -> ChangeSignal?) {
        self.init(system: RealCommandHoldSystem(), events: events, isTrusted: isTrusted, trustChanges: trustChanges)
    }
    init(system: any CommandHoldSystem, events: any SystemEvents, isTrusted: @escaping () -> Bool, trustChanges: @escaping () -> ChangeSignal?) {
        self.system = system; self.events = events; self.isTrusted = isTrusted; self.trustChanges = trustChanges
    }

    public func watch(_ body: @escaping @MainActor (CommandHold) -> Void) -> Subscription {
        let id = UUID()
        watchers.append((id, Watcher(body: body)))
        if trust == nil { trust = trustChanges()?.observe { [weak self] in self?.review() } }
        review()
        return Subscription { [weak self] in self?.leave(id) }
    }
    private func leave(_ id: UUID) {
        guard let index = watchers.firstIndex(where: { $0.id == id }) else { return }
        let watcher = watchers.remove(at: index).watcher
        if watchers.isEmpty {
            trust = nil
            stopListening()
        }
        if watcher.hasBegun { watcher.body(.ended) }
    }

    // MARK: 监听

    /// 有权限就装，没有就撤。
    private func review() {
        guard !watchers.isEmpty, isTrusted() else { return stopListening() }
        guard monitor == nil else { return }
        // 装上之前就按着的不算，要重新按。
        last = system.held
        monitor = system.watchModifiers { [weak self] in self?.hear($0, at: $1) }
        guard monitor != nil else { return }
        interruptions = events.observe { [weak self] event in
            switch event {
            case .locked, .willSleep: self?.rest()
            case .unlocked, .didWake, .displaysChanged: break
            }
        }
    }
    private func stopListening() {
        monitor = nil
        interruptions = nil
        rest()
    }

    // MARK: 状态（规格第 8 节的图）

    private func hear(_ held: HeldModifiers, at time: Double) {
        let previous = last
        last = held
        switch phase {
        case .idle:
            // 从「⇧⌘」松开 ⇧ 剩下的 ⌘ 不是刚按下的。上一次也只有 ⌘ 时照样算：那是漏掉了松开，如按着 ⌘ 切到了本应用。
            guard held == .command, previous != [.command, .other] else { return }
            phase = .timing(since: time)
            timer = system.after(Self.holdSeconds) { [weak self] in self?.settle() }
        case .timing:
            if held != .command { rest() }
        case .showing:
            if !held.contains(.command) { rest() }
        }
    }
    /// 计时到点。
    private func settle() {
        guard case .timing(let since) = phase else { return }
        guard system.held == .command, system.secondsSinceInput >= system.now - since else { return rest() }
        phase = .showing
        scheduleCheck()
        for id in watchers.map(\.id) {
            // 前一个订阅者可能当场撤销了别人，或者撤销得一个不剩。
            guard case .showing = phase, let index = watchers.firstIndex(where: { $0.id == id }) else { continue }
            watchers[index].watcher.hasBegun = true
            watchers[index].watcher.body(.began)
        }
    }
    private func scheduleCheck() {
        timer = system.after(Self.checkSeconds) { [weak self] in
            guard let self else { return }
            if system.held.contains(.command) { scheduleCheck() } else { rest() }
        }
    }
    /// 回到空闲；正在显示的补一个结束。可重复调用。
    private func rest() {
        phase = .idle
        timer = nil
        for id in watchers.map(\.id) {
            guard let index = watchers.firstIndex(where: { $0.id == id }), watchers[index].watcher.hasBegun else { continue }
            watchers[index].watcher.hasBegun = false
            watchers[index].watcher.body(.ended)
        }
    }
}
