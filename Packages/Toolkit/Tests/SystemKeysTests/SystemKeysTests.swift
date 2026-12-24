import Carbon.HIToolbox
import Contracts
import Foundation
@testable import Hotkeys
@testable import SystemKeys
import Testing

/// 全部是虚构的数据，不读这台电脑的快捷键。
private struct FakeSource: SystemKeySource {
    var enabled: @Sendable () -> [[String: Any]] = { [] }
    var changes: @Sendable () -> [String: Any] = { [:] }
    var declared: @Sendable () -> [DeclaredService] = { [] }
    var serviceStatus: @Sendable () -> [String: Any] = { [:] }
    var menu: @Sendable () -> [String: Any] = { [:] }
    /// 任何一处在主线程上读都算错。
    var onMain: @Sendable () -> Void = {}
    private func check() { if pthread_main_np() != 0 { onMain() } }
    func enabledKeys() -> [[String: Any]] { check(); return enabled() }
    func keyChanges() -> [String: Any] { check(); return changes() }
    func services() -> [DeclaredService] { check(); return declared() }
    func serviceChanges() -> [String: Any] { check(); return serviceStatus() }
    func appShortcuts() -> [String: Any] { check(); return menu() }
}

/// 美式键盘里用得到的几个键。
private let layout = KeyLayout(keys: [
    "a": .init(code: 0, shift: false), "d": .init(code: 2, shift: false), "f": .init(code: 3, shift: false), "h": .init(code: 4, shift: false),
    "b": .init(code: 11, shift: false), "e": .init(code: 14, shift: false), "8": .init(code: 28, shift: false), "*": .init(code: 28, shift: true),
    "/": .init(code: 44, shift: false), "?": .init(code: 44, shift: true),
])
private func read(_ source: FakeSource) async -> SystemKeyList { await SystemKeyReader(source: source, layout: { layout }).read() }

private let fn = 1 << 17
/// 系统给的一项。方向键与功能键总带 fn 位，照实加上。
private func live(_ code: Int, _ modifiers: Int = 0, on: Bool = true) -> [String: Any] {
    [kHISymbolicHotKeyCode: code, kHISymbolicHotKeyModifiers: KeyCombo(UInt16(code)).carriesFunctionFlag ? modifiers | fn : modifiers,
     kHISymbolicHotKeyEnabled: on]
}
private let control = 1 << 18, option = 1 << 19, command = 1 << 20, globe = 1 << 23
/// 用户改动里的一项。
private func change(_ code: Int, _ modifiers: Int, on: Bool = true) -> [String: Any] {
    ["enabled": on, "value": ["type": "standard", "parameters": [65535, code, modifiers]] as [String: Any]]
}

@Suite struct 系统快捷键 {
    @Test func 没改过的用默认键() async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_D, cmdKey | optionKey), live(kVK_ANSI_4, cmdKey | shiftKey)] }))
        #expect(list.shortcuts == [
            .init(id: 52, title: "打开/关闭隐藏程序坞", section: "程序坞", combo: KeyCombo(2, [.option, .command]), usesGlobe: false),
            .init(id: 30, title: "将所选区域的图片保存为文件", section: "截屏", combo: KeyCombo(21, [.command, .shift]), usesGlobe: false),
        ])
        #expect(list.reserved.isEmpty)
    }

    @Test func 默认键被用户的改动覆盖() async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_E, controlKey | optionKey)] }, changes: { ["52": change(kVK_ANSI_E, control | option)] }))
        #expect(list.shortcuts == [.init(id: 52, title: "打开/关闭隐藏程序坞", section: "程序坞", combo: KeyCombo(14, [.control, .option]), usesGlobe: false)])
        #expect(list.reserved.isEmpty)
    }
    @Test func 改动里只写了开关就还用默认键() async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_D, cmdKey | optionKey)] }, changes: { ["52": ["enabled": 1]] }))
        #expect(list.shortcuts.map(\.id) == [52])
    }

    @Test func 关掉的不出现() async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_D, cmdKey | optionKey, on: false), live(kVK_ANSI_Slash, cmdKey | shiftKey)] },
                                         changes: { ["52": change(kVK_ANSI_D, command | option, on: false)] }))
        #expect(list.shortcuts.map(\.title) == ["显示帮助菜单"])
        #expect(list.reserved.isEmpty)
    }
    /// 只看改动还不够：系统那边没有开着，就不列。
    @Test func 系统那边没有的不出现() async {
        let list = await read(FakeSource(changes: { ["52": change(kVK_ANSI_D, command | option)] }))
        #expect(list == SystemKeyList())
    }
    /// 键被占着，但占着它的不一定是默认关着的那一项。
    @Test func 默认关着的不去认领别人的键() async {
        let key = KeyCombo(28, [.option, .command])
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_8, cmdKey | optionKey)] }))
        #expect(list.shortcuts.isEmpty && list.reserved == [key])
        let on = await read(FakeSource(enabled: { [live(kVK_ANSI_8, cmdKey | optionKey)] }, changes: { ["15": ["enabled": true]] }))
        #expect(on.shortcuts.map(\.title) == ["打开或关闭缩放"] && on.reserved.isEmpty)
        let desktop = await read(FakeSource(enabled: { [live(kVK_ANSI_1, controlKey)] }))
        #expect(desktop.shortcuts.isEmpty && desktop.reserved == [KeyCombo(18, .control)])
    }
    @Test(arguments: [
        ["enabled": true, "value": ["type": "button", "parameters": [4, 2, 0]] as [String: any Sendable]],
        ["enabled": true, "value": ["type": "standard", "parameters": [65535, 65535, 0]] as [String: any Sendable]],
        ["enabled": true, "value": ["type": "standard", "parameters": [65535]] as [String: any Sendable]],
    ] as [[String: any Sendable]]) func 改成鼠标键或清空的不出现(_ change: [String: any Sendable]) async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_D, cmdKey | optionKey)] }, changes: { ["52": change] }))
        #expect(list.shortcuts.isEmpty && list.reserved == [KeyCombo(2, [.option, .command])])
    }

    @Test func 名单里没有的归为没有名称() async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_S, cmdKey | controlKey), live(kVK_ANSI_D, cmdKey | optionKey), live(kVK_ANSI_J, cmdKey, on: false)] }))
        #expect(list.shortcuts.map(\.id) == [52])
        #expect(list.reserved == [KeyCombo(1, [.command, .control])])
    }
}

@Suite struct 系统键里的地球仪键 {
    @Test func 字母键看数据里的标记() async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_F, controlKey | fn), live(kVK_ANSI_Q, fn)] }))
        #expect(list.shortcuts == [
            .init(id: 190, title: "快速备忘录", section: "调度中心", combo: KeyCombo(12), usesGlobe: true),
            .init(id: 237, title: "填充", section: "窗口", combo: KeyCombo(3, .control), usesGlobe: true),
        ])
        #expect(list.reserved.isEmpty)
    }
    /// 默认带地球仪键的项改成不带的，照改后的算；反过来也一样。
    @Test func 字母键改过后看改后的标记() async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_F, controlKey), live(kVK_ANSI_E, controlKey | fn)] },
                                         changes: { ["237": change(kVK_ANSI_F, control), "32": change(kVK_ANSI_E, control | globe)] }))
        #expect(list.shortcuts.map(\.title) == ["调度中心", "填充"])
        #expect(list.shortcuts.map(\.usesGlobe) == [true, false])
    }
    /// 数据里是 ⌃F，不能当成 🌐⌃F 的「填充」。
    @Test func 字母键的标记对不上就不算() async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_F, controlKey)] }))
        #expect(list.shortcuts.isEmpty && list.reserved == [KeyCombo(3, .control)])
    }

    /// 系统给的两项一模一样，只有内置表分得出。
    @Test func 同一个方向键带与不带各自列出() async {
        let list = await read(FakeSource(enabled: { [live(kVK_DownArrow, controlKey), live(kVK_DownArrow, controlKey)] }))
        #expect(list.shortcuts == [
            .init(id: 33, title: "应用程序窗口", section: "调度中心", combo: KeyCombo(125, .control), usesGlobe: false),
            .init(id: 243, title: "平铺下半部", section: "窗口", combo: KeyCombo(125, .control), usesGlobe: true),
        ])
        #expect(list.reserved.isEmpty)
    }
    /// 只剩带地球仪键的那一项时不能说它占着 ⌃↓；但录入时仍会拦，所以算没有名称的。
    @Test func 不带的那项关掉后只剩带的() async {
        let list = await read(FakeSource(enabled: { [live(kVK_DownArrow, controlKey)] }, changes: { ["33": change(kVK_DownArrow, control | globe, on: false)] }))
        #expect(list.shortcuts.map(\.title) == ["平铺下半部"] && list.shortcuts.allSatisfy(\.usesGlobe))
        #expect(list.reserved == [KeyCombo(125, .control)])
    }
    /// 用户的改动里方向键带不带标记都有可能，都要对得上。
    @Test(arguments: [0, 1 << 23]) func 方向键的标记不参与核对(_ flag: Int) async {
        let list = await read(FakeSource(enabled: { [live(kVK_UpArrow, optionKey)] }, changes: { ["32": change(kVK_UpArrow, option | flag)] }))
        #expect(list.shortcuts == [.init(id: 32, title: "调度中心", section: "调度中心", combo: KeyCombo(126, .option), usesGlobe: false)])
    }
}

@Suite struct 没有名称的保留键 {
    /// 每个键码配上全部修饰键，带与不带 fn 位、开着与关着各一份，另加几项残缺的。
    static var samples: [[String: Any]] {
        let modifiers = (0..<16).map { bits in [cmdKey, optionKey, controlKey, shiftKey].enumerated().reduce(0) { bits & 1 << $1.offset != 0 ? $0 | $1.element : $0 } }
        return (0..<200).flatMap { code in modifiers.flatMap { flags in [flags, flags | fn].map {
            [kHISymbolicHotKeyCode: code, kHISymbolicHotKeyModifiers: $0, kHISymbolicHotKeyEnabled: (code + flags) % 3 != 0] as [String: Any]
        } } } + [[:], [kHISymbolicHotKeyEnabled: true], live(0xFFFF, cmdKey), [kHISymbolicHotKeyEnabled: true, kHISymbolicHotKeyCode: -1, kHISymbolicHotKeyModifiers: 0]]
    }
    @MainActor @Test func 与录入时拦下的是同一批() {
        let expected = CarbonHotkeys.combos(in: Self.samples)
        #expect(!expected.isEmpty)
        #expect(SystemKeyList.reserved(enabled: Self.samples, named: []) == expected)
        // 有名称的只是分出去，合起来仍是这一批。
        let named = SystemKeyList.shortcuts(enabled: Self.samples, changes: [:]), rest = SystemKeyList.reserved(enabled: Self.samples, named: named)
        let own = Set(named.filter { !$0.usesGlobe }.map(\.combo))
        #expect(!own.isEmpty && own.isDisjoint(with: rest) && own.union(rest) == expected)
    }
    @MainActor @Test func 总带标记的键与录入时认的一样() {
        for code in UInt16(0)...300 { #expect(KeyCombo(code).carriesFunctionFlag == KeyCombo.carriesFunctionFlag(code), "键码 \(code)") }
    }
}

@Suite struct 服务与App快捷键 {
    static let sketch = "com.example.sketch - Make Sketch - makeSketch"
    static func declare(_ key: String?, name: String = "Make Sketch", title: String = "新建草图") -> DeclaredService {
        DeclaredService(bundle: "com.example.sketch", name: name, message: "makeSketch", key: key) { title }
    }
    private static func services(_ declared: [DeclaredService], _ changes: [String: Any] = [:]) -> [SystemKeyList.MenuKey] {
        SystemKeyList.services(declared, changes: changes, layout: layout)
    }

    @Test func 服务声明的键() {
        #expect(Self.services([Self.declare("d")]) == [.init(id: Self.sketch, title: "新建草图", combo: KeyCombo(2, .command), usesGlobe: false)])
        #expect(Self.services([Self.declare("D")]).map(\.combo) == [KeyCombo(2, [.command, .shift])])
        #expect(Self.services([Self.declare("*")]).map(\.combo) == [KeyCombo(28, [.command, .shift])])
        #expect(Self.services([Self.declare("$^@D")]).map(\.combo) == [KeyCombo(2, [.command, .control, .shift])])
        #expect(Self.services([Self.declare(nil), Self.declare("")]).isEmpty)
    }
    @Test func 服务的键被用户的改动覆盖() {
        #expect(Self.services([Self.declare("d")], [Self.sketch: ["key_equivalent": "@~b"]]).map(\.combo) == [KeyCombo(11, [.command, .option])])
        #expect(Self.services([Self.declare(nil)], [Self.sketch: ["key_equivalent": "#^b"]])
            == [.init(id: Self.sketch, title: "新建草图", combo: KeyCombo(11, .control), usesGlobe: true)])
        #expect(Self.services([Self.declare("d")], [Self.sketch: ["key_equivalent": ""]]).isEmpty)
        #expect(Self.services([Self.declare("d")], ["com.example.other - Make Sketch - makeSketch": ["key_equivalent": "@b"]]).map(\.combo) == [KeyCombo(2, .command)])
    }
    @Test func 关掉的服务不出现() {
        #expect(Self.services([Self.declare("d")], [Self.sketch: ["presentation_modes": ["ContextMenu": 0, "ServicesMenu": 0]]]).isEmpty)
        #expect(Self.services([Self.declare("d")], [Self.sketch: ["enabled_services_menu": 0]]).isEmpty)
        #expect(Self.services([Self.declare("d")], [Self.sketch: ["presentation_modes": ["ServicesMenu": 1]]]).count == 1)
    }
    @Test func 同一个服务只列一次且次序固定() {
        let list = Self.services([Self.declare("d", name: "B", title: "乙"), Self.declare("d"), Self.declare("d"), Self.declare("d", name: "A", title: "丙")])
        #expect(list.map(\.title) == ["丙", "乙", "新建草图"])
    }
    /// 没有键的不去翻对方的翻译表。
    @Test func 没有键的不取标题() {
        let service = DeclaredService(bundle: nil, name: "Quick", message: "runWorkflowAsService", key: nil) { Issue.record("不该取标题"); return "" }
        #expect(service.id == "(null) - Quick - runWorkflowAsService")
        #expect(Self.services([service]).isEmpty)
    }

    @Test(arguments: [
        ("@d", KeyCombo(2, .command)), ("~d", KeyCombo(2, .option)), ("^d", KeyCombo(2, .control)), ("$d", KeyCombo(2, .shift)),
        ("@~^$d", KeyCombo(2, [.command, .option, .control, .shift])),
        ("@D", KeyCombo(2, .command)),                                  // 大写不等于加 ⇧
        ("@?", KeyCombo(44, [.command, .shift])), ("@$/", KeyCombo(44, [.command, .shift])),
        ("@\u{F702}", KeyCombo(123, .command)), ("\u{F708}", KeyCombo(96)), ("\u{F717}", KeyCombo(90)),
        ("@\u{8}", KeyCombo(51, .command)), ("@\r", KeyCombo(36, .command)), ("^ ", KeyCombo(49, .control)), ("^\u{19}", KeyCombo(48, [.control, .shift])),
    ]) func App快捷键的写法(_ text: String, _ combo: KeyCombo) {
        #expect(SystemKeyList.appShortcuts(["导出": text], layout: layout) == [.init(id: "导出", title: "导出", combo: combo, usesGlobe: false)])
    }
    @Test func App快捷键带地球仪键() {
        #expect(SystemKeyList.appShortcuts(["导出": "#@f"], layout: layout) == [.init(id: "导出", title: "导出", combo: KeyCombo(3, .command), usesGlobe: true)])
    }
    /// 打不出的字符、只有修饰键、写坏的，都不列。
    @Test(arguments: ["", "@", "@@", "@df", "@語"]) func 认不出的不列(_ text: String) {
        #expect(SystemKeyList.appShortcuts(["导出": text], layout: layout).isEmpty)
    }
    @Test func 菜单路径写成一行() {
        let list = SystemKeyList.appShortcuts(["\u{1B}文件\u{1B}导出": "@e", "乱的": 3], layout: layout)
        #expect(list == [.init(id: "\u{1B}文件\u{1B}导出", title: "文件 › 导出", combo: KeyCombo(14, .command), usesGlobe: false)])
    }

    @Test func 从应用包里读声明() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SystemKeysTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func bundle(_ name: String, _ info: [String: Any]) throws -> URL {
            let url = root.appending(path: name), resources = url.appending(path: "Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appending(path: "Contents/Info.plist"))
            try Data(#""Make Sketch" = "新建草图"; "Find %WebSearchProvider@" = "用“%WebSearchProvider@”搜索";"#.utf8).write(to: resources.appending(path: "ServicesMenu.strings"))
            return url
        }
        func service(_ name: String, _ key: String?) -> [String: Any] {
            var item: [String: Any] = ["NSMenuItem": ["default": name], "NSMessage": "makeSketch"]
            if let key { item["NSKeyEquivalent"] = ["default": key] }
            return item
        }
        let app = try bundle("画板.app", ["CFBundleIdentifier": "com.example.sketch", "NSServices": [service("Make Sketch", "D"), service("Find %WebSearchProvider@", nil), ["坏的": 1]]])
        let found = LiveSystemKeys.services(in: app)
        #expect(found.map(\.id) == [Self.sketch, "com.example.sketch - Find %WebSearchProvider@ - makeSketch"])
        #expect(found.map(\.key) == ["D", nil])
        #expect(found.map { $0.title() } == ["新建草图", "用“搜索引擎”搜索"])
        #expect(LiveSystemKeys.services(in: try bundle("草图.workflow", ["NSServices": [service("Quick", nil)]])).map(\.id) == ["(null) - Quick - makeSketch"])
        #expect(LiveSystemKeys.services(in: try bundle("别的.bundle", ["NSServices": [service("Quick", nil)]])).isEmpty)
    }
}

/// 用系统自带的固定布局，不读这台电脑正在用的那个。
@MainActor @Suite struct 字符换回键码 {
    private static let ansi: UInt32 = 40, jis: UInt32 = 42
    private func keys(_ name: String, _ keyboard: UInt32 = ansi) throws -> [Character: KeyLayout.Key] {
        let found = TISCreateInputSourceList([kTISPropertyInputSourceID: "com.apple.keylayout.\(name)"] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource]
        return KeyLayout(try #require(found?.first), keyboard: keyboard).keys
    }

    @Test func 随布局变() throws {
        let us = try keys("US"), french = try keys("French")
        #expect(us["a"] == .init(code: 0, shift: false))
        #expect(us["?"] == .init(code: 44, shift: true))
        #expect(french["a"] == .init(code: 12, shift: false))
        #expect(french["é"] == .init(code: 19, shift: false))
        #expect(french["?"] == .init(code: 46, shift: true))
    }
    @Test func 小键盘不算() throws {
        #expect(try keys("US")["*"] == .init(code: 28, shift: true))
        #expect(try keys("French")["*"] == .init(code: 30, shift: true))
    }
    /// 普通键盘上没有哪个字符加不加 ⇧ 都打得出，日式键盘的「0」是。
    @Test func 不加上档键打得出的优先() throws {
        #expect(try keys("US", Self.jis)["0"] == .init(code: 29, shift: false))
    }
}

@Suite struct 读取系统的键 {
    @Test func 四类各归各的() async {
        let list = await read(FakeSource(enabled: { [live(kVK_ANSI_D, cmdKey | controlKey), live(kVK_ANSI_Slash, cmdKey | shiftKey)] },
                                         declared: { [服务与App快捷键.declare("d")] },
                                         serviceStatus: { [服务与App快捷键.sketch: ["key_equivalent": "@^d"]] },
                                         menu: { ["导出": "@^d"] }))
        #expect(list.shortcuts.map(\.title) == ["显示帮助菜单"])
        #expect(list.reserved == [KeyCombo(2, [.command, .control])])
        #expect(list.services.map(\.title) == ["新建草图"])
        #expect(list.appShortcuts.map(\.title) == ["导出"])
    }
    @MainActor @Test func 从主线程调用也在后台读() async {
        #expect(await read(FakeSource(onMain: { Issue.record("在主线程上读了") })) == SystemKeyList())
    }

    @Test func 内置表() {
        let keys = SystemKeyTable.sections.flatMap(\.keys)
        #expect(keys.count == 100 && Set(keys.map(\.id)).count == 100)
        #expect(SystemKeyTable.sections.map(\.title) == ["程序坞", "显示器", "调度中心", "窗口", "键盘", "输入法", "截屏", "演讲者前置", "聚焦", "无障碍", "App 快捷键"])
        #expect(keys.allSatisfy { !$0.title.isEmpty && ($0.standard != nil || !$0.globe) })
        // 同一个键有两个主人时，反查会答错。
        let standard = keys.compactMap { key in key.standard.map { RawKey(combo: $0, function: key.globe) } }
        #expect(Set(standard).count == standard.count)
    }
    @Test func 系统设置的地址() {
        #expect(SystemKeySettings.shortcuts.url.absoluteString == "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts")
        #expect(SystemKeySettings.services.url.absoluteString == "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Services")
    }
}
