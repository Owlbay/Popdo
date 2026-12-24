import Contracts
import SpeechCommon
@testable import SpeechDictation
import Testing
import ToolkitTestSupport

/// 停下以后、被拒绝以后、回车还按着的时候：菜单说实话，录音与文字都不丢。
@MainActor @Suite("听写：收尾") struct FinishTests {
    private func session(_ desk: Desk) -> Session? { desk.bench.router.sessions.first }

    // MARK: 来自哪里、怎么按的

    @Test("按住还是点按只看按键方式，不看是不是从快捷键来") func trigger() async throws {
        for (trigger, isHold) in [(ActionDescriptor.Trigger?.none, false), (.press, false), (.hold, true)] {
            let desk = try await Desk()
            try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .hotkey, trigger: trigger))
            #expect(await eventually { desk.captures.first?.isRunning == true })
            desk.capture.feed()
            #expect(await eventually { desk.listening?.isHold == isHold }, "\(String(describing: trigger))")
        }
    }
    @Test("「重录」的来意只给从交接进来的那一次：这时从菜单开始，文字接着录，不丢") func intent() async throws {
        let desk = try await Desk()
        try await desk.dictate("第一段")
        let refusing = Gate()
        desk.handoff.refuses = true; desk.handoff.returning = refusing
        desk.send(.redo)
        #expect(await eventually { refusing.arrivals == 1 })   // 交接还没回话
        try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
        #expect(await eventually { desk.captures.count == 2 && desk.capture.isRunning })
        desk.capture.feed()
        #expect(await eventually { desk.listening != nil })
        #expect(desk.review?.text == "第一段")
        refusing.open()
    }

    // MARK: 正在收尾

    @Test("停、到时、锁屏、休眠都立即报正在收尾，设备还没停完也一样；这时从菜单取消就真的结束") func finishing() async throws {
        for way in 0..<4 {
            let desk = try await Desk()
            try await desk.listen()
            #expect(session(desk)?.isFinishing == false && session(desk)?.status?.text == "正在听")
            var isFinishing: Bool?
            desk.capture.onStop = { isFinishing = desk.bench.router.sessions.first?.isFinishing }
            switch way {
            case 0: desk.send(.stop)
            case 1: desk.tick(Wording.limit)
            case 2: desk.bench.events.send(.locked)
            default: desk.bench.events.send(.willSleep)
            }
            #expect(await eventually { desk.isTranscribing && desk.held == ["听写转写"] })
            #expect(isFinishing == true && session(desk)?.isFinishing == true && session(desk)?.status?.clock?.runningSince == nil, "\(way)")
            desk.bench.router.cancel(try #require(session(desk)?.id))
            #expect(await eventually { desk.isIdle && desk.held.isEmpty && desk.state.isEmpty })
        }
    }
    @Test("重新发送：等确认时还没开始，发出去就是正在收尾") func resending() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        outside.outcomes = [.success(.failed(title: "没收到完整结果", detail: nil, canResend: true)), .success(.text("到了"))]
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.tip != nil && desk.isIdle })
        outside.confirming = Gate(); outside.sending = Gate()
        desk.send(.act)
        #expect(await eventually { outside.confirming?.arrivals == 1 })
        #expect(session(desk)?.status == nil && session(desk)?.isFinishing == false)
        outside.confirming?.open()
        #expect(await eventually { outside.sending?.arrivals == 1 && session(desk)?.isFinishing == true })
        outside.sending?.open()
        #expect(await eventually { desk.review?.text == "到了" && desk.isIdle })
    }

    // MARK: 录音不丢

    /// 有一段没发成的录音，提示是「重新发送…」。
    private func unsent(_ outside: FakeTranscription) async throws -> Desk {
        let desk = try await Desk(transcription: outside)
        outside.outcomes = [.success(.failed(title: "没收到完整结果", detail: "服务可能已处理过", canResend: true)), .success(.text("到了"))]
        try await desk.listen()
        desk.send(.stop)
        try #require(await eventually { desk.tip?.button == "重新发送…" && desk.isIdle })
        return desk
    }
    @Test("「重新发送…」没能发起：提示和录音都放回来，再点还能发") func refused() async throws {
        let outside = FakeTranscription(), desk = try await unsent(outside), tip = desk.tip
        for _ in 0..<2 {
            desk.handoff.refuses = true
            desk.send(.act)
            #expect(desk.tip == nil)
            #expect(await eventually { desk.tip == tip })
            #expect(desk.held == ["听写录音"])
        }
        desk.handoff.refuses = false
        desk.send(.act)
        #expect(await eventually { desk.review?.text == "到了" && desk.isIdle })
        #expect(outside.clips.count == 2 && outside.clips[0] == outside.clips[1] && desk.held.isEmpty)
    }
    @Test("「重新发送…」撞上正在进行的一次：这一次照常，收场后提示和录音回来") func collides() async throws {
        let outside = FakeTranscription(), desk = try await unsent(outside), tip = desk.tip
        let refusing = Gate()
        desk.handoff.refuses = true; desk.handoff.returning = refusing
        desk.send(.act)
        #expect(await eventually { refusing.arrivals == 1 })
        try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
        #expect(await eventually { desk.captures.count == 2 && desk.capture.isRunning })
        desk.capture.feed()
        #expect(await eventually { desk.listening != nil })
        refusing.open()
        for _ in 0..<20 { await Task.yield() }
        desk.capture.feed()
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.bench.ledger.entries(of: DictationComponent.manifest.id).filter { $0.label == "听写录音" }.count == 2)
        desk.send(.cancel)
        #expect(await eventually { desk.isIdle && desk.tip == tip })
        #expect(desk.held == ["听写录音"])
        desk.send(.dismiss)
        #expect(desk.held.isEmpty && desk.state.isEmpty)
    }
    @Test("改回系统识别时没有权限、不支持、用不了：先说原因，录音留着，处理完还能再来") func recognizerUnavailable() async throws {
        for (tip, place) in [(Tip.denied(.speechRecognition), RevealTarget.permission(.speechRecognition)), (.unsupported, .feature("speech", anchor: "language")), (.unavailable, .feature("speech", anchor: "language"))] {
            let outside = FakeTranscription(), desk = try await unsent(outside)
            switch tip {
            case .denied: desk.bench.permissions.granted.remove(.speechRecognition); desk.bench.permissions.askedBefore = [.speechRecognition]
            case .unsupported: desk.engine.supports = [:]
            default: desk.engine.supports = ["zh-CN": .unavailable, "en-US": .unavailable]
            }
            outside.choice = .system
            if tip == .unavailable { try desk.set(DictationSettings(language: "zh-CN")) }
            desk.send(.act)
            #expect(await eventually { desk.tip == tip && desk.isIdle }, "\(tip)")
            #expect(desk.held == ["听写录音"] && desk.engine.begun.isEmpty)
            desk.send(.act)
            #expect(desk.bench.fakes.reveal.targets == [place] && desk.tip?.button == "重新发送…" && desk.held == ["听写录音"])
            desk.bench.permissions.granted.insert(.speechRecognition)
            desk.engine.supports = ["zh-CN": .ready]
            desk.send(.act)
            #expect(await eventually { desk.engine.works.last?.log.withLock { $0 } == ["finish"] })
            #expect(desk.engine.works.last?.taken.withLock { $0 } == 1600)
            desk.engine.send(.final("系统的"))
            #expect(await eventually { desk.review?.text == "系统的" && desk.isIdle })
            #expect(desk.captures.count == 1 && desk.held.isEmpty)
        }
    }
    @Test("录好的一段系统没转写出来、外接出了意外：录音都留着") func unanswered() async throws {
        for way in 0..<3 {
            let outside = FakeTranscription(), desk = try await unsent(outside)
            if way == 2 { outside.outcomes = [.failure(.failed(.internalError, "x"))] } else { outside.choice = .system }
            let waits = desk.waits.count
            desk.send(.act)
            if way < 2 { #expect(await eventually { desk.waits.count == waits + 1 }) }
            if way == 0 { desk.engine.send(.failed) } else if way == 1 { desk.patience.open() }
            #expect(await eventually { desk.isIdle && desk.tip == .failed(title: "没有转写出来", detail: nil, canResend: true) }, "\(way)")
            #expect(desk.held == ["听写录音"])
        }
    }
    @Test("首选的服务用不了：开口之前就说，不开麦克风；没有录音就不谈重新发送") func blocked() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside)
        outside.services[0] = TranscriptionService(id: "local", title: "whisper.cpp", detail: "127.0.0.1:8080", problem: "要先测试")
        #expect(await desk.bench.outcome() == .failed(.told, "whisper.cpp：要先测试"))
        #expect(desk.tip == .blocked(service: "whisper.cpp", reason: "要先测试") && desk.captures.isEmpty && desk.held.isEmpty && desk.bench.permissions.asked.isEmpty)
        desk.send(.act)
        #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "transcribe")] && desk.state.isEmpty)
    }
    @Test("接着录的一段：韩文、俄文、带重音的西文都空一格，挨着中文、日文不空", arguments: [
        ("안녕하세요", "반갑습니다", "안녕하세요 반갑습니다"), ("привет", "как дела", "привет как дела"), ("allé", "à Paris", "allé à Paris"),
        ("こんにちは", "データ", "こんにちはデータ"), ("好，", "OK", "好，OK")]) func joins(_ old: String, _ new: String, _ whole: String) async throws {
        let desk = try await Desk()
        try await desk.dictate(old)
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing })
        desk.engine.send(.final(new))
        #expect(await eventually { desk.isIdle && desk.review?.text == whole })
    }

    // MARK: 回车还按着

    private func ready(_ insertion: FakeInsertion) async throws -> Desk {
        let desk = try await Desk(insertion: insertion)
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        try await desk.dictate("三点")
        desk.surface.pressing = Gate()
        return desk
    }
    @Test("插入等回车抬起才让开并写入；抬起前已收下，不能改字、不交付第二次") func waitsForRelease() async throws {
        let insertion = FakeInsertion(), desk = try await ready(insertion)
        desk.send(.deliver)
        #expect(await eventually { desk.surface.pressing?.arrivals == 1 })
        desk.send(.deliver); desk.send(.copy); desk.send(.edit("改了"))
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.review?.isBusy == true && desk.review?.isHidden == false && desk.review?.canDeliver == false && desk.review?.text == "三点")
        #expect(insertion.inserted.isEmpty && desk.clipboard.texts.isEmpty)
        desk.surface.pressing?.open()
        #expect(await eventually { desk.review == nil })
        #expect(insertion.inserted == ["三点"] && desk.surface.pressing?.arrivals == 1)
    }
    @Test("没等到抬起键盘就给了别处：不写，文字还在，目标重新看过") func movedAway() async throws {
        let insertion = FakeInsertion(), desk = try await ready(insertion)
        desk.surface.isReleased = false
        desk.send(.deliver)
        #expect(await eventually { desk.surface.pressing?.arrivals == 1 })
        insertion.block = .changed
        desk.surface.pressing?.open()
        #expect(await eventually { desk.review?.isBusy == false })
        #expect(insertion.inserted.isEmpty && desk.review?.text == "三点" && desk.review?.note == .blocked(.changed))
    }
    @Test("回车还按着就放弃或关闭功能：不写") func abandoned() async throws {
        for way in 0..<2 {
            let insertion = FakeInsertion(), desk = try await ready(insertion)
            desk.send(.deliver)
            #expect(await eventually { desk.surface.pressing?.arrivals == 1 })
            if way == 0 { desk.send(.discard); desk.surface.pressing?.open() } else { try await desk.bench.runtime.disable([DictationComponent.manifest.id]) }
            for _ in 0..<20 { await Task.yield() }
            #expect(insertion.inserted.isEmpty && insertion.live == 0 && desk.surface.state.isEmpty && desk.held.isEmpty)
        }
    }
    @Test("复制也等抬起才关面板，字先写好") func copyWaits() async throws {
        let desk = try await ready(FakeInsertion())
        desk.send(.copy)
        #expect(await eventually { desk.clipboard.texts == ["三点"] && desk.surface.pressing?.arrivals == 1 })
        #expect(desk.review?.isBusy == true)
        desk.surface.pressing?.open()
        #expect(await eventually { desk.review == nil })
        #expect(desk.clipboard.texts == ["三点"])
    }
}
