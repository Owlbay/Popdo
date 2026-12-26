import AppKit
import AVFoundation
import Contracts
import CoreMedia
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordVideo
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 恢复没录完的视频 {
    private let rig: Rig
    init() throws { rig = try Rig() }
    /// 上次留下的一段；`isWhole` 即封装好了却没来得及存。
    @discardableResult private func leave(_ seconds: Double, isWhole: Bool = true) async throws -> UUID {
        let library = try rig.library, id = try library.begin(LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), FakeLiveCapture.region, hasAudio: false)
        let writer = try await ClipWriter(url: library.movie(id), geometry: LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), sources: { [] }, job: Job(), room: { nil }) { _ in }
        for index in 0...Int(seconds * 10) {
            writer.video(LiveFrame(buffer: FakeLiveSession.pixels(width: 120, height: 80), time: CMTime(value: CMTimeValue(index), timescale: 10)))
            if index % 5 == 0 { await writer.settled() }
        }
        guard !isWhole else { _ = try await writer.finish(at: .seconds(seconds)); return id }
        // 没收尾的分片文件：拷一份出来再放回去，写入器随后把自己的那份删掉。
        await writer.settled()
        try await Task.sleep(for: .milliseconds(300))
        let copy = library.movie(id).appendingPathExtension("copy")
        try FileManager.default.copyItem(at: library.movie(id), to: copy)
        await writer.cancel()
        try FileManager.default.moveItem(at: copy, to: library.movie(id))
        return id
    }
    private func leaveBroken() throws -> UUID {
        let library = try rig.library, id = try library.begin(LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), FakeLiveCapture.region, hasAudio: false)
        try Data("坏的".utf8).write(to: library.movie(id))
        return id
    }

    @Test func 没有就什么都不做_自己去找时说一声() async throws {
        let probe = ResumeProbe(preferences: rig.fakes.vault.preferences(rig.id, version: 1)) { [rig] in rig.fakes.folders.existing($0, of: rig.id) }
        #expect(!RecordVideo.wantsResume(probe))
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.asked == ["没有没录完的视频"])
        _ = try await rig.component.perform(Invocation(action: RecordVideo.recover, source: .resume))
        #expect(rig.asked.count == 1)   // 应用自己来问的，没有就不出声
        try await leave(1)
        #expect(RecordVideo.wantsResume(probe))
    }
    @Test func 一段_恢复后打开预览_不自动保存也不接着录() async throws {
        try await leave(5, isWhole: false)
        rig.press("recover", on: "恢复没录完的视频？")
        try await rig.bench.run(RecordVideo.recover, from: .search)
        let question = rig.fakes.prompts.asked[0], result = try #require(rig.results.first), length = result.clip.elapsed.clockText
        #expect(question.detail == "意外退出前录了 \(length)，最后几秒可能缺失。" && question.buttons.map(\.title) == ["删除", "以后", "恢复"])
        #expect(result.headless?.shows == 1 && rig.fakes.files.names.isEmpty && rig.live.plans.isEmpty && !result.clip.isWhole)
        // 已经开着窗的不再算没录完。
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.asked.last == "没有没录完的视频" && rig.results.count == 1)
        // 分片文件存出去是普通 MP4。
        try await result.saveNow()
        #expect(result.savedURL != nil)
    }
    @Test func 几段一起问_以后就留着_剩下无法恢复的删得掉() async throws {
        try await leave(2); try await leave(1)
        let broken = try leaveBroken()
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.asked == ["恢复没录完的视频？"] && rig.fakes.prompts.asked[0].detail == "有 2 个，共 00:03。另有 1 个无法恢复，已可删除。" && rig.clips.count == 3)
        rig.press("recover", on: "恢复没录完的视频？")
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.results.count == 2 && rig.clips.contains(broken))
        rig.press("delete", on: "没录完的视频无法恢复")
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.fakes.prompts.asked.last?.detail == "文件没有写完。" && !rig.clips.contains(broken) && rig.clips.count == 2)
    }
    /// 正文只说无法恢复的已可删除，能恢复的就不能跟着没了：一个字节都不动，下次照样问、照样恢复得出来。
    @Test func 两种都有时删除_只删无法恢复的_能恢复的原样还在也还能恢复() async throws {
        let whole = try await leave(2), cut = try await leave(5, isWhole: false), broken = [try leaveBroken(), try leaveBroken()]
        let folder = try #require(rig.fakes.folders.existing(.recovery, of: rig.id))
        /// 盘上真的有什么：文件的相对路径与内容。
        func files() throws -> [String: Data] {
            try FileManager.default.subpathsOfDirectory(atPath: folder.path).reduce(into: [:]) { found, path in
                var isFolder: ObjCBool = false
                let url = folder.appending(path: path)
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue { found[path] = try Data(contentsOf: url) }
            }
        }
        let kept = try files().filter { file in [whole, cut].contains { file.key.hasPrefix($0.uuidString) } }
        #expect(kept.count == 4 && rig.clips.count == 4)
        rig.press("delete", on: "恢复没录完的视频？")
        try await rig.bench.run(RecordVideo.recover, from: .search)
        let question = try #require(rig.fakes.prompts.asked.last)
        #expect(question.detail?.hasPrefix("有 2 个，共 ") == true && question.detail?.hasSuffix("。另有 2 个无法恢复，已可删除。") == true && question.buttons.map(\.title) == ["删除", "以后", "恢复"])
        #expect(Set(rig.clips) == [whole, cut] && rig.clips.allSatisfy { !broken.contains($0) })
        #expect(try files() == kept)
        // 下次还问，只剩能恢复的，真的恢复得出来、存得走。
        rig.press("recover", on: "恢复没录完的视频？")
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.fakes.prompts.asked.count == 2 && rig.fakes.prompts.asked[1].detail?.contains("另有") == false && Set(rig.results.map(\.clip.id)) == [whole, cut])
        for result in rig.results {
            try await result.saveNow()
            #expect(try await AVURLAsset(url: #require(result.savedURL)).load(.duration).seconds > 1.9)
        }
    }
    @Test func 都能恢复或都不能恢复时_删除照旧全删() async throws {
        try await leave(1); try await leave(1)
        rig.press("delete", on: "恢复没录完的视频？")
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.clips.isEmpty)
        _ = try leaveBroken(); _ = try leaveBroken()
        rig.press("delete", on: "没录完的视频无法恢复")
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.clips.isEmpty && rig.asked == ["恢复没录完的视频？", "没录完的视频无法恢复"])
    }
    @Test func 封装好了没存的_不说最后几秒缺失_删除就删掉() async throws {
        try await leave(2)
        rig.press("delete", on: "恢复没录完的视频？")
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.fakes.prompts.asked[0].detail == "录了 00:02，没有保存。" && rig.clips.isEmpty && rig.results.isEmpty)
    }
    /// 存走后结果窗还开着就意外退出：没有可问的，但那份暂存要清掉。
    @Test func 存走了没来得及删的_下次启动悄悄清掉() async throws {
        try await rig.finished().saveNow()
        let next = try Rig(), home = try next.fakes.folders.make(.recovery, for: next.id), probe = ResumeProbe(preferences: next.fakes.vault.preferences(next.id, version: 1)) { next.fakes.folders.existing($0, of: next.id) }
        #expect(!RecordVideo.wantsResume(probe))
        try FileManager.default.removeItem(at: home)
        try FileManager.default.copyItem(at: try #require(rig.fakes.folders.existing(.recovery, of: rig.id)), to: home)
        #expect(next.clips.count == 1 && RecordVideo.wantsResume(probe))
        _ = try await next.bench.runtime.activate(next.id).0.perform(Invocation(action: RecordVideo.recover, source: .resume))
        #expect(next.clips.isEmpty && next.asked.isEmpty && next.results.isEmpty && !RecordVideo.wantsResume(probe))
    }
    @Test func 正在录的不算() async throws {
        let task = try await rig.record()
        try await rig.bench.run(RecordVideo.recover, from: .search)
        #expect(rig.asked == ["没有没录完的视频"])
        await rig.session.stop()
        _ = await task.value
    }

    // MARK: 设置页

    @Test func 设置页写几个多大_关着先去开启() async throws {
        let context = rig.bench.settingsContext(for: rig.id)
        defer { context.close() }
        #expect(UnfinishedRow.usage(context).count == 0)
        let empty = Offscreen.host(UnfinishedRow(context), width: 600)
        #expect(empty.find("record.recover") == nil)
        try await leave(1)
        #expect(UnfinishedRow.usage(context).count == 1 && UnfinishedRow.usage(context).bytes > 0)
        let row = Offscreen.host(UnfinishedRow(context), width: 600)
        #expect(row.find("record.recover") != nil)
        try await rig.bench.runtime.disable([rig.id])
        await UnfinishedRow.recover(context)
        #expect(rig.fakes.reveal.targets == [.component("record.video")] && rig.asked.isEmpty)
    }
    /// 真的路由放不放行由路由自己的测试管，这里只看发起了什么、失败怎么说。
    @Test func 开着就发起恢复_失败说原因_说过的与取消的不重复() async throws {
        let center = Center(rig.bench.router.catalog), (owner, end) = rig.bench.ledger.hostLease(), fakes = rig.fakes, id = rig.id
        let context = SettingsContext(component: id, preferences: fakes.vault.preferences(id, version: 1), prompts: fakes.prompts.service(for: owner), reveal: fakes.reveal.service(for: owner),
                                      permissions: fakes.permissions.service(for: owner, component: id), shortcuts: fakes.shortcuts.service(for: owner, component: id), center: center, host: rig.bench.runtime,
                                      folder: { fakes.folders.existing($0, of: id) }, services: ComponentContext(owner: owner) { _ in nil }, onClose: end)
        defer { context.close() }
        await UnfinishedRow.recover(context)
        #expect(center.calls.map(\.action) == [RecordVideo.recover] && center.calls[0].source == .settings && rig.asked.isEmpty && fakes.reveal.targets.isEmpty)
        for error in [ActionError.failed(.file, "无法创建数据目录"), .failed(.told, "说过了"), .cancelled] {
            center.result = .failure(error)
            await UnfinishedRow.recover(context)
        }
        #expect(center.calls.count == 4 && rig.asked == ["无法创建数据目录"] && fakes.prompts.asked[0].buttons.map(\.title) == ["关闭"])
    }
    @Test func 倒计时读写服务的那一份() throws {
        let bench = Bench(plugin: "record", RecordControls.self), live = bench.addLiveCapture()
        live.countdown = .five
        let context = bench.settingsContext(for: "record.controls")
        defer { context.close() }
        let row = Offscreen.host(CountdownRow(context), width: 600), menu = try #require(row.find("record.countdown"))
        #expect("\(menu.value ?? "")".contains("5 秒"))
    }
}
/// 只记下发起了什么，答案由测试给。
@MainActor private final class Center: CommandCenter {
    let catalog: Catalog, changes = ChangeSignal()
    var calls: [Invocation] = [], result: Result<Content, ActionError> = .success(.empty)
    var sessions: [Session] { [] }
    init(_ catalog: Catalog) { self.catalog = catalog }
    func availability(of action: ActionID, kind: Content.Kind?, from entry: EntryID) -> ActionError? { nil }
    func actions(for kind: Content.Kind, target: ScreenTarget?, from entry: EntryID) -> [ActionDescriptor] { [] }
    func start(_ call: Invocation) throws(ActionError) -> Task<Result<Content, ActionError>, Never> { calls.append(call); return Task { [result] in result } }
    func control(_ control: SessionControl, session: InvocationID) {}
    func cancel(_ session: InvocationID) {}
}
private final class Job: WorkJob {
    var state: WorkState { .running }
    @MainActor func pause() {}
    @MainActor func resume() {}
    func turn() async throws(ActionError) {}
    func take(_ lane: WorkLane, bytes: Int) async throws(ActionError) -> Hold { throw .cancelled }
    func offer(_ lane: WorkLane, bytes: Int) throws(ActionError) -> Hold? { Ledger().hold(label: "帧", for: Ledger().host) }
    func finish() {}
}
