import Contracts
import SpeechCommon
@testable import SpeechDictation
import Testing
import ToolkitTestSupport

@MainActor @Suite("听写：外接转写") struct ExternalTests {
    @Test("停录后才交出片段；不碰系统识别与它的权限；发出后才显示正在转写") func send() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside), task = try await desk.listen()
        desk.bench.permissions.granted.remove(.speechRecognition)
        outside.confirming = Gate(); outside.sending = Gate()
        desk.capture.feed()
        #expect(desk.held == ["听写录音", "麦克风"] && outside.clips.isEmpty)
        #expect(desk.bench.ledger.entries().first { $0.label == "听写录音" }?.bytes == 1_440_000)
        desk.send(.stop)
        #expect(await eventually { outside.clips.count == 1 })
        #expect(outside.clips[0].samples.count == 3200 && outside.languages == ["zh-CN"] && !desk.held.contains("麦克风"))
        #expect(desk.state.strip == .none)   // 等确认时让开
        outside.confirming?.open()
        #expect(await eventually { desk.state.strip == .transcribing(draft: "") })
        outside.sending?.open()
        #expect(try await task.value.get().kind == .empty)
        #expect(desk.review?.text == "周四下午三点交付" && desk.held.isEmpty)
        #expect(desk.engine.asked.isEmpty && desk.engine.begun.isEmpty && desk.bench.permissions.asked.isEmpty)
    }
    @Test("太静的片段不交出去") func silence() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
        #expect(await eventually { desk.captures.first?.isRunning == true })
        desk.capture.feed(100)
        #expect(await eventually { desk.listening != nil })
        desk.send(.stop)
        #expect(await eventually { desk.tip == .noSound })
        #expect(outside.clips.isEmpty && desk.held.isEmpty)
    }
    @Test("取消确认即清空；等结果时也能取消") func cancel() async throws {
        for stage in ["用户取消确认", "关浮条"] {
            let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
            if stage == "用户取消确认" { outside.outcomes = [.failure(.cancelled)] } else { outside.sending = Gate() }
            let task = try await desk.listen()
            desk.send(.stop)
            if stage == "关浮条" { #expect(await eventually { desk.isTranscribing && outside.clips.count == 1 && outside.sending?.arrivals == 1 }); desk.send(.cancel) }
            #expect(await task.value.failure == .cancelled)
            #expect(desk.state.isEmpty && desk.held.isEmpty)
        }
    }
    @Test("没收到完整结果：片段留着，重新发送的还是同一段，成功后释放") func resend() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        outside.outcomes = [.success(.failed(title: "没收到完整结果", detail: "服务可能已处理过", canResend: true)), .success(.text("到了"))]
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.tip?.button == "重新发送…" && desk.isIdle })
        #expect(desk.held == ["听写录音"] && desk.tip?.detail == "服务可能已处理过")
        desk.send(.act)
        #expect(await eventually { desk.review?.text == "到了" })
        #expect(outside.clips.count == 2 && outside.clips[0] == outside.clips[1] && desk.captures.count == 1 && desk.held.isEmpty)
    }
    @Test("关掉提示、下次开始、关闭功能都释放留着的片段") func releases() async throws {
        for way in 0..<3 {
            let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
            outside.outcomes = [.success(.failed(title: "没收到完整结果", detail: nil, canResend: true))]
            try await desk.listen()
            desk.send(.stop)
            #expect(await eventually { desk.held == ["听写录音"] && desk.isIdle })
            switch way {
            case 0: desk.send(.dismiss)
            case 1: try await desk.listen(); #expect(desk.held == ["听写录音", "麦克风"]); desk.send(.cancel); #expect(await eventually { desk.isIdle })
            default: try await desk.bench.runtime.disable([DictationComponent.manifest.id])
            }
            #expect(desk.held.isEmpty)
        }
    }
    @Test("新的一次没能开始收音：没发成的录音还在，说完原因后提示回来，照样能重新发送") func keepsUnsent() async throws {
        for way in 0..<4 {
            let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
            outside.outcomes = [.success(.failed(title: "没收到完整结果", detail: nil, canResend: true)), .success(.text("到了"))]
            try await desk.listen()
            desk.send(.stop)
            #expect(await eventually { desk.tip?.button == "重新发送…" && desk.isIdle })
            if way == 2 {   // 还没有样本就取消
                try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
                #expect(await eventually { desk.captures.count == 2 && desk.capture.isRunning })
                desk.send(.cancel)
                #expect(await eventually { desk.isIdle })
            } else {
                let hold = try desk.microphone.service(for: desk.bench.ledger.host).acquire(as: "录屏", for: InvocationID())
                for _ in 0...way { #expect(await desk.bench.outcome() == .cancelled) }   // 连按几次也一样
                #expect(desk.tip == .busy("录屏") && desk.held == ["听写录音"])
                hold.release()
                if way == 3 {
                    try await desk.bench.runtime.disable([DictationComponent.manifest.id])
                    #expect(desk.held.isEmpty && desk.surface.state.isEmpty)
                    continue
                }
                desk.send(.dismiss)
            }
            #expect(desk.tip?.button == "重新发送…" && desk.held == ["听写录音"])
            desk.send(.act)
            #expect(await eventually { desk.review?.text == "到了" })
            #expect(outside.clips.count == 2 && outside.clips[0] == outside.clips[1] && desk.held.isEmpty)
        }
    }
    @Test("确认框里点「重录」：上一段释放，重新开始收音") func rerecord() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        outside.outcomes = [.success(.rerecord), .success(.text("重说的"))]
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.captures.count == 2 && desk.capture.isRunning })
        #expect(desk.handoff.restarts == 1 && desk.bench.router.sessions.count == 1)
        desk.capture.feed()
        #expect(await eventually { desk.listening != nil })
        try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))   // 新的一次照常能停
        #expect(await eventually { desk.review?.text == "重说的" })
    }
    @Test("确认或发送期间换了识别方式：旧的作废，照新的再走，旧结果不显示") func switches() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        outside.confirming = Gate()
        outside.outcomes = [.success(.text("新的"))]
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { outside.confirming?.arrivals == 1 })
        outside.choice = .service("cloud")
        #expect(await eventually { desk.review?.text == "新的" })
        #expect(outside.cancels == 1 && outside.clips.count == 2 && desk.held.isEmpty)
    }
    @Test("录完改回系统识别：同一段交给系统，不必重录") func backToSystem() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        outside.confirming = Gate()
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { outside.confirming?.arrivals == 1 })
        outside.choice = .system
        #expect(await eventually { desk.engine.works.first?.log.withLock { $0 } == ["finish"] })
        #expect(desk.engine.works[0].taken.withLock { $0 } == 1600)
        desk.engine.send(.final("系统的"))
        #expect(await eventually { desk.review?.text == "系统的" })
        #expect(desk.captures.count == 1 && desk.held.isEmpty)
    }
    @Test("还没有服务：提示去添加，不开麦克风") func noService() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        outside.services = []
        #expect(await desk.bench.outcome() == .failed(.told, "还没有转写服务"))
        #expect(desk.captures.isEmpty && desk.held.isEmpty)
        desk.send(.act)
        #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "transcribe")])
    }
    @Test("重新发送时没有服务：录音留着，关掉提示才放") func noServiceLater() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        outside.outcomes = [.success(.noService)]
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.tip == .noService && desk.isIdle })
        #expect(desk.held == ["听写录音"])
        outside.services = []
        for _ in 0..<2 {   // 没添加就回来重发，照样不丢
            desk.send(.act)
            #expect(desk.tip?.button == "重新发送…" && desk.held == ["听写录音"])
            desk.send(.act)
            #expect(await eventually { desk.tip == .noService && desk.isIdle })
            #expect(desk.held == ["听写录音"])
        }
        #expect(desk.bench.fakes.reveal.targets.count == 2 && outside.clips.count == 1)
        desk.send(.dismiss)
        #expect(desk.held.isEmpty && desk.state.isEmpty)
    }
    @Test("中断过的录音改由系统识别，没有文字也要告诉用户") func silentResend() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        try await desk.listen()
        desk.bench.events.send(.locked)
        #expect(await eventually { desk.tip == .unsent(.locked) && desk.isIdle })
        outside.choice = .system
        desk.send(.act)
        #expect(await eventually { desk.engine.works.first?.log.withLock { $0 } == ["finish"] })
        desk.engine.send(.final(""))
        #expect(await eventually { desk.tip == .noSound && desk.isIdle })
        #expect(desk.held.isEmpty)
    }
    @Test("录音中断过的片段不自动交出去，用户点了才走确认") func interrupted() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        try await desk.listen()
        desk.bench.events.send(.locked)
        #expect(await eventually { desk.tip == .unsent(.locked) && desk.isIdle })
        #expect(outside.clips.isEmpty && desk.held == ["听写录音"])
        desk.send(.act)
        #expect(await eventually { desk.review != nil })
        #expect(outside.clips.count == 1 && desk.held.isEmpty)
        #expect(desk.review?.note?.text == "锁屏后停止录音，后面的没录上" && desk.review?.target == nil)
    }
}
