import Contracts

/// 服务与 App 快捷键存的是字符，按当前键盘布局换回键码。
extension KeyLayout {
    /// 菜单键的写法：「@」⌘、「~」⌥、「^」⌃、「$」⇧、「#」地球仪键，最后一个字符是键。实测过系统自己怎么认：
    /// 大写字母不等于加 ⇧，修饰符号永远不当按键，后面多于一个字符就不算数。
    func written(_ text: String) -> RawKey? {
        var modifiers: KeyCombo.Modifiers = [], globe = false, rest = Substring(text)
        while let mark = rest.first, "@~^$#".contains(mark) {
            switch mark {
            case "@": modifiers.insert(.command)
            case "~": modifiers.insert(.option)
            case "^": modifiers.insert(.control)
            case "$": modifiers.insert(.shift)
            default: globe = true
            }
            rest.removeFirst()
        }
        guard rest.count == 1, let key = key(for: String(rest)) else { return nil }
        if key.shift { modifiers.insert(.shift) }
        return RawKey(combo: KeyCombo(key.code, modifiers), function: globe)
    }
    /// 应用声明的服务多半只写一个字符，⌘ 是默认带的，大写就是再加 ⇧。
    func declared(_ text: String) -> RawKey? {
        guard text.count == 1 else { return written(text) }
        return written((text == text.lowercased() ? "@" : "@$") + text)
    }
}
