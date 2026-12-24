import Carbon.HIToolbox
import Contracts
import Foundation

extension SystemKeyList {
    /// 默认键，被用户的改动覆盖，再与系统现在开着的键对一遍，对得上才列出。
    static func shortcuts(enabled: [[String: Any]], changes: [String: Any]) -> [Shortcut] {
        let live = Set(enabled.compactMap(RawKey.init(enabled:)).map(\.comparable))
        return SystemKeyTable.sections.flatMap { section in
            section.keys.compactMap { key -> Shortcut? in
                let change = changes[String(key.id)] as? [String: Any]
                guard isOn(change?["enabled"]) ?? !key.off,
                      let raw = (change?["value"] as? [String: Any]).map(RawKey.init(change:)) ?? key.standard.map({ RawKey(combo: $0, function: key.globe) }),
                      live.contains(raw.comparable) else { return nil }
                return Shortcut(id: key.id, title: key.title, section: section.title, combo: raw.combo,
                                usesGlobe: raw.combo.carriesFunctionFlag ? key.globe : raw.function)
            }
        }
    }

    /// 与 `CarbonHotkeys.combos(in:)` 同一套规则：这里看到的保留键和录入时拦下的必须是同一批。服务层不能导入它，由测试对照。
    static func reserved(enabled: [[String: Any]], named: [Shortcut]) -> Set<KeyCombo> {
        Set(enabled.compactMap(RawKey.init(enabled:)).filter { key in
            guard key.function else { return true }
            guard key.combo.carriesFunctionFlag else { return false }
            return !key.combo.isArrow || [[.control], [.control, .shift]].contains(key.combo.modifiers)
        }.map(\.combo)).subtracting(named.filter { !$0.usesGlobe }.map(\.combo))
    }

    static func services(_ declared: [DeclaredService], changes: [String: Any], layout: KeyLayout) -> [MenuKey] {
        var seen: Set<String> = []
        return sorted(declared.compactMap { service in
            guard seen.insert(service.id).inserted else { return nil }        // 同一个应用装了两份
            let change = changes[service.id] as? [String: Any]
            // 键挂在「服务」菜单的那一项上，菜单里不显示它，键也就不起作用。两种写法是新旧系统各一种。
            guard isOn((change?["presentation_modes"] as? [String: Any])?["ServicesMenu"]) ?? isOn(change?["enabled_services_menu"]) ?? true,
                  let key = (change?["key_equivalent"] as? String).map(layout.written) ?? service.key.flatMap(layout.declared) else { return nil }
            return MenuKey(id: service.id, title: service.title(), combo: key.combo, usesGlobe: key.function)
        })
    }

    static func appShortcuts(_ menu: [String: Any], layout: KeyLayout) -> [MenuKey] {
        sorted(menu.compactMap { title, value in
            guard let key = (value as? String).flatMap(layout.written) else { return nil }
            // 用户写成「文件->导出」时，系统用 Esc 字符隔开各级菜单。
            let path = title.split(separator: "\u{1B}").joined(separator: " › ")
            return MenuKey(id: title, title: path, combo: key.combo, usesGlobe: key.function)
        })
    }
    /// 偏好里开关有写成布尔的，也有写成 0 和 1 的。
    private static func isOn(_ value: Any?) -> Bool? { (value as? NSNumber)?.boolValue }
    /// 来源是字典和目录，次序每次不同。
    private static func sorted(_ keys: [MenuKey]) -> [MenuKey] { keys.sorted { ($0.title, $0.id) < ($1.title, $1.id) } }
}

/// 一个键加系统数据里的 fn 位。
struct RawKey: Hashable {
    var combo: KeyCombo
    var function: Bool
    init(combo: KeyCombo, function: Bool) { self.combo = combo; self.function = function }

    /// `CopySymbolicHotKeys` 的一项，关着的和没有键的不要。
    init?(enabled item: [String: Any]) {
        guard item[kHISymbolicHotKeyEnabled] as? Bool == true, let code = item[kHISymbolicHotKeyCode] as? Int,
              let flags = item[kHISymbolicHotKeyModifiers] as? Int, (0..<0xFFFF).contains(code) else { return nil }
        self.init(code, flags, [(.command, cmdKey), (.option, optionKey), (.control, controlKey), (.shift, shiftKey)], function: 1 << 17)
    }
    /// 用户的改动，参数是「字符、键码、修饰键」。鼠标键和只有修饰键的写法不是组合键。
    init?(change value: [String: Any]) {
        guard value["type"] as? String ?? "standard" == "standard", let parameters = value["parameters"] as? [Int], parameters.count == 3,
              (0..<0xFFFF).contains(parameters[1]) else { return nil }
        self.init(parameters[1], parameters[2], [(.command, 1 << 20), (.option, 1 << 19), (.control, 1 << 18), (.shift, 1 << 17)], function: 1 << 23)
    }
    private init(_ code: Int, _ flags: Int, _ table: [(KeyCombo.Modifiers, Int)], function: Int) {
        combo = KeyCombo(UInt16(code), table.reduce(into: []) { if flags & $1.1 != 0 { $0.insert($1.0) } })
        self.function = flags & function != 0
    }
    /// 方向键这类总带 fn 位，有没有它说明不了什么，不拿来比。
    var comparable: RawKey { RawKey(combo: combo, function: function && !combo.carriesFunctionFlag) }
}

extension KeyCombo {
    /// 系统给功能键、方向键、翻页键这类的数据总带 fn 位；126 以上是调度中心等专用键。与 Hotkeys 里的同名规则一致。
    var carriesFunctionFlag: Bool { keyCode > 126 || Self.functionFlagged.contains(Int(keyCode)) }
    var isArrow: Bool { (UInt16(kVK_LeftArrow)...UInt16(kVK_UpArrow)).contains(keyCode) }
    private static let functionFlagged: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15,
        kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20, kVK_Help, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete,
        kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow,
    ]
}
