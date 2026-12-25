import Contracts
import Foundation
import Words

/// 带不带地球仪键算两个键。Popdo 自己的键 `globe` 恒为 false。
public struct Keystroke: Hashable, Sendable {
    public var combo: KeyCombo
    public var globe: Bool
    public init(_ combo: KeyCombo, globe: Bool = false) { self.combo = combo; self.globe = globe }

    /// 地球仪键写在最前，如「🌐⌃F」。
    @MainActor public var displayText: String { (globe ? "🌐" : "") + combo.displayText }
    @MainActor public var spokenText: String { globe ? tr("地球仪 \(combo.spokenText)") : combo.spokenText }
}

/// 查找词里写的键。
public struct KeyQuery: Sendable, Equatable {
    private var modifiers: KeyCombo.Modifiers = [], globe = false
    /// 去掉修饰键剩下的那个词，小写、不含空格。
    private var key = ""

    public init(_ text: String) {
        var text = text.lowercased()
        func take(_ words: [String]) -> Bool {
            words.reduce(false) { found, word in
                guard text.contains(word) else { return found }
                text = text.replacingOccurrences(of: word, with: " ")
                return true
            }
        }
        globe = take(["globe", "地球仪", "🌐", "fn"])                                                // 不译：用户输入
        let names: [(KeyCombo.Modifiers, [String])] = [
            (.control, ["control", "ctrl", "⌃"]), (.option, ["option", "opt", "alt", "⌥"]), (.shift, ["shift", "⇧"]), (.command, ["command", "cmd", "⌘"]),
        ]
        for (modifier, words) in names where take(words) { modifiers.insert(modifier) }
        key = text.filter { !$0.isWhitespace && $0 != "+" }
        if key.count > 1 { key.removeAll { $0 == "-" } }                                      // cmd-s 里是连接号，⌘- 里是按键
    }

    /// 写全了才有：有主键，并且带了修饰键，或主键本身有专门名称（回车、F5、←）。反查用它，只认恰好这一个键。
    @MainActor public var stroke: Keystroke? {
        guard !key.isEmpty, key != "方向键" else { return nil }                                  // 不译：用户输入，「方向键」指四个键
        // 有专门名称的先查，不必读键盘布局。叫法对得上几个键时取键码小的：主键区、⌫、⏎ 都在前面。
        let codes = (UInt16(0)..<128).map { KeyCombo($0, modifiers) }
        guard let combo = codes.first(where: { $0.isNamedKey && isKey($0) }) ?? (hasModifiers ? codes.first { !$0.isNamedKey && isKey($0) } : nil) else { return nil }
        return Keystroke(combo, globe: globe)
    }
    /// 筛选用，比反查宽：写「⌘S」时 ⌃⌘S 也算。单个字母更可能是在按名称找，要写了修饰键才当按键。
    @MainActor public func matches(_ stroke: Keystroke) -> Bool {
        guard hasModifiers else { return (key.count > 1 || stroke.combo.isNamedKey) && isKey(stroke.combo) }
        return (stroke.globe || !globe) && stroke.combo.modifiers.isSuperset(of: modifiers) && (key.isEmpty || isKey(stroke.combo))
    }
    private var hasModifiers: Bool { globe || !modifiers.isEmpty }
    @MainActor private func isKey(_ combo: KeyCombo) -> Bool {
        let names = combo.searchNames
        return names.contains(key) || key.hasSuffix("键") && names.contains(String(key.dropLast()))   // 不译：用户输入，如「回车键」
    }
}
