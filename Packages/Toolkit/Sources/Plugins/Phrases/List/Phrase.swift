import Foundation

/// 一条常用短语。
public struct Phrase: Codable, Sendable, Identifiable, Equatable {
    /// 上限按看到的字数算，一个表情算一个字。
    public static let titleLimit = 60, textLimit = 4000

    public let id: UUID
    /// 没起标题是 nil。全是空白的，存盘时也改成 nil。
    public var title: String?
    /// 原样，不去空白。
    public var text: String
    public let created: Date
    public var modified: Date
    public init(id: UUID = UUID(), title: String? = nil, text: String, created: Date = Date(), modified: Date? = nil) {
        self.id = id; self.title = title; self.text = text; self.created = created; self.modified = modified ?? created
    }

    /// 标题，没有就是内容第一个非空行，去掉首尾空白。只取前 60 字。不存盘。
    public var name: String {
        if let title, !title.allSatisfy(\.isWhitespace) { return String(title.prefix(Self.titleLimit)) }
        return text.drop(while: \.isWhitespace).prefix { !$0.isNewline }.prefix(Self.titleLimit).trimmingCharacters(in: .whitespaces)
    }
}
