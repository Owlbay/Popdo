/// 把先后得到的两段话接成一段：外接转写的分段、接着上一段再录的，用同一条规则。
public enum SpokenText {
    /// 挨着汉字、假名、全角标点就直接相连，别的文字之间空一格。已经有空白、或后一段以收尾的标点开头时不补。
    public static func join(_ old: String, _ new: String) -> String {
        guard let last = old.last, let first = new.first else { return old + new }
        let isTight = last.isWhitespace || first.isWhitespace || isUnspaced(last) || isUnspaced(first) || ",.;:!?…)]}".contains(first)
        return old + (isTight ? "" : " ") + new
    }
    /// 汉字、假名与全角标点，词之间不空格。谚文不在内：韩文分词要空格。
    private static func isUnspaced(_ character: Character) -> Bool {
        switch character.unicodeScalars.first!.value {
        case 0x2E80...0x312F, 0x3190...0x9FFF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF9F, 0x20000...0x3FFFF: true
        default: false
        }
    }
}
