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

private let map = "Packages/Toolkit/Sources/Plugins/Shortcuts/Map", keys = "Packages/Toolkit/Sources/Services/KeyDirectory", names = "Packages/Toolkit/Sources/Services/SystemKeys"

/// 面板与权限那一行。系统快捷键取内置的那张表，别的条目是虚构的。写法见 `Verification/Languages/README.md`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    /// 测试造的名称。英文界面里换成英文的，长短才像真的。
    private static func said(_ chinese: String, _ english: String) -> String { Words.language == .en ? english : chinese }
    private static let canvasApp = said("画板", "Canvas"), translate = OwnKey.Feature(id: "translate", title: said("翻译", "Translate")), ocr = OwnKey.Feature(id: "ocr", title: said("识字", "Text Recognition"))
    private static let search = said("搜索", "Search"), region = said("区域截图", "Capture Area"), window = said("窗口截图", "Capture Window"), history = said("剪贴板历史", "Clipboard History")
    private static let clip = said("识别剪贴板图片", "Recognize Clipboard Image"), selected = said("翻译所选文字", "Translate Selected Text"), read = said("框选取字并复制", "Copy Text from Area")
    private static let thirds = said("左三分之二", "Left Two Thirds"), pause = said("暂停或继续记录", "Pause or Resume Clipboard History"), selection = said("截图选区", "Screenshot Selection")
    private static let copy = said("复制", "Copy"), menuFile = said("文件", "File"), menuArrange = said("排列", "Arrange"), new = said("新建", "New"), back = said("下移一层", "Send Backward"), note = said("新建备忘录", "New Note")
    private static let export = said("文件 › 导出", "File › Export"), long = said("将所选图层与下面的图层合并并保留原来的混合模式和蒙版", "Merge Selected Layers with the Layer Below, Keeping Blend Modes and Masks")
    private static let longer = said("将所选图层与下面的图层合并并保留原来的混合模式和蒙版以及图层样式再重新命名为新的图层组", "Merge Selected Layers with the Layer Below, Then Rename and Group the Result")
    private static let path = said("排列 › 对齐与分布 › 所选对象 › 相对于画布 › 水平方向 › 按中心点 › 忽略锁定的图层", "Arrange › Align and Distribute › Selected Objects › Relative to Canvas › Horizontal Centers")
    /// 后三个是系统给三角、放大镜、对勾符号的默认名，标了不念。
    private static let made = [canvasApp, translate.title, ocr.title, search, region, window, history, clip, selected, read, thirds, pause, selection, copy, menuFile, menuArrange, new, back, note, export, long, longer, path,
                               "Popdo", "⌘R", "Esc", "Control", "Option", "Shift", "Command", "warning", "search", "selected"]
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

    private func draw(_ name: String, _ desk: Desk) throws {
        let model = try desk.model, field = try desk.panel.field
        #expect(try Gallery.draw("ShortcutsMapTests-\(name)", from: [map, keys, names], made: Self.made) { Offscreen.host(MapView(model: model, field: field)) } == [], "\(name)")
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
                                      reserved: [save], menu: [menu(Self.new, Self.menuFile, KeyCombo(45, .command)), menu(Self.back, Self.menuArrange, k), menu(Self.long, Self.menuArrange, area)])
        let desk = try Desk(directory, front: Self.front, expanded: [.app, .own])
        try await desk.open()
        try draw("原因", desk)
        let model = try desk.model
        model.toggle(.app); model.toggle(.own); model.toggle(.fixed); model.toggle(.system)
        try draw("原因-固定按键与系统", desk)
        model.type("cmd k")
        try draw("反查", desk)
        model.type("opt cmd 9")
        try draw("反查-没查到", desk)
        model.type("zzz")
        try draw("没有结果", desk)
    }
    /// 名称、菜单路径长到一行写不下：第二段长，再带上原因，两样都长，都长还带原因。
    @Test func 长名称() async throws {
        let k = KeyCombo(40, .command)
        let desk = try Desk(FakeDirectory([own(Self.region, area)], system: [Self.builtIn(260, on: k)],
                                          menu: [menu(Self.new, Self.path, KeyCombo(45, .command)), menu(Self.back, Self.path, k), menu(Self.long, Self.path, KeyCombo(46, .command)), menu(Self.longer, Self.path, area)]), front: Self.front, expanded: [.app])
        try await desk.open()
        try draw("长名称", desk)
    }
    /// 内置表的一百项分几页画全。
    @Test func 系统快捷键() async throws {
        let all = SystemKeyTable.sections.flatMap(\.keys).map(\.id)
        for (page, start) in stride(from: 0, to: all.count, by: 12).enumerated() {
            let desk = try Desk(FakeDirectory(system: Self.builtIn(Array(all[start..<min(start + 12, all.count)]))), front: nil, expanded: [.system])
            try await desk.open()
            try draw("系统快捷键-\(page + 1)", desk)
        }
    }
    @Test func 当前应用() async throws {
        for (name, outcome) in [("没有权限", AppKeys.needsPermission), ("读不了", .unreadable(name: Self.canvasApp)), ("没读完", .loaded(name: Self.canvasApp, partial: true))] {
            let directory = FakeDirectory(menu: [menu(Self.new, Self.menuFile, KeyCombo(45, .command))])
            directory.outcome = outcome
            let desk = try Desk(directory, front: Self.front, expanded: [.app, .own])
            try await desk.open()
            try draw(name, desk)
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
    /// 画不进界面的：清单里的，与只念不显示的。
    @Test func 清单() throws {
        let manifest = MapComponent.manifest
        let lines = [manifest.title] + manifest.actions.map(\.title) + manifest.permissions.values + manifest.storedData + manifest.scopeTitles.values
        #expect(try Gallery.draw("ShortcutsMapTests-清单", from: [map]) {
            Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
        } == [])
    }
}
