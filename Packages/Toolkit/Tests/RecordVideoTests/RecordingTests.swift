import Contracts
import CoreMedia
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordVideo
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 录屏 {
    private let rig: Rig
    init() throws { rig = try Rig() }

    @Test func 清单与登记() {
        let manifest = RecordVideo.manifest, start = manifest.actions.first { $0.id == RecordVideo.start }!
        #expect(!manifest.enabledByDefault && manifest.background == nil && rig.bench.router.catalog.conflicts.isEmpty)
        #expect(start.permissions == [.screenCapture] && start.usesTarget && start.onRepeat == .reveal && start.controls == [.reveal, .pause, .resume, .finish])
        #expect(start.effects == [.capturesScreen, .recordsAudio, .startsLiveCapture, .writesFile] && start.failureTitle == "录屏")
        #expect(RecordControls.manifest.isShared && RecordControls.manifest.actions.map(\.role) == [.control(.pause), .control(.finish)])
        #expect(rig.bench.runtime.liveInstance(of: rig.id) == nil)   // 没用过就没有实例
    }
    @Test func 准备条要什么_两路声音都给开关_三种取景_有倒计时() async throws {
        let task = try await rig.prepare(), plan = rig.live.plans[0]
        #expect(plan.title == "录屏" && plan.startTitle == "开始" && plan.modes == [.display, .window, .region] && plan.audio == [.system, .microphone] && plan.countsDown)
        #expect(plan.frame.fps == 30 && plan.frame.pixelFormat == .video420 && plan.frame.maxLongEdge == nil && plan.items.isEmpty && plan.note == nil)
        #expect(plan.refusal(LiveGeometry(width: 6016, height: 3384, scale: 2, fps: 30)) == nil && plan.refusal(LiveGeometry(width: 12_000, height: 8000, scale: 2, fps: 30)) == "范围太大，缩小后再录")
        rig.live.cancel()
        #expect(await task.value.error == .cancelled)
        #expect(rig.clips.isEmpty && rig.bench.ledger.entries().isEmpty && rig.live.occupancy == nil)
    }
    @Test func 从选区转来_带上位置_说明不含标注() async throws {
        let task = try await rig.prepare(from: .selectionToolbar, target: FakeLiveCapture.region)
        #expect(rig.live.plans[0].target != nil && rig.live.plans[0].note == "不含刚才的标注和遮挡")
        rig.live.cancel()
        #expect(await task.value.error == .cancelled)
    }
    @Test func 动图开着才有分段_切过去带着位置_这一次就此结束() async throws {
        rig.handoff.offers[.livePrep] = [ActionDescriptor(id: "record.gif.openFile", title: "视频转成动图…"),
                                         ActionDescriptor(id: "record.gif.start", title: "录动图", usesTarget: true, entryTitles: [.livePrep: "动图"])]
        let task = try await rig.prepare(target: FakeLiveCapture.region)
        guard case .segment(_, let options, let selected)? = rig.live.plans[0].items.first else { Issue.record("没有分段"); return }
        #expect(options.map(\.title) == ["视频", "动图"] && selected == "record.video.start" && rig.live.plans[0].items.count == 1)
        rig.live.leave("record.gif.start")
        #expect(await task.value.isSuccess)
        #expect(await eventually { rig.handoff.calls.count == 1 })
        #expect(rig.handoff.calls[0].action == "record.gif.start" && rig.handoff.calls[0].entry == .livePrep && rig.handoff.calls[0].target == FakeLiveCapture.region)
        #expect(rig.clips.isEmpty && rig.bench.router.sessions.isEmpty)
    }

    /// 首次报告即「已经开始」：在首帧之后，不在准备时。
    @Test func 首帧写进去才算开始_停止后开一扇结果窗() async throws {
        let task = try await rig.prepare()
        #expect(rig.bench.router.sessions[0].status == nil)
        rig.live.begin()
        #expect(await eventually { rig.bench.router.sessions[0].status != nil })
        let session = rig.session
        #expect(session.state == .running && rig.bench.router.sessions[0].status?.clock?.runningSince != nil && session.frameStyle == .solid)
        #expect(rig.bar.names == ["暂停", "放弃", "停止"] && rig.clips.count == 1)
        #expect(rig.component.unsaved.map(\.title) == ["录屏"] && rig.component.unsaved[0].detail?.hasPrefix("录制中，已录 00:0") == true)
        await rig.feed(to: 2)
        rig.bar.press("停止")
        #expect(await task.value.isSuccess)
        let result = try #require(rig.results.first)
        #expect(rig.results.count == 1 && result.headless?.shows == 1 && session.stops >= 1 && rig.live.occupancy == nil && rig.asked.isEmpty)
        #expect(result.clip.lasts(2) && result.clip.isWhole && (result.clip.width, result.clip.height) == (120, 80))
        #expect(rig.component.unsaved.map(\.detail) == ["00:02，未保存"])
        #expect(rig.bench.ledger.entries().map(\.label) == ["未保存的录制"] && rig.bench.ledger.entries()[0].bytes == Int(result.clip.bytes))
        #expect(rig.bench.router.sessions.isEmpty && rig.bench.failures.isEmpty)
    }
    /// CTL-05。停止按钮、菜单、快捷键、被动结束可能同时到。
    @Test func 重复停止只收尾一次_旧编号不起作用() async throws {
        let task = try await rig.record(), id = rig.bench.router.sessions[0].id, component = rig.component
        component.control(.finish, session: InvocationID())
        component.control(.pause, session: InvocationID())
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.session.state == .running)
        component.control(.finish, session: id); component.control(.finish, session: id); rig.bar.press("停止"); rig.session.end(.locked)
        #expect(await task.value.isSuccess)
        #expect(rig.results.count == 1)
        let again = try await rig.record(), second = rig.session
        component.control(.finish, session: id)   // 上一次的
        try await Task.sleep(for: .milliseconds(20))
        #expect(second.state == .running)
        await second.stop()
        #expect(await again.value.isSuccess && rig.results.count == 2)
    }
    @Test func 再按一次回到控制条_不另开一个() async throws {
        let task = try await rig.record()
        try await rig.bench.run(RecordVideo.start)
        #expect(rig.session.reveals == 1 && rig.live.plans.count == 1)
        await rig.session.stop()
        _ = await task.value
    }
    @Test func 暂停与继续_各报一次_黄框改虚线() async throws {
        let task = try await rig.record(audio: LiveAudio(system: "全部应用", microphone: "话筒")), id = rig.bench.router.sessions[0].id
        #expect(rig.bar.content.audio == rig.session.audio && rig.bar.content.phase == .recording)
        rig.bench.router.control(.pause, session: id)
        #expect(await eventually { rig.bench.router.sessions[0].status?.paused == true })
        #expect(rig.session.frameStyle == .dashed && rig.bar.names == ["放弃", "停止", "继续"] && rig.bar.content.phase == .paused)
        #expect(rig.bench.router.sessions[0].status?.clock == SessionClock(elapsed: .seconds(1)))
        rig.bar.press("继续")
        #expect(await eventually { rig.bench.router.sessions[0].status?.paused == false })
        #expect(rig.session.frameStyle == .solid && rig.session.state == .running)
        await rig.session.stop()
        _ = await task.value
    }
    /// VID-01。
    @Test func 取景变了就停住_重新预览后接着录_尺寸对不上就保留前段() async throws {
        let task = try await rig.record(), session = rig.session
        session.changeFraming()
        #expect(rig.bar.content.phase == .reframed("分辨率变了") && rig.bar.names == ["停止", "重新预览"] && session.frameStyle == .dashed)
        rig.bar.press("重新预览")
        #expect(await eventually { session.state == .running } && rig.bar.content.phase == .recording)
        session.changeFraming()
        session.confirms = false
        rig.component.control(.resume, session: rig.bench.router.sessions[0].id)   // 菜单里的「继续录屏」也走重新预览
        #expect(await task.value.isSuccess)
        #expect(rig.results.first?.clip.lasts(1) == true && rig.results.first?.headless != nil)
    }
    @Test func 窗口目标写窗口大小() async throws {
        let task = try await rig.prepare()
        rig.live.begin(.window(.init(number: 1, processID: 1)))
        #expect(await eventually { rig.bench.router.sessions[0].status != nil })
        rig.session.changeFraming()
        #expect(rig.bar.content.phase == .reframed("窗口大小变了"))
        await rig.session.stop()
        _ = await task.value
    }

    // MARK: 放弃、取消、开始不了

    @Test func 放弃要先问_问的时候照常录() async throws {
        let task = try await rig.record(), gate = Gate()
        rig.fakes.prompts.window = gate
        rig.press("discard", on: "放弃这段录制？")
        rig.bar.press("放弃")
        #expect(await eventually { gate.arrivals == 1 })
        #expect(rig.session.state == .running && rig.fakes.prompts.asked[0].detail?.hasPrefix("已录 00:01") == true && rig.fakes.prompts.asked[0].buttons.map(\.title) == ["放弃", "继续录制"])
        #expect(rig.fakes.prompts.asked[0].buttons.map(\.role) == [.destructive, .primary] && rig.fakes.prompts.asked[0].escape?.id == "keep")
        gate.open()
        #expect(await task.value.error == .cancelled)
        #expect(rig.clips.isEmpty && rig.results.isEmpty && rig.bench.ledger.entries().isEmpty && rig.component.unsaved.isEmpty && rig.live.occupancy == nil)
    }
    @Test func 不放弃就继续_问到一半自己停了以停下的为准() async throws {
        let task = try await rig.record()
        rig.bar.press("放弃")   // 默认按「继续录制」
        #expect(await eventually { rig.asked == ["放弃这段录制？"] })
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.session.state == .running)
        let gate = Gate()
        rig.fakes.prompts.window = gate
        rig.press("discard", on: "放弃这段录制？")
        rig.bar.press("放弃")
        #expect(await eventually { gate.arrivals == 1 })
        rig.session.end(.targetClosed)
        #expect(await task.value.isSuccess)
        gate.open()
        #expect(rig.results.count == 1 && rig.clips.count == 1)
    }
    /// 已经录下来的不因为一次取消丢掉。
    @Test func 取消任务_片段留着待恢复_不开窗() async throws {
        let task = try await rig.record(2)
        task.cancel()
        #expect(await task.value.error == .cancelled)
        #expect(rig.results.isEmpty && rig.clips.count == 1 && rig.session.state == .ended(.stopped))
        #expect(rig.bench.ledger.entries().isEmpty && rig.component.unsaved.isEmpty)
        let found = await (try rig.library).scan()
        #expect(found.clips.count == 1 && found.clips[0].lasts(2))
    }
    /// VID-07、VID-02：零有效帧不留空文件；「重新录」还是刚才那个目标。
    @Test func 没有录到画面_重新录用原来的目标() async throws {
        let task = try await rig.prepare()
        rig.press("again", on: "没有录到画面")
        rig.live.nextStartError = .failed(.capture, "没有开始")
        rig.live.begin(FakeLiveCapture.region)
        #expect(await eventually { rig.live.plans.count == 2 })
        #expect(rig.fakes.prompts.asked[0].icon?.tone == .failure && rig.fakes.prompts.asked[0].buttons.map(\.role) == [.cancel, .primary])
        #expect(rig.fakes.prompts.asked[0].detail == "开始后马上就停止了。" && rig.live.plans[1].target == FakeLiveCapture.region && rig.clips.isEmpty)
        rig.fakes.prompts.answer = { _ in nil }
        rig.live.nextStartError = .failed(.capture, "没有开始")
        rig.live.begin()
        #expect(await task.value.isSuccess)
        #expect(rig.clips.isEmpty && rig.bench.ledger.entries().isEmpty && rig.bench.failures.isEmpty && rig.results.isEmpty)
    }
    /// 录是录了，收尾却失败：片段已经没有，问的时候停用、退出都不能再说「录制中」，更不能等着这扇询问窗。
    @Test func 收尾失败_问的时候没有未保存的() async throws {
        // 别处把画面的额度占满了：帧来了，一张也没写成。
        let work = try #require(rig.bench.capabilities.service(.workload, for: rig.bench.ledger.host)), other = try work.begin("占满额度", .foreground), full = try #require(try other.offer(.videoFrames, bytes: WorkLane.videoFrames.maxBytes))
        let gate = Gate(), task = try await rig.record(2)
        rig.fakes.prompts.window = gate
        let recording = try #require(rig.component.unsaved.first)
        rig.bar.press("停止")
        #expect(await eventually { rig.asked == ["没有录到画面"] })
        #expect(rig.clips.isEmpty)
        #expect(rig.component.unsaved.isEmpty && rig.results.isEmpty)
        // 停用时已经在存这一段的，当场知道没有了。
        var error: ActionError?
        let saving = Task { do throws(ActionError) { try await recording.save() } catch let caught { error = caught } }
        #expect(await eventually { error == .failed(.capture, "没有录到画面") })
        gate.open()
        await saving.value
        #expect(await task.value.isSuccess)
        #expect(rig.asked == ["没有录到画面"])
        full.release(); other.finish()
        #expect(rig.bench.ledger.entries().isEmpty)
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
    @Test func 缺权限与取消原样抛出_不说没有画面() async throws {
        for error in [ActionError.needsPermission(.microphone), .cancelled] {
            let task = try await rig.prepare()
            rig.live.nextStartError = error
            rig.live.begin()
            #expect(await task.value.error == error)
        }
        #expect(rig.asked.isEmpty && rig.clips.isEmpty && rig.bench.ledger.entries().isEmpty)
    }
    @Test func 目录建不了_先停下采集再报错() async throws {
        let task = try await rig.prepare(), folder = try rig.fakes.folders.make(.recovery, for: rig.id)
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)   // 同名的文件占着
        rig.live.begin()
        #expect(await task.value.error == .failed(.capture, "录制出错"))
        #expect(rig.live.occupancy == nil && rig.asked.isEmpty && rig.bench.ledger.entries().isEmpty)
    }

    // MARK: 自己停下

    /// VID-06、SES-03：说清原因与保住了多少。
    @Test(arguments: [(LiveEnding.Reason.targetClosed, "窗口关闭"), (.locked, "屏幕已锁定"), (.sleeping, "电脑睡眠"), (.microphoneLost, "麦克风断开"),
                      (.permissionRevoked, "录屏权限被关闭"), (.displayRemoved, "显示器断开"), (.failed("说明"), "录制出错")])
    func 被动结束先说原因_查看才开窗(_ reason: LiveEnding.Reason, _ what: String) async throws {
        let task = try await rig.record(3)
        rig.session.end(reason)
        #expect(await task.value.isSuccess)
        #expect(await eventually { rig.asked == ["\(what)，录制停了"] })
        let question = rig.fakes.prompts.asked[0]
        #expect(question.detail == "前 00:03 已保留。" && question.buttons.map(\.title) == ["放弃", "查看"])
        // 画板 RecBroke：红色三角，「查看」是蓝的，Esc 也是它。
        #expect(question.icon?.symbol == "exclamationmark.triangle" && question.icon?.tone == .failure && question.buttons.map(\.role) == [.destructive, .primary] && question.escape?.id == "open")
        #expect(await eventually { rig.results.first?.headless?.shows == 1 })
    }
    @Test func 被动结束选放弃_片段删掉() async throws {
        rig.press("discard", on: "屏幕已锁定，录制停了")
        let task = try await rig.record()
        rig.session.end(.locked)
        _ = await task.value
        #expect(await eventually { rig.clips.isEmpty && rig.results.isEmpty } && rig.bench.ledger.entries().isEmpty)
    }
    /// 询问还开着时没有窗，但仍算没保存；没人回答也不丢。
    @Test func 询问开着时算未保存_不挡下一次录制() async throws {
        let gate = Gate()
        rig.fakes.prompts.window = gate
        let task = try await rig.record()
        rig.session.end(.locked)
        #expect(await task.value.isSuccess)
        #expect(await eventually { gate.arrivals == 1 })
        #expect(rig.component.unsaved.map(\.detail) == ["00:01，未保存"] && rig.results[0].headless == nil && rig.live.occupancy == nil)
        let next = try await rig.record()
        await rig.session.stop()
        #expect(await next.value.isSuccess && rig.results.count == 2)
    }
    /// 完成标准 2：空间不足能换个位置存，已录的都在。
    @Test func 磁盘写满_停下并保留_直接换个位置存() async throws {
        let task = try await rig.record(4)
        rig.pressure.setFree(1000)
        rig.session.send(at: 5.5)
        #expect(await task.value.isSuccess)
        #expect(await eventually { rig.asked == ["磁盘已满，录制停了"] })
        #expect(rig.fakes.prompts.asked[0].detail == "前 00:05 已保留。" && rig.fakes.prompts.asked[0].buttons.map(\.title) == ["放弃", "换个位置…"])
        #expect(await eventually { rig.results.first?.savedURL != nil })
        #expect(rig.fakes.files.saved.count == 1)
    }
    /// LIT-03：声音没写全不能当作录全了。积压 2 秒以上的声音收不下，走的是正式的写入器。
    @Test func 缺了一段声音_结果窗里说出来() async throws {
        let whole = try await rig.finished()
        #expect(whole.view?.toast == nil)
        let task = try await rig.record(audio: LiveAudio(system: "全部应用"))
        rig.session.send(LiveSamples(buffer: silence(3), time: CMTime(value: 1, timescale: 1), source: .system))
        #expect(await task.value.isSuccess)
        #expect(await eventually { rig.asked == ["处理不过来，录制停了"] && rig.results.last?.headless?.shows == 1 })
        #expect(rig.results.last?.view?.texts.contains("结尾缺了一段声音") == true && rig.results.last?.isUnsaved == true)
    }
    /// VID-07：没封好的少了最后一两秒，用户自己停的也要说。
    @Test func 没有封好_结果窗里说最后几秒可能缺失_照样能存() async throws {
        let task = try await rig.record()
        // 一直送到头一个分片落盘，否则什么也交不出来；机器忙时会丢几帧，所以不能只送固定的几帧。
        let library = ClipLibrary(try rig.fakes.folders.make(.recovery, for: rig.id))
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
        #expect(!result.clip.isWhole && result.clip.elapsed < .seconds(time + 1), "\(result.clip.elapsed)")
        #expect(result.headless?.shows == 1 && result.view?.texts.contains("最后几秒可能缺失") == true)
        try await result.saveNow()
        #expect(rig.fakes.files.saved.count == 1)
    }
    /// 一段只有长度的声音。
    private func silence(_ seconds: Int) -> CMSampleBuffer {
        var buffer: CMSampleBuffer?, timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 1), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil, sampleCount: seconds,
                             sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &buffer)
        return buffer!
    }
    @Test func 处理不过来多说一句() {
        let ending = LiveEnding(.stopped, elapsed: .seconds(48))
        #expect(Ended(ending, .overloaded)?.detail == "前 00:48 已保留。缩小范围可避免。" && Ended(ending, .broken)?.title == "录制出错，录制停了" && Ended(ending, nil) == nil)
    }
}
extension Result where Failure == ActionError { var error: ActionError? { if case .failure(let error) = self { error } else { nil } } }
