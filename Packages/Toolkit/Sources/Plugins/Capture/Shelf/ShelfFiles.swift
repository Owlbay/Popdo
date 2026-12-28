import Contracts
import Foundation
import Words

/// 拖出用的临时文件：`Data/capture.shelf/cache/<一次一个编号>/<文件名>.png`。一张图一个子目录，文件名才能干净、不重名。
/// 要用时才写；图移出 10 分钟后删，因为目标可能还没读；停用时立即全删。
@MainActor final class ShelfFiles {
    static let grace = Duration.seconds(600)

    private struct Place { let folder: URL, file: URL }
    private let owner: Owner, folder: (any DataFolder)?, environment: ShelfEnvironment
    /// 停用后领不到目录，所以用过一次就记下。
    private var root: URL?
    /// 还在架子上的图写在哪里。
    private var places: [ShelfItem.ID: Place] = [:]
    /// 正在写的，按子目录记。
    private var writes: [URL: Task<ActionError?, Never>] = [:]
    /// 等着删的，先到期的在前；只用一个延时任务。
    private var leaving: [(folder: URL, due: Duration)] = []
    private var timer: Subscription?

    init(owner: Owner, folder: (any DataFolder)?, environment: ShelfEnvironment) { self.owner = owner; self.folder = folder; self.environment = environment }

    /// 写过的不再写；正在写的等它写完。
    func file(of item: ShelfItem, _ data: Data) async throws(ActionError) -> URL {
        let place: Place
        if let old = places[item.id], writes[old.folder] != nil || FileManager.default.fileExists(atPath: old.file.path) { place = old } else { place = try start(item, data) }
        if let error = await writes[place.folder]?.value { throw error }
        guard places[item.id]?.folder == place.folder else { throw .stale }   // 写的时候图被移出了
        return place.file
    }
    private func start(_ item: ShelfItem, _ data: Data) throws(ActionError) -> Place {
        guard let folder else { throw .missing(Capability.dataFolder.id) }
        let root = try folder.url(.cache), own = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        self.root = root
        let place = Place(folder: own, file: own.appending(path: "\(item.fileName).png", directoryHint: .notDirectory)), id = item.id
        places[id] = place
        writes[own] = Task { [self, owner] in
            var failure: ActionError?
            do throws(ActionError) {
                try await owner.run(tr("写临时图片"), work: {
                    do {
                        try FileManager.default.createDirectory(at: place.folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                        try data.write(to: place.file, options: .withoutOverwriting)
                    } catch CocoaError.fileWriteOutOfSpace {
                        throw ActionError.failed(.diskFull, tr("磁盘空间不足，没有写成临时图片"))
                    } catch { throw ActionError.failed(.file, tr("没有写成临时图片")) }
                }) { _ in }
            } catch { failure = error }
            writes[own] = nil
            // 没写成，或写的时候图被移出了：地址还没给过谁，不必等。
            if failure != nil || places[id]?.folder != own {
                Self.delete(own)
                if places[id]?.folder == own { places[id] = nil }
            }
            return failure
        }
        return place
    }

    /// 图移出架子。写过文件的 10 分钟后删。
    func retire(_ item: ShelfItem) {
        guard let place = places.removeValue(forKey: item.id) else { return }
        if let write = writes[place.folder] { return write.cancel() }
        leaving.append((place.folder, environment.uptime() + Self.grace))
        wait()
    }
    private func wait() {
        guard timer == nil, let next = leaving.first else { return }
        timer = environment.after(next.due - environment.uptime()) { [weak self] in self?.expire() }
    }
    private func expire() {
        timer = nil
        let now = environment.uptime()
        while let first = leaving.first, first.due <= now { Self.delete(first.folder); leaving.removeFirst() }
        wait()
    }

    /// 删掉上次没正常退出留下的，不碰这次写的。
    func sweep() throws(ActionError) {
        guard let folder else { throw .missing(Capability.dataFolder.id) }
        let root = try folder.url(.cache), own = Set((places.values.map(\.folder) + leaving.map(\.folder) + writes.keys).map(\.lastPathComponent))
        self.root = root
        for child in Self.children(of: root) where !own.contains(child.lastPathComponent) { Self.delete(child) }
    }
    func removeAll() async {
        timer = nil; places = [:]; leaving = []
        writes.values.forEach { $0.cancel() }
        while let write = writes.first { _ = await write.value.value; writes[write.key] = nil }
        if let root { Self.children(of: root).forEach(Self.delete) }
    }
    static func children(of folder: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
    private static func delete(_ url: URL) { try? FileManager.default.removeItem(at: url) }
}
