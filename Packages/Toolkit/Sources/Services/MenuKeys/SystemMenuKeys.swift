import Contracts
import Darwin

public struct SystemMenuKeys: MenuKeySource {
    private let tree: any MenuTree, layout: @MainActor @Sendable () -> KeyLayout, now: @Sendable () -> ContinuousClock.Instant
    /// 单次调用最多等这么久：一个卡住的菜单不至于用光整个预算。
    static let callLimit = Duration.milliseconds(500)

    public init() { self.init(tree: AccessibilityMenus(), layout: KeyLayout.current) }
    init(tree: any MenuTree, layout: @escaping @MainActor @Sendable () -> KeyLayout, now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.tree = tree; self.layout = layout; self.now = now
    }

    @concurrent public func read(app pid: pid_t, within budget: Duration) async -> MenuReading {
        let end = now() + budget
        guard tree.isAllowed else { return .needsPermission }
        // 键盘布局只能在主线程上取。
        return collect(tree, pid: pid, until: end, layout: await layout())
    }

    private func collect<Tree: MenuTree>(_ tree: Tree, pid: pid_t, until end: ContinuousClock.Instant, layout: KeyLayout) -> MenuReading {
        /// 下一次调用能等多久，nil 表示该停了。
        func allowance() -> Duration? {
            let left = end - now()
            return Task.isCancelled || left <= .zero ? nil : min(left, Self.callLimit)
        }
        guard let first = allowance() else { return .loaded([], partial: true) }
        guard let bar = try? tree.menuBar(of: pid, timeout: first) else { return .unreadable }
        guard let second = allowance() else { return .loaded([], partial: true) }
        // 第一个总是苹果菜单，它的项属于系统。按位置认，不靠名称。
        guard let menus = try? tree.read(bar, timeout: second).children.dropFirst(), !menus.isEmpty else { return .unreadable }

        var found: [MenuKey] = [], partial = false
        // 还没读的元素，最后一个最先读。menu 为 nil 的是顶层菜单本身。path 是沿途有标题的各层。
        var pending = menus.reversed().map { (element: $0, menu: String?.none, path: [String]()) }
        while let next = pending.popLast() {
            guard let timeout = allowance() else { return .loaded(found, partial: true) }
            guard let node = try? tree.read(next.element, timeout: timeout) else { partial = true; continue }
            if let menu = next.menu, let key = MenuKey(node, menu: menu, path: next.path, layout: layout) { found.append(key) }
            let menu = next.menu ?? node.title ?? ""
            // 标题与各项之间隔着一层没有标题的菜单，不算；它若写着与上级相同的标题，也只算一次。
            var path = next.path
            if let title = node.title, !title.isEmpty, title != path.last { path.append(title) }
            pending += node.children.reversed().map { ($0, menu, path) }
        }
        return .loaded(found, partial: partial)
    }
}
