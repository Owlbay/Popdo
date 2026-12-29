import AppKit
import Contracts
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 停顿后自动翻译，与记住了确认的外接路线自动发送。
@MainActor @Suite struct PanelPauseTests {
    // MARK: 本机

    @Test("改字后停够半秒才开始，早一点都不动") func startsAfterPause() async throws {
        let desk = Desk(), model = desk.open()
        model.edit("one")
        await desk.clock.advance(.milliseconds(499))
        #expect(model.phase == .idle && desk.local.runs.isEmpty)
        await desk.clock.advance(.milliseconds(1))
        #expect(await eventually { model.shown == "译one" })
        #expect(desk.local.runs.count == 1)
    }
    @Test("到点前再改字就重新计，只开始一次，译的是最后的字") func restartsTimer() async throws {
        let desk = Desk(), model = desk.open()
        model.edit("one")
        await desk.clock.advance(.milliseconds(400))
        model.edit("one two")
        await desk.clock.advance(.milliseconds(400))
        #expect(desk.local.runs.isEmpty)
        await desk.clock.advance(.milliseconds(100))
        #expect(await eventually { model.shown == "译one two" })
        await desk.clock.advance(.seconds(5))
        #expect(desk.local.requests.map(\.segments) == [["one two"]])
    }
    @Test("到点前自己点了「翻译」，不再自动来一次") func pressedFirst() async throws {
        let desk = Desk(), model = desk.open()
        model.edit("one"); model.translate()
        #expect(await eventually { model.isDone })
        await desk.clock.advance(.seconds(5))
        #expect(model.isDone && desk.local.runs.count == 1)
    }
    @Test("改回原样不重发，译文、语言都恢复；中间清空过也一样") func revert() async throws {
        let desk = Desk(), model = await desk.done(.text("one"))
        let before = model.phase
        model.edit("one!"); model.edit("one")
        #expect(model.phase == .stale("译one"))
        await desk.clock.advance(.milliseconds(500))
        #expect(model.phase == before && model.detected == "en" && model.main == .copy && desk.local.runs.count == 1)
        model.edit(""); model.edit("one")
        await desk.clock.advance(.milliseconds(500))
        #expect(model.phase == before && desk.local.runs.count == 1)
        #expect(await model.pin()?.value == true)   // 恢复的是完整的一份
        // 自己点的照样重来。
        model.edit("one!"); model.edit("one"); model.translate()
        #expect(await eventually { model.isDone } && desk.local.runs.count == 2)
    }
    @Test("改回的只是上上份：眼前这份不是它译的，照常重来") func revertsOnlyLatest() async throws {
        let desk = Desk(), model = await desk.done(.text("one"))
        model.edit("two")
        await desk.clock.advance(.milliseconds(500))
        #expect(await eventually { model.shown == "译two" })
        model.edit("one")
        await desk.clock.advance(.milliseconds(500))
        #expect(await eventually { model.shown == "译one" } && desk.local.runs.count == 3)
    }
    @Test("译到一半就改字又改回：那次没译完，重新来") func revertWhileRunning() async throws {
        let desk = Desk()
        desk.local.onStart = { $0.send(.partial("一半")) }
        let model = desk.open(.text("one"))
        #expect(await eventually { model.shown == "一半" })
        model.edit("one!"); model.edit("one")
        await desk.clock.advance(.milliseconds(500))
        #expect(desk.local.requests.map(\.segments) == [["one"], ["one"]])
    }
    @Test("失败后不自动再试，下一次改字才再来") func failure() async throws {
        let desk = Desk()
        desk.local.onStart = { $0.send(.failed(.offline)) }
        let model = desk.open()
        model.edit("one")
        await desk.clock.advance(.milliseconds(500))
        #expect(await eventually { model.phase == .failed(.offline) })
        await desk.clock.advance(.seconds(60))
        #expect(model.phase == .failed(.offline) && desk.local.runs.count == 1)
        model.edit("one!")
        await desk.clock.advance(.milliseconds(500))
        #expect(desk.local.runs.count == 2)
    }
    @Test("关掉「停止输入后自动翻译」就不开始，到点时才看；点「翻译」照旧") func switchedOff() async throws {
        let desk = Desk(), model = await desk.done(.text("one"))
        model.edit("two")
        desk.isAutomatic = false
        await desk.clock.advance(.seconds(5))
        #expect(model.phase == .stale("译one") && desk.local.runs.count == 1)
        model.edit("one")   // 改回原样也不动
        await desk.clock.advance(.seconds(5))
        #expect(model.phase == .stale("译one"))
        model.translate()
        #expect(await eventually { model.isDone } && desk.local.runs.count == 2)
    }
    @Test("空白、走不了、关了窗、图改过：到点什么也不做") func nothingToDo() async throws {
        let desk = Desk(), blank = desk.open(), closed = desk.open(), image = ContentSource()
        let outdated = await desk.done(.lines([TextLine("one")]), following: image.current), count = desk.local.runs.count
        blank.edit(" \n"); closed.edit("one"); closed.close()
        outdated.edit("two"); image.advance()
        await desk.clock.advance(.seconds(5))
        #expect(blank.phase == .idle && outdated.phase == .outdated && desk.local.runs.count == count)
        let blocked = desk.open()
        blocked.edit("one")
        try await desk.bench.runtime.disable(["translate.system", "translate.remote"])
        try desk.bench.runtime.enable(["translate.system"])   // 限制解除后也不替用户重来
        await desk.clock.advance(.seconds(5))
        #expect(blocked.phase == .idle && desk.local.runs.count == count)
    }
    @Test("只在原文框里选一段不触发") func selecting() async throws {
        let desk = Desk(), model = await desk.done(.text("one\ntwo"))
        model.selection = "two"
        await desk.clock.advance(.seconds(5))
        #expect(model.isDone && desk.local.runs.count == 1)
    }
    @Test("刚打完字就换语言，停够了照样译，用新的语言") func languageWhilePausing() async throws {
        let desk = Desk(), model = desk.open()
        model.edit("one"); model.setTarget("ja")
        #expect(desk.local.runs.isEmpty)
        await desk.clock.advance(.milliseconds(500))
        #expect(desk.local.requests == [TranslationRequest(segments: ["one"], from: nil, to: "ja", route: .system)])
    }
    @Test("缺语言包时停在「下载…」，不自己下载") func pack() async throws {
        let desk = Desk()
        desk.local.onStart = { $0.send(.waiting(.pack("ja"))) }
        let model = desk.open()
        model.edit("one")
        await desk.clock.advance(.milliseconds(500))
        #expect(await eventually { model.phase == .waiting(.pack("ja")) })
        #expect(desk.local.last?.proceeds == 0)
    }

    // MARK: 外接

    @Test("没记住的停够一秒走到待发送，出口没被要求弹框") func notRemembered() async throws {
        let desk = Desk()
        desk.kit.prefer(TranslateBench.deepL)
        let model = desk.open()
        model.edit("one")
        await desk.clock.advance(.milliseconds(999))
        #expect(desk.remote.runs.isEmpty)
        await desk.clock.advance(.milliseconds(1))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        await desk.settle()
        #expect(desk.remote.runs.count == 1 && desk.remote.last?.asks == [])
    }
    @Test("记住了的停够一秒发送恰好一次，不许弹框") func remembered() async throws {
        let desk = Desk()
        desk.preferRemembered()
        let model = desk.open()
        model.edit("one")
        await desk.clock.advance(.milliseconds(999))
        #expect(desk.remote.runs.isEmpty)
        await desk.clock.advance(.milliseconds(1))
        #expect(await eventually { model.phase == .running(.sending, partial: nil) })
        desk.remote.last?.finish()
        #expect(await eventually { model.shown == "译one" })
        await desk.clock.advance(.seconds(5))
        #expect(desk.remote.runs.count == 1 && desk.remote.last?.asks == [false])
    }
    @Test("以为记住了、出口却不放行：停在待发送，不反复试；点「发送…」才许弹框") func withheld() async throws {
        let desk = Desk()
        desk.preferRemembered()
        desk.remote.onStart = { run in
            run.onProceed = { [unowned run] in run.send(.waiting(.confirm)) }
            run.send(.waiting(.confirm))
        }
        let model = desk.open(.text("one"))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        await desk.settle()
        #expect(desk.remote.last?.asks == [false])
        model.press(.send)
        #expect(desk.remote.last?.asks == [false, true])
    }
    @Test("记住了的：带着原文打开、换语言、换路线、对调都发出去") func remembersElsewhere() async throws {
        let desk = Desk()
        desk.remote.onStart = { run in
            run.onProceed = { [unowned run] in run.finish() }
            run.send(.waiting(.confirm))
        }
        desk.preferRemembered()
        let model = desk.open(.text("one"))
        #expect(await eventually { model.isDone })
        model.setTarget("ja")
        #expect(await eventually { model.isDone && desk.remote.runs.count == 2 })
        model.swap()
        #expect(await eventually { model.isDone && desk.remote.runs.count == 3 })
        model.setRoute(TranslateBench.system)
        #expect(await eventually { model.isDone && desk.local.runs.count == 1 })
        model.setRoute(try #require(desk.remote.routes.first))
        #expect(await eventually { model.isDone && desk.remote.runs.count == 4 })
        #expect(desk.remote.runs.allSatisfy { $0.asks == [false] })
    }
    @Test("发送中点「取消」回到待发送，不会自己又发出去") func cancelStays() async throws {
        let desk = Desk()
        desk.preferRemembered()
        let model = desk.open(.text("one"))
        #expect(await eventually { model.phase == .running(.sending, partial: nil) })
        model.stop()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        await desk.settle()
        #expect(desk.remote.runs.count == 2 && desk.remote.last?.asks == [])
    }
    @Test("译到一半叫停后改字又改回：留着那一半，不重发") func revertUnfinished() async throws {
        let desk = Desk()
        desk.preferRemembered()
        let model = desk.open(.text("one"))
        #expect(await eventually { model.phase == .running(.sending, partial: nil) })
        desk.remote.last?.send(.partial("一半"))
        #expect(await eventually { model.shown == "一半" })
        model.stop()
        model.edit("one!"); model.edit("one")
        await desk.clock.advance(.seconds(1))
        #expect(model.phase == .unfinished("一半") && desk.remote.runs.count == 1)
    }

    // MARK: 外部入口

    @Test("别的应用带来的原文，记住了也停在待发送，换路线、语言后照旧；改过字才自动发") func fromOutside() async throws {
        let desk = Desk()
        desk.preferRemembered()
        let model = desk.open(.text("one"), isFromOutside: true)
        #expect(await eventually { model.phase == .waiting(.confirm) })
        model.setTarget("ja")
        #expect(await eventually { model.phase == .waiting(.confirm) })
        await desk.clock.advance(.seconds(5))
        #expect(desk.remote.runs.count == 2 && desk.remote.runs.allSatisfy { $0.asks.isEmpty })
        model.edit("one!")
        await desk.clock.advance(.seconds(1))
        #expect(await eventually { model.phase == .running(.sending, partial: nil) })
        #expect(desk.remote.last?.asks == [false])
        model.setTarget("fr")   // 改过之后就是用户自己的字
        #expect(await eventually { desk.remote.runs.count == 4 && desk.remote.last?.asks == [false] })
    }
    @Test("别的应用带来的原文，本机路线照旧立即开始") func fromOutsideLocal() async throws {
        let desk = Desk(), model = desk.open(.text("one"), isFromOutside: true)
        #expect(await eventually { model.shown == "译one" })
    }

    // MARK: 经组件打开

    /// 不出现窗口。
    private final class NoWindow: PanelSurface {
        var window: NSWindow? { nil }
        func mount(_ view: NSView) -> @MainActor () -> Void { {} }
        func stepAside() -> @MainActor () -> Void { {} }
        func bringForward() {}
        func close() {}
    }
    @Test("服务菜单、拖入算别的应用带来的，结果窗不算；设置里关掉自动翻译当场生效") func throughComponent() async throws {
        let kit = TranslateBench([TranslatePanelComponent.self]), panel = try #require(kit.bench.runtime.activate("translate.panel").0 as? TranslatePanelComponent), clock = ManualClock()
        var models: [PanelModel] = [], remembered = TranslateBench.deepL
        panel.present = { model, _, _, _ in models.append(model); return NoWindow() }
        panel.tools.wait = { await clock.wait($0) }
        remembered.skipsConfirm = true
        kit.remote.routes = [remembered]
        kit.prefer(remembered)
        for entry in [.service, .intake, .resultPanel] as [EntryID] { try await kit.bench.run("translate.text", from: entry, input: .text("one")) }
        #expect(await eventually { models.map(\.phase) == [.waiting(.confirm), .waiting(.confirm), .running(.sending, partial: nil)] })
        #expect(kit.remote.runs.map(\.asks) == [[], [], [false]])

        let store = kit.bench.fakes.vault.preferences("translate.panel", version: 1)
        models[0].edit("two")
        PanelPreferences.update(store) { $0.autoTranslates = false }
        await clock.advance(.seconds(1))
        #expect(kit.remote.runs.count == 3)
        models[0].edit("three")
        PanelPreferences.update(store) { $0.autoTranslates = nil }   // 没设过就是开着
        await clock.advance(.seconds(1))
        #expect(kit.remote.requests.last?.segments == ["three"] && kit.remote.runs.count == 4)
    }
}
