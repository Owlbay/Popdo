import Contracts
import CoreMedia
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordVideo
import Testing
import ToolkitTestSupport

/// 动图组件的样子：只有两个入口面上的动作。
@MainActor private final class FakeGIF: Component {
    nonisolated static let manifest = ComponentManifest(id: "record.gif", title: "动图", enabledByDefault: false, actions: [
        ActionDescriptor(id: "record.gif.start", title: "录动图", usesTarget: true, entries: [.menu, .livePrep], onRepeat: .reveal, controls: [.finish], entryTitles: [.livePrep: "动图"]),
        ActionDescriptor(id: "record.gif.convert", title: "转成动图", symbol: "photo.stack", accepts: [.video, .file], entries: [.resultPanel, .intake]),
    ], surfaces: [.livePrep])
    static var calls: [Invocation] = []
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { Self.calls.append(call); return .empty }
    func shutdown() async throws(ActionError) {}
}
/// 真的路由，动图是替身。
@MainActor @Suite(.serialized) struct 真的路由 {
    let bench = Bench(plugin: "record", RecordVideo.self, RecordControls.self, FakeGIF.self), live: FakeLiveCapture, fakes: HostFakes
    init() throws {
        VideoResult.makeWindow = { view, _ in Headless(view) }
        live = bench.addLiveCapture(); fakes = bench.addHostServices(); _ = bench.addWorkload()
        try bench.runtime.enable(["record.video", "record.gif"]); FakeGIF.calls = []
    }
    @Test func 公共部分的两个键管着录屏_真的路由交接() async throws {
        let task = try bench.router.start(Invocation(action: RecordVideo.start, source: .menu))
        #expect(await eventually { live.isPreparing })
        #expect(live.plans[0].items.count == 1)
        live.begin()
        #expect(await eventually { bench.router.sessions.last?.status != nil })
        live.session!.send(at: 1)
        try await bench.run("record.pause", from: .hotkey)
        #expect(await eventually { bench.router.sessions.last?.status?.paused == true })
        try await bench.run("record.pause", from: .hotkey)
        #expect(await eventually { live.session!.state == .running })
        try await bench.run("record.stop", from: .hotkey)
        #expect(await task.value.isSuccess)
        let result = try #require(bench.instance(RecordVideo.self)?.results.first)
        #expect(result.names == ["放弃", "转成动图", "保存…", "播放"])
        result.view?.press("转成动图")
        #expect(await eventually { FakeGIF.calls.count == 1 } && FakeGIF.calls[0].source == .resultPanel)
        let again = try bench.router.start(Invocation(action: RecordVideo.start, source: .menu, target: FakeLiveCapture.region))
        #expect(await eventually { live.isPreparing })
        live.leave("record.gif.start")
        #expect(await again.value.isSuccess)
        #expect(await eventually { FakeGIF.calls.count == 2 } && FakeGIF.calls[1].target == FakeLiveCapture.region)
    }
    @Test func 启动后自动询问_设置页也能发起() async throws {
        let library = ClipLibrary(try fakes.folders.make(.recovery, for: "record.video"))
        let id = try library.begin(LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), FakeLiveCapture.region, hasAudio: false)
        try Data("坏的".utf8).write(to: library.movie(id))
        try await bench.run(RecordVideo.recover, from: .resume)
        #expect(fakes.prompts.asked.map(\.title) == ["没录完的视频无法恢复"] && fakes.prompts.asked[0].icon?.tone == .failure)
        let context = bench.settingsContext(for: "record.video")
        defer { context.close() }
        await UnfinishedRow.recover(context)
        #expect(fakes.prompts.asked.count == 2)
    }
    @Test func 设置页开着时点恢复会问_失败说原因() async throws {
        let library = ClipLibrary(try fakes.folders.make(.recovery, for: "record.video")), geometry = LiveGeometry(width: 120, height: 80, scale: 2, fps: 30)
        let id = try library.begin(geometry, FakeLiveCapture.region, hasAudio: false)
        let writer = try await ClipWriter(url: library.movie(id), geometry: geometry, sources: { [] }, job: Quiet(), room: { nil }) { _ in }
        for index in 0...10 { writer.video(LiveFrame(buffer: FakeLiveSession.pixels(width: 120, height: 80), time: CMTime(value: CMTimeValue(index), timescale: 10))) }
        _ = try await writer.finish(at: .seconds(1))
        let context = bench.settingsContext(for: "record.video")
        defer { context.close() }
        await UnfinishedRow.recover(context)
        #expect(fakes.prompts.asked.map(\.title) == ["恢复没录完的视频？"])
        fakes.folders.error = .failed(.file, "无法创建数据目录")
        await UnfinishedRow.recover(context)
        #expect(fakes.prompts.asked.map(\.title) == ["恢复没录完的视频？", "无法创建数据目录"] && fakes.prompts.asked[1].icon?.tone == .failure)
        fakes.folders.error = nil
        library.markSaved(id)   // 从 .resume 走真的路由，悄悄清掉
        try await bench.run(RecordVideo.recover, from: .resume)
        let folder = try fakes.folders.make(.recovery, for: "record.video")
        #expect(fakes.prompts.asked.count == 2 && ClipLibrary.isEmpty(folder))
    }
}
private final class Quiet: WorkJob {
    var state: WorkState { .running }
    @MainActor func pause() {}
    @MainActor func resume() {}
    func turn() async throws(ActionError) {}
    func take(_ lane: WorkLane, bytes: Int) async throws(ActionError) -> Hold { throw .cancelled }
    func offer(_ lane: WorkLane, bytes: Int) throws(ActionError) -> Hold? { Ledger().hold(label: "帧", for: Ledger().host) }
    func finish() {}
}
