import CoreGraphics
import Contracts
import Foundation
import Observation

/// 面板的全部状态与规则，不涉及窗口。
@MainActor @Observable final class HistoryPanelModel {
    enum Filter: CaseIterable {
        case all, text, url, image, files
        var title: String { switch self { case .all: "全部"; case .text: "文本"; case .url: "网址"; case .image: "图片"; case .files: "文件" } }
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
    enum Warning { case paused, noAccess }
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
    /// 该收起了。
    @ObservationIgnored var onFinish: () -> Void = {}

    @ObservationIgnored private unowned let history: HistoryComponent
    @ObservationIgnored private var subscription: Subscription?
    /// 只收最新一次查询的结果。
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var previewed = 0
    @ObservationIgnored private var loading: Set<Int64> = []
    @ObservationIgnored private var order: [Int64] = []
    @ObservationIgnored private var isBusy = false
    static let maxThumbnails = 50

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
        history.refresh()
        state = history.state
        reload(fromTop: true)
    }
    /// 关了就不留行、预览与缩略图。
    func close() {
        subscription = nil
        rows = []; selection = nil; detail = nil; image = nil; thumbnails = [:]; order = []; broken = []; failure = nil; actionIndex = nil
    }

    // MARK: 查找

    var words: [String] { RowText.words(query) }
    func type(_ text: String) { guard text != query else { return }; query = text; reload(fromTop: true) }
    func choose(_ filter: Filter) { guard filter != self.filter else { return }; self.filter = filter; reload(fromTop: true) }
    func toggleFavorites() { onlyFavorites.toggle(); reload(fromTop: true) }
    func showFavorites() { query = ""; filter = .all; onlyFavorites = true; reload(fromTop: true) }
    func clearFilters() { query = ""; filter = .all; onlyFavorites = false; reload(fromTop: true) }

    private func reload(fromTop: Bool = false) {
        asked += 1
        let number = asked, words = words, kind = filter.kind, onlyFavorites = onlyFavorites
        history.background { [weak self] history in
            let rows = try? await history.rows(words, kind, onlyFavorites: onlyFavorites)
            guard let self, isOpen, number == asked else { return }
            state = history.state
            adopt(rows ?? [], fromTop: fromTop)
        }
    }
    /// 按编号保住选中；它不在了就选补上来的那一行。
    private func adopt(_ new: [HistoryRow], fromTop: Bool) {
        let place = index ?? 0
        rows = new
        isLoaded = true
        if fromTop || !new.contains(where: { $0.id == selection }) {
            select(new.isEmpty ? nil : new[fromTop ? 0 : min(place, new.count - 1)].id)
        } else { preview() }
    }
    private var index: Int? { rows.firstIndex { $0.id == selection } }
    var selected: HistoryRow? { index.map { rows[$0] } }
    func select(_ id: Int64?) {
        if id != selection { failure = nil; actionIndex = nil }
        selection = id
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

    var warning: Warning? { switch state { case .paused: .paused; case .noAccess: .noAccess; default: nil } }
    var empty: Empty? {
        switch state { case .unreadable, .notOpened: return .unreadable; default: break }
        guard isLoaded, rows.isEmpty else { return nil }
        return words.isEmpty && filter == .all && !onlyFavorites ? .noRecords : .noMatches
    }
    func resume() { try? history.setPaused(false, from: .resultPanel) }
    func allowAccess() { history.background { await $0.allowAccess() } }
    func goToClear() { onFinish(); history.goToClear() }

    // MARK: 动作

    var actions: [Action] {
        guard let row = selected else { return [] }
        typealias Keys = HistoryComponent.Keys
        var actions = [Action(id: "copy", title: "复制", symbol: "square.on.square", key: Keys.copy, kind: .copy)]
        switch row.kind {
        case .text, .url: actions.append(Action(id: "copyPlain", title: "复制为纯文本", symbol: "t.square", key: Keys.copyPlain, kind: .copyPlain))
        // 「编辑」按动作编号认；它没开就没有这个键。
        case .image: actions += imageActions.map { Action(id: $0.id.rawValue, title: $0.title, symbol: $0.symbol, key: $0.id == Self.edit ? Keys.edit : nil, kind: .hand($0)) }
        case .files: break
        }
        return actions + [
            Action(id: "favorite", title: row.isFavorite ? "取消收藏" : "收藏", symbol: row.isFavorite ? "star.fill" : "star", key: Keys.favorite, kind: .favorite, isApart: true),
            Action(id: "delete", title: "删除", symbol: "trash", key: Keys.delete, kind: .delete, isApart: true, isDestructive: true),
        ]
    }
    private static let edit: ActionID = "capture.editor.open"

    func toggleActions() {
        guard actionIndex == nil, selected != nil else { actionIndex = nil; return }
        imageActions = history.imageActions
        actionIndex = 0
    }
    func point(at action: String) { if let index = actions.firstIndex(where: { $0.id == action }), actionIndex != nil { actionIndex = index } }
    /// 上下键：浮层开着时在动作里走，否则换行。
    func move(_ step: Int) {
        if let actionIndex {
            let count = actions.count
            if count > 0 { self.actionIndex = (actionIndex + step + count) % count }
        } else if !rows.isEmpty { select(rows[max(0, min(rows.count - 1, (index ?? 0) + step))].id) }
    }
    /// Esc：先收浮层。返回 false 即没有可退的，该关面板了。
    func back() -> Bool {
        guard actionIndex != nil else { return false }
        actionIndex = nil
        return true
    }
    /// 回车。
    func runSelected() {
        if let actionIndex, actions.indices.contains(actionIndex) { run(actions[actionIndex]) } else if let first = actions.first { run(first) }
    }
    /// 固定按键；现在没有这个动作就返回 false。
    func run(_ key: KeyCombo) -> Bool {
        if key == HistoryComponent.Keys.more { toggleActions(); return true }
        imageActions = history.imageActions
        guard let action = actions.first(where: { $0.key == key }) else { return false }
        run(action)
        return true
    }
    func run(_ action: Action) {
        guard let row = selected, !isBusy else { return }
        actionIndex = nil
        isBusy = true
        history.background { [weak self] history in
            let refused: (text: String, offersDelete: Bool)?
            switch action.kind {
            case .copy, .copyPlain:
                let isPlain = if case .copyPlain = action.kind { true } else { false }
                refused = (await history.copy(row.id, plain: isPlain)).map { ($0.text, $0.isPermanent) }
                if refused == nil { self?.onFinish() }
            case .hand(let target):
                refused = (await history.hand(row.id, to: target)).map { _ in ("没有打开：图片读不出来", true) }
            case .favorite:
                // 选中移到下一行；到了末行就留在原处。
                do throws(ActionError) { try await history.setFavorite(row.id, !row.isFavorite); self?.leave(row.id); refused = nil } catch { refused = ("没有更改收藏，再试一次", false) }
            case .delete:
                do throws(ActionError) { try await history.delete(row.id); refused = nil } catch { refused = ("没有删除，再试一次", false) }
            }
            guard let self else { return }
            isBusy = false
            if let refused, isOpen, selection == row.id { failure = Failure(row: row.id, text: refused.text, offersDelete: refused.offersDelete) }
        }
    }
    private func leave(_ id: Int64) {
        guard selection == id, let index, rows.indices.contains(index + 1) else { return }
        select(rows[index + 1].id)
    }
    func deleteFailed() { if let action = actions.first(where: { $0.id == "delete" }) { run(action) } }
}
