import Contracts
import Foundation
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

@MainActor @Suite struct PanelStartTests {
    @Test("带着原文打开，本机路线立即开始") func localStarts() async throws {
        let desk = Desk(), model = await desk.done(.text("one\n\ntwo"))
        #expect(model.shown == "译one\n译two")
        #expect(desk.local.requests == [TranslationRequest(segments: ["one", "two"], from: nil, to: "zh-Hans", route: .system)])
        #expect(model.detected == "en" && model.from == nil)
        #expect(desk.remote.runs.isEmpty)
    }
    @Test("带着原文打开，外接路线停在待发送，没有确认") func remoteWaits() async throws {
        let desk = Desk()
        desk.kit.prefer(TranslateBench.deepL)
        let model = desk.open(.text("one"))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        await desk.settle()
        #expect(desk.remote.last?.proceeds == 0 && desk.local.runs.isEmpty)
        #expect(model.main == .copy && !model.canUseMain)
        #expect(model.notice == PanelNotice(lead: .symbol("server.rack"), text: "DeepL", buttons: [.send]))
    }
    @Test("点「翻译」时外接直接弹确认；取消确认框回到待发送，不会自己再弹") func remoteAsksOnce() async throws {
        let desk = Desk()
        desk.kit.prefer(TranslateBench.deepL)
        let model = desk.open()
        #expect(model.main == .translate && !model.canUseMain)
        model.edit("one")
        #expect(model.canUseMain && desk.remote.runs.isEmpty)
        model.pressMain()
        #expect(await eventually { desk.remote.last?.proceeds == 1 })
        desk.remote.last?.send(.waiting(.confirm))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        await desk.settle()
        #expect(desk.remote.last?.proceeds == 1)
        model.translate()   // ⌘⏎ 等于点「发送…」
        #expect(desk.remote.last?.proceeds == 2 && desk.remote.runs.count == 1)
    }
    @Test("连按「发送…」与 ⌘⏎ 只放行一次；取消确认框之后才能再来") func sendsOnce() async throws {
        let desk = Desk()
        desk.remote.onStart = { $0.send(.waiting(.confirm)) }   // 确认框弹着，还没有下一个事件
        desk.kit.prefer(TranslateBench.deepL)
        let model = desk.open(.text("one"))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        model.press(.send); model.press(.send); model.translate()
        #expect(desk.remote.last?.proceeds == 1 && desk.remote.runs.count == 1)
        desk.remote.last?.send(.waiting(.confirm))
        await desk.settle()
        model.press(.send)
        #expect(desk.remote.last?.proceeds == 2)
    }
    @Test("空白原文不开始") func blank() async throws {
        let desk = Desk(), model = desk.open(.text(" \n "))
        model.translate()
        #expect(model.phase == .idle && desk.local.runs.isEmpty)
    }
    @Test("来自识别行时标出行数，改过原文就撤掉") func recognized() async throws {
        let desk = Desk(), model = await desk.done(.lines([TextLine("one", confidence: 0.5), TextLine("two")]))
        #expect(model.recognized == 2 && model.text == "one\ntwo")
        model.edit("one\ntwo!")
        #expect(model.recognized == nil)
        let plain = await desk.done()
        #expect(plain.recognized == nil)
    }
    @Test("原文里选中一段时只送那一段；等着确认时改了选区，按新选的重新来") func selection() async throws {
        let desk = Desk()
        desk.kit.prefer(TranslateBench.deepL)
        let model = desk.open(.text("one\ntwo"))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        model.selection = "two"
        model.press(.send)
        #expect(await eventually { desk.remote.last?.proceeds == 1 })
        #expect(desk.remote.requests.map(\.segments) == [["one", "two"], ["two"]])
        #expect(desk.remote.runs.first?.proceeds == 0)
        model.selection = " "   // 只选了空白等于没选
        model.edit("one\ntwo\nthree")
        model.translate()
        #expect(desk.remote.requests.last?.segments == ["one", "two", "three"])
    }
}

@MainActor @Suite struct PanelEditingTests {
    @Test("改字后旧译文过期，不能复制也不能钉住；再翻才更新") func editing() async throws {
        let desk = Desk(), model = await desk.done(.text("one"))
        model.edit("one!")
        #expect(model.phase == .stale("译one") && desk.local.runs.count == 1)
        #expect(model.main == .translate && model.canUseMain)
        model.copy(); model.pin()
        await desk.settle()
        #expect(desk.kit.clipboard.texts.isEmpty && desk.kit.handoff.performed.isEmpty)
        model.pressMain()
        #expect(await eventually { model.shown == "译one!" })
        model.edit("")
        #expect(model.phase == .idle)
    }
    @Test("先发甲、改字、再发乙，甲迟到也写不进来") func late() async throws {
        let desk = Desk()
        desk.local.onStart = { _ in }
        let model = desk.open(.text("甲"))
        let first = try #require(desk.local.last)
        first.send(.partial("译甲的一半"))
        #expect(await eventually { model.shown == "译甲的一半" })
        model.edit("乙")
        #expect(model.phase == .stale("译甲的一半") && first.cancels == 1)
        first.finish()
        await desk.settle()
        #expect(model.phase == .stale("译甲的一半"))
        model.translate()
        desk.local.last?.finish()
        first.send(.partial("还在来"))
        #expect(await eventually { model.shown == "译乙" })
        await desk.settle()
        #expect(model.shown == "译乙")
    }
    @Test("结果已经走到半路时改字，不论走到哪一步都写不进来", arguments: 0..<8) func racing(_ steps: Int) async throws {
        let desk = Desk()
        desk.local.onStart = { _ in }
        let model = desk.open(.text("甲"))
        await desk.settle()
        desk.local.last?.finish()
        for _ in 0..<steps where !model.isDone { await Task.yield() }
        model.edit("乙")
        let phase = model.phase
        #expect(phase == .idle || phase == .stale("译甲"))
        await desk.settle()
        #expect(model.phase == phase && model.detected == nil)
    }
    @Test("待发送时改字，这次发送作废") func editingWhileWaiting() async throws {
        let desk = Desk()
        desk.kit.prefer(TranslateBench.deepL)
        let model = desk.open(.text("one"))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        model.edit("two")
        #expect(model.phase == .idle && desk.remote.last?.cancels == 1)
        model.press(.send)
        #expect(desk.remote.last?.proceeds == 0)
    }
    @Test("对调语向：译文成为原文，旧译文作废，按新语向重来") func swapping() async throws {
        let desk = Desk(), model = await desk.done(.text("one"))
        desk.local.onStart = { _ in }
        model.swap()
        #expect(model.text == "译one" && model.from == "zh-Hans" && model.to == "en")
        #expect(model.shown == nil)
        #expect(desk.local.requests.last == TranslationRequest(segments: ["译one"], from: "zh-Hans", to: "en", route: .system))
        desk.local.last?.finish(from: "zh-Hans")
        #expect(await eventually { model.shown == "译译one" })
    }
    @Test("外接对调后停回待发送，不会自己发") func swappingRemote() async throws {
        let desk = Desk(), (model, run) = try await desk.sending("one")
        run.finish()
        #expect(await eventually { model.isDone })
        model.swap()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        await desk.settle()
        #expect(desk.remote.runs.count == 2 && desk.remote.last?.proceeds == 0)
    }
    @Test("自动而还没认出语言时不能对调") func swapNeedsSource() async throws {
        let desk = Desk(), model = desk.open()
        #expect(!model.canSwap)
        model.swap()
        #expect(model.from == nil && model.to == "zh-Hans")
        model.setSource("ja")
        #expect(model.canSwap)
        model.swap()
        #expect(model.from == "zh-Hans" && model.to == "ja" && desk.local.runs.isEmpty)
    }
    @Test("译好后换目标语言立即重来；还没翻过时只是换掉") func target() async throws {
        let desk = Desk(), idle = desk.open()
        idle.setTarget("ja")
        #expect(idle.phase == .idle && desk.local.runs.isEmpty)
        let model = await desk.done()
        model.setTarget("fr")
        #expect(desk.local.requests.last?.to == "fr")
        #expect(await eventually { model.isDone })
    }
}

@MainActor @Suite struct PanelRunningTests {
    @Test("停止：有片段就留下并标未完成，仍能复制") func stopWithPartial() async throws {
        let desk = Desk(), (model, run) = try await desk.sending()
        run.send(.working(.receiving), .partial("登录失败"))
        #expect(await eventually { model.shown == "登录失败" })
        #expect(model.main == .stop && model.notice == nil)
        model.pressMain()
        #expect(model.phase == .unfinished("登录失败") && run.cancels == 1)
        #expect(model.notice?.buttons == [.copy, .retry(asks: true)])
        model.copy()
        #expect(await eventually { desk.kit.clipboard.texts == ["登录失败"] })
    }
    @Test("取消：一个字都没到时，外接回到待发送，本机回到空闲") func stopWithout() async throws {
        let desk = Desk(), (model, _) = try await desk.sending()
        #expect(model.notice == PanelNotice(lead: .busy, text: "DeepL", buttons: [.cancel]))
        model.press(.cancel)
        #expect(await eventually { model.phase == .waiting(.confirm) })
        #expect(desk.remote.last?.proceeds == 0)

        let other = Desk()
        other.local.onStart = { _ in }
        let local = other.open(.text("a"))
        local.stop()
        #expect(local.phase == .idle)
    }
    @Test("普通断流留下片段并标未完成，「重试…」重新确认") func interrupted() async throws {
        let desk = Desk(), (model, run) = try await desk.sending()
        run.send(.partial("一半"))
        run.drop()
        #expect(await eventually { model.phase == .unfinished("一半") })
        model.press(.retry(asks: true))
        #expect(await eventually { desk.remote.runs.count == 2 && desk.remote.last?.proceeds == 1 })
    }
    @Test("限制生效、回复不合规矩时片段一并丢弃", arguments: [TranslationFailure.badReply, .systemOnly, .engineClosed]) func discards(_ failure: TranslationFailure) async throws {
        let desk = Desk(), (model, run) = try await desk.sending()
        run.send(.partial("一半"), .failed(failure))
        #expect(await eventually { model.phase == .failed(failure) })
        #expect(model.shown == nil && !model.canUseMain)
    }
    @Test("缺语言包时停下等用户，点「下载…」才继续") func pack() async throws {
        let desk = Desk()
        desk.local.onStart = { run in
            run.onProceed = { [unowned run] in run.send(.working(.downloading("ja"))) }
            run.send(.waiting(.pack("ja")))
        }
        let model = desk.open(.text("a"))
        #expect(await eventually { model.phase == .waiting(.pack("ja")) })
        #expect(desk.local.last?.proceeds == 0)
        model.press(.download)
        #expect(await eventually { model.phase == .running(.downloading("ja"), partial: nil) })
        #expect(model.notice == PanelNotice(lead: .busy, text: "正在下载日语语言包", buttons: []))
    }
    @Test("下载途中又停下等语言包：原文没变，仍可再点下载，没有启动别的引擎") func packDeclined() async throws {
        let desk = Desk(), text = "ログインに失敗しました\nもう一度"
        desk.local.onStart = { run in
            run.onProceed = { [unowned run] in run.send(.working(.downloading("ja"))) }
            run.send(.detected("ja"), .waiting(.pack("ja")))
        }
        let model = desk.open(.text(text))
        #expect(await eventually { model.phase == .waiting(.pack("ja")) })
        let run = try #require(desk.local.last), before = model.notice
        for times in 1...2 {
            model.press(.download)
            #expect(await eventually { model.phase == .running(.downloading("ja"), partial: nil) })
            run.send(.waiting(.pack("ja")))   // 用户在系统的下载框里点了取消
            #expect(await eventually { model.phase == .waiting(.pack("ja")) })
            await desk.settle()
            #expect(model.phase == .waiting(.pack("ja")) && model.text == text && model.shown == nil)
            #expect(model.notice == before && model.notice?.buttons.contains(.download) == true && run.proceeds == times)
            #expect(model.route == TranslateBench.system && desk.local.runs.count == 1 && desk.remote.runs.isEmpty && run.cancels == 0)
        }
        // 第三次真的装好了：译的还是原来那几段。
        run.onProceed = { [unowned run] in run.finish(from: "ja") }
        model.press(.download)
        #expect(await eventually { model.isDone })
        #expect(run.request.segments == ["ログインに失敗しました", "もう一度"] && model.text == text && desk.remote.runs.isEmpty)
    }
    @Test("在途时账上记一笔，译完、关窗都清掉") func ledger() async throws {
        let desk = Desk(), (_, run) = try await desk.sending()
        #expect(desk.bench.ledger.entries(of: "translate.panel").map(\.label) == ["翻译"])
        run.finish()
        #expect(await eventually { desk.bench.ledger.entries(of: "translate.panel").isEmpty })
        let (second, _) = try await desk.sending()
        second.close()
        #expect(desk.bench.ledger.entries(of: "translate.panel").isEmpty && desk.remote.last?.cancels == 1)
    }
}

@MainActor @Suite struct PanelRouteTests {
    @Test("首选找不到时不换路线，说明原因并留着原文") func missing() async throws {
        let desk = Desk()
        desk.kit.preference.title = "公司网关"
        desk.kit.preference.preferred = .service("gone")
        let model = desk.open(.text("one"))
        #expect(model.phase == .blocked(.preferredMissing) && model.text == "one" && model.route.title == "公司网关")
        #expect(model.notice == PanelNotice(lead: .failure, text: "首选的翻译服务用不了", buttons: [.changeService]))
        model.translate()
        #expect(desk.local.runs.isEmpty && desk.remote.runs.isEmpty)
        // 用户自己换才换。
        model.setRoute(TranslateBench.system)
        #expect(await eventually { model.shown == "译one" })
        #expect(desk.kit.preference.preferred == .service("gone"))
    }
    @Test("换路线只管这一扇窗；换到外接停在待发送") func onlyThisTime() async throws {
        let desk = Desk(), model = await desk.done()
        model.setRoute(TranslateBench.youdao)
        #expect(await eventually { model.phase == .waiting(.confirm) })
        #expect(desk.remote.last?.proceeds == 0)
        #expect(desk.open(.text("b")).route == TranslateBench.system)
    }
    @Test("首选变了：空着的窗跟着变，已有译文的、自己选过路线的不变") func preferenceChanges() async throws {
        let desk = Desk(), done = await desk.done(), picked = desk.open(.text(""))
        picked.setRoute(TranslateBench.youdao)
        let idle = desk.open(.text(""))
        desk.kit.prefer(TranslateBench.deepL)
        #expect(idle.route == TranslateBench.deepL)
        #expect(done.route == TranslateBench.system && picked.route == TranslateBench.youdao)
        #expect(done.shown == "译a")
    }
    @Test("关掉引擎：在途的结束，迟到的片段写不进来；别的引擎还能用；再开也不自己重来") func engineOff() async throws {
        let desk = Desk(), (model, run) = try await desk.sending("one")
        run.send(.partial("一半"))
        #expect(await eventually { model.shown == "一半" })
        try await desk.bench.runtime.disable(["translate.remote"])
        run.send(.partial("迟到")); run.finish()
        await desk.settle()
        #expect(model.phase == .blocked(.closed(engine: "翻译接口")) && model.shown == nil && model.text == "one")
        #expect(model.notice == PanelNotice(lead: .none, text: "「翻译接口」未开启", buttons: [.changeService]))
        try desk.bench.runtime.enable(["translate.remote"])
        #expect(model.phase == .idle && desk.remote.runs.count == 1)
        model.setRoute(TranslateBench.system)
        model.translate()
        #expect(await eventually { model.shown == "译one" })
    }
    @Test("引擎关了，已经显示出来的译文还在，仍能复制") func resultSurvives() async throws {
        let desk = Desk(), model = await desk.done()
        try await desk.bench.runtime.disable(["translate.system"])
        #expect(model.isDone)
        model.pressMain()
        #expect(await eventually { desk.kit.clipboard.texts == ["译a"] })
    }
    @Test("「只用系统自带」：在途丢弃，给出用系统翻译的出路") func systemOnly() async throws {
        let desk = Desk(), (model, run) = try await desk.sending("one")
        run.send(.partial("一半"))
        #expect(await eventually { model.shown == "一半" })
        var limited = TranslateBench.deepL
        limited.state = .systemOnly
        desk.remote.routes = [limited]
        #expect(model.phase == .blocked(.systemOnly) && model.shown == nil && run.cancels == 1)
        #expect(model.notice?.buttons == [.useSystem])
        model.press(.useSystem)
        #expect(await eventually { model.shown == "译one" })
    }
    /// 真的服务目录里这个开关一打开，首选同时显示成系统自带，通知也不止来一回。
    @Test("「只用系统自带」连带首选变成系统自带：原因和出路都留着，不悄悄换路线", arguments: [true, false], [true, false])
    func systemOnlyKeepsReason(isSending: Bool, preferenceFirst: Bool) async throws {
        let desk = Desk(), model: PanelModel
        if isSending { model = try await desk.sending("one").0 } else {
            desk.kit.prefer(TranslateBench.deepL)
            model = desk.open(.text("one"))
            #expect(await eventually { model.phase == .waiting(.confirm) })
        }
        var limited = TranslateBench.deepL
        limited.state = .systemOnly
        if preferenceFirst { desk.kit.prefer(TranslateBench.system) }
        desk.remote.routes = [limited]
        if !preferenceFirst { desk.kit.prefer(TranslateBench.system) }
        desk.kit.preference.changes.send()
        desk.remote.changes.send()
        #expect(model.phase == .blocked(.systemOnly) && model.route.id == TranslateBench.deepL.id)
        #expect(model.notice == PanelNotice(lead: .none, text: "已设为只用系统自带", buttons: [.useSystem]))
        #expect(desk.local.runs.isEmpty && desk.remote.last?.cancels == 1)
        // 关掉限制：回到原来那条，不重放。
        desk.remote.routes = [TranslateBench.deepL]
        desk.kit.prefer(TranslateBench.deepL)
        #expect(model.phase == .idle && model.route == TranslateBench.deepL && desk.remote.runs.count == 1)
    }
    @Test("首选用不了而停着的窗，换了首选就跟着换") func missingFollows() async throws {
        let desk = Desk()
        desk.kit.preference.preferred = .service("gone")
        let model = desk.open(.text("one"))
        #expect(model.phase == .blocked(.preferredMissing))
        desk.kit.prefer(TranslateBench.deepL)
        #expect(model.phase == .idle && model.route == TranslateBench.deepL)
    }
    @Test("翻译方式全关了：开着的窗说明原因，「去开启」定位到引擎那一行") func allOff() async throws {
        let desk = Desk(), model = desk.open()
        try await desk.bench.runtime.disable(["translate.remote", "translate.system"])
        #expect(model.phase == .blocked(.allOff))
        #expect(model.notice == PanelNotice(lead: .none, text: "翻译方式全关了", buttons: [.openFeature]))
        model.press(.openFeature)
        #expect(desk.bench.fakes.reveal.targets == [.component("translate.system")])
    }
    @Test("开着的引擎都没有服务配置时，指向服务设置") func noService() async throws {
        let desk = Desk(TranslateBench(engines: [FakeRemoteEngine.self]))
        desk.remote.routes = []
        let model = desk.open(.text("one"))
        #expect(model.phase == .blocked(.noService(engine: "翻译接口")))
        model.press(.setUp)
        #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "translate")])
    }
    @Test("语言清单打开菜单才问，同一扇窗同一条路线只问一次") func languages() async throws {
        let desk = Desk()
        desk.local.from = [LanguageOption(id: "en")]; desk.local.to = [LanguageOption(id: "ja", needsDownload: true)]
        let model = await desk.done()
        #expect(desk.local.languageQueries == 0)
        for _ in 0..<2 { #expect(await model.languages().to == desk.local.to) }
        #expect(desk.local.languageQueries == 1)
        // 没有引擎可问时给固定的表。
        try await desk.bench.runtime.disable(["translate.system"])
        let other = desk.open(.text(""))
        #expect(await other.languages().to.count == Languages.all.count)
    }
}

@MainActor @Suite struct PanelResultTests {
    @Test("复制只写译文，不带原文；按钮短暂写「已复制」") func copies() async throws {
        let desk = Desk(), model = await desk.done(.text("one\ntwo"))
        #expect(model.main == .copy && model.canUseMain)
        model.pressMain()
        #expect(await eventually { model.hasCopied })
        #expect(desk.kit.clipboard.texts == ["译one\n译two"])
        model.edit("three")
        #expect(!model.hasCopied)
    }
    @Test("复制失败说明原因，译文还在") func copyFails() async throws {
        let desk = Desk(), model = await desk.done()
        desk.kit.clipboard.error = .failed(.clipboard, "剪贴板写不进去")
        model.copy()
        #expect(await eventually { model.trouble == "剪贴板写不进去" })
        #expect(model.isDone && !model.hasCopied)
        desk.kit.clipboard.error = nil
        model.copy()
        #expect(model.trouble == nil)
    }
    @Test("逐段对得上时一段一行钉住，贴出去的是独立的一份") func pins() async throws {
        let desk = Desk(), model = await desk.done(.text("one\n\ntwo"))
        #expect(model.canPin)
        model.pin()
        #expect(await eventually { desk.kit.handoff.performed.count == 1 })
        let sent = try #require(desk.kit.handoff.performed.first)
        #expect(sent.action == "capture.pin.pin" && sent.entry == .resultPanel)
        guard case .lines(let lines) = sent.input else { Issue.record("不是识别行"); return }
        #expect(lines == [TextLine("one", translation: "译one"), TextLine("two", translation: "译two")])
    }
    @Test("对不上段数就整块一行，不凑对应关系") func pinsWhole() async throws {
        let desk = Desk()
        desk.local.onStart = { $0.send(.finished(TranslationOutput(text: "合成一句", segments: ["合成一句"], from: "en"))) }
        let model = await desk.done(.text("one\ntwo"))
        model.pin()
        #expect(await eventually { desk.kit.handoff.performed.count == 1 })
        guard case .lines(let lines)? = desk.kit.handoff.performed.first?.input else { Issue.record("不是识别行"); return }
        #expect(lines == [TextLine("one\ntwo", translation: "合成一句")])
    }
    @Test("贴图关着没有钉住，仍能复制；开了就出现") func noPin() async throws {
        let desk = Desk()
        desk.kit.handoff.offers = [ActionDescriptor(id: "other.lines", title: "别的", accepts: [.lines], entries: [.resultPanel])]
        let model = await desk.done()
        #expect(!model.canPin)
        model.pin(); model.copy()
        #expect(await eventually { desk.kit.clipboard.texts == ["译a"] })
        #expect(desk.kit.handoff.performed.isEmpty)
        desk.kit.handoff.offers = [FakeResultHandoff.pin]
        #expect(model.canPin)
    }
    @Test("钉住没做成时写明原因") func pinFails() async throws {
        let desk = Desk(), model = await desk.done()
        desk.kit.handoff.error = .stale
        model.pin()
        #expect(await eventually { model.trouble == "没有钉住" })
    }
    /// 界面语言一个进程只定一次，所以另起一个英文的。
    @Test("英文里原因写成一句话，不用标题的大小写；占用名是名词") func english() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await PanelResultTests().saysInEnglish()
        }
    }
    private func saysInEnglish() async throws {
        let desk = Desk()
        desk.kit.handoff.offers = [FakeResultHandoff.pin, ActionDescriptor(id: "ocr.text.review", title: "校对", accepts: [.lines], entries: [.resultPanel])]
        let model = await desk.done(.lines([TextLine("a", confidence: 0.5)]))
        desk.kit.clipboard.error = .notAccepted; desk.kit.handoff.error = .stale
        _ = await model.copy()?.value
        #expect(model.trouble == "Couldn’t copy the translation")
        _ = await model.pin()?.value
        #expect(model.trouble == "Couldn’t pin the translation")
        _ = await model.review()?.value
        #expect(model.trouble == "Couldn’t open the review window")
        desk.local.onStart = { _ in }
        let running = desk.open(.text("a"))
        #expect(desk.kit.bench.ledger.entries().map(\.label) == ["Translation"])
        await running.close()?.value
    }
}

/// 原文从 OCR 来时跟着那张图走（XFR-05）。
@MainActor @Suite struct PanelOriginTests {
    enum Change: CaseIterable { case edited, editedThenClosed, onlyClosed, none }
    @Test("图改过、改过再关都全部作废；只是关了、没动过、没有来源的照留", arguments: Change.allCases) func changes(_ change: Change) async throws {
        let desk = Desk(), image = ContentSource(), model = await desk.done(.lines([TextLine("one"), TextLine("two")]), following: image.current), plain = await desk.done()
        model.selection = "two"
        switch change { case .edited: image.advance(); case .editedThenClosed: image.advance(); image.close(); case .onlyClosed: image.close(); case .none: break }
        if change == .edited || change == .editedThenClosed {
            #expect(model.phase == .outdated && model.text.isEmpty && model.shown == nil && model.recognized == nil && model.detected == nil && model.selection == nil)
            model.copy(); model.pin(); model.translate()
            await desk.settle()
            #expect(desk.kit.clipboard.texts.isEmpty && desk.kit.handoff.performed.isEmpty && model.phase == .outdated && desk.local.runs.count == 2)
        } else {
            #expect(model.shown == "译one\n译two" && model.recognized == 2 && model.selection == "two")
            model.copy()
            #expect(await eventually { desk.kit.clipboard.texts.count == 1 })
        }
        #expect(plain.shown == "译a")
    }
    @Test("在途时图改了：请求取消，迟到的片段与结果写不进来") func inFlight() async throws {
        let desk = Desk(), image = ContentSource()
        desk.kit.prefer(TranslateBench.deepL)
        let model = desk.open(.lines([TextLine("one")]), following: image.current)
        #expect(await eventually { model.phase == .waiting(.confirm) })
        model.press(.send)
        #expect(await eventually { model.phase == .running(.sending, partial: nil) })
        image.advance()
        #expect(model.phase == .outdated && desk.remote.last?.cancels == 1 && desk.bench.ledger.entries().isEmpty)
        desk.remote.last?.send(.partial("译"))
        desk.remote.last?.finish()
        await desk.settle()
        #expect(model.phase == .outdated && model.shown == nil && model.detected == nil)
    }
    @Test("待发送时图改了：再点发送也不发") func waiting() async throws {
        let desk = Desk(), image = ContentSource()
        desk.kit.prefer(TranslateBench.deepL)
        let model = desk.open(.lines([TextLine("one")]), following: image.current)
        #expect(await eventually { model.phase == .waiting(.confirm) })
        image.advance()
        model.press(.send); model.translate()
        await desk.settle()
        #expect(desk.remote.last?.proceeds == 0 && desk.remote.runs.count == 1)
    }
    /// 在别的线程做完才回来；这期间主线程占着，通知进不来。
    private func elsewhere(_ body: @escaping @Sendable () -> Void) {
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group, execute: body)
        group.wait()
    }
    /// 别的线程改的，通知要排到主线程；在它之前按下的按钮也不能用旧字。
    @Test("通知还没到就按复制、钉住、发送，也不用旧的", arguments: [PanelNotice.Button.copy, .send, .translate]) func beforeNotice(_ button: PanelNotice.Button) async throws {
        let desk = Desk(), image = ContentSource()
        if button == .send { desk.kit.prefer(TranslateBench.deepL) }
        let model = desk.open(.lines([TextLine("one")]), following: image.current)
        #expect(await eventually { model.isDone || model.phase == .waiting(.confirm) })
        elsewhere { image.advance() }
        #expect(model.phase != .outdated)
        if button == .translate { model.pin() } else { model.press(button) }
        #expect(model.phase == .outdated && model.text.isEmpty)
        await desk.settle()
        #expect(desk.kit.clipboard.texts.isEmpty && desk.kit.handoff.performed.isEmpty && desk.remote.last?.proceeds ?? 0 == 0)
    }
    @Test("作废之后自己输入的与那张图无关：照常翻译，图再改也不清；换语言、首选变化不冲掉原因") func afterwards() async throws {
        let desk = Desk(), image = ContentSource(), model = await desk.done(.lines([TextLine("one")]), following: image.current)
        image.advance()
        model.setTarget("ja"); model.setSource("en")
        desk.kit.prefer(TranslateBench.deepL)
        #expect(model.phase == .outdated && model.main == .translate && !model.canUseMain && model.route == TranslateBench.deepL)
        desk.kit.prefer(TranslateBench.system)
        model.edit("mine")
        #expect(model.phase == .idle)
        model.translate()
        #expect(await eventually { model.shown == "译mine" })
        image.advance()
        #expect(model.shown == "译mine")
    }
    @Test("作废期间引擎全关了，开始输入时写明原因") func enginesOff() async throws {
        let desk = Desk(), image = ContentSource(), model = await desk.done(.lines([TextLine("one")]), following: image.current)
        image.advance()
        try await desk.bench.runtime.disable(["translate.system", "translate.remote"])
        #expect(model.phase == .outdated)
        model.edit("a")
        #expect(model.phase == .blocked(.allOff) && model.text == "a")
    }
    @Test("已经钉出去、复制过的不受影响；关窗后不再跟着") func independent() async throws {
        let desk = Desk(), image = ContentSource(), model = await desk.done(.lines([TextLine("one")]), following: image.current)
        model.pin(); model.copy()
        #expect(await eventually { desk.kit.handoff.performed.count == 1 && desk.kit.clipboard.texts == ["译one"] })
        model.close()
        image.advance()
        guard case .lines(let lines)? = desk.kit.handoff.performed.first?.input else { Issue.record("不是识别行"); return }
        #expect(model.phase != .outdated && lines == [TextLine("one", translation: "译one")])
    }
}

/// 出处跟着译文走，不看眼下选着哪条路线。
@MainActor @Suite struct PanelCreditTests {
    private func desk(_ credit: VendorCredit) -> Desk {
        let desk = Desk()
        desk.local.routes = [Credits.route(credit)]
        return desk
    }
    @Test("等着确认、发送中、出错时没有出处，译好了才有；收到一半停下的也有") func followsText() async throws {
        let desk = Desk()
        var route = TranslateBench.deepL
        route.credit = Credits.niu
        desk.remote.routes = [route]
        desk.kit.prefer(route)
        let model = desk.open(.text("one"))
        #expect(await eventually { model.phase == .waiting(.confirm) } && model.credit == nil)
        model.press(.send)
        #expect(await eventually { model.phase == .running(.sending, partial: nil) } && model.credit == nil)
        desk.remote.last?.send(.failed(.badKey))
        #expect(await eventually { model.phase == .failed(.badKey) } && model.credit == nil)
        model.translate()
        #expect(await eventually { model.phase == .running(.sending, partial: nil) })
        desk.remote.last?.finish()
        #expect(await eventually { model.isDone } && model.credit == Credits.niu)
        // 服务删了、引擎关了，译文还在，出处也在。
        desk.remote.routes = []
        try await desk.bench.runtime.disable(["translate.remote"])
        await desk.settle()
        #expect(model.isDone && model.credit == Credits.niu)

        desk.remote.routes = [route]
        try desk.bench.runtime.enable(["translate.remote"])
        let (cut, run) = try await desk.sending("two")
        run.send(.partial("译"), .failed(.interrupted))
        #expect(await eventually { cut.phase == .unfinished("译") } && cut.credit == Credits.niu)
    }
    @Test("出处非写不可的没有「钉住」，换成别的服务就回来；可以不带走的照样能钉") func pinning() async throws {
        let desk = desk(Credits.google), model = await desk.done()
        #expect(model.credit == Credits.google && !model.canPin && model.pin() == nil && desk.kit.handoff.performed.isEmpty)
        model.setRoute(TranslateBench.deepL)
        #expect(await eventually { model.phase == .waiting(.confirm) } && model.credit == nil)
        model.press(.send)
        #expect(await eventually { model.phase == .running(.sending, partial: nil) })
        desk.remote.last?.finish()
        #expect(await eventually { model.isDone } && model.credit == nil && model.canPin)
        #expect(await model.pin()?.value == true)
        let niu = await self.desk(Credits.niu).done()
        #expect(niu.credit == Credits.niu && niu.canPin)
    }
    @Test("复制只有译文，不带出处") func copying() async throws {
        let desk = desk(Credits.google), model = await desk.done(.text("one"))
        #expect(await model.copy()?.value == true && desk.kit.clipboard.texts == ["译one"])
    }
    @Test("对调后那段字成了原文，不再写出处；新译文出来又有") func swapping() async throws {
        let desk = desk(Credits.google), model = await desk.done(.text("one"))
        desk.local.onStart = { _ in }
        model.swap()
        #expect(model.text == "译one" && model.credit == nil)
        await desk.settle()
        #expect(model.credit == nil)
        desk.local.last?.finish(from: "zh-Hans")
        #expect(await eventually { model.shown == "译译one" } && model.credit == Credits.google)
    }
    @Test("改了原文，旧译文划着线时出处照旧") func editing() async throws {
        let desk = desk(Credits.niu), model = await desk.done(.text("one"))
        model.edit("two")
        #expect(model.phase == .stale("译one") && model.credit == Credits.niu)
        model.edit("")
        #expect(model.phase == .idle && model.credit == nil)
    }
    @Test("点了才打开网页；没有链接、没有译文时什么也不做") func opening() async throws {
        let desk = desk(Credits.niu), model = desk.open()
        var opened: [URL] = []
        model.openLink = { opened.append($0) }
        model.openCredit()
        model.edit("one"); model.translate()
        #expect(await eventually { model.isDone } && opened.isEmpty)
        model.openCredit()
        #expect(opened == [Credits.niu.link])
        desk.local.routes = [Credits.route(VendorCredit(text: "由示例厂商提供技术支持"))]
        model.translate()
        #expect(await eventually { model.isDone && model.credit?.link == nil })
        model.openCredit()
        #expect(opened.count == 1)
    }
}
