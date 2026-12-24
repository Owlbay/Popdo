import AppKit
import Contracts
import Hotkeys
import Look
import OCRCommon
import OCRTestSupport
@testable import OCRQuickCopy
import Selection
import Testing
import ToolkitTestSupport

/// 一格：识别结果，以及之后该怎样。
private struct Case: Sendable, CustomTestStringConvertible {
    enum Outcome: Sendable { case writes(String), reviews }
    var testDescription: String, result: Recognition, outcome: Outcome
    static let all: [Case] = [
        Case(testDescription: "高置信单栏", result: .of(["Permission denied"]), outcome: .writes("Permission denied")),
        Case(testDescription: "正好 0.9", result: .of(["a", "b"], confidence: 0.9), outcome: .writes("a\nb")),
        Case(testDescription: "差一点不到 0.9", result: .of(["a", "b"], confidence: 0.899), outcome: .reviews),
        Case(testDescription: "只有一行不够", result: mixed(0.5), outcome: .reviews),
        Case(testDescription: "只有一行缺评分", result: mixed(nil), outcome: .reviews),
        Case(testDescription: "全部缺评分", result: .of(["a"], confidence: nil), outcome: .reviews),
        Case(testDescription: "多栏", result: .of(["a", "b"], order: .uncertain(.columns)), outcome: .reviews),
        Case(testDescription: "接缝没拼上", result: .of(["a", "b"], order: .uncertain(.seam)), outcome: .reviews),
        Case(testDescription: "没有位置，顺序不明", result: .of(["a", "b"], order: .unknown, hasFrames: false), outcome: .reviews),
    ]
    private static func mixed(_ confidence: Double?) -> Recognition {
        var result = Recognition.of(["a", "b", "c"])
        result.lines[1].confidence = confidence
        return result
    }
}

@MainActor @Suite(.serialized) struct 取字 {
    // MARK: 判断

    @Test(arguments: Case.all) private func 逐格(_ item: Case) async throws {
        let desk = Desk(item.result)
        #expect(try await desk.pick().get().kind == .empty)
        switch item.outcome {
        case .writes(let text):
            #expect(desk.clipboard.texts == [text] && desk.reviews.isEmpty && desk.notice?.title == "已复制")
        case .reviews:
            #expect(desk.clipboard.texts.isEmpty && desk.notice == nil && desk.reviews.count == 1)
            #expect(desk.reviews.first?.origin == .screenshot && desk.reviews.first?.result == item.result)   // 带着结果去，不再认一遍
        }
        #expect(desk.engine.calls.count == 1 && desk.clipboard.others.isEmpty && !desk.selection.isOpen && desk.held.isEmpty && desk.bench.failures.isEmpty)
    }
    @Test func 不是本机认出来的不算可信() async throws {
        var result = Recognition.of(["a"])
        result.isOnDevice = false
        let desk = Desk(result)
        try await desk.pick()
        #expect(desk.clipboard.texts.isEmpty && desk.reviews.count == 1)
    }

    // MARK: 成功

    @Test func 默认不绑键_绑上之后按键拖选两步就复制一次() async throws {
        let desk = Desk(), registrar = FakeRegistrar(), key = KeyCombo(17, [.control, .option])
        let hotkeys = desk.bench.startHotkeys(registrar)
        #expect(registrar.handlers.isEmpty)
        try hotkeys.bind(OcrID.quickCopy, to: HotkeyBinding(key))
        registrar.press(key); registrar.release(key)
        #expect(await eventually { desk.selection.isOpen })
        #expect(desk.selection.options == .init(mode: .region, confirmsOnRelease: true))
        desk.drag()
        #expect(await eventually { !desk.selection.isOpen && desk.notice != nil })
        #expect(desk.clipboard.texts == ["Permission denied (publickey)"] && desk.engine.calls == [.init(width: 120, height: 80, region: nil)])
    }
    @Test func 提示写出那一行或行数_贴着选区() async throws {
        let one = Desk()
        try await one.pick()
        #expect(one.notice?.detail == "Permission denied (publickey)" && one.notice?.button == nil && one.notice?.stays == false)
        guard case .done? = one.notice?.tone, case .near(let area)? = one.notice?.place else { Issue.record("提示的样子不对"); return }
        #expect(area == CGRect(x: 1000, y: 50, width: 60, height: 40))   // 像素换成点，再加上那块屏的位置
        let three = Desk(.of(["a", "b", "c"]))
        try await three.pick()
        #expect(three.notice?.detail == "3 行")
    }
    @Test func 提示是一行_取来的字用等宽且旁白不念_没有文字不带图标() async throws {
        for (texts, isCode, spoken) in [(["sk-secret"], true, "已复制 1 行"), (["a", "b", "c"], false, "已复制 3 行")] {
            let desk = Desk(.of(texts))
            try await desk.pick()
            let notice = try #require(desk.notice)
            #expect(notice.isOneLine && notice.isDetailCode == isCode && notice.spoken == spoken)
        }
        let empty = Desk(.of([]))
        try await empty.pick()
        #expect(empty.notice?.isOneLine == true && empty.notice?.showsIcon == false)
        // 失败的原因要读全，不压成一行。
        let failed = Desk()
        failed.engine.result = .failure(.failed)
        try await failed.pick()
        #expect(failed.notice?.isOneLine == false && failed.notice?.showsIcon == true)
    }
    @Test func 复制方式照偏好_每次现读() async throws {
        let desk = Desk(.of(["第一行", "第二行"]))
        try await desk.pick()
        var preferences = OcrPreferences()
        preferences.copyStyle = .mergeParagraphs
        try desk.bench.settingsContext(for: OcrID.component).preferences.save(preferences)
        try await desk.pick()
        #expect(desk.clipboard.texts == ["第一行\n第二行", "第一行第二行"] && desk.notice?.detail == "2 行")
    }

    // MARK: 不碰剪贴板的几条路

    @Test func 没有文字_给重新选_点了再框一次() async throws {
        let desk = Desk(.of([]))
        #expect(try await desk.pick().get().kind == .empty)
        #expect(desk.clipboard.texts.isEmpty && desk.notice?.title == "没有文字" && desk.notice?.button == "重新选" && desk.held.isEmpty && !desk.selection.isOpen)
        desk.engine.result = .success(.of(["这次有了"]))
        desk.fakes.notices.press("重新选")
        try #require(await eventually { desk.selection.isOpen })
        #expect(desk.fakes.notices.visible.isEmpty)   // 旧提示先收起，不会被截进去
        desk.drag()
        #expect(await eventually { desk.clipboard.texts == ["这次有了"] && desk.notice?.title == "已复制" })
        #expect(await eventually { desk.held.isEmpty })
    }
    @Test func 识别失败_给重试() async throws {
        let desk = Desk()
        desk.engine.result = .failure(.failed)
        try await desk.pick()
        #expect(desk.clipboard.texts.isEmpty && desk.reviews.isEmpty && desk.notice?.title == "识别失败" && desk.notice?.button == "重试" && desk.held.isEmpty)
        desk.fakes.notices.press("重试")
        #expect(await eventually { desk.selection.begun == 2 && desk.selection.isOpen })
        desk.selection.pressEscape()
        #expect(await eventually { !desk.selection.isOpen })
        #expect(desk.fakes.notices.visible.isEmpty && desk.clipboard.texts.isEmpty)   // 自己取消的不再说什么
    }
    @Test func 写不进剪贴板_说出原因_给重试() async throws {
        let desk = Desk()
        desk.clipboard.error = .failed(.clipboard, "没能写入剪贴板，再试一次")
        try await desk.pick()
        #expect(desk.clipboard.texts.isEmpty && desk.notice?.title == "没能写入剪贴板，再试一次" && desk.notice?.button == "重试" && desk.held.isEmpty)
    }
    @Test func 取图失败_说出原因_给重试() async throws {
        let desk = Desk()
        desk.selection.imageError = .failed(.image, "图像合成失败")
        try await desk.pick()
        #expect(desk.engine.calls.isEmpty && desk.clipboard.texts.isEmpty && desk.notice?.title == "图像合成失败" && desk.notice?.button == "重试")
    }
    @Test func 没有提示这项能力时交给宿主说() async throws {
        let desk = Desk(.of([]), without: [Capability.notices.id])
        #expect(try await desk.pick() == .failure(.failed(.internalError, "没有文字")))
        let copied = Desk(without: [Capability.notices.id])
        _ = try await copied.pick().get()
        #expect(copied.clipboard.texts.count == 1)
    }
    @Test func 从提示上重来时没了录屏权限_说一句() async throws {
        let desk = Desk(.of([]))
        try await desk.pick()
        desk.selection.nextError = .needsPermission(.screenCapture)
        desk.fakes.notices.press("重新选")
        #expect(await eventually { desk.notice?.title == "缺录屏权限" })
        #expect(desk.notice?.button == nil && desk.held.isEmpty)
    }

    // MARK: 中途改主意

    @Test func 选的时候按Esc_断屏_都不留东西() async throws {
        for (leave, error) in [({ (selection: FakeSelection) in selection.pressEscape() }, ActionError.cancelled), ({ $0.loseDisplay() }, .stale)] {
            let desk = Desk(), task = try await desk.start()
            leave(desk.selection)
            #expect(await task.value == .failure(error))
            #expect(!desk.selection.isOpen && desk.clipboard.texts.isEmpty && desk.engine.calls.isEmpty && desk.notice == nil && desk.held.isEmpty)
        }
    }
    @Test func 识别中按Esc_点叉_断屏_都不写剪贴板() async throws {
        for (leave, error) in [({ (desk: Desk) in desk.selection.pressEscape() }, ActionError.cancelled), ({ $0.pressCross() }, .cancelled), ({ $0.selection.loseDisplay() }, .stale)] {
            let desk = Desk(), (task, gate) = try await desk.pause()
            #expect(desk.strip == ["识别中"])
            leave(desk)
            #expect(await task.value == .failure(error))
            gate.open()
            for _ in 0..<20 { await Task.yield() }
            #expect(desk.engine.finished == 1 && desk.clipboard.texts.isEmpty && desk.reviews.isEmpty && desk.notice == nil && desk.held.isEmpty && !desk.selection.isOpen)
        }
    }
    @Test func 正要写时按Esc_不写() async throws {
        let desk = Desk(), gate = Gate()
        desk.clipboard.gate = gate
        let task = try await desk.start()
        desk.drag()
        #expect(await eventually { gate.arrivals == 1 })
        desk.selection.pressEscape()
        for _ in 0..<20 { await Task.yield() }
        gate.open()
        #expect(await task.value == .failure(.cancelled))
        #expect(desk.clipboard.texts.isEmpty && desk.notice == nil && desk.held.isEmpty)
    }
    @Test func 识别中重新框选_只认新的那一块() async throws {
        let desk = Desk(.of(["旧的"])), (task, gate) = try await desk.pause()
        desk.engine.gate = nil
        desk.engine.result = .success(.of(["新的"]))
        desk.drag(Desk.region(CGRect(x: 0, y: 0, width: 50, height: 40)))
        _ = try await task.value.get()
        gate.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.clipboard.texts == ["新的"] && desk.engine.calls.map(\.width) == [120, 50] && desk.held.isEmpty)
        guard case .near(let area)? = desk.notice?.place else { Issue.record("没有贴着选区"); return }
        #expect(area.size == CGSize(width: 25, height: 20))
    }
    @Test func 识别中多按一次回车_不重来也不重复写() async throws {
        let desk = Desk(), (task, gate) = try await desk.pause()
        desk.selection.pressReturn()
        for _ in 0..<20 { await Task.yield() }
        gate.open()
        _ = try await task.value.get()
        #expect(desk.clipboard.texts.count == 1 && desk.engine.calls.count == 1)
    }
    @Test func 识别中用方向键挪了框_认挪过之后的() async throws {
        let desk = Desk(), (task, gate) = try await desk.pause()
        desk.selection.select(Desk.region(CGRect(x: 1, y: 0, width: 100, height: 80)))   // 没有再按回车
        gate.open()
        _ = try await task.value.get()
        #expect(desk.clipboard.texts.count == 1 && desk.engine.calls.map(\.width) == [120, 100])
    }
    @Test func 正拖着另一块时认完了_等松手() async throws {
        let desk = Desk(.of(["旧的"])), (task, gate) = try await desk.pause()
        desk.selection.isDragging = true
        gate.open()
        #expect(await eventually { desk.engine.finished == 1 })
        try await Task.sleep(for: .milliseconds(120))
        #expect(desk.selection.isOpen && desk.clipboard.texts.isEmpty)
        desk.engine.result = .success(.of(["新的"]))
        desk.selection.isDragging = false
        desk.drag(Desk.region(CGRect(x: 0, y: 0, width: 50, height: 40)))
        _ = try await task.value.get()
        #expect(desk.clipboard.texts == ["新的"])
    }
    @Test func 正拖着另一块时旧的识别失败_等松手再认新的() async throws {
        let desk = Desk(.of(["新的"])), (task, gate) = try await desk.pause()
        desk.engine.result = .failure(.failed)
        desk.selection.isDragging = true
        gate.open()
        #expect(await eventually { desk.engine.finished == 1 })
        try await Task.sleep(for: .milliseconds(120))
        #expect(desk.selection.isOpen && desk.notice == nil)
        desk.engine.result = .success(.of(["新的"]))
        desk.selection.isDragging = false
        desk.drag(Desk.region(CGRect(x: 0, y: 0, width: 50, height: 40)))
        _ = try await task.value.get()
        #expect(desk.clipboard.texts == ["新的"] && desk.notice?.title == "已复制" && desk.engine.calls.map(\.width) == [120, 50] && desk.held.isEmpty)
    }
    @Test func 挪过框之后旧的识别失败_认挪过之后的() async throws {
        let desk = Desk(), (task, gate) = try await desk.pause()
        desk.engine.result = .failure(.failed)
        desk.selection.select(Desk.region(CGRect(x: 1, y: 0, width: 100, height: 80)))
        gate.open()
        #expect(await eventually { desk.engine.calls.count == 2 })
        _ = try await task.value.get()
        // 新的那一块自己也失败了，这才说出来，贴着新的那一块。
        #expect(desk.engine.calls.map(\.width) == [120, 100] && desk.notice?.title == "识别失败" && desk.clipboard.texts.isEmpty && desk.held.isEmpty)
        guard case .near(let area)? = desk.notice?.place else { Issue.record("没有贴着选区"); return }
        #expect(area.size == CGSize(width: 50, height: 40))
    }
    @Test func 正拖着另一块时取图失败_等松手再认新的() async throws {
        let desk = Desk(.of(["新的"])), (task, gate) = try await desk.pause()
        gate.open()
        // 换第二块，它取图失败时用户已经在拖第三块。
        desk.selection.imageError = .failed(.image, "图像合成失败")
        desk.selection.isDragging = true
        desk.drag(Desk.region(CGRect(x: 0, y: 0, width: 80, height: 40)))
        try await Task.sleep(for: .milliseconds(120))
        #expect(desk.selection.isOpen && desk.notice == nil)
        desk.selection.imageError = nil
        desk.selection.isDragging = false
        desk.drag(Desk.region(CGRect(x: 0, y: 0, width: 50, height: 40)))
        _ = try await task.value.get()
        #expect(desk.clipboard.texts == ["新的"] && desk.engine.calls.map(\.width) == [120, 50] && desk.held.isEmpty)
    }
    @Test func 等松手的时候按Esc_不写() async throws {
        let desk = Desk()
        // 这一份替身和正式的一样，写文字时自己不看有没有取消。
        desk.bench.capabilities.register(.clipboard) { [clipboard = desk.bench.clipboard] _ in clipboard }
        let (task, gate) = try await desk.pause()
        desk.selection.isDragging = true
        gate.open()
        #expect(await eventually { desk.engine.finished == 1 })
        try await Task.sleep(for: .milliseconds(80))
        desk.selection.pressEscape()
        #expect(await task.value == .failure(.cancelled))
        #expect(desk.bench.clipboard.writes.isEmpty && desk.held.isEmpty)
    }

    /// 藏起工具栏还有别的原因（让开）；没按着就不等，也不反复去看。
    @Test func 没在拖就不看也不等_拖着才隔一会儿看一次() async throws {
        let desk = Desk(), hand = Hand(desk.selection)
        desk.bench.capabilities.register(.selection) { desk.selection.owner = $0; return hand }
        let (task, gate) = try await desk.pause()
        desk.selection.toolbar?.isHidden = true
        try await Task.sleep(for: .milliseconds(150))
        #expect(hand.looks == 0)                                                 // 识别期间一次不看
        desk.selection.isDragging = true
        gate.open()
        #expect(await eventually { hand.looks > 1 } && desk.selection.isOpen && desk.clipboard.texts.isEmpty)
        desk.selection.isDragging = false                                        // 按下又原处松开，框没变
        _ = try await task.value.get()
        let looks = hand.looks
        try await Task.sleep(for: .milliseconds(150))
        #expect(desk.clipboard.texts.count == 1 && hand.looks == looks)
    }

    // MARK: 进度、再次触发、停用

    @Test func 三块以上换成进度_两块不换() async throws {
        for (total, expected) in [(2, ["识别中"]), (8, ["3 / 8"])] {
            let desk = Desk()
            desk.engine.steps = [(min(3, total), total)]
            let (task, gate) = try await desk.pause()
            #expect(await eventually { desk.strip == expected })
            #expect((desk.strip == ["3 / 8"]) == (total == 8))
            // 进度条占满文字与叉以外的地方，条的宽度不变。
            let bar = try #require(desk.selection.toolbar), stage = Offscreen.host(bar)
            #expect(stage.size == CGSize(width: 318, height: 44))
            let gauges = desk.views.compactMap { $0 as? NSProgressIndicator }.filter { !$0.isIndeterminate }
            #expect(gauges.count == (total == 8 ? 1 : 0) && gauges.allSatisfy { $0.frame.width > 170 && $0.doubleValue == 3.0 / 8 })
            gate.open()
            _ = await task.value
        }
    }
    @Test func 再触发一次只把选区带回最前() async throws {
        let desk = Desk(), task = try await desk.start()
        _ = try await desk.bench.router.start(Invocation(action: OcrID.quickCopy, source: .hotkey)).value.get()
        #expect(desk.selection.begun == 1 && desk.selection.reveals == 1 && desk.selection.isOpen)
        desk.drag()
        _ = try await task.value.get()
        #expect(desk.clipboard.texts.count == 1)
    }
    @Test func 从提示上重来时又触发一次_不另开一个() async throws {
        let desk = Desk(.of([]))
        try await desk.pick()
        desk.fakes.notices.press("重新选")
        try #require(await eventually { desk.selection.isOpen })
        #expect(try await desk.bench.router.start(Invocation(action: OcrID.quickCopy, source: .menu)).value == .failure(.cancelled))
        #expect(desk.selection.begun == 2 && desk.selection.isOpen)
        desk.selection.pressEscape()
        #expect(await eventually { !desk.selection.isOpen })
    }
    @Test func 停用时当场收起_账上为零_不会迟到写入() async throws {
        let first = Desk(), (task, gate) = try await first.pause()
        try await first.bench.runtime.disable([OcrID.component])
        _ = await task.value
        gate.open()
        // 从提示上重来的那一次不在路由里，要由组件自己停。
        let second = Desk(.of([]))
        try await second.pick()
        let late = Gate()
        second.engine.gate = late
        second.engine.result = .success(.of(["迟到"]))
        second.fakes.notices.press("重新选")
        try #require(await eventually { second.selection.isOpen })
        second.drag()
        #expect(await eventually { late.arrivals == 1 })
        try await second.bench.runtime.disable([OcrID.component])
        late.open()
        for _ in 0..<20 { await Task.yield() }
        for desk in [first, second] {
            #expect(!desk.selection.isOpen && desk.held.isEmpty && desk.clipboard.texts.isEmpty && desk.fakes.notices.visible.isEmpty)
        }
    }

    // MARK: 界面

    @Test func 选区上那一条的尺寸与控件() async throws {
        let desk = Desk(), (task, gate) = try await desk.pause()
        let bar = try #require(desk.selection.toolbar)
        // 选区服务凭这一点决定要不要再垫一块底板。
        #expect(bar.subviews.contains { $0 is FloatingPlate } && bar.fittingSize == CGSize(width: 318, height: 44))
        let stage = Offscreen.host(bar)
        #expect(stage.elements.contains { $0.label == "取消" && $0.isEnabled })
        gate.open()
        _ = await task.value
    }
}

@Suite struct 取字的文案 {
    @Test func 文案与设计逐条相同() {
        #expect([Wording.recognizing, Wording.cancel, Wording.copied, Wording.empty, Wording.again, Wording.retry] == ["识别中", "取消", "已复制", "没有文字", "重新选", "重试"])
        #expect(Wording.progress(3, 8) == "3 / 8" && Wording.lines(3) == "3 行" && Wording.copied(3) == "已复制 3 行")
        #expect(Wording.text(for: .cancelled) == nil && Wording.text(for: .failed(.capture, "原因")) == "原因")
    }
}
