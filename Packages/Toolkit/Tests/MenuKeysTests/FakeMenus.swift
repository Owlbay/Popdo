import Contracts
import Darwin
@testable import MenuKeys
import Synchronization

/// 假的菜单里的一个元素。
struct Item: Sendable {
    var title: String?, character: String?, keyCode: Int?, glyph: Int?, modifiers: Int?, isEnabled: Bool?
    var children: [Item] = []
    /// 对方要这么久才回应。等不及时按超时失败。
    var delay = Duration.zero
    var fails = false

    static func menu(_ title: String, _ items: [Item], delay: Duration = .zero, fails: Bool = false) -> Item {
        // 与真实的结构一样：标题下面隔一层没有标题的菜单，才是各项。
        Item(title: title, children: [Item(children: items)], delay: delay, fails: fails)
    }
    static func key(_ title: String, _ character: String? = nil, code: Int? = nil, glyph: Int? = nil, bits: Int = 0, isEnabled: Bool? = nil) -> Item {
        Item(title: title, character: character, keyCode: code, glyph: glyph, modifiers: bits, isEnabled: isEnabled)
    }
}

/// 假的应用。时间由它自己拨，慢的元素不用真的等。
final class FakeMenus: MenuTree {
    struct State { var now = ContinuousClock.now, reads: [String?] = [], timeouts: [Duration] = [], usedMainThread = false }
    let isAllowed: Bool, bar: Item?
    /// 读某个元素时顺带做的事。
    let onRead: @Sendable (Item) -> Void
    let state = Mutex(State())
    /// - Parameter menus: 不含苹果菜单，它总在最前面，由这里补上。
    init(_ menus: [Item]?, isAllowed: Bool = true, onRead: @escaping @Sendable (Item) -> Void = { _ in }) {
        self.isAllowed = isAllowed; self.onRead = onRead
        bar = menus.map { Item(children: [.menu("Apple", [.key("锁定屏幕", "Q", bits: 4)])] + $0) }
    }
    var reads: [String] { state.withLock { $0.reads.compactMap(\.self) } }

    func menuBar(of pid: pid_t, timeout: Duration) throws(MenuFailure) -> Item {
        try wait(.zero, timeout)
        guard let bar else { throw MenuFailure() }
        return bar
    }
    func read(_ element: Item, timeout: Duration) throws(MenuFailure) -> MenuNode<Item> {
        state.withLock { $0.reads.append(element.title) }
        onRead(element)
        try wait(element.delay, timeout)
        if element.fails { throw MenuFailure() }
        return MenuNode(title: element.title, character: element.character, keyCode: element.keyCode, glyph: element.glyph,
                        modifiers: element.modifiers, isEnabled: element.isEnabled, children: element.children)
    }
    private func wait(_ delay: Duration, _ timeout: Duration) throws(MenuFailure) {
        state.withLock {
            $0.now += min(delay, timeout); $0.timeouts.append(timeout)
            if pthread_main_np() != 0 { $0.usedMainThread = true }
        }
        if delay > timeout { throw MenuFailure() }
    }

    func read(within budget: Duration = .milliseconds(1500), layout: KeyLayout = .american) async -> MenuReading {
        await SystemMenuKeys(tree: self, layout: { layout }, now: { self.state.withLock { $0.now } }).read(app: 1, within: budget)
    }
}

extension KeyLayout {
    /// 美式布局里用得到的几个键。键码 27 是「-」、94 是日文键盘上的「_」、83 是小键盘的「1」。
    static let american = KeyLayout { code, shift in
        let keys: [UInt16: (String, String)] = [0: ("a", "A"), 3: ("f", "F"), 1: ("s", "S"), 6: ("z", "Z"), 33: ("[", "{"), 44: ("/", "?"), 18: ("1", "!"),
                                                27: ("-", "_"), 83: ("1", "1"), 94: ("_", "_")]
        return keys[code].map { shift ? $0.1 : $0.0 }
    }
    /// 法语布局：数字在 ⇧ 上，「a」在美式的「q」位置。
    static let french = KeyLayout { code, shift in
        let keys: [UInt16: (String, String)] = [0: ("q", "Q"), 12: ("a", "A"), 18: ("&", "1")]
        return keys[code].map { shift ? $0.1 : $0.0 }
    }
}
