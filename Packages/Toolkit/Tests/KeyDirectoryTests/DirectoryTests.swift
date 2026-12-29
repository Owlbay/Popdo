import Contracts
@testable import KeyDirectory
import MenuKeys
import Testing

@MainActor @Suite struct 按键反查 {
    @Test func 次序是谁先收到_固定按键另列在最后() async {
        let snapshot = await Desk([own("窗口截图", down)], fixed: [fixed("往下", "搜索", down)], shortcuts: [system("应用程序窗口", down)],
                                  services: [item("新建备忘录", down)], appShortcuts: [item("导出", down)], menu: [menu("下移一层", down)]).all()
        #expect(snapshot.lookup(Keystroke(down)) == ["应用程序窗口", "窗口截图-", "导出-", "下移一层-", "新建备忘录-", "往下"])
        #expect(snapshot.lookup(Keystroke(save)).isEmpty)
    }
    /// 宿主按显示次序喂，与注册次序无关：先收到的是已注册成功的那个，没生效的几个照原来的次序跟在后面。
    @Test func 自己的几个动作同键时_已生效的在前() async {
        let snapshot = await Desk([own("窗口截图", minimize, .occupied), own("翻译", minimize, .featureOff(.init(id: "translate", title: "翻译"))), own("区域截图", minimize)],
                                  menu: [menu("最小化", minimize)]).all()
        #expect(snapshot.lookup(Keystroke(minimize)) == ["区域截图", "窗口截图-", "翻译-", "最小化-"])
        #expect(snapshot.entries.map(\.title) == ["窗口截图", "翻译", "区域截图", "最小化"])          // 平时的列表仍照宿主的次序
        let off = await Desk([own("窗口截图", minimize, .occupied), own("翻译", minimize, .idle)], menu: [menu("最小化", minimize)]).all()
        #expect(off.lookup(Keystroke(minimize)) == ["窗口截图", "翻译", "最小化"])
    }
    @Test func App快捷键与菜单键同一层_互不盖住() async {
        let snapshot = await Desk(appShortcuts: [item("导出", more)], menu: [menu("插入链接", more)]).all()
        #expect(snapshot.lookup(Keystroke(more)) == ["导出", "插入链接"])
    }
    @Test func 没有名称的保留键照列但不盖住() async {
        let desk = Desk([own("区域截图", save)], reserved: [save]), snapshot = await desk.all()
        let owners = snapshot.owners(of: Keystroke(save))
        #expect(owners.map(\.isCovered) == [false, false] && owners.map(\.entry.source) == [.reserved, .own("demo.区域截图")])
        #expect(owners[0].entry.title == "系统快捷键" && owners[0].entry.detail == "系统设置里没有这一项" && snapshot.reason(for: owners[0].entry) == nil)
        #expect(snapshot.reason(for: owners[1].entry) == "系统可能在用")
        #expect(!snapshot.entries.contains { $0.source == .reserved } && snapshot.lookup(Keystroke(save, globe: true)).isEmpty)

        desk.menus.withLock { $0 = .loaded([menu("全部存储", save)], partial: false) }
        #expect(await desk.all().lookup(Keystroke(save)) == ["系统快捷键", "区域截图", "全部存储-"])
        desk.own.global[0].state = .reserved
        let off = await desk.all()
        #expect(off.lookup(Keystroke(save)) == ["系统快捷键", "区域截图", "全部存储"] && off.trouble("全部存储") == nil)
        desk.own.global = []
        let alone = await desk.all()
        #expect(alone.lookup(Keystroke(save)) == ["系统快捷键", "全部存储"] && alone.trouble("全部存储") == nil)
    }
}

@MainActor @Suite struct 分步读取 {
    @Test func 第一步与重取自己的键都不读系统_不核对() async {
        let desk = Desk([own("区域截图", more)], shortcuts: [system("应用程序窗口", down)], menu: [menu("下移一层", down)])
        let first = desk.directory.ownSnapshot()
        #expect(desk.log.isEmpty && !first.hasSystem && first.app == nil && first.entries.map(\.id) == ["own:demo.区域截图"])
        let full = await desk.all()
        desk.log = []
        desk.own.global[0].combo = down
        let changed = desk.directory.refreshingOwn(in: full)
        #expect(desk.log.isEmpty && desk.reads.withLock(\.count) == 1)
        #expect(changed.hasSystem && changed.app == full.app && changed.entries.map(\.id) == full.entries.map(\.id))
        #expect(full.conflicts.isEmpty && changed.conflicts == ["区域截图"] && changed.reason("区域截图") == "「应用程序窗口」在用")
        desk.own.global[0].combo = save; desk.list.withLock { $0.reserved = [save] }
        #expect(desk.directory.refreshingOwn(in: changed).trouble("区域截图") == nil)                    // 用的是快照里的系统数据
    }
    @Test func 第二步先读完系统再核对一次_核对后的状态当场算数() async {
        let desk = Desk([own("区域截图", more, .occupied)])
        desk.onRecheck = { desk.own.global[0].state = .active }
        let first = desk.directory.ownSnapshot(), second = await desk.directory.addingSystem(to: first)
        #expect(desk.log == ["读系统", "核对"] && first.reason("区域截图") == "已被占用" && second.trouble("区域截图") == nil && second.hasSystem)
    }
    @Test func 后一步只增加条目_编号不变() async {
        let desk = Desk([own("区域截图", more), own("窗口截图", down, .reserved)], fixed: [fixed("往下", "搜索", KeyCombo(125))], shortcuts: [system("应用程序窗口", down)],
                        services: [item("新建", save)], appShortcuts: [item("新建", save)], menu: [menu("新建", save), menu("新建", save), menu("新建", minimize)])
        let first = desk.directory.ownSnapshot(), second = await desk.directory.addingSystem(to: first), third = await desk.directory.adding(app: 1, named: "画板", to: second)
        #expect(first.entries.map(\.id) == Array(second.entries.map(\.id).prefix(3)) && second.entries == Array(third.entries.prefix(6)))
        #expect(Set(third.entries.map(\.id)).count == 9 && third.entries.map(\.detail) == ["", "", "搜索", "调度中心", "服务", "App 快捷键", "排列", "排列", "排列"])
        // 再读一遍系统与菜单，菜单里的还在，编号也不变。
        let again = await desk.directory.adding(app: 1, named: "画板", to: desk.directory.addingSystem(to: third))
        #expect(again == third)
    }
    @Test func 名称别名与图标照宿主给的() {
        let desk = Desk()
        desk.own.global = [OwnKey(id: "demo.shot", title: "区域截图", aliases: ["截屏"], symbol: "crop", combo: save, state: .active)]
        let entry = desk.directory.ownSnapshot().entries[0]
        #expect(entry == KeyEntry(id: "own:demo.shot", title: "区域截图", aliases: ["截屏"], symbol: "crop", keys: [Keystroke(save)], source: .own("demo.shot")))
    }

    @Test func 菜单只读到一部分() async {
        let desk = Desk([own("区域截图", more)])
        desk.menus.withLock { $0 = .loaded([menu("全选同类", more)], partial: true) }
        let snapshot = await desk.all()
        #expect(snapshot.app == .loaded(name: "画板", partial: true) && snapshot.reason("全选同类") == "被「区域截图」盖住")
        #expect(desk.reads.withLock { $0.map(\.pid) == [1] && $0.map(\.budget) == [.milliseconds(1500)] })
    }
    @Test func 读菜单的上限可以由调用方给() async {
        let desk = Desk(menu: [menu("全选同类", more)])
        let snapshot = await desk.directory.adding(app: 1, named: "画板", to: desk.directory.ownSnapshot(), within: .seconds(5))
        #expect(desk.reads.withLock { $0.map(\.budget) == [.seconds(5)] } && snapshot.entries.map(\.title) == ["全选同类"])
    }
    @Test func 所在子菜单与能不能用带到条目上_别的条目没有() async {
        let find = MenuKey(title: "查找…", menu: "编辑", path: ["编辑", "查找"], combo: more, isEnabled: false)
        let snapshot = await Desk([own("区域截图", save)], fixed: [fixed("往下", "搜索", KeyCombo(125))], shortcuts: [system("应用程序窗口", down)],
                                  services: [item("新建备忘录", down)], appShortcuts: [item("导出", down)], menu: [find, menu("下移一层", minimize)]).all()
        #expect(snapshot.entries.map(\.path) == [[], [], [], [], [], ["编辑", "查找"], ["排列"]])
        #expect(snapshot.entries.map(\.isEnabled) == [true, true, true, true, true, false, true])
        #expect(snapshot.entry("查找…")?.source == .app(menu: "编辑") && snapshot.entry("查找…")?.detail == "编辑")
    }
    @Test func 两个子菜单里同名同键的两项编号不同_再读一遍不变() async {
        let keys = [["格式", "字体"], ["格式", "文本"], ["格式"]].map { MenuKey(title: "还原", menu: "格式", path: $0, combo: more) }
        let desk = Desk(menu: keys), first = await desk.all()
        #expect(Set(first.entries.map(\.id)).count == 3)
        // 能不能用、排在第几都不影响编号。
        desk.menus.withLock { $0 = .loaded(keys.reversed().map { var key = $0; key.isEnabled = false; return key }, partial: false) }
        #expect(await desk.all().entries.map(\.id) == first.entries.map(\.id).reversed())
    }
    @Test func 没有权限() async {
        let desk = Desk([own("区域截图", more)], shortcuts: [system("应用程序窗口", down)])
        desk.menus.withLock { $0 = .needsPermission }
        let snapshot = await desk.all()
        #expect(snapshot.app == .needsPermission && snapshot.entries.map(\.title) == ["区域截图", "应用程序窗口"])
    }
    @Test func 读不了() async {
        let desk = Desk([own("区域截图", more)])
        desk.menus.withLock { $0 = .unreadable }
        let snapshot = await desk.all()
        #expect(snapshot.app == .unreadable(name: "画板") && snapshot.entries.map(\.title) == ["区域截图"])
    }

    @Test func 服务开服务那一处_其余开快捷键() async {
        let desk = Desk(fixed: [fixed("往下", "搜索", down)], shortcuts: [system("应用程序窗口", down)], services: [item("新建备忘录", down)], appShortcuts: [item("导出", down)])
        let snapshot = await desk.all()
        desk.log = []
        for title in ["应用程序窗口", "新建备忘录", "导出", "往下"] { desk.directory.openSystemSettings(for: snapshot.entry(title)!) }
        #expect(desk.log == ["Shortcuts", "Services", "Shortcuts", "Shortcuts"])
    }
}
