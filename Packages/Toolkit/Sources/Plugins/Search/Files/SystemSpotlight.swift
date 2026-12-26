import CoreServices
import Foundation
import SearchCommon
import Words

public struct SystemSpotlight: Spotlight {
    /// 连着打字时只查停下来的那一次。
    private static let settle = Duration.milliseconds(120)
    public init() {}

    public func isIndexed(_ folder: String) -> Bool { MDItemCreate(nil, folder as CFString) != nil }

    public func find(_ search: SpotlightSearch) -> AsyncThrowingStream<[SpotlightFile], any Error> {
        AsyncThrowingStream { continuation in
            let run = SpotlightRun(search, continuation)
            let start = Task { try await Task.sleep(for: Self.settle); run.start() }
            continuation.onTermination = { _ in start.cancel(); run.stop() }
        }
    }

    static func predicate(for search: SpotlightSearch) -> NSPredicate {
        var parts: [NSPredicate] = search.words.map { word in
            search.inContents ? NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemTextContentKey, word)
                // 引号里的整句也换着问：多给的由 `FileFilter` 去掉。
                : join(FileQuery.spellings(word).map { NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(pattern($0))*") }, .or)
        }
        if !search.extensions.isEmpty {
            parts.append(join(search.extensions.map { NSPredicate(format: "%K LIKE[c] %@", NSMetadataItemFSNameKey, "*.\(pattern($0))") }, .or))
        }
        func date(_ relation: String, _ date: Date) -> NSPredicate { NSPredicate(format: "%K \(relation) %@", NSMetadataItemFSContentChangeDateKey, date as NSDate) }
        if !search.types.isEmpty { parts.append(join(search.types.flatMap(\.identifiers).map { NSPredicate(format: "%K == %@", NSMetadataItemContentTypeTreeKey, $0) }, .or)) }
        if !search.periods.isEmpty { parts.append(join(search.periods.map { let range = $0.range(); return join([date(">=", range.lowerBound), date("<", range.upperBound)], .and) }, .or)) }
        parts += search.sizes.map { NSPredicate(format: "%K \($0.relation.rawValue) %@", NSMetadataItemFSSizeKey, NSNumber(value: $0.bytes)) }
        // 一个条件都没有时也要给一句，系统不认空的。
        if parts.isEmpty { parts.append(NSPredicate(format: "%K LIKE %@", NSMetadataItemFSNameKey, "*")) }
        if !search.inContents, !search.literals.isEmpty { parts = [join([join(parts, .and)] + search.literals.map { NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, pattern($0)) }, .or)] }
        // 链接指向哪里系统搜索不说，先都要来。
        if search.onlyFolders { parts.append(join(["public.folder", "public.symlink"].map { NSPredicate(format: "%K == %@", NSMetadataItemContentTypeTreeKey, $0) }, .or)) }
        return join(parts, .and)
    }
    /// 只有一条时不能再包一层，系统查询遇到会直接抛异常。
    private static func join(_ parts: [NSPredicate], _ type: NSCompoundPredicate.LogicalType) -> NSPredicate {
        parts.count == 1 ? parts[0] : NSCompoundPredicate(type: type, subpredicates: parts)
    }
    /// 标点一律当成「任意一个字」：全角半角的括号在这里算不同的字，回来以后还会按折叠过的名称再比一遍；通配符因此也不会被当真。
    private static func pattern(_ word: String) -> String {
        String(word.map { $0.isLetter || $0.isNumber ? $0 : "?" })
    }
}

/// 一次系统查询。`NSMetadataQuery` 与全部状态只在 `queue` 里碰。
private final class SpotlightRun: @unchecked Sendable {
    private let search: SpotlightSearch, continuation: AsyncThrowingStream<[SpotlightFile], any Error>.Continuation
    private let queue = OperationQueue(), query = NSMetadataQuery()
    private var seen = 0, isStopped = false, watching: [any NSObjectProtocol] = []

    init(_ search: SpotlightSearch, _ continuation: AsyncThrowingStream<[SpotlightFile], any Error>.Continuation) {
        self.search = search; self.continuation = continuation
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }
    func start() { queue.addOperation { [self] in begin() } }
    func stop() { queue.addOperation { [self] in end() } }

    private func begin() {
        if isStopped { return }
        query.operationQueue = queue
        query.predicate = SystemSpotlight.predicate(for: search)
        query.searchScopes = search.scopes.map { URL(filePath: $0, directoryHint: .isDirectory) }
        query.notificationBatchingInterval = 0.1
        for (name, isLast) in [(Notification.Name.NSMetadataQueryGatheringProgress, false), (.NSMetadataQueryDidFinishGathering, true)] {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: query, queue: nil) { [weak self] _ in self?.collect(isLast: isLast) })
        }
        guard query.start() else { continuation.finish(throwing: CocoaError(.featureUnsupported)); return }
    }
    private func collect(isLast: Bool) {
        if isStopped { return }
        query.disableUpdates()
        let count = query.resultCount
        let fresh = (min(seen, count)..<count).compactMap { (query.result(at: $0) as? NSMetadataItem).flatMap(Self.file) }
        seen = max(seen, count)
        query.enableUpdates()
        if !fresh.isEmpty { continuation.yield(fresh) }
        if isLast { continuation.finish() }
    }
    private func end() {
        if isStopped { return }
        isStopped = true
        watching.forEach(NotificationCenter.default.removeObserver); watching = []
        query.stop()
    }
    private static func file(_ item: NSMetadataItem) -> SpotlightFile? {
        guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { return nil }
        let types = item.value(forAttribute: NSMetadataItemContentTypeTreeKey) as? [String] ?? []
        return SpotlightFile(path: path, kind: types.contains("public.symlink") ? .link : types.contains("public.directory") ? .folder : .file, modified: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date,
                             size: (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value)
    }
}

public struct SystemFileDisk: FileDisk {
    public init() {}
    public func look(_ path: String) -> FileLook {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT || errno == ENOTDIR ? .missing : .unknown }
        var facts = Self.facts(info)
        facts.isReadable = access(path, R_OK) == 0
        return .found(facts)
    }
    public func leadsToFolder(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
    public func head(_ path: String, _ count: Int) -> Data? { FileHead.read(path, count) }
    public func names(in folder: String) -> [String]? { try? FileManager.default.contentsOfDirectory(atPath: folder) }
    public func volumes() -> [String] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []).map(\.path).filter { $0.hasPrefix("/Volumes/") }
    }
    public func spot(of path: String) -> VolumeSpot? {
        let disks = SystemVolumes()
        var info = stat()
        let isLink = lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
        // 一整块盘没有「所在的文件夹」。
        if !isLink, let (disk, relative) = disks.locate(path), relative.isEmpty { return VolumeSpot(volume: disk.key, relative: "") }
        guard let (disk, above) = disks.locate((path as NSString).deletingLastPathComponent) else { return nil }
        return VolumeSpot(volume: disk.key, relative: (above.isEmpty ? "" : above + "/") + (path as NSString).lastPathComponent)
    }
    public func path(of spot: VolumeSpot) -> String? { SystemVolumes().find(spot.volume)?.path(of: spot.relative) }

    /// 一个文件夹里至多看这么多个名称。
    private static let most = 50_000
    public func list(_ folder: String, limit: Int) -> FolderLook {
        var info = stat()
        guard stat(folder, &info) == 0 else { return Self.explain(errno, folder) }
        if info.st_mode & S_IFMT != S_IFDIR { return .missing }
        if info.st_flags & UInt32(SF_DATALESS) != 0 { return .remote(Self.real(folder)) }
        let file = open(folder, O_RDONLY | O_DIRECTORY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return Self.explain(errno, folder) }
        guard let stream = fdopendir(file) else { let code = errno; close(file); return Self.explain(code, folder) }
        defer { closedir(stream) }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let real = fcntl(file, F_GETPATH, &path) == 0 ? String(cString: path) : Self.real(folder)
        var names: [String] = [], isCut = false
        while true {
            errno = 0
            guard let entry = readdir(stream) else { break }
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) } }
            if name == "." || name == ".." { continue }
            if names.count == Self.most { isCut = true; break }
            names.append(name)
        }
        if errno != 0 { return Self.explain(errno, folder) }
        if names.count > limit {
            let locale = Words.locale, sorted = names.sorted { Words.compare($0, $1, locale: locale) == .orderedAscending }, shown = sorted.filter { !$0.hasPrefix(".") }, hidden = sorted.filter { $0.hasPrefix(".") }
            names = Array(shown.prefix(limit)) + hidden.prefix(limit)
            isCut = isCut || shown.count > limit || hidden.count > limit
        }
        return .found(FolderContents(path: real, items: names.compactMap { name in
            var info = stat()
            // 列到一半被删掉的跳过。
            return fstatat(file, name, &info, AT_SYMLINK_NOFOLLOW) == 0 ? FolderItem(name: name, facts: Self.facts(info)) : nil
        }, isCut: isCut))
    }
    private static func facts(_ info: stat) -> FileFacts {
        let kind: FileHit.Kind = switch info.st_mode & S_IFMT { case S_IFDIR: .folder; case S_IFLNK: .link; default: .file }
        return FileFacts(kind: kind, isHidden: info.st_flags & UInt32(UF_HIDDEN) != 0, modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)),
                         isPlaceholder: info.st_flags & UInt32(SF_DATALESS) != 0, size: kind == .folder ? nil : Int64(info.st_size), device: UInt64(UInt32(bitPattern: info.st_dev)), inode: info.st_ino)
    }
    private static func explain(_ code: Int32, _ folder: String) -> FolderLook {
        switch code {
        case ENOENT, ENOTDIR, ENAMETOOLONG, ELOOP: .missing
        case EACCES, EPERM: .denied
        case EDEADLK: .remote(folder)   // 上级还在云端，见 `DiskLane.start`
        default: .offline   // 盘断开了、网络盘超时
        }
    }
    private static func real(_ path: String) -> String {
        guard let found = realpath(path, nil) else { return path }
        defer { free(found) }
        return String(cString: found)
    }
}
