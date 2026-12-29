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

/// 用户本次明确交入的文件，本应用刚导出的文件，用户从搜索结果里选中并通过复核的文件（`searchResult`），或在访达里选中、经系统服务菜单交来的文件（`service`）。
/// 外部传来的路径字符串只能是 `.text`，不得转成它（CTL-08）。
public struct FileRef: Sendable, Hashable {
    public enum Grant: Sendable { case openPanel, drop, ownExport, searchResult, service }
    public let url: URL
    public let grant: Grant
    public init(_ url: URL, grant: Grant) { self.url = url; self.grant = grant }
}

/// 可继续修改的来源（一张画布、一次校对）。每次修改 advance，旧版本随即过期。任意线程可用。
public final class ContentSource: Sendable {
    /// 版本号、关没关、谁在等，都在一把锁里：改与关同时发生时，读到的总是其中一个先后次序。
    private struct State {
        var revision = 0, isClosed = false
        var watchers: [UUID: @MainActor @Sendable () -> Void] = [:]
        var current: Int? { isClosed ? nil : revision }
        mutating func takeWatchers() -> [@MainActor @Sendable () -> Void] { defer { watchers = [:] }; return Array(watchers.values) }
    }
    private let state = Mutex(State())
    public init() {}
    public var current: ContentVersion { ContentVersion(source: self, revision: state.withLock { $0.current }) }
    /// 改过了。已经关闭的不再变，也不算改过。
    @discardableResult public func advance() -> ContentVersion {
        let (revision, bodies) = state.withLock { state -> (Int?, [@MainActor @Sendable () -> Void]) in
            guard !state.isClosed else { return (nil, []) }
            state.revision += 1
            return (state.revision, state.takeWatchers())
        }
        for body in bodies { Self.onMain(body) }
        return ContentVersion(source: self, revision: revision)
    }
    /// 来源已关闭，之前发出的版本全部过期。最后的版本号留着，事后仍分得清关之前改过没有。
    public func close() {
        // 关了就不会再改，等着的都不必留。取下的闭包带到锁外才释放：它可能握着这里的另一份凭据，在锁里释放会再次要这把锁而崩溃。
        _ = state.withLock { state in state.isClosed = true; return state.takeWatchers() }
    }

    fileprivate func isOutdated(_ revision: Int?) -> Bool { revision.map { $0 < state.withLock { $0.revision } } ?? false }
    fileprivate func observe(_ revision: Int?, _ body: @escaping @MainActor @Sendable () -> Void) -> Subscription {
        let id = UUID(), token = Subscription { [weak self] in _ = self?.state.withLock { $0.watchers.removeValue(forKey: id) } }
        // 执行前再看一眼凭据：取出来逐个执行、或排队等主线程期间，它可能刚被取消。
        let checked: @MainActor @Sendable () -> Void = { [weak token] in if token?.isActive == true { body() } }
        let isLate = state.withLock { state -> Bool in
            guard let revision else { return false }
            if revision < state.revision { return true }
            if !state.isClosed { state.watchers[id] = checked }
            return false
        }
        if isLate { Self.onMain(checked) }
        return token
    }
    private static func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(body) } else { Task { @MainActor in body() } }
    }
}

/// 内容版本。识别、译文、发送确认凭它判断来源是否已变；贴图这类独立副本不看它（XFR-05）。
public struct ContentVersion: Sendable, Hashable {
    let source: ContentSource
    let revision: Int?
    public var isCurrent: Bool { revision != nil && source.current.revision == revision }
    /// 来源已经关了。关之前改没改过看 `isOutdated`，不能凭它判断。
    public var isClosed: Bool { source.current.revision == nil }
    /// 来源在这一版之后又改过，不论后来关没关。只是关了的不算，跟着它的内容可以照留。
    /// 一旦为 true 就不再变回去；关了而不是 true 的，以后也不会是。
    public var isOutdated: Bool { source.isOutdated(revision) }
    /// 变成 `isOutdated` 时在主线程通知一次；订阅时已经是了就立即通知。只是关了不通知。
    /// 在主线程修改来源的，`advance()` 返回之前就已通知；在别的线程修改的，排到主线程。凭据结束即不再通知。
    public func onOutdated(_ body: @escaping @MainActor @Sendable () -> Void) -> Subscription { source.observe(revision, body) }
    /// 是不是同一个来源的版本，不论新旧。
    public func sharesSource(with other: ContentVersion) -> Bool { source === other.source }
    public static func == (a: Self, b: Self) -> Bool { a.source === b.source && a.revision == b.revision }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(source)); hasher.combine(revision)
    }
}
