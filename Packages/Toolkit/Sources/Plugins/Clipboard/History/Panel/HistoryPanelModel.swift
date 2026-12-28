import CoreGraphics
import Contracts
import Foundation
import Observation
import Words

/// 面板的全部状态与规则，不涉及窗口。
@MainActor @Observable final class HistoryPanelModel {
    enum Filter: CaseIterable {
        case all, text, url, image, files
        var title: String { kind?.title ?? tr("全部") }
        var kind: HistoryKind? { switch self { case .all: nil; case .text: .text; case .url: .url; case .image: .image; case .files: .files } }
    }
    struct Action: Identifiable {
        enum Kind { case copy, copyPlain, hand(ActionDescriptor), favorite, delete }
        var id: String, title: String, symbol: String, key: KeyCombo?, kind: Kind
        /// 画在分隔线下面的那一段。
        var isApart = false, isDestructive = false
    }
    /// 选中行下方的失败条。
    struct Failure: Equatable { var row: Int64, text: String, offersDelete: Bool }
    enum Warning { case paused, noAccess, diskLow, diskFull }
    enum Empty { case unreadable, noRecords, noMatches }

    private(set) var query = ""
    private(set) var filter = Filter.all
    private(set) var onlyFavorites = false
    private(set) var rows: [HistoryRow] = []
    private(set) var selection: Int64?
    /// 换选中时留着上一条，新的到了再换，免得一闪。
    private(set) var detail: HistoryDetail?
    private(set) var missing: Set<URL> = []
    private(set) var image: CGImage?
    /// 查过、有文件找不到的行。
    private(set) var broken: Set<Int64> = []
    private(set) var thumbnails: [Int64: CGImage] = [:]
    private(set) var failure: Failure?
    /// 非 nil 即动作浮层开着，值是选中的那一项。
    private(set) var actionIndex: Int?
    private(set) var state = HistoryComponent.State.recording
    private(set) var imageActions: [ActionDescriptor] = []
    /// 第一次查询回来之前不说「还没有记录」。
    private(set) var isLoaded = false
    /// 换了词或筛选，过了一会儿第一页还没回来：旧的行收起来了，放着转圈。
    private(set) var isWaiting = false
    /// 该收起了。
    @ObservationIgnored var onFinish: () -> Void = {}
    /// 多久还没回来才放转圈。
    static let limit = Duration.milliseconds(200)
    /// 等那么久。测试换成自己放行的。
    @ObservationIgnored var patience: @MainActor () async -> Void = { try? await Task.sleep(for: HistoryPanelModel.limit) }

    @ObservationIgnored private unowned let history: HistoryComponent
    @ObservationIgnored private var subscription: Subscription?
    /// 只收最新一次查询的结果。重取与接着取用同一个号，同时只有一个在取。
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var isFetching = false
    /// 第一页还没回来，回来时回到最上面。途中库又变了就记下 `isStale`，等它回来再重取：清理时一直在变，每次都从头来就老也等不到。
    @ObservationIgnored private var startsOver = false
    @ObservationIgnored private var isStale = false
    /// 换过词或筛选，第一页还没回来：看着的是旧的行，动作都不能落在上面。库变了引起的重取不算。
    @ObservationIgnored private var isSearching = false
    /// 这时按过回车：用在新的第一行上。
    @ObservationIgnored private var entersFirst = false
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private let preread = Preread()
    @ObservationIgnored private var isAtEnd = false
    /// 该往下走一行，而下一行还没取回来：等到了再走。值是从哪一行走。
    @ObservationIgnored private var stepping: Int64?
    /// 列表滚到了哪里，由视图告诉，0 是最上面。
    @ObservationIgnored private(set) var offset: CGFloat = 0
    /// 叫视图滚到哪里。滚到同一处也算一次。
    struct Scroll: Equatable { var y: CGFloat = 0, serial = 0 }
    private(set) var scroll = Scroll()
    @ObservationIgnored private var previewed = 0
    @ObservationIgnored private var loading: Set<Int64> = []
    @ObservationIgnored private var order: [Int64] = []
    @ObservationIgnored private var isBusy = false
    static let maxThumbnails = 50
    /// 一页几行，离末尾还有几行时去取下一页。
    static let page = 200, margin = 40

    init(_ history: HistoryComponent) { self.history = history }
    private var isOpen: Bool { subscription != nil }
    var now: Date { history.now }

    // MARK: 开与关

    func open() {
        subscription = history.changes.observe { [weak self] in
            guard let self else { return }
            state = history.state
            reload()
        }
        // 用户可能刚在系统设置里允许了。
        history.refresh(); history.lookAtSpace()
        state = history.state
        reload(fromTop: true)
    }
    /// 关了就不留行、预览与缩略图。
    func close() {
        subscription = nil
        asked += 1; isFetching = false; isAtEnd = false; stepping = nil; offset = 0
        waiting?.cancel(); isSearching = false; isWaiting = false; entersFirst = false; isStale = false
        rows = []; selection = nil; detail = nil; image = nil; thumbnails = [:]; order = []; broken = []; failure = nil; actionIndex = nil
    }

    // MARK: 查找

    var words: [String] { RowText.words(query) }
    func type(_ text: String) { guard text != query else { return }; query = text; search() }
    func choose(_ filter: Filter) { guard filter != self.filter else { return }; self.filter = filter; search() }
    func toggleFavorites() { onlyFavorites.toggle(); search() }
    func showFavorites() { query = ""; filter = .all; onlyFavorites = true; search() }
    func clearFilters() { query = ""; filter = .all; onlyFavorites = false; search() }
    private func search() {
        isSearching = true; entersFirst = false; actionIndex = nil
        reload(fromTop: true)
        waiting?.cancel()
        waiting = Task { [weak self, patience] in
            await patience()
            guard !Task.isCancelled, let self, isSearching else { return }
            isWaiting = true
            rows = []
            select(nil)
        }
    }

    /// 从头重取。平时取到不少于已显示的地方；换词、换筛选（`fromTop`）只取第一页。
    private func reload(fromTop: Bool = false) {
        if fromTop { startsOver = true; stepping = nil } else if startsOver, isFetching { isStale = true; return }
        isStale = false
        asked += 1; isFetching = true
        let number = asked, preread = preread, words = words, kind = filter.kind, onlyFavorites = onlyFavorites
        // 多要一行：正好来了一条新的时，一次就够着原来的末行。
        let count = startsOver ? Self.page : max(Self.page, rows.count + 1), tail = startsOver ? nil : rows.last
        history.background { [weak self] history in
            // 还没轮到就过时了的不去查，免得占着存储。
            guard self?.isCurrent(number) == true else { return }
            var found: [HistoryRow] = [], isAtEnd = false, size = count
            do throws(ActionError) {
                repeat {
                    let next = try await history.page(words, kind, onlyFavorites: onlyFavorites, after: found.last, atMost: size, preread)
                    guard self?.isCurrent(number) == true else { return }
                    found += next; isAtEnd = next.count < size; size = Self.page
                } while !isAtEnd && tail.map { Self.isAbove(found[found.count - 1], $0) } == true
            } catch {
                guard let self, isCurrent(number) else { return }
                if case .cancelled = error {
                    isFetching = false; stepping = nil
                    // 第一页等不来就一直不能动，再取一次。
                    if startsOver { reload() }
                    return
                }
                found = []; isAtEnd = true
            }
            guard let self else { return }
            isFetching = false
            state = history.state
            self.isAtEnd = isAtEnd
            adopt(found)
            if isStale { reload() }
        }
    }
    /// 快到末尾了，或正等着往下走，就接着取一页。取不到不说，再滚或再按时重试。
    private func fetchMore() {
        guard isOpen, isLoaded, !isFetching, !startsOver, !isAtEnd, let last = rows.last,
              stepping != nil || CGFloat(rows.count - Self.margin) * HistoryLayout.pitch < offset + HistoryLayout.list else { return }
        asked += 1; isFetching = true
        let number = asked, words = words, kind = filter.kind, onlyFavorites = onlyFavorites
        history.background { [weak self] history in
            guard self?.isCurrent(number) == true else { return }
            let next = try? await history.page(words, kind, onlyFavorites: onlyFavorites, after: last, atMost: Self.page)
            guard let self, isCurrent(number) else { return }
            isFetching = false
            guard let next else { stepping = nil; return }
            rows += next
            isAtEnd = next.count < Self.page
            step()
            fetchMore()
        }
    }
    private func isCurrent(_ number: Int) -> Bool { isOpen && number == asked }
    /// 列表的次序：新的在上，同一刻的后来的在上。
    private static func isAbove(_ row: HistoryRow, _ other: HistoryRow) -> Bool { (row.copiedAt, row.id) > (other.copiedAt, other.id) }

    /// 按编号保住选中，它在屏幕上也不动；它不在了就选补上来的那一行，原来没有选中的就选第一行。
    private func adopt(_ new: [HistoryRow]) {
        let old = rows, place = index, shown = shown
        rows = new
        isLoaded = true
        if startsOver {
            startsOver = false; stepping = nil
            waiting?.cancel(); isSearching = false; isWaiting = false
            scroll(to: 0)
            select(new.first?.id)
            // 等的时候按的回车。没有结果就作罢。
            if entersFirst { entersFirst = false; runSelected() }
            return
        }
        var chosen = selection
        if !new.contains(where: { $0.id == chosen }) { chosen = (place.map { place in new.first { Self.isAbove(old[place], $0) } ?? new.last } ?? new.first)?.id }
        // 选中的没露着时，看着的头一行不动。
        var from = place, id = chosen
        if place.map(shown.contains) != true {
            from = shown.first { place in new.contains { $0.id == old[place].id } }
            id = from.map { old[$0].id }
        }
        let moved = from.flatMap { from in new.firstIndex { $0.id == id }.map { $0 - from } } ?? 0
        scroll(to: offset + CGFloat(moved) * HistoryLayout.pitch)
        select(chosen)
        step()
        fetchMore()
    }
    private func step() {
        guard let from = stepping, from == selection, let index else { return }
        if rows.indices.contains(index + 1) { select(rows[index + 1].id) } else if isAtEnd { stepping = nil }
    }

    // MARK: 滚动。行高都一样，滚到哪里、露着哪几行都算得出。

    func scrolled(to y: CGFloat) { offset = y; fetchMore() }
    private func scroll(to y: CGFloat) {
        let height = CGFloat(rows.count) * HistoryLayout.pitch - HistoryLayout.gap + HistoryLayout.inset * 2
        offset = max(0, min(y, height - HistoryLayout.list))
        scroll = Scroll(y: offset, serial: scroll.serial + 1)
    }
    /// 露着的几行，只露一点的也算。
    private var shown: Range<Int> {
        let first = max(0, Int((offset - HistoryLayout.inset) / HistoryLayout.pitch)), end = Int(((offset + HistoryLayout.list - HistoryLayout.inset) / HistoryLayout.pitch).rounded(.up))
        return min(first, rows.count)..<max(min(first, rows.count), min(end, rows.count))
    }
    /// 滚到选中的整行露出来为止，已经露着就不动。
    private func reveal() {
        guard let index else { return }
        let top = CGFloat(index) * HistoryLayout.pitch, y = min(top, max(offset, top + HistoryLayout.row + HistoryLayout.inset * 2 - HistoryLayout.list))
        if y != offset { scroll(to: y) }
    }

    private var index: Int? { rows.firstIndex { $0.id == selection } }
    var selected: HistoryRow? { index.map { rows[$0] } }
    func select(_ id: Int64?) {
        if id != selection {
            failure = nil; actionIndex = nil; stepping = nil
            selection = id
            reveal()
            fetchMore()
        }
        preview()
    }
    private func preview() {
        previewed += 1
        guard let id = selection else { detail = nil; image = nil; missing = []; return }
        let number = previewed
        history.background { [weak self] history in
            let found = await history.detail(id)
            guard let self, isOpen, number == previewed else { return }
            detail = found?.0; missing = found?.missing ?? []; image = found?.2
            if missing.isEmpty { broken.remove(id) } else { broken.insert(id) }
        }
    }
    /// 行出现时要。
    func needThumbnail(of id: Int64) {
        guard thumbnails[id] == nil, loading.insert(id).inserted else { return }
        history.background { [weak self] history in
            let image = await history.thumbnail(id)
            guard let self else { return }
            loading.remove(id)
            guard isOpen, let image else { return }
            thumbnails[id] = image
            order.append(id)
            if order.count > Self.maxThumbnails { thumbnails[order.removeFirst()] = nil }
        }
    }

    // MARK: 状态

    var warning: Warning? { switch state { case .paused: .paused; case .noAccess: .noAccess; case .diskLow: .diskLow; case .diskFull: .diskFull; default: nil } }
    var empty: Empty? {
        switch state { case .unreadable, .notOpened: return .unreadable; default: break }
        guard isLoaded, !isWaiting, rows.isEmpty else { return nil }
        return words.isEmpty && filter == .all && !onlyFavorites ? .noRecords : .noMatches
    }
    func resume() { try? history.setPaused(false, from: .resultPanel) }
    func allowAccess() { history.background { await $0.allowAccess() } }
    func goToClear() { onFinish(); history.goToClear() }

    // MARK: 动作

    var actions: [Action] {
        guard let row = selected else { return [] }
        typealias Keys = HistoryComponent.Keys
        var actions = [Action(id: "copy", title: tr("复制"), symbol: "square.on.square", key: Keys.copy, kind: .copy)]
        switch row.kind {
        case .text, .url: actions.append(Action(id: "copyPlain", title: tr("复制为纯文本"), symbol: "t.square", key: Keys.copyPlain, kind: .copyPlain))
        // 「编辑」按动作编号认；它没开就没有这个键。
        case .image: actions += imageActions.map { Action(id: $0.id.rawValue, title: $0.title, symbol: $0.symbol, key: $0.id == Self.edit ? Keys.edit : nil, kind: .hand($0)) }
        case .files: break
        }
        return actions + [
            Action(id: "favorite", title: row.isFavorite ? tr("取消收藏") : tr("收藏"), symbol: row.isFavorite ? "star.fill" : "star", key: Keys.favorite, kind: .favorite, isApart: true),
            Action(id: "delete", title: tr("删除"), symbol: "trash", key: Keys.delete, kind: .delete, isApart: true, isDestructive: true),
        ]
    }
    private static let edit: ActionID = "capture.editor.open"
    private static let keys = [HistoryComponent.Keys.copyPlain, HistoryComponent.Keys.edit, HistoryComponent.Keys.favorite, HistoryComponent.Keys.delete, HistoryComponent.Keys.more]

    func toggleActions() {
        guard actionIndex == nil, !isSearching, selected != nil else { actionIndex = nil; return }
        imageActions = history.imageActions
        actionIndex = 0; stepping = nil
    }
    /// 右键一行：先选中它，再给出与浮层同一份动作。正在查找、看着的是旧行时不给。
    func menuActions(for id: Int64) -> [Action]? {
        guard !isSearching, rows.contains(where: { $0.id == id }) else { return nil }
        select(id)
        imageActions = history.imageActions
        actionIndex = nil; stepping = nil
        return actions
    }
    /// 菜单开着时那一行可能没了、选中换到了别处：这时什么都不做，免得删错。
    func run(_ action: Action, on id: Int64) { if selection == id { run(action) } }
    func point(at action: String) { if let index = actions.firstIndex(where: { $0.id == action }), actionIndex != nil { actionIndex = index } }
    /// 上下键：浮层开着时在动作里走，否则换行。
    func move(_ step: Int) {
        if let actionIndex {
            let count = actions.count
            if count > 0 { self.actionIndex = (actionIndex + step + count) % count }
        } else if step > 0, let selection, selection == rows.last?.id { wait(below: selection) } else if !rows.isEmpty { select(rows[max(0, min(rows.count - 1, (index ?? 0) + step))].id) }
    }
    /// Esc：先收浮层。返回 false 即没有可退的，该关面板了。
    func back() -> Bool {
        entersFirst = false
        guard actionIndex != nil else { return false }
        actionIndex = nil
        return true
    }
    /// 回车。
    func runSelected() {
        if isSearching { entersFirst = true; return }
        if let actionIndex, actions.indices.contains(actionIndex) { run(actions[actionIndex]) } else if let first = actions.first { run(first) }
    }
    /// 双击一行。旧的行不算，也不当成按了回车。
    func run(row id: Int64) {
        if isSearching { return }
        select(id)
        runSelected()
    }
    /// 固定按键；现在没有这个动作就返回 false。
    func run(_ key: KeyCombo) -> Bool {
        // 等第一页时不算，但也不漏给输入框：⌘⌫ 在那里会删掉搜索词。
        if isSearching { return Self.keys.contains(key) }
        if key == HistoryComponent.Keys.more { toggleActions(); return true }
        imageActions = history.imageActions
        guard let action = actions.first(where: { $0.key == key }) else { return false }
        run(action)
        return true
    }
    func run(_ action: Action) {
        guard !isSearching, let row = selected, !isBusy else { return }
        // 按过 ↓ 还没走到：要删的多半是下一行，删了又撤不回，这一下不算。别的动作就用在选中的这一行，不再往下走，不成时说得出原因。
        if stepping != nil, case .delete = action.kind { return }
        actionIndex = nil; stepping = nil
        isBusy = true
        history.background { [weak self] history in
            let refused: (text: String, offersDelete: Bool)?
            switch action.kind {
            case .copy, .copyPlain:
                let isPlain = if case .copyPlain = action.kind { true } else { false }
                refused = (await history.copy(row.id, plain: isPlain)).map { ($0.text, $0.isPermanent) }
                if refused == nil { self?.onFinish() }
            case .hand(let target):
                refused = (await history.hand(row.id, to: target)).map { _ in (tr("没有打开：图片读不出来"), true) }
            case .favorite:
                // 选中移到下一行；到了末行就留在原处。
                do throws(ActionError) { try await history.setFavorite(row.id, !row.isFavorite); self?.leave(row.id); refused = nil } catch { refused = (tr("没有更改收藏，再试一次"), false) }
            case .delete:
                do throws(ActionError) { try await history.delete(row.id); refused = nil } catch { refused = (tr("没有删除，再试一次"), false) }
            }
            guard let self else { return }
            isBusy = false
            if let refused, isOpen, selection == row.id { failure = Failure(row: row.id, text: refused.text, offersDelete: refused.offersDelete) }
        }
    }
    private func leave(_ id: Int64) {
        guard selection == id, let index else { return }
        if rows.indices.contains(index + 1) { select(rows[index + 1].id) } else { wait(below: id) }
    }
    /// 已经在取到的最后一行：后面还有就等它来，真到底了就留在原处。
    private func wait(below id: Int64) {
        if isAtEnd { return }
        stepping = id
        fetchMore()
        if !isFetching { stepping = nil }      // 没有在取的，等不来
    }
    func deleteFailed() { if let action = actions.first(where: { $0.id == "delete" }) { run(action) } }
}
