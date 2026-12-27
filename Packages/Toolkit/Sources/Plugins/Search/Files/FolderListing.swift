import Foundation
import SearchCommon
import Synchronization
import Words

/// 打开一个文件夹看到的。
public enum FolderLook: Sendable, Equatable {
    case missing, denied, offline
    /// 还在云端，列它就会触发下载；带着真实路径。
    case remote(String)
    case found(FolderContents)
}
public struct FolderContents: Sendable, Equatable {
    /// 真实路径：大小写照磁盘上的，链接已经解开。
    public var path: String
    public var items: [FolderItem]
    /// 太多，没有全给。
    public var isCut: Bool
    public init(path: String, items: [FolderItem], isCut: Bool = false) { self.path = path; self.items = items; self.isCut = isCut }
}
public struct FolderItem: Sendable, Equatable {
    public var name: String, facts: FileFacts
    public init(name: String, facts: FileFacts) { self.name = name; self.facts = facts }
}

/// 可能停在系统调用里收不回来的活，各开一条自己的线程，不占公用的。等的人只等「做完或取消」，迟到的丢掉。
/// 不记账：账本要等它结束才平，而它可能永远不结束。
final class DiskLane: Sendable {
    private typealias Wait = CheckedContinuation<(any Sendable)?, Never>
    private let jobs = Mutex<[String: [UUID: Wait]]>([:])

    /// - Parameter key: 同一个名目同时只做一次，后来的等先来的那一次；nil 是不与别人共用。
    /// - Returns: 等的人被取消了是 nil。
    func run<T: Sendable>(_ key: String?, _ work: @escaping @Sendable () -> T) async -> T? {
        let key = key ?? UUID().uuidString, id = UUID()
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (wait: Wait) in
                let isFirst = jobs.withLock { jobs in defer { jobs[key, default: [:]][id] = wait }; return jobs[key] == nil }
                if isFirst { start { let result = work(); self.jobs.withLock { $0.removeValue(forKey: key) }?.values.forEach { $0.resume(returning: result) } } }
                if Task.isCancelled { leave(key, id) }   // 登记之前就取消了的，下面那句找不到它
            }
        } onCancel: { leave(key, id) }
        return result as? T
    }
    func start(_ work: @escaping @Sendable () -> Void) {
        let thread = Thread {
            // 上级也可能还在云端：这条线程上碰到要下载的一律报错，不去下载。
            setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            work()
        }
        thread.name = "搜索看磁盘"; thread.qualityOfService = .userInitiated   // 不译：内部
        thread.start()
    }
    /// 名目留着：活还在做，再来问的接着等它，不另开线程。
    private func leave(_ key: String, _ id: UUID) { jobs.withLock { $0[key]?.removeValue(forKey: id) }?.resume(returning: nil) }
}

/// 正在浏览的这一层。
struct FolderLevel: Sendable {
    /// 至多列多少项，至多读多少项。先照条件挑、排好再截，不然刚下载的、写了全名的会因为名称靠后而不见。
    static let limit = 2000, most = 50_000
    var contents: FolderContents
    /// 哪些文件夹被规则略过了。
    var skipped: Set<String> = []
    /// 哪些链接指向文件夹。
    var leading: Set<String> = []
    private let names: Set<String>
    init(_ contents: FolderContents) { self.contents = contents; names = Set(contents.items.map(\.name)) }
    /// 没读全的说不准。
    func mayHave(_ name: String) -> Bool { contents.isCut || names.contains(name) }

    /// 先照写的打开；磁盘上没有这个名称，再把访达里的显示名换成真名。
    static func open(_ path: String, _ disk: any FileDisk) -> FolderLook {
        let look = disk.list(path, limit: most)
        guard look == .missing else { return look }
        if let real = spelled(path), disk.look(FilePlaces.home + "/" + path.dropFirst(FilePlaces.home.count + 1).prefix { $0 != "/" }) == .missing, case let look = disk.list(real, limit: most), look != .missing { return look }
        let parts = path.split(separator: "/", maxSplits: 2)
        return parts.count > 1 && parts[0] == "Volumes" && disk.look("/Volumes/\(parts[1])") == .missing ? .offline : .missing
    }
    /// `~/文稿/合同` 就是 `~/Documents/合同`。
    private static func spelled(_ path: String) -> String? {
        guard path.hasPrefix(FilePlaces.home + "/") else { return nil }
        let rest = path.dropFirst(FilePlaces.home.count + 1), title = rest.prefix { $0 != "/" }
        return FolderNames.aliases.first { $0.value.contains(String(title)) }.map { FilePlaces.home + "/" + $0.key + rest.dropFirst(title.count) }
    }

    /// 这一层里符合条件的，写了字照像不像排，没写照访达的名称次序或时间排；太多时只留前面的。
    /// - Parameters:
    ///   - isBare: 没有写字也没有筛选：全都要。
    ///   - showsHidden: 只要隐藏的；为假时不列，除非写的就是它的全名。
    ///   - keeping: 排在上限以外也要列出的名称。
    func hits(_ query: FileQuery, isBare: Bool, showsHidden: Bool, byTime: Bool, keeping: Set<String> = [], _ keys: NameKeys) -> (shown: [FileHit], isCut: Bool) {
        // 归哪一类要看链接指向哪里，自己判。
        var anything = query; anything.category = nil
        let matcher = FileMatcher(anything), isHome = contents.path == FilePlaces.home, start = contents.path == "/" ? "/" : contents.path + "/"
        let found = contents.items.compactMap { item -> FileHit? in
            let facts = item.facts, isHidden = facts.isHidden || item.name.hasPrefix(".")
            guard isHidden == showsHidden || !showsHidden && matcher.named(item.name) != nil else { return nil }
            let leads = facts.kind == .link && leading.contains(item.name)
            if let category = query.category, category != FileHit.category(of: item.name, facts.kind, leadsToFolder: leads) { return nil }
            var level: Int? = 3, isReworded = false
            if !isBare {
                let key = keys.key(item.name)
                level = matcher.level(item.name, key, facts.kind, modified: facts.modified, size: facts.size, isHere: true)
                isReworded = level.map { matcher.isReworded(key, level: $0) } ?? false
                if level == nil, isHome, facts.kind == .folder, let titles = FolderNames.aliases[item.name] {
                    level = titles.compactMap { matcher.level(item.name, keys.key($0), facts.kind, modified: facts.modified, size: nil, isHere: true) }.min()
                }
            }
            return level.map { FileHit(path: start + item.name, kind: facts.kind, level: $0, isReworded: isReworded, modified: facts.modified, size: facts.size, inode: facts.inode, device: facts.device, isRemote: facts.isPlaceholder, leadsToFolder: leads) }
        }
        func cut(_ hits: [FileHit]) -> ([FileHit], Bool) {
            let shown = Array(hits.prefix(Self.limit)) + hits.dropFirst(Self.limit).filter { keeping.contains($0.name) }
            shown.forEach { _ = $0.size.map(FileRows.size) }   // 画行时要用，趁还在后台先算好
            return (shown, hits.count > Self.limit)
        }
        if !query.words.isEmpty || !query.excluded.isEmpty { return cut(FileMerge(found).sorted(limit: .max)) }
        let locale = Words.locale, named = found.map { (hit: $0, name: $0.name) }
        return cut(named.sorted { a, b in
            if byTime, a.hit.modified != b.hit.modified { return a.hit.modified ?? .distantPast > b.hit.modified ?? .distantPast }
            let order = Words.compare(a.name, b.name, locale: locale)
            return order == .orderedSame ? a.hit.name < b.hit.name : order == .orderedAscending
        }.map(\.hit))
    }
}

/// 名称的写法算一次很贵，在同一个文件夹里接着打字时不重算。
final class NameKeys: Sendable {
    private let known = Mutex<[String: NameKey]>([:])
    func key(_ name: String) -> NameKey {
        if let key = known.withLock({ $0[name] }) { return key }
        let key = Names.key(name)
        known.withLock { if $0.count > FolderLevel.most * 2 { $0 = [:] }; $0[name] = key }
        return key
    }
    func clear() { known.withLock { $0 = [:] } }
}

/// 没有索引可查时，当场从一个文件夹往下找（FIL-01）。先浅后深，看够了、到时间了、没人要了就停。
final class FolderWalk: Sendable {
    static let most = 50_000, enough = 2000, longest = Duration.seconds(2)
    /// 列它们会弹系统授权窗：要用户自己进去，或自己添加成目录。
    private static let guarded = Set(["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage", "Library/Containers", "Library/Group Containers"].map { "\(FilePlaces.home)/\($0)" })
    private struct State { var isStopped = false, isComplete = false }
    private let state = Mutex(State())
    /// 每看完一个文件夹给一次，只含新的：卡在下一个里时，前面找到的都已经给了。
    let found: AsyncStream<[FileHit]>
    private let sink: AsyncStream<[FileHit]>.Continuation
    init() {
        (found, sink) = AsyncStream.makeStream()
        sink.onTermination = { [weak self] _ in self?.state.withLock { $0.isStopped = true } }
    }
    /// 全都看过了。
    var isComplete: Bool { state.withLock { $0.isComplete } }
    func stop() { sink.finish() }

    /// 在 `DiskLane` 的线程上执行。
    /// - Parameter filter: 里面的「不查找」与内置规则照它的。
    func run(from level: FolderContents, _ filter: FileFilter, _ disk: any FileDisk) {
        defer { sink.finish() }
        let end = ContinuousClock.now + Self.longest
        var filter = filter, waiting: [(path: String, items: [FolderItem]?)] = [(level.path, level.items)], next = 0, seen = 0, count = 0, isWhole = !level.isCut
        let device = level.items.first?.facts.device
        func isOver() -> Bool { ContinuousClock.now > end || state.withLock { $0.isStopped } }
        while next < waiting.count {
            if isOver() || seen >= Self.most || count >= Self.enough { isWhole = false; break }
            let (folder, given) = waiting[next]
            waiting[next].items = nil; next += 1
            var items = given ?? [], fresh: [FileHit] = []
            if given == nil {
                guard case .found(let contents) = disk.list(folder, limit: Self.most - seen) else { continue }   // 进不去的不算没找完
                items = contents.items
                if contents.isCut { isWhole = false }
            }
            let start = folder == "/" ? "/" : folder + "/"
            // 第一层已经列出来了。
            if given == nil {
                for (index, item) in items.enumerated() {
                    if index.isMultiple(of: 256), isOver() { isWhole = false; break }
                    let path = start + item.name
                    seen += 1
                    if let hit = filter.hit(SpotlightFile(path: path, kind: item.facts.kind, modified: item.facts.modified, size: item.facts.size), item.facts) { fresh.append(hit) }
                }
            }
            if !fresh.isEmpty { sink.yield(fresh); count += fresh.count }
            // 认里面是不是缓存也可能卡住，所以排在给出去之后。
            for item in items where item.facts.kind == .folder {
                let path = start + item.name
                if isOver() { isWhole = false; break }
                // 云端的列它就会下载；别的盘不算在里面。
                guard !item.facts.isPlaceholder, item.facts.device == device, filter.enters(path) else { continue }
                if Self.guarded.contains(path), filter.places.root(of: path) == nil { isWhole = false } else { waiting.append((path, nil)) }
            }
        }
        state.withLock { $0.isComplete = isWhole }
    }
}
