import Contracts
import Foundation
import SearchCommon
import Words

/// 文件功能关着时留下的索引没有人在用，磁盘缺空间时先让它出来（LIT-04）。目录清单在偏好里，下次开启照它从头扫。
/// 有目录停在用户按的「暂停」上时不算：它不会自己重新扫，删了就一直查不到。
@MainActor public final class IdleIndex {
    private let workload: any Workload, preferences: any Preferences, folder: () -> URL?, isOff: () -> Bool
    private var item: (any CacheItem)?, bytes: Int64 = 0, watching: Subscription?

    /// - Parameters:
    ///   - workload: 用宿主的身份领：功能关着，没有它自己的那一份。
    ///   - folder: 索引所在的目录，没有就返回 nil，不创建。
    ///   - isOff: 功能关着，也没有实例。
    public init(workload: any Workload, preferences: any Preferences, folder: @escaping () -> URL?, isOff: @escaping () -> Bool) {
        self.workload = workload; self.preferences = preferences; self.folder = folder; self.isOff = isOff
    }
    /// 跟着开关变，此后由 `changes` 留着它。
    public func follow(_ changes: ChangeSignal) {
        watching = changes.observe { self.refresh() }
        refresh()
    }
    private func refresh() {
        let folder = spare(), size = folder.map(Schema.bytes) ?? 0
        guard size != bytes else { return }
        item = nil; bytes = 0
        guard let folder, size > 0 else { return }
        item = try? workload.cache(tr("目录索引"), in: .disk(folder), bytes: Int(size)) { [weak self] in try Self.onMain { try self?.discard() } }
        if item != nil { bytes = size }
    }
    /// 此刻可以让出来的那个目录。
    private func spare() -> URL? {
        guard isOff(), let folder = folder(), !FilesSettings.load(preferences).roots.contains(where: \.isPaused) else { return nil }
        return folder
    }
    private func discard() throws {
        guard let folder = spare() else { throw ActionError.stale }
        try Schema.erase(in: folder)
        bytes = 0
    }
    /// 丢弃在后台线程上发起，开关与暂停却只有主线程说得准：在主线程上看过当场就删，中间插不进一次开启。
    private nonisolated static func onMain(_ body: @MainActor () throws -> Void) throws {
        if Thread.isMainThread { try MainActor.assumeIsolated(body) } else { try DispatchQueue.main.sync { try MainActor.assumeIsolated(body) } }
    }
}
