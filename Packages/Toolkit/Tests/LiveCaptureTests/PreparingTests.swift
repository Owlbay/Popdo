import AppKit
import Contracts
@testable import LiveCapture
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 准备 {
    let studio = Studio()

    @Test func 准备时占着席位_第二个请求被拒并得知占用者_取消后全部放掉() async throws {
        #expect(studio.isClean)
        let call = Invocation(action: "record", source: .menu), preparation = try await studio.prepare(Studio.plan(), for: call)
        #expect(studio.center.occupancy?.component == "test.record" && studio.center.occupancy?.invocation == call.id)
        #expect(studio.ledger.entries().map(\.label) == ["实时采集"])
        let other = Owner(component: "test.scroll", ledger: studio.ledger)
        #expect(await thrown { _ = try await studio.prepare(Studio.plan("长截图"), as: other) } == .busy("test.record", call.id))
        #expect(studio.surfaces.count == 1)   // 被拒的没有闪出窗口
        studio.framing.send(.cancel)
        #expect(await studio.waiting(preparation).value.failure == .cancelled)
        #expect(studio.isClean && studio.permissions.asked.isEmpty)
        _ = try await studio.prepare(Studio.plan("长截图"), as: other)
    }

    @Test func 准备条与倒计时都能带回最前_让开给授权时与结束后不能() async throws {
        let preparation = try await studio.prepare(Studio.plan(target: studio.region, countsDown: true)), surface = studio.surface, gate = Gate()
        let waiting = studio.waiting(preparation)
        preparation.reveal()
        #expect(preparation.canReveal && surface.reveals == 1)
        studio.permissions.onRequest = { _ in await gate.wait(); return true }
        studio.framing.send(.defaultMicrophone)
        #expect(await eventually { gate.arrivals == 1 } && surface.isAside)
        preparation.reveal()
        #expect(!preparation.canReveal && surface.reveals == 1)
        gate.open()
        #expect(await eventually { !surface.isAside } && preparation.canReveal)
        studio.framing.send(.start)
        #expect(await eventually { studio.ticks.count == 1 })
        preparation.reveal()
        #expect(surface.reveals == 2 && studio.framing.stage == .counting(left: 3, of: 3))   // 不打断倒计时
        studio.framing.send(.skip)
        guard case .started(let session) = try await waiting.value.get() else { Issue.record("没有开始"); return }
        preparation.reveal()
        #expect(!preparation.canReveal && surface.reveals == 2)
        await session.stop()

        let other = try await studio.prepare(Studio.plan())
        studio.framing.send(.cancel)
        #expect(!other.canReveal)
        _ = await studio.waiting(other).value
    }

    @Test func 目标不在_没有权限_都不留窗口() async throws {
        #expect(await thrown { _ = try await studio.prepare(Studio.plan(target: .window(.init(number: 99, processID: 1)))) } == .stale)
        studio.permissions.granted = []
        #expect(await thrown { _ = try await studio.prepare(Studio.plan()) } == .needsPermission(.screenCapture))
        #expect(studio.surfaces.isEmpty && studio.isClean)
    }

    @Test(arguments: [SystemEvent.locked, .willSleep, .displaysChanged]) func 锁屏_休眠_屏幕变了就结束准备(_ event: SystemEvent) async throws {
        let waiting = studio.waiting(try await studio.prepare(Studio.plan()))
        studio.events.send(.unlocked); studio.events.send(.displaysChanged)   // 屏幕其实没变
        #expect(studio.center.occupancy != nil)
        studio.screens = [Studio.screen(2)]
        studio.events.send(event)
        #expect(await waiting.value.failure == .stale)
        #expect(studio.isClean)
    }

    @Test func Task取消_组件停用都收走() async throws {
        let waiting = studio.waiting(try await studio.prepare(Studio.plan()))
        waiting.cancel()
        #expect(await waiting.value.failure == .cancelled)
        #expect(studio.isClean)
        // 停用后没有人再来取结果，也要当场收走。
        let preparation = try await studio.prepare(Studio.plan())
        studio.owner.revoke()
        #expect(studio.isClean)
        #expect(await studio.waiting(preparation).value.failure == .disabled("test.record"))
        #expect(await thrown { _ = try await studio.prepare(Studio.plan()) } == .disabled("test.record"))
    }

    /// 「开始」已经排在队里，紧跟着就不能录了。
    @Test func 点开始后马上锁屏_停用_取消_都不开始() async throws {
        for (step, wanted) in [ActionError.stale, .cancelled, .cancelled, .disabled("test.record")].enumerated() {
            let waiting = studio.waiting(try await studio.prepare(Studio.plan(target: studio.region)))
            await studio.settle()
            studio.framing.send(.start)
            switch step {
            case 0: studio.events.send(.locked)
            case 1: studio.framing.send(.cancel)
            case 2: waiting.cancel()
            default: studio.owner.revoke()
            }
            #expect(await waiting.value.failure == wanted)
            #expect(studio.surface.outlines.isEmpty && studio.isClean)
        }
    }
    /// 倒计时里条是藏着的，变得太大要让它带着原因回来。
    @Test(arguments: [false, true]) func 倒计时里窗口变得太大_回到选择(_ skips: Bool) async throws {
        let waiting = studio.waiting(try await studio.prepare(Studio.plan(target: studio.window, countsDown: true) { $0.width > 120 ? "范围太大，缩小后再录" : nil }))
        studio.framing.send(.start)
        for left in [3, 2, 1] {
            #expect(await eventually { studio.ticks.count == 4 - left })
            if left == 1 { studio.windows[0].frame.size.width = 160 }
            if left == 1, skips { studio.framing.send(.skip) } else { studio.ticks.last!.open() }
        }
        #expect(await eventually { studio.surface.framing?.stage == .choosing })
        _ = try #require(studio.surface.framing)   // 已经开始了就没有取景层
        #expect(studio.framing.refusal != nil && studio.surface.outlines.isEmpty && studio.center.occupancy != nil)
        studio.windows[0].frame.size.width = 120
        #expect(studio.framing.refresh() && studio.framing.isReady)
        studio.framing.send(.start)
        #expect(await eventually { studio.framing.stage == .counting(left: 3, of: 3) })
        studio.framing.send(.cancel)
        #expect(await waiting.value.failure == .cancelled)
    }

    @Test func 倒计时逐秒走_走完就绪_窗口收起只留黄框() async throws {
        let waiting = studio.waiting(try await studio.prepare(Studio.plan(target: studio.region, countsDown: true)))
        studio.framing.send(.start)
        for left in [3, 2, 1] {
            #expect(await eventually { studio.ticks.count == 4 - left })
            #expect(studio.framing.stage == .counting(left: left, of: 3))
            studio.ticks.last!.open()
        }
        let outcome = try await waiting.value.get()
        guard case .started(let session) = outcome else { Issue.record("没有开始"); return }
        #expect(studio.surface.framing == nil && studio.surface.outlines.map(\.style) == [.solid] && studio.center.occupancy != nil)
        #expect(session.state == .ready && session.target == studio.region && session.geometry == LiveGeometry(width: 120, height: 80, scale: 2, fps: 30))
        #expect(studio.engine.takes.isEmpty)   // 使用者还没说开始
        await session.stop()
        #expect(studio.isClean)
    }

    @Test func 立即开始跳过倒计时_倒计时里取消放掉麦克风() async throws {
        studio.permissions.granted.insert(.microphone)
        var waiting = studio.waiting(try await studio.prepare(Studio.plan(target: studio.region, countsDown: true)))
        studio.framing.send(.skip)   // 还没开始数，不算
        studio.framing.send(.start)
        #expect(await eventually { studio.ticks.count == 1 })
        studio.framing.send(.skip)
        guard case .started(let session) = try await waiting.value.get() else { Issue.record("没有开始"); return }
        await session.stop()

        waiting = studio.waiting(try await studio.prepare(Studio.plan(target: studio.region, countsDown: true)))
        studio.framing.send(.defaultMicrophone)
        #expect(await eventually { studio.microphoneUser?.title == "录屏" })
        studio.framing.send(.start)
        #expect(await eventually { studio.ticks.count == 2 })
        studio.framing.send(.cancel)
        #expect(await waiting.value.failure == .cancelled)
        #expect(studio.microphoneUser == nil && studio.isClean)
        studio.ticks.forEach { $0.open() }   // 迟到的滴答无人理会
        #expect(await thrown { _ = try await studio.prepare(Studio.plan()) } == nil)
    }

    @Test func 倒计时里窗口关了回到选择_不换别的窗口() async throws {
        _ = studio.waiting(try await studio.prepare(Studio.plan(target: studio.window, countsDown: true)))
        studio.framing.send(.start)
        #expect(await eventually { studio.ticks.count == 1 })
        studio.windows.removeFirst()
        await studio.look()
        #expect(studio.framing.stage == .lost && studio.framing.target == nil && !studio.framing.isReady)
        studio.framing.proceed()
        #expect(studio.framing.stage == .choosing && studio.framing.window == nil && studio.center.occupancy != nil)
        // 重新选了再开始，上一次倒计时迟到的滴答不算在这一次里。
        studio.framing.pick(); studio.framing.send(.start)
        #expect(await eventually { studio.ticks.count == 2 })
        studio.ticks[0].open()
        for _ in 0..<20 { await Task.yield() }
        #expect(studio.framing.stage == .counting(left: 3, of: 3) && studio.framing.window?.app == "备忘录")
        studio.framing.send(.cancel)
    }

    @Test func 点使用者的项即离开_带上选定的位置并放掉席位() async throws {
        let items: [LiveBarItem] = [.segment(label: "输出", options: [.init(id: "video", title: "视频"), .init(id: "gif", title: "动图")], selected: "video")]
        let preparation = try await studio.prepare(Studio.plan(target: studio.region, items: items))
        studio.framing.send(.leave("gif"))
        guard case .left(let item, let target) = try await preparation.outcome() else { Issue.record("没有离开"); return }
        #expect(item == "gif" && target == studio.region && studio.isClean)
    }

    @Test func 记住取景方式与倒计时_声音不记_只有一种方式的不改写() async throws {
        studio.permissions.granted.insert(.microphone)
        var preparation = try await studio.prepare(Studio.plan())
        #expect(studio.framing.mode == .region && studio.framing.countdown == .three)
        studio.framing.choose(.window); studio.framing.choose(LiveCountdown.five)
        studio.framing.system = true; studio.framing.send(.defaultMicrophone)
        #expect(await eventually { studio.framing.microphone != nil })
        studio.framing.send(.cancel); _ = await studio.waiting(preparation).value

        let again = Studio(preferences: studio.preferences)
        preparation = try await again.prepare(Studio.plan("长截图", audio: [], modes: [.region]))
        #expect(again.framing.mode == .region)
        again.framing.choose(LiveCountdown.ten)
        again.framing.send(.cancel); _ = await again.waiting(preparation).value
        preparation = try await again.prepare(Studio.plan())
        #expect(again.framing.mode == .window && again.framing.countdown == .ten)
        #expect(again.framing.audio.isSilent && again.microphoneUser == nil)
        // 设置页经服务读写同一个值。
        let service = again.center.service(for: again.ledger.host)
        service.countdown = .off
        #expect(Studio(preferences: studio.preferences).center.service(for: again.ledger.host).countdown == .off)
    }

    @Test func 先说清楚再预览_范围太大不能开始() async throws {
        _ = try await studio.prepare(Studio.plan(target: studio.region, note: "不含刚才的标注和遮挡") { $0.width > 100 ? "范围太大，缩小后再录" : nil })
        #expect(studio.framing.stage == .noting("不含刚才的标注和遮挡") && !studio.framing.isReady)
        studio.framing.proceed()
        #expect(studio.framing.refusal == "范围太大，缩小后再录" && !studio.framing.isReady)
        studio.framing.nudge(-40, 0, resizes: true)
        #expect(studio.framing.isReady && studio.framing.size == "80 × 80")
    }
}

@MainActor @Suite struct 准备里的麦克风 {
    let studio = Studio()

    @Test func 不开麦克风就不请求权限也不占用() async throws {
        studio.permissions.granted = [.screenCapture]
        let session = try await studio.ready(system: true)
        #expect(studio.permissions.asked.isEmpty && studio.microphoneUser == nil && session.audio == LiveAudio(system: "全部应用"))
        try await session.start(delivering: Tape())
        #expect(studio.engine.last.config.microphone == nil && studio.engine.last.config.recordsSystemAudio)
        await session.stop()
    }
    @Test func 打开时才请求_问的时候取景层让开_允许后占用系统的那一个() async throws {
        let gate = Gate()
        studio.permissions.onRequest = { _ in await gate.wait(); return true }
        _ = try await studio.prepare(Studio.plan())
        studio.framing.send(.defaultMicrophone)
        #expect(await eventually { gate.arrivals == 1 })
        #expect(studio.surface.isAside && studio.permissions.asked == [.microphone] && studio.microphoneUser == nil)
        gate.open()
        #expect(await eventually { studio.framing.microphone == Studio.mic })
        #expect(!studio.surface.isAside && studio.microphoneUser?.title == "录屏")
        studio.framing.send(.microphone("usb"))   // 换一个设备，占用还是那一份
        #expect(await eventually { studio.framing.microphone == Studio.other })
        studio.framing.send(.microphone(nil))
        #expect(studio.framing.microphone == nil && studio.microphoneUser == nil)
    }
    @Test func 刚拒绝的不再追问_以前拒绝过的给出去处() async throws {
        _ = try await studio.prepare(Studio.plan())
        studio.framing.send(.defaultMicrophone)
        #expect(await eventually { studio.permissions.asked.count == 1 && !studio.surface.isAside })
        #expect(studio.prompts.asked.isEmpty && studio.framing.microphone == nil)
        studio.framing.send(.defaultMicrophone)
        #expect(await eventually { studio.prompts.asked.count == 1 && !studio.surface.isAside })
        #expect(studio.prompts.asked[0].title == "麦克风没有权限" && studio.prompts.asked[0].buttons.map(\.title) == ["不录麦克风", "打开系统设置"] && studio.prompts.asked[0].icon?.symbol == "mic.slash")
        #expect(studio.permissions.asked.count == 1 && studio.framing.microphone == nil && studio.microphoneUser == nil)
    }
    @Test func 英文的占用者写成标题() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Task { @MainActor in
                let studio = Studio()
                studio.permissions.granted.insert(.microphone)
                let hold = try studio.microphone.service(for: Owner(component: "test.dictation", ledger: studio.ledger)).acquire(as: "Dictation", for: InvocationID())
                _ = try await studio.prepare(Studio.plan())
                studio.framing.send(.defaultMicrophone)
                #expect(await eventually { !studio.prompts.asked.isEmpty })
                #expect(studio.prompts.asked.first?.title == "Dictation Is Using the Microphone")
                hold.release()
            }.value
        }
    }
    @Test func 听写占着时说明占用者_不打断它() async throws {
        studio.permissions.granted.insert(.microphone)
        let dictation = Owner(component: "test.dictation", ledger: studio.ledger), hold = try studio.microphone.service(for: dictation).acquire(as: "听写", for: InvocationID())
        _ = try await studio.prepare(Studio.plan())
        studio.framing.send(.defaultMicrophone)
        #expect(await eventually { !studio.prompts.asked.isEmpty && !studio.surface.isAside })
        #expect(studio.prompts.asked[0].title == "听写正在用麦克风" && studio.prompts.asked[0].buttons.map(\.title) == ["取消", "不录麦克风"] && studio.prompts.asked[0].icon?.symbol == "mic")
        #expect(studio.framing.microphone == nil && studio.microphoneUser?.title == "听写")
        hold.release()
        studio.framing.send(.defaultMicrophone)
        #expect(await eventually { studio.microphoneUser?.title == "录屏" })
    }
    @Test func 没有设备可以重试_授权时取消了就不再占用() async throws {
        studio.permissions.granted.insert(.microphone)
        studio.devices = []
        studio.prompts.answer = { _ in studio.devices = [Studio.mic]; return Answer(button: "other") }
        _ = try await studio.prepare(Studio.plan())
        studio.framing.send(.defaultMicrophone)
        #expect(await eventually { studio.framing.microphone == Studio.mic })
        #expect(studio.prompts.asked.map(\.title) == ["麦克风用不了"])

        let late = Studio(), gate = Gate()
        late.permissions.onRequest = { _ in await gate.wait(); return true }
        let preparation = try await late.prepare(Studio.plan())
        late.framing.send(.defaultMicrophone)
        #expect(await eventually { gate.arrivals == 1 })
        late.framing.send(.cancel)
        _ = await late.waiting(preparation).value
        gate.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(late.microphoneUser == nil && late.isClean)
    }
    @Test func 没有协调服务或使用者不要就没有麦克风() async throws {
        let bare = Studio(hasMicrophone: false)
        _ = try await bare.prepare(Studio.plan())
        #expect(bare.framing.devices == nil)
        _ = try await studio.prepare(Studio.plan(audio: []))
        #expect(studio.framing.devices == nil)
    }
}
