import Contracts
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordGIF
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 录动图 {
    private let rig: Rig
    init() throws { rig = try Rig() }

    @Test func 清单与登记() {
        let manifest = RecordGIF.manifest, actions = Dictionary(uniqueKeysWithValues: manifest.actions.map { ($0.id, $0) })
        let start = actions[RecordGIF.start]!, convert = actions[RecordGIF.convert]!, openFile = actions[RecordGIF.openFile]!
        #expect(!manifest.enabledByDefault && manifest.background == nil && manifest.title == "动图" && manifest.summary == "无声，最长 30 秒" && rig.bench.router.catalog.conflicts.isEmpty)
        #expect(start.title == "录动图" && start.permissions == [.screenCapture] && start.usesTarget && start.onRepeat == .reveal && start.controls == [.reveal, .pause, .resume, .finish])
        #expect(start.effects == [.capturesScreen, .startsLiveCapture, .writesFile])   // 没有收音
        #expect(convert.title == "转成动图" && convert.accepts == [.video, .file] && convert.effects.isEmpty && convert.permissions.isEmpty && convert.entries == [.resultPanel, .intake, .service])
        #expect(openFile.title == "视频转成动图…" && openFile.permissions.isEmpty && openFile.entries == [.menu, .search, .hotkey, .livePrep] && openFile.entryTitles[.livePrep] == "打开视频…")
        for action in [convert, openFile] { #expect(!action.requires.contains(Capability.liveCapture.id) && action.onRepeat == .startAnother) }
        #expect(rig.bench.runtime.liveInstance(of: rig.id) == nil)   // 没用过就没有实例
    }
    /// 系统服务只放这一个进来；交来的是用户自己的文件，照拖进来的一样开窗，不改动它。
    @Test func 系统服务交来视频_开窗转换_别的动作进不来() async throws {
        for action in RecordGIF.manifest.actions {
            let kinds = Content.Kind.allCases.filter { rig.bench.router.availability(of: action.id, kind: $0, from: .service) == nil }
            #expect(Set(kinds) == (action.id == RecordGIF.convert ? [.video, .file] : []), "\(action.id)")
        }
        let url = try await rig.movie(), before = try Data(contentsOf: url), file = FileRef(url, grant: .service)
        for (index, input) in [Content.video(file), .file(file)].enumerated() {
            #expect(try await rig.bench.router.start(Invocation(action: RecordGIF.convert, source: .service, input: input)).value.isSuccess)
            #expect(rig.results.count == index + 1)
        }
        #expect(try Data(contentsOf: url) == before && rig.clips.isEmpty)
        try await rig.bench.runtime.disable([rig.id])
        #expect(rig.bench.runtime.admission(of: rig.id) != nil && rig.bench.router.availability(of: RecordGIF.convert, kind: .video, from: .service) == .disabled(rig.id))
    }
    /// 没有录屏组件时：没有「视频｜动图」，仍能打开视频；不要声音。
    @Test func 准备条要什么() async throws {
        let task = try await rig.prepare(), plan = rig.live.plans[0]
        #expect(plan.title == "录动图" && plan.startTitle == "开始" && plan.modes == [.display, .window, .region] && plan.audio.isEmpty && plan.countsDown && plan.note == nil)
        #expect(plan.frame.fps == 15 && plan.frame.pixelFormat == .video420 && plan.frame.maxLongEdge == 1920 && plan.frame.showsCursor)
        guard plan.items.count == 1, case .button(let id, "打开视频…", _) = plan.items[0] else { Issue.record("少了「打开视频…」"); return }
        #expect(id == "record.gif.openFile" && plan.refusal(LiveGeometry(width: 12_000, height: 8000, scale: 2, fps: 15)) == "范围太大，缩小后再录")
        rig.live.cancel()
        #expect(await task.value.error == .cancelled)
        #expect(rig.clips.isEmpty && rig.bench.ledger.entries().isEmpty && rig.live.occupancy == nil)
    }
    @Test func 录屏开着才有分段_切过去带着位置_这一次就此结束() async throws {
        rig.handoff.offers[.livePrep] = [ActionDescriptor(id: "record.video.start", title: "录屏", usesTarget: true, entryTitles: [.livePrep: "视频"])]
        let task = try await rig.prepare(target: FakeLiveCapture.region)
        guard case .segment(_, let options, let selected)? = rig.live.plans[0].items.first else { Issue.record("没有分段"); return }
        #expect(options.map(\.title) == ["视频", "动图"] && selected == "record.gif.start" && rig.live.plans[0].items.count == 2)
        let gate = Gate()
        rig.handoff.answer = { await gate.wait(); return nil }
        rig.live.leave("record.video.start")
        #expect(await task.value.isSuccess)   // 不等对方录完
        #expect(await eventually { rig.handoff.calls.count == 1 })
        #expect(rig.handoff.calls[0].action == "record.video.start" && rig.handoff.calls[0].entry == .livePrep && rig.handoff.calls[0].target == FakeLiveCapture.region)
        #expect(rig.clips.isEmpty && rig.bench.router.sessions.isEmpty)
        gate.open()
    }
    @Test func 从选区转来_带上位置_说明不含标注() async throws {
        let task = try await rig.prepare(from: .selectionToolbar, target: FakeLiveCapture.region)
        #expect(rig.live.plans[0].target != nil && rig.live.plans[0].note == "不含刚才的标注和遮挡")
        rig.live.cancel()
        #expect(await task.value.error == .cancelled)
    }
    @Test func 准备条上打开视频_不录() async throws {
        let url = try await rig.movie()
        rig.fakes.files.onPick = { _ in url }
        let task = try await rig.prepare()
        rig.live.leave("record.gif.openFile")
        #expect(await task.value.isSuccess)
        #expect(await soon { rig.results.count == 1 } && rig.live.occupancy == nil && rig.live.session == nil && rig.clips.isEmpty)
    }

    /// 完成标准 1：录屏组件关着，直接录 5 秒。
    @Test func 录5秒_停止后开窗_导出的时长帧率循环都对() async throws {
        let task = try await rig.prepare()
        #expect(rig.bench.router.sessions[0].status == nil)
        rig.live.begin()
        #expect(await eventually { rig.bench.router.sessions[0].status != nil })
        let session = rig.session
        #expect(session.frameStyle == .solid && session.audio.isSilent && rig.bar.names == ["暂停", "放弃", "停止"] && rig.bar.content.limit == .seconds(30) && rig.bar.texts.contains { $0.hasSuffix("/ 30 秒") })
        #expect(rig.component.unsaved.map(\.title) == ["录动图"] && rig.component.unsaved[0].detail?.hasPrefix("录制中，已录 00:0") == true)
        // 送得比真的录快得多，帧太密会被当成处理不过来而停下。
        for step in 1...10 { session.send(Material.frame(120, 80, luma: UInt8(40 + step * 15)), at: Double(step) / 2); try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(30))
        rig.bar.press("停止")
        #expect(await task.value.isSuccess)
        let result = try #require(rig.results.first)
        #expect(result.headless?.shows == 1 && result.view?.toast == nil && rig.live.occupancy == nil && rig.asked.isEmpty && rig.clips.count == 1)
        #expect(result.player?.isMuted == true && abs(result.video.duration / .seconds(1) - 5) < 0.1 && result.range == .zero..<result.video.duration)
        #expect(rig.component.unsaved.map(\.detail) == ["00:05，未保存"] && rig.bench.router.sessions.isEmpty && rig.bench.failures.isEmpty)
        try await result.saveNow()
        let gif = try #require(Decoded(try Data(contentsOf: rig.fakes.files.saved[0])))
        #expect(abs(gif.count - 50) <= 1 && abs(gif.seconds - 5) <= 0.1 && gif.delays[0] == 0.1 && gif.loops == 0 && (gif.width, gif.height) == (120, 80))
        #expect(gif.gray(40) > gif.gray(10) + 40)
    }
    /// 完成标准 1：录至上限。
    @Test func 录到30秒自动停_说一声_多出来的不要() async throws {
        let task = try await rig.record(20)
        rig.session.send(at: 29.9)
        rig.session.send(at: 30); rig.session.send(at: 30.1)
        #expect(await task.value.isSuccess)
        let result = try #require(rig.results.first)
        #expect(result.view?.texts.contains("到 30 秒，自动停止") == true && rig.asked.isEmpty)
        #expect(result.video.duration <= .seconds(30) && result.video.duration > .seconds(29.9))
        try await result.saveNow()
        let gif = try #require(Decoded(try Data(contentsOf: rig.fakes.files.saved[0])))
        #expect(gif.seconds < 30.001 && gif.seconds > 29.8)
    }
    /// VID-07：没封好的少了最后一两秒，用户自己停的也要说。
    @Test func 没有封好_动图窗里说最后几秒可能缺失() async throws {
        let task = try await rig.record()
        // 一直送到头一个分片落盘，否则什么也交不出来；机器忙时会丢几帧，所以不能只送固定的几帧。
        let library = ClipLibrary(try rig.fakes.folders.make(.cache, for: rig.id))
        var time = 1.0
        while time < 25, await library.scan().clips.isEmpty { time += 0.5; rig.session.send(at: time); try await Task.sleep(for: .milliseconds(20)) }
        // 换成一份副本：之后封的是原来那份，交出去的就停在这一刻，与封装超时一样。
        let movie = try #require(await library.scan().clips.first).url, copy = movie.deletingLastPathComponent().appending(path: "x")
        try FileManager.default.copyItem(at: movie, to: copy)
        #expect(rename(copy.path, movie.path) == 0)
        rig.session.send(at: time + 1)
        await rig.session.stop()
        #expect(await task.value.isSuccess && rig.asked.isEmpty)
        let result = try #require(rig.results.first)
        #expect(result.video.duration < .seconds(time + 1), "\(result.video.duration)")
        #expect(result.headless?.shows == 1 && result.view?.texts.contains("最后几秒可能缺失") == true)
    }
    /// 画面不动时系统一帧都不送，不能指望帧来提醒。
    @Test func 画面不动也会到时停下_暂停的不算() async throws {
        let task = try await rig.record(28.5)   // 时间是真的在走，留够余量
        rig.bar.press("暂停")
        #expect(await eventually { rig.session.state == .paused(.byUser) })
        #expect(rig.bench.router.sessions[0].status?.paused == true)
        try await Task.sleep(for: .milliseconds(1800))
        #expect(rig.session.state == .paused(.byUser))
        rig.bar.press("继续")
        #expect(await task.value.isSuccess)
        #expect(rig.results.first?.view?.texts.contains("到 30 秒，自动停止") == true)
    }

    /// CTL-05。
    @Test func 重复停止只开一扇窗_旧编号不起作用() async throws {
        let task = try await rig.record(), id = rig.bench.router.sessions[0].id, component = rig.component
        component.control(.finish, session: InvocationID()); component.control(.pause, session: InvocationID())
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.session.state == .running)
        component.control(.finish, session: id); component.control(.finish, session: id); rig.bar.press("停止"); rig.session.end(.locked)
        #expect(await task.value.isSuccess)
        #expect(rig.results.count == 1)
    }
    @Test func 录制中再按一次_回到控制条() async throws {
        let task = try await rig.record()
        _ = try await rig.bench.router.start(Invocation(action: RecordGIF.start, source: .hotkey)).value
        #expect(rig.session.reveals == 1 && rig.live.plans.count == 1)
        await rig.session.stop()
        _ = await task.value
    }
    /// GIF-01 沿用 VID-01。
    @Test func 取景变了_先停下_重新预览后继续_不确认就停() async throws {
        let task = try await rig.record()
        rig.session.changeFraming()
        #expect(rig.bar.content.phase == .reframed("分辨率变了") && rig.session.frameStyle == .dashed)
        rig.bar.press("重新预览")
        #expect(await eventually { rig.session.state == .running } && rig.bar.content.phase == .recording)
        rig.session.changeFraming(); rig.session.confirms = false
        rig.bar.press("重新预览")
        #expect(await task.value.isSuccess)
        #expect(rig.results.count == 1)
    }
    @Test func 放弃要先问_问的时候照常录() async throws {
        let task = try await rig.record(2)
        rig.bar.press("放弃")
        #expect(await eventually { rig.asked == ["放弃这段录制？"] })
        #expect(rig.fakes.prompts.asked[0].buttons.map(\.title) == ["放弃", "继续录制"] && rig.fakes.prompts.asked[0].detail?.wholeMatch(of: /已录 00:0\d，放弃后无法找回。/) != nil)
        #expect(rig.fakes.prompts.asked[0].buttons.map(\.role) == [.destructive, .primary] && rig.fakes.prompts.asked[0].escape?.id == "keep")
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.session.state == .running)
        rig.press("discard", on: "放弃这段录制？")
        rig.bar.press("放弃")
        #expect(await task.value.error == .cancelled)
        #expect(rig.clips.isEmpty && rig.results.isEmpty && rig.bench.ledger.entries().isEmpty)
    }
    @Test(arguments: [(LiveEnding.Reason.targetClosed, "窗口关闭，录制停了"), (.locked, "屏幕已锁定，录制停了"), (.sleeping, "电脑睡眠，录制停了"), (.permissionRevoked, "录屏权限被关闭，录制停了"), (.displayRemoved, "显示器断开，录制停了")])
    func 自己停下的先说清为什么(reason: LiveEnding.Reason, title: String) async throws {
        let gate = Gate(), task = try await rig.record(2)
        rig.fakes.prompts.window = gate
        rig.session.end(reason)
        #expect(await task.value.isSuccess)
        #expect(await eventually { rig.asked == [title] })
        let question = rig.fakes.prompts.asked[0]
        #expect(question.detail == "前 00:02 已保留。" && question.buttons.map(\.title) == ["放弃", "查看"] && rig.results.first?.headless == nil)
        // 画板 RecBroke：红色三角，「查看」是蓝的，Esc 也是它。
        #expect(question.icon?.symbol == "exclamationmark.triangle" && question.icon?.tone == .failure && question.buttons.map(\.role) == [.destructive, .primary] && question.escape?.id == "open")
        gate.open()
        #expect(await eventually { rig.results.first?.headless?.shows == 1 })
    }
    /// 收尾是动图自己的一份，录屏那条管不到它。
    @Test func 磁盘写满_停下说原因_换个位置存走已录的() async throws {
        let task = try await rig.record(4)
        rig.pressure.setFree(1000)
        rig.session.send(at: 5.5)
        #expect(await task.value.isSuccess)
        try #require(await soon { rig.asked == ["磁盘已满，录制停了"] })
        #expect(rig.fakes.prompts.asked[0].detail == "前 00:05 已保留。" && rig.fakes.prompts.asked[0].buttons.map(\.title) == ["放弃", "换个位置…"])
        rig.pressure.setFree(.max)   // 换的位置放得下
        #expect(await soon { rig.fakes.files.saved.count == 1 })
        let gif = try #require(Decoded(try Data(contentsOf: rig.fakes.files.saved[0])))
        #expect(gif.seconds > 5 && gif.seconds < 5.7 && rig.live.occupancy == nil)
    }
    @Test func 没有录到画面_问要不要重来() async throws {
        rig.live.nextStartError = .failed(.capture, "没有画面")
        rig.press("again", on: "没有录到画面")
        let task = try await rig.prepare(target: FakeLiveCapture.region)
        rig.live.begin()
        #expect(await soon { rig.live.plans.count == 2 })
        #expect(rig.live.plans[1].target == FakeLiveCapture.region && rig.clips.isEmpty)
        rig.live.cancel()
        #expect(await task.value.error == .cancelled)
        let question = rig.fakes.prompts.asked[0]
        #expect(question.detail == "开始后马上就停止了。" && question.icon?.tone == .failure && question.buttons.map(\.role) == [.cancel, .primary])
    }
    /// 录是录了，收尾却失败：片段已经没有，问的时候停用、退出都不能再说「录制中」，更不能等着这扇询问窗。
    @Test func 收尾失败_问的时候没有未保存的() async throws {
        let gate = Gate(), task = try await rig.record(2)
        rig.fakes.prompts.window = gate
        let recording = try #require(rig.component.unsaved.first)
        try FileManager.default.removeItem(at: try #require(rig.fakes.folders.existing(.cache, of: rig.id)))
        rig.bar.press("停止")
        #expect(await soon { rig.asked == ["没有录到画面"] })
        #expect(rig.fakes.prompts.asked[0].detail == "录制出错。")
        #expect(rig.component.unsaved.isEmpty && rig.results.isEmpty)
        // 停用时已经在存这一段的，当场知道没有了。
        var error: ActionError?
        let saving = Task { do throws(ActionError) { try await recording.save() } catch let caught { error = caught } }
        #expect(await eventually { error == .failed(.capture, "没有录到画面") })
        gate.open()
        await saving.value
        #expect(await task.value.isSuccess)
        #expect(rig.asked == ["没有录到画面"] && rig.bench.ledger.entries().isEmpty)
    }
    /// 按种类说原因，不认字：错误里换成别的字照样说得出整句，听着像原因却没有种类的不说。
    @Test(arguments: [ClipWriter.Failure.overloaded, .diskFull, .broken]) func 原因换了说法_照样说得出(_ failure: ClipWriter.Failure) async throws {
        let task = try await rig.prepare(), component = rig.component   // 停在准备条上，组件才在
        #expect(try await component.askAgain(FakeLiveCapture.region, .failed(failure == .diskFull ? .diskFull : .capture, "换了说法"), failure) == nil)
        #expect(try await component.askAgain(FakeLiveCapture.region, .failed(.capture, "录制出错"), nil) == nil)
        let why = [ClipWriter.Failure.overloaded: "处理不过来。", .diskFull: "磁盘已满。", .broken: "录制出错。"][failure]
        #expect(rig.fakes.prompts.asked.map(\.detail) == [why, "开始后马上就停止了。"])
        // 写入的一方报过故障，抛出来的却是存盘那一步的错：说存盘的。
        #expect(try await component.askAgain(FakeLiveCapture.region, .failed(.file, "换了说法"), failure) == nil)
        #expect(rig.fakes.prompts.asked.last?.detail == "存不到这里，换个文件夹。")
        rig.live.cancel()
        #expect(await task.value.error == .cancelled)
    }
    @Test(arguments: [(LiveFault.broken, "换了说法", "录制出错。"), (.systemAudio, "系统声音中断", "开始后马上就停止了。")])
    func 采集没开始_流断了才说原因(_ fault: LiveFault, _ text: String, _ detail: String) async throws {
        let task = try await rig.prepare()
        rig.live.nextStartError = .failed(.capture, text); rig.live.nextStartFault = fault
        rig.live.begin()
        #expect(await task.value.isSuccess)
        #expect(rig.asked == ["没有录到画面"] && rig.fakes.prompts.asked[0].detail == detail)
    }
    /// 一帧没写成就停了，写入器说得出为什么。
    @Test(arguments: [(false, "处理不过来。"), (true, "磁盘已满。")]) func 一帧没写成_说写入器停下的原因(_ isFull: Bool, _ detail: String) async throws {
        // 别处把画面的额度占满了。
        let work = try #require(rig.bench.capabilities.service(.workload, for: rig.bench.ledger.host)), other = try work.begin("占满额度", .foreground), full = try #require(try other.offer(.videoFrames, bytes: WorkLane.videoFrames.maxBytes))
        let task = try await rig.record(1)
        if isFull { rig.pressure.setFree(1000); rig.session.send(at: 5.5) } else { for time in stride(from: 1.2, through: 4, by: 0.2) { rig.session.send(at: time) } }
        #expect(await task.value.isSuccess)
        #expect(rig.asked == ["没有录到画面"] && rig.fakes.prompts.asked[0].detail == detail)
        full.release(); other.finish()
    }
    /// 不论先用到哪一个，包括只是转换一个文件。
    @Test(arguments: [true, false]) func 上次意外退出留下的_第一次用到时清掉(records: Bool) async throws {
        let folder = try rig.fakes.folders.make(.cache, for: rig.id)
        try FileManager.default.createDirectory(at: folder.appending(path: UUID().uuidString), withIntermediateDirectories: true)
        guard records else {
            #expect(try await rig.drop(try await rig.movie()).isSuccess)
            #expect(rig.results.count == 1 && rig.clips.isEmpty)
            return
        }
        let task = try await rig.prepare()
        #expect(rig.clips.isEmpty)
        rig.live.cancel()
        _ = await task.value
    }

    // MARK: 停用与退出

    @Test func 录制中停用_保存_停下并存走() async throws {
        let task = try await rig.record(2)
        rig.bench.answer(.save)
        try await rig.bench.runtime.disable([rig.id])
        #expect(await task.value.isSuccess)
        #expect(rig.fakes.files.saved.count == 1 && rig.clips.isEmpty && rig.bench.ledger.entries().isEmpty && rig.bench.runtime.liveInstance(of: rig.id) == nil)
    }
    @Test func 录制中停用_取消_照常录着() async throws {
        let task = try await rig.record()
        rig.bench.answer(nil)
        await #expect(throws: ActionError.cancelled) { try await rig.bench.runtime.disable([rig.id]) }
        #expect(rig.session.state == .running && rig.bench.runtime.admission(of: rig.id) == nil && rig.live.occupancy != nil && rig.clips.count == 1)
        rig.session.send(at: 1.5)
        await rig.session.stop()
        #expect(await task.value.isSuccess && rig.results.first?.isUnsaved == true)
    }
    /// 动图不做恢复，不留东西。
    @Test func 录制中停用_不保存_什么都不留() async throws {
        let task = try await rig.record(2)
        try await rig.bench.runtime.disable([rig.id])
        #expect(await task.value.error != nil)
        #expect(rig.clips.isEmpty && rig.bench.ledger.entries().isEmpty && rig.live.occupancy == nil)
    }
    @Test func 停在准备条上停用() async throws {
        let task = try await rig.prepare()
        try await rig.bench.runtime.disable([rig.id])
        #expect(await task.value.error != nil && rig.bench.ledger.entries().isEmpty && rig.live.occupancy == nil)
    }
}
