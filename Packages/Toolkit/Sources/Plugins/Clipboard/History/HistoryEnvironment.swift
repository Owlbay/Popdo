import AppKit
import Contracts
import Words

/// 组件碰得到的系统，合成一把钥匙。测试登记替身。
public struct HistoryEnvironment: Sendable {
    public var feed: any PasteboardFeed
    public var frontApps: any FrontApps
    /// 文件还在不在。只在用户看到这一条时调用，不在后台查。
    public var fileExists: @Sendable (URL) -> Bool
    public var now: @Sendable () -> Date
    /// 这个目录所在磁盘还能用多少字节，含系统可腾出的；读不到是 nil。一次约 30 毫秒，不在主线程上调。
    public var freeSpace: @Sendable (URL) -> Int?
    /// 每隔几秒叫一次，凭据结束即停。
    public var every: @MainActor @Sendable (_ seconds: TimeInterval, _ tolerance: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Subscription

    public init(feed: any PasteboardFeed, frontApps: any FrontApps, fileExists: @escaping @Sendable (URL) -> Bool, now: @escaping @Sendable () -> Date,
                freeSpace: @escaping @Sendable (URL) -> Int? = { _ in nil },
                every: @escaping @MainActor @Sendable (TimeInterval, TimeInterval, @escaping @MainActor () -> Void) -> Subscription) {
        self.feed = feed; self.frontApps = frontApps; self.fileExists = fileExists; self.now = now; self.freeSpace = freeSpace; self.every = every
    }
    /// - Parameter pasteboard: 正式的是通用剪贴板，由应用传入。
    @MainActor public static func system(_ pasteboard: NSPasteboard) -> Self { Self(
        feed: SystemPasteboardFeed(pasteboard), frontApps: SystemFrontApps(),
        fileExists: { FileManager.default.fileExists(atPath: $0.path) }, now: { Date() },
        freeSpace: { folder in
            var folder = folder
            folder.removeAllCachedResourceValues()
            return Blobs(folder).freeSpace
        },
        every: { seconds, tolerance, body in
            let timer = Timer(timeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated(body) }
            timer.tolerance = tolerance
            RunLoop.main.add(timer, forMode: .common)
            return Subscription { timer.invalidate() }
        }) }
}
extension Capability where Service == HistoryEnvironment { public static var historyEnvironment: Self { Self("clipboard.history.environment") } }

public enum PasteboardAccess: Sendable, Equatable { case allowed, asks, denied }
/// 读数据之前就能看到的。
public struct PasteboardHeader: Sendable, Equatable {
    public var types: Set<String>, declaredSource: String?
    public init(types: Set<String>, declaredSource: String? = nil) { self.types = types; self.declaredSource = declaredSource }
}
public struct PasteboardImage: Sendable, Equatable {
    public var type: String, data: Data
    public init(type: String, data: Data) { self.type = type; self.data = data }
}
public struct PasteboardSnapshot: Sendable, Equatable {
    public var text: String?, rich: [String: Data], image: PasteboardImage?
    /// 按条目次序。
    public var files: [URL]
    public init(text: String? = nil, rich: [String: Data] = [:], image: PasteboardImage? = nil, files: [URL] = []) {
        self.text = text; self.rich = rich; self.image = image; self.files = files
    }
}
public enum PasteboardRead: Sendable, Equatable {
    case changed, rejected
    /// 还没写完：什么都没有，或类型在读的时候变了。写完时计数不会再变，过一会儿要按同一个计数再看。
    case unsettled
    case content(PasteboardSnapshot)
}
/// 写回的一个条目：类型标识对数据。
public struct PasteboardWrite: Sendable, Equatable {
    public var data: [String: Data]
    public init(_ data: [String: Data]) { self.data = data }
}

public protocol PasteboardFeed: Sendable {
    /// 便宜，每 0.5 秒在主线程读一次。
    var changeCount: Int { get }
    var access: PasteboardAccess { get }
    /// 两段式：先把类型与声明的来源交给 `admit`，返回真才读数据；读完按那时的类型再交一次，两次都放行才给出内容。
    /// 读前或读后计数不是 `count` 返回 `.changed`。
    func snapshot(expecting count: Int, admit: @escaping @Sendable (PasteboardHeader) -> Bool) async -> PasteboardRead
    /// 只看现在有哪些类型，不读内容。计数已经不是 `count` 就是 nil。
    func types(expecting count: Int) async -> Set<String>?
    /// 数据已备齐才调用。成功返回写入后的计数。
    func write(_ items: [PasteboardWrite]) async -> Int?
    @MainActor func openPrivacySettings()
}

@MainActor public protocol FrontApps: AnyObject, Sendable {
    /// 前台应用的编号。
    var current: String? { get }
    func observe(_ body: @escaping @MainActor (String?) -> Void) -> Subscription
    /// 正在运行的普通应用，按名称排好，供「不记录」挑选。
    var running: [ExcludedApp] { get }
    /// 图标；应用已经卸载就没有。
    func icon(of bundleID: String) -> NSImage?
    /// 用户从访达里挑的一个应用；不是应用或就是本应用时为 nil。
    func app(at url: URL) -> ExcludedApp?
}

@MainActor final class SystemFrontApps: FrontApps {
    var current: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    func observe(_ body: @escaping @MainActor (String?) -> Void) -> Subscription {
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { body(id) }
        }
        return Subscription { center.removeObserver(token) }
    }
    var running: [ExcludedApp] {
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> ExcludedApp? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
            return ExcludedApp(bundleID: id, name: app.localizedName ?? id)
        }
        return Dictionary(apps.map { ($0.bundleID, $0) }) { first, _ in first }.values.sorted { Words.compare($0.name, $1.name) == .orderedAscending }
    }
    func icon(of bundleID: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
    func app(at url: URL) -> ExcludedApp? {
        guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return ExcludedApp(bundleID: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
    }
}
