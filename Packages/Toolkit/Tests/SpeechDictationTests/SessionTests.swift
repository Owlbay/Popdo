import CommandRouting
import Contracts
import Hotkeys
import MicrophoneAccess
import SpeechCommon
@testable import SpeechDictation
import Testing
import ToolkitTestSupport
@testable import Words

@MainActor @Suite("听写：从收音到文字") struct SessionTests {
    @Test("点按：第一块样本到了才算开始，停止后得到最终文字，草稿不交付") func press() async throws {
        let desk = try await Desk(), task = try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
        #expect(await eventually { desk.captures.first?.isRunning == true })
        #expect(desk.listening == nil && desk.bench.router.sessions.first?.status == nil)
        desk.capture.feed()
        #expect(await eventually { desk.listening != nil })
        #expect(desk.listening == PanelState.Listening(isHold: false, key: "⌃⌘M", levels: desk.listening?.levels ?? []))
        #expect(desk.bench.router.sessions.first?.status?.clock?.runningSince != nil)
        desk.engine.send(.draft("周四下午"))
        #expect(await eventually { desk.listening?.draft == "周四下午" })
        desk.tick()
        #expect(await eventually { desk.listening?.seconds == 1 })
        try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))   // 再按一次即停
        #expect(await eventually { desk.isTranscribing })
        #expect(desk.review == nil)
        desk.engine.send(.final("周四下午三点交付"))
        #expect(try await task.value.get().kind == .empty)
        #expect(desk.review?.text == "周四下午三点交付" && desk.review?.primary == "复制" && desk.review?.note == nil)
        #expect(desk.state.strip == .none && desk.isIdle && desk.held.isEmpty)
        #expect(desk.bench.failures.isEmpty)
    }
    @Test("按住：松开即停") func hold() async throws {
        let desk = try await Desk()
        desk.registrar.press(Desk.key)
        #expect(await eventually { desk.captures.first?.isRunning == true })
        desk.capture.feed()
        #expect(await eventually { desk.listening?.isHold == true })
        desk.registrar.release(Desk.key)
        #expect(await eventually { desk.isTranscribing })
        desk.engine.send(.final("好的"))
        #expect(await eventually { desk.review?.text == "好的" })
    }
    @Test("松手早于第一块样本是误触：不提示，麦克风放开") func slip() async throws {
        let desk = try await Desk()
        desk.registrar.press(Desk.key)
        #expect(await eventually { desk.captures.first?.isRunning == true })
        desk.registrar.release(Desk.key)
        #expect(await eventually { desk.isIdle })
        #expect(desk.state.isEmpty && desk.held.isEmpty && desk.capture.stops == 1 && desk.bench.failures.isEmpty)
    }
    @Test("设备开了却一直没有样本：到时停下、放开麦克风，提示没有可用的麦克风") func noSample() async throws {
        let desk = try await Desk(), task = try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
        #expect(await eventually { desk.captures.first?.isRunning == true && desk.waits == [.seconds(5)] })
        #expect(desk.held.contains("麦克风"))
        desk.patience.open()
        #expect(await eventually { desk.isIdle })
        if !desk.isIdle { task.cancel() }
        #expect(await task.value.failure == .failed(.told, "没有可用的麦克风"))
        #expect(desk.tip == .noMicrophone && desk.held.isEmpty && desk.capture.stops == 1)
        // 样本来过，这个期限就不再管用。
        try await desk.listen()
        desk.patience.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.listening != nil && desk.capture.isRunning)
    }
    @Test("停止后先停采集、放麦克风，再等文字；识别器卡住也不占着") func releasesFirst() async throws {
        let desk = try await Desk()
        try await desk.listen()
        var heldWhileStopping: [String] = [], finished: [String]?
        desk.capture.onStop = { heldWhileStopping = desk.held; finished = desk.engine.works[0].log.withLock { $0 } }
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing && desk.engine.works[0].log.withLock { $0 } == ["finish"] })
        #expect(heldWhileStopping == ["麦克风"] && finished == [])
        #expect(desk.held == ["听写转写"] && desk.bench.events.observerCount == 0)
    }
    @Test("取消即清空，迟到的最终结果不显示") func cancel() async throws {
        let desk = try await Desk()
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing })
        desk.send(.cancel)
        #expect(await eventually { desk.isIdle })
        desk.engine.send(.final("迟到的字"))
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.state.isEmpty && desk.held.isEmpty && desk.engine.works[0].log.withLock { $0 } == ["finish", "cancel"])
        // 上一次的回调也碰不到下一次。
        try await desk.listen()
        desk.engine.updates[0](.final("更迟的字"))
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.listening?.draft == "" && desk.review == nil)
        desk.send(.cancel)
        #expect(await eventually { desk.isIdle && desk.held.isEmpty })
    }
    /// 只看占用账不够：账清了、设备还在收音，也看不出来。
    @Test("收音中取消：采集设备真的停下，而且先停设备再放麦克风", arguments: ["浮条上的 ×", "菜单里取消"]) func cancelStopsCapture(_ way: String) async throws {
        let desk = try await Desk(), task = try await desk.listen()
        var heldWhileStopping: [String] = []
        desk.capture.onStop = { heldWhileStopping = desk.held }
        #expect(desk.capture.isRunning && desk.capture.stops == 0)
        if way == "菜单里取消" { task.cancel() } else { desk.send(.cancel) }
        #expect(await task.value.failure == .cancelled)
        #expect(!desk.capture.isRunning && desk.capture.stops == 1 && heldWhileStopping == ["麦克风"])
        #expect(desk.held.isEmpty && desk.state.isEmpty && desk.captures.count == 1)
    }
    @Test("第 1 跳起计时，第 40 跳起倒数，第 45 跳自动停") func limit() async throws {
        let desk = try await Desk()
        try await desk.listen()
        #expect(Wording.clock(0) == ("正在听", false) && Wording.clock(8) == ("00:08", false) && Wording.clock(39) == ("00:39", false))
        #expect(Wording.clock(40) == ("还剩 5 秒", true) && Wording.clock(44) == ("还剩 1 秒", true))
        desk.tick(44)
        #expect(await eventually { desk.listening?.seconds == 44 })
        #expect(desk.capture.isRunning)
        desk.tick()
        #expect(await eventually { desk.isTranscribing })
        #expect(desk.capture.stops == 1 && !desk.held.contains("麦克风"))
        desk.engine.send(.final("说满了"))
        #expect(await eventually { desk.review?.text == "说满了" && desk.review?.note == nil })
    }
    @Test("系统识别的几种结局") func endings() async throws {
        for (updates, times, wanted) in [([SpeechUpdate.final("  ")], false, Tip.noSound), ([.failed], false, .noSound), ([.draft("半句"), .failed], false, .noResult), ([.draft("半句")], true, .noResult), ([], true, .noSound)] {
            let desk = try await Desk(), task = try await desk.listen()
            desk.send(.stop)
            #expect(await eventually { desk.isTranscribing && desk.waits.count == 2 })
            #expect(desk.waits == [.seconds(5), .seconds(5)])   // 等第一块样本，等最终结果
            updates.forEach(desk.engine.send)
            if times { for _ in 0..<20 { await Task.yield() }; #expect(desk.isTranscribing); desk.patience.open() }
            #expect(await eventually { desk.tip == wanted })
            #expect(await task.value.failure == .failed(.told, wanted.text))
            #expect(desk.review == nil && desk.held.isEmpty)
            desk.send(.act)   // 重录
            #expect(await eventually { desk.captures.count == 2 && desk.capture.isRunning })
            #expect(desk.tip == nil)
        }
    }
    @Test("收音中自己给出最终结果也算停") func finalFirst() async throws {
        let desk = try await Desk()
        try await desk.listen()
        desk.engine.send(.final("说完了"))
        #expect(await eventually { desk.review?.text == "说完了" })
        #expect(desk.capture.stops == 1 && desk.held.isEmpty)
    }

    // MARK: 中断

    @Test("锁屏、休眠、断开、撤权：有字带原因进校对，只能复制；没字直接结束") func interruptions() async throws {
        for (why, text) in [(Interruption.locked, "锁屏后停止录音，后面的没录上"), (.asleep, "电脑休眠后停止录音，后面的没录上"), (.disconnected, "麦克风断开，后面的没录上"), (.revoked, "麦克风权限关了，后面的没录上")] {
            for words in ["前半句", ""] {
                let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
                try desk.set(DictationSettings(insertsIntoOtherApps: true))
                let task = try await desk.listen()
                switch why {
                case .locked: desk.bench.events.send(.locked)
                case .asleep: desk.bench.events.send(.willSleep)
                case .disconnected: desk.capture.lose()
                case .revoked: desk.bench.permissions.granted.remove(.microphone); desk.capture.lose()
                }
                #expect(await eventually { desk.isTranscribing && !desk.capture.isRunning })
                #expect(desk.held == ["听写转写"])
                desk.engine.send(.final(words))
                let result = await task.value
                #expect(desk.held.isEmpty && insertion.live == 0 && desk.tip == nil)
                if words.isEmpty { #expect(desk.state.isEmpty && result.failure == .cancelled) } else {
                    #expect(desk.review?.note?.text == text && desk.review?.target == nil && desk.review?.primary == "复制" && desk.review?.text == words)
                }
            }
        }
    }
    @Test("按住说话时锁屏是清空，不提交") func lockWhileHeld() async throws {
        let desk = try await Desk()
        desk.registrar.press(Desk.key)
        #expect(await eventually { desk.captures.first?.isRunning == true })
        desk.capture.feed()
        #expect(await eventually { desk.listening != nil })
        desk.bench.events.send(.locked)
        #expect(await eventually { desk.isIdle })
        desk.engine.send(.final("不该出现"))
        #expect(desk.state.isEmpty && desk.held.isEmpty)
    }
    /// 结果可能在锁屏后的任何一拍到：正在停设备、刚收场、收场以后。一直看到最后，不只看当场。
    @Test("按住时锁屏，晚几拍才到的结果不显示、不插入", arguments: [0, 1, 2, 3, 5, 8, 13, 40]) func lateAfterLock(_ beats: Int) async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        desk.registrar.press(Desk.key)
        #expect(await eventually { desk.captures.first?.isRunning == true })
        desk.capture.feed()
        #expect(await eventually { desk.listening != nil && insertion.captured.count == 1 })
        desk.bench.events.send(.locked)
        for _ in 0..<beats { await Task.yield() }
        desk.engine.send(.draft("不该"))
        desk.engine.send(.final("不该出现"))
        #expect(await eventually { desk.isIdle && desk.held.isEmpty })
        desk.bench.events.send(.unlocked)
        for _ in 0..<50 { await Task.yield() }
        #expect(desk.state.isEmpty && desk.surface.state.isEmpty && desk.surface.states.allSatisfy { $0.review == nil })
        #expect(insertion.inserted.isEmpty && insertion.live == 0 && desk.clipboard.texts.isEmpty && !desk.capture.isRunning)
    }
    @Test("改绑、丢键时按住的那次取消，不提交") func rebind() async throws {
        for lose in [true, false] {
            let desk = try await Desk()
            desk.registrar.press(Desk.key)
            #expect(await eventually { desk.captures.first?.isRunning == true })
            desk.capture.feed()
            #expect(await eventually { desk.listening != nil })
            if lose { desk.registrar.press(Desk.key) } else { try desk.hotkeys?.bind(DictationComponent.start, to: HotkeyBinding(KeyCombo(40, [.control, .command]), hold: true)) }
            #expect(await eventually { desk.isIdle })
            #expect(desk.state.isEmpty && desk.held.isEmpty && desk.captures.count == 1)
        }
    }

    // MARK: 占用

    @Test("录屏占着麦克风时提示占用、不打断它；放开后听写就能用，反过来录屏也抢不走") func occupied() async throws {
        let desk = try await Desk(), recorder = desk.microphone.service(for: desk.bench.ledger.host)
        let hold = try recorder.acquire(as: "录屏", for: InvocationID())
        let task = try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
        #expect(await task.value.failure == .cancelled)
        #expect(desk.tip == .busy("录屏") && desk.tip?.text == "录屏正在用麦克风" && desk.tip?.button == "回到录屏")
        #expect(!hold.isReleased && recorder.user?.title == "录屏" && desk.captures.isEmpty && desk.engine.begun.isEmpty && desk.bench.permissions.asked.isEmpty)
        hold.release()
        try await desk.listen()   // 旧提示随之收起
        #expect(desk.tip == nil && recorder.user?.title == "听写")
        #expect(throws: ActionError.self) { try recorder.acquire(as: "录屏", for: InvocationID()) }
        #expect(desk.listening != nil)
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing })
        #expect(recorder.user == nil)   // 等文字时已经让出
    }

    // MARK: 权限

    @Test("没问过就问；问过没给只提示，不再弹窗") func permissions() async throws {
        for permission in [Permission.microphone, .speechRecognition] {
            let desk = try await Desk()
            desk.bench.permissions.granted.remove(permission)
            #expect(await desk.bench.outcome() == .failed(.told, permission == .microphone ? "没有麦克风权限" : "没有语音识别权限"))
            #expect(desk.bench.permissions.asked == [permission] && desk.tip == .denied(permission) && desk.captures.isEmpty && desk.held.isEmpty)
            #expect(await desk.bench.outcome() != nil)
            #expect(desk.bench.permissions.asked == [permission])
            desk.send(.act)
            #expect(desk.bench.fakes.reveal.targets == [.permission(permission)] && desk.tip == nil)
        }
    }
    @Test("授权期间松手：按住模式提示重新按，点按模式直接结束，都不收音") func releasedWhileAsking() async throws {
        for hold in [true, false] {
            let desk = try await Desk(hold: hold), asking = Gate()
            desk.bench.permissions.granted.remove(.microphone)
            desk.bench.permissions.onRequest = { _ in await asking.wait(); return true }
            if hold { desk.registrar.press(Desk.key) } else { try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu)) }
            #expect(await eventually { asking.arrivals == 1 })
            if hold { desk.registrar.release(Desk.key) } else { try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu)) }
            asking.open()
            #expect(await eventually { desk.isIdle })
            #expect(desk.captures.isEmpty && desk.held.isEmpty && desk.bench.failures.isEmpty)
            #expect(desk.tip == (hold ? .pressAgain("⌃⌘M") : nil))
            guard hold else { continue }
            #expect(desk.tip?.text == "重新按住 ⌃⌘M 说话" && desk.tip?.button == nil)
            #expect(await eventually { desk.waits == [.seconds(4)] })
            desk.patience.open()
            #expect(await eventually { desk.state.isEmpty })
        }
    }
    @Test("授权期间取消：立即结束，迟到的允许不收音") func cancelledWhileAsking() async throws {
        let desk = try await Desk(), asking = Gate()
        desk.bench.permissions.granted.remove(.microphone)
        desk.bench.permissions.onRequest = { _ in await asking.wait(); return true }
        let task = try desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu))
        #expect(await eventually { asking.arrivals == 1 })
        task.cancel()
        #expect(await eventually { desk.isIdle })
        asking.open()
        #expect(desk.captures.isEmpty && desk.held.isEmpty && desk.state.isEmpty)
    }

    // MARK: 语言与设备

    @Test("不支持本机识别就提示，不建识别任务，不开麦克风") func unsupported() async throws {
        for (support, tip) in [(SpeechSupport.unsupported, Tip.unsupported), (.unavailable, .unavailable)] {
            let desk = try await Desk()
            try desk.set(DictationSettings(language: "ja-JP"))
            desk.engine.supports["ja-JP"] = support
            #expect(await desk.bench.outcome() == .failed(.told, tip.text))
            #expect(desk.engine.begun.isEmpty && desk.captures.isEmpty && desk.held.isEmpty && desk.tip == tip)
            desk.send(.act)
            #expect(desk.bench.fakes.reveal.targets == [.feature("speech", anchor: "language")])
        }
    }
    @Test("没设语言时照系统语言的次序取第一个能用的") func language() async throws {
        let engine = FakeEngine()
        #expect(Languages.standard(["zh-Hans-CN", "en-US"], engine) == "zh-CN")
        #expect(Languages.standard(["zh-Hant-TW", "en-GB"], engine) == "en-US")
        #expect(Languages.standard(["fr-FR"], engine) == nil)
        #expect(Languages.match("zh-Hans-US", in: ["zh-CN", "zh-TW"]) == "zh-CN" && Languages.match("en-AU", in: ["en-GB", "en-US"]) == "en-US")
        #expect(Languages.plain("zh-Hans-CN") == "zh-CN" && Languages.plain("en") == "en-US" && Languages.plain(nil) == "zh-CN")
    }
    @Test("界面选了英文、系统首选日文时，默认仍听日文") func languageIgnoresInterface() {
        let engine = FakeEngine()
        engine.supports["ja-JP"] = .ready
        // 应用里选的语言只写在应用自己的域。
        let system = Words.systemLanguages(otherwise: []) { _, domain in domain == kCFPreferencesAnyApplication ? ["ja-JP", "en-JP"] : ["en"] }
        #expect(Languages.standard(system, engine) == "ja-JP" && DictationEnvironment.system.preferredLanguages() == Words.systemLanguages)
    }
    @Test("没有麦克风：提示去选；指定的设备原样传下去") func device() async throws {
        let desk = try await Desk()
        try desk.set(DictationSettings(microphone: .init(id: "usb", name: "USB 麦克风")))
        desk.prepare = { $0.failure = .noDevice }
        #expect(await desk.bench.outcome() == .failed(.told, "没有可用的麦克风"))
        #expect(desk.capture.device == "usb" && desk.held.isEmpty && desk.engine.works[0].log.withLock { $0 } == ["cancel"])
        desk.send(.act)
        #expect(desk.bench.fakes.reveal.targets == [.feature("speech", anchor: "microphone")])
    }

    // MARK: 关闭功能

    @Test("收音中、转写中、校对中关闭功能，账本与订阅都归零") func shutdown() async throws {
        for stage in 0..<4 {
            let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
            try desk.set(DictationSettings(insertsIntoOtherApps: true))
            try await desk.listen()
            if stage > 0 { desk.send(.stop); #expect(await eventually { desk.isTranscribing }) }
            if stage > 1 { desk.engine.send(.final("字")); #expect(await eventually { desk.review != nil && desk.isIdle }) }
            if stage > 2 { insertion.writing = Gate(); desk.send(.deliver); #expect(await eventually { insertion.inserted.count == 1 }); insertion.writing?.open() }
            try await desk.bench.runtime.disable([DictationComponent.manifest.id])
            desk.engine.send(.final("迟到"))
            #expect(desk.held.isEmpty && desk.bench.events.observerCount == 0 && desk.fronts == 0 && insertion.live == 0)
            #expect(desk.surface.state.isEmpty && !desk.capture.isRunning)
        }
    }
    @Test("待命时什么都没开") func idle() async throws {
        let desk = try await Desk()
        #expect(desk.surface.states.isEmpty && desk.captures.isEmpty && desk.engine.asked.isEmpty && desk.held.isEmpty && desk.bench.events.observerCount == 0)
    }
}

extension Bench {
    /// 从菜单发起，等到它失败。该失败却开始收音时取消它，免得一直等下去。
    func outcome() async -> ActionError? {
        guard let task = try? router.start(Invocation(action: DictationComponent.start, source: .menu)) else { return nil }
        if await !eventually({ router.sessions.isEmpty }) { task.cancel(); Issue.record("没有失败，还在进行"); return nil }
        return await task.value.failure
    }
}
extension Result { var failure: Failure? { if case .failure(let error) = self { error } else { nil } } }
