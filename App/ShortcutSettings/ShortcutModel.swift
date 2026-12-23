import Contracts
import Hotkeys
import SwiftUI

/// 一个可改绑的动作。
struct ShortcutRow: Identifiable, Equatable {
    enum Status: Equatable {
        case unbound, active
        /// 绑定留着但没有生效；`enable` 是打开后就能恢复的组件。恢复模式下原因为 nil，由页顶统一说明。
        case paused(String?, enable: ComponentID?)
        case conflicted(String)
    }
    let id: ActionID, title: String, symbol: String
    /// 作用范围与其他可用入口，只在悬停提示和旁白里。
    let detail: String
    let component: ComponentID
    let binding: HotkeyBinding?, suggestion: HotkeyBinding?
    /// 还没绑定、建议键又用不了时的原因。
    let blocked: String?
    let status: Status
    /// 按一下和按住都支持，由用户选。
    let canChooseHold: Bool
}
struct ShortcutGroup: Identifiable, Equatable {
    let id: String, title: String
    var rows: [ShortcutRow]
    /// 是否已经都是默认值。
    var isDefault: Bool { rows.allSatisfy { $0.binding == $0.suggestion } }
}
/// 界面内的固定键，只读。同名的几个键并成一行，编号取第一个的。
struct FixedKeyGroup: Identifiable, Equatable {
    struct Row: Identifiable, Equatable { let id: ActionID, title: String; var combos: [KeyCombo] }
    let id: ScopeID, title: String
    var rows: [Row]
}
/// 动作已经不存在、绑定还留着的记录，等用户清理（第 9.5 节）。
struct OrphanShortcut: Identifiable, Equatable { let id: ActionID, combo: KeyCombo }

/// 一次批量修改：先列出结果，确认后才生效，之后逐项说明没成的（CTL-02）。
struct ShortcutBatch: Identifiable {
    struct Item: Identifiable { let id: ActionID, title: String, old: KeyCombo?, new: KeyCombo?; var failure: String? }
    let id = UUID()
    /// 「恢复」或「采用」，写在按钮和结果里。
    let verb: String
    let changes: [ActionID: HotkeyBinding?]
    var items: [Item]
    var isDone = false
    /// 能改的项数。
    var count: Int { items.count { $0.failure == nil } }
    var hasWork: Bool { count > 0 }
    var title: String { isDone ? "\(items.count - count) 项没有\(verb)" : "\(verb)默认快捷键" }
}

/// 快捷键的状态与操作。绑定只存在 `HotkeyCenter` 里，这里不另存一份。
/// 只在页面显示时跟随变化；录入随页面结束（见 `KeyCapture`），否则全部全局键会一直停着。
@MainActor @Observable final class ShortcutModel {
    struct Notice: Equatable { let id: ActionID, text: String, isFault: Bool }

    /// 按功能分组，恢复默认以它为单位。
    private(set) var groups: [ShortcutGroup] = []
    /// 同样的行按类别分组，页面照它显示。
    private(set) var categories: [ShortcutGroup] = []
    private(set) var fixed: [FixedKeyGroup] = []
    private(set) var orphans: [OrphanShortcut] = []
    private(set) var isDamaged = false
    /// 键帽共用的录入状态。录到的组合在这里立即绑定。
    let recorder = KeyRecorder()
    var recording: ActionID? { recorder.recording }
    var pending: KeyCombo? { recorder.pending }
    /// 最近一次修改后旁白念的话。界面上只有没录成时的短原因。
    private(set) var notice: Notice?
    var batch: ShortcutBatch?
    var query = "" { didSet { if query != oldValue { recorder.cancel(); if !isVisible(selection) { selection = nil } } } }
    var selection: ActionID? { didSet { if selection != recorder.recording ?? recorder.failure?.id { recorder.cancel() } } }
    /// 去打开某个组件；nil 为停在列表。由设置窗口接上。
    @ObservationIgnored var openPlugins: (ComponentID?) -> Void = { _ in }

    let catalog: Catalog
    private let hotkeys: HotkeyCenter, center: any CommandCenter
    let isRecovering: Bool
    private let readDamaged: () -> Bool
    @ObservationIgnored private var subscriptions: [Subscription] = []
    /// 用不了的建议键。预检要读系统热键表，而会话每次进度都会走到 `refresh`，所以绑定和候选没变就沿用。
    @ObservationIgnored private var blocked: [ActionID: BindFailure] = [:]
    @ObservationIgnored private var checked: (candidates: [ActionID: HotkeyBinding?], bindings: [ActionID: HotkeyBinding])?
    /// 采用时才被系统拒绝的建议键，预检看不出来。占用随时可能解除，离开这一页后再重新推荐。
    @ObservationIgnored private var refused: [ActionID: BindFailure] = [:]
    var isWatching: Bool { !subscriptions.isEmpty }

    init(hotkeys: HotkeyCenter, center: any CommandCenter, isRecovering: Bool, isDamaged: @escaping () -> Bool) {
        self.hotkeys = hotkeys; self.center = center; self.isRecovering = isRecovering; readDamaged = isDamaged
        catalog = center.catalog
        recorder.onRecording = { [weak self] id in
            if let id { self?.selection = id }
            self?.hotkeys.isRecording = id != nil
        }
        recorder.record = { [weak self] id, combo in self?.record(id, combo) }
        recorder.clear = { [weak self] in self?.clear($0) }
    }

    // MARK: 跟随变化

    func start() {
        guard !isWatching else { return }
        subscriptions = [center.changes, hotkeys.changes].map { $0.observe { [weak self] in self?.refresh() } }
        refresh()
    }
    func stop() {
        recorder.cancel()
        subscriptions = []
        notice = nil; batch = nil; checked = nil; refused = [:]
    }
    private func refresh() {
        let bindable = catalog.actions.filter(hotkeys.isBindable)
        checkSuggestions(bindable.map(\.id))
        var fresh: [ShortcutGroup] = [group("host", catalog.host.title, [catalog.host], bindable)]
        fresh += catalog.plugins.map { group($0.id.rawValue, $0.title, $0.components, bindable) }
        fresh.removeAll { $0.rows.isEmpty }
        if fresh != groups { groups = fresh; categories = categorized(fresh) }
        if fixed.isEmpty { fixed = fixedKeys() }   // 清单不会变

        let known = Set(bindable.map(\.id))
        let lost = hotkeys.bindings.filter { !known.contains($0.key) }.sorted { $0.key < $1.key }.map { OrphanShortcut(id: $0.key, combo: $0.value.combo) }
        if lost != orphans { orphans = lost }
        let damaged = readDamaged()
        if damaged != isDamaged { isDamaged = damaged }
    }
    /// 没有映射的功能用功能名作组名，排在「其他」之前，与菜单一致。组内按 `placement` 排，相同的保持清单次序。
    private func categorized(_ features: [ShortcutGroup]) -> [ShortcutGroup] {
        var found: [ShortcutGroup] = ActionCategory.allCases.map { ShortcutGroup(id: $0.rawValue, title: $0.rawValue, rows: []) }
        for feature in features {
            for row in feature.rows {
                let category = ActionCategory.of(row.id, in: catalog)?.rawValue
                if let index = found.firstIndex(where: { $0.id == category ?? feature.id }) { found[index].rows.append(row) } else {
                    found.insert(ShortcutGroup(id: feature.id, title: feature.title, rows: [row]), at: found.count - 1)
                }
            }
        }
        func place(_ row: (offset: Int, element: ShortcutRow)) -> (Int, Int, Int) {
            let placement = catalog.action(row.element.id)?.placement
            return (placement?.tier.rawValue ?? 0, placement?.order ?? 0, row.offset)
        }
        for index in found.indices { found[index].rows = found[index].rows.enumerated().sorted { place($0) < place($1) }.map(\.element) }
        return found.filter { !$0.rows.isEmpty }
    }
    private func fixedKeys() -> [FixedKeyGroup] {
        let order: [ScopeID] = [.searchPanel, .pin, .selection, .canvas]
        var scopes = order.map { FixedKeyGroup(id: $0, title: Self.title(of: $0) ?? "", rows: []) }
        for action in catalog.actions where action.scope != .global && action.isListed {
            guard let combo = action.suggestedKey else { continue }
            let index = scopes.firstIndex { $0.id == action.scope } ?? {
                scopes.append(FixedKeyGroup(id: action.scope, title: place(of: action), rows: []))
                return scopes.count - 1
            }()
            if let row = scopes[index].rows.firstIndex(where: { $0.title == action.title }) { scopes[index].rows[row].combos.append(combo) } else {
                scopes[index].rows.append(.init(id: action.id, title: action.title, combos: [combo]))
            }
        }
        return scopes.filter { !$0.rows.isEmpty }
    }
    private func checkSuggestions(_ ids: [ActionID]) {
        var candidates: [ActionID: HotkeyBinding?] = [:]
        for id in ids where status(of: id) == .unbound { if let key = hotkeys.suggested(for: id) { candidates[id] = key } }
        if let checked, checked.candidates == candidates, checked.bindings == hotkeys.bindings { return }
        checked = (candidates, hotkeys.bindings)
        blocked = hotkeys.preview(candidates)
    }
    private func group(_ id: String, _ title: String, _ components: [ComponentManifest], _ bindable: [ActionDescriptor]) -> ShortcutGroup {
        ShortcutGroup(id: id, title: title, rows: components.flatMap { component in
            component.actions.filter { action in bindable.contains { $0.id == action.id } }.map { row(for: $0, of: component, isAlone: components.count == 1) }
        })
    }
    private func row(for action: ActionDescriptor, of component: ComponentManifest, isAlone: Bool) -> ShortcutRow {
        let entries = action.entries.subtracting([.hotkey]).compactMap(Self.title(of:)).sorted { $0.order < $1.order }.map(\.text)
        let detail = (isAlone ? [] : [component.title]) + ["全局"] + (entries.isEmpty ? [] : ["也可从\(entries.joined(separator: "、"))使用"])
        let status = self.status(of: action.id), suggestion = hotkeys.suggested(for: action.id)
        let failure = status == .unbound && suggestion != nil ? blocked[action.id] ?? refused[action.id] : nil
        return ShortcutRow(id: action.id, title: action.title, symbol: action.symbol, detail: detail.joined(separator: " · "), component: component.id,
                           binding: hotkeys.bindings[action.id], suggestion: suggestion,
                           blocked: failure.map { "建议键 \(suggestion?.combo.displayText ?? "")：\(text(for: $0))" }, status: status, canChooseHold: action.triggers.isSuperset(of: [.press, .hold]))
    }
    private func status(of id: ActionID) -> ShortcutRow.Status {
        let state = hotkeys.state(of: id)
        if case .conflicted(let reason) = state { return .conflicted(text(for: reason, of: id)) }
        if hotkeys.shortcut(for: id) != nil { return .active }
        // 没绑定时也要说清是功能没开，还是只差一个组合键。
        switch center.availability(of: id, kind: nil, from: .hotkey) {
        case .disabled(let component):
            let title = catalog.component(component)?.title ?? component.rawValue
            return isRecovering ? .paused(nil, enable: nil) : .paused("\(title)未开启", enable: component)
        case .missing(let capability):
            let providers = catalog.components.filter { $0.provides.contains(capability) }
            return providers.isEmpty ? .paused("缺少它需要的功能", enable: nil)
                : .paused("需要\(providers.map(\.title).joined(separator: "或"))", enable: providers[0].id)
        default: return .unbound
        }
    }

    // MARK: 读取

    func row(_ id: ActionID) -> ShortcutRow? { groups.lazy.flatMap(\.rows).first { $0.id == id } }
    /// 按动作名、别名、功能名或组合键查找。
    var visibleGroups: [ShortcutGroup] {
        categories.compactMap { group in
            var group = group
            group.rows.removeAll { row in
                let origins = [catalog.plugin(of: row.component).flatMap(catalog.plugin)?.title, catalog.component(row.component)?.title].compactMap(\.self)
                return !matches(catalog.action(row.id), origins: origins, combos: row.binding.map { [$0.combo] } ?? [])
            }
            return group.rows.isEmpty ? nil : group
        }
    }
    var visibleFixed: [FixedKeyGroup] {
        fixed.compactMap { group in
            var group = group
            group.rows.removeAll { !matches(catalog.action($0.id), origins: [group.title], combos: $0.combos) }
            return group.rows.isEmpty ? nil : group
        }
    }
    private func isVisible(_ id: ActionID?) -> Bool { id == nil || visibleGroups.contains { $0.rows.contains { $0.id == id } } }
    private func matches(_ action: ActionDescriptor?, origins: [String], combos: [KeyCombo]) -> Bool {
        guard let action else { return false }
        return !CommandSearch.rank([action, ActionDescriptor(id: "", title: "", aliases: origins)], query: query).isEmpty || combos.contains { $0.matches(query) }
    }
    /// 还没绑定、现在就能用的建议键。
    var suggestions: [ShortcutRow] { groups.flatMap(\.rows).filter { $0.status == .unbound && $0.suggestion != nil && $0.blocked == nil } }

    /// 换到上一行、下一行，到头就停住；还没选中时从第一行开始。
    func moveSelection(_ step: Int) {
        let ids = visibleGroups.flatMap(\.rows).map(\.id)
        guard let first = ids.first else { return }
        selection = ids.firstIndex { $0 == selection }.map { ids[min(max($0 + step, 0), ids.count - 1)] } ?? first
    }
    /// 从功能详情过来：清掉查找词，选中那个组件的第一个动作。
    func locate(_ component: ComponentID) {
        query = ""
        selection = catalog.component(component)?.actions.first(where: hotkeys.isBindable)?.id
    }

    // MARK: 录入

    func begin(_ id: ActionID) { if row(id) != nil { recorder.begin(id, title(of: id)) } }
    private func record(_ id: ActionID, _ combo: KeyCombo) -> String? {
        change(id, to: HotkeyBinding(combo, hold: hotkeys.bindings[id]?.hold ?? (catalog.action(id)?.triggers.contains(.press) == false)))
    }

    // MARK: 单项修改

    func clear(_ id: ActionID) {
        guard let old = hotkeys.bindings[id] else { return }
        recorder.cancel()
        hotkeys.clear(id)
        // 没有对应动作的记录清掉后，那一行也不在了，不必再说。
        if row(id) != nil { report(id, "已清除 \(old.combo.spokenText)，菜单和搜索里仍可使用。") }
    }
    func restore(_ id: ActionID) {
        recorder.cancel()
        guard let binding = hotkeys.suggested(for: id) else { return clear(id) }
        guard let reason = change(id, to: binding), binding.combo != hotkeys.bindings[id]?.combo else { return }
        selection = id
        recorder.fail(id, binding.combo, reason)
    }
    /// 失效的组合再试一次。
    func retry(_ id: ActionID) { if let binding = hotkeys.bindings[id] { recorder.cancel(); _ = change(id, to: binding) } }
    func setHold(_ id: ActionID, _ hold: Bool) {
        guard var binding = hotkeys.bindings[id] else { return }
        recorder.cancel()
        binding.hold = hold
        _ = change(id, to: binding)
    }
    /// 立即绑定。没绑成时原来的绑定不变，返回短原因。
    private func change(_ id: ActionID, to binding: HotkeyBinding) -> String? {
        let old = hotkeys.bindings[id]
        do throws(BindFailure) {
            try hotkeys.bind(id, to: binding)
            remember([:], of: [id: binding])
            let reminder = switch status(of: id) { case .paused(let reason?, _): "，\(reason)，打开后生效"; default: "" }
            report(id, "已设为 \(binding.combo.spokenText)\(reminder)")
            return nil
        } catch {
            remember([id: error], of: [id: binding])
            let reason = text(for: error), kept = old.map { $0.combo == binding.combo ? "" : fate(of: $0.combo, for: id) } ?? ""
            report(id, "\(binding.combo.spokenText) 没有设成，\(reason)\(kept)", isFault: true)
            return reason
        }
    }
    /// 键帽和行右键共用的菜单。
    func menu(for row: ShortcutRow) -> [[KeyCommand]] {
        let id = row.id
        var first = [KeyCommand.record(id, row.title, isBound: row.binding != nil, in: recorder),
                     KeyCommand(title: "恢复默认", symbol: "arrow.uturn.backward", isEnabled: row.binding != row.suggestion) { [weak self] in self?.restore(id) }]
        if case .conflicted = row.status { first.append(KeyCommand(title: "重试", symbol: "arrow.clockwise") { [weak self] in self?.retry(id) }) }
        let hold = [("按一下", false), ("按住", true)].map { title, hold in
            KeyCommand(title: title, symbol: "", isEnabled: row.binding != nil, isOn: row.binding?.hold == hold) { [weak self] in self?.setHold(id, hold) }
        }
        return [first] + (row.canChooseHold ? [hold] : []) + [[clearing(id, isEnabled: row.binding != nil)]]
    }
    func clearing(_ id: ActionID, isEnabled: Bool = true) -> KeyCommand {
        KeyCommand(title: "清除", symbol: "xmark", isEnabled: isEnabled) { [weak self] in self?.clear(id) }
    }
    /// 记下哪些建议键刚被系统拒绝，免得一直催用户去采用。
    private func remember(_ failures: [ActionID: BindFailure], of changes: [ActionID: HotkeyBinding?]) {
        for (id, binding) in changes where binding == hotkeys.suggested(for: id) {
            if case .rejected = failures[id] { refused[id] = failures[id] } else { refused[id] = nil }
        }
        refresh()
    }
    /// 改绑失败后留着的原键现在怎样。它自己也可能没有生效，不能一概说还能用。
    private func fate(of old: KeyCombo, for id: ActionID) -> String {
        if case .conflicted = hotkeys.state(of: id) { return "。原来的 \(old.spokenText) 也没有生效" }
        return hotkeys.shortcut(for: id) != nil ? "。仍使用原来的 \(old.spokenText)" : "。保留原来的 \(old.spokenText)"
    }
    private func report(_ id: ActionID, _ text: String, isFault: Bool = false) {
        notice = Notice(id: id, text: text, isFault: isFault)
        KeyRecorder.announce(text)
    }

    // MARK: 批量修改

    func previewSuggestions() {
        propose("采用", Dictionary(uniqueKeysWithValues: suggestions.map { ($0.id, $0.suggestion) }))
    }
    /// 恢复默认按功能，与页面上的类别无关；不给就是全部功能。
    func previewDefaults(of group: ShortcutGroup? = nil) {
        let rows = (group.map { [$0] } ?? groups).flatMap(\.rows)
        propose("恢复", Dictionary(uniqueKeysWithValues: rows.filter { $0.binding != $0.suggestion }.map { ($0.id, $0.suggestion) }))
    }
    private func propose(_ verb: String, _ changes: [ActionID: HotkeyBinding?]) {
        guard !changes.isEmpty else { return }
        recorder.cancel()
        notice = nil
        let failures = hotkeys.preview(changes)
        batch = ShortcutBatch(verb: verb, changes: changes, items: groups.flatMap(\.rows).compactMap { row in
            guard let new = changes[row.id] else { return nil }
            return .init(id: row.id, title: row.title, old: row.binding?.combo, new: new?.combo,
                         failure: failures[row.id].map(text))
        })
    }
    /// 失败的留原键并逐项写明；全部成功就直接收起。
    func confirmBatch() {
        guard var batch, !batch.isDone else { return }
        let failures = hotkeys.apply(batch.changes)
        remember(failures, of: batch.changes)
        guard !failures.isEmpty else { self.batch = nil; KeyRecorder.announce("快捷键已更新"); return }
        for index in batch.items.indices { batch.items[index].failure = failures[batch.items[index].id].map(text) }
        batch.isDone = true
        self.batch = batch
        KeyRecorder.announce(batch.title)
    }

    // MARK: 文字

    private func title(of id: ActionID) -> String { catalog.action(id)?.title ?? "已失效的记录 \(id)" }
    /// 这个组合为什么没收下。查不全别的应用的占用，所以从不说「没有冲突」，也不猜是谁占着。
    private func text(for failure: BindFailure) -> String {
        switch failure {
        case .usedBy(let other): "「\(title(of: other))」在用"
        case .fixedKey(let other): "「\(catalog.action(other).map(place) ?? "")」的固定按键"
        case .reservedBySystem, .rejected: "组合键不可用"
        case .notAllowed: "要带 ⌃、⌥ 或 ⌘"
        }
    }
    /// 保存过的绑定为什么没有生效。
    private func text(for reason: HotkeyRejection, of id: ActionID) -> String {
        switch reason {
        case .occupied: return "已被占用"
        case .reserved:
            // 后来新增的固定按键也会落到这里，那时不能说是系统在用。
            let combo = hotkeys.bindings[id]?.combo
            return catalog.actions.first { $0.scope != .global && $0.suggestedKey == combo }.map { text(for: .fixedKey($0.id)) } ?? "系统快捷键在用"
        case .system: return "系统不接受"
        }
    }
    /// 固定按键所在的界面；没有专门名称的用组件名。
    private func place(of action: ActionDescriptor) -> String {
        Self.title(of: action.scope) ?? catalog.owner(of: action.id).flatMap(catalog.component)?.title ?? ""
    }
    static func title(of scope: ScopeID) -> String? {
        switch scope {
        case .global: "全局"
        case .searchPanel: "搜索"
        case .appWindow: "设置与编辑窗口"
        case .selection: "截图选区"
        case .canvas: "编辑"
        case .pin: "贴图"
        default: nil
        }
    }
    private static func title(of entry: EntryID) -> (order: Int, text: String)? {
        switch entry {
        case .menu: (0, "菜单")
        case .search: (1, "搜索")
        case .selectionToolbar: (2, "截图工具栏")
        case .editorToolbar: (3, "编辑工具栏")
        case .pinMenu: (4, "贴图菜单")
        case .service: (5, "系统服务")
        case .intake: (6, "拖入")
        default: nil
        }
    }
}

extension KeyCombo {
    /// 查找框里写的是不是这个组合。认 ⌃⌘S，也认 ctrl+cmd+s、control command s、cmd+回车；只写修饰键时，含它们的都算。
    @MainActor func matches(_ query: String) -> Bool {
        var text = query.lowercased(), wanted: Modifiers = []
        let names: [(Modifiers, [String])] = [
            (.control, ["control", "ctrl", "⌃"]), (.option, ["option", "opt", "alt", "⌥"]),
            (.shift, ["shift", "⇧"]), (.command, ["command", "cmd", "⌘"]),
        ]
        for (modifier, words) in names {
            for word in words where text.contains(word) { wanted.insert(modifier); text = text.replacingOccurrences(of: word, with: " ") }
        }
        var key = text.filter { !$0.isWhitespace && $0 != "+" }
        if key.count > 1 { key.removeAll { $0 == "-" } }   // cmd-s 里是连接号，⌘- 里是按键
        let isSame = searchNames.contains(key) || key.hasSuffix("键") && searchNames.contains(String(key.dropLast()))   // 回车键
        // 单个字母更可能是在按名称找，要写了修饰键才当按键。
        if wanted.isEmpty { return (key.count > 1 || isNamedKey) && isSame }
        return modifiers.isSuperset(of: wanted) && (key.isEmpty || isSame)
    }
}
