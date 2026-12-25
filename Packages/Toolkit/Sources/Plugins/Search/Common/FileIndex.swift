import Contracts
import Foundation

/// 查到的一项文件或目录，不论从哪一路来。
public struct FileHit: Sendable, Equatable {
    public enum Kind: Sendable { case file, /* 含应用包这类 */ folder, link }
    /// 绝对路径，不带结尾的斜杠。
    public var path: String
    public var kind: Kind
    /// 0 至 3 同 `Names.level`，4 是只有正文命中。
    public var level: Int
    public var modified: Date?
    /// 字节数，目录没有。
    public var size: Int64?
    /// `root` 索引命中才有：在哪个已添加的目录里。`inode` 是列出时的文件号，执行前凭它复核。
    public var root: UUID?, inode: UInt64?
    /// 与 `inode` 是一对，合起来认得出是不是原来那一个。没看到盘的，如网络盘里索引给的，是 nil。
    public var device: UInt64?
    /// 换成同义词才对上的，见 `FileQuery.spellings`。同一级别里排在照原字对上的后面，名额也让它们先占。
    public var isReworded: Bool
    /// 内容还在云端，没下载。
    public var isRemote: Bool
    /// 是链接，指向一个文件夹。断掉的、还没看过的是假。
    public var leadsToFolder: Bool
    public init(path: String, kind: Kind, level: Int, isReworded: Bool = false, modified: Date? = nil, size: Int64? = nil, root: UUID? = nil, inode: UInt64? = nil, device: UInt64? = nil, isRemote: Bool = false, leadsToFolder: Bool = false) {
        self.path = path; self.kind = kind; self.level = level; self.modified = modified; self.size = size; self.root = root; self.inode = inode
        self.isReworded = isReworded; self.device = device; self.isRemote = isRemote; self.leadsToFolder = leadsToFolder
    }
    /// 一层里可能有上千项，每项都要问好几次，所以不经 NSString 拆：拆出来的是 UTF-16 的，之后每次比、每次截都慢。
    public var name: String {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")), case let start = path.utf8.index(after: slash), start != path.endIndex else { return (path as NSString).lastPathComponent }
        return String(path[start...])
    }
    /// 在面板里归哪一类。链接照它指向的算。多半是文件，不必为它拆名称。
    public var category: SearchCategory { kind == .folder || leadsToFolder ? Self.category(of: name, kind, leadsToFolder: leadsToFolder) : .files }
    public static func category(of name: String, _ kind: Kind, leadsToFolder: Bool = false) -> SearchCategory {
        guard kind == .folder || leadsToFolder else { return .files }
        return !Packages.contains(name) ? .folders : name.lowercased().hasSuffix(".app") ? .apps : .files
    }
}

/// 一个已添加目录此刻的样子。显示哪一种是算出来的，不保存。
public struct RootStatus: Sendable, Identifiable, Equatable {
    public enum Display: Sendable, Equatable {
        /// 卷不在线、读不了、不在原处：它的命中全部隐藏。
        case offline, denied, missing
        /// 用户按的暂停，结果照常列出，可能过期。
        case paused
        case deferred(DeferralReason)
        /// 首次扫描、重建、核对改动。
        case scanning, rebuilding, checking
        /// 有子目录读不了；磁盘满了写不进去；因为别的原因写不进去；索引来自新版本。
        case unreadable, full, failed, newer
        case current
        public var hidesResults: Bool { [.offline, .denied, .missing].contains(self) }
    }
    /// 里面读不了的子目录。
    public struct Unreadable: Sendable, Equatable {
        public enum Reason: Sendable { case /* 系统没授权 */ unauthorized, /* 文件夹自己不让读 */ forbidden, /* 盘出错 */ failed }
        public struct Folder: Sendable, Equatable {
            public var path: String, reason: Reason
            public init(path: String, reason: Reason) { self.path = path; self.reason = reason }
        }
        public var count: Int
        /// 前 5 个。
        public var folders: [Folder]
        public init(count: Int, folders: [Folder]) { self.count = count; self.folders = folders }
    }
    public var id: UUID
    public var title: String
    /// 文件夹或磁盘。
    public var symbol: String
    /// 现在在哪里；不在线时没有。
    public var path: String?
    public var display: Display
    public var count: Int
    /// 上次的总数，只有重建时有。
    public var total: Int?
    public var bytes: Int64
    public var checkedAt: Date?
    /// 有没有在监听它的改动。
    public var isWatched: Bool
    /// 只在 `display` 是 `.unreadable` 时有。
    public var unreadable: Unreadable?
    public init(id: UUID, title: String, symbol: String = "folder", path: String? = nil, display: Display, count: Int = 0, total: Int? = nil,
                bytes: Int64 = 0, checkedAt: Date? = nil, isWatched: Bool = false, unreadable: Unreadable? = nil) {
        self.id = id; self.title = title; self.symbol = symbol; self.path = path; self.display = display; self.count = count; self.total = total
        self.bytes = bytes; self.checkedAt = checkedAt; self.isWatched = isWatched; self.unreadable = unreadable
    }
}

public struct IndexAnswer: Sendable {
    public var hits: [FileHit]
    /// 只要文件夹时，名称对得上的链接。索引不看它们指向哪里，由问的人看；不算在 `counts` 里。
    public var links: [FileHit]
    /// 有命中，但整个目录被隐藏了：离线、无权访问、不见了。
    public var hidden: [UUID: RootStatus.Display]
    /// 命中里有来自这些暂停目录的。
    public var stale: Set<UUID>
    /// 首次扫描或重建还没做完，这次的结果可能不全。
    public var incomplete: Set<UUID>
    /// 索引写不进去、或来自新版本，停在那里等用户处理：里面的可能查不到。
    public var stopped: Set<UUID>
    /// 问到的每一类各有几条，含因为条数上限没给出来的。数到上限、还没扫完、索引停了，都算不准。没有索引可查时是空的。
    public var counts: [SearchCategory: SearchCount]
    public init(hits: [FileHit] = [], links: [FileHit] = [], hidden: [UUID: RootStatus.Display] = [:], stale: Set<UUID> = [], incomplete: Set<UUID> = [], stopped: Set<UUID> = [], counts: [SearchCategory: SearchCount] = [:]) {
        self.hits = hits; self.links = links; self.hidden = hidden; self.stale = stale; self.incomplete = incomplete; self.stopped = stopped; self.counts = counts
    }
}

/// 指定目录的独立名称索引。文件来源只认这个协议；没有人登记时只剩系统搜索一路。
@MainActor public protocol FileIndex: AnyObject {
    /// 某个目录的状态或数量变了；扫描中至多每 0.5 秒一次。
    var changes: ChangeSignal { get }
    /// 立即返回。
    var roots: [RootStatus] { get }
    /// 照新的目录清单、暂停与「不查找」对账。排好就返回，不等做完。
    func apply(_ settings: FilesSettings)
    /// 在后台执行，响应取消。级别照 `FileMatcher`，好的在前。
    /// - Parameter limit: 文件夹与文件各至多这么多条。
    func query(_ query: FileQuery, limit: Int) async throws(ActionError) -> IndexAnswer
    /// 执行前复核：所在的目录仍可查，文件号没变（卷不支持持久编号时不看）。
    func isCurrent(_ hit: FileHit) -> Bool
    /// 内置规则略过了多少个文件夹，按组。立即返回；变了也发 `changes`。
    var skipped: [CacheRule.Group: Int] { get }
    /// 名称、上级都对得上，却被内置规则略过的文件夹。好的在前，里面的不找。
    func querySkipped(_ query: FileQuery, limit: Int) async throws(ActionError) -> [FileHit]
    /// 这些绝对路径里，哪些被内置规则略过了：它自己，或它的某个上级。值是命中的规则。不在已添加目录里的、还没扫到的都不答。
    func skips(_ paths: [String]) async throws(ActionError) -> [String: CacheRule.ID]
    /// 把一个文件夹认成目录记录；已经添加过的给原来那条。读不了是 nil。在后台看，不写任何东西。
    func locate(_ folder: URL) async -> RootRecord?
    func refresh(_ root: UUID)
    func rebuild(_ root: UUID)
    /// 整份索引删掉，随即照目录清单从头扫描；暂停着的等继续之后。返回时旧的已经删了；删不掉就抛出，旧的留着。
    func clear() async throws(ActionError)
    /// 搜索面板收起：关掉只读连接。后台的核对照常。
    func searchEnded()
    /// 停监听、等当前批次、关库。可以重复调用。
    func shutdown() async
}
extension Capability where Service == any FileIndex { public static var fileIndex: Self { Self("search.fileIndex") } }

/// 设置区凭它从活着的文件组件上取到索引，不必认识那个组件。
@MainActor public protocol FileIndexHolder: AnyObject { var fileIndex: (any FileIndex)? { get } }

// MARK: 认缓存文件夹，独立索引与系统搜索共用

extension ExcludeFilter {
    /// 用户自己添加的这个目录正是缓存文件夹：里面不再套内置规则。默认「不查找」里的三个名称也算。
    public func isCache(_ folder: String, signs: CacheSigns) -> Bool {
        ExcludeRule.folderNames.contains(.name((folder as NSString).lastPathComponent.lowercased())) || caches.rule(at: folder, signs: signs) != nil
    }
}
public enum FileHead {
    /// 一个普通文件开头的几个字节。不是普通文件的答空的；云端没下载的、读不了的是 nil。不跟随链接。
    public static func read(_ path: String, _ count: Int) -> Data? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        if info.st_mode & S_IFMT != S_IFREG { return Data() }
        guard info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var data = Data(count: count)
        let got = data.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress, count) }
        return got < 0 ? nil : data.prefix(got)
    }
}
