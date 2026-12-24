import Contracts
import Hotkeys
import Observation

/// 首次打开窗口（规格 7.5）的草稿：开关与组合都只在这里，不绑定、不写偏好。
@MainActor @Observable final class FirstRunModel {
    struct Row: Identifiable { let id: ActionID, title: String }

    /// 有建议键、可改绑的动作，只列默认开启的功能的，和现在开着的：默认关着的功能不该一上来就占键（WIN-01）。
    let rows: [Row]
    let recorder = KeyRecorder()
    /// 每行要绑的组合。没在这扇窗里动过的行现取现在的绑定：窗开着时用户可能去设置里改了键，点「开始」不能盖回去。
    var drafts: [ActionID: HotkeyBinding] {
        Dictionary(uniqueKeysWithValues: rows.compactMap { row in
            (edits[row.id] ?? hotkeys.bindings[row.id] ?? hotkeys.suggested(for: row.id)).map { (row.id, $0) }
        })
    }
    /// 在这扇窗里录过或清过的行，清掉的为 nil。
    private var edits: [ActionID: HotkeyBinding?] = [:]
    /// 最近一次旁白念的话。成功后界面上不留文字，只靠它知道设成了什么。
    @ObservationIgnored private(set) var notice: String?
    /// 用户动过的开关。没动过的看所属功能现在开没开：默认关着的不能因为点了「开始」就悄悄打开。
    private var touched: [ActionID: Bool] = [:]
    private let hotkeys: HotkeyCenter, isEnabled: (ActionID) -> Bool

    /// - Parameter isEnabled: 组件现在开没开；宿主自己的动作总算开着。
    init(center: any CommandCenter, hotkeys: HotkeyCenter, isEnabled: @escaping (ComponentID) -> Bool = { _ in true }) {
        let catalog = center.catalog
        self.hotkeys = hotkeys
        self.isEnabled = { id in catalog.owner(of: id).map { $0 == .host || isEnabled($0) } ?? true }
        let found = catalog.actions.filter { action in
            guard hotkeys.suggested(for: action.id) != nil, let owner = catalog.owner(of: action.id) else { return false }
            return owner == .host || catalog.component(owner)?.enabledByDefault == true || isEnabled(owner)
        }
        rows = found.map { Row(id: $0.id, title: $0.title) }
        recorder.onRecording = { [weak hotkeys] in hotkeys?.isRecording = $0 != nil }
        recorder.record = { [weak self] id, combo in self?.record(id, combo) }
        recorder.clear = { [weak self] in self?.clear($0) }
    }

    func isOn(_ id: ActionID) -> Bool { touched[id] ?? isEnabled(id) }
    func set(_ id: ActionID, on: Bool) { touched[id] = on }
    /// 开着且有组合的那几项。
    private var active: [ActionID: HotkeyBinding] { drafts.filter { isOn($0.key) } }
    /// 点「开始」时交给调用方的，以窗里显示的为准：开着的绑上；已经绑着、窗里关掉或清掉的给 nil，即解除。
    var chosen: [ActionID: HotkeyBinding?] {
        var changes: [ActionID: HotkeyBinding?] = active
        for row in rows where active[row.id] == nil && hotkeys.bindings[row.id] != nil { changes.updateValue(nil, forKey: row.id) }
        return changes
    }
    /// 现在的组合用不了。和开着的几项一起预检，与调用方一次绑定时的判断相同。
    func isBlocked(_ id: ActionID) -> Bool {
        guard let draft = drafts[id] else { return false }
        if isDead(id, draft.combo) { return true }
        var changes = chosen
        changes[id] = draft
        return hotkeys.preview(changes)[id] != nil
    }
    private func record(_ id: ActionID, _ combo: KeyCombo) -> String? {
        let new = HotkeyBinding(combo, hold: drafts[id]?.hold ?? hotkeys.startsHeld(id))
        var changes = chosen
        changes[id] = new
        // 与另一行草稿撞键时，预检只报其中一项，未必是正在录的这项，要自己查。
        guard !isDead(id, combo), !active.contains(where: { $0.key != id && $0.value.combo == combo }), hotkeys.preview(changes)[id] == nil else {
            report("\(combo.spokenText) 没有设成，组合键不可用")
            return "组合键不可用"
        }
        edits[id] = new
        report("已设为 \(combo.spokenText)")
        return nil
    }
    private func clear(_ id: ActionID) {
        guard let old = drafts[id] else { return }
        edits.updateValue(nil, forKey: id)
        report("已清除 \(old.combo.spokenText)")
    }
    /// 已经绑过、却没注册上的键。被别的应用占着要注册时才知道，预检查不出来。
    private func isDead(_ id: ActionID, _ combo: KeyCombo) -> Bool {
        guard case .conflicted = hotkeys.state(of: id) else { return false }
        return hotkeys.bindings[id]?.combo == combo
    }
    private func report(_ text: String) {
        notice = text
        KeyRecorder.announce(text)
    }
}
