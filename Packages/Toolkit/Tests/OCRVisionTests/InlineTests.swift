import AppKit
import Contracts
import Look
import OCRCommon
import OCRTestSupport
@testable import OCRVision
@testable import Selection
import StillCapture
import Testing
import ToolkitTestSupport

/// 结果从哪个选区来：自己开的，还是截图的。
enum Place: CaseIterable, CustomTestStringConvertible {
    case own, shot
    var testDescription: String { self == .own ? "截图 OCR" : "截图工具栏" }
}
/// 选区里的一次 OCR。选区是替身，附属卡的规矩与正式的是同一份。
@MainActor private final class Spot {
    let desk: Desk, place: Place, selection: FakeSelection
    private(set) var task: Task<Result<Content, ActionError>, Never>?
    private var shot: Owner?
    init(_ place: Place, _ result: Recognition = .of(["one", "two"]), source: FakeEngineSource? = nil) throws {
        self.place = place
        desk = Desk(result, source: source); selection = try #require(desk.selection)
    }
    /// 框好、松手，截图里再点「OCR」。
    func start() async throws {
        switch place {
        case .own:
            task = try desk.bench.router.start(Invocation(action: OcrID.region, source: .menu))
            try #require(await eventually { selection.isOpen })
            selection.select(); selection.confirm()
        case .shot:
            _ = try await selection.begin(.init(mode: .region))
            selection.owner = desk.bench.ledger.host
            selection.select()
            try await press()
        }
        try #require(await eventually { flow != nil })
    }
    /// 截图工具栏上点「OCR」。
    func press() async throws {
        let image = try desk.image()
        defer { image.release() }
        try await desk.bench.run(OcrID.recognize, from: .selectionToolbar, input: .image(image), version: selection.version, target: selection.target)
    }
    var card: RegionCard? { (place == .own ? selection.toolbar : selection.card) as? RegionCard }
    var flow: InlineFlow? { place == .own ? desk.stand?.real.region?.flow : desk.stand?.real.inline }
    var model: ReviewModel? { flow?.model }
    /// 旁白念过的话，依次。卡挂着、选区没让开才看得见。
    private(set) var said: [String] = []
    func listen() throws {
        try desk.bench.runtime.activate("ocr.text")
        desk.stand?.real.voice = .init(isSeen: { [selection] in !selection.isAside && (selection.toolbar === $0 || selection.card === $0) }, announce: { [weak self] in self?.said.append($0) })
    }
    /// 看得见的按钮，按摆放次序。
    var buttons: [NSButton] {
        func find(_ view: NSView) -> [NSButton] { view.isHidden ? [] : (view as? NSButton).map { [$0] } ?? ((view as? NSStackView)?.arrangedSubviews ?? view.subviews).flatMap(find) }
        return card.map(find) ?? []
    }
    var titles: [String] { buttons.map { $0.cell?.accessibilityLabel() ?? "" } }
    var words: [String] {
        func find(_ view: NSView) -> [String] { view.isHidden ? [] : [(view as? NSTextField)?.stringValue].compactMap(\.self).filter { !$0.isEmpty } + view.subviews.flatMap(find) }
        return card.map(find) ?? []
    }
    func click(_ title: String) throws { try #require(buttons.first { $0.cell?.accessibilityLabel() == title }, "\(titles)").performClick(nil) }
    func shows(_ titles: [String]) async -> Bool { await eventually { self.titles == titles } }
    func ready() async throws { try #require(await eventually { titles.last == "复制文字" }, "\(titles)") }
    /// OCR 这边一样不剩。
    func isClean() async -> Bool { await eventually { desk.held.isEmpty && desk.stand?.real.inline == nil && desk.stand?.real.region == nil } }
}

@MainActor @Suite(.serialized) struct 选区里的结果 {
    // MARK: 复制

    @Test(arguments: Place.allCases) func 回车复制的是文字_连按也只写一次_选区收起(_ place: Place) async throws {
        let spot = try Spot(place), clipboard = spot.desk.clipboard
        try await spot.start()
        try await spot.ready()
        #expect(spot.titles == ["在窗口中校对", "复制文字"] && clipboard.texts.isEmpty && spot.selection.isOpen)
        spot.selection.pressReturn(); spot.selection.pressReturn()
        #expect(await eventually { !spot.selection.isOpen })
        for _ in 0..<20 { await Task.yield() }
        #expect(clipboard.texts == ["one\ntwo"] && clipboard.others.isEmpty && spot.desk.windows.isEmpty)
        if let task = spot.task { #expect(await task.value.map(\.kind) == .success(.empty)) }
        #expect(await spot.isClean() && spot.desk.bench.failures.isEmpty)
    }
    @Test(arguments: Place.allCases) func 点复制文字也一样_照偏好合并段落(_ place: Place) async throws {
        let spot = try Spot(place, Recognition(lines: [OcrLine(id: 0, "上一行", confidence: 1, frame: CGRect(x: 0, y: 0, width: 50, height: 20)),
                                                       OcrLine(id: 1, "下一行", confidence: 1, frame: CGRect(x: 0, y: 22, width: 50, height: 20))], order: .certain, engine: .system, engineVersion: "", isOnDevice: true))
        try await spot.start()
        try await spot.ready()
        spot.model?.style = .mergeParagraphs
        try spot.click("复制文字")
        #expect(await eventually { spot.desk.clipboard.texts == ["上一行下一行"] } && !spot.selection.isOpen)
    }
    @Test(arguments: Place.allCases) func 写不进剪贴板_卡上说明_选区留着_再按一次就好(_ place: Place) async throws {
        let spot = try Spot(place)
        try await spot.start()
        try await spot.ready()
        spot.desk.clipboard.error = .failed(.clipboard, "剪贴板写不进去")
        spot.selection.pressReturn()
        #expect(await eventually { spot.words == ["剪贴板写不进去"] } && spot.selection.isOpen && spot.titles == ["关闭", "在窗口中校对", "复制文字"])
        spot.desk.clipboard.error = nil
        spot.selection.pressReturn()
        #expect(await eventually { spot.desk.clipboard.texts == ["one\ntwo"] } && !spot.selection.isOpen)
        #expect(await spot.isClean())
    }
    /// 选区服务把「在框里点一下」也当成确认。
    @Test func 在自己的选区里点一下_不是复制() async throws {
        let spot = try Spot(.own)
        try await spot.start()
        try await spot.ready()
        spot.desk.stand?.real.region?.isClick = true
        spot.selection.confirm()
        for _ in 0..<50 { await Task.yield() }
        #expect(spot.desk.clipboard.texts.isEmpty && spot.selection.isOpen && spot.model?.phase == .ready && spot.desk.engine.calls.count == 1)
        spot.desk.stand?.real.region?.isClick = false
        spot.selection.pressReturn()
        #expect(await eventually { spot.desk.clipboard.texts == ["one\ntwo"] })
    }

    // MARK: 改选

    @Test(arguments: Place.allCases) func 识别中回车不起作用_重新框选就取消_旧结果不出现(_ place: Place) async throws {
        let spot = try Spot(place), gate = Gate(), engine = spot.desk.engine
        engine.gate = gate
        try await spot.start()
        #expect(await eventually { engine.calls.count == 1 } && spot.words == ["识别中"] && spot.titles == ["取消"])
        spot.selection.pressReturn()
        let old = try #require(spot.model)
        engine.gate = nil; engine.result = .success(.of(["new"]))
        spot.selection.select(.region(CGRect(x: 20, y: 10, width: 60, height: 30), on: FakeSelection.display))
        #expect(old.picture == nil && old.rows.isEmpty)                          // 挪开的当时就放掉
        if place == .own { spot.selection.confirm() } else { #expect(spot.selection.card == nil && spot.flow == nil); try await spot.press() }
        #expect(await eventually { engine.finished >= 2 && spot.model !== old && spot.model?.hasText == true })
        gate.open()
        for _ in 0..<50 { await Task.yield() }
        try await spot.ready()
        #expect(spot.model?.rows.map(\.text) == ["new"] && old.rows.isEmpty && spot.desk.held.count { $0.hasPrefix("图像") } == 1)
        spot.selection.pressReturn()
        #expect(await eventually { spot.desk.clipboard.texts == ["new"] })
        #expect(await spot.isClean())
    }
    /// 方向键挪框，选区服务不当成确认。
    @Test func 用键盘挪了框_旧字当场没了_回车认新的_再回车才复制() async throws {
        let spot = try Spot(.own)
        try await spot.start()
        try await spot.ready()
        spot.selection.select(.region(CGRect(x: 1, y: 0, width: 120, height: 80), on: FakeSelection.display))
        #expect(spot.model?.rows.isEmpty == true && spot.model?.picture == nil)
        #expect(await spot.shows(["识别", "关闭"]) && spot.words.isEmpty)
        spot.selection.pressReturn()
        #expect(await eventually { spot.desk.engine.calls.count == 2 })
        try await spot.ready()
        #expect(spot.desk.clipboard.texts.isEmpty)
        spot.selection.select(FakeSelection.region)
        #expect(await spot.shows(["识别", "关闭"]))
        try spot.click("识别")
        #expect(await eventually { spot.desk.engine.calls.count == 3 })
        try await spot.ready()
        spot.selection.pressEscape()
        #expect(await spot.task?.value == .failure(.cancelled))
        #expect(await spot.isClean() && spot.desk.clipboard.texts.isEmpty)
    }

    // MARK: 五种状态（LangStatesOcr）

    @Test(arguments: Place.allCases) func 没有文字_重新选就撤掉_再框一次照常(_ place: Place) async throws {
        let spot = try Spot(place, .of([]))
        try await spot.start()
        #expect(await spot.shows(["重新选", "关闭"]) && spot.words == ["没有文字"])
        spot.selection.pressReturn()                                             // 强调色的按钮就是「重新选」
        #expect(await eventually { spot.titles.isEmpty } && spot.selection.isOpen && spot.selection.card == nil && spot.desk.held.isEmpty)
        spot.desk.engine.result = .success(.of(["again"]))
        if place == .own { spot.selection.confirm() } else { try await spot.press() }
        try await spot.ready()
        spot.selection.pressReturn()
        #expect(await eventually { spot.desk.clipboard.texts == ["again"] })
    }
    @Test(arguments: Place.allCases) func 识别失败_重试(_ place: Place) async throws {
        let spot = try Spot(place)
        spot.desk.engine.result = .failure(.failed)
        try await spot.start()
        #expect(await spot.shows(["重试", "关闭"]) && spot.words == ["识别失败"])
        spot.desk.engine.result = .success(.of(["ok"]))
        try spot.click("重试")
        try await spot.ready()
        #expect(spot.desk.engine.calls.count == 2 && spot.desk.clipboard.texts.isEmpty && spot.desk.bench.failures.isEmpty)
    }
    @Test func 长图分段_写进度_按叉就停() async throws {
        let spot = try Spot(.own)
        spot.desk.engine.steps = [(3, 8)]; spot.desk.engine.gate = Gate()
        try await spot.start()
        #expect(await eventually { spot.words == ["3 / 8"] } && spot.titles == ["取消"])
        #expect(spot.desk.stand?.activities.first?.detail == "3 / 8 段")
        try spot.click("取消")
        #expect(await spot.task?.value == .failure(.cancelled) && !spot.selection.isOpen)
        #expect(await spot.isClean())
        #expect(await eventually { spot.desk.stand?.activities.isEmpty == true })
    }
    @Test func 在正在运行页停掉_卡留着可以再认() async throws {
        let spot = try Spot(.shot), gate = Gate()
        spot.desk.engine.steps = [(3, 8)]; spot.desk.engine.gate = gate
        try await spot.start()
        #expect(await eventually { spot.words == ["3 / 8"] })
        try await spot.desk.bench.run(OcrID.stop, from: .settings)
        #expect(await spot.shows(["识别", "关闭"]))
        spot.desk.engine.gate = nil
        spot.selection.pressReturn()
        try await spot.ready()
    }
    @Test(arguments: Place.allCases) func 多栏_说明顺序_缩小范围就重新框_说明可以收起(_ place: Place) async throws {
        let spot = try Spot(place, .of(["left", "right"], order: .uncertain(.columns)))
        try await spot.start()
        #expect(await spot.shows(["缩小范围", "关闭", "校对", "复制文字"]) && spot.words == ["多栏，顺序可能不对"])
        try spot.click("关闭")
        #expect(await spot.shows(["校对", "复制文字"]) && spot.selection.isOpen)
        try #require(spot.flow).act(.narrow)
        #expect(await eventually { spot.titles.isEmpty } && spot.selection.isOpen && spot.desk.held.isEmpty)
    }
    @Test func 拿不准_没有评分_顺序不明才写校对() async throws {
        for (result, isUnsure) in [(Recognition.of(["a"]), false), (.of(["a"], confidence: 0.5), false), (.of(["a"], confidence: 0.3), true), (.of(["a"], confidence: nil), true),
                                   (.of(["a"], order: .unknown), true), (.of(["a"], order: .uncertain(.seam)), true)] {
            let spot = try Spot(.own, result)
            try await spot.start()
            try await spot.ready()
            #expect(spot.titles.suffix(2) == [isUnsure ? "校对" : "在窗口中校对", "复制文字"], "\(result)")
        }
    }

    // MARK: 去校对窗口

    @Test(arguments: Place.allCases, [0.3, 1]) func 带着图与结果去校对窗口_不重认(_ place: Place, _ confidence: Double) async throws {
        let spot = try Spot(place, .of(["one", "two"], confidence: confidence))
        try await spot.start()
        try await spot.ready()
        let model = try #require(spot.model)
        try spot.click(confidence == 1 ? "在窗口中校对" : "校对")
        #expect(!spot.selection.isOpen && spot.desk.windows.count == 1 && spot.desk.model === model && model.phase == .ready && model.picture != nil)
        if let task = spot.task { #expect(await task.value.map(\.kind) == .success(.empty)) }
        #expect(model.origin == .screenshot && spot.desk.engine.calls.count == 1 && spot.desk.clipboard.texts.isEmpty && spot.desk.stand?.real.inline == nil)
        model.toggle(1); model.copy()
        #expect(await eventually { spot.desk.clipboard.texts == ["two"] })
        spot.desk.windows[0].pressClose()
        #expect(await spot.isClean())
    }
    /// 没有登记这项能力，或版本不是从选区来的。
    @Test func 没有地方放卡_照旧开校对窗口() async throws {
        let desk = Desk(hasSelection: false)
        try await desk.open(from: .selectionToolbar, version: ContentSource().current)
        #expect(desk.windows.count == 1 && desk.model.origin == .screenshot)
        let other = Desk()
        try await other.open(from: .selectionToolbar, version: ContentSource().current)
        #expect(other.windows.count == 1 && other.stand?.real.inline == nil)
        #expect(await eventually { other.model.phase == .ready } && other.engine.calls.count == 1)
    }
    @Test func 选区改过之后才到_不挂卡_不开窗_不留图() async throws {
        let spot = try Spot(.shot)
        _ = try await spot.selection.begin(.init(mode: .region))
        spot.selection.select()
        let version = spot.selection.version, image = try spot.desk.image(), owned = try image.transferred(to: spot.desk.bench.ledger.host)
        try spot.desk.bench.runtime.activate("ocr.text")
        spot.selection.close()
        await #expect(throws: ActionError.stale) { _ = try await spot.desk.stand!.perform(Invocation(action: OcrID.recognize, source: .selectionToolbar, input: .image(owned), version: version)) }
        image.release()
        #expect(await spot.isClean() && spot.desk.windows.isEmpty && spot.desk.bench.ledger.entries().isEmpty)
    }

    // MARK: 外接

    private func cloud() -> (FakeOcrEngine, FakeEngineSource) {
        let engine = FakeOcrEngine.external("视觉模型", .success(.of(["cloud"], confidence: nil, hasFrames: false)))
        return (engine, FakeEngineSource([engine], preferred: engine.info.id))
    }
    @Test(arguments: Place.allCases) func 外接停在还没发送_先让开再确认_发出去就回来(_ place: Place) async throws {
        let (engine, source) = cloud(), spot = try Spot(place, source: source), gate = Gate()
        engine.gate = gate
        try await spot.start()
        #expect(await spot.shows(["识别服务", "发送…"]) && spot.words == ["还没发送"] && engine.calls.isEmpty)
        spot.selection.pressReturn()                                             // 确认框开着
        #expect(await eventually { spot.selection.isAside })
        #expect(await eventually { engine.calls.count == 1 } && spot.selection.isAside)
        spot.desk.stand?.real.region?.reveal()
        #expect(spot.selection.isAside)                                          // 又触发一次也不去盖住确认框
        gate.open()
        #expect(await eventually { !spot.selection.isAside && spot.titles == ["识别服务", "校对", "复制文字"] } && spot.selection.isOpen)
        spot.selection.pressReturn()
        #expect(await eventually { spot.desk.clipboard.texts == ["cloud"] } && spot.desk.engine.calls.isEmpty)
        #expect(await spot.isClean())
    }
    @Test func 确认之后发送期间_选区已经回来_可以停止() async throws {
        let (engine, source) = cloud(), spot = try Spot(.shot, source: source)
        engine.steps = [(0, 1)]; engine.gate = Gate()
        try await spot.start()
        try await #require(spot.shows(["识别服务", "发送…"]))
        try spot.click("发送…")
        #expect(spot.selection.isAside)
        #expect(await eventually { !spot.selection.isAside } && spot.words == ["视觉模型"] && spot.titles == ["停止"])
        spot.selection.pressReturn()
        try spot.click("停止")
        #expect(await spot.shows(["识别服务", "发送…"]) && spot.selection.isOpen && spot.desk.clipboard.texts.isEmpty)
    }
    @Test func 在确认框里取消_选区回来_还没发送() async throws {
        let (engine, source) = cloud(), spot = try Spot(.own, source: source)
        engine.result = .failure(.cancelled)
        try await spot.start()
        try await #require(spot.shows(["识别服务", "发送…"]))
        try spot.click("发送…")
        #expect(await eventually { !spot.selection.isAside && spot.model?.phase == .unsent } && spot.titles == ["识别服务", "发送…"])
    }
    @Test func 在卡里换成系统_马上认_换回去又要发送() async throws {
        let (engine, source) = cloud(), spot = try Spot(.shot, source: source)
        try await spot.start()
        try await #require(spot.shows(["识别服务", "发送…"]))
        let pop = try #require(spot.buttons.first as? NSPopUpButton)
        #expect(pop.itemTitles == ["系统", "视觉模型"] && pop.titleOfSelectedItem == "视觉模型")
        pop.selectItem(at: 0); pop.sendAction(pop.action, to: pop.target)
        #expect(await spot.shows(["识别服务", "在窗口中校对", "复制文字"]) && spot.desk.engine.calls.count == 1)
        let again = try #require(spot.buttons.first as? NSPopUpButton)
        again.selectItem(at: 1); again.sendAction(again.action, to: again.target)
        #expect(await spot.shows(["识别服务", "发送…"]) && engine.calls.isEmpty)
    }
    @Test func 外接的失败_超限给两个办法_别的给重试_首选没了只能换() async throws {
        let (engine, source) = cloud()
        for (failure, words, titles) in [(OcrFailure.tooLarge(bytes: 12 << 20, limit: 10 << 20), "12 MB，服务上限 10 MB", ["缩小范围", "用系统识别"]), (.service("没有网络"), "没有网络", ["重试"])] {
            engine.result = .failure(failure)
            let spot = try Spot(.own, source: source)
            try await spot.start()
            try await #require(spot.shows(["识别服务", "发送…"]))
            spot.selection.pressReturn()
            #expect(await spot.shows(["识别服务"] + titles) && spot.words == [words] && !spot.selection.isAside)
            guard titles.count == 2 else {
                spot.selection.pressReturn()
                #expect(await eventually { spot.selection.reveals == 2 })                                // 重试也要重新确认
                continue
            }
            spot.selection.pressReturn()
            try await spot.ready()
            #expect(spot.desk.engine.calls.count == 1)
        }
        let spot = try Spot(.own, source: FakeEngineSource([engine], preferred: OcrEngineID("ext.删掉的")))
        try await spot.start()
        #expect(await spot.shows(["识别服务"]) && spot.words == ["OCR 服务用不了"])
    }

    // MARK: 旁白

    @Test(arguments: Place.allCases) func 旁白_挂上就念第一个状态_每个状态只念一次(_ place: Place) async throws {
        let spot = try Spot(place), gate = Gate()
        spot.desk.engine.gate = gate
        try spot.listen()
        try await spot.start()
        #expect(await eventually { spot.desk.engine.calls.count == 1 } && spot.said == ["识别中"])
        gate.open()
        try await spot.ready()
        #expect(spot.said == ["识别中", "one\ntwo"])
        let lost = try Spot(place, source: FakeEngineSource([cloud().0], preferred: OcrEngineID("ext.删掉的")))
        try lost.listen()
        try await lost.start()
        #expect(await lost.shows(["识别服务"]) && lost.said == ["OCR 服务用不了"])
    }
    @Test(arguments: Place.allCases) func 旁白_外接先念还没发送_让开期间不念_回来再说现在怎样(_ place: Place) async throws {
        let (engine, source) = cloud(), spot = try Spot(place, source: source), confirm = Gate(), sending = Gate()
        try spot.listen()
        try await spot.start()
        try await #require(spot.shows(["识别服务", "发送…"]))
        #expect(spot.said == ["还没发送"])
        engine.gate = confirm; engine.result = .failure(.cancelled)
        try spot.click("发送…")
        #expect(await eventually { engine.calls.count == 1 })
        for _ in 0..<20 { await Task.yield() }
        #expect(spot.selection.isAside && spot.said == ["还没发送"])
        confirm.open()                                                           // 在确认框里取消
        #expect(await eventually { !spot.selection.isAside && spot.said == ["还没发送", "还没发送"] })
        engine.gate = sending; engine.steps = [(0, 1)]; engine.result = .success(.of(["cloud"], confidence: nil, hasFrames: false))
        try spot.click("发送…")
        #expect(await eventually { !spot.selection.isAside && spot.said.count == 3 })
        sending.open()
        try await spot.ready()
        #expect(spot.said == ["还没发送", "还没发送", "视觉模型", "cloud"])
    }

    // MARK: 收场

    enum Leave: CaseIterable { case cross, escape, close, locked, disabled, dismissed }
    @Test(arguments: Place.allCases, Leave.allCases) func 怎么走都不留工作_图_选区与卡(_ place: Place, _ how: Leave) async throws {
        for isBusy in [true, false] {
            let spot = try Spot(place), selection = spot.selection
            if isBusy { spot.desk.engine.gate = Gate() }
            try await spot.start()
            if isBusy { try #require(await eventually { spot.desk.engine.calls.count == 1 && spot.titles == ["取消"] }) } else { try await spot.ready() }
            let model = try #require(spot.model)
            switch how {
            case .cross: if isBusy { try spot.click("取消") } else { try #require(spot.flow).act(.cancel) }
            case .escape: selection.pressEscape()
            case .close: selection.close()
            case .locked: selection.loseDisplay()
            case .disabled: try await spot.desk.bench.runtime.disable(["ocr.text"])
            case .dismissed: if place == .shot { selection.dismissAccessory() } else { selection.close() }   // 换工具
            }
            #expect(await eventually { spot.desk.bench.ledger.entries(of: "ocr.text").isEmpty && model.isClosed }, "\(how) \(spot.desk.held)")
            #expect(model.picture == nil && selection.card == nil && spot.desk.windows.isEmpty && spot.desk.clipboard.texts.isEmpty)
            // 截图的选区不归 OCR 收。
            #expect(selection.isOpen == (place == .shot && how != .close))
            if let task = spot.task { _ = await task.value; #expect(selection.toolbar == nil) }
            #expect(await eventually { spot.desk.engine.finished == spot.desk.engine.calls.count } && spot.desk.bench.failures.allSatisfy { $0 == .stale })
        }
    }
    @Test func 组件收场时_挂着的卡一起停下并等到停() async throws {
        let spot = try Spot(.shot)
        spot.desk.engine.gate = Gate()
        try await spot.start()
        try #require(await eventually { spot.desk.engine.calls.count == 1 })
        let model = try #require(spot.model)
        try await spot.desk.stand?.shutdown()
        #expect(model.isClosed && spot.desk.stand?.real.inline == nil && spot.desk.engine.finished == 1 && !spot.desk.held.contains { $0.hasPrefix("图像") })
    }
    @Test func 再点一次识字_新卡顶掉旧卡_旧的停下() async throws {
        let spot = try Spot(.shot)
        spot.desk.engine.gate = Gate()
        try await spot.start()
        let old = try #require(spot.model)
        spot.desk.engine.gate = nil
        try await spot.press()
        #expect(await eventually { old.isClosed && spot.model !== old && spot.model?.hasText == true })
        #expect(spot.selection.card === spot.flow?.card && spot.desk.held.count { $0.hasPrefix("图像") } == 1)
    }

    // MARK: 摆放（LangRegionOcr）

    @Test func 尺寸照画板_超过八行在卡里滚动() async throws {
        for (lines, height) in [(1, CGFloat(93)), (2, 123), (8, 303), (30, 303)] {
            let spot = try Spot(.own, .of((0..<lines).map { "line \($0)" }))
            try await spot.start()
            try await spot.ready()
            let shown = Offscreen.host(try #require(spot.card))
            #expect(shown.size == CGSize(width: 470, height: height), "\(lines) 行")
        }
        let spot = try Spot(.own)
        spot.desk.engine.gate = Gate()
        try await spot.start()
        #expect(Offscreen.host(try #require(spot.card)).size == CGSize(width: 318, height: 44))
    }
}

/// 真的选区服务与选区层，按键直接交给它；窗口不上屏。
@MainActor @Suite(.serialized) struct 真选区里的结果 {
    @MainActor private final class Table {
        let desk: Desk, capture = FakeStillCapture()
        private(set) var session: ActiveSelection?
        private var center: SelectionCenter!
        init(_ result: Recognition = .of(["one", "two"])) {
            desk = Desk(result)
            let screen = SelectionScreen(display: .init(id: 1, uuid: "假屏", pixelWidth: 2000, pixelHeight: 1200, scale: 2), frame: CGRect(x: 0, y: 0, width: 1000, height: 600))
            center = SelectionCenter(capture: capture, curtain: desk.bench.curtain, events: desk.bench.events, environment: SelectionEnvironment(
                screens: { [screen] }, pointer: { CGPoint(x: 500, y: 300) }, isCurrent: { _ in true }, sleep: { _ in }, windowCheck: .milliseconds(5), isUnseen: true, announce: { _ in }))
            desk.bench.capabilities.register(.selection) { [unowned self] owner in Spy(center.service(for: owner)) { self.session = $0 } }
        }
        @MainActor private final class Spy: SelectionService {
            let real: any SelectionService, seen: (ActiveSelection) -> Void
            init(_ real: any SelectionService, _ seen: @escaping (ActiveSelection) -> Void) { self.real = real; self.seen = seen }
            func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
                let session = try await real.begin(options)
                seen(session as! ActiveSelection)
                return session
            }
        }
        var overlay: OverlayView? { session?.stages.first?.view }
        var flow: InlineFlow? { desk.stand?.real.region?.flow }
        func drag(_ rect: CGRect) {
            overlay?.send(.down(CGPoint(x: rect.minX * 2, y: rect.minY * 2)))
            overlay?.send(.dragged(CGPoint(x: rect.maxX * 2, y: rect.maxY * 2)))
            overlay?.send(.up)
        }
        func press(_ key: UInt16, _ text: String = "") {
            guard let panel = session?.stages.first?.panel else { return }
            panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                             characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: key)!)
        }
        func start() async throws -> Task<Result<Content, ActionError>, Never> {
            session = nil
            let task = try desk.bench.router.start(Invocation(action: OcrID.region, source: .hotkey))
            try #require(await eventually { session != nil })
            drag(CGRect(x: 100, y: 100, width: 470, height: 50))
            try #require(await eventually { flow?.model.hasText == true })
            // 卡晚一拍才跟上。
            try #require(await eventually { layOut(); return session?.toolbar?.frame.width == 470 })
            return task
        }
        func layOut() { overlay?.layoutSubtreeIfNeeded() }
        /// 组合键。返回有没有人理。
        @discardableResult func command(_ text: String, code: UInt16 = 0, _ modifiers: NSEvent.ModifierFlags = .command) -> Bool {
            guard let panel = session?.stages.first?.panel else { return false }
            return panel.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                                     characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
        }
        var focus: NSResponder? { session?.stages.first?.panel.firstResponder }
        /// 卡上的文字框，点进去。
        func edit() throws -> NSTextView {
            func find(_ view: NSView) -> NSTextView? { view as? NSTextView ?? view.subviews.lazy.compactMap(find).first }
            let text = try #require(session?.toolbar.flatMap(find))
            try #require(text.window?.makeFirstResponder(text) == true)
            return text
        }
    }
    @Test func 卡贴在选区下方_挪框就重认_回车复制并收起() async throws {
        let table = Table(), task = try await table.start(), container = try #require(table.session?.toolbar)
        #expect(container.frame == CGRect(x: 100, y: 164, width: 470, height: 123) && container.subviews.count == 1)   // 自带底板，没有再垫
        table.press(124)                                                         // 方向键
        #expect(table.flow?.model.rows.isEmpty == true)
        #expect(await eventually { table.layOut(); return container.frame.height == 44 } && table.session?.stages.isEmpty == false)
        table.desk.engine.result = .success(.of(["moved"]))
        table.press(36, "\r")
        #expect(await eventually { table.flow?.model.rows.map(\.text) == ["moved"] } && table.desk.clipboard.texts.isEmpty)
        table.drag(CGRect(x: 600, y: 300, width: 200, height: 100))              // 松手就认
        #expect(await eventually { table.desk.engine.calls.count == 3 && table.flow?.model.hasText == true && table.flow?.card.primary != nil })
        #expect(table.desk.engine.calls.last == .init(width: 400, height: 200, region: nil))
        table.press(36, "\r")
        #expect(await task.value.map(\.kind) == .success(.empty) && table.desk.clipboard.texts == ["moved"])
        #expect(await eventually { table.desk.bench.ledger.entries().isEmpty } && !table.desk.bench.curtain.isDrawn)
    }
    /// 卡在挂上的当时就进了选区的窗口，第一个状态因此念得到。
    @Test func 旁白_真选区里也从第一个状态念起() async throws {
        let table = Table()
        var said: [String] = []
        try table.desk.bench.runtime.activate("ocr.text")
        table.desk.stand?.real.voice = .init(isSeen: { $0.window != nil }, announce: { said.append($0) })
        let task = try await table.start()
        #expect(said == ["识别中", "one\ntwo"])
        table.press(53, "\u{1b}")
        #expect(await task.value == .failure(.cancelled) && said.count == 2)
    }
    @Test func 改过的字_复制的就是它_改字时回车是换行() async throws {
        let table = Table(), task = try await table.start(), text = try table.edit()
        #expect(text.string == "one\ntwo")
        text.insertText("1", replacementRange: NSRange(location: 0, length: 3))
        text.setSelectedRange(NSRange(location: 5, length: 0))
        table.press(36, "\r")
        text.insertText("three", replacementRange: text.selectedRange())
        #expect(text.string == "1\ntwo\nthree" && table.desk.clipboard.texts.isEmpty && table.session?.stages.isEmpty == false)
        #expect(await eventually { table.layOut(); return table.session?.toolbar?.frame.height == 153 })   // 多一行，卡跟着高
        #expect(table.command("\r", code: 36))
        #expect(await task.value.map(\.kind) == .success(.empty) && table.desk.clipboard.texts == ["1\ntwo\nthree"])
    }
    @Test func 只复制选中的一段_卡留着_没选中就是全部() async throws {
        let table = Table(), task = try await table.start(), text = try table.edit(), clipboard = table.desk.clipboard
        text.setSelectedRange(NSRange(location: 1, length: 4))
        #expect(table.command("c"))
        #expect(await eventually { clipboard.texts == ["ne\nt"] } && table.session?.stages.isEmpty == false)
        #expect(table.command("x"))
        #expect(await eventually { clipboard.texts == ["ne\nt", "ne\nt"] } && text.string == "owo" && table.flow?.model.plainText == "owo")
        #expect(table.command("a") && text.selectedRange() == NSRange(location: 0, length: 3))
        text.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(table.command("c"))
        #expect(await task.value.map(\.kind) == .success(.empty) && clipboard.texts.last == "owo" && clipboard.texts.count == 3)
    }
    @Test func 撤销与重做_复制的就是看到的字_换了一份就撤不回旧字() async throws {
        let table = Table(), task = try await table.start(), text = try table.edit(), model = try #require(table.flow?.model)
        text.insertText("X", replacementRange: NSRange(location: 0, length: 3))
        #expect(model.plainText == "X\ntwo")
        table.command("z")
        #expect(text.string == "one\ntwo" && model.plainText == "one\ntwo")
        table.command("z", [.command, .shift])
        #expect(text.string == "X\ntwo" && model.plainText == "X\ntwo")
        table.desk.engine.result = .success(.of(["new"]))
        model.recognize()
        #expect(await eventually { text.string == "new" })
        _ = try table.edit()
        table.command("z")
        #expect(text.string == "new" && model.plainText == "new")
        table.press(53, "\u{1b}"); table.press(53, "\u{1b}")
        _ = await task.value
    }
    /// 结果已经清空、卡晚一拍才跟上，这时框里还是旧字，不能写回来：图里可能有刚被遮住的内容。
    @Test func 刚重认就打字_旧字不回来() async throws {
        let table = Table(), task = try await table.start(), text = try table.edit(), model = try #require(table.flow?.model)
        table.desk.engine.gate = Gate()
        model.recognize()
        text.insertText("X", replacementRange: NSRange(location: 0, length: 0))
        #expect(model.rows.isEmpty)
        #expect(await eventually { !(table.focus is NSTextView) } && model.rows.isEmpty)
        table.press(53, "\u{1b}")
        _ = await task.value
    }
    @Test func 全删了就没有可复制的() async throws {
        let table = Table(), task = try await table.start(), text = try table.edit()
        text.insertText("", replacementRange: NSRange(location: 0, length: 7))
        #expect(await eventually { table.flow?.model.canSend == false })
        table.command("\r", code: 36)
        for _ in 0..<20 { await Task.yield() }
        #expect(table.desk.clipboard.texts.isEmpty && table.session?.stages.isEmpty == false)
        table.press(53, "\u{1b}"); table.press(53, "\u{1b}")
        _ = await task.value
    }
    @Test func 改字时方向键不挪框_第一下Esc只退出改字_字留着_回车复制() async throws {
        let table = Table(), task = try await table.start(), text = try table.edit()
        text.setSelectedRange(NSRange(location: 7, length: 0))
        text.insertText("!", replacementRange: text.selectedRange())
        table.press(123, "\u{F702}")
        #expect(table.flow?.model.plainText == "one\ntwo!" && text.selectedRange().location == 7)
        table.press(53, "\u{1b}")
        #expect(table.focus !== text && table.session?.stages.isEmpty == false)
        table.press(36, "\r")
        #expect(await task.value.map(\.kind) == .success(.empty) && table.desk.clipboard.texts == ["one\ntwo!"])
    }
    /// 改一个字就把整段重念一遍，没法用。
    @Test func 旁白_改字不重念_复制一段只说已复制() async throws {
        let table = Table()
        var said: [String] = []
        try table.desk.bench.runtime.activate("ocr.text")
        table.desk.stand?.real.voice = .init(isSeen: { $0.window != nil }, announce: { said.append($0) })
        let task = try await table.start(), text = try table.edit()
        text.insertText("X", replacementRange: NSRange(location: 0, length: 3))
        for _ in 0..<20 { await Task.yield() }
        #expect(said == ["识别中", "one\ntwo"])
        text.setSelectedRange(NSRange(location: 0, length: 1))
        table.command("c")
        #expect(await eventually { said.last == "已复制" })
        #expect(await eventually { table.flow?.model.isCopied == false })
        for _ in 0..<20 { await Task.yield() }
        #expect(said == ["识别中", "one\ntwo", "已复制"])
        table.press(53, "\u{1b}"); table.press(53, "\u{1b}")
        _ = await task.value
    }
    @Test func Tab先到文字再到按钮_空格按下_Esc取消() async throws {
        let table = Table(.of(["one"], confidence: 0.3)), task = try await table.start()
        table.press(48, "\t")
        #expect(table.focus is NSTextView)
        table.press(48, "\t")
        let panel = try #require(table.session?.stages.first?.panel)
        #expect((panel.firstResponder as? NSButton)?.cell?.accessibilityLabel() == "校对")
        table.press(49, " ")
        #expect(await task.value.map(\.kind) == .success(.empty) && table.desk.windows.count == 1 && table.desk.engine.calls.count == 1)
        table.desk.windows[0].pressClose()
        let again = try await table.start()
        table.press(53, "\u{1b}")
        #expect(await again.value == .failure(.cancelled))
        #expect(await eventually { table.desk.bench.ledger.entries().isEmpty } && table.desk.clipboard.texts.isEmpty)
    }
}
