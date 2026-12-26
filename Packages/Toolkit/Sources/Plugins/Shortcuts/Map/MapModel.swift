import Contracts
import Foundation
import KeyDirectory
import Observation
import Words

/// 面板的状态：读到了什么、在查什么、选中哪一行、滚到哪里。一次打开一份，收起就丢。
@MainActor @Observable final class MapModel {
    /// 要列表滚到哪里。编号不同就是新的一次。
    struct Scroll: Equatable { var y: CGFloat = 0, turn = 0 }
    private enum Step { case system, menu }

    private(set) var items: [MapItem] = []
    private(set) var selection: MapItem.ID?
    private(set) var query = ""
    /// 「按键查找」收到的键。有它就没有字，查的是它。
    private(set) var key: Keystroke?
    /// 正在等按键。
    private(set) var isListening = false
    private(set) var scroll = Scroll()
    private(set) var snapshot: KeySnapshot?
    let front: FrontApp?

    @ObservationIgnored var onExpand: (Set<MapGroup>) -> Void = { _ in }
    @ObservationIgnored var onGo: (Destination) -> Void = { _ in }
    /// 开始等按键之前。面板在这里确认自己拿着键盘，没有就不开始。
    @ObservationIgnored var willListen: () -> Bool = { true }
    /// Popdo 的全局键撤着的凭据，放掉就恢复。
    @ObservationIgnored private var pause: Subscription?
    private let directory: any KeyDirectoryService, gate: (any PermissionGate)?, shortcuts: (any Shortcuts)?, canReveal: Bool
    private var expanded: Set<MapGroup>
    /// 查找时各组都展开，用户再收起的只管这一次查找，不记住。
    private var folded: Set<MapGroup> = []
    private var needsPermission = false
    /// 排着队要读的，头一个正在读。目录的几步不能同时进行。
    private var steps: [Step] = []
    @ObservationIgnored private var job: Task<Void, Never>?
    /// 用户按过键、点过或滚过。
    @ObservationIgnored private(set) var isTouched = false
    @ObservationIgnored private(set) var offset: CGFloat = 0
    /// 列表上方留在屏幕外的高度：后到的行插在上面时面板不跟着长高，才滚得动、原来的行才不动。
    private var held: CGFloat = 0

    init(directory: any KeyDirectoryService, front: FrontApp?, gate: (any PermissionGate)?, shortcuts: (any Shortcuts)?, canReveal: Bool, expanded: Set<MapGroup>) {
        self.directory = directory; self.front = front; self.gate = gate; self.shortcuts = shortcuts; self.canReveal = canReveal; self.expanded = expanded
    }

    // MARK: 打开与读取

    /// 自己的键立刻显示，系统的后台读完再并入。
    func open() {
        snapshot = directory.ownSnapshot()
        steps = [.system]
        if expanded.contains(.app) { wantMenu() }
        rebuild()
        selectFirst()
        work()
    }
    /// 返回还没退出的读取，已经取消。
    func close() -> Task<Void, Never>? {
        defer { job = nil }
        job?.cancel()
        stopListening()
        steps = []; snapshot = nil; items = []; selection = nil; query = ""; key = nil; needsPermission = false
        return job
    }
    var isReading: Bool { steps.contains(.menu) }
    private func wantMenu() {
        guard front != nil, !isReading else { return }
        needsPermission = gate?.isGranted(.accessibility) == false
        if !needsPermission { steps.append(.menu) }
    }
    private func work() {
        guard job == nil, !steps.isEmpty else { return }
        job = Task { [weak self, directory, front] in
            while !Task.isCancelled, let step = self?.steps.first, let snapshot = self?.snapshot {
                var fresh = snapshot
                switch step {
                case .system: fresh = await directory.addingSystem(to: snapshot)
                case .menu: if let front { fresh = await directory.adding(app: front.pid, named: front.name, to: snapshot) }
                }
                if Task.isCancelled { return }
                self?.merge(fresh)
            }
            self?.job = nil
        }
    }
    private func merge(_ fresh: KeySnapshot) {
        if isTouched { return keepingPlace { steps.removeFirst(); snapshot = fresh } }
        steps.removeFirst()
        snapshot = fresh
        rebuild()
        // 列表仍停在顶端，冲突组和当前应用的菜单都是后到、插在上面的。
        selectFirst()
    }
    /// 换了内容，选中的行在屏幕上不动：上面多出来多少，就滚下去多少。
    private func keepingPlace(_ change: () -> Void) {
        let anchor = selection, group = selected?.group, before = y(of: anchor), oldContent = contentHeight, oldList = listHeight
        change()
        rebuild()
        var target = offset
        if let before, let after = y(of: anchor) { target += after - before }
        held = max(0, target)
        // 行变少了，或选中的本来就不在眼前：不为它把面板压矮，不然能压到没有。
        let isInView = before.map { $0 >= offset && $0 < offset + oldList } ?? false
        if contentHeight < oldContent || !isInView { held = min(held, max(0, contentHeight - oldList)) }
        settle(in: group)
        if within(target) != offset { jump(to: target) }
        if selection != anchor { showSelection() }
    }
    /// 没读完或读不了时再读一次。
    func retry() {
        isTouched = true
        keepingPlace { wantMenu() }   // 权限刚被收回时，菜单的行这一下就没了
        work()
    }
    /// 底栏左边：菜单没读完的是哪个应用。
    var unfinished: String? { if !isReading, case .loaded(let name, partial: true) = snapshot?.app { name } else { nil } }

    var canRetry: Bool { if isReading { false } else { switch snapshot?.app { case .loaded(_, partial: true), .unreadable: true; default: false } } }

    // MARK: 查找

    /// 打的字。键块在的时候打字，键块就没了；传空的即清掉。
    func type(_ text: String) { look(for: text, nil) }
    private func look(for text: String, _ stroke: Keystroke?) {
        guard text != query || stroke != key else { return }
        query = text; key = stroke
        isTouched = true
        folded = []; held = 0
        rebuild()
        selectFirst()
        jump(to: 0)
    }
    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var lookup: Keystroke? { key ?? (needle.isEmpty ? nil : KeyQuery(needle).stroke) }
    /// 没有一行时写什么。
    var message: (title: String, detail: String?)? {
        guard items.isEmpty, key != nil || !needle.isEmpty else { return nil }
        return lookup == nil ? (tr("没有结果"), nil) : (tr("没查到"), MapList.blind)
    }

    // MARK: 按键查找

    var canListen: Bool { shortcuts != nil }
    /// 撤下 Popdo 自己的全局键，等一个键。原来查的先留着，取消了还在。
    func listen() {
        guard let shortcuts, !isListening, willListen() else { return }
        pause = shortcuts.pauseGlobalKeys()
        isListening = true
    }
    /// 收到了，当场反查。全局键要等松手才放回（`stopListening`）：此刻就注册的话，手还没离开，这一下会触发那个动作。
    func hear(_ stroke: Keystroke) {
        guard isListening else { return }
        isListening = false
        look(for: "", stroke)
    }
    func stopListening() {
        if isListening { isListening = false }
        pause?.cancel(); pause = nil
    }

    private func rebuild() {
        guard let snapshot else { return }
        let needle = needle
        let list = MapList(snapshot: snapshot, appName: front?.name, needsPermission: needsPermission, isReading: isReading,
                           isOpen: { [expanded, folded] in needle.isEmpty ? expanded.contains($0) : !folded.contains($0) })
        let fresh: [MapItem]
        if let lookup { fresh = list.owners(of: lookup) }
        else if needle.isEmpty { fresh = list.grouped() }
        else {
            let keys = KeyQuery(needle)
            fresh = list.grouped { entry in
                // 与快捷键页同一套名称查找，拼音首字母、另一种语言的名称也认。
                var action = ActionDescriptor(id: "", title: entry.title, aliases: entry.aliases + [entry.detail])
                action.searchNames = entry.searchNames
                return !CommandSearch.rank([action], query: needle).isEmpty || entry.keys.contains(where: keys.matches)
            }
        }
        if fresh != items { items = fresh }
    }

    // MARK: 选中

    /// 键盘能停的：每一行，以及下面一行也没有的组标题（收着的、正在读的），不然只用键盘展不开。
    private var stops: [MapItem] {
        items.enumerated().filter { index, item in
            switch item.body {
            case .row: true
            case .title: item.group != .conflict && (index + 1 == items.count || items[index + 1].row == nil)
            case .tail: false
            }
        }.map(\.element)
    }
    var selected: MapItem? { items.first { $0.id == selection } }
    /// 选中行的去处。没领到对应能力时没有。
    var destination: Destination? {
        guard let destination = selected?.row?.destination else { return nil }
        switch destination {
        case .bind, .edit, .enable: return canReveal ? destination : nil
        case .allow: return gate == nil ? nil : destination
        case .systemSettings, .retry: return destination
        }
    }
    func go() { if let destination { if destination == .retry { retry() } else { onGo(destination) } } }
    func select(_ id: MapItem.ID) { isTouched = true; selection = id }
    func move(_ step: Int) {
        isTouched = true
        let stops = stops
        guard let index = stops.firstIndex(where: { $0.id == selection }) else { return selectFirst() }
        selection = stops[min(max(index + step, 0), stops.count - 1)].id
        showSelection()
    }
    private func selectFirst() { let stops = stops; selection = (stops.first { $0.row != nil } ?? stops.first)?.id }
    /// 原来选中的停不住了：标题下面有了行就到第一行，行没了就回到同组。
    private func settle(in group: MapGroup?) {
        let stops = stops
        if stops.contains(where: { $0.id == selection }) { return }
        if let near = stops.first(where: { $0.group == group && group != nil }) { selection = near.id } else { selectFirst() }
    }

    // MARK: 收展

    func toggle(_ group: MapGroup) {
        guard let title = items.first(where: { $0.id == MapItem.title(of: group) }), case .title(_, _, let isOpen, _) = title.body else { return }
        setOpen(!isOpen, group)
    }
    /// ← →，作用于选中行所在的组。返回假即没有可收展的。
    func fold(open: Bool) -> Bool {
        guard let group = selected?.group, group != .conflict else { return false }
        setOpen(open, group)
        return true
    }
    private func setOpen(_ open: Bool, _ group: MapGroup) {
        guard group != .conflict, let title = items.first(where: { $0.id == MapItem.title(of: group) }), case .title(_, _, let isOpen, _) = title.body, isOpen != open else { return }
        isTouched = true; held = 0
        let wasInside = selected?.group == group
        if needle.isEmpty {
            if open { expanded.insert(group) } else { expanded.remove(group) }
            onExpand(expanded)
            if group == .app { openMenu(open) }
        } else if open { folded.remove(group) } else { folded.insert(group) }
        rebuild()
        if open { selection = title.id; settle(in: group) } else if wasInside { selection = title.id }
        showSelection()
        work()
    }
    /// 展开才读；读到过的不重复读，还没轮到的收起就不读了。
    private func openMenu(_ open: Bool) {
        if !open { if steps.first != .menu { steps.removeAll { $0 == .menu } }; return }
        if case .loaded = snapshot?.app { return }
        wantMenu()
    }

    // MARK: 高度与滚动

    var contentHeight: CGFloat { MapLayout.padding * 2 + items.reduce(0) { $0 + $1.height } }
    var hasFooter: Bool { message == nil || unfinished != nil }
    /// 列表露出来的高度。面板最高 620，超出滚动。
    var listHeight: CGFloat {
        if let message { return MapLayout.padding * 2 + (message.detail == nil ? 64 : 88) }
        return min(contentHeight - held, MapLayout.tallest - MapLayout.input - MapLayout.footer)
    }
    var height: CGFloat { MapLayout.input + listHeight + (hasFooter ? MapLayout.footer : 0) }

    /// 视图报来的位置。还没动过时列表停在顶端，离开了就是用户滚的。
    func scrolled(to y: CGFloat) {
        offset = max(0, y)
        if offset > 0.5 { isTouched = true }
    }
    private func within(_ y: CGFloat) -> CGFloat { min(max(0, y), max(0, contentHeight - listHeight)) }
    private func jump(to y: CGFloat) {
        offset = within(y)
        scroll = Scroll(y: offset, turn: scroll.turn + 1)
    }
    private func y(of id: MapItem.ID?) -> CGFloat? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items[..<index].reduce(MapLayout.padding) { $0 + $1.height }
    }
    /// 选中的露全；到了组的第一行连标题一起，到了最后一行连末尾那句一起。
    private func showSelection() {
        guard let index = items.firstIndex(where: { $0.id == selection }), let y = y(of: selection) else { return }
        var top = y, bottom = y + items[index].height
        if index > 0, items[index - 1].row == nil { top -= items[index - 1].height }
        if index + 2 == items.count, case .tail = items[index + 1].body { bottom += items[index + 1].height }
        if top <= MapLayout.padding { top = 0 }
        if bottom >= contentHeight - MapLayout.padding { bottom = contentHeight }
        if top < offset { jump(to: top) } else if bottom > offset + listHeight { jump(to: bottom - listHeight) }
    }
}
