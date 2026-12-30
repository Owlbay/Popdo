import AppWords
import Contracts
import Hotkeys
import KeyDirectory
import SwiftUI

/// 一个可改绑的动作。
struct ShortcutRow: Identifiable, Equatable {
    enum Status: Equatable {
        case unbound, active
        /// 绑定留着但没有生效；`enable` 是打开后就能恢复的组件，整体暂停的没有。恢复模式下原因为 nil，由页顶统一说明。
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
/// 界面内的固定键，只读。同组或同名的几个键并成一行，编号取第一个的。
struct FixedKeyGroup: Identifiable, Equatable {
    struct Row: Identifiable, Equatable { let id: ActionID, title: String; var combos: [KeyCombo] }
    let id: ScopeID
    var title: String, rows: [Row]
}
/// 动作已经不存在、绑定还留着的记录，等用户清理（第 9.5 节）。
struct OrphanShortcut: Identifiable, Equatable { let id: ActionID, combo: KeyCombo }

/// 一次批量修改：先列出结果，确认后才生效，之后逐项说明没成的（CTL-02）。
struct ShortcutBatch: Identifiable {
    enum Kind { case defaults, preset }
    struct Item: Identifiable { let id: ActionID, title: String, symbol: String, old: KeyCombo?, new: KeyCombo?; var failure: String? }
    let id = UUID()
    let kind: Kind
    /// 确认后要改的。预设里已经知道用不了的不在其中。
    let changes: [ActionID: HotkeyBinding?]
    var items: [Item]
    var isDone = false
    /// 能改的项数。
    var count: Int { items.count { $0.failure == nil } }
    var hasWork: Bool { count > 0 }
    var title: String {
        switch kind {
        case .defaults: isDone ? tr("\(items.count - count) 项没有恢复") : tr("恢复默认快捷键")
        case .preset: isDone ? tr("\(items.count - count) 个没有设成") : tr("应用预设快捷键")
        }
    }
}

/// 快捷键的状态与操作。绑定只存在 `HotkeyCenter` 里，这里不另存一份。
/// 只在设置窗口开着时跟随变化；录入随页面结束（见 `KeyCapture`），否则全部全局键会一直停着。
@MainActor @Observable final class ShortcutModel {
    struct Notice: Equatable { let id: ActionID, text: String, isFault: Bool }

    /// 按功能分组，恢复默认以它为单位。
    private(set) var groups: [ShortcutGroup] = []
    private var rowsByID: [ActionID: ShortcutRow] = [:]
    /// 同样的行按类别分组，页面照它显示。
    private(set) var categories: [ShortcutGroup] = []
    /// 固定按键与可改绑动作的次序，由清单定，不会变。不等 `refresh`：快捷键目录也用这两份，那时设置窗口可能一次都没开过。
    @ObservationIgnored private(set) lazy var fixed: [FixedKeyGroup] = fixedKeys()
    @ObservationIgnored private(set) lazy var order: [ActionID] = categorized(features(bindable)).flatMap(\.rows).map(\.id)
    /// 加上没列出的，判断撞上了谁用：快捷键目录与录入时的提示看同一份，点名的界面才相同。
    @ObservationIgnored private(set) lazy var everyFixed: [FixedKey] = fixed.flatMap { group in
        group.rows.map { FixedKey(id: $0.id, title: $0.title, scope: group.id, place: group.title, combos: $0.combos) }
    } + catalog.actions.filter { $0.scope != .global && !$0.isListed }.compactMap { action in
        action.suggestedKey.map { FixedKey(id: action.id, title: action.title, scope: action.scope, place: place(of: action), combos: [$0], isListed: false) }
    }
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
    var selection: ActionID? { didSet { if selection != recorder.recording ?? recorder.failure?.id ?? recorder.reminded { recorder.cancel() } } }
    /// 键盘要操作的那一行。在功能页录入、改了键都可能让选中的行被查找词藏起来，看不见的不能动。
    var target: ActionID? { isVisible(selection) ? selection : nil }
    /// 停在「固定按键」子页。
    var isShowingFixed = false
    /// 要滚到、并把键盘交给它的那一行；页里没有它就回到页头。页面做完就清掉。
    var revealed: ActionID?
    /// 「全部快捷键」面板现在能不能打开：功能关着或没登记时不能。
    private(set) var canOpenMap = false
    /// 「访达右键菜单」那一行写的键，随 `check()` 读到的系统键变。
    private(set) var finderKey = FinderMenuKey.reading
    /// 快捷键目录，由它的登记接上。没接上时只写快捷键中心说得出的原因。
    @ObservationIgnored var directory: (any KeyDirectoryService)?
    /// 去某个组件所在的功能页。和下面一项都由设置窗口接上。
    @ObservationIgnored var openFeature: (ComponentID) -> Void = { _ in }
    /// 重置读不出来的快捷键设置。
    @ObservationIgnored var resetDamaged: () -> Void = {}

    let catalog: Catalog
    private let hotkeys: HotkeyCenter, center: any CommandCenter
    let isRecovering: Bool
    private let readDamaged: () -> Bool
    @ObservationIgnored private var subscriptions: [Subscription] = []
    /// 用不了的建议键。预检要读系统热键表，而会话每次进度都会走到 `refresh`，所以绑定和候选没变就沿用。
    @ObservationIgnored private var blocked: [ActionID: BindFailure] = [:]
    @ObservationIgnored private var checked: (candidates: [ActionID: HotkeyBinding?], bindings: [ActionID: HotkeyBinding])?
    /// 设置时才被系统拒绝的建议键，预检看不出来。占用随时可能解除，关掉设置窗口后不再记着。
    @ObservationIgnored private var refused: [ActionID: BindFailure] = [:]
    /// 目录给的快照，关窗就丢。系统的键只在 `check()` 时读，之后绑定再变都用读到的这一份重判。
    @ObservationIgnored private var snapshot: KeySnapshot?
    /// 目录判为冲突的动作与原因。
    @ObservationIgnored private var conflicts: [ActionID: String] = [:]
    @ObservationIgnored private var checking: Task<Void, Never>?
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
        checking?.cancel(); checking = nil; snapshot = nil; conflicts = [:]; finderKey = .reading
        notice = nil; batch = nil; revealed = nil; checked = nil; refused = [:]
    }
    private func refresh() {
        // 先问目录，下面每一行的状态都要用。
        if let directory {
            let fresh = snapshot.map(directory.refreshingOwn) ?? directory.ownSnapshot()
            snapshot = fresh
            conflicts = fresh.entries.reduce(into: [:]) {
                if case .own(let id) = $1.source, $1.isConflict { $0[id] = fresh.reason(for: $1) }
            }
        }
        let finderKey = FinderMenuKey(snapshot)
        if finderKey != self.finderKey { self.finderKey = finderKey }
        let canOpenMap = center.availability(of: Self.map, kind: .empty, from: .menu) == nil   // 与菜单里有没有这一项同一个判断
        if canOpenMap != self.canOpenMap { self.canOpenMap = canOpenMap }
        let bindable = bindable
        checkSuggestions(bindable.map(\.id))
        let fresh = features(bindable)
        if fresh != groups {
            rowsByID = Dictionary(fresh.flatMap(\.rows).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            groups = fresh
            categories = categorized(fresh)
        }

        let known = Set(bindable.map(\.id))
        let lost = hotkeys.bindings.filter { !known.contains($0.key) }.sorted { $0.key < $1.key }.map { OrphanShortcut(id: $0.key, combo: $0.value.combo) }
        if lost != orphans { orphans = lost }
        let damaged = readDamaged()
        if damaged != isDamaged { isDamaged = damaged }
    }
    private var bindable: [ActionDescriptor] { catalog.actions.filter(hotkeys.isBindable) }
    private func features(_ bindable: [ActionDescriptor]) -> [ShortcutGroup] {
        ([group("host", catalog.host.title, [catalog.host], bindable)] + catalog.plugins.map { group($0.id.rawValue, $0.title, $0.components, bindable) }).filter { !$0.rows.isEmpty }
    }
    /// 没有映射的功能用功能名作组名，排在「其他」之前，与菜单一致。组内按 `placement` 排，相同的保持清单次序。
    /// 宿主自己的排在功能前面，也与菜单一致：它的 `placement` 是给菜单末尾编的号，只在宿主之间比。
    private func categorized(_ features: [ShortcutGroup]) -> [ShortcutGroup] {
        var found: [ShortcutGroup] = ActionCategory.allCases.map { ShortcutGroup(id: Self.groupID($0), title: $0.title, rows: []) }
        for feature in features {
            for row in feature.rows {
                let category = ActionCategory.of(row.id, in: catalog).map(Self.groupID) ?? feature.id
                if let index = found.firstIndex(where: { $0.id == category }) { found[index].rows.append(row) } else {
                    found.insert(ShortcutGroup(id: feature.id, title: feature.title, rows: [row]), at: found.count - 1)
                }
            }
        }
        func place(_ row: (offset: Int, element: ShortcutRow)) -> (Int, Int, Int, Int) {
            let placement = catalog.action(row.element.id)?.placement
            return (row.element.component == .host ? 0 : 1, placement?.tier.rawValue ?? 0, placement?.order ?? 0, row.offset)
        }
        for index in found.indices { found[index].rows = found[index].rows.enumerated().sorted { place($0) < place($1) }.map(\.element) }
        return found.filter { !$0.rows.isEmpty }
    }
    /// 带前缀：没有映射的功能用自己的编号作组编号，可能恰好叫「image」。
    private static func groupID(_ category: ActionCategory) -> String { "category.\(category.rawValue)" }
    private func fixedKeys() -> [FixedKeyGroup] {
        func isTogether(_ row: FixedKeyGroup.Row, _ action: ActionDescriptor) -> Bool {
            let group = catalog.action(row.id)?.keyGroup
            return group == nil && action.keyGroup == nil ? row.title == action.title : group == action.keyGroup
        }
        let order: [ScopeID] = [.searchPanel, .pin, .selection, .canvas]
        var scopes = order.map { FixedKeyGroup(id: $0, title: "", rows: []) }
        for action in catalog.actions where action.scope != .global && action.isListed {
            guard let combo = action.suggestedKey else { continue }
            if !scopes.contains(where: { $0.id == action.scope }) { scopes.append(FixedKeyGroup(id: action.scope, title: "", rows: [])) }
            let index = scopes.firstIndex { $0.id == action.scope }!
            if scopes[index].rows.isEmpty { scopes[index].title = place(of: action) }
            if let row = scopes[index].rows.firstIndex(where: { isTogether($0, action) }) { scopes[index].rows[row].combos.append(combo) } else {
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
        let detail = (isAlone ? [] : [component.title]) + [tr("全局")] + (entries.isEmpty ? [] : [tr("也可从\(Words.list(entries))使用")])
        let status = self.status(of: action.id), suggestion = hotkeys.suggested(for: action.id)
        let failure = status == .unbound && suggestion != nil ? blocked[action.id] ?? refused[action.id] : nil
        return ShortcutRow(id: action.id, title: action.title, symbol: action.symbol, detail: detail.joined(separator: " · "), component: component.id,
                           binding: hotkeys.bindings[action.id], suggestion: suggestion,
                           blocked: failure.map { tr("建议键 \(suggestion?.combo.displayText ?? "")：\(text(for: $0))") }, status: status, canChooseHold: action.triggers.isSuperset(of: [.press, .hold]))
    }
    /// 组件开着、键放开了：用户整体暂停的，或组件说此刻不接受（排除的应用在前台）。两种说法一样。
    private static func isReleased(_ state: BindingState) -> Bool { state == .paused || state == .suspended(.notAccepted) }
    private func status(of id: ActionID) -> ShortcutRow.Status {
        let state = hotkeys.state(of: id)
        if case .conflicted(let reason) = state { return .conflicted(text(for: reason, of: id)) }
        if Self.isReleased(state) { return .paused(tr("已暂停"), enable: nil) }
        if let known = conflicts[id] { return .conflicted(known) }   // 注册着，但系统的快捷键先收到
        if hotkeys.shortcut(for: id) != nil { return .active }
        // 没绑定时也要说清是功能没开，还是只差一个组合键。
        switch center.availability(of: id, kind: nil, from: .hotkey) {
        case .disabled(let component):
            let title = catalog.component(component)?.title ?? component.rawValue
            return isRecovering ? .paused(nil, enable: nil) : .paused(tr("\(title.spaced)未开启"), enable: component)
        case .missing(let capability):
            let providers = catalog.components.filter { $0.provides.contains(capability) }
            let names = Words.either(providers.map(\.title))
            return providers.isEmpty ? .paused(tr("缺少它需要的功能"), enable: nil) : .paused(tr("需要\(names.spacedBefore)"), enable: providers[0].id)
        default: return .unbound
        }
    }

    // MARK: 读取

    func row(_ id: ActionID) -> ShortcutRow? { rowsByID[id] }
    /// 有没有保存过的键按了没用，侧栏据此画三角。与各行写的是同一个判断。
    var hasConflict: Bool { groups.contains { $0.rows.contains { if case .conflicted = $0.status { true } else { false } } } }
    /// 按动作名、别名、功能名或组合键查找。
    var visibleGroups: [ShortcutGroup] {
        if query.isEmpty { return categories }
        return categories.compactMap { group in
            var group = group
            group.rows.removeAll { row in
                let origins = [catalog.plugin(of: row.component).flatMap(catalog.plugin)?.title, catalog.component(row.component)?.title].compactMap(\.self)
                return !matches(catalog.action(row.id), origins: origins, combos: row.binding.map { [$0.combo] } ?? [])
            }
            return group.rows.isEmpty ? nil : group
        }
    }
    var visibleFixed: [FixedKeyGroup] {
        if query.isEmpty { return fixed }
        return fixed.compactMap { group in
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

    /// 换到上一行、下一行，到头就停住；还没选中时从第一行开始。
    func moveSelection(_ step: Int) {
        let ids = visibleGroups.flatMap(\.rows).map(\.id)
        guard let first = ids.first else { return }
        selection = ids.firstIndex { $0 == selection }.map { ids[min(max($0 + step, 0), ids.count - 1)] } ?? first
    }

    // MARK: 从别处来

    /// 页面每次出现时核对一次：别的应用让出来的键随即恢复，查得出是系统哪一项占着的写出名称。读到之前先写现在知道的。
    func check() {
        guard let directory else { return }
        checking?.cancel()
        checking = Task { [weak self] in
            let fresh = await directory.addingSystem(to: self?.snapshot ?? directory.ownSnapshot())
            guard !Task.isCancelled, let self else { return }
            snapshot = fresh
            refresh()
        }
    }
    private static let map: ActionID = "shortcuts.map.show"
    /// 与在菜单栏里点它相同，失败由命令中心统一提示。
    func openMap() {
        recorder.cancel()
        _ = try? center.start(Invocation(action: Self.map, source: .menu))
    }
    /// 停到某个动作那一行，与用户自己选中它一样，不进入录入。页面还没出现时先记着，出现后再滚过去。没有这个动作时什么也不选，停在页头。
    func reveal(_ id: ActionID) {
        recorder.cancel()
        isShowingFixed = false; query = ""
        selection = catalog.action(id).map(hotkeys.isBindable) == true ? id : nil
        revealed = id
    }
    /// 把某个组件的建议键一次设好，先列出哪些用不了、会怎样。没有建议键的组件不弹。
    /// 只换组合：按一下还是按住沿用用户选过的，面板上看不出这一项会变。
    func previewPreset(of component: ComponentID) {
        if !isWatching { refresh() }   // 设置窗口没开时不跟随变化，手上的可能是上次留下的
        let rows = groups.flatMap(\.rows).filter { $0.component == component && $0.suggestion != nil }
        guard !rows.isEmpty else { return }
        recorder.cancel()
        notice = nil
        let preset: [ActionID: HotkeyBinding?] = Dictionary(uniqueKeysWithValues: rows.map { row in
            (row.id, row.suggestion.map { HotkeyBinding($0.combo, hold: row.binding?.hold ?? $0.hold) })
        })
        let failures = hotkeys.preview(preset)
        let items = rows.map { row in
            // 已经设成这个键、却没有注册上的，预检看不出来。
            var known: String? { if case .conflicted(let reason) = row.status, row.binding?.combo == row.suggestion?.combo { reason } else { nil } }
            return ShortcutBatch.Item(id: row.id, title: row.title, symbol: row.symbol, old: row.binding?.combo, new: row.suggestion?.combo,
                                      failure: failures[row.id].map(text) ?? known)
        }
        let usable = Set(items.filter { $0.failure == nil }.map(\.id))
        batch = ShortcutBatch(kind: .preset, changes: preset.filter { usable.contains($0.key) }, items: items)
    }

    // MARK: 录入

    /// 还没绑键时，绑上之后是不是按住。
    func startsHeld(_ id: ActionID) -> Bool { hotkeys.startsHeld(id) }
    func begin(_ id: ActionID) { if row(id) != nil { recorder.begin(id, title(of: id)) } }
    private func record(_ id: ActionID, _ combo: KeyCombo) -> String? {
        change(id, to: HotkeyBinding(combo, hold: hotkeys.bindings[id]?.hold ?? hotkeys.startsHeld(id)))
    }

    // MARK: 单项修改

    func clear(_ id: ActionID) {
        guard let old = hotkeys.bindings[id] else { return }
        recorder.cancel()
        hotkeys.clear(id)
        // 没有对应动作的记录清掉后，那一行也不在了，不必再说。
        if row(id) != nil { report(id, tr("已清除 \(old.combo.spokenText)，菜单和搜索里仍可使用。")) }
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
            report(id, success(binding.combo, for: id))
            return nil
        } catch {
            remember([id: error], of: [id: binding])
            let reason = text(for: error), kept = old.flatMap { $0.combo == binding.combo ? nil : $0.combo }
            report(id, refusal(binding.combo, reason, keeping: kept, for: id), isFault: true)
            return reason
        }
    }
    /// 键帽和行右键共用的菜单。
    func menu(for row: ShortcutRow) -> [[KeyCommand]] {
        let id = row.id
        var first = [KeyCommand.record(id, row.title, isBound: row.binding != nil, in: recorder),
                     KeyCommand(title: tr("恢复默认"), symbol: "arrow.uturn.backward", isEnabled: row.binding != row.suggestion) { [weak self] in self?.restore(id) }]
        if case .conflicted = row.status { first.append(KeyCommand(title: tr("重试"), symbol: "arrow.clockwise") { [weak self] in self?.retry(id) }) }
        let hold = [(tr("按一下"), false), (tr("按住"), true)].map { title, hold in
            KeyCommand(title: title, symbol: "", isEnabled: row.binding != nil, isOn: row.binding?.hold == hold) { [weak self] in self?.setHold(id, hold) }
        }
        return [first] + (row.canChooseHold ? [hold] : []) + [[clearing(id, isEnabled: row.binding != nil)]]
    }
    func clearing(_ id: ActionID, isEnabled: Bool = true) -> KeyCommand {
        KeyCommand(title: tr("清除"), symbol: "xmark", isEnabled: isEnabled) { [weak self] in self?.clear(id) }
    }
    /// 记下哪些建议键刚被系统拒绝，悬停时说明。
    private func remember(_ failures: [ActionID: BindFailure], of changes: [ActionID: HotkeyBinding?]) {
        for (id, binding) in changes where binding == hotkeys.suggested(for: id) {
            if case .rejected = failures[id] { refused[id] = failures[id] } else { refused[id] = nil }
        }
        refresh()
        // 刚查过系统、收下了的键，手上那份却说系统在用：用户在这期间去系统设置里关掉了它，重读一次。
        if changes.keys.contains(where: { conflicts[$0] != nil && hotkeys.state(of: $0) == .active }) { check() }
    }
    /// 设成以后念的话。一种情形一整句，译文才排得开次序。
    private func success(_ combo: KeyCombo, for id: ActionID) -> String {
        let spoken = combo.spokenText, use = combo.commonUse
        guard case .paused(let reason?, _) = status(of: id) else { return use.map { tr("已设为 \(spoken)，常用来\($0)") } ?? tr("已设为 \(spoken)") }
        // 组件开着、只是键放开了的，没有东西可打开。
        if Self.isReleased(hotkeys.state(of: id)) {
            return use.map { tr("已设为 \(spoken)，常用来\($0)，\(reason)，恢复后生效") } ?? tr("已设为 \(spoken)，\(reason)，恢复后生效")
        }
        return use.map { tr("已设为 \(spoken)，常用来\($0)，\(reason)，打开后生效") } ?? tr("已设为 \(spoken)，\(reason)，打开后生效")
    }
    /// 改绑没成时念的话。留着的原键自己也可能没有生效，不能一概说还能用。
    private func refusal(_ combo: KeyCombo, _ reason: String, keeping old: KeyCombo?, for id: ActionID) -> String {
        let spoken = combo.spokenText
        guard let kept = old?.spokenText else { return tr("\(spoken) 没有设成，\(reason)") }
        if case .conflicted = status(of: id) { return tr("\(spoken) 没有设成，\(reason)。原来的 \(kept) 也没有生效") }
        return hotkeys.shortcut(for: id) != nil ? tr("\(spoken) 没有设成，\(reason)。仍使用原来的 \(kept)") : tr("\(spoken) 没有设成，\(reason)。保留原来的 \(kept)")
    }
    private func report(_ id: ActionID, _ text: String, isFault: Bool = false) {
        notice = Notice(id: id, text: text, isFault: isFault)
        KeyRecorder.announce(text)
    }

    // MARK: 批量修改

    /// 恢复默认按功能，与页面上的类别无关；不给就是全部功能。
    func previewDefaults(of group: ShortcutGroup? = nil) {
        let rows = (group.map { [$0] } ?? groups).flatMap(\.rows)
        let changes: [ActionID: HotkeyBinding?] = Dictionary(uniqueKeysWithValues: rows.filter { $0.binding != $0.suggestion }.map { ($0.id, $0.suggestion) })
        guard !changes.isEmpty else { return }
        recorder.cancel()
        notice = nil
        let failures = hotkeys.preview(changes)
        batch = ShortcutBatch(kind: .defaults, changes: changes, items: groups.flatMap(\.rows).compactMap { row in
            guard let new = changes[row.id] else { return nil }
            return .init(id: row.id, title: row.title, symbol: row.symbol, old: row.binding?.combo, new: new?.combo,
                         failure: failures[row.id].map(text))
        })
    }
    /// 失败的留原键并逐项写明；全部成功就直接收起。
    func confirmBatch() {
        guard var batch, !batch.isDone else { return }
        let failures = hotkeys.apply(batch.changes)
        remember(failures, of: batch.changes)
        guard !failures.isEmpty else { self.batch = nil; KeyRecorder.announce(tr("快捷键已更新")); return }
        for index in batch.items.indices where batch.changes.keys.contains(batch.items[index].id) { batch.items[index].failure = failures[batch.items[index].id].map(text) }
        batch.isDone = true
        self.batch = batch
        KeyRecorder.announce(batch.title)
    }

    // MARK: 文字

    private func title(of id: ActionID) -> String { catalog.action(id)?.title ?? tr("已失效的记录 \(String(describing: id))") }
    /// 这个组合为什么没收下。查不全别的应用的占用，所以从不说「没有冲突」，也不猜是谁占着。
    func text(for failure: BindFailure) -> String {
        switch failure {
        case .usedBy(let other): tr("「\(title(of: other))」在用")
        case .fixedKey(let other): tr("「\(catalog.action(other)?.suggestedKey.flatMap(everyFixed.owner)?.place ?? "")」的固定按键")
        case .reservedBySystem, .rejected: tr("组合键不可用")
        case .notAllowed: tr("要带 ⌃、⌥ 或 ⌘")
        }
    }
    /// 保存过的绑定为什么没有生效。与「全部快捷键」面板同一句，都出自目录。
    private func text(for reason: HotkeyRejection, of id: ActionID) -> String {
        if let known = conflicts[id] { return known }
        return switch reason {
        case .occupied: tr("已被占用")
        case .reserved: tr("系统快捷键在用")
        case .system: tr("系统不接受")
        }
    }
    /// 固定按键所在的界面：先看组件自己写的，再查原来的表，都没有就用组件名。
    private func place(of action: ActionDescriptor) -> String {
        let owner = catalog.owner(of: action.id).flatMap(catalog.component)
        return owner?.scopeTitles[action.scope] ?? Self.title(of: action.scope) ?? owner?.title ?? ""
    }
    static func title(of scope: ScopeID) -> String? {
        switch scope {
        case .global: tr("全局")
        case .searchPanel: tr("搜索")
        case .appWindow: tr("设置与编辑窗口")
        case .selection: tr("截图选区")
        case .canvas: tr("编辑")
        case .pin: tr("贴图")
        default: nil
        }
    }
    private static func title(of entry: EntryID) -> (order: Int, text: String)? {
        switch entry {
        case .menu: (0, tr("菜单"))
        case .search: (1, tr("搜索"))
        case .selectionToolbar: (2, tr("截图工具栏"))
        case .editorToolbar: (3, tr("编辑工具栏"))
        case .pinMenu: (4, tr("贴图菜单"))
        case .service: (5, tr("系统服务"))
        case .intake: (6, tr("拖入"))
        default: nil
        }
    }
}

extension KeyCombo {
    /// 查找框里写的是不是这个组合。
    @MainActor func matches(_ query: String) -> Bool { KeyQuery(query).matches(Keystroke(self)) }
}
