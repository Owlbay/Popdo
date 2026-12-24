import AppKit
import Contracts
import Foundation
import ImageIO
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
        VideoResult.makeWindow = { _, _ in Headless() }; GIFResult.makeWindow = { _, _ in Headless() }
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
        #expect(CGImageSourceCreateWithURL(gif.savedURL! as CFURL, nil).map(CGImageSourceGetCount) == 20)
        try await bench.runtime.disable(["record.gif"])
        #expect(bench.ledger.entries().isEmpty)
    }
    /// 从快捷键停下、一帧都没写成、点了「重新录」，又停在准备条上。
    /// - Returns: `free` 把占满的额度放开，第二遍才录得到。
    private func startAgain(_ action: ActionID) async throws -> (task: Task<Result<Content, ActionError>, Never>, free: () -> Void) {
        // 别处把画面的额度占满了：帧来了，一张也没写成。
        let other = try work.begin("占满额度", .foreground), full = try #require(try other.offer(.videoFrames, bytes: WorkLane.videoFrames.maxBytes))
        fakes.prompts.answer = { $0.title == "没有录到画面" ? Answer(button: "again") : nil }
        let task = try bench.router.start(Invocation(action: action, source: .menu))
        #expect(await eventually { live.isPreparing })
        live.begin()
        #expect(await eventually { bench.router.sessions.last?.status != nil })
        try await bench.run("record.stop", from: .hotkey)
        #expect(await soon { live.plans.count == 2 && live.isPreparing })
        return (task, { full.release(); other.finish() })
    }
    /// 第二遍照样要能从菜单或快捷键停。
    @Test(arguments: [RecordVideo.start, RecordGIF.start]) func 从快捷键停下后重新录_第二遍也停得了(action: ActionID) async throws {
        let (task, free) = try await startAgain(action)
        // 又停在准备条上了：停止没有可停的，回得去。
        let id = try #require(bench.router.sessions.last).id
        #expect(bench.router.sessions.last?.isFinishing == true && bench.router.canReveal(id))
        bench.router.control(.finish, session: id); bench.router.control(.reveal, session: id)
        #expect(live.isPreparing && live.reveals == 1)
        free()
        live.begin()
        let second = try #require(live.session)
        #expect(await eventually { second.attached != nil })
        second.send(at: 1)
        #expect(await eventually { bench.router.sessions.last?.isUnderway == true })
        try await bench.run("record.pause", from: .hotkey)
        #expect(await eventually { bench.router.sessions.last?.status?.paused == true } && second.state == .paused(.byUser))
        try await bench.run("record.pause", from: .hotkey)
        #expect(await eventually { second.state == .running && bench.router.sessions.last?.status?.paused == false })
        second.send(at: 2)
        for _ in 0..<2 { try await bench.run("record.stop", from: .hotkey) }
        #expect(await eventually { second.state == .ended(.stopped) } && second.stops == 1)   // 真在收尾了，再按不重复送
        await second.stop()   // 上面没停下来时也要能走完，不卡住整套
        #expect(await task.value.isSuccess)
        #expect((bench.instance(RecordVideo.self)?.results.count ?? 0) + (bench.instance(RecordGIF.self)?.results.count ?? 0) == 1)
    }
    /// 点了「开始」、首帧还没到（建流、问音源都可能很久）就按停止：当场作罢，不能照样录下去。重新录的那一遍也一样。
    @Test(arguments: [RecordVideo.start, RecordGIF.start], [false, true]) func 首帧之前按停止_当场作罢(action: ActionID, isAgain: Bool) async throws {
        let task: Task<Result<Content, ActionError>, Never>
        if isAgain { let again = try await startAgain(action); task = again.task; again.free() } else {
            task = try bench.router.start(Invocation(action: action, source: .menu))
            #expect(await eventually { live.isPreparing })
        }
        live.holdsStart = true
        live.begin()
        let session = try #require(live.session)
        #expect(await eventually { session.isStarting } && bench.router.sessions.last?.isFinishing == isAgain)
        try await bench.run("record.stop", from: .hotkey)
        let isStopped = await eventually { session.state == .ended(.stopped) }
        #expect(isStopped)
        if !isStopped { task.cancel(); await session.stop() }   // 没停下来时也要能走完，不卡住整套
        guard case .failure(.cancelled) = await task.value else { Issue.record("没有作罢"); return }
        #expect(live.occupancy == nil && bench.router.sessions.isEmpty && bench.failures.isEmpty)
        #expect(bench.instance(RecordVideo.self)?.results.isEmpty != false && bench.instance(RecordGIF.self)?.results.isEmpty != false)
    }
    @Test(arguments: [RecordVideo.start, RecordGIF.start]) func 收尾时停用_停干净_不留东西(action: ActionID) async throws {
        let id = try #require(bench.router.catalog.owner(of: action)), task = try bench.router.start(Invocation(action: action, source: .menu))
        #expect(await eventually { live.isPreparing })
        live.begin()
        #expect(await eventually { bench.router.sessions.last?.status != nil })
        live.session!.send(at: 1)
        try await bench.run("record.stop", from: .hotkey)
        #expect(bench.router.sessions.last?.isFinishing == true)
        try await bench.runtime.disable([id])
        _ = await task.value
        #expect(live.session!.state != .running && live.occupancy == nil && bench.router.sessions.isEmpty && bench.ledger.entries().isEmpty)
    }
    /// 准备条开着时再按同一个键、从别处「回到…」，都带回准备条；正弹着授权时不动。
    @Test(arguments: [RecordVideo.start, RecordGIF.start]) func 停在准备条上_带得回来(action: ActionID) async throws {
        let call = Invocation(action: action, source: .menu), task = try bench.router.start(call)
        #expect(await eventually { live.isPreparing } && bench.router.canReveal(call.id))
        bench.router.control(.reveal, session: call.id)
        try await bench.run(action, from: .hotkey)
        #expect(live.reveals == 2 && live.plans.count == 1)
        live.isAside = true
        bench.router.control(.reveal, session: call.id)
        #expect(live.reveals == 2 && !bench.router.canReveal(call.id))
        live.isAside = false
        live.begin()
        #expect(await eventually { bench.router.sessions.last?.status != nil })
        bench.router.control(.reveal, session: call.id)
        #expect(live.reveals == 2 && live.session!.reveals == 1 && bench.router.canReveal(call.id))   // 开始后带回的是控制条
        live.session!.send(at: 1)
        await live.session!.stop()
        #expect(await task.value.isSuccess && !bench.router.canReveal(call.id))
    }
}
/// 两种结果窗的替身：不显示。
private final class Headless: ResultPresenting {
    func show() {}
    func close() {}
}
private extension Result { var isSuccess: Bool { if case .success = self { true } else { false } } }
private extension NSView {
    var buttons: [NSButton] { ((self as? NSButton).map { [$0] } ?? []) + (isHidden ? [] : subviews.flatMap(\.buttons)) }
    var names: [String] { buttons.filter { !$0.isHidden }.compactMap { $0.accessibilityLabel().flatMap { $0.isEmpty ? nil : $0 } ?? $0.title } }
    func press(_ name: String) { buttons.first { ($0.accessibilityLabel() ?? "") == name || $0.title == name }!.performClick(nil) }
}
/// 等得久一点：真的在编码。
@MainActor private func soon(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<1000 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
    return condition()
}
