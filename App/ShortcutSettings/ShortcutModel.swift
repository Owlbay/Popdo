import Contracts
import Hotkeys
import SwiftUI

/// 一个可改绑的动作。
struct ShortcutRow: Identifiable, Equatable {
    enum Status: Equatable {
        case unbound, active
        /// 绑定留着但没有生效；`enable` 是打开后就能恢复的组件。
        case paused(String, enable: ComponentID?)
        case conflicted(String)
    }
    let id: ActionID, title: String, symbol: String
    /// 作用范围与其他可用入口。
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
    /// 整组是否已经都是默认值。
    var isDefault: Bool { rows.allSatisfy { $0.binding == $0.suggestion } }
}
/// 界面内的固定键，只读。
struct FixedKeyGroup: Identifiable, Equatable {
    struct Row: Identifiable, Equatable { let id: ActionID, title: String, combo: KeyCombo }
    let id: ScopeID, title: String
    var rows: [Row]
}
/// 动作已经不存在、绑定还留着的记录，等用户清理（第 9.5 节）。
struct OrphanShortcut: Identifiable, Equatable { let id: ActionID, combo: KeyCombo }

/// 一次批量修改：先列出结果，确认后才生效，之后逐项说明没成的（CTL-02）。
struct ShortcutBatch: Identifiable {
    struct Item: Identifiable { let id: ActionID, title: String, old: KeyCombo?, new: KeyCombo?; var failure: String? }
    let id = UUID(), title: String
    let changes: [ActionID: HotkeyBinding?]
    var items: [Item]
    var isDone = false
    var hasWork: Bool { items.contains { $0.failure == nil } }
}

/// 「快捷键与入口」的状态与操作。绑定只存在 `HotkeyCenter` 里，这里不另存一份。
/// 只在页面显示时跟随变化；录入也随页面结束，否则全部全局键会一直停着。
@MainActor @Observable final class ShortcutModel {
    struct Notice: Equatable { let id: ActionID, text: String, isFault: Bool }

    private(set) var groups: [ShortcutGroup] = []
    private(set) var fixed: [FixedKeyGroup] = []
    private(set) var orphans: [OrphanShortcut] = []
    private(set) var isDamaged = false
    /// 正在录入的动作。
    private(set) var recording: ActionID?
    /// 已按下、还没松手的组合。
    private(set) var pending: KeyCombo?
    /// 最近一次修改的结果，显示在那一行下面。
    private(set) var notice: Notice?
    var batch: ShortcutBatch?
    var query = "" { didSet { if query != oldValue { cancel(); if !isVisible(selection) { selection = nil } } } }
    var selection: ActionID? { didSet { if selection != recording { cancel() } } }
    /// 去插件中心打开某个组件；nil 为停在列表。由设置窗口接上。
    @ObservationIgnored var openPlugins: (ComponentID?) -> Void = { _ in }

    let catalog: Catalog
    private let hotkeys: HotkeyCenter, center: any CommandCenter
    private let isRecovering: Bool, readDamaged: () -> Bool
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
    }

    // MARK: 跟随变化

    func start() {
        guard !isWatching else { return }
        subscriptions = [center.changes, hotkeys.changes].map { $0.observe { [weak self] in self?.refresh() } }
        refresh()
    }
    func stop() {
        cancel()
        subscriptions = []
        notice = nil; batch = nil; checked = nil; refused = [:]
    }
    private func refresh() {
        let bindable = catalog.actions.filter(hotkeys.isBindable)
        checkSuggestions(bindable.map(\.id))
        var fresh: [ShortcutGroup] = [group("host", catalog.host.title, [catalog.host], bindable)]
        fresh += catalog.plugins.map { group($0.id.rawValue, $0.title, $0.components, bindable) }
        fresh.removeAll { $0.rows.isEmpty }
        if fresh != groups { groups = fresh }

        var scopes: [FixedKeyGroup] = []
        for action in catalog.actions where action.scope != .global {
            guard let combo = action.suggestedKey else { continue }
            let row = FixedKeyGroup.Row(id: action.id, title: action.title, combo: combo)
            if let index = scopes.firstIndex(where: { $0.id == action.scope }) { scopes[index].rows.append(row) } else {
                let owner = catalog.owner(of: action.id).flatMap(catalog.component)?.title ?? ""
                scopes.append(FixedKeyGroup(id: action.scope, title: Self.title(of: action.scope) ?? owner, rows: [row]))
            }
        }
        if scopes != fixed { fixed = scopes }

        let known = Set(bindable.map(\.id))
        let lost = hotkeys.bindings.filter { !known.contains($0.key) }.sorted { $0.key < $1.key }.map { OrphanShortcut(id: $0.key, combo: $0.value.combo) }
        if lost != orphans { orphans = lost }
        let damaged = readDamaged()
        if damaged != isDamaged { isDamaged = damaged }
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
                           blocked: failure.map { "建议的 \(text(for: $0, suggestion?.combo))请另外录入一个。" }, status: status, canChooseHold: action.triggers.isSuperset(of: [.press, .hold]))
    }
    private func status(of id: ActionID) -> ShortcutRow.Status {
        let state = hotkeys.state(of: id)
        if case .conflicted(let reason) = state { return .conflicted(Self.text(for: reason)) }
        if hotkeys.shortcut(for: id) != nil { return .active }
        // 没绑定时也要说清是功能没开，还是只差一个组合键。
        switch center.availability(of: id, kind: nil, from: .hotkey) {
        case .disabled(let component):
            let title = catalog.component(component)?.title ?? component.rawValue
            return isRecovering ? .paused("恢复模式中暂停", enable: nil) : .paused("「\(title)」已关闭", enable: component)
        case .missing(let capability):
            let providers = catalog.components.filter { $0.provides.contains(capability) }
            return providers.isEmpty ? .paused("缺少它需要的功能", enable: nil)
                : .paused("需要「\(providers.map(\.title).joined(separator: "」或「"))」", enable: providers[0].id)
        default: return .unbound
        }
    }

    // MARK: 读取

    func row(_ id: ActionID) -> ShortcutRow? { groups.lazy.flatMap(\.rows).first { $0.id == id } }
    /// 按名称、插件或组合键查找。
    var visibleGroups: [ShortcutGroup] {
        groups.compactMap { group in
            var group = group
            group.rows.removeAll { row in
                let origins = [group.title, catalog.component(row.component)?.title].compactMap(\.self)
                return !matches(catalog.action(row.id), origins: origins, combo: row.binding?.combo)
            }
            return group.rows.isEmpty ? nil : group
        }
    }
    var visibleFixed: [FixedKeyGroup] {
        fixed.compactMap { group in
            var group = group
            group.rows.removeAll { !matches(catalog.action($0.id), origins: [group.title], combo: $0.combo) }
            return group.rows.isEmpty ? nil : group
        }
    }
    private func isVisible(_ id: ActionID?) -> Bool { id == nil || visibleGroups.contains { $0.rows.contains { $0.id == id } } }
    private func matches(_ action: ActionDescriptor?, origins: [String], combo: KeyCombo?) -> Bool {
        guard let action else { return false }
        return !CommandSearch.rank([action, ActionDescriptor(id: "", title: "", aliases: origins)], query: query).isEmpty || combo?.matches(query) == true
    }
    /// 还没绑定、现在就能用的建议键。
    var suggestions: [ShortcutRow] { groups.flatMap(\.rows).filter { $0.status == .unbound && $0.suggestion != nil && $0.blocked == nil } }

    /// 从插件详情过来：清掉查找词，选中那个组件的第一个动作。
    func locate(_ component: ComponentID) {
        query = ""
        selection = catalog.component(component)?.actions.first(where: hotkeys.isBindable)?.id
    }

    // MARK: 录入

    func begin(_ id: ActionID) {
        guard row(id) != nil else { return }
        cancel()
        notice = nil
        recording = id   // 先于 selection：换选中行会取消别的录入
        selection = id
        hotkeys.isRecording = true
        announce("正在录入「\(title(of: id))」的快捷键。按下新的组合键，Esc 取消，删除键清除。")
    }
    /// 结束录入，什么也不改。
    func cancel() {
        guard recording != nil else { return }
        recording = nil; pending = nil; notice = nil   // 说的是刚才没录成的那个组合，不再相关
        hotkeys.isRecording = false
    }
    /// 按下。真正改绑要等松手：此刻就注册的话，手还没离开，这一下可能又被当成新热键执行一次。
    func press(_ combo: KeyCombo) {
        guard let id = recording else { return }
        switch combo {
        case KeyCombo(53): cancel()                                                // Esc
        case KeyCombo(51), KeyCombo(117): cancel(); clear(id)                      // 两种删除键
        default: pending = combo
        }
    }
    /// 主键松开，或修饰键松开了一部分。按着 ⌘ 时系统不送主键的松开，所以两种都认。
    func release() {
        guard let id = recording, let combo = pending else { return }
        pending = nil
        let hold = hotkeys.bindings[id]?.hold ?? (catalog.action(id)?.triggers.contains(.press) == false)
        change(id, to: HotkeyBinding(combo, hold: hold))
        if !hotkeys.isRecording { recording = nil }   // 没过检查时录入继续，可以直接再按一个
    }

    // MARK: 单项修改

    func clear(_ id: ActionID) {
        guard let old = hotkeys.bindings[id] else { return }
        cancel()
        hotkeys.clear(id)
        // 没有对应动作的记录清掉后，那一行也不在了，不必再说。
        if row(id) != nil { report(id, "已清除 \(old.combo.displayText)，菜单和搜索里仍可使用。") }
    }
    func restore(_ id: ActionID) {
        cancel()
        if let binding = hotkeys.suggested(for: id) { change(id, to: binding) } else { clear(id) }
    }
    /// 冲突的组合再试一次。
    func retry(_ id: ActionID) { if let binding = hotkeys.bindings[id] { cancel(); change(id, to: binding) } }
    func setHold(_ id: ActionID, _ hold: Bool) {
        guard var binding = hotkeys.bindings[id] else { return }
        cancel()
        binding.hold = hold
        change(id, to: binding)
    }
    private func change(_ id: ActionID, to binding: HotkeyBinding) {
        let old = hotkeys.bindings[id]
        do throws(BindFailure) {
            try hotkeys.bind(id, to: binding)
            remember([:], of: [id: binding])
            let reminder = switch status(of: id) { case .paused(let reason, _): "，\(reason)，打开后生效"; default: "" }
            report(id, "已设为 \(binding.combo.displayText)\(reminder)。")
        } catch {
            remember([id: error], of: [id: binding])
            let kept = old.map { $0.combo == binding.combo ? "" : fate(of: $0.combo, for: id) } ?? ""
            report(id, "\(text(for: error, binding.combo))\(kept)", isFault: true)
        }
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
        if case .conflicted = hotkeys.state(of: id) { return "原来的 \(old.displayText) 也没有生效。" }
        return hotkeys.shortcut(for: id) != nil ? "仍使用原来的 \(old.displayText)。" : "保留原来的 \(old.displayText)。"
    }
    private func report(_ id: ActionID, _ text: String, isFault: Bool = false) {
        notice = Notice(id: id, text: text, isFault: isFault)
        announce(text)
    }
    private func announce(_ text: String) { AccessibilityNotification.Announcement(text).post() }

    // MARK: 批量修改

    func previewSuggestions() {
        propose("采用建议的快捷键", Dictionary(uniqueKeysWithValues: suggestions.map { ($0.id, $0.suggestion) }))
    }
    func previewDefaults(of group: ShortcutGroup) {
        propose("把「\(group.title)」的快捷键恢复为默认",
                Dictionary(uniqueKeysWithValues: group.rows.filter { $0.binding != $0.suggestion }.map { ($0.id, $0.suggestion) }))
    }
    private func propose(_ title: String, _ changes: [ActionID: HotkeyBinding?]) {
        guard !changes.isEmpty else { return }
        cancel()
        notice = nil
        let failures = hotkeys.preview(changes)
        batch = ShortcutBatch(title: title, changes: changes, items: groups.flatMap(\.rows).compactMap { row in
            guard let new = changes[row.id] else { return nil }
            return .init(id: row.id, title: row.title, old: row.binding?.combo, new: new?.combo,
                         failure: failures[row.id].map { text(for: $0, new?.combo) })
        })
    }
    /// 失败的留原键并逐项写明；全部成功就直接收起。
    func confirmBatch() {
        guard var batch, !batch.isDone else { return }
        let failures = hotkeys.apply(batch.changes)
        remember(failures, of: batch.changes)
        guard !failures.isEmpty else { self.batch = nil; announce("快捷键已更新"); return }
        for index in batch.items.indices { batch.items[index].failure = failures[batch.items[index].id].map { text(for: $0, batch.items[index].new) } }
        batch.isDone = true
        self.batch = batch
    }

    // MARK: 文字

    private func title(of id: ActionID) -> String { catalog.action(id)?.title ?? "已失效的记录 \(id)" }
    /// 只说这个组合为什么不行。查不全别的应用的占用，所以从不说「没有冲突」。
    private func text(for failure: BindFailure, _ combo: KeyCombo?) -> String {
        let key = combo?.displayText ?? ""
        return switch failure {
        case .usedBy(let other): "\(key) 已经用于「\(title(of: other))」。"
        case .reservedBySystem: "\(key) 是系统正在使用的快捷键。"
        case .fixedKey(let other): "\(key) 是「\(catalog.action(other).flatMap { Self.title(of: $0.scope) } ?? "界面")」里「\(title(of: other))」的固定按键。"
        case .rejected(let reason): "\(key) \(Self.text(for: reason))。"
        case .notAllowed: "\(key) 不能用作全局快捷键，请加上 ⌘、⌥ 或 ⌃，或改用功能键。"
        }
    }
    private static func text(for reason: HotkeyRejection) -> String {
        switch reason {
        case .occupied: "不可用，可能已被其他应用占用"
        case .reserved: "现在是系统快捷键或固定按键，不能再用"
        case .system(let code): "没有注册成功（系统代码 \(code)）"
        }
    }
    static func title(of scope: ScopeID) -> String? {
        switch scope {
        case .global: "全局"
        case .searchPanel: "搜索面板"
        case .appWindow: "MacToolkit 窗口"
        case .selection: "截图选区"
        case .canvas: "标注画布"
        default: nil
        }
    }
    private static func title(of entry: EntryID) -> (order: Int, text: String)? {
        switch entry {
        case .menu: (0, "菜单")
        case .search: (1, "搜索")
        case .selectionToolbar: (2, "截图工具栏")
        case .editorToolbar: (3, "标注工具栏")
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
