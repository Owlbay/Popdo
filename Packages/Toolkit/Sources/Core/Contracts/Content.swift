import CoreGraphics
import Foundation
import Synchronization

/// 跨组件交接的全部内容类型。屏幕位置不在其中，见 `ScreenTarget`（XFR-03）。
public enum Content: Sendable {
    case empty
    case text(String)
    case file(FileRef)
    case image(ImageRef)
    /// 识别行；带 translation 时就是双语结果。
    case lines([TextLine])
    case video(FileRef)

    public enum Kind: Hashable, Sendable, CaseIterable { case empty, text, file, image, lines, video }
    public var kind: Kind {
        switch self {
        case .empty: .empty
        case .text: .text
        case .file: .file
        case .image: .image
        case .lines: .lines
        case .video: .video
        }
    }

    /// 给接收方另记一份占用。只由路由在交接时调用，接收方拿到手的就是自己的。
    public func transferred(to owner: Owner) throws(ActionError) -> Content {
        if case .image(let ref) = self { .image(try ref.transferred(to: owner)) } else { self }
    }
    /// 放弃自己这一份；非图像内容无须处理。
    public func release() { if case .image(let ref) = self { ref.release() } }
}

public struct TextLine: Sendable, Hashable {
    public var text: String
    public var translation: String?
    /// nil 表示服务没有给评分，按需校对处理。
    public var confidence: Double?
    /// 图像像素坐标，左上角为原点；外接纯文本服务没有坐标时为 nil，不得填假值。
    public var frame: CGRect?
    public init(_ text: String, translation: String? = nil, confidence: Double? = nil, frame: CGRect? = nil) {
        self.text = text; self.translation = translation
        self.confidence = confidence; self.frame = frame
    }
}

/// 用户本次明确交入的文件，或本应用刚导出的文件。
/// 外部传来的路径字符串只能是 `.text`，不得转成它（CTL-08）。
public struct FileRef: Sendable, Hashable {
    public enum Grant: Sendable { case openPanel, drop, ownExport }
    public let url: URL
    public let grant: Grant
    public init(_ url: URL, grant: Grant) { self.url = url; self.grant = grant }
}

/// 可继续修改的来源（一张画布、一次校对）。每次修改 advance，旧版本随即过期。
public final class ContentSource: Sendable {
    private let revision = Mutex<Int?>(0)
    public init() {}
    public var current: ContentVersion { ContentVersion(source: self, revision: revision.withLock { $0 }) }
    @discardableResult public func advance() -> ContentVersion {
        revision.withLock { $0 = $0.map { $0 + 1 } }
        return current
    }
    /// 来源已关闭，之前发出的版本全部过期。
    public func close() { revision.withLock { $0 = nil } }
}

/// 内容版本。识别、译文、发送确认凭它判断来源是否已变；贴图这类独立副本不看它（XFR-05）。
public struct ContentVersion: Sendable, Hashable {
    let source: ContentSource
    let revision: Int?
    public var isCurrent: Bool { revision != nil && source.current.revision == revision }
    /// 来源已经关了（而不是又改过）。
    public var isClosed: Bool { source.current.revision == nil }
    /// 是不是同一个来源的版本，不论新旧。
    public func sharesSource(with other: ContentVersion) -> Bool { source === other.source }
    public static func == (a: Self, b: Self) -> Bool { a.source === b.source && a.revision == b.revision }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(source)); hasher.combine(revision)
    }
}
