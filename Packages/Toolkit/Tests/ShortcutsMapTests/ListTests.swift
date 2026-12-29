import AppKit
import Contracts
import KeyDirectory
@testable import ShortcutsMap
import Testing
import ToolkitTestSupport

/// 分组、冲突、灰与淡、查找、反查、去处。
@MainActor @Suite struct 列表 {
    /// 一个查得出是系统哪一项，一个查不出是谁。
    static func clash() -> FakeDirectory {
        FakeDirectory([own("搜索", jay), own("剪贴板历史", KeyCombo(9, [.control, .command]), .occupied), own("区域截图", area), own("窗口截图", down),
                       own("截图翻译", KeyCombo(17, [.control, .command]), .featureOff(.init(id: "translate.panel", title: "翻译")))],
                      fixed: [fixed("复制", "截图选区", KeyCombo(36)), fixed("移动 1 像素", "截图选区", KeyCombo(126), KeyCombo(125)), fixed("更多动作", "搜索", KeyCombo(40, .command))],
                      system: [system("应用程序窗口", down), system("截屏和录制选项", KeyCombo(23, [.shift, .command]), "截屏"), system("平铺下半部", down, "窗口", globe: true), service("新建备忘录", jay)],
                      menu: [menu("新建", "文件", on: KeyCombo(45, .command)), menu("全选同类", "编辑", on: area), menu("下移一层", "排列", on: down), menu("进入全屏幕", "显示", on: KeyCombo(3), globe: true)])
    }

    // MARK: 分组

    @Test func 次序_当前应用_冲突_Popdo_固定按键_系统_末尾一句() async throws {
        let model = try await Desk(Self.clash()).open()
        #expect(model.lines == ["# 文件", "新建", "# 编辑", "全选同类", "# 排列", "下移一层", "# 显示", "进入全屏幕", "# 冲突", "窗口截图", "剪贴板历史", "# Popdo", "搜索", "区域截图", "截图翻译",
                                "# Popdo 固定按键", "复制 · 截图选区", "移动 1 像素 · 截图选区", "更多动作 · 搜索", "# 系统", "应用程序窗口", "截屏和录制选项", "平铺下半部", "新建备忘录", MapList.blind])
        #expect(model.list?.front.map(\.kind) == [.app, .app, .app, .app, .conflict, .own] && model.list?.rest.map(\.kind) == [.fixed, .system, .tail])
        #expect(model.list?.front.map(\.hasIcon) == [true, false, false, false, false, false] && model.list?.notice == nil)
    }
    @Test func 每个子菜单各成一组_菜单自己的项在前_子菜单跟在后面() async throws {
        let k = KeyCombo(40, .command)
        let model = try await Desk(FakeDirectory(menu: [
            menu("撤销", "编辑", on: k), menu("查找…", "编辑", "查找", on: k), menu("替换", "编辑", "查找", "高级", on: k), menu("查找下一个", "编辑", "查找", on: k), menu("全选", "编辑", on: k), menu("大写", "编辑", "转换", on: k),
            menu("粗体", "格式", "字体", on: k),
        ])).open()
        #expect(model.lines.prefix(12) == ["# 编辑", "撤销", "全选", "# 查找", "查找…", "查找下一个", "# 高级", "替换", "# 转换", "大写", "# 字体", "粗体"])   // 「格式」自己没有带快捷键的项，就没有这一组
    }
    @Test func 同名的组往上多写一层() {
        #expect(MapList.titles(of: [["编辑"], ["格式", "字体"], ["显示", "字体"], ["字体"]]) == ["编辑", "格式 › 字体", "显示 › 字体", "字体"])
        #expect(MapList.titles(of: [["甲", "丙", "丁"], ["乙", "丙", "丁"], ["戊", "丁"]]) == ["甲 › 丙 › 丁", "乙 › 丙 › 丁", "戊 › 丁"])
        #expect(MapList.titles(of: []) == [])
    }
    @Test func 冲突_原因与目录一字不差_占着的那一方留在自己的组里_两方都改得了() async throws {
        let desk = try Desk(Self.clash()), model = try await desk.open(), snapshot = try #require(model.snapshot)
        let ours = try #require(model.row("窗口截图")), other = try #require(model.row("应用程序窗口")), alone = try #require(model.row("剪贴板历史"))
        #expect(ours.reason == "「应用程序窗口」在用" && ours.isConflict && (ours.modifiers, ours.key) == ("⌃", "↓") && !ours.isDimmed && !ours.isKeyDimmed)
        #expect(alone.reason == "已被占用" && !other.isConflict && other.reason == nil)
        for row in model.allRows where row.isConflict { #expect(row.reason == snapshot.entries.first { $0.id == row.id }.flatMap(snapshot.reason)) }
        try model.pick("应用程序窗口")
        #expect(model.destination?.title == "打开系统设置")
        try model.pick("窗口截图")
        #expect(model.destination == .edit("demo.窗口截图"))
        // 冲突行两行高，第二行写原因。
        let tier = model.layout.tier, heights = model.layout.columns.flatMap(\.items).filter { $0.kind == .row(ours.id) }.map(\.height)
        #expect(heights == [tier.rowHeight * 2 - 6] && model.list?.conflicts == 2)
    }
    @Test func 自己的两个动作同键_没生效的进冲突组_占着的留在Popdo() async throws {
        let model = try await Desk(FakeDirectory([own("区域截图", area), own("窗口截图", area, .occupied)]), front: nil).open()
        #expect(model.lines == ["# 冲突", "窗口截图", "# Popdo", "区域截图", MapList.blind])
        #expect(model.row("窗口截图")?.reason == "「区域截图」在用" && model.row("区域截图")?.destination == .edit("demo.区域截图"))
    }
    @Test func 两个动作都没抢到同一个键_算一个键() async throws {
        let model = try await Desk(FakeDirectory([own("区域截图", down, .occupied), own("窗口截图", down, .occupied)]), front: nil).open()
        #expect(model.lines == ["# 冲突", "区域截图", "窗口截图", MapList.blind] && model.status == .conflicts(1))   // 全在冲突组里，就没有 Popdo 一组
    }
    @Test func 查得出是谁的冲突排前面() async throws {
        let model = try await Desk(FakeDirectory([own("甲", area, .occupied), own("乙", down)], system: [system("应用程序窗口", down)])).open()
        #expect(model.list?.front.first { $0.kind == .conflict }?.rows.map(\.name) == ["乙", "甲"])
    }
    @Test func 没有冲突时没有这一组_也不说没有冲突() async throws {
        let model = try await Desk(FakeDirectory([own("搜索", jay)], system: [system("应用程序窗口", down)]), front: nil).open()
        #expect(model.lines == ["# Popdo", "搜索", "# 系统", "应用程序窗口", MapList.blind] && model.status == .hint)
    }
    @Test func 没设过快捷键_只有一行_去设置() async throws {
        let desk = try Desk(FakeDirectory()), model = try await desk.open()
        #expect(model.lines == ["# Popdo", "还没有设置快捷键", MapList.blind])
        try model.pick("还没有设置快捷键")
        #expect(model.destination == .bind)
        model.go()
        #expect(desk.hosts.reveal.targets == [.shortcuts] && desk.component.panel == nil)
    }
    @Test func 前台是自己时没有当前应用_也不说明() async throws {
        let desk = try Desk(Self.clash(), front: nil), model = try await desk.open()
        #expect(model.list?.front.map(\.kind) == [.conflict, .own] && model.list?.notice == nil && desk.directory.reads == 0)
    }
    @Test func 固定按键_几个键连着写_修饰键不同的写全() async throws {
        let model = try await Desk(FakeDirectory(fixed: [fixed("移动 1 像素", "截图选区", KeyCombo(126), KeyCombo(125), KeyCombo(123), KeyCombo(124)), fixed("关闭", "长截图", KeyCombo(13, .command), KeyCombo(53)),
                                                         fixed("退出", "贴图", KeyCombo(53), KeyCombo(48)), fixed("放大", "贴图", KeyCombo(18, .command), KeyCombo(19, .command))],
                                                 system: [system("全屏幕", KeyCombo(3, .control), globe: true)])).open()
        func keys(_ name: String) -> [String] { model.row(name).map { [$0.modifiers, $0.key] } ?? [] }
        #expect(keys("移动 1 像素 · 截图选区") == ["", "↑↓←→"] && keys("关闭 · 长截图") == ["", "⌘W Esc"] && keys("退出 · 贴图") == ["", "Esc Tab"] && keys("放大 · 贴图") == ["⌘", "12"])
        #expect(keys("全屏幕") == ["🌐\u{FE0E}⌃", "F"])
    }

    // MARK: 灰与淡

    @Test func 现在不能用的都变灰_被盖住的只有键变淡() async throws {
        let directory = FakeDirectory([own("区域截图", area), own("截图翻译", jay, .featureOff(.init(id: "translate.panel", title: "翻译"))), own("听写", save, .needs([.init(id: "speech", title: "语音输入")])), own("录屏", down, .idle)],
                                      menu: [menu("粘贴", "编辑", on: KeyCombo(9, .command)), menu("拷贝", "编辑", on: KeyCombo(8, .command), isEnabled: false), menu("全选同类", "编辑", on: area), menu("编组", "排列", on: area, isEnabled: false)])
        let model = try await Desk(directory).open()
        for (name, isDimmed, isKeyDimmed) in [("区域截图", false, false), ("截图翻译", true, false), ("听写", true, false), ("录屏", false, true), ("粘贴", false, false), ("拷贝", true, false), ("全选同类", false, true), ("编组", true, true)] {
            let row = try #require(model.row(name))
            #expect(row.isDimmed == isDimmed && row.isKeyDimmed == isKeyDimmed && row.spoken.hasSuffix("现在不能用") == isDimmed, "\(name)")
        }
        try model.pick("全选同类")
        #expect(model.status == .reason("被「区域截图」盖住"))
        #expect(model.row("录屏")?.reason == nil && model.row("录屏")?.destination == .edit("demo.录屏"))
    }
    @Test func 旁白念名称_键_原因_变灰的念现在不能用() async throws {
        let directory = Self.clash()
        directory.menu.append(menu("拷贝", "编辑", on: KeyCombo(8, .command), isEnabled: false))
        let model = try await Desk(directory).open()
        #expect(model.row("窗口截图")?.spoken == "窗口截图，Control 下箭头，「应用程序窗口」在用")
        #expect(model.row("移动 1 像素 · 截图选区")?.spoken == "移动 1 像素 · 截图选区，上箭头、下箭头")
        #expect(model.row("拷贝")?.spoken == "拷贝，Command C，现在不能用" && model.row("截图翻译")?.spoken == "截图翻译，Control Command T，翻译未开启，现在不能用")
    }
    @Test func 悬停看全名与所在菜单() async throws {
        let model = try await Desk(FakeDirectory([own("窗口截图", down)], fixed: [fixed("复制", "截图选区", KeyCombo(36))], system: [system("应用程序窗口", down)], menu: [menu("合并所选图层", "排列", "图层", on: save)])).open()
        #expect(model.row("合并所选图层")?.hint == "合并所选图层\n排列 › 图层" && model.row("应用程序窗口")?.hint == "应用程序窗口\n调度中心")
        #expect(model.row("复制 · 截图选区")?.hint == "复制 · 截图选区" && model.row("窗口截图")?.hint == "窗口截图\n「应用程序窗口」在用")
    }

    // MARK: 查找。位置不变，只有明暗变。

    @Test func 按名称查_谁也不挪地方_底栏写几项() async throws {
        let model = try await Desk(Self.clash()).open(), layout = model.layout, lines = model.lines, size = model.size
        model.type("截")
        #expect(model.found == ["窗口截图", "区域截图", "截图翻译", "复制 · 截图选区", "移动 1 像素 · 截图选区", "截屏和录制选项"] && model.status == .finding("6 项"))
        model.type("录音")
        #expect(model.hits == [] && model.status == .finding("没有结果") && model.selection == nil)
        #expect(model.layout == layout && model.lines == lines && model.size == size)
        model.type("")
        #expect(model.hits == nil && model.layout == layout && model.status == .conflicts(2))
    }
    @Test func 按别名查_菜单名与子菜单名也算() async throws {
        let model = try await Desk(FakeDirectory([own("区域截图", area, aliases: ["框选"])], menu: [menu("下移一层", "排列", on: down), menu("左对齐", "排列", "对齐", on: save)])).open()
        for (query, found) in [("框选", ["区域截图"]), ("排列", ["下移一层", "左对齐"]), ("对齐", ["左对齐"])] {
            model.type(query)
            #expect(model.found == found, "\(query)")
        }
    }
    @Test func 按另一种语言的名称查() async throws {
        var capture = own("区域截图", area), minimize = system("最小化", down, "窗口")
        capture.searchNames = SearchNames(title: ["Capture Area"])
        minimize.searchNames = SearchNames(title: ["Minimize"], aliases: ["Windows"])
        let model = try await Desk(FakeDirectory([capture], system: [minimize])).open()
        for (query, title) in [("minimize", "最小化"), ("windows", "最小化"), ("capture", "区域截图")] {
            model.type(query)
            #expect(model.found == [title], "\(query)")
        }
    }
    @Test func 只写修饰键_含这些的都算() async throws {
        let model = try await Desk(Self.clash()).open()
        model.type("⌃⌘")
        #expect(model.found == ["全选同类", "剪贴板历史", "搜索", "区域截图", "截图翻译", "新建备忘录"] && model.status == .finding("6 项"))
    }
    @Test func 选中的没命中就不再选中_命中的留着() async throws {
        let model = try await Desk(Self.clash()).open()
        try model.pick("区域截图")
        model.type("截")
        #expect(model.selectedName == "区域截图")
        model.type("搜索")
        #expect(model.selection == nil)
    }

    // MARK: 反查

    @Test func 打字始终跟着当前文字走() async throws {
        let find = own("查找", KeyCombo(3, .command)), five = own("刷新", KeyCombo(96, .command)), dee = own("目录", KeyCombo(2, .control)), erase = own("清空", KeyCombo(51, .control))
        let wide = own("全部查找", KeyCombo(3, [.control, .command]))
        let desk = try Desk(FakeDirectory([find, five, dee, erase, wide], system: [system("全屏幕", KeyCombo(3), "窗口", globe: true)])), model = try await desk.open(), field = try desk.panel.field
        func type(_ text: String) throws -> [String] {
            field.stringValue = text
            try desk.panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
            #expect(field.stringValue == text && model.query == text && model.draft == text)
            return model.found
        }
        #expect(try type("cmd f") == ["查找"])        // 写全了只认恰好相等，⌃⌘F 不算
        #expect(try type("cmd f5") == ["刷新"])
        #expect(try type("ctrl d") == ["目录"])
        #expect(try type("ctrl delete") == ["清空"])
        #expect(try type("fn f") == ["全屏幕"])
        #expect(try !type("F").contains("全屏幕"))
    }
    /// 命中谁、谁先收到，都与目录的 `owners(of:)` 一致。
    @Test func 反查照目录的归属_写谁先收到() async throws {
        let model = try await Desk(Self.clash()).open(), snapshot = try #require(model.snapshot)
        for (typed, stroke, result) in [("ctrl down", Keystroke(down), "3 项，「应用程序窗口」先收到"), ("⌃⌘A", Keystroke(area), "2 项，「区域截图」先收到"), ("⌘K", Keystroke(KeyCombo(40, .command)), "1 项")] {
            model.type(typed)
            let owners = snapshot.owners(of: stroke)
            #expect(model.hits == Set(owners.map(\.entry.id)) && model.status == .finding(result), "\(typed)")
            if owners.count > 1 { #expect(result.contains("「\(owners[0].entry.title)」")) }
        }
    }
    @Test func 没有谁被盖住时不说先后_没生效的不算先收到() async throws {
        let close = KeyCombo(13, .command)
        let desk = try Desk(FakeDirectory([own("区域截图", save, .occupied)], fixed: [fixed("关闭", "贴图", close), fixed("关掉", "长截图", close)], system: [service("新建备忘录", save)], menu: [menu("导出", "文件", on: save)]))
        let model = try await desk.open()
        model.type("cmd w")
        #expect(model.status == .finding("2 项"))                        // 各在自己的窗口里
        model.type("ctrl cmd s")
        #expect(model.status == .finding("3 项，「导出」先收到"))          // 目录把没注册上的动作排在前面，按了到不了它
    }
    @Test func 没有名称的保留键_写系统保留() async throws {
        let model = try await Desk(FakeDirectory([own("区域截图", save)], reserved: [save, down])).open()
        model.type("ctrl down")
        #expect(model.hits == [] && model.status == .finding("系统保留"))
        model.type("ctrl cmd s")
        #expect(model.found == ["区域截图"] && model.status == .finding("1 项，系统保留"))
    }
    @Test func 反查没有结果() async throws {
        let model = try await Desk(Self.clash()).open()
        model.type("opt cmd k")
        #expect(model.hits == [] && model.status == .finding("没查到，其他应用的全局快捷键查不到"))
    }

    // MARK: 去处

    @Test func 每一类行的去处() async throws {
        let covering = system("聚焦", KeyCombo(40, .command), "聚焦")
        let model = try await Desk(FakeDirectory(
            [own("区域截图", area), own("截图翻译", jay, .featureOff(.init(id: "translate.panel", title: "翻译"))), own("截图 OCR", save, .needs([.init(id: "ocr.vision", title: "OCR")])),
             own("朗读", KeyCombo(15, [.control, .command]), .needs([]))],
            fixed: [fixed("复制", "截图选区", KeyCombo(36)), fixed("更多动作", "搜索", KeyCombo(40, .command))],
            system: [covering, service("新建备忘录", KeyCombo(45, [.control, .command])), service("加入清单", area)],
            menu: [menu("新建", "文件", on: KeyCombo(45, .command)), menu("全选同类", "编辑", on: area), menu("成组", "排列", on: KeyCombo(40, .command))])).open()
        let expected: [(String, Destination?)] = [
            ("区域截图", .edit("demo.区域截图")), ("截图翻译", .enable("translate.panel")), ("截图 OCR", .enable("ocr.vision")), ("朗读", .edit("demo.朗读")),
            ("复制 · 截图选区", nil), ("更多动作 · 搜索", .systemSettings(covering)), ("聚焦", .systemSettings(covering)),
            ("新建", nil), ("全选同类", .edit("demo.区域截图")), ("成组", .systemSettings(covering)), ("加入清单", .edit("demo.区域截图")),
        ]
        for (title, destination) in expected {
            try model.pick(title)
            #expect(model.destination == destination, "\(title)")
        }
        try model.pick("新建备忘录")
        #expect(model.destination?.title == "打开系统设置")
        #expect(model.row("朗读")?.reason == "缺少它需要的功能" && model.row("截图 OCR")?.reason == "需要 OCR" && model.row("更多动作 · 搜索")?.reason == "被系统盖住" && model.row("加入清单")?.reason == "被「区域截图」盖住")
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
    @Test func 没有去处的行不前往_末尾那句选不了() async throws {
        let desk = try Desk(Self.clash()), model = try await desk.open()
        try model.pick("复制 · 截图选区")
        #expect(model.destination == nil)
        model.go()   // ⏎ 与双击走的都是这一个
        #expect(desk.component.panel != nil && desk.hosts.reveal.targets.isEmpty && desk.directory.opened.isEmpty)
        try model.pick(MapList.blind)
        #expect(model.selectedName == "复制 · 截图选区")
    }
    @Test func 没领到能力时没有去处_其余照常() async throws {
        let missing: Set<CapabilityID> = [Capability.reveal.id, Capability.permissions.id, Capability.preferences.id], directory = Self.clash()
        directory.outcome = .needsPermission
        let desk = try Desk(directory, without: missing), model = try await desk.open()
        try model.pick("区域截图")
        #expect(model.destination == nil)
        try model.pick("应用程序窗口")
        #expect(model.destination?.title == "打开系统设置")
        #expect(model.list?.notice == .needsPermission(app: "画板") && !model.canAllow)
        model.allow()
        #expect(desk.component.panel != nil)
    }
}
