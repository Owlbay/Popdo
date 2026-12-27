import CryptoKit
import Foundation
import Words

enum HistoryKind: Int64, CaseIterable, Sendable { case text = 1, url, image, files }

/// 归好类、等着入库的一次复制。
enum Draft: Equatable, Sendable {
    case text(String, rich: [String: Data])
    case url(String, rich: [String: Data])
    case image(PasteboardImage)
    case files([URL])

    var kind: HistoryKind {
        switch self {
        case .text: .text
        case .url: .url
        case .image: .image
        case .files: .files
        }
    }
    /// 去重键：全文、所取那种格式的原始字节、按次序的路径。
    var hash: Data {
        switch self {
        case .text(let text, _), .url(let text, _): Data(SHA256.hash(data: Data(text.utf8)))
        case .image(let image): Data(SHA256.hash(data: image.data))
        case .files(let files): Data(SHA256.hash(data: Data(files.map(\.path).joined(separator: "\0").utf8)))
        }
    }
}

/// 一次复制带来的几种表示该记成什么。纯函数。
enum Snapshot {
    static let text = "public.utf8-plain-text", file = "public.file-url"
    static let rich = ["public.rtf", "public.html"]
    /// 多种图片格式只取一种，按这个次序。
    static let images = ["public.png", "public.jpeg", "public.heic", "public.tiff"]
    /// 网页的 HTML 可能极大，超过就只留纯文字。
    static let richLimit = 1 << 20

    static func sort(_ snapshot: PasteboardSnapshot) -> Draft? {
        // 访达附带的图标和文件名不看。
        if !snapshot.files.isEmpty { return .files(snapshot.files) }
        if let image = snapshot.image, prefersImage(over: snapshot.text) { return .image(image) }
        // 表格软件同时给文字和渲染图，落在这里。
        guard let text = snapshot.text, !text.allSatisfy(\.isWhitespace) else { return nil }
        let rich = snapshot.rich.values.reduce(0) { $0 + $1.count } > richLimit ? [:] : snapshot.rich
        return isURL(text) ? .url(text, rich: rich) : .text(text, rich: rich)
    }
    /// 没有文字，或文字只是图片的网址（浏览器「拷贝图像」）时，图片才是主角。
    static func prefersImage(over text: String?) -> Bool { text.map { $0.allSatisfy(\.isWhitespace) || isURL($0) } ?? true }

    /// 整段是单个带协议的网址。
    static func isURL(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 8192, !text.contains(where: \.isWhitespace), let mark = text.range(of: "://"), mark.lowerBound != text.startIndex, mark.upperBound != text.endIndex else { return false }
        return URL(string: text)?.scheme?.isEmpty == false
    }
    /// 列表里那一行：第一行非空文字，去掉首尾空白。
    static func title(of text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return String((line ?? "").prefix(200))
    }
    /// 多个文件的标题存进库里，语言是复制那一刻的，之后不改。
    static func title(of files: [URL]) -> String {
        let first = files.first?.lastPathComponent ?? ""
        return files.count > 1 ? tr("\(first) 等 \(files.count) 个") : first
    }
    /// 折叠大小写、全半角和变音，库里存的与用户输入的走同一遍。
    static func fold(_ text: String) -> String {
        String(text.prefix(20000)).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
