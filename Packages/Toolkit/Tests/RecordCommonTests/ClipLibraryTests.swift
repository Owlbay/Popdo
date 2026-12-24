import AVFoundation
import Contracts
import Foundation
import LiveCapture
@testable import RecordCommon
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 片段库 {
    private let rig: WriterRig, library: ClipLibrary
    init() throws { rig = try WriterRig(); library = ClipLibrary(rig.folder.appending(path: "recovery")) }
    /// 录好一段放进库里。
    private func record(_ seconds: Double, at date: Date = Date()) async throws -> UUID {
        let id = try library.begin(Material.geometry, FakeLiveCapture.region, hasAudio: false, at: date), rig = try WriterRig(), writer = try await rig.open()
        await rig.feed(0..<seconds)
        _ = try await writer.finish(at: .seconds(seconds))
        try FileManager.default.moveItem(at: rig.url, to: library.movie(id))
        return id
    }
    private func sheet(_ id: UUID) -> URL { library.movie(id).deletingLastPathComponent().appending(path: "manifest.json") }

    @Test func 清单照约定写_不含标题与路径() async throws {
        let id = try await record(1, at: Date(timeIntervalSince1970: 1_766_569_260))
        #expect(library.manifest(id)?.state == .recording)
        let clip = try await library.finish(id)
        #expect(clip.isWhole && clip.elapsed == .seconds(1) && !clip.hasAudio && (clip.width, clip.height) == (160, 90) && clip.bytes > 0)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: sheet(id))) as? [String: Any])
        #expect(Set(json.keys) == ["version", "id", "startedAt", "state", "width", "height", "targetKind", "hasAudio", "elapsed"])
        #expect(json["version"] as? Int == 1 && json["state"] as? String == "finished" && json["startedAt"] as? String == "2025-12-24T09:41:00Z"
            && json["targetKind"] as? String == "region" && json["elapsed"] as? Double == 1)
        #expect(try FileManager.default.attributesOfItem(atPath: sheet(id).deletingLastPathComponent().path)[.posixPermissions] as? Int == 0o700)
    }
    @Test func 列出没录完的_正在录的不算_读不出的另列() async throws {
        let second = try await record(1, at: Date(timeIntervalSince1970: 200)), first = try await record(1, at: Date(timeIntervalSince1970: 100))
        let busy = try library.begin(Material.geometry, FakeLiveCapture.region, hasAudio: false)   // 还没有文件
        let empty = try library.begin(Material.geometry, FakeLiveCapture.region, hasAudio: false)
        try Data("不是视频".utf8).write(to: library.movie(empty))
        let foreign = try await record(1), damaged = try await record(1)
        try Data(#"{"version": 2, "id": "\#(foreign)"}"#.utf8).write(to: sheet(foreign))
        try Data("{".utf8).write(to: sheet(damaged))
        let found = await library.scan(except: [busy])
        #expect(found.clips.map(\.id) == [first, second] && Set(found.broken) == [empty, foreign, damaged])
        #expect(ClipLibrary.usage(of: rig.folder.appending(path: "recovery")).count == 6)
        for id in found.broken { try library.remove(id) }
        try library.remove(empty)   // 已经没有了也不报错
        #expect(await library.scan().broken == [busy])
    }
    @Test func 存走的不再算没录完_下次顺手删掉() async throws {
        let id = try await record(1), folder = rig.folder.appending(path: "recovery")
        _ = try await library.finish(id)
        #expect(ClipLibrary.usage(of: folder).count == 1 && ClipLibrary.usage(of: folder).bytes > 0)
        library.markSaved(id)
        #expect(ClipLibrary.usage(of: folder).count == 0 && !ClipLibrary.isEmpty(folder))
        let found = await library.scan()
        #expect(found.clips.isEmpty && found.broken.isEmpty && !FileManager.default.fileExists(atPath: library.movie(id).path) && ClipLibrary.isEmpty(folder))
    }
    @Test func 另存_普通文件原样复制_目标写不了报文件错误() async throws {
        let clip = try await library.finish(record(1)), out = rig.folder.appending(path: "a.partial")
        try await ClipLibrary.copy(clip, to: out)
        #expect(try Data(contentsOf: out) == Data(contentsOf: clip.url))
        await #expect(throws: ActionError.failed(.file, "存不到这里，换个文件夹")) { try await ClipLibrary.copy(clip, to: rig.folder.appending(path: "没有/a.partial")) }
    }
    /// 片段库、重新封装、播放与取帧都只从这一处打开。
    @Test func 只开本地文件_不跟写在里面的外部引用() async throws {
        #expect(LocalVideo(URL(string: "https://example.invalid/a.mp4")!) == nil && LocalVideo(URL(string: "http://127.0.0.1/a.mp4")!) == nil && LocalVideo(URL(string: "a.mp4")!) == nil)
        #expect(LocalVideo(rig.url)?.asset.referenceRestrictions == .forbidAll)
        // 影片只有目录，画面写着「在另一个文件里」：影片本身是好的，不加限制就看得到那边的画面。
        let real = try await record(1), pointer = rig.folder.appending(path: "引用.mov")
        try await Material.reference(to: library.movie(real), at: pointer)
        #expect(try await AVAssetImageGenerator(asset: AVURLAsset(url: pointer)).image(at: .zero).image.width == 160)
        await #expect(throws: (any Error).self) { try await AVAssetImageGenerator(asset: LocalVideo(pointer)!.asset).image(at: .zero) }
        // 放进片段库也只算无法恢复，走不到重新封装。
        let fake = try library.begin(Material.geometry, FakeLiveCapture.region, hasAudio: false)
        try FileManager.default.copyItem(at: pointer, to: library.movie(fake))
        let found = await library.scan()
        #expect(found.clips.map(\.id) == [real] && found.broken == [fake])
    }
    @Test func 目录建不了就不开始() {
        let library = ClipLibrary(URL(filePath: "/dev/null/recovery"))
        #expect(throws: ActionError.failed(.capture, "录制出错")) { try library.begin(Material.geometry, FakeLiveCapture.region, hasAudio: false) }
    }
}
