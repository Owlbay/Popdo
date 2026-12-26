import Contracts
import SpeechCommon
@testable import SpeechDictation
import Testing
import ToolkitTestSupport

@MainActor @Suite("听写：校对与交付") struct ReviewTests {
    @Test("复制只写改后的文字，成功即关") func copy() async throws {
        let desk = try await Desk()
        try await desk.dictate("周四下午三点交付")
        desk.send(.edit("周四下午四点\n交付"))
        desk.send(.deliver)
        #expect(await eventually { desk.review == nil })
        #expect(desk.clipboard.texts == ["周四下午四点 交付"])
    }
    @Test("复制失败留着文字，按钮改成「再复制一次」") func copyFails() async throws {
        let desk = try await Desk()
        try await desk.dictate("留着")
        desk.clipboard.error = .failed(.clipboard, "x")
        desk.send(.deliver)
        #expect(await eventually { desk.review?.note == .copyFailed && desk.review?.isBusy == false })
        #expect(desk.review?.primary == "再复制一次" && desk.review?.text == "留着")
        desk.clipboard.error = nil
        desk.send(.deliver)
        #expect(await eventually { desk.review == nil })
        #expect(desk.clipboard.texts == ["留着"])
    }
    @Test("文字删空时交付不了") func empty() async throws {
        let desk = try await Desk()
        try await desk.dictate("字")
        desk.send(.edit("  "))
        #expect(desk.review?.canDeliver == false)
        desk.send(.deliver)
        #expect(desk.review != nil && desk.clipboard.texts.isEmpty)
        desk.send(.discard)
        #expect(desk.state.isEmpty)
    }

    // MARK: 再次听写

    @Test("面板里还有文字时再听写：上一段留着，新的一段接在后面") func again() async throws {
        let desk = try await Desk()
        try await desk.dictate("第一段。")
        desk.send(.edit("第一段改过。"))
        try await desk.listen()
        #expect(desk.review?.text == "第一段改过。" && desk.review?.canRedo == false)
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing })
        desk.engine.send(.final("第二段。"))
        #expect(await eventually { desk.review?.text == "第一段改过。第二段。" && desk.isIdle })
        desk.send(.deliver)
        #expect(await eventually { desk.clipboard.texts == ["第一段改过。第二段。"] })
    }
    @Test("再听写没有结果、取消或麦克风被占，上一段都还在") func againFails() async throws {
        let desk = try await Desk()
        try await desk.dictate("第一段")
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing })
        desk.engine.send(.final(""))
        #expect(await eventually { desk.tip == .noSound })
        #expect(desk.review?.text == "第一段")
        desk.send(.act)   // 提示上的「重录」只重录没录上的那段
        #expect(await eventually { desk.captures.count == 3 && desk.capture.isRunning })
        desk.capture.feed()
        #expect(await eventually { desk.listening != nil })
        #expect(desk.review?.text == "第一段")
        desk.send(.cancel)
        #expect(await eventually { desk.isIdle })
        #expect(desk.review?.text == "第一段" && desk.review?.canRedo == true)
        let hold = try desk.microphone.service(for: desk.bench.ledger.host).acquire(as: "录屏", for: InvocationID())
        #expect(await desk.bench.outcome() == .cancelled)
        #expect(desk.review?.text == "第一段" && desk.tip == .busy("录屏"))
        hold.release()
    }
    @Test("上一段正在写进应用时得到第二段：写出去的收走，第二段留下") func againWhileInserting() async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        try await desk.dictate("第一段")
        let writing = Gate()
        insertion.writing = writing
        desk.send(.deliver)
        #expect(await eventually { insertion.inserted == ["第一段"] })
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing })
        desk.engine.send(.final("第二段"))
        for _ in 0..<20 { await Task.yield() }
        writing.open()
        #expect(await eventually { desk.review?.text == "第二段" })
        #expect(insertion.live == 1)
    }
    @Test("第二段刚到、正在复核时按回车写出上一段：第二段留下") func deliverWhileReceiving() async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        try await desk.dictate("第一段")
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing })
        let checking = Gate()
        insertion.checking = checking
        desk.engine.send(.final("第二段"))
        #expect(await eventually { checking.arrivals == 1 })
        desk.send(.deliver)
        #expect(await eventually { checking.arrivals == 2 })
        checking.open()
        #expect(await eventually { desk.isIdle && insertion.inserted == ["第一段"] })
        #expect(desk.review?.text == "第二段" && desk.review?.isBusy == false && insertion.live == 1)
    }
    @Test("接上新的一段时结果面板重新拿键盘，平常的刷新不抢") func takesKeyboardAgain() async throws {
        let desk = try await Desk()
        try await desk.dictate("第一段")
        desk.send(.edit("改过"))
        #expect(desk.surface.reveals == 0)
        try await desk.listen()
        desk.tick()
        #expect(await eventually { desk.listening?.seconds == 1 })
        #expect(desk.surface.reveals == 0)
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing })
        desk.engine.send(.final("第二段"))
        #expect(await eventually { desk.isIdle })
        #expect(desk.surface.reveals == 1 && desk.surface.state.review?.text == "改过第二段")
    }
    @Test("接上去的两段：中文不加空格，西文补一个") func joining() {
        #expect(SpokenText.join("你好", "世界") == "你好世界" && SpokenText.join("Hello", "world") == "Hello world" && SpokenText.join("", "a") == "a")
        #expect(SpokenText.join("Hello ", "world") == "Hello world" && SpokenText.join("Hello", ", world") == "Hello, world" && SpokenText.join("用 Swift", "写") == "用 Swift写")
    }
    @Test("「重录」丢掉这段，但等真的开始收音才丢") func redo() async throws {
        let desk = try await Desk()
        try await desk.dictate("不要了")
        let hold = try desk.microphone.service(for: desk.bench.ledger.host).acquire(as: "录屏", for: InvocationID())
        desk.send(.redo)
        #expect(await eventually { desk.tip == .busy("录屏") && desk.isIdle })
        #expect(desk.review?.text == "不要了")
        hold.release()
        desk.send(.redo)
        #expect(await eventually { desk.captures.count == 2 && desk.capture.isRunning })
        #expect(desk.review?.text == "不要了")
        desk.capture.feed()
        #expect(await eventually { desk.listening != nil && desk.review == nil })
        desk.send(.stop)
        #expect(await eventually { desk.isTranscribing })
        desk.engine.send(.final("重说的"))
        #expect(await eventually { desk.review?.text == "重说的" })
    }

    @Test("上一次「重录」收尾晚到，不会抹掉这一次的来意") func redoTwice() async throws {
        let desk = try await Desk(), returning = Gate()
        try await desk.dictate("不要了")
        let hold = try desk.microphone.service(for: desk.bench.ledger.host).acquire(as: "录屏", for: InvocationID())
        desk.handoff.returning = returning
        desk.send(.redo)
        #expect(await eventually { returning.arrivals == 1 && desk.isIdle })
        hold.release()
        desk.handoff.returning = nil
        desk.send(.redo)
        returning.open()
        #expect(await eventually { desk.captures.count == 2 && desk.capture.isRunning })
        desk.capture.feed()
        #expect(await eventually { desk.listening != nil && desk.review == nil })
    }
    @Test("重来没能发起：说一声，来意不留给下一次，文字还在") func redoRefused() async throws {
        let desk = try await Desk()
        try await desk.dictate("要留着")
        desk.handoff.refuses = true
        desk.send(.redo)
        #expect(await eventually { desk.review?.note == .redoFailed })
        try await desk.listen()
        #expect(desk.review?.text == "要留着")
    }

    // MARK: 翻译

    @Test("有翻译动作才有「翻译」；交出去的是现在的字，失败写在面板里") func translate() async throws {
        let desk = try await Desk()
        desk.handoff.offers = [ActionDescriptor(id: "capture.pin.pin", title: "钉住", accepts: [.text])]
        try await desk.dictate("你好")
        #expect(desk.review?.canTranslate == false)
        desk.handoff.offers.append(ActionDescriptor(id: "translate.text", title: "文字翻译", accepts: [.text]))
        desk.handoff.changes.send()
        #expect(desk.review?.canTranslate == true)
        desk.send(.edit("你好啊"))
        for (error, note) in [(nil, nil), (ActionError.failed(.external, "没有可用的翻译"), "没有可用的翻译"), (.stale, "现在翻译不了"), (.cancelled, nil)] as [(ActionError?, String?)] {
            desk.handoff.error = error
            let count = desk.handoff.sent.count
            desk.send(.translate)
            #expect(await eventually { desk.handoff.sent.count == count + 1 && desk.review?.note?.text == note })
            guard case .text("你好啊") = desk.handoff.sent.last else { Issue.record("交出去的不是现在的字"); return }
        }
        #expect(desk.review?.text == "你好啊" && desk.clipboard.texts.isEmpty)
    }

    // MARK: 插入

    @Test("没开插入时不记目标") func insertionOff() async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
        try await desk.dictate("字")
        #expect(insertion.captured.isEmpty && insertion.checks == 0 && desk.review?.target == nil && !desk.bench.permissions.asked.contains(.accessibility))
    }
    @Test("开了插入且目标有效：主按钮是插入，写一次即关") func insert() async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        try await desk.dictate("三点")
        #expect(desk.review?.primary == "插入到「文本编辑」" && desk.review?.note == nil)
        desk.send(.edit("四点"))
        let writing = Gate()
        insertion.writing = writing
        desk.send(.deliver)
        #expect(await eventually { insertion.inserted == ["四点"] })
        #expect(desk.review?.isHidden == true)
        desk.send(.deliver)   // 写的途中再按不会写第二次
        writing.open()
        #expect(await eventually { desk.review == nil })
        #expect(insertion.inserted == ["四点"] && desk.clipboard.texts.isEmpty && insertion.live == 0)
    }
    @Test("点了插入、复核还没回来就放弃：不写，也不影响下一次") func discardWhileChecking() async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion), checking = Gate()
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        try await desk.dictate("不要写")
        insertion.checking = checking
        desk.send(.deliver)
        #expect(await eventually { checking.arrivals == 1 })
        desk.send(.discard)
        checking.open()
        try await desk.dictate("下一次")
        #expect(insertion.inserted.isEmpty && desk.review?.text == "下一次" && desk.review?.target == "文本编辑" && desk.review?.note == nil)
    }
    @Test("写的途中面板没了：「可能已插入」不留给下一次") func discardWhileWriting() async throws {
        for outcome in [Result<InsertionOutcome, ActionError>.success(.unverified), .failure(.failed(.internalError, "x")), .failure(.stale)] {
            let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion), writing = Gate()
            insertion.outcome = outcome
            insertion.writing = writing
            try desk.set(DictationSettings(insertsIntoOtherApps: true))
            try await desk.dictate("字")
            desk.send(.deliver)
            #expect(await eventually { writing.arrivals == 1 })
            desk.send(.discard)
            writing.open()
            try await desk.dictate("下一次")
            #expect(desk.review?.note == nil && desk.review?.target == "文本编辑")
        }
    }
    @Test("也可以只复制") func copyInstead() async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        try await desk.dictate("字")
        desk.send(.copy)
        #expect(await eventually { desk.review == nil })
        #expect(insertion.inserted.isEmpty && desk.clipboard.texts == ["字"])
    }
    @Test("六种原因各只留复制", arguments: [
        (InsertionBlock.changed, "输入位置已改变，文字还在这里"), (.secure, "密码框里不能插入"), (.terminal, "终端里不能插入"),
        (.hasSelection, "插入会盖掉选中的文字"), (.notFound, "没找到输入位置"), (.needsPermission, "插入需要「\(Permission.accessibility.shortName)」权限"),
    ]) func blocked(_ block: InsertionBlock, _ text: String) async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
        insertion.block = block
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        try await desk.dictate("字")
        #expect(desk.review?.note == Note(text: text, hasAllow: block == .needsPermission) && desk.review?.primary == "复制")
        if block == .needsPermission { desk.send(.allow); #expect(desk.bench.fakes.reveal.targets == [.permission(.accessibility)]) }
        desk.send(.deliver)
        #expect(await eventually { desk.review == nil })
        #expect(insertion.inserted.isEmpty && desk.clipboard.texts == ["字"])
    }
    @Test("前台应用、键盘或授权变了就再看一次；点下去时也再看一次") func rechecks() async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        try await desk.dictate("字")
        insertion.block = .hasSelection
        desk.changeFront()
        #expect(await eventually { desk.review?.target == nil })
        insertion.block = nil
        desk.send(.focusChanged)
        #expect(await eventually { desk.review?.target == "文本编辑" && desk.review?.note == nil })
        insertion.block = .changed
        desk.send(.deliver)
        #expect(await eventually { desk.review?.note?.text == "输入位置已改变，文字还在这里" })
        #expect(insertion.inserted.isEmpty && desk.review?.isHidden == false)
        insertion.block = nil
        desk.bench.fakes.permissions.changes.send()
        #expect(await eventually { desk.review?.target != nil })
    }
    @Test("核对不了：说可能已插入，此后只能复制，不再写第二次") func unverified() async throws {
        for outcome in [Result<InsertionOutcome, ActionError>.success(.unverified), .failure(.failed(.internalError, "x"))] {
            let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
            insertion.outcome = outcome
            try desk.set(DictationSettings(insertsIntoOtherApps: true))
            try await desk.dictate("字")
            desk.send(.deliver)
            #expect(await eventually { desk.review?.note?.text == "可能已插入，先看看「文本编辑」" && desk.review?.isBusy == false })
            #expect(desk.review?.primary == "复制" && desk.review?.isHidden == false)
            desk.changeFront(); desk.send(.focusChanged)
            try await desk.dictate("第二段")   // 接着录也不能连着已写过的再插一遍
            #expect(desk.review?.target == nil)
            desk.send(.deliver)
            #expect(await eventually { desk.review == nil })
            #expect(insertion.inserted.count == 1 && desk.clipboard.texts == ["字第二段"])
        }
    }
    @Test("复核没过而没写：换成原因，不说可能已插入") func stale() async throws {
        let insertion = FakeInsertion(), desk = try await Desk(insertion: insertion)
        insertion.outcome = .failure(.stale)
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        try await desk.dictate("字")
        desk.send(.deliver)
        #expect(await eventually { desk.review?.note == .blocked(.changed) && desk.review?.isBusy == false })
    }

    // MARK: 能力缺席

    @Test("宿主没给「设置定位」与快捷键查询时：提示只有一句话，按钮不写键") func fewerServices() async throws {
        let desk = try await Desk(without: [Capability.reveal.id, Capability.shortcuts.id])
        try await desk.listen()
        #expect(desk.listening?.key == nil)
        desk.send(.cancel)
        #expect(await eventually { desk.isIdle })
        desk.engine.supports = [:]
        #expect(await desk.bench.outcome() == .failed(.told, "系统识别不了这种语言"))
        #expect(desk.state.strip == .notice(.unsupported, hasButton: false))
    }
    @Test("宿主没给按需授权时不收音") func noPermissions() async throws {
        let desk = try await Desk(without: [Capability.permissions.id])
        #expect(await desk.bench.outcome() == .missing(Capability.permissions.id))
        #expect(desk.captures.isEmpty && desk.held.isEmpty)
    }
}
