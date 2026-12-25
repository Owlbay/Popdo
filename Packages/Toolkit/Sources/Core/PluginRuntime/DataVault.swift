import Contracts
import Foundation
import Words

/// 组件内容（历史、缓存、索引）的落盘位置，按组件 ID 分目录，清除时不会碰到别人的数据（PLG-04）。
/// 用户另存的文件不在这里，永远不受影响。组件经能力 `.dataFolder` 取自己的目录，不直接用它。
///
/// 组件目录里 `cache/`、`recovery/` 两个子目录各是一类，其余一概算 `.content`：
/// 没有声明分类、直接写在组件目录下的旧组件因此整个算内容。
@MainActor public final class DataVault {
    private let root: URL
    /// - Parameter root: 正式为 Application Support/local.popdo.app/Data；测试给临时目录。
    public init(root: URL) { self.root = root }

    public func directory(for id: ComponentID) throws(ActionError) -> URL {
        let url = location(id)
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) } catch { throw .failed(.file, tr("无法创建数据目录")) }
        return url
    }
    /// `Data/<组件>/<类>/`，按需创建，权限 0700。
    public func directory(for id: ComponentID, kind: DataClass) throws(ActionError) -> URL {
        let home = location(id), url = home.appending(path: kind.rawValue), files = FileManager.default
        do {
            try files.createDirectory(at: url, withIntermediateDirectories: true)
            // 早先建的可能是默认权限，所以不管新旧都收紧一次。
            for place in [home, url] { try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: place.path) }
        } catch { throw .failed(.file, tr("无法创建数据目录")) }
        return url
    }
    /// 不存在返回 nil，不创建。
    public func existingDirectory(for id: ComponentID, kind: DataClass) -> URL? {
        let url = location(id).appending(path: kind.rawValue)
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue ? url : nil
    }

    /// 供清除前列明范围；没有数据时为 0。上次没删干净的也算，因此看得见、能再清一次。
    public func bytes(of id: ComponentID) async -> Int { await Self.measure([location(id), bin(id)]) }
    /// 各类占用的字节数，没有占用的类不列。与 `bytes(of:)` 一样按文件大小算、包括没删干净的，但硬链接只计一次。
    /// 几类共用同一份文件时，记在清除之后仍留着它的那一类：清掉缓存那份腾不出空间，不能算给缓存。
    /// 任务取消后不再往下走，得到的数不作准。
    public func usage(of id: ComponentID) async -> [DataClass: Int] { await Self.measureClasses(location(id), bin: bin(id)) }

    /// 用户已确认范围后才调用，且该组件不得有实例（先停用）。没录完的片段（`recovery/`）原样留着。
    /// 先移走再删：移不动时原数据原样保留；删到一半失败，剩下的也不会被组件当成完整数据读到。
    public func erase(_ id: ComponentID) async throws(ActionError) { try await erase(id, [.content, .cache]) }
    /// 只清这一类，前提同上。`.recovery` 抛 `.notAccepted`：片段只能由组件自己的「恢复…」动作处理。
    public func erase(_ id: ComponentID, kind: DataClass) async throws(ActionError) {
        guard kind != .recovery else { throw .notAccepted }
        try await erase(id, [kind])
    }
    private func erase(_ id: ComponentID, _ kinds: [DataClass]) async throws(ActionError) {
        let files = FileManager.default, home = location(id), bin = bin(id)
        // 待删目录里每次一个，里面与组件目录同样分类：没删干净的下次仍算在原来那一类。
        let hole = bin.appending(path: UUID().uuidString)
        var moved: [(from: URL, to: URL)] = []
        do {
            let items = try kinds.flatMap { try Self.items(in: home, $0) }
            if !items.isEmpty {
                // 一项都不留时整个目录改一次名，不会只移走一半。
                let isWhole = try files.contentsOfDirectory(atPath: home.path).count == items.count
                try files.createDirectory(at: isWhole ? bin : hole, withIntermediateDirectories: true)
                for (from, to) in isWhole ? [(home, hole)] : items.map({ ($0, hole.appending(path: $0.lastPathComponent)) }) {
                    try files.moveItem(at: from, to: to)
                    moved.append((from, to))
                }
            }
        } catch {
            var isRestored = true
            for (from, to) in moved.reversed() { do { try files.moveItem(at: to, to: from) } catch { isRestored = false } }
            throw .failed(.file, isRestored ? tr("没有清除，原来的数据都还在") : tr("数据没有清除干净，可以再清除一次"))
        }
        guard await Self.remove(kinds, from: bin) else { throw .failed(.file, tr("数据没有清除干净，可以再清除一次")) }
        for folder in [home, bin, bin.deletingLastPathComponent()] { rmdir(folder.path) }   // 空了才删得掉
    }

    private func location(_ id: ComponentID) -> URL { root.appending(path: id.rawValue) }
    private func bin(_ id: ComponentID) -> URL { root.appending(path: ".erasing").appending(path: id.rawValue) }

    // 目录可能有几万个文件，遍历和删除都不占主线程。
    @concurrent private nonisolated static func measure(_ places: [URL]) async -> Int {
        places.flatMap { FileManager.default.enumerator(at: $0, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? [] }
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    @concurrent private nonisolated static func measureClasses(_ home: URL, bin: URL) async -> [DataClass: Int] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .linkCountKey, .fileIdentifierKey]
        var sizes: [DataClass: Int] = [:], linked: [DataClass: [UInt64: Int]] = [:]
        for place in [home] + holes(in: bin) {
            guard let walk = FileManager.default.enumerator(at: place, includingPropertiesForKeys: Array(keys)) else { continue }
            var kind = DataClass.content
            while !Task.isCancelled, let url = walk.nextObject() as? URL {
                if walk.level == 1 { kind = Self.kind(of: url) }
                guard let values = try? url.resourceValues(forKeys: keys), let size = values.fileSize else { continue }
                if values.linkCount ?? 1 > 1, let file = values.fileIdentifier { linked[kind, default: [:]][file] = size } else { sizes[kind, default: 0] += size }
            }
        }
        var seen: Set<UInt64> = []
        for kind in [DataClass.recovery, .content, .cache] {
            for (file, size) in linked[kind] ?? [:] where seen.insert(file).inserted { sizes[kind, default: 0] += size }
        }
        return sizes.filter { $0.value > 0 }
    }
    private nonisolated static func kind(of url: URL) -> DataClass { DataClass(rawValue: url.lastPathComponent) ?? .content }
    private nonisolated static func holes(in bin: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: bin, includingPropertiesForKeys: nil)) ?? []
    }
    /// 组件目录里属于这一类的几项。目录不存在时没有。
    private nonisolated static func items(in folder: URL, _ kind: DataClass) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { Self.kind(of: $0) == kind }
    }
    @concurrent private nonisolated static func remove(_ kinds: [DataClass], from bin: URL) async -> Bool {
        for hole in holes(in: bin) {
            for kind in kinds { for item in (try? items(in: hole, kind)) ?? [] { try? FileManager.default.removeItem(at: item) } }
            rmdir(hole.path)
        }
        return holes(in: bin).allSatisfy { hole in kinds.allSatisfy { (try? items(in: hole, $0))?.isEmpty == true } }
    }
}
