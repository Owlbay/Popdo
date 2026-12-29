import Contracts
import Darwin
@testable import KeyDirectory
import MenuKeys
import SystemKeys
import Testing

/// 规格第 5 节的两张表，一行一例。
@MainActor @Suite struct 冲突与盖住 {
    /// 第一张表里要系统数据的几行共用：⌃↓ 有名称，⌃⌘S 没有名称，⌘K 是固定按键。
    private func judge(_ keys: OwnKey...) async -> KeySnapshot {
        let desk = Desk(keys, fixed: [fixed("更多动作", "搜索", more, KeyCombo(36))], shortcuts: [system("应用程序窗口", down)], reserved: [save])
        return await desk.directory.addingSystem(to: desk.directory.ownSnapshot())
    }
    private func expect(_ state: OwnKey.State, _ combo: KeyCombo, _ trouble: KeyEntry.Trouble?, _ reason: String?, conflict: Bool, _ line: SourceLocation = #_sourceLocation) async {
        let snapshot = await judge(own("窗口截图", combo, state)), entry = snapshot.entry("窗口截图")
        #expect(entry != nil && entry?.trouble == trouble && entry?.isConflict == conflict, sourceLocation: line)
        #expect(snapshot.reason("窗口截图") == reason, sourceLocation: line)
        #expect(snapshot.conflicts == (conflict ? ["窗口截图"] : []), sourceLocation: line)
    }
    private let translate = OwnKey.Feature(id: "translate", title: "翻译"), ocr = OwnKey.Feature(id: "ocr", title: "OCR")

    @Test func 第1行_生效_与有名称的系统快捷键同键() async { await expect(.active, down, .usedBy("system:33"), "「应用程序窗口」在用", conflict: true) }
    @Test func 第2行_生效_与没有名称的保留键同键() async { await expect(.active, save, .maybeSystem, "系统可能在用", conflict: false) }
    @Test func 第3行_生效_都不是() async { await expect(.active, KeyCombo(38, .command), nil, nil, conflict: false) }
    @Test func 第4行_被占用_是自己的另一个动作() async {
        let snapshot = await judge(own("窗口截图", minimize, .occupied), own("区域截图", minimize))
        #expect(snapshot.trouble("窗口截图") == .usedBy("own:demo.区域截图") && snapshot.reason("窗口截图") == "「区域截图」在用")
        #expect(snapshot.conflicts == ["窗口截图"] && snapshot.trouble("区域截图") == nil)
    }
    @Test func 第5行_被占用_查不出是谁() async {
        await expect(.occupied, minimize, .occupied, "已被占用", conflict: true)
        // 自己的另一个动作也没生效，占着键的就不是它。
        let snapshot = await judge(own("窗口截图", minimize, .occupied), own("区域截图", minimize, .occupied), own("截图翻译", minimize, .featureOff(translate)))
        #expect(snapshot.reason("窗口截图") == "已被占用" && snapshot.reason("区域截图") == "已被占用")
    }
    @Test func 第6行_不合规_固定按键() async {
        await expect(.reserved, more, .fixedKey("fixed:fixed.搜索.更多动作"), "「搜索」的固定按键", conflict: true)
        let desk = Desk([own("窗口截图", down, .reserved)], fixed: [fixed("往下", "搜索", down)], shortcuts: [system("应用程序窗口", down)], reserved: [down])
        #expect(await desk.all().reason("窗口截图") == "「搜索」的固定按键")                              // 先于系统那几行
    }
    @Test func 第6行_没列出的固定按键也点名界面_先于系统那几行() async {
        let desk = Desk([own("窗口截图", minimize, .reserved), own("区域截图", save, .reserved), own("搜索", down, .reserved)],
                        fixed: [hidden("重试", "全部快捷键", minimize), hidden("粘贴", "窗口", save), hidden("往下", "搜索", down)], shortcuts: [system("应用程序窗口", down)], reserved: [save])
        let first = desk.directory.ownSnapshot(), second = await desk.directory.addingSystem(to: first)
        for snapshot in [first, second, desk.directory.refreshingOwn(in: second)] {
            #expect(["窗口截图", "区域截图", "搜索"].map { snapshot.reason($0) } == ["「全部快捷键」的固定按键", "「窗口」的固定按键", "「搜索」的固定按键"])
            #expect(snapshot.conflicts == ["窗口截图", "区域截图", "搜索"])
        }
    }
    @Test func 第6行_几个界面都有时先认列出的() async {
        let desk = Desk([own("窗口截图", minimize, .reserved), own("区域截图", save, .reserved)],
                        fixed: [hidden("复制", "窗口", minimize), fixed("复制", "贴图", minimize), fixed("复制", "编辑", minimize), hidden("粘贴", "窗口", save), hidden("粘贴", "编辑", save)])
        #expect(await desk.all().reason("窗口截图") == "「贴图」的固定按键" && desk.directory.ownSnapshot().reason("区域截图") == "「窗口」的固定按键")
    }
    /// 只用来判断撞上了谁：条目、计数、反查与没有它时一样。
    @Test func 没列出的固定按键不进条目与反查() async {
        func desk(_ more: FixedKey...) -> Desk { Desk([own("区域截图", save)], fixed: [fixed("更多动作", "搜索", KeyCombo(40, .command))] + more, shortcuts: [system("应用程序窗口", down)], menu: [menu("压缩图片", minimize)]) }
        let with = await desk(hidden("重试", "全部快捷键", minimize), hidden("往下", "窗口", down), hidden("更多", "窗口", KeyCombo(40, .command))).all(), without = await desk().all()
        #expect(with.entries == without.entries && with.entries.count == 4)
        for combo in [minimize, down, more, save] { #expect(with.owners(of: Keystroke(combo)) == without.owners(of: Keystroke(combo))) }
        #expect(with.lookup(Keystroke(minimize)) == ["压缩图片"])
    }
    @Test func 第7行_不合规_有名称的系统快捷键() async { await expect(.reserved, down, .usedBy("system:33"), "「应用程序窗口」在用", conflict: true) }
    @Test func 第8行_不合规_没有名称的保留键() async { await expect(.reserved, save, .reservedBySystem, "系统快捷键在用", conflict: true) }
    @Test func 第9行_不合规_都对不上() async { await expect(.reserved, KeyCombo(19, .shift), .unusable, "组合键不可用", conflict: true) }
    @Test func 第10行_系统拒绝() async { await expect(.refusedBySystem, down, .refusedBySystem, "系统不接受", conflict: true) }
    @Test func 第11行_功能没开启() async { await expect(.featureOff(translate), down, .featureOff("translate"), "翻译未开启", conflict: false) }
    @Test func 第12行_缺搭配_有功能能提供() async {
        await expect(.needs([translate]), down, .needs(["translate"]), "需要翻译", conflict: false)
        await expect(.needs([translate, ocr]), down, .needs(["translate", "ocr"]), "需要翻译或 OCR", conflict: false)
    }
    @Test func 第13行_缺搭配_没有功能能提供() async { await expect(.needs([]), down, .needs([]), "缺少它需要的功能", conflict: false) }
    @Test func 表里没有的撤下原因照常列出() async {
        await expect(.idle, down, .idle, nil, conflict: false)
        let idle = await judge(own("窗口截图", minimize, .idle)), active = await judge(own("窗口截图", minimize))
        #expect(idle.entry("窗口截图") != active.entry("窗口截图"))
    }
    @Test func 还没有系统数据时_不合规先写系统快捷键在用() async {
        let desk = Desk([own("甲", save, .reserved), own("乙", down, .reserved), own("丙", KeyCombo(19, .shift), .reserved), own("丁", more, .reserved)],
                        fixed: [fixed("更多动作", "搜索", more)], shortcuts: [system("应用程序窗口", down)], reserved: [save])
        let first = desk.directory.ownSnapshot(), second = await desk.directory.addingSystem(to: first)
        #expect(["甲", "乙", "丙", "丁"].map { first.reason($0) } == ["系统快捷键在用", "系统快捷键在用", "系统快捷键在用", "「搜索」的固定按键"])
        #expect(["甲", "乙", "丙", "丁"].map { second.reason($0) } == ["系统快捷键在用", "「应用程序窗口」在用", "组合键不可用", "「搜索」的固定按键"])
    }

    // MARK: 第二张表

    @Test func 应用菜单键被自己的全局键盖住() async {
        let snapshot = await Desk([own("区域截图", more)], menu: [menu("全选同类", more)]).all()
        #expect(snapshot.trouble("全选同类") == .coveredBy("own:demo.区域截图") && snapshot.reason("全选同类") == "被「区域截图」盖住")
        #expect(snapshot.trouble("区域截图") == nil && snapshot.conflicts.isEmpty)
    }
    @Test func 能不能用与所在子菜单不影响判断() async {
        func judge(_ path: [String], _ isEnabled: Bool) async -> KeySnapshot {
            let items = [("全选同类", more), ("最小化", minimize)].map { MenuKey(title: $0.0, menu: "排列", path: path, combo: $0.1, isEnabled: isEnabled) }
            return await Desk([own("区域截图", more)], shortcuts: [system("最小化", minimize)], menu: items).all()
        }
        for snapshot in [await judge(["排列"], true), await judge(["排列", "更多"], false)] {
            #expect(snapshot.reason("全选同类") == "被「区域截图」盖住" && snapshot.entries.last?.trouble == nil && snapshot.conflicts.isEmpty)
        }
    }
    @Test func 应用菜单键被系统盖住() async {
        let snapshot = await Desk(shortcuts: [system("应用程序窗口", down)], menu: [menu("下移一层", down)]).all()
        #expect(snapshot.trouble("下移一层") == .coveredBy("system:33") && snapshot.reason("下移一层") == "被系统盖住" && snapshot.conflicts.isEmpty)
    }
    @Test func 服务与App快捷键被自己的全局键盖住_不是冲突() async {
        let snapshot = await Desk([own("搜索", more), own("区域截图", save)], services: [item("新建备忘录", more)], appShortcuts: [item("导出", save)]).all()
        #expect(snapshot.reason("新建备忘录") == "被「搜索」盖住" && snapshot.reason("导出") == "被「区域截图」盖住")
        #expect(snapshot.trouble("搜索") == nil && snapshot.trouble("区域截图") == nil && snapshot.conflicts.isEmpty)
    }
    @Test func 服务与App快捷键被系统盖住_不看名称() async {
        let snapshot = await Desk(shortcuts: [system("最小化", minimize)], services: [item("最小化", minimize)], appShortcuts: [item("最小化", minimize)]).all()
        #expect(snapshot.entries.map { snapshot.reason(for: $0) } == [nil, "被系统盖住", "被系统盖住"])
    }
    @Test func 固定按键被系统盖住_不看名称() async {
        let snapshot = await Desk(fixed: [fixed("最小化", "窗口", KeyCombo(36), minimize)], shortcuts: [system("最小化", minimize)]).all()
        let row = snapshot.entries[0]
        #expect(row.source == .fixed("fixed.窗口.最小化", scope: "窗口") && snapshot.reason(for: row) == "被系统盖住" && !row.isConflict)
    }
    @Test func 没在生效的全局键盖不住别人() async {
        for state in [OwnKey.State.occupied, .reserved, .refusedBySystem, .featureOff(translate), .needs([]), .idle] {
            let snapshot = await Desk([own("区域截图", more, state)], services: [item("新建备忘录", more)], menu: [menu("全选同类", more)]).all()
            #expect(snapshot.trouble("全选同类") == nil && snapshot.trouble("新建备忘录") == nil, "\(state)")
        }
    }
    @Test func 系统与自己都是这个键时_写先收到的那个() async {
        let snapshot = await Desk([own("窗口截图", down)], shortcuts: [system("应用程序窗口", down)], menu: [menu("下移一层", down)]).all()
        #expect(snapshot.reason("下移一层") == "被系统盖住" && snapshot.reason("窗口截图") == "「应用程序窗口」在用")
    }

    // MARK: 不报的

    /// 一次只读一个应用，换一个应用时上一个的菜单不留下，也就没有两份可比。
    @Test func 不报_不同应用的菜单用同一个键() async {
        let desk = Desk(menu: [menu("下移一层", down)]), first = await desk.all()
        desk.menus.withLock { $0 = .loaded([menu("归档", down)], partial: false) }
        let second = await desk.directory.adding(app: 2, named: "备忘录", to: first)
        #expect(second.entries.map(\.title) == ["归档"] && second.trouble("归档") == nil && second.app == .loaded(name: "备忘录", partial: false))
    }
    @Test func 不报_固定按键与应用菜单键相同() async {
        let snapshot = await Desk(fixed: [fixed("更多动作", "搜索", more)], menu: [menu("插入链接", more)]).all()
        #expect(snapshot.entries.count == 2 && snapshot.entries.allSatisfy { $0.trouble == nil })
    }
    @Test func 不报_不同界面的固定按键相同() async {
        let snapshot = await Desk(fixed: [fixed("打开", "搜索", KeyCombo(36)), fixed("复制", "截图选区", KeyCombo(36))]).all()
        #expect(snapshot.entries.count == 2 && snapshot.entries.allSatisfy { $0.trouble == nil })
    }
    /// 系统里关掉的项不在来源给的清单里，同键的就没有对手。
    @Test func 不报_系统里已关闭的项() async {
        let desk = Desk([own("窗口截图", down)], shortcuts: [system("应用程序窗口", down)]), before = await desk.all()
        desk.list.withLock { $0.shortcuts = [] }
        let after = await desk.directory.addingSystem(to: before)
        #expect(before.conflicts == ["窗口截图"] && after.conflicts.isEmpty && after.entries.map(\.title) == ["窗口截图"])
    }
    @Test func 不报_与系统快捷键同名又同键的菜单项() async {
        let snapshot = await Desk(shortcuts: [system("最小化", minimize)], menu: [menu(" 最小化\n", minimize), menu("压缩图片", minimize)]).all()
        #expect(snapshot.entries.map { snapshot.reason(for: $0) } == [nil, nil, "被系统盖住"] && snapshot.entries[1].trouble == nil)
        #expect(snapshot.lookup(Keystroke(minimize)) == ["最小化", " 最小化\n", "压缩图片-"])
    }
    /// 系统快捷键的名称跟系统语言，菜单跟那个应用自己的语言：界面英文而系统中文、系统英文而应用中文、系统中文而应用英文。
    @Test(arguments: [("最小化", "Minimize", "最小化"), ("Minimize", "最小化", "最小化"), ("最小化", "Minimize", "Minimize")])
    func 不报_两边语言不同的同一项(title: String, other: String, item: String) {
        var shortcut = KeyEntry.entries(from: SystemKeyList(shortcuts: [system(title, minimize, id: 233)]))[0]
        shortcut.searchNames = SearchNames(title: [other])
        let others = [shortcut] + [item, "压缩图片"].map { KeyEntry(id: "menu:\($0)", title: $0, detail: "窗口", keys: [Keystroke(minimize)], source: .app(menu: "窗口")) }
        let snapshot = KeySnapshot(own: OwnKeys(), others: others, hasSystem: true, app: .loaded(name: "画板", partial: false))
        #expect(snapshot.entries.map { snapshot.reason(for: $0) } == [nil, nil, "被系统盖住"])
        #expect(snapshot.lookup(Keystroke(minimize)) == [title, item, "压缩图片-"])
    }
    @Test func 系统快捷键带着另一种语言的名称进目录() async {
        let one = system("最小化", minimize, id: 233), snapshot = await Desk(shortcuts: [one]).all()
        #expect(snapshot.entries.first?.searchNames == one.searchNames && !one.searchNames.title.isEmpty)
    }
    @Test func 不报_系统项互相重复() async {
        let snapshot = await Desk(shortcuts: [system("应用程序窗口", down), system("显示桌面", down, id: 36)]).all()
        #expect(snapshot.entries.allSatisfy { $0.trouble == nil } && snapshot.lookup(Keystroke(down)) == ["应用程序窗口", "显示桌面"])
    }
    @Test func 不报_服务与应用菜单键相同() async {
        let snapshot = await Desk(services: [item("新建备忘录", more)], menu: [menu("插入链接", more)]).all()
        #expect(snapshot.entries.count == 2 && snapshot.entries.allSatisfy { $0.trouble == nil })
        #expect(snapshot.lookup(Keystroke(more)) == ["插入链接", "新建备忘录-"])
    }
    @Test func 不报_前台是自己() async {
        let desk = Desk([own("区域截图", more)], menu: [menu("全选同类", more)]), before = desk.directory.ownSnapshot()
        #expect(await desk.directory.adding(app: getpid(), named: "Popdo", to: before) == before)
        #expect(before.app == nil && desk.reads.withLock(\.isEmpty))
    }

    // MARK: 同名同键与地球仪键

    @Test func 同名的菜单项照样算被自己的全局键盖住() async {
        let snapshot = await Desk([own("区域截图", minimize)], shortcuts: [system("最小化", minimize)], menu: [menu("最小化", minimize)]).all()
        #expect(snapshot.entries.last?.trouble == .coveredBy("own:demo.区域截图"))
        #expect(snapshot.lookup(Keystroke(minimize)) == ["最小化", "区域截图-", "最小化-"])
        let off = await Desk([own("区域截图", minimize, .reserved)], shortcuts: [system("最小化", minimize)], menu: [menu("最小化", minimize)]).all()
        #expect(off.entries.last?.trouble == nil && off.lookup(Keystroke(minimize)) == ["最小化", "区域截图-", "最小化"])
    }
    @Test func 只差地球仪键的是两个键() async {
        let snapshot = await Desk(shortcuts: [system("最小化", minimize, globe: true)], menu: [menu("最小化", minimize), menu("压缩图片", minimize)]).all()
        #expect(snapshot.entries.allSatisfy { $0.trouble == nil } && snapshot.lookup(Keystroke(minimize)) == ["最小化", "压缩图片"])
        #expect(snapshot.lookup(Keystroke(minimize, globe: true)) == ["最小化"])
    }
    @Test func 带地球仪键的不与自己的键相比() async {
        let f = KeyCombo(3, .control)
        let snapshot = await Desk([own("窗口截图", down), own("区域截图", f)], fixed: [fixed("往前", "编辑", KeyCombo(3))],
                                  shortcuts: [system("平铺下半部", down, globe: true, id: 240), system("应用程序窗口", down)],
                                  menu: [menu("进入全屏幕", f, globe: true), menu("往后", KeyCombo(3), globe: true)]).all()
        #expect(snapshot.trouble("窗口截图") == .usedBy("system:33") && snapshot.conflicts == ["窗口截图"])
        #expect(snapshot.trouble("进入全屏幕") == nil && snapshot.trouble("往后") == nil)
        #expect(snapshot.lookup(Keystroke(down)) == ["应用程序窗口", "窗口截图-"] && snapshot.lookup(Keystroke(down, globe: true)) == ["平铺下半部"])
        let other = await Desk([own("窗口截图", down)], shortcuts: [system("平铺下半部", down, globe: true)]).all()
        #expect(other.trouble("窗口截图") == nil)
    }
}
