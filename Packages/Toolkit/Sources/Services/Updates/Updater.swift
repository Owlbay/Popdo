import CryptoKit
import Foundation
import Synchronization

/// 版本从哪里来。
public struct UpdateRepository: Equatable, Sendable {
    public let list: URL, releases: URL, issues: URL
    public static let popdo = UpdateRepository(list: URL(string: "https://api.github.com/repos/Owlbay/Popdo/releases")!,
                                               releases: URL(string: "https://github.com/Owlbay/Popdo/releases")!, issues: URL(string: "https://github.com/Owlbay/Popdo/issues")!)
}

/// 读列表、下载、核对、解开。每一步都不在主线程上做。状态在 `UpdateModel`。
public struct Updater: Sendable {
    /// 清单与签名各自的上限（规格第 4 节）。
    static let manifestLimit = 64 * 1024, listLimit = 4 * 1024 * 1024
    let repository: UpdateRepository, current: AppVersion, build: Int, key: UpdateKey?, system: SystemVersion
    private let transport: any UpdateTransport, root: URL, freeSpace: @Sendable (URL) -> Int?

    /// - Parameters:
    ///   - current: 正在运行的版本，`build` 是它的构建号。
    ///   - key: 没有就只比版本号，不下载任何东西。
    ///   - caches: 这个应用自己的缓存目录。只用其中的 `Updates`，那里面的东西随时会清掉。
    ///   - freeSpace: 某个目录所在的卷还能写多少字节，查不到给空。
    public init(repository: UpdateRepository = .popdo, current: AppVersion, build: Int, key: UpdateKey?, system: SystemVersion, caches: URL, transport: any UpdateTransport,
                freeSpace: @escaping @Sendable (URL) -> Int?) {
        self.repository = repository; self.current = current; self.build = build; self.key = key; self.system = system
        root = caches.appending(path: "Updates"); self.transport = transport; self.freeSpace = freeSpace
    }

    /// 比当前高的最新版本，没有就是空。只读一次发布列表。
    /// - Parameter waitsForNetwork: 没有网络时先等着。下载从来不等。
    @concurrent func newest(waitsForNetwork: Bool = false) async throws -> UpdateRelease? {
        try UpdateRelease.newest(in: await read(repository.list, limit: Self.listLimit, waitsForNetwork: waitsForNetwork), after: current, needsFiles: key != nil)
    }

    /// 以前查到、记下来的还能不能用：可能已经装上了。网页会交给浏览器打开，所以地址也要在名单里；附件的等下载时再看。
    func isUsable(_ release: UpdateRelease) -> Bool { release.isOffered(after: current, needsFiles: key != nil) && GitHubTransport.allows(release.page) }

    /// 清单、验签、压缩包、解开、核对，错一项就停。失败或取消时什么文件都不留。
    /// - Parameter progress: 压缩包下载到百分之几，只在数字变了时调用，不在主线程。
    @concurrent func download(_ release: UpdateRelease, progress: @escaping @Sendable (Int) -> Void) async throws -> StagedUpdate {
        guard let key, let files = release.files else { throw UpdateError.badSignature }
        let manifest = try UpdateManifest(await read(files.manifest, limit: Self.manifestLimit), signature: await read(files.signature, limit: Self.manifestLimit), key: key)
        try manifest.check(for: release.version, current: current, build: build, system: system)

        let needs = Self.space(for: manifest), folder = root.appending(path: UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let free = freeSpace(folder), free < needs { throw UpdateError.diskFull(needs: needs) }
            let archive = folder.appending(path: manifest.archive)
            try await fetch(files.archive, to: archive, manifest, progress)
            let app: URL
            do { app = try UpdateArchive.unpack(archive, into: folder.appending(path: "package")) } catch {
                if error is CancellationError || Self.isDiskFull(error) { throw error }
                throw UpdateError.badArchive
            }
            try FileManager.default.removeItem(at: archive)
            let hash = try manifest.verifyPackage(at: app)
            try Task.checkCancellation()
            return StagedUpdate(app: app, manifest: manifest, codeHash: hash, folder: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw Self.isDiskFull(error) ? UpdateError.diskFull(needs: needs) : error
        }
    }
    @concurrent func verify(_ staged: StagedUpdate) async throws { try staged.verify() }

    /// 压缩包加上解开后的应用，约是压缩包的三倍（0.2.0：9.6 MB，解开 19.2 MB），再留一倍余地。
    static func space(for manifest: UpdateManifest) -> Int { manifest.size.multipliedReportingOverflow(by: 4).overflow ? .max : manifest.size * 4 }
    static func isDiskFull(_ error: any Error) -> Bool {
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace || (error as? POSIXError)?.code == .ENOSPC { return true }
        return ((error as NSError).userInfo[NSUnderlyingErrorKey] as? any Error).map(isDiskFull) ?? false
    }

    // MARK: 收

    private func read(_ url: URL, limit: Int, waitsForNetwork: Bool = false) async throws -> Data {
        let box = Box(Data())
        try await transport.get(url, limit: limit, waitsForNetwork: waitsForNetwork) { data in box.value.withLock { $0 += data } }
        return box.value.withLock { $0 }
    }
    private func fetch(_ url: URL, to place: URL, _ manifest: UpdateManifest, _ progress: @escaping @Sendable (Int) -> Void) async throws {
        try Data().write(to: place, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: place), size = manifest.size
        defer { try? file.close() }
        let tally = Box((hash: SHA256(), count: 0, percent: 0))
        try await transport.get(url, limit: size, waitsForNetwork: false) { data in
            try file.write(contentsOf: data)
            let percent = tally.value.withLock { tally -> Int? in
                tally.hash.update(data: data); tally.count += data.count
                let percent = Int(Double(tally.count) / Double(size) * 100)
                guard percent > tally.percent else { return nil }
                tally.percent = percent
                return percent
            }
            if let percent { progress(percent) }
        }
        guard tally.value.withLock({ $0.count == size && Data($0.hash.finalize()) == manifest.sha256 }) else { throw UpdateError.wrongArchive }
    }
    private final class Box<Value>: Sendable {
        let value: Mutex<Value>
        init(_ value: sending Value) { self.value = Mutex(value) }
    }

    // MARK: 清

    func discard(_ staged: StagedUpdate) { Self.remove([staged.folder]) }
    /// 上次没装成、没删干净的。先记下现在有哪些再到后台删，随后新开始的下载不受影响。
    func clearLeftovers() { Self.remove((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []) }
    private static func remove(_ places: [URL]) {
        guard !places.isEmpty else { return }
        Task.detached(priority: .utility) { for place in places { try? FileManager.default.removeItem(at: place) } }
    }
}
