import AVFoundation
import Contracts
import LiveCapture
import Words

/// 一段录好、还没存到用户那里的视频。
public struct Clip: Sendable, Identifiable, Equatable {
    public let id: UUID
    public var url: URL
    public var startedAt: Date
    public var width: Int, height: Int
    /// 取文件里实际读出的。
    public var elapsed: Duration
    public var bytes: Int64
    public var hasAudio: Bool
    /// 普通 MP4。为假时是没收尾的分片文件。
    public var isWhole: Bool
}

/// 片段在盘上的家，每段一个目录：`clip.mp4` 与 `manifest.json`。清单只放恢复询问要用的数，不存窗口标题、应用名与路径。
/// 没有可变状态，任意线程可用；同一段只由持有它的一方改。
public struct ClipLibrary: Sendable {
    enum State: String, Codable {
        /// 正在录，或录到一半就退出了。
        case recording
        case finished
        /// 用户已经存走，只等结果窗关掉。
        case saved
    }
    struct Manifest: Codable, Equatable {
        static let version = 1
        var version = Self.version
        var id: UUID, startedAt: Date, state: State
        var width: Int, height: Int, targetKind: String, hasAudio: Bool
        /// 秒。
        var elapsed = 0.0
    }
    private struct Version: Decodable { var version: Int }
    private let folder: URL
    /// - Parameter folder: 这一类数据的目录，已经建好。录屏用 `.recovery`，录动图用 `.cache`。
    public init(_ folder: URL) { self.folder = folder }

    private func home(_ id: UUID) -> URL { folder.appending(path: id.uuidString) }
    public func movie(_ id: UUID) -> URL { home(id).appending(path: "clip.mp4") }
    private func sheet(_ id: UUID) -> URL { home(id).appending(path: "manifest.json") }

    /// 开始录之前建好目录与清单，返回编号。
    public func begin(_ geometry: LiveGeometry, _ target: ScreenTarget, hasAudio: Bool, at date: Date = Date()) throws(ActionError) -> UUID {
        let id = UUID(), kind = switch target { case .display: "display"; case .window: "window"; case .region: "region" }
        do {
            try FileManager.default.createDirectory(at: home(id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try write(Manifest(id: id, startedAt: date, state: .recording, width: geometry.width, height: geometry.height, targetKind: kind, hasAudio: hasAudio))
        } catch {
            try? remove(id)
            throw ClipWriter.explain(error)
        }
        return id
    }
    /// 封装完改清单，并从文件里读出实际的样子。读不出来抛 `.failed(.capture, …)`，目录留着。
    @concurrent public func finish(_ id: UUID) async throws(ActionError) -> Clip {
        guard let clip = await read(id) else { throw .failed(.capture, tr("录制出错")) }
        if var manifest = manifest(id) {
            manifest.state = .finished; manifest.elapsed = clip.elapsed / .seconds(1); manifest.hasAudio = clip.hasAudio
            try? write(manifest)   // 盘满时改不了，不影响这段视频：恢复时一律以文件为准
        }
        return clip
    }
    /// 已经存走的不再当作没录完的，即使下一刻意外退出。
    public func markSaved(_ id: UUID) {
        guard var manifest = manifest(id) else { return }
        manifest.state = .saved
        try? write(manifest)
    }
    public func remove(_ id: UUID) throws { do { try FileManager.default.removeItem(at: home(id)) } catch CocoaError.fileNoSuchFile {} }

    /// 盘上有哪些没录完的，按录制的先后。存走了却没来得及删的顺手删掉。
    /// - Parameter busy: 正在录或开着结果窗的，不算。
    @concurrent public func scan(except busy: Set<UUID> = []) async -> (clips: [Clip], broken: [UUID]) {
        var clips: [Clip] = [], broken: [UUID] = []
        for id in Self.stored(in: folder) where !busy.contains(id) {
            let manifest = manifest(id)
            if manifest?.state == .saved { try? remove(id); continue }
            if manifest != nil, let clip = await read(id) { clips.append(clip) } else { broken.append(id) }
        }
        return (clips.sorted { $0.startedAt < $1.startedAt }, broken)
    }
    /// 目录里有几段，只看文件夹名，不读内容。
    static func stored(in folder: URL) -> [UUID] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).compactMap { UUID(uuidString: $0.lastPathComponent) }
    }
    /// 目录里什么都没有。存走了却没来得及删的也算有：它不必问用户，但启动时要跑一遍 `scan` 才清得掉。
    public static func isEmpty(_ folder: URL) -> Bool { stored(in: folder).isEmpty }
    /// 有几段没录完、共占多少，供设置页用。不读视频内容。
    /// - Parameter busy: 正在录或开着结果窗的，不算。
    public static func usage(of folder: URL, except busy: Set<UUID> = []) -> (count: Int, bytes: Int64) {
        let library = ClipLibrary(folder), ids = stored(in: folder).filter { !busy.contains($0) && library.manifest($0)?.state != .saved }
        return (ids.count, ids.reduce(0) { total, id in
            let files = (try? FileManager.default.contentsOfDirectory(at: library.home(id), includingPropertiesForKeys: [.totalFileAllocatedSizeKey])) ?? []
            return total + files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
        })
    }

    /// 存一份到 `place`。分片文件重新封装成普通 MP4，画面与声音原样不动。
    @concurrent public static func copy(_ clip: Clip, to place: URL) async throws {
        do {
            if clip.isWhole { try FileManager.default.copyItem(at: clip.url, to: place); return }   // 同一个卷上是克隆，不占空间
            guard let video = LocalVideo(clip.url), let export = AVAssetExportSession(asset: video.asset, presetName: AVAssetExportPresetPassthrough) else { throw CocoaError(.fileWriteUnknown) }
            try await export.export(to: place, as: .mp4)
        } catch is CancellationError { throw ActionError.cancelled } catch {
            if ClipWriter.reason(for: error) == .diskFull { throw ActionError.failed(.diskFull, tr("磁盘已满")) }
            throw ActionError.failed(.file, tr("存不到这里，换个文件夹"))
        }
    }

    // MARK: 读写

    /// 不认识的版本与坏的一律当作没有。
    func manifest(_ id: UUID) -> Manifest? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = FileManager.default.contents(atPath: sheet(id).path), (try? decoder.decode(Version.self, from: data))?.version == Manifest.version else { return nil }
        return try? decoder.decode(Manifest.self, from: data)
    }
    private func write(_ manifest: Manifest) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(manifest).write(to: sheet(manifest.id), options: .atomic)   // 先写临时文件再改名
    }
    private func read(_ id: UUID) async -> Clip? {
        let url = movie(id)
        // 问「能不能再接分片」，不问「有没有接上的」：只写出头一段时还没有接上的，看着就像封好了。
        guard let asset = LocalVideo(url)?.asset, let (duration, isPlayable, isFragmented) = try? await asset.load(.duration, .isPlayable, .canContainFragments), isPlayable, duration.seconds > 0,
              let tracks = try? await asset.load(.tracks), let track = tracks.first(where: { $0.mediaType == .video }), let size = try? await track.load(.naturalSize) else { return nil }
        // 画面或声音写在别处的不认：打开时不跟过去，系统重新封装时却会（已实测）。
        for track in tracks where (try? await track.load(.isSelfContained)) != true { return nil }
        let hasAudio = tracks.contains { $0.mediaType == .audio }
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        return Clip(id: id, url: url, startedAt: manifest(id)?.startedAt ?? Date(), width: Int(size.width), height: Int(size.height), elapsed: Duration(duration), bytes: bytes,
                    hasAudio: hasAudio, isWhole: !isFragmented)
    }
}
