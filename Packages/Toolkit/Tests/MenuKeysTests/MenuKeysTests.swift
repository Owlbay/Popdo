import Carbon.HIToolbox
import Contracts
@testable import MenuKeys
import Testing

/// 菜单都是虚构的，不读任何真实应用，也不查真实权限。
@Suite struct 应用菜单 {
    @Test func 按菜单次序列出带键的项_子菜单里的写顶层菜单名() async {
        let tree = FakeMenus([
            .menu("画板", [.key("设置…", "F")]),
            .menu("文件", [.key("新建", "A"), .menu("导出", [.key("导出图片", "S", bits: 1)]), .key("存储", "S")]),
        ])
        #expect(await tree.read() == .loaded([
            MenuKey(title: "设置…", menu: "画板", combo: KeyCombo(3, .command)),
            MenuKey(title: "新建", menu: "文件", combo: KeyCombo(0, .command)),
            MenuKey(title: "导出图片", menu: "文件", path: ["文件", "导出"], combo: KeyCombo(1, [.command, .shift])),
            MenuKey(title: "存储", menu: "文件", combo: KeyCombo(1, .command)),
        ], partial: false))
    }
    @Test func 路径记下沿途每层子菜单_没有标题的那层不算() async {
        let tree = FakeMenus([.menu("编辑", [
            .key("撤销", "Z"), .menu("查找", [.key("查找…", "F"), .menu("更多", [.key("查找所选", "S")]), .key("查找下一个", "A")]), .key("全选", "A", bits: 1),
        ])])
        guard case .loaded(let keys, false) = await tree.read() else { Issue.record("没读出来"); return }
        #expect(keys.map(\.title) == ["撤销", "查找…", "查找所选", "查找下一个", "全选"])
        #expect(keys.map(\.path) == [["编辑"], ["编辑", "查找"], ["编辑", "查找", "更多"], ["编辑", "查找"], ["编辑"]])
        #expect(keys.allSatisfy { $0.menu == "编辑" })
        #expect(tree.reads == ["编辑", "撤销", "查找", "查找…", "更多", "查找所选", "查找下一个", "全选"])
    }
    @Test func 下级与上级标题相同只算一次() async {
        // 中间那层菜单自己也写着标题；子菜单再与上级同名。
        let find = Item(title: "查找", children: [Item(title: "查找", children: [.key("查找…", "F"), .menu("查找", [.key("查找所选", "S")])])])
        let tree = FakeMenus([Item(title: "编辑", children: [Item(title: "编辑", children: [.key("撤销", "Z"), find])])])
        guard case .loaded(let keys, false) = await tree.read() else { Issue.record("没读出来"); return }
        #expect(keys.map(\.path) == [["编辑"], ["编辑", "查找"], ["编辑", "查找"]])
    }
    @Test func 现在不能用的读成假_没给的算能用() async {
        let tree = FakeMenus([.menu("编辑", [.key("撤销", "Z", isEnabled: false), .key("全选", "A", isEnabled: true), .key("查找", "F")])])
        guard case .loaded(let keys, false) = await tree.read() else { Issue.record("没读出来"); return }
        #expect(keys.map(\.isEnabled) == [false, true, true])
    }
    @Test func 苹果菜单不读_没有键的项和分隔线不出现() async {
        let tree = FakeMenus([.menu("文件", [.key("打开最近使用"), Item(), .key("空字符", ""), .key("键码填零", code: 0), .key("存储", "S")])])
        #expect(await tree.read() == .loaded([MenuKey(title: "存储", menu: "文件", combo: KeyCombo(1, .command))], partial: false))
        #expect(!tree.reads.contains("Apple") && !tree.reads.contains("锁定屏幕"))
    }
    @Test func 每个元素只读一次_不在主线程上() async {
        let tree = FakeMenus([.menu("文件", [.key("存储", "S")]), .menu("编辑", [.key("撤销", "Z")], fails: true)])
        _ = await Task { @MainActor in await tree.read() }.value
        #expect(tree.reads == ["文件", "存储", "编辑"])   // 失败的也不重试
        #expect(!tree.state.withLock { $0.usedMainThread })
    }

    @Test func 没有权限时什么也不读() async {
        let tree = FakeMenus([.menu("文件", [.key("存储", "S")])], isAllowed: false)
        #expect(await tree.read() == .needsPermission)
        #expect(tree.state.withLock { $0.timeouts.isEmpty })
    }
    @Test func 没有菜单栏_只有苹果菜单_或应用不响应时读不了() async {
        #expect(await FakeMenus(nil).read() == .unreadable)
        #expect(await FakeMenus([]).read() == .unreadable)
        let hung = FakeMenus([.menu("文件", [])])
        #expect(await SystemMenuKeys(tree: Hung(menus: hung), layout: { .american }).read(app: 1, within: .seconds(1)) == .unreadable)
    }

    @Test func 单个卡住的菜单跳过_其余照读并标明不完整() async {
        let tree = FakeMenus([.menu("文件", [.key("存储", "S")], delay: .seconds(9)), .menu("编辑", [.key("撤销", "Z")])])
        #expect(await tree.read() == .loaded([MenuKey(title: "撤销", menu: "编辑", combo: KeyCombo(6, .command))], partial: true))
    }
    @Test func 读失败的菜单跳过_其余照读并标明不完整() async {
        let tree = FakeMenus([.menu("文件", [.key("存储", "S")], fails: true), .menu("编辑", [.key("撤销", "Z")])])
        #expect(await tree.read() == .loaded([MenuKey(title: "撤销", menu: "编辑", combo: KeyCombo(6, .command))], partial: true))
    }
    @Test func 超过总预算就停_返回已读到的并标明不完整() async {
        let slow = Item(title: "慢", delay: .milliseconds(400))
        let tree = FakeMenus([.menu("文件", [.key("存储", "S"), slow, slow, slow, slow, .key("关闭", "F")]), .menu("编辑", [.key("撤销", "Z")])])
        #expect(await tree.read(within: .milliseconds(1500)) == .loaded([MenuKey(title: "存储", menu: "文件", combo: KeyCombo(1, .command))], partial: true))
        #expect(tree.reads == ["文件", "存储", "慢", "慢", "慢", "慢"])
        // 单次有上限，快到头时只等剩下的那一点，合起来不超过总预算。
        let timeouts = tree.state.withLock { $0.timeouts }
        #expect(timeouts.allSatisfy { $0 > .zero && $0 <= SystemMenuKeys.callLimit } && timeouts.last == .milliseconds(300))
    }
    @Test func 预算为零时一次也不调用() async {
        let tree = FakeMenus([.menu("文件", [.key("存储", "S")])])
        #expect(await tree.read(within: .zero) == .loaded([], partial: true))
        #expect(tree.state.withLock { $0.timeouts.isEmpty })
    }
    @Test func 取消后手上那一次读完就返回() async {
        let tree = FakeMenus([.menu("文件", [.key("存储", "S"), .key("关闭", "F"), .key("撤销", "Z")])]) { item in
            if item.title == "关闭" { withUnsafeCurrentTask { $0?.cancel() } }
        }
        #expect(await Task { await tree.read() }.value == .loaded([
            MenuKey(title: "存储", menu: "文件", combo: KeyCombo(1, .command)), MenuKey(title: "关闭", menu: "文件", combo: KeyCombo(3, .command)),
        ], partial: true))
        #expect(tree.reads == ["文件", "存储", "关闭"])
    }
}

/// 给得出菜单栏，之后再也不回应。
private struct Hung: MenuTree {
    let menus: FakeMenus
    var isAllowed: Bool { true }
    func menuBar(of pid: pid_t, timeout: Duration) throws(MenuFailure) -> Item { try menus.menuBar(of: pid, timeout: timeout) }
    func read(_ element: Item, timeout: Duration) throws(MenuFailure) -> MenuNode<Item> { throw MenuFailure() }
}

@Suite struct 菜单键换算 {
    func key(_ character: String? = nil, code: Int? = nil, glyph: Int? = nil, bits: Int = 0, layout: KeyLayout = .american) -> MenuKey? {
        MenuKey(MenuNode<Item>(title: "项", character: character, keyCode: code, glyph: glyph, modifiers: bits), menu: "菜单", layout: layout)
    }
    func combo(_ character: String? = nil, code: Int? = nil, glyph: Int? = nil, bits: Int = 0, layout: KeyLayout = .american) -> KeyCombo? {
        key(character, code: code, glyph: glyph, bits: bits, layout: layout)?.combo
    }

    static let bits: [(Int, KeyCombo.Modifiers, Bool)] = [
        (0, .command, false), (1, [.command, .shift], false), (2, [.command, .option], false), (4, [.command, .control], false), (8, [], false),
        (16, .command, true), (24, [], true), (15, [.shift, .option, .control], false),
    ]
    @Test(arguments: bits)
    func 修饰键位(bits: Int, modifiers: KeyCombo.Modifiers, usesGlobe: Bool) {
        let key = key("F", bits: bits)
        #expect(key?.combo == KeyCombo(3, modifiers) && key?.usesGlobe == usesGlobe)
    }
    @Test func 没有修饰键位时按带命令键算() {
        let node = MenuNode<Item>(title: "存储", character: "S")
        #expect(MenuKey(node, menu: "文件", layout: .american)?.combo == KeyCombo(1, .command))
    }
    @Test func 字符按布局反查_要按住上档才打得出的补上() {
        #expect(combo("F") == KeyCombo(3, .command) && combo("f") == KeyCombo(3, .command))   // 大写不代表 ⇧
        #expect(combo("?") == KeyCombo(44, [.command, .shift]) && combo("{") == KeyCombo(33, [.command, .shift]))
        #expect(combo("?", bits: 1) == KeyCombo(44, [.command, .shift]))
        #expect(combo("A", layout: .french) == KeyCombo(12, .command) && combo("1", layout: .french) == KeyCombo(18, [.command, .shift]))
        #expect(combo("ж") == nil)                                                             // 这个布局打不出
    }
    @Test func 主键区优先于小键盘和日文键() {
        #expect(combo("1") == KeyCombo(18, .command) && combo("_") == KeyCombo(27, [.command, .shift]))
    }
    @Test func 有键码用键码() {
        #expect(combo(code: kVK_F5, bits: 8) == KeyCombo(UInt16(kVK_F5)))
        #expect(combo("1", code: 83) == KeyCombo(83, .command))                               // 小键盘的 1，不改成主键区的
        #expect(combo("?", code: 44) == KeyCombo(44, [.command, .shift]))
        #expect(combo("A", code: 0) == KeyCombo(0, .command) && combo("S", code: 0) == KeyCombo(1, .command))
        #expect(combo("F", code: -1) == KeyCombo(3, .command) && combo("F", code: 65535) == KeyCombo(3, .command))
    }
    @Test func 特殊键走符号表() {
        #expect(combo(glyph: 0x0B) == KeyCombo(UInt16(kVK_Return), .command) && combo("\r") == KeyCombo(UInt16(kVK_Return), .command))
        #expect(combo(glyph: 0x17) == KeyCombo(UInt16(kVK_Delete), .command) && combo("\u{8}") == KeyCombo(UInt16(kVK_Delete), .command))
        #expect(combo(glyph: 0x0A) == KeyCombo(UInt16(kVK_ForwardDelete), .command) && combo("\u{F728}") == KeyCombo(UInt16(kVK_ForwardDelete), .command))
        #expect(combo(glyph: 0x64, bits: 24) == KeyCombo(UInt16(kVK_LeftArrow)) && combo("\u{F703}") == KeyCombo(UInt16(kVK_RightArrow), .command))
        #expect(combo(glyph: 0x6F) == KeyCombo(UInt16(kVK_F1), .command) && combo(glyph: 0x7A) == KeyCombo(UInt16(kVK_F12), .command))
        #expect(combo(glyph: 0x87) == KeyCombo(UInt16(kVK_F13), .command) && combo(glyph: 0x92) == KeyCombo(UInt16(kVK_F19), .command))
        #expect(combo("\u{F704}") == KeyCombo(UInt16(kVK_F1), .command) && combo("\u{F717}") == KeyCombo(UInt16(kVK_F20), .command))
        #expect(combo("\u{19}", bits: 4) == KeyCombo(UInt16(kVK_Tab), [.command, .control, .shift]))
        #expect(combo("F", glyph: 0x14) == KeyCombo(3, .command))                             // 认不得的符号，仍看字符
    }
}
