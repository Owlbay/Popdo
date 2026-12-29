import AppKit
import Contracts
import KeyDirectory
@testable import ShortcutsMap
import Testing
import ToolkitTestSupport

/// 分组、冲突、查找、反查、去处。
@MainActor @Suite struct 列表 {
    /// 一个查得出是系统哪一项，一个查不出是谁。
    static func clash() -> FakeDirectory {
        FakeDirectory([own("搜索", jay), own("剪贴板历史", KeyCombo(9, [.control, .command]), .occupied), own("区域截图", area), own("窗口截图", down),
                       own("截图翻译", KeyCombo(17, [.control, .command]), .featureOff(.init(id: "translate.panel", title: "翻译")))],
                      fixed: [fixed("复制", "截图选区", KeyCombo(36)), fixed("移动 1 像素", "截图选区", KeyCombo(126), KeyCombo(125)), fixed("更多动作", "搜索", KeyCombo(40, .command))],
                      system: [system("应用程序窗口", down), system("截屏和录制选项", KeyCombo(23, [.shift, .command]), "截屏"), system("平铺下半部", down, "窗口", globe: true), service("新建备忘录", jay)],
                      menu: [menu("新建", "文件", KeyCombo(45, .command)), menu("全选同类", "编辑", area), menu("下移一层", "排列", down), menu("进入全屏幕", "显示", KeyCombo(3), globe: true)])
    }

    // MARK: 分组

    @Test func 冲突组在最前_成对_不在原组重复_两行各有去处() async throws {
        let desk = try Desk(Self.clash()), model = try await desk.open()
        #expect(model.lines == ["⌄ 冲突 2", "窗口截图", "应用程序窗口", "剪贴板历史", "› 画板", "⌄ Popdo 3", "搜索", "区域截图", "截图翻译", "› 固定按键 3", "› 系统 3", MapList.blind])
        let own = try #require(model.row("窗口截图")), other = try #require(model.row("应用程序窗口")), alone = try #require(model.row("剪贴板历史"))
        #expect(own.reason == "「应用程序窗口」在用" && own.isConflict && own.keys == [Keystroke(down)] && own.destination == .edit("demo.窗口截图"))
        #expect(other.detail == "系统 · 调度中心" && other.keys.isEmpty && other.reason == nil && other.destination?.title == "打开系统设置")
        #expect(alone.reason == "已被占用" && alone.destination?.title == "去修改")
        try model.pick("应用程序窗口")
        #expect(model.destination?.title == "打开系统设置")
        try model.pick("窗口截图")
        #expect(model.destination == .edit("demo.窗口截图"))
        // 一个键一块底，查得出占用者的在前。
        let edges = model.items.compactMap { item -> MapItem.Edges? in if case .row(_, let edges) = item.body { edges } else { nil } }
        #expect(edges == [.top, .bottom, [.top, .bottom]])
    }
    @Test func 自己的两个动作同键_成对_第二行写自己的名字() async throws {
        let model = try await Desk(FakeDirectory([own("区域截图", area), own("窗口截图", area, .occupied)])).open()
        #expect(model.lines == ["⌄ 冲突 1", "窗口截图", "区域截图", "› 画板", MapList.blind])   // 全在冲突组里，就没有 Popdo 一组
        #expect(model.row("窗口截图")?.reason == "「区域截图」在用" && model.row("区域截图")?.detail == "Popdo" && model.row("区域截图")?.destination == .edit("demo.区域截图"))
    }
    @Test func 没有冲突时没有这一组() async throws {
        let model = try await Desk(FakeDirectory([own("搜索", jay)], system: [system("应用程序窗口", down)])).open()
        #expect(model.lines == ["› 画板", "⌄ Popdo 1", "搜索", "› 系统 1", MapList.blind])
        #expect(!model.lines.contains { $0.contains("冲突") || $0.contains("可用") })
    }
    @Test func 没设过快捷键_只有一行_去设置() async throws {
        let desk = try Desk(FakeDirectory()), model = try await desk.open()
        #expect(model.lines.prefix(3) == ["› 画板", "⌄ Popdo", "还没有设置快捷键"] && model.destination == .bind)
        model.go()
        #expect(desk.hosts.reveal.targets == [.shortcuts] && desk.component.panel == nil)
    }
    @Test func 前台是自己时没有当前应用一组() async throws {
        let model = try await Desk(Self.clash(), front: nil).open()
        #expect(!model.lines.contains("› 画板") && model.lines.contains("› 系统 3"))
    }
    @Test func 没在生效又没有原因的_留在原组_键帽半透明() async throws {
        let model = try await Desk(FakeDirectory([own("搜索", jay), own("窗口截图", down, .idle)], system: [system("应用程序窗口", down)])).open()
        #expect(model.lines.prefix(4) == ["› 画板", "⌄ Popdo 2", "搜索", "窗口截图"])
        let idle = try #require(model.row("窗口截图")), plain = try #require(model.row("搜索"))
        #expect(idle.isCapDimmed && idle.reason == nil && !idle.isConflict && idle.destination == .edit("demo.窗口截图"))
        #expect(!plain.isCapDimmed && !plain.isDimmed)
    }
    @Test func 末尾那句永远在最末() async throws {
        let desk = try Desk(Self.clash()), model = try await desk.open()
        model.toggle(.own)
        #expect(model.lines.last == MapList.blind)
        model.toggle(.app)
        #expect(await eventually { model.row("新建") != nil })
        #expect(model.lines.last == MapList.blind)
        model.type("截")
        #expect(model.lines.last == MapList.blind && model.rows.count > 2)
    }

    // MARK: 查找

    @Test func 按名称查_各组一起筛_收起的自动展开() async throws {
        let model = try await Desk(Self.clash()).open()
        model.type("截")
        // 「窗口截图」在冲突组里，命中一方就整块留下。固定按键按所在界面命中，系统按分类命中。
        #expect(model.lines == ["⌄ 冲突 1", "窗口截图", "应用程序窗口", "⌄ Popdo 2", "区域截图", "截图翻译", "⌄ 固定按键 2", "复制", "移动 1 像素", "⌄ 系统 1", "截屏和录制选项", MapList.blind])
        model.type("录音")
        #expect(model.items.isEmpty && model.message?.title == "没有结果" && model.message?.detail == nil && model.destination == nil && !model.hasFooter)
        model.type("")
        #expect(model.message == nil && model.lines.contains("› 固定按键 3"))
    }
    @Test func 按别名查_菜单名也算() async throws {
        let desk = try Desk(FakeDirectory([own("区域截图", area, aliases: ["框选"])], menu: [menu("下移一层", "排列", down)])), model = try await desk.open()
        model.type("框选")
        #expect(model.rows.map(\.title) == ["区域截图"])
        model.type("")
        model.toggle(.app)
        #expect(await eventually { model.row("下移一层") != nil })
        model.type("排列")
        #expect(model.rows.map(\.title) == ["下移一层"])
    }
    @Test func 按另一种语言的名称查() async throws {
        var capture = own("区域截图", area), minimize = system("最小化", down, "窗口")
        capture.searchNames = SearchNames(title: ["Capture Area"])
        minimize.searchNames = SearchNames(title: ["Minimize"], aliases: ["Windows"])
        let model = try await Desk(FakeDirectory([capture], system: [minimize])).open()
        for (query, title) in [("minimize", "最小化"), ("windows", "最小化"), ("capture", "区域截图")] {
            model.type(query)
            #expect(model.rows.map(\.title) == [title], "\(query)")
        }
    }
    @Test func 只写修饰键是筛选() async throws {
        let model = try await Desk(Self.clash()).open()
        model.type("⌃⌘")
        #expect(model.lines == ["⌄ 冲突 1", "剪贴板历史", "⌄ Popdo 3", "搜索", "区域截图", "截图翻译", "⌄ 系统 1", "新建备忘录", MapList.blind])
    }
    @Test func 查找时收起一组_换了词又展开_不记住() async throws {
        let desk = try Desk(Self.clash()), model = try await desk.open()
        model.type("截")
        model.toggle(.fixed)
        #expect(model.lines.contains("› 固定按键 2"))
        model.type("截图")
        #expect(model.lines.contains("⌄ 固定按键 2"))
        model.type("")
        #expect(model.lines.contains("› 固定按键 3"))
    }

    // MARK: 反查

    @Test func 打字始终跟着当前文字走() async throws {
        let find = own("查找", KeyCombo(3, .command)), five = own("刷新", KeyCombo(96, .command)), dee = own("目录", KeyCombo(2, .control)), erase = own("清空", KeyCombo(51, .control))
        let wide = own("全部查找", KeyCombo(3, [.control, .command]))
        let desk = try Desk(FakeDirectory([find, five, dee, erase, wide], system: [system("全屏幕", KeyCombo(3), "窗口", globe: true)])), panel = try await desk.open(), field = try desk.panel.field
        func type(_ text: String) throws -> [String] {
            field.stringValue = text
            try desk.panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
            #expect(field.stringValue == text && panel.query == text)
            return panel.rows.map(\.title)
        }
        #expect(try type("cmd f") == ["查找"])        // 写全了只认恰好相等，⌃⌘F 不算
        #expect(try type("cmd f5") == ["刷新"])
        #expect(try type("ctrl d") == ["目录"])
        #expect(try type("ctrl delete") == ["清空"])
        #expect(try type("fn f") == ["全屏幕"])
        #expect(try !type("F").contains { panel.row($0)?.keys.contains(Keystroke(KeyCombo(3), globe: true)) == true })
    }
    @Test func 反查照目录的次序_盖住的变灰_冲突的不变灰() async throws {
        let desk = try Desk(Self.clash()), model = try await desk.open()
        model.toggle(.app)
        #expect(await eventually { model.row("下移一层") != nil })
        model.type("ctrl down")
        #expect(model.lines == ["应用程序窗口", "窗口截图", "下移一层", MapList.blind])
        #expect(model.rows.map(\.detail) == ["系统 · 调度中心", "Popdo", "画板 · 排列"])
        #expect(model.rows.map(\.reason) == [nil, "「应用程序窗口」在用", "被盖住"])
        #expect(model.rows.map(\.isDimmed) == [false, false, true] && model.rows.allSatisfy(\.keys.isEmpty))
        #expect(model.rows[2].icon == .app && model.selectedTitle == "应用程序窗口" && model.destination?.title == "打开系统设置")
        model.type("⌘K")
        #expect(model.rows.map(\.detail) == ["Popdo · 搜索"] && model.rows[0].destination == nil)
    }
    @Test func 没有名称的保留键排第一_第二行不变灰() async throws {
        let model = try await Desk(FakeDirectory([own("区域截图", save)], reserved: [save])).open()
        model.type("ctrl cmd s")
        #expect(model.rows.map(\.title) == ["系统快捷键", "区域截图"])
        #expect(model.rows[0].detail == "系统设置里没有这一项" && model.rows[0].destination == nil)
        #expect(!model.rows[1].isDimmed && model.rows[1].reason == "系统可能在用")
    }
    /// 自己的行用不了时，反查与平时的列表一样变灰，原因也是同一句；用得了的不变灰。
    @Test func 反查时自己的行用不了也变灰_与平时的列表一致() async throws {
        let key = KeyCombo(8, .command), off = KeyCombo(17, [.control, .command])
        let desk = try Desk(FakeDirectory([own("截图翻译", off, .featureOff(.init(id: "translate.panel", title: "翻译"))), own("听写", jay, .needs([.init(id: "speech", title: "语音输入")])), own("录屏", area, .idle)],
                                          fixed: [fixed("复制", "截图选区", key), fixed("更多动作", "搜索", KeyCombo(40, .command))], system: [system("游戏叠层", key)]),
                            expanded: [.own, .fixed]), model = try await desk.open()
        for (typed, title, reason, isDimmed) in [("cmd c", "复制", "被系统盖住", true), ("ctrl cmd t", "截图翻译", "翻译未开启", true), ("ctrl cmd j", "听写", "需要语音输入", true), ("ctrl cmd a", "录屏", nil, false), ("cmd k", "更多动作", nil, false)] {
            model.type("")
            let usual = try #require(model.row(title))
            model.type(typed)
            let found = try #require(model.row(title), "\(typed)")
            #expect(found.isDimmed == isDimmed && usual.isDimmed == isDimmed && found.reason == reason && usual.reason == reason && found.spoken == title + (reason.map { "，\($0)" } ?? ""), "\(title)")
        }
    }
    @Test func 反查没有结果_两行文字() async throws {
        let model = try await Desk(Self.clash()).open()
        model.type("opt cmd k")
        #expect(model.items.isEmpty && model.message?.title == "没查到" && model.message?.detail == "其他应用的全局快捷键查不到" && model.listHeight == 104)
    }

    // MARK: 去处

    @Test func 每一类行的去处() async throws {
        let covering = system("聚焦", KeyCombo(40, .command), "聚焦")
        let desk = try Desk(FakeDirectory(
            [own("区域截图", area), own("截图翻译", jay, .featureOff(.init(id: "translate.panel", title: "翻译"))), own("截图 OCR", save, .needs([.init(id: "ocr.vision", title: "OCR")])),
             own("朗读", KeyCombo(15, [.control, .command]), .needs([]))],
            fixed: [fixed("复制", "截图选区", KeyCombo(36)), fixed("更多动作", "搜索", KeyCombo(40, .command))],
            system: [covering, service("新建备忘录", KeyCombo(45, [.control, .command])), service("加入清单", area)],
            menu: [menu("新建", "文件", KeyCombo(45, .command)), menu("全选同类", "编辑", area), menu("成组", "排列", KeyCombo(40, .command))]))
        let model = try await desk.open()
        for group in [MapGroup.fixed, .app, .system] { model.toggle(group) }
        #expect(await eventually { model.row("新建") != nil })
        let expected: [(String, Destination?)] = [
            ("区域截图", .edit("demo.区域截图")), ("截图翻译", .enable("translate.panel")), ("截图 OCR", .enable("ocr.vision")), ("朗读", .edit("demo.朗读")),
            ("复制", nil), ("更多动作", .systemSettings(covering)), ("聚焦", .systemSettings(covering)),
            ("新建", nil), ("全选同类", .edit("demo.区域截图")), ("成组", .systemSettings(covering)), ("加入清单", .edit("demo.区域截图")),
        ]
        for (title, destination) in expected {
            try model.pick(title)
            #expect(model.destination == destination, "\(title)")
        }
        try model.pick("新建备忘录")
        #expect(model.destination?.title == "打开系统设置")
        #expect(model.row("朗读")?.reason == "缺少它需要的功能" && model.row("截图 OCR")?.reason == "需要 OCR" && model.row("更多动作")?.reason == "被系统盖住" && model.row("加入清单")?.reason == "被「区域截图」盖住")
        #expect(model.row("截图翻译")?.isDimmed == true && model.row("全选同类")?.isDimmed == true)
    }
    @Test func 前往各走各的入口_然后收起() async throws {
        for (title, target) in [("区域截图", RevealTarget.shortcut("demo.区域截图")), ("截图翻译", .component("translate.panel"))] {
            let desk = try Desk(Self.clash()), model = try await desk.open()
            try model.pick(title)
            model.go()
            #expect(desk.hosts.reveal.targets == [target] && desk.component.panel == nil)
        }
        let desk = try Desk(Self.clash()), model = try await desk.open()
        try model.pick("应用程序窗口")
        model.go()
        #expect(desk.directory.opened.map(\.title) == ["应用程序窗口"] && desk.hosts.reveal.targets.isEmpty && desk.component.panel == nil)
    }
    @Test func 没有去处的行不前往() async throws {
        let desk = try Desk(Self.clash()), model = try await desk.open()
        model.toggle(.fixed)
        try model.pick("复制")
        #expect(model.destination == nil)
        model.go()   // ⏎ 与双击走的都是这一个
        #expect(desk.component.panel != nil && desk.hosts.reveal.targets.isEmpty && desk.directory.opened.isEmpty)
    }
    @Test func 没领到能力时没有去处_其余照常() async throws {
        let missing: Set<CapabilityID> = [Capability.reveal.id, Capability.permissions.id, Capability.preferences.id]
        let desk = try Desk(Self.clash(), without: missing), model = try await desk.open()
        try model.pick("区域截图")
        #expect(model.destination == nil)
        try model.pick("应用程序窗口")
        #expect(model.destination?.title == "打开系统设置")
        desk.directory.outcome = .needsPermission
        model.toggle(.app)
        #expect(await eventually { model.row("需要「\(Permission.accessibility.shortName)」权限") != nil && !model.isReading })
        #expect(model.selectedTitle == "需要「\(Permission.accessibility.shortName)」权限" && model.destination == nil)
    }
    @Test func 旁白念名称_键_原因() async throws {
        let model = try await Desk(Self.clash()).open()
        #expect(model.row("窗口截图")?.spoken == "窗口截图，Control 下箭头，「应用程序窗口」在用")
        model.toggle(.fixed)
        #expect(model.row("移动 1 像素")?.spoken == "移动 1 像素，上箭头、下箭头")
    }
}
