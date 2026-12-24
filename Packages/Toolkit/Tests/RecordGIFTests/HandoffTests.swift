import Contracts
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordGIF
@testable import RecordVideo
import Testing
import ToolkitTestSupport

/// 两个真的组件、真的路由：视频与动图互相切换，视频转成动图。
@MainActor @Suite(.serialized) struct 与录屏交接 {
    let bench = Bench([PluginManifest(id: "record", title: "录制", components: [RecordVideo.manifest, RecordControls.manifest, RecordGIF.manifest])], types: [RecordVideo.self, RecordControls.self, RecordGIF.self], grace: .seconds(3))
    let live: FakeLiveCapture, fakes: HostFakes, work: any Workload
    init() throws {
        VideoResult.makeWindow = { view, _ in Headless(view) }; GIFResult.makeWindow = { view, _ in Headless(view) }
        live = bench.addLiveCapture(); fakes = bench.addHostServices(); _ = bench.addWorkload()
        work = try #require(bench.capabilities.service(.workload, for: bench.ledger.host))
        try bench.runtime.enable(["record.video", "record.gif"])
    }
    private func items(_ plan: LivePlan) -> [String] { plan.items.flatMap { item in switch item { case .segment(_, let options, let selected): options.map { $0.title + ($0.id == selected ? "*" : "") }; case .button(_, let title, _): [title] } } }

    @Test func 准备条上来回切_位置带着走_共用的键管得到() async throws {
        #expect(bench.router.catalog.conflicts.isEmpty)
        let first = try bench.router.start(Invocation(action: RecordVideo.start, source: .menu, target: FakeLiveCapture.region))
        #expect(await eventually { live.plans.count == 1 && live.isPreparing } && items(live.plans[0]) == ["视频*", "动图"])
        live.leave("record.gif.start")
        #expect(await first.value.isSuccess)
        #expect(await eventually { live.plans.count == 2 && live.isPreparing } && live.plans[1].title == "录动图" && live.plans[1].target == FakeLiveCapture.region && items(live.plans[1]) == ["视频", "动图*", "打开视频…"])
        live.leave("record.video.start")
        #expect(await eventually { live.plans.count == 3 && live.isPreparing } && live.plans[2].title == "录屏" && live.plans[2].target == FakeLiveCapture.region)
        live.leave("record.gif.start")
        #expect(await eventually { live.plans.count == 4 && live.isPreparing })
        live.begin()
        #expect(await eventually { bench.router.sessions.last?.status != nil })
        live.session!.send(at: 1)
        try await bench.run("record.pause", from: .hotkey)
        #expect(await eventually { bench.router.sessions.last?.status?.paused == true })
        try await bench.run("record.pause", from: .hotkey)
        #expect(await eventually { live.session!.state == .running })
        live.session!.send(at: 2)
        try await bench.run("record.stop", from: .hotkey)
        #expect(await soon { bench.instance(RecordGIF.self)?.results.count == 1 } && bench.instance(RecordVideo.self)?.results.isEmpty == true && bench.failures.isEmpty)
    }
    @Test func 视频转成动图_关掉视频窗也照样能导_录屏停用不影响() async throws {
        let task = try bench.router.start(Invocation(action: RecordVideo.start, source: .menu))
        #expect(await eventually { live.isPreparing })
        live.begin()
        #expect(await eventually { bench.router.sessions.last?.status != nil })
        for time in [0.5, 1, 2] { live.session!.send(at: time); try await Task.sleep(for: .milliseconds(20)) }
        await live.session!.stop()
        #expect(await task.value.isSuccess)
        let video = try #require(bench.instance(RecordVideo.self)?.results.first)
        #expect(video.view!.names.prefix(3) == ["放弃", "转成动图", "保存…"])
        video.view!.press("转成动图")
        #expect(await soon { bench.instance(RecordGIF.self)?.results.count == 1 })
        try await bench.runtime.disable(["record.video"])
        let gif = bench.instance(RecordGIF.self)!.results[0]
        try await gif.saveNow()
        #expect(try Decoded(Data(contentsOf: gif.savedURL!))?.count == 20)
        try await bench.runtime.disable(["record.gif"])
        #expect(bench.ledger.entries().isEmpty)
    }
    /// 从菜单或快捷键停下、一帧都没写成、再点「重新录」：第二遍照样要能从那里停。
    @Test(arguments: [RecordVideo.start, RecordGIF.start]) func 从快捷键停下后重新录_第二遍也停得了(action: ActionID) async throws {
        // 别处把画面的额度占满了：帧来了，一张也没写成。
        let other = try work.begin("占满额度", .foreground), full = try #require(try other.offer(.videoFrames, bytes: WorkLane.videoFrames.maxBytes))
        fakes.prompts.answer = { $0.title == "没有录到画面" ? Answer(button: "again") : nil }
        let task = try bench.router.start(Invocation(action: action, source: .menu))
        #expect(await eventually { live.isPreparing })
        live.begin()
        #expect(await eventually { bench.router.sessions.last?.status != nil })
        try await bench.run("record.stop", from: .hotkey)
        #expect(await soon { live.plans.count == 2 && live.isPreparing })
        full.release(); other.finish()
        live.begin()
        let second = try #require(live.session)
        #expect(await eventually { second.attached != nil })
        second.send(at: 1)
        await withKnownIssue("路由记下的「正在收尾」只进不出，「重新录」用的又是同一次调用；路由支持重新开始后删掉这层标注") {
            #expect(bench.router.sessions.last?.isFinishing == false)
            try await bench.run("record.stop", from: .hotkey)
            #expect(await eventually { second.state != .running })
        }
        await second.stop()   // 控制条这条路一直走得通
        #expect(await task.value.isSuccess)
        #expect((bench.instance(RecordVideo.self)?.results.count ?? 0) + (bench.instance(RecordGIF.self)?.results.count ?? 0) == 1)
    }
}
