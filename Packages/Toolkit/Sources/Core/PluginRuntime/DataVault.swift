import Contracts
import Foundation

/// 组件内容（历史、缓存、索引）的落盘位置，按组件 ID 分目录，清除时不会碰到别人的数据（PLG-04）。
/// 用户另存的文件不在这里，永远不受影响。本里程碑没有组件使用；T22 接入时再定义对应的能力钥匙。
@MainActor public final class DataVault {
    private let root: URL
    /// - Parameter root: 正式为 Application Support/local.mactoolkit.app/Data；测试给临时目录。
    public init(root: URL) { self.root = root }

    public func directory(for id: ComponentID) throws(ActionError) -> URL {
        let url = location(id)
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) } catch { throw .failed(.file, "无法创建数据目录") }
        return url
    }
    /// 供清除前列明范围；没有数据时为 0。上次没删干净的也算，因此看得见、能再清一次。
    public func bytes(of id: ComponentID) async -> Int { await Self.measure([location(id), bin(id)]) }

    /// 用户已确认范围后才调用，且该组件不得有实例（先停用）。
    /// 先整体改名再删：改名失败时原数据原样保留；删到一半失败，剩下的也不会被组件当成完整数据读到。
    public func erase(_ id: ComponentID) async throws(ActionError) {
        let url = location(id), bin = bin(id)
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: url, to: bin.appending(path: UUID().uuidString))
            } catch { throw .failed(.file, "没有清除，原来的数据都还在") }
        }
        guard await Self.remove(bin) else { throw .failed(.file, "数据没有清除干净，可以再清除一次") }
    }

    private func location(_ id: ComponentID) -> URL { root.appending(path: id.rawValue) }
    private func bin(_ id: ComponentID) -> URL { root.appending(path: ".erasing").appending(path: id.rawValue) }

    // 目录可能有几万个文件，遍历和删除都不占主线程。
    @concurrent private nonisolated static func measure(_ places: [URL]) async -> Int {
        places.flatMap { FileManager.default.enumerator(at: $0, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? [] }
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    @concurrent private nonisolated static func remove(_ url: URL) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        return !FileManager.default.fileExists(atPath: url.path)
    }
}
