import Contracts
import Foundation

/// 全局键的只读视图与暂停。绑定由测试直接写进 `combos`；组件关闭、键冲突由测试自己把那一项拿掉。
@MainActor public final class FakeShortcuts {
    public let changes = ChangeSignal()
    public var combos: [ActionID: KeyCombo] = [:] { didSet { changes.send() } }
    /// 全局键被用户整体暂停的组件。
    public var paused: Set<ComponentID> = [] { didSet { if paused != oldValue { changes.send() } } }
    private var pauses: [UUID: Subscription] = [:]
    /// 现在有几份 `pauseGlobalKeys()` 占用。停用后应为 0。
    public var pauseCount: Int { pauses.count }
    private let component: (ActionID) -> ComponentID?
    /// - Parameter component: 动作属于谁；`Bench` 传目录里的答案。
    public init(component: @escaping (ActionID) -> ComponentID? = { _ in nil }) { self.component = component }

    /// - Parameter component: 暂停谁的键。设置区的 Owner 是宿主租约，所以单独传；给组件发时不用填。
    public func service(for owner: Owner, component: ComponentID? = nil) -> any Shortcuts {
        Door(fake: self, owner: owner, component: component ?? owner.component)
    }
    private func pause(_ owner: Owner) -> Subscription {
        guard owner.isActive else { return Subscription() }
        let id = UUID()
        pauses[id] = owner.onRevoke { [weak self] in self?.pauses[id] = nil }
        return Subscription { [weak self] in self?.pauses[id] = nil }
    }
    private final class Door: Shortcuts {
        let fake: FakeShortcuts, owner: Owner, component: ComponentID
        init(fake: FakeShortcuts, owner: Owner, component: ComponentID) { self.fake = fake; self.owner = owner; self.component = component }
        var changes: ChangeSignal { fake.changes }
        func combo(for action: ActionID) -> KeyCombo? {
            if let target = fake.component(action), fake.paused.contains(target) { return nil }
            return fake.combos[action]
        }
        var isOwnPaused: Bool {
            get { fake.paused.contains(component) }
            set { guard owner.isActive else { return }; if newValue { fake.paused.insert(component) } else { fake.paused.remove(component) } }
        }
        func pauseGlobalKeys() -> Subscription { fake.pause(owner) }
    }
}
