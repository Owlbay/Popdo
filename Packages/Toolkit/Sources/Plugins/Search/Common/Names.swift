import Foundation

/// 一个名称用来匹配的三种写法，建一次、反复比。
public struct NameKey: Sendable, Hashable {
    /// 整个名称：NFC，不分大小写、全半角、变音符号。
    public let fold: String
    /// 去掉后缀后的全拼连写，夹着的字母数字原样保留；不含汉字时为空。
    public let py: String
    /// 同上，每个汉字取首字母。
    public let ini: String
    public init(fold: String, py: String, ini: String) { self.fold = fold; self.py = py; self.ini = ini }
}

/// 应用与文件共用的名称规则（APP-02、APP-03）。命令的四级排序在 `Contracts.CommandSearch`，级别数字与这里一致。
public enum Names {
    public static func key(_ name: String) -> NameKey {
        key(folded: fold(name))
    }
    static func key(folded fold: String) -> NameKey {
        // 十万个名称里大半是纯 ASCII，转写比这个判断慢三个数量级。
        guard fold.unicodeScalars.contains(where: isHan) else { return NameKey(fold: fold, py: "", ini: "") }
        var py = "", ini = "", run = ""
        // 一段连着的汉字整段转写：多音字要看前后的字（重庆）。
        func flush() {
            guard !run.isEmpty else { return }
            var syllables = latin(run)
            if syllables.count != run.count { syllables = run.flatMap { latin(String($0)) } }
            py += syllables.joined(); ini += syllables.compactMap(\.first).map(String.init).joined()
            run = ""
        }
        for character in stem(fold) {
            if character.unicodeScalars.contains(where: isHan) { run.append(character); continue }
            flush()
            if character.isLetter || character.isNumber { py.append(character); ini.append(character) }
        }
        flush()
        return NameKey(fold: fold, py: spelling(py), ini: ini)
    }

    public static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
    }
    /// 拿去和 `NameKey.py` 比的写法。ü 转写出来是 u，输入法里打的是 v（绿 lv、女 nv），两边都归到 u。
    public static func spelling(_ folded: String) -> String {
        folded.replacingOccurrences(of: "lv", with: "lu").replacingOccurrences(of: "nv", with: "nu")
    }

    /// 0 完全相同（或与去掉后缀的名称相同）｜1 前缀｜2 拼音首字母前缀｜3 包含（名称、全拼、首字母任一）｜nil 不匹配。
    /// - Parameter needle: 先过一遍 `fold(_:)`。
    public static func level(_ key: NameKey, _ needle: String) -> Int? {
        guard !needle.isEmpty else { return nil }
        if key.fold.hasPrefix(needle) { return key.fold == needle || stem(key.fold) == needle ? 0 : 1 }
        if key.ini.hasPrefix(needle) { return 2 }
        return key.fold.contains(needle) || key.py.contains(spelling(needle)) || key.ini.contains(needle) ? 3 : nil
    }

    /// 去掉后缀。最后一个点后面全是字母数字、且不全是数字才算后缀：「报价 2.1」没有后缀。
    public static func stem(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name }
        let tail = name[name.index(after: dot)...]
        guard !tail.isEmpty, tail.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), tail.contains(where: \.isLetter) else { return name }
        return String(name[..<dot])
    }
    private static func isHan(_ scalar: Unicode.Scalar) -> Bool { scalar.value > 0x2E7F && scalar.properties.isIdeographic }
    private static func latin(_ text: String) -> [String] {
        fold(text.applyingTransform(.toLatin, reverse: false) ?? "").split(separator: " ").map(String.init)
    }
}
