import CoreServices
import Foundation
import SearchCommon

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
                : NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(pattern(word))*")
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
        if search.onlyFolders { parts.append(NSPredicate(format: "%K == %@", NSMetadataItemContentTypeTreeKey, "public.folder")) }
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
        let kind: FileHit.Kind = switch info.st_mode & S_IFMT { case S_IFDIR: .folder; case S_IFLNK: .link; default: .file }
        return .found(FileFacts(kind: kind, isHidden: info.st_flags & UInt32(UF_HIDDEN) != 0, isReadable: access(path, R_OK) == 0,
                                modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)), isPlaceholder: info.st_flags & UInt32(SF_DATALESS) != 0))
    }
    public func head(_ path: String, _ count: Int) -> Data? { FileHead.read(path, count) }
    public func names(in folder: String) -> [String]? { try? FileManager.default.contentsOfDirectory(atPath: folder) }
}
