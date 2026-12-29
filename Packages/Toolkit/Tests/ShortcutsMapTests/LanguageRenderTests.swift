import AppKit
import Contracts
@testable import KeyDirectory
import Look
@testable import ShortcutsMap
import SwiftUI
@testable import SystemKeys
import Testing
import ToolkitTestSupport
import Words

private let map = "Packages/Toolkit/Sources/Plugins/Shortcuts/Map", keys = "Packages/Toolkit/Sources/Services/KeyDirectory", systemNames = "Packages/Toolkit/Sources/Services/SystemKeys"

/// 整表与权限那一行。系统快捷键取内置的那张表，别的条目是虚构的。写法见 `scripts/languages/README.md`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    /// 测试造的名称。英文界面里换成英文的，长短才像真的。
    private static func said(_ chinese: String, _ english: String) -> String { Words.language == .en ? english : chinese }
    private static let canvasApp = said("画板", "Canvas"), translate = OwnKey.Feature(id: "translate", title: said("翻译", "Translate")), ocr = OwnKey.Feature(id: "ocr", title: said("OCR", "OCR"))
    private static let search = said("搜索", "Search"), region = said("区域截图", "Capture Area"), window = said("窗口截图", "Capture Window"), history = said("剪贴板历史", "Clipboard History")
    private static let clip = said("识别剪贴板图片", "Recognize Clipboard Image"), selected = said("翻译所选文字", "Translate Selected Text"), read = said("框选取字并复制", "Copy Text from Area")
    private static let thirds = said("左三分之二", "Left Two Thirds"), pause = said("暂停或继续记录", "Pause or Resume Clipboard History"), selection = said("截图选区", "Screenshot Selection")
    private static let copy = said("复制", "Copy"), menuFile = said("文件", "File"), menuArrange = said("排列", "Arrange"), new = said("新建", "New"), back = said("下移一层", "Send Backward"), note = said("新建备忘录", "New Note")
    private static let export = said("文件 › 导出", "File › Export"), long = said("将所选图层与下面的图层合并并保留原来的混合模式和蒙版", "Merge Selected Layers with the Layer Below, Keeping Blend Modes and Masks")
    private static let longer = said("将所选图层与下面的图层合并并保留原来的混合模式和蒙版以及图层样式再重新命名为新的图层组", "Merge Selected Layers with the Layer Below, Then Rename and Group the Result")
    private static let path = said("排列 › 对齐与分布 › 所选对象 › 相对于画布 › 水平方向 › 按中心点 › 忽略锁定的图层", "Arrange › Align and Distribute › Selected Objects › Relative to Canvas › Horizontal Centers")
    /// 后三个是系统给三角、放大镜、对勾符号的默认名，标了不念。
    private static let made = [canvasApp, translate.title, ocr.title, search, region, window, history, clip, selected, read, thirds, pause, selection, copy, menuFile, menuArrange, new, back, note, export, long, longer, path,
                               "Popdo", "⌘R", "Esc", "Control", "Option", "Shift", "Command", "warning", "search", "selected", "cmd k", "opt cmd 9", "zzz"]
    private static let front = FrontApp(pid: 4242, name: canvasApp, icon: nil)

    /// 内置表里的一批，没有默认键的给它一个。名称跟系统语言：系统是中文的电脑画英文时换成英文名，看放不放得下；中英混着的看 `没有权限` 那张。
    private static func builtIn(_ ids: [Int]? = nil) -> [KeyEntry] {
        KeyEntry.entries(from: SystemKeyList(shortcuts: SystemKeyTable.sections.flatMap { section in
            section.keys.filter { ids?.contains($0.id) ?? true }.map { .init(id: $0.id, title: inEnglish($0.title, $0.searchNames.title), section: inEnglish(section.title, section.searchNames.aliases), combo: $0.standard ?? KeyCombo(31, [.control, .option]), usesGlobe: $0.globe) }
        }))
    }
    private static func inEnglish(_ name: String, _ others: [String]) -> String {
        Words.language == .en ? ([name] + others).first { $0.allSatisfy { $0.isASCII || "“”’".contains($0) } } ?? name : name
    }
    private static func builtIn(_ id: Int, on combo: KeyCombo) -> KeyEntry { var entry = builtIn([id])[0]; entry.keys = [Keystroke(combo)]; return entry }

    private func draw(_ name: String, _ desk: Desk, also names: [String] = []) throws {
        let model = try desk.model, field = try desk.panel.field
        #expect(try Gallery.draw("ShortcutsMapTests-\(name)", from: [map, keys, systemNames], made: Self.made + names) { Offscreen.host(MapView(model: model, field: field)) } == [], "\(name)")
    }

    private func type(_ text: String, _ desk: Desk) throws { try desk.panel.field.stringValue = text; try desk.model.type(text) }

    // MARK: 画板上的那几张：同一个虚构的应用，同一块 1440 × 900 的屏幕

    /// 一组一行：菜单与子菜单的中英文名，后面是「键 中文/英文」，末尾的减号是现在不能用。
    private static let sample = """
        画板/Canvas|⌘, 设置…/Settings…|⌘H 隐藏画板/Hide Canvas|⌥⌘H 隐藏其他/Hide Others|⌘Q 退出画板/Quit Canvas
        文件/File|⌘N 新建/New|⇧⌘N 从模板新建…/New from Template…|⌘O 打开…/Open…|⌘W 关闭/Close|⌥⌘W 关闭全部/Close All|⌘S 保存/Save|⇧⌘S 另存为…/Save As…|⇧⌘E 导出…/Export…-|⌥⇧⌘E 导出所选…/Export Selection…-|⌘P 打印…/Print…
        编辑/Edit|⌘Z 撤销/Undo-|⇧⌘Z 重做/Redo-|⌘X 剪切/Cut-|⌘C 拷贝/Copy-|⌥⌘C 复制样式/Copy Style-|⌘V 粘贴/Paste|⌥⌘V 粘贴样式/Paste Style-|⌘D 再制/Duplicate-|⌘A 全选/Select All|⌃⌘A 全选同类/Select Similar-
        编辑/Edit>查找/Find|⌘F 查找…/Find…|⌘G 查找下一个/Find Next-|⇧⌘G 查找上一个/Find Previous-|⌘E 用所选内容查找/Use Selection for Find-
        插入/Insert|R 矩形/Rectangle|O 椭圆/Oval|L 直线/Line|T 文字/Text|P 钢笔/Pen|⇧⌘K 图片…/Image…
        文字/Text|⌘B 粗体/Bold-|⌘I 斜体/Italic-|⌘U 下划线/Underline-|⇧⌘. 放大字号/Bigger-|⇧⌘, 缩小字号/Smaller-
        排列/Arrange|⌘] 上移一层/Bring Forward-|⌘[ 下移一层/Send Backward-|⌥⌘] 移到最前/Bring to Front-|⌥⌘[ 移到最后/Send to Back-|⌘G 编组/Group-|⇧⌘U 取消编组/Ungroup-|⌘L 锁定/Lock-
        排列/Arrange>对齐/Align|⌥A 左对齐/Align Left-|⌥D 右对齐/Align Right-|⌥H 水平居中/Center Horizontally-|⌥W 顶对齐/Align Top-|⌥S 底对齐/Align Bottom-|⌥V 垂直居中/Center Vertically-
        显示/View|⌘= 放大/Zoom In|⌘- 缩小/Zoom Out|⌘0 适合窗口/Fit in Window|⌘1 实际大小/Actual Size|⌘' 网格/Grid|⌘; 参考线/Guides|⌥⌘1 图层栏/Layers|⌥⌘2 属性栏/Inspector|🌐F 进入全屏幕/Enter Full Screen
        窗口/Window|⌘M 最小化/Minimize|⌥⌘M 全部最小化/Minimize All|⌃Tab 下一个标签页/Next Tab-|⌃⇧Tab 上一个标签页/Previous Tab-
        帮助/Help|⇧⌘/ 画板帮助/Canvas Help
        """
    private static func pick(_ both: Substring) -> String { let parts = both.split(separator: "/"); return said(String(parts[0]), String(parts[1])) }
    private static func combo(_ text: Substring) -> (KeyCombo, globe: Bool) {
        let marks: [Character: KeyCombo.Modifiers] = ["⌃": .control, "⌥": .option, "⇧": .shift, "⌘": .command], base = text.drop { marks[$0] != nil || $0 == "🌐" }
        let code = (0..<128).first { KeyCombo($0).keyText == base } ?? 0
        return (KeyCombo(code, text.dropLast(base.count).reduce(into: []) { if let mark = marks[$1] { $0.insert(mark) } }), text.first == "🌐")
    }
    private static let sampleMenu: [KeyEntry] = sample.split(separator: "\n").enumerated().flatMap { index, line in
        let parts = line.split(separator: "|"), path = parts[0].split(separator: ">").map { pick($0) }
        return parts.dropFirst().enumerated().map { row, item in
            let isOff = item.last == "-", (key, name) = { ($0[0], $0[1]) }((isOff ? item.dropLast() : item).split(separator: " ", maxSplits: 1)), (combo, globe) = combo(key)
            return KeyEntry(id: "app:\(index).\(row)", title: pick(name), detail: path[0], keys: [Keystroke(combo, globe: globe)], source: .app(menu: path[0]), path: path, isEnabled: !isOff)
        }
    }
    private static func canvasDesk(hasConflict: Bool) throws -> Desk {
        let pin = said("从剪贴板钉住", "Pin from Clipboard"), text = said("截图 OCR", "Recognize Text in Area"), icon = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { place in
            NSColor.systemIndigo.setFill(); NSBezierPath(roundedRect: place.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7).fill(); return true
        }
        let own = [own(search, jay), own(history, hasConflict ? KeyCombo(9, [.control, .command]) : KeyCombo(9, [.option, .command]), hasConflict ? .occupied : .active), own(region, KeyCombo(2, [.control, .command])),
                   own(window, hasConflict ? down : KeyCombo(19, [.shift, .command])), own(pin, KeyCombo(35, [.control, .command])), own(text, KeyCombo(31, [.control, .command]))]
        let fixed = [fixed(copy, selection, KeyCombo(36)), fixed(said("保存", "Save"), selection, KeyCombo(1, .command)), fixed(said("更多动作", "More Actions"), search, KeyCombo(40, .command))]
        return try Desk(FakeDirectory(own, fixed: fixed, system: builtIn([32, 33, 79, 81, 28, 30, 184, 64]), menu: sampleMenu), front: FrontApp(pid: 4242, name: canvasApp, icon: icon))
    }
    private static let sampleNames = sampleMenu.flatMap { [$0.title] + $0.path } + [said("从剪贴板钉住", "Pin from Clipboard"), said("截图 OCR", "Recognize Text in Area"), said("保存", "Save"), said("更多动作", "More Actions")]

    @Test func 整表() async throws {
        let desk = try Self.canvasDesk(hasConflict: false), model = try await desk.open(), names = Self.sampleNames
        try draw("整表", desk, also: names)
        for _ in 0..<9 { model.showMore() }
        try draw("整表-最右", desk, also: names)
        for _ in 0..<9 { model.scroll(by: -9) }
        let word = Self.said("放大", "Zoom")
        try type(word, desk)
        try draw("整表-查找", desk, also: names + [word])
    }
    @Test func 整表_有冲突() async throws {
        let desk = try Self.canvasDesk(hasConflict: true), model = try await desk.open()
        try draw("整表-冲突", desk, also: Self.sampleNames)
        model.selectConflict()
        try draw("整表-冲突-选中", desk, also: Self.sampleNames)
    }

    @Test func 冲突() async throws {
        let one = KeyCombo(18, [.control, .command]), two = KeyCombo(19, [.control, .command]), three = KeyCombo(20, [.control, .command]), four = KeyCombo(21, [.control, .command]), five = KeyCombo(23, [.control, .command]), six = KeyCombo(22, .shift)
        let desk = try Desk(FakeDirectory([own(Self.window, down), own(Self.clip, one), own(Self.region, two), own(Self.thirds, two, .occupied), own(Self.history, save, .occupied),
                                           own(Self.search, three, .reserved), own(Self.selected, four, .reserved), own(Self.pause, five, .refusedBySystem), own(Self.read, six, .reserved)],
                                          fixed: [fixed(Self.copy, Self.selection, three)], system: [Self.builtIn(33, on: down), Self.builtIn(9, on: one)], reserved: [four]), front: Self.front)
        try await desk.open()
        try draw("冲突", desk)
    }
    /// 不算冲突的各种原因：自己的、当前应用的、固定按键的、服务的。
    @Test func 原因() async throws {
        let k = KeyCombo(40, .command), m = KeyCombo(46, .command)
        let directory = FakeDirectory([own(Self.region, area), own(Self.window, save), own(Self.selected, jay, .featureOff(Self.translate)), own(Self.clip, KeyCombo(18, [.control, .command]), .needs([Self.translate, Self.ocr])),
                                       own(Self.pause, KeyCombo(19, [.control, .command]), .needs([])), own(Self.history, KeyCombo(20, [.control, .command]), .idle)],
                                      fixed: [fixed(Self.copy, Self.selection, k)], system: [Self.builtIn(260, on: k), Self.builtIn(233, on: m)]
                                          + KeyEntry.entries(from: SystemKeyList(services: [.init(id: "a", title: Self.note, combo: area, usesGlobe: false)], appShortcuts: [.init(id: "b", title: Self.export, combo: k, usesGlobe: false)])),
                                      reserved: [save], menu: [menu(Self.new, Self.menuFile, on: KeyCombo(45, .command)), menu(Self.back, Self.menuArrange, on: k), menu(Self.long, Self.menuArrange, on: area)])
        let desk = try Desk(directory, front: Self.front)
        try await desk.open()
        try draw("原因", desk)
        let model = try desk.model
        try model.pick(Self.back)
        try draw("原因-选中", desk)
        try type("cmd k", desk)
        try draw("反查", desk)
        try type("opt cmd 9", desk)
        try draw("反查-没查到", desk)
        try type("zzz", desk)
        try draw("没有结果", desk)
    }
    /// 名称、子菜单名都长到一行写不下。
    @Test func 长名称() async throws {
        let k = KeyCombo(40, .command)
        let desk = try Desk(FakeDirectory([own(Self.region, area)], system: [Self.builtIn(260, on: k)],
                                          menu: [menu(Self.new, Self.path, on: KeyCombo(45, .command)), menu(Self.back, Self.path, on: k), menu(Self.long, Self.path, on: KeyCombo(46, [.control, .option, .shift, .command])), menu(Self.longer, Self.path, on: area)]), front: Self.front)
        try await desk.open()
        try draw("长名称", desk)
    }
    /// 内置表的一百项分几页画全。
    @Test func 系统快捷键() async throws {
        let all = SystemKeyTable.sections.flatMap(\.keys).map(\.id)
        let desk = try Desk(FakeDirectory(system: Self.builtIn(all)), front: nil), model = try await desk.open()
        var page = 1
        while true {
            try draw("系统快捷键-\(page)", desk)
            if model.more == nil { break }
            model.showMore(); page += 1
        }
    }
    @Test func 当前应用() async throws {
        for (name, outcome) in [("没有权限", AppKeys.needsPermission), ("读不了", .unreadable(name: Self.canvasApp)), ("没读完", .loaded(name: Self.canvasApp, partial: true)), ("没有快捷键", nil)] {
            let directory = FakeDirectory([own(Self.region, area)], system: Self.builtIn([32, 33]), menu: outcome == nil ? [] : [menu(Self.new, Self.menuFile, on: KeyCombo(45, .command))])
            directory.outcome = outcome
            let desk = try Desk(directory, front: Self.front), model = try await desk.open()
            try draw(name, desk)
            guard name == "没读完" || name == "读不了" else { continue }
            directory.menuGate = Gate()   // 停在重试的半路
            model.retry()
            try draw("\(name)-重试中", desk)
            directory.menuGate!.open()
            #expect(await eventually { !model.isReading })
        }
    }
    @Test func 正在读取() async throws {
        let directory = FakeDirectory(menu: [menu(Self.new, Self.menuFile, on: KeyCombo(45, .command))])
        directory.menuGate = Gate()
        let desk = try Desk(directory, front: Self.front), clock = Gate()
        desk.clock = clock; clock.open()
        let model = try await desk.open(waiting: false)
        #expect(await eventually { model.stage == .reading && directory.menuGate!.arrivals == 1 })
        try draw("正在读取", desk)
        directory.menuGate!.open()
        #expect(await eventually { model.stage == .sheet })
    }
    @Test func 按住显示() async throws {
        for (name, outcome) in [("按住", nil), ("按住-没有权限", AppKeys.needsPermission), ("按住-读不了", .unreadable(name: Self.canvasApp))] {
            let directory = FakeDirectory([own(Self.region, area)], system: Self.builtIn([32, 33]), menu: [menu(Self.new, Self.menuFile, on: KeyCombo(45, .command))])
            directory.outcome = outcome
            let desk = try Desk(directory, front: Self.front), shown = desk.component.showWhileHeld(), model = try desk.model
            #expect(await eventually { model.stage == .sheet })
            try draw(name, desk)
            shown?.cancel()
        }
    }
    @Test func 按键查找() async throws {
        let desk = try Desk(FakeDirectory([own(Self.region, area)], system: Self.builtIn([32, 33])), front: nil), model = try await desk.open()
        model.listen()
        try #require(model.isListening)
        try draw("等按键", desk)
        model.hear(Keystroke(KeyCombo(125, .control)))
        try draw("收到的键", desk)
    }
    @Test func 权限() throws {
        for (name, granted, asked) in [("没问过", false, false), ("问过没给", false, true), ("已允许", true, true)] {
            let desk = try Desk(FakeDirectory()), access = desk.hosts.permissions.access
            access.granted = granted ? [.accessibility] : []; access.askedBefore = asked ? [.accessibility] : []
            let context = desk.bench.settingsContext(for: "shortcuts.map")
            #expect(try Gallery.draw("ShortcutsMapTests-权限-\(name)", from: [map], made: Self.made) { Offscreen.host(MapPermissionSection(context), width: 588) } == [], "\(name)")
            context.close()
        }
    }
    @Test func 长按显示的开关() throws {
        for (name, isOn, granted) in [("关", false, false), ("开", true, true), ("开-没有权限", true, false)] {
            let desk = try Desk(FakeDirectory()), context = desk.bench.settingsContext(for: "shortcuts.map")
            desk.hosts.permissions.access.granted = granted ? [.accessibility] : []
            try context.preferences.save(MapSettings(holdsCommand: isOn))
            #expect(try Gallery.draw("ShortcutsMapTests-长按-\(name)", from: [map], made: Self.made) { Offscreen.host(MapHoldSection(context), width: 588) } == [], "\(name)")
            context.close()
        }
    }
    /// 画不进界面的：清单里的，与只念不显示的。
    @Test func 清单() throws {
        let manifest = MapComponent.manifest
        let lines = [manifest.title] + manifest.actions.map(\.title) + manifest.permissions.values + manifest.storedData + manifest.scopeTitles.values + [manifest.background].compactMap(\.self)
        #expect(try Gallery.draw("ShortcutsMapTests-清单", from: [map]) {
            Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
        } == [])
    }
}
