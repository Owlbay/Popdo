import Contracts
import Hotkeys

/// 能力 `.shortcuts` 的实现：全应用一个快捷键中心，每个组件一份门面，只读与暂停，不能绑键。
@MainActor final class SystemShortcuts: Shortcuts {
    let changes: ChangeSignal
    private weak var hotkeys: HotkeyCenter?
    private let component: ComponentID, owner: Owner

    /// - Parameter component: 暂停谁的键。给组件发时就是 Owner 的组件；给设置区发时是被设置的那个，Owner 则是宿主租约。
    init(hotkeys: HotkeyCenter, component: ComponentID, owner: Owner) {
        self.hotkeys = hotkeys; self.component = component; self.owner = owner
        changes = hotkeys.changes
    }
    func combo(for action: ActionID) -> KeyCombo? { hotkeys?.shortcut(for: action) }
    var isOwnPaused: Bool {
        get { hotkeys?.isPaused(component) ?? false }
        set { if owner.isActive { hotkeys?.setPaused(newValue, for: component) } }
    }
    func pauseGlobalKeys() -> Subscription {
        guard owner.isActive, let pause = hotkeys?.pauseAll() else { return Subscription() }
        // 组件没结束凭据就被停用时替它结束，否则全部全局键会一直停着。
        let watch = owner.onRevoke { pause.cancel() }
        return Subscription { watch.cancel(); pause.cancel() }
    }
}
