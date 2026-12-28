import Contracts
import Observation

/// 菜单栏常用项的偏好。没定制过就是 nil，一直跟着默认表：之后开了 OCR，截图 OCR 会自己出现在里面。
struct Favorites: Codable, Equatable { var order: [ActionID]? }

/// 菜单、搜索面板与通用页共用的一份常用项（QCK-03、QCK-04）。显示哪几项每次现算，不另存「谁被挤过」。
@MainActor @Observable final class FavoritesStore {
    static let limit = 4
    static let usual: [ActionID] = ["host.search", "capture.shot.region", "ocr.text.region", "translate.text"]
    /// 菜单首层本来就有它们，不占名额。
    private static let fixed: Set<ActionID> = ["host.settings", "host.plugins", "host.quit"]

    private var saved: Favorites
    /// 通用页显示的几项与能添加的。动作可不可用没有观察机制，只在页面开着时跟着 `center.changes` 重算。
    private(set) var shown: [ActionDescriptor] = []
    private(set) var candidates: [ActionDescriptor] = []
    /// 满了还要固定，在通用页说一句。
    var isOverLimit = false
    @ObservationIgnored private var watching: Subscription?
    private let center: any CommandCenter, preferences: any Preferences
    let shortcut: (ActionID) -> KeyCombo?

    init(center: any CommandCenter, preferences: any Preferences, shortcut: @escaping (ActionID) -> KeyCombo? = { _ in nil }) {
        self.center = center; self.preferences = preferences; self.shortcut = shortcut
        saved = (try? preferences.load(Favorites.self) { _, _ in throw ActionError.stale }) ?? Favorites()   // 读不出来就按没定制过，原数据由 vault 另存
    }

    // MARK: 读取

    /// 现在的次序，旧编号换成现在的；目录里没有的原样留着，降级再升级不丢。
    private var order: [ActionID] {
        var seen: Set<ActionID> = []
        return (saved.order ?? Self.usual).map { center.catalog.currentID(for: $0) ?? $0 }.filter { seen.insert($0).inserted }
    }
    /// 此刻列出来的常用项，至多四个。不可用的不列，位置留着。
    var visible: [ActionID] { Array(order.filter(isAvailable).prefix(Self.limit)) }
    private func isAvailable(_ id: ActionID) -> Bool { canPin(id) && center.availability(of: id, kind: .empty, from: .menu) == nil }
    /// 能不能固定只看清单。停止录制、显示隐藏的贴图不是「开始」类的动作，不占名额。
    func canPin(_ id: ActionID) -> Bool {
        guard let action = center.catalog.action(id), !Self.fixed.contains(id), case .start = action.role else { return false }
        return action.isListed && action.scope == .global && action.entries.contains(.menu) && action.accepts.contains(.empty)
    }
    func isPinned(_ id: ActionID) -> Bool { visible.contains(id) }
    var isFull: Bool { visible.count >= Self.limit }

    // MARK: 改

    /// 排到最后。没有名额时先挤掉此刻不可用的，靠后的先挤；没有可挤的就不加，返回 false。
    @discardableResult func pin(_ id: ActionID) -> Bool {
        guard isAvailable(id) else { return false }
        if isPinned(id) { return true }
        var order = order.filter { $0 != id }
        while order.count >= Self.limit {
            guard let last = order.lastIndex(where: { !isAvailable($0) }) else { return false }
            order.remove(at: last)
        }
        save(order + [id])
        return true
    }
    func unpin(_ id: ActionID) { save(order.filter { $0 != id }) }
    /// 挪到显示着的第几个。不可用的那些仍在自己原来的位置上。
    func move(_ id: ActionID, to index: Int) {
        var shown = visible
        guard let old = shown.firstIndex(of: id), old != index, shown.indices.contains(index) else { return }
        shown.insert(shown.remove(at: old), at: index)
        var next = shown.makeIterator()
        let moving = Set(shown)
        save(order.map { moving.contains($0) ? next.next()! : $0 })
    }
    private func save(_ order: [ActionID]) {
        saved.order = order
        try? preferences.save(saved)
        isOverLimit = false
        refresh()
    }

    // MARK: 通用页

    func start() {
        watching = center.changes.observe { [weak self] in self?.refresh() }
        refresh()
    }
    func stop() { watching = nil; isOverLimit = false }
    private func refresh() {
        guard watching != nil else { return }
        let visible = visible, new = visible.compactMap(center.catalog.action)
        let rest = center.actions(for: .empty, target: nil, from: .menu).filter { canPin($0.id) && !visible.contains($0.id) }
        let sorted = ToolSection.split(rest, in: center.catalog).flatMap(\.self)
        if new.map(\.id) != shown.map(\.id) { shown = new }
        if sorted.map(\.id) != candidates.map(\.id) { candidates = sorted }
    }
}
