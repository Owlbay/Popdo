import CoreGraphics

/// 把行拼成一段文字，复制与取字共用。
public enum TextJoiner {
    /// 纵向间隙超过这么多倍行高就另起一段。
    private static let paragraphGap: CGFloat = 0.6

    public static func text(_ lines: [OcrLine], _ style: OcrPreferences.CopyStyle) -> String {
        guard style == .mergeParagraphs else { return lines.map(\.text).joined(separator: "\n") }
        var text = "", previous: OcrLine?
        for line in lines {
            if let previous {
                // 没有位置就看不出哪几行是一段。
                if let above = previous.frame, let below = line.frame, below.minY - above.maxY <= paragraphGap * max(above.height, below.height), below.maxY > above.minY {
                    text += isTight(previous.text.last) || isTight(line.text.first) ? "" : " "
                } else { text += "\n" }
            }
            text += line.text
            previous = line
        }
        return text
    }
    private static func isTight(_ character: Character?) -> Bool { character.map(\.isCJK) ?? true }
}
extension Character {
    /// 中日韩文字与它们的标点：单字成词，前后不空格。
    var isCJK: Bool {
        guard let scalar = unicodeScalars.first?.value else { return false }
        return switch scalar {
        case 0x2E80...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF, 0x20000...0x323AF: true
        default: false
        }
    }
}
