import Contracts
import Foundation
import SearchCommon
@testable import SearchIndex
import ToolkitTestSupport

/// 内存里的磁盘：几块盘、上面的目录、改动的事件记录。测试改它，索引只能从三个端口看它。
final class World: FileTree, Volumes, ChangeFeed, @unchecked Sendable {
    final class Node {
        let inode: UInt64
        var name: String, kind: DiskItem.Kind, modified: Int64, size: Int64, children: [String: Node] = [:]
        var text = "", obstacle: RootStatus.Unreadable.Reason?, isHidden = false, isPlaceholder = false, /* 打得开，列到一半出错 */ breaksHalfway = false, device: Int32?
        /// 不让进。盘出错的不算：属性看得到，只是列不出来。
        var isDenied: Bool { get { obstacle == .forbidden || obstacle == .unauthorized } set { obstacle = newValue ? .forbidden : nil } }
        init(_ name: String, _ kind: DiskItem.Kind, _ inode: UInt64, _ modified: Int64, _ size: Int64 = 0) { self.name = name; self.kind = kind; self.inode = inode; self.modified = modified; self.size = size }
    }
    struct Disk { var volume: Volume, root: Node, isMounted = true, history: String? = "h1" }
    struct Stream { var volume: String, relative: String, send: AsyncStream<FeedBatch>.Continuation }

    private let lock = NSRecursiveLock()
    private var disks: [String: Disk] = [:], log: [(id: UInt64, volume: String, event: FeedEvent)] = [], streams: [UUID: Stream] = [:]
    private var lastInode: UInt64 = 100, lastEvent: UInt64 = 1000, clock: Int64 = 1_790_000_000_000_000
    private(set) var listed: [String] = [], probed: [String] = []
    private let mounts = ChangeSignal()
    /// 系统丢了细节，只说某个目录下面要重看。
    var losesDetails = false
    /// 丢得更多时，并到这个目录上：真实的系统多半只说监听的最外层。
    var losesUpTo: String?
    /// 每列一次目录前调用，在后台线程。
    var onList: (@Sendable (String) -> Void)?
    /// 每看一次进不进得去之前调用，在后台线程。
    var onEnter: (@Sendable () -> Void)?
    /// 开过的监听各从哪里听起。
    private(set) var starts: [UInt64?] = []

    init() { addDisk("主盘", at: "/") }
    func locked<T>(_ body: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try body() }
    var streamCount: Int { locked { streams.count } }
    func forget() { locked { listed = []; probed = []; starts = [] } }

    // MARK: 盘

    func addDisk(_ key: String, at path: String, isLocal: Bool = true, hasStableIDs: Bool = true) {
        locked { disks[key] = Disk(volume: Volume(key: key, path: path, device: Int32(disks.count + 1), isLocal: isLocal, hasStableIDs: hasStableIDs), root: Node("", .folder, 2, clock)) }
    }
    @MainActor func mount(_ key: String, _ isMounted: Bool, at path: String? = nil) {
        locked { disks[key]?.isMounted = isMounted; if let path { disks[key]?.volume.path = path } }
        mounts.send()
    }
    /// 盘上的事件记录换了一份，以前的事件号作废。
    func loseHistory(_ key: String = "主盘", _ history: String? = "h2") { locked { disks[key]?.history = history; log.removeAll { $0.volume == key } } }

    private func resolve(_ path: String) -> (disk: String, relative: String)? {
        disks.filter { $0.value.isMounted && (path == $0.value.volume.path || path.hasPrefix($0.value.volume.path == "/" ? "/" : $0.value.volume.path + "/")) }
            .max { $0.value.volume.path.count < $1.value.volume.path.count }
            .map { ($0.key, path.dropFirst($0.value.volume.path.count).split(separator: "/").joined(separator: "/")) }
    }
    private enum Way { case missing, denied, found(Node) }
    private func walk(_ path: String) -> Way {
        guard let (key, relative) = resolve(path) else { return .missing }
        var node = disks[key]!.root
        for name in relative.split(separator: "/") {
            if node.isDenied { return .denied }
            guard let next = Self.child(String(name), of: node) else { return .missing }
            node = next
        }
        return .found(node)
    }
    /// 不分大小写，与默认的 APFS 一样。
    private static func child(_ name: String, of node: Node) -> Node? { node.children[name] ?? node.children.values.first { Relative.isSameIgnoringCase($0.name, name) } }
    /// 盘上真正的写法。
    private func spelled(_ relative: String, on disk: String) -> String {
        var node: Node? = disks[disk]!.root
        return relative.split(separator: "/").map { name in
            node = node.flatMap { Self.child(String(name), of: $0) }
            return node?.name ?? String(name)
        }.joined(separator: "/")
    }
    func node(_ path: String) -> Node? { locked { if case .found(let node) = walk(path) { node } else { nil } } }
    private func item(_ node: Node, on path: String) -> DiskItem {
        DiskItem(name: node.name, kind: node.kind, inode: node.inode, modified: node.modified, size: node.size, isHidden: node.isHidden, isPlaceholder: node.isPlaceholder,
                 device: node.device ?? resolve(path).map { disks[$0.disk]!.volume.device } ?? 0)
    }

    // MARK: 端口

    func look(_ path: String) -> DiskLook {
        locked { switch walk(path) { case .missing: .missing; case .denied: .denied; case .found(let node): .found(item(node, on: path)) } }
    }
    func canEnter(_ path: String) -> Bool { locked { onEnter }?(); return locked { if case .found(let node) = walk(path) { node.kind == .folder && node.obstacle == nil } else { false } } }
    func obstacle(_ path: String) -> RootStatus.Unreadable.Reason? { locked { probed.append(path); return if case .found(let node) = walk(path) { node.obstacle } else { .failed } } }
    func list(_ path: String) -> DiskListing {
        locked { onList }?(path)
        return locked {
            listed.append(path)
            switch walk(path) {
            case .missing: return .missing
            case .denied: return .denied
            case .found(let node):
                if node.isDenied { return .denied }
                if node.obstacle == .failed || node.breaksHalfway { return .failed }
                return node.kind == .folder ? .items(node.children.values.map { item($0, on: path) }) : .missing
            }
        }
    }
    func head(_ path: String, _ count: Int) -> Data? { locked { if case .found(let node) = walk(path), node.kind == .file { Data(node.text.utf8.prefix(count)) } else { Data() } } }
    func find(_ key: String) -> Volume? { locked { disks[key].flatMap { $0.isMounted ? $0.volume : nil } } }
    func locate(_ path: String) -> (volume: Volume, relative: String)? { locked { resolve(path).map { (disks[$0.disk]!.volume, spelled($0.relative, on: $0.disk)) } } }
    @MainActor func observe(_ body: @escaping @MainActor () -> Void) -> Subscription { mounts.observe(body) }
    func position(of volume: Volume) -> FeedPosition { locked { FeedPosition(history: disks[volume.key]?.history, current: lastEvent) } }
    func watch(_ relative: String, on volume: Volume, after last: UInt64?) -> AsyncStream<FeedBatch> {
        AsyncStream { continuation in
            let id = UUID()
            continuation.onTermination = { [weak self] _ in self?.locked { self?.streams[id] = nil } }
            locked {
                starts.append(last)
                streams[id] = Stream(volume: volume.key, relative: relative, send: continuation)
                let missed = last.map { last in log.filter { $0.id > last && $0.volume == volume.key && Relative.parts($0.event.path, below: relative) != nil } } ?? []
                if !missed.isEmpty { continuation.yield(FeedBatch(events: missed.map(\.event), last: missed.last!.id)) }
            }
        }
    }

    // MARK: 改动

    private func emit(_ path: String, isFolder: Bool, replacesRoot: Bool = false) {
        guard let (disk, relative) = resolve(path) else { return }
        lastEvent += 1
        var event = FeedEvent(path: relative, isFolder: isFolder)
        if losesDetails {
            let outer = losesUpTo.flatMap(resolve).flatMap { $0.disk == disk && Relative.parts(relative, below: $0.relative) != nil ? $0.relative : nil }
            event = FeedEvent(path: outer ?? relative.split(separator: "/").dropLast().joined(separator: "/"), isFolder: true, isDeep: true)
        }
        log.append((lastEvent, disk, event))
        for stream in streams.values where stream.volume == disk {
            if Relative.parts(event.path, below: stream.relative) != nil || event.isDeep && Relative.parts(stream.relative, below: event.path) != nil { stream.send.yield(FeedBatch(events: [event], last: lastEvent)) }
            if replacesRoot, Relative.parts(stream.relative, below: relative) != nil { stream.send.yield(FeedBatch(events: [FeedEvent(path: stream.relative, isFolder: true, isRootChange: true)], last: 0)) }
        }
    }
    private func tick() -> Int64 { clock += 60_000_000; return clock }
    /// 连同缺的上级一起建。已有的文件算改了内容。
    @discardableResult func make(_ path: String, _ kind: DiskItem.Kind = .file, size: Int64 = 10) -> Node {
        locked {
            let parent = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
            let folder: Node = if case .found(let found) = walk(parent) { found } else { make(parent, .folder) }
            if let known = folder.children[name] { known.modified = tick(); known.size = size; emit(path, isFolder: known.kind == .folder); return known }
            lastInode += 1
            let node = Node(name, kind, lastInode, tick(), size)
            folder.children[name] = node; folder.modified = clock
            emit(path, isFolder: kind == .folder)
            return node
        }
    }
    func remove(_ path: String) {
        locked {
            guard case .found(let node) = walk(path), case .found(let folder) = walk((path as NSString).deletingLastPathComponent) else { return }
            folder.children[node.name] = nil; folder.modified = tick()
            emit(path, isFolder: node.kind == .folder, replacesRoot: true)
        }
    }
    /// 里面的子项没有自己的事件，与真实的系统一样。
    func move(_ from: String, to: String) {
        locked {
            guard case .found(let node) = walk(from), case .found(let old) = walk((from as NSString).deletingLastPathComponent), case .found(let new) = walk((to as NSString).deletingLastPathComponent) else { return }
            old.children[node.name] = nil; old.modified = tick()
            node.name = (to as NSString).lastPathComponent
            new.children[node.name] = node; new.modified = tick()
            emit(from, isFolder: node.kind == .folder, replacesRoot: true); emit(to, isFolder: node.kind == .folder)
        }
    }
    func change(_ path: String, quietly: Bool = false, _ body: (Node) -> Void) {
        locked { if case .found(let node) = walk(path) { body(node); if !quietly { emit(path, isFolder: node.kind == .folder) } } }
    }

    // MARK: 对照

    /// 一个文件夹旁边与里面的情况，逐个去看。
    func signs(_ path: String) -> CacheSigns {
        let parent = (path as NSString).deletingLastPathComponent
        func has(_ path: String) -> Bool? { switch look(path) { case .found: true; case .missing: false; case .denied, .failed: nil } }
        let isPlaceholder = node(path)?.isPlaceholder == true
        return CacheSigns(beside: { has("\(parent)/\($0)") }, inside: { isPlaceholder ? nil : has("\(path)/\($0)") }, names: { self.node(path).map { Array($0.children.keys) } }, head: { self.head("\(path)/\($0)", $1) })
    }
    /// 照规则完整走一遍该收的全部路径，与索引的写法无关。
    /// - Parameter added: 另外单独添加过的目录：走到那里就照它自己的来。
    func expected(_ root: String, _ rules: [ExcludeRule] = ExcludeRule.defaults, off: Set<CacheRule.Group> = [], added: [String] = []) -> Set<String> { survey(root, rules, off: off, added: added).listed }
    /// 该收的，以及被内置规则略过的文件夹。
    func survey(_ root: String, _ rules: [ExcludeRule], off: Set<CacheRule.Group> = [], added: [String] = []) -> (listed: Set<String>, skipped: Set<String>) {
        locked {
            let filter = ExcludeFilter(rules, off: off)
            guard case .found(let folder) = walk(root), !folder.isDenied else { return ([], []) }
            var found: Set<String> = [], skipped: Set<String> = []
            func top(_ root: String) -> CacheScope { CacheScope(base: root, isCache: filter.isCache(root, signs: signs(root))) }
            func visit(_ node: Node, _ path: String, _ scope: CacheScope) {
                for child in node.children.values {
                    let own = path == "/" ? "/" + child.name : path + "/" + child.name
                    let isAdded = added.contains(own), inner = isAdded ? top(own) : scope
                    let verdict = filter.verdict(child.name, at: own, isFolder: child.kind == .folder, isHidden: child.isHidden, in: scope, signs: child.kind == .folder && !isAdded ? signs(own) : nil)
                    // 单独添加、自己又是缓存的，外层不收它。
                    if isAdded, inner.isCache { continue }
                    if verdict.isListed { found.insert(own) }
                    if verdict.cache != nil { skipped.insert(own) }
                    if verdict.isEntered, !child.isDenied, !child.isPlaceholder, child.device == nil { visit(child, own, CacheScope(base: inner.base, isCache: inner.isCache, parent: verdict.cache)) }
                }
            }
            visit(folder, root, top(root))
            return (found, skipped)
        }
    }
    /// 除了根目录，全部目录与文件。
    func everything(below root: String) -> [(path: String, isFolder: Bool)] {
        locked {
            guard case .found(let top) = walk(root) else { return [] }
            func visit(_ node: Node, _ path: String) -> [(String, Bool)] {
                node.children.values.sorted { $0.name < $1.name }.flatMap { [(path + "/" + $0.name, $0.kind == .folder)] + ($0.kind == .folder ? visit($0, path + "/" + $0.name) : []) }
            }
            return visit(top, root)
        }
    }
}
