import Contracts

/// 一次性动作执行期间占住前台。动作里的文件面板收起时因此不会先把焦点还给原应用，紧接着打开的窗口就不会落到后面。
/// 组件碰不到 `FocusKeeper`，所以由外壳按会话统一占用，工具栏之间的交接也算在内。
/// 持续动作除外：录制期间用户本来就在别的应用里操作。
@MainActor final class ActionFocus {
    private let focus: FocusKeeper
    private var hold: FocusKeeper.Hold?, subscription: Subscription?

    init(center: any CommandCenter, focus: FocusKeeper) {
        self.focus = focus
        // 会话登记与结束都会当场通知：占用早于动作的第一行，结束晚于它的最后一行。
        subscription = center.changes.observe { [weak self, unowned center] in
            self?.update(isRunning: center.sessions.contains { $0.action.controls.isEmpty })
        }
    }
    private func update(isRunning: Bool) {
        if isRunning, hold == nil { hold = focus.hold() }
        if !isRunning { hold?.end(); hold = nil }
    }
}
