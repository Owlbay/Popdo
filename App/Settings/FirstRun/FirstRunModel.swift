import AppWords
import Contracts
import Hotkeys
import Observation

/// 首次打开窗口（规格 7.5）的草稿：用途、开关与组合都只在这里，不绑定、不写偏好。
@MainActor @Observable final class FirstRunModel {
    struct Row: Identifiable { let id: ActionID, title: String }

    /// 有建议键、可改绑的动作，只列选中的组件的：默认关着的功能不该一上来就占键（WIN-01）。
    var rows: [Row] { candidates.filter(isListed).map { Row(id: $0.id, title: $0.title) } }
    private let candidates: [ActionDescriptor]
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
    /// 用户动过的快捷键开关。
    private var touched: [ActionID: Bool] = [:]

    let features: [PurposeFeature]
    private let presets: [(purpose: Purpose, components: Set<ComponentID>)]
    var purposes: [Purpose] { presets.map(\.purpose) + [.custom] }
    private(set) var purpose: Purpose
    /// 「自选」里动过的，其余现看现在开没开：窗开着时用户可能去设置里改了，点「开始」不能盖回去。
    private var picks: [ComponentID: Bool] = [:]
    /// 问过开启前确认、也答应了的。只是草稿，点「开始」才落实。
    private var agreed: [ComponentID: Consent] = [:]
    private var isAsking = false
    /// 动过「自动检查更新」那一行。
    private var updatesEdit: Bool?
    private let catalog: Catalog, hotkeys: HotkeyCenter, keepsUnbound: Bool, isFirst: Bool, isAutomatic: (() -> Bool)?
    private let isEnabled: (ComponentID) -> Bool, confirm: (ComponentID) async -> Consent?

    /// - Parameter isFirst: 假：以前设置过，直接停在「自选」、带着现在的开关，不拿预设盖掉已有的设置。
    /// - Parameter hasSetKeys: 设过快捷键，清光了也算。误关过这扇窗、一个键都没设过的不算，开关仍跟着勾选默认开。
    /// - Parameter isEnabled: 组件现在开没开。
    /// - Parameter confirm: 勾选一个组件时问它的开启前确认，没答应返回 nil。
    /// - Parameter isAutomatic: 现在自动检查更新没有。不给就没有那一行。
    init(center: any CommandCenter, hotkeys: HotkeyCenter, isFirst: Bool = true, hasSetKeys: Bool = false, isEnabled: @escaping (ComponentID) -> Bool = { _ in true },
         confirm: @escaping (ComponentID) async -> Consent? = { _ in Consent() }, isAutomatic: (() -> Bool)? = nil) {
        let catalog = center.catalog, features = PurposeFeature.all(in: catalog), presets = Purpose.presets(in: catalog)
        self.catalog = catalog; self.hotkeys = hotkeys; keepsUnbound = !isFirst && hasSetKeys; self.isFirst = isFirst; self.isAutomatic = isAutomatic; self.isEnabled = isEnabled; self.confirm = confirm
        self.features = features; self.presets = presets
        // 开着的已经与默认不同，就是用户改过，也按他的来。
        let now = Set(features.flatMap(\.parts).map(\.id).filter(isEnabled))
        purpose = isFirst && presets.contains { $0.purpose == .recommended && $0.components == now } ? .recommended : .custom
        candidates = catalog.actions.filter { hotkeys.suggested(for: $0.id) != nil }
        recorder.onRecording = { [weak hotkeys] in hotkeys?.isRecording = $0 != nil }
        recorder.record = { [weak self] id, combo in self?.record(id, combo) }
        recorder.clear = { [weak self] in self?.clear($0) }
    }

    // MARK: 用途

    func pick(_ new: Purpose) {
        guard new != purpose else { return }
        // 从切过来那一刻的选择起步。
        if new == .custom { picks = Dictionary(uniqueKeysWithValues: features.flatMap(\.parts).map { ($0.id, isChosen($0.id)) }) }
        purpose = new
    }
    func isChosen(_ id: ComponentID) -> Bool { presets.first { $0.purpose == purpose }?.components.contains(id) ?? picks[id] ?? isEnabled(id) }
    func isChosen(_ feature: PurposeFeature) -> Bool { feature.parts.contains { isChosen($0.id) } }
    /// 要先确认的当场问，取消就不勾。
    func choose(_ id: ComponentID, on: Bool) async {
        guard purpose == .custom, !isAsking else { return }
        if on, !isEnabled(id), agreed[id] == nil {
            isAsking = true; defer { isAsking = false }
            guard let consent = await confirm(id) else { return }
            agreed[id] = consent
        }
        picks[id] = on
    }
    /// 勾着的组件离不了、却一个也没勾的搭档，写法与快捷键页相同。不替用户补勾。
    func missing(for feature: PurposeFeature) -> String? {
        let needs = feature.parts.filter { isChosen($0.id) }.compactMap { catalog.component($0.id) }.flatMap { part in part.actions.flatMap(\.requires).map { (part.id, $0) } }
        var names: [String] = []
        for (id, need) in needs {
            let givers = catalog.components.filter { $0.provides.contains(need) && $0.id != id }
            guard !givers.isEmpty, !givers.contains(where: { isOwnerChosen($0.id) }) else { continue }
            let name = givers.map(\.title).formatted(.list(type: .or).locale(Words.locale))
            if !names.contains(name) { names.append(name) }
        }
        return names.isEmpty ? nil : tr("需要\(Words.list(names))")
    }
    /// 与现在不同的组件开关。
    var choice: FirstRunChoice {
        let changes = features.flatMap(\.parts).map(\.id).filter { isChosen($0) != isEnabled($0) }
        return FirstRunChoice(components: Dictionary(uniqueKeysWithValues: changes.map { ($0, isChosen($0)) }), agreed: agreed.filter { isChosen($0.key) && changes.contains($0.key) }, checksUpdates: checksUpdates)
    }
    /// 公共部分跟着功能走。
    private func isOwnerChosen(_ id: ComponentID) -> Bool {
        guard catalog.component(id)?.isShared == true else { return isChosen(id) }
        return catalog.plugin(of: id).flatMap(catalog.plugin)?.components.contains { !$0.isShared && isChosen($0.id) } ?? false
    }

    // MARK: 更新

    /// 「自动检查更新」勾没勾，空就是没有这一行。第一次默认勾着；以前设置过的照现在的开关，不替他勾上。点「开始」才算数。
    var checksUpdates: Bool? { isAutomatic.map { updatesEdit ?? (isFirst || $0()) } }
    func setChecksUpdates(_ on: Bool) { updatesEdit = on }

    // MARK: 快捷键

    private func isListed(_ action: ActionDescriptor) -> Bool {
        guard let owner = catalog.owner(of: action.id) else { return false }
        if owner == .host {
            // 截图与标注用不到搜索；自选时搜索一个都没勾，也不用占键。
            let parts = features.first { $0.id == "search" }?.parts ?? []
            return purpose != .shots && (action.id != "host.search" || parts.isEmpty || parts.contains { isChosen($0.id) })
        }
        return isOwnerChosen(owner) && !(agreed[owner]?.pausesKeys ?? hotkeys.isPaused(owner))   // 确认时选了「只用菜单」的，键整体停着
    }
    /// 开关跟着勾选走，动过的不再跟。以前设过键的，没绑的不替他绑上。
    func isOn(_ id: ActionID) -> Bool {
        if let touched = touched[id] { return touched }
        guard keepsUnbound, let owner = catalog.owner(of: id) else { return true }
        return hotkeys.bindings[id] != nil || edits[id] != nil || owner != .host && !isEnabled(owner)
    }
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
            report(tr("\(combo.spokenText) 没有设成，组合键不可用"))
            return tr("组合键不可用")
        }
        edits[id] = new
        report(tr("已设为 \(combo.spokenText)"))
        return nil
    }
    func clear(_ id: ActionID) {
        guard let old = drafts[id] else { return }
        edits.updateValue(nil, forKey: id)
        report(tr("已清除 \(old.combo.spokenText)"))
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
