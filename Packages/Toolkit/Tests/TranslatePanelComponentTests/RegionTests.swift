import AppKit
import Contracts
import Foundation
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 译文从哪个选区来：自己开的，还是截图的。
enum Place: CaseIterable, CustomTestStringConvertible {
    case own, shot
    var testDescription: String { self == .own ? "截图翻译" : "截图工具栏" }
}
/// 选区里的一次翻译。路由、交接是真的，选区、OCR、引擎是替身；附属卡的规矩与正式的是同一份。
@MainActor private final class Spot {
    let desk: Desk, place: Place, selection: FakeSelection, script: ReaderScript
    private(set) var task: Task<Result<Content, ActionError>, Never>?
    /// 旁白念过的话，依次。
    private(set) var said: [String] = []
    var bench: Bench { desk.bench }
    var clipboard: TextClipboard { desk.kit.clipboard }

    init(_ place: Place) throws {
        self.place = place
        let kit = TranslateBench([TranslatePanelComponent.self], others: [FakeReader.self, FakePin.self])
        script = kit.addReader(); selection = kit.bench.addSelection()
        desk = try Desk(kit)
        desk.panel.voice = RegionVoice(isSeen: { [selection] in !selection.isAside && (selection.toolbar === $0 || selection.card === $0) }, announce: { [weak self] in self?.said.append($0) })
    }
    /// 框好、松手，截图里再点「翻译」。OCR 没成时抛出来。
    func start() async throws {
        switch place {
        case .own:
            task = try bench.router.start(Invocation(action: "translate.shot", source: .menu))
            try #require(await eventually { selection.isOpen })
            selection.select(); selection.confirm()
        case .shot:
            _ = try await selection.begin(.init(mode: .region))
            selection.owner = bench.ledger.host
            selection.select()
            try await press()
        }
    }
    /// 截图工具栏上点「翻译」。
    func press() async throws {
        let image = try ImageRef(copying: TestImage.make(), scale: 1, owner: bench.ledger.host)
        defer { image.release() }
        try await bench.run("translate.image", from: .selectionToolbar, input: .image(image), version: selection.version, target: selection.target)
    }
    /// 改选另一块，松手。
    func reselect(x: CGFloat = 20) { selection.select(.region(CGRect(x: x, y: 10, width: 60, height: 30), on: FakeSelection.display)) }

    var home: NSView? { place == .own ? selection.toolbar : selection.card }
    var card: RegionCard? { home as? RegionCard }
    var bar: PanelNotice? { (home as? RegionBar)?.notice.notice }
    var translation: RegionTranslation? { place == .own ? desk.panel.region?.translation : desk.panel.inline }
    var model: PanelModel? { translation?.model }
    /// 看得见的按钮，按摆放次序。
    var buttons: [NSButton] {
        func find(_ view: NSView) -> [NSButton] { view.isHidden ? [] : (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(find) }
        return home.map(find) ?? []
    }
    var titles: [String] { buttons.map { $0.cell?.accessibilityLabel() ?? "" } }
    func click(_ title: String) throws {
        let button = try #require(buttons.first { $0.cell?.accessibilityLabel() == title }, "\(titles)")
        button.sendAction(button.action, to: button.target)
    }
    func reaches(_ phase: PanelPhase) async -> Bool { await eventually { model?.phase == phase && card != nil } }
    func done() async throws { try #require(await eventually { titles.contains("复制译文") }, "\(titles)") }
    /// 图、选区、卡、在途的请求一样不剩。
    func isClean() async -> Bool { await eventually { bench.ledger.entries().isEmpty && desk.panel.inline == nil && desk.panel.region == nil } }
}

@MainActor @Suite struct RegionTests {
    static let foot = ["翻译方向", "这次用的翻译服务"], done = foot + ["钉住译文", "在窗口中打开", "复制译文"]

    // MARK: 直接出译文

    @Test("系统翻译直接出译文；回车只复制译文，连按也只写一次，选区收起", arguments: Place.allCases) func copies(_ place: Place) async throws {
        let spot = try Spot(place)
        try await spot.start()
        try await spot.done()
        #expect(spot.titles == Self.done && spot.desk.local.requests.map(\.segments) == [["one", "two"]])
        #expect(spot.model?.pairs == [TextLine("one", translation: "译one"), TextLine("two", translation: "译two")])
        #expect(await eventually { spot.said.last == "译one\n译two" } && spot.clipboard.texts.isEmpty && spot.selection.isOpen)
        spot.selection.pressReturn(); spot.selection.pressReturn()
        #expect(await eventually { !spot.selection.isOpen })
        await spot.desk.settle()
        #expect(spot.clipboard.texts == ["译one\n译two"] && spot.desk.surfaces.isEmpty)
        if let task = spot.task { #expect(await task.value.map(\.kind) == .success(.empty)) }
        #expect(await spot.isClean() && spot.bench.failures.isEmpty)
    }
    @Test("写不进剪贴板时原因在卡上，选区留着，可以再按", arguments: Place.allCases) func copyFails(_ place: Place) async throws {
        let spot = try Spot(place)
        try await spot.start()
        try await spot.done()
        spot.clipboard.error = .failed(.clipboard, "剪贴板写不进去")
        spot.selection.pressReturn()
        #expect(await eventually { spot.said.last == "剪贴板写不进去" } && spot.selection.isOpen)
        spot.clipboard.error = nil
        spot.selection.pressReturn()
        #expect(await eventually { !spot.selection.isOpen } && spot.clipboard.texts.count == 1)
        #expect(await spot.isClean())
    }
    /// 选区服务把「在框里点一下」也当成确认。
    @Test("在自己的选区里点一下不是复制") func click() async throws {
        let spot = try Spot(.own)
        try await spot.start()
        try await spot.done()
        spot.desk.panel.region?.isClick = true
        spot.selection.confirm()
        await spot.desk.settle()
        #expect(spot.clipboard.texts.isEmpty && spot.selection.isOpen && spot.script.reads == 1)
    }

    // MARK: OCR

    @Test("OCR 失败：一次都不翻译，原因交给发起的一方", arguments: Place.allCases) func readFails(_ place: Place) async throws {
        let spot = try Spot(place)
        spot.script.result = .failure(.failed(.internalError, "识别失败"))
        if place == .shot {
            await #expect(throws: ActionError.failed(.internalError, "识别失败")) { try await spot.start() }
            #expect(spot.selection.isOpen && spot.selection.card == nil)
            spot.selection.close()
        } else {
            try await spot.start()
            #expect(await spot.task?.value.map(\.kind) == .failure(.failed(.internalError, "识别失败")))
            #expect(!spot.selection.isOpen)
        }
        #expect(spot.desk.local.runs.isEmpty && spot.desk.remote.runs.isEmpty)
        #expect(await spot.isClean())
    }
    @Test("没有文字：一次都不翻译，选区留着，可以重新框", arguments: Place.allCases) func noText(_ place: Place) async throws {
        let spot = try Spot(place)
        spot.script.result = .success([TextLine("  ")])
        if place == .shot { await #expect(throws: ActionError.failed(.image, "没有文字")) { try await spot.start() } } else {
            try await spot.start()
            #expect(await eventually { spot.bar?.text == "没有文字" })
            spot.selection.pressReturn()   // 这一条上没有主按钮
        }
        await spot.desk.settle()
        #expect(spot.desk.local.runs.isEmpty && spot.selection.isOpen && spot.script.reads == 1)
        spot.script.result = .success([TextLine("three", confidence: 1)])
        spot.reselect()
        if place == .own { spot.selection.confirm() } else { try await spot.press() }
        try await spot.done()
        #expect(spot.model?.pairs == [TextLine("three", translation: "译three")])
        spot.selection.pressEscape(); spot.selection.pressEscape()
        #expect(await spot.isClean())
    }

    // MARK: 改选

    @Test("识别到一半重新框选：旧的停下，识别完也不翻译", arguments: Place.allCases) func reselectWhileReading(_ place: Place) async throws {
        let spot = try Spot(place), gate = Gate()
        spot.script.gate = gate
        let first = Task { try await spot.start() }
        #expect(await eventually { gate.arrivals == 1 })
        if place == .own { #expect(spot.bar == PanelNotice(lead: .busy, text: "识别中", buttons: [.cancel])); #expect(await eventually { spot.said == ["识别中"] }) }
        spot.script.gate = nil
        spot.script.result = .success([TextLine("new", confidence: 1)])
        spot.reselect()
        if place == .own { spot.selection.confirm() } else { try await spot.press() }
        try await spot.done()
        gate.open()
        if place == .own { try await first.value } else { await #expect(throws: ActionError.stale) { try await first.value } }
        await spot.desk.settle()
        #expect(spot.desk.local.requests.map(\.segments) == [["new"]] && spot.model?.text == "new")
        spot.selection.pressEscape(); spot.selection.close()
        #expect(await spot.isClean())
    }
    @Test("译到一半改选、换工具或再点一次「翻译」：在途取消，迟到的译文不出现", arguments: Place.allCases) func reselectWhileTranslating(_ place: Place) async throws {
        let spot = try Spot(place)
        spot.desk.local.onStart = { _ in }
        try await spot.start()
        #expect(await eventually { spot.desk.local.runs.count == 1 && spot.card != nil })
        let old = try #require(spot.model), run = try #require(spot.desk.local.last)
        if place == .own { spot.reselect() } else { spot.selection.dismissAccessory() }
        #expect(run.cancels == 1 && spot.translation == nil && spot.card == nil)
        run.finish()
        await spot.desk.settle()
        #expect(old.pairs.isEmpty && spot.card == nil && spot.selection.isOpen)
        // 用方向键挪的框不会自己重来，按回车或点「翻译」才认新的。
        if place == .own {
            #expect(spot.bar == PanelNotice(lead: .none, text: "图片改过了", buttons: [.cancel, .translate]) && spot.script.reads == 1)
            spot.desk.local.answersAtOnce()
            try spot.click("翻译")
            try await spot.done()
            #expect(spot.script.reads == 2)
        }
        spot.selection.close()
        #expect(await spot.isClean())
    }

    // MARK: 外接

    @Test("外接停在待发送；确认时选区让开，回来再念一次；只发一次", arguments: Place.allCases) func sends(_ place: Place) async throws {
        let spot = try Spot(place), remote = spot.desk.remote
        spot.desk.kit.prefer(TranslateBench.deepL)
        var back: (@MainActor () -> Void)?
        remote.onStart = { run in
            run.onProceed = { [unowned run] in back = run.stage?.stepAside() }
            run.send(.waiting(.confirm))
        }
        try await spot.start()
        #expect(await spot.reaches(.waiting(.confirm)))
        #expect(await eventually { spot.titles == ["发送…"] + Self.foot + ["在窗口中打开"] }, "\(spot.titles)")
        #expect(remote.last?.proceeds == 0 && !spot.selection.isAside)
        spot.selection.pressReturn()
        #expect(await eventually { spot.selection.isAside && remote.last?.proceeds == 1 })
        if place == .own {   // 又按了一次快捷键：不能把确认框压到下面去
            try await spot.bench.run("translate.shot", from: .hotkey)
            #expect(spot.selection.isAside)
        }
        let before = spot.said.count
        back?()                                                                  // 取消了确认框
        remote.last?.send(.waiting(.confirm))
        #expect(!spot.selection.isAside && spot.said.count == before + 1 && spot.said.last == "DeepL")
        await spot.desk.settle()
        spot.selection.pressReturn()
        #expect(await eventually { remote.last?.proceeds == 2 })
        back?()
        remote.last?.finish()
        try await spot.done()
        #expect(remote.runs.count == 1 && spot.desk.local.runs.isEmpty)
        spot.selection.close()
        #expect(await spot.isClean())
    }

    /// 菜单开着时会占住弹它的那个任务，主线程上别的任务都得等。
    @Test("回车「换服务」：菜单不在任务里弹，连按只弹一次；还没弹就收了选区，不弹", arguments: Place.allCases) func changesService(_ place: Place) async throws {
        let spot = try Spot(place)
        spot.desk.local.onStart = { $0.send(.failed(.unsupported("en"))) }
        try await spot.start()
        #expect(await spot.reaches(.failed(.unsupported("en"))))
        #expect(await eventually { spot.titles == ["换服务"] + Self.foot + ["在窗口中打开"] }, "\(spot.titles)")
        let card = try #require(spot.card), home = Offscreen.host(card)
        var inTask: [Bool] = [], menus: [[String]] = []
        card.menus.pop = { menu, _ in inTask.append(withUnsafeCurrentTask { $0 != nil }); menus.append(menu.items.map(\.title)) }
        await spot.desk.settle()
        /// 排在前面的都弹过了。
        func popped() async { var isDone = false; RunLoop.main.perform { MainActor.assumeIsolated { isDone = true } }; #expect(await eventually { isDone }) }
        spot.selection.pressReturn()
        #expect(await eventually { !menus.isEmpty })
        #expect(inTask == [false] && menus.first?.first == "仅这次" && spot.selection.isOpen)
        card.main?.press(); card.main?.press()
        await popped()
        #expect(menus.count == 2)
        card.main?.press()
        home.window.contentView = nil
        await popped()
        #expect(menus.count == 2)
        spot.selection.close()
        #expect(await spot.isClean())
    }

    // MARK: 校对、钉住、进窗口

    @Test("有拿不准的行才给「校对」，连评分与位置交出去；校对窗口没有时不显示", arguments: Place.allCases) func review(_ place: Place) async throws {
        let lines = [TextLine("one", confidence: 0.95), TextLine("two", confidence: 0.4, frame: CGRect(x: 1, y: 2, width: 3, height: 4))]
        for confidence in [nil, 0.89, 0.9] as [Double?] {
            let spot = try Spot(place)
            spot.script.result = .success([TextLine("one", confidence: confidence)])
            try await spot.start()
            try await spot.done()
            #expect(spot.titles.contains("校对") == (confidence != 0.9))
            spot.selection.close()
        }
        let spot = try Spot(place)
        spot.script.result = .success(lines)
        try await spot.start()
        try await spot.done()
        spot.script.handError = .busy(nil, nil)
        try spot.click("校对")
        #expect(await eventually { spot.said.last == "没有打开校对" } && spot.selection.isOpen)
        #expect(await eventually { !spot.selection.isAside })
        spot.script.handError = nil
        try spot.click("校对")
        #expect(await eventually { !spot.selection.isOpen } && spot.script.reviewed == [lines] && spot.clipboard.texts.isEmpty)
        #expect(await spot.isClean())

        let alone = try Spot(place)
        alone.script.result = .success(lines)
        try await alone.start()
        try await alone.done()
        try await alone.bench.runtime.disable(["ocr.text"])
        #expect(await eventually { !alone.titles.contains("校对") } && alone.titles.contains("复制译文"))   // 译文还在
        alone.selection.close()
    }
    @Test("钉住交出逐段对照，成了才收选区；贴图关着没有这个按钮，译文照样能复制", arguments: Place.allCases) func pin(_ place: Place) async throws {
        let spot = try Spot(place)
        try await spot.start()
        try await spot.done()
        try spot.click("钉住译文")
        #expect(await eventually { !spot.selection.isOpen } && spot.script.pinned == [[TextLine("one", translation: "译one"), TextLine("two", translation: "译two")]])
        #expect(await spot.isClean())

        let plain = try Spot(place)
        try await plain.bench.runtime.disable(["capture.pin"])
        try await plain.start()
        try await plain.done()
        #expect(plain.titles == Self.foot + ["在窗口中打开", "复制译文"])
        plain.selection.pressReturn()
        #expect(await eventually { plain.clipboard.texts.count == 1 })
    }
    @Test("在窗口中打开：先收选区，译文原样带过去，不重译", arguments: Place.allCases) func window(_ place: Place) async throws {
        let spot = try Spot(place)
        try await spot.start()
        try await spot.done()
        let model = try #require(spot.model)
        try spot.click("在窗口中打开")
        #expect(!spot.selection.isOpen && spot.desk.surfaces.map(\.model) .first === model && spot.desk.surfaces.count == 1)
        if let task = spot.task { #expect(await task.value.map(\.kind) == .success(.empty)) }
        await spot.desk.settle()
        #expect(model.isDone && model.recognized == 2 && spot.desk.local.runs.count == 1 && spot.desk.panel.inline == nil)
        model.edit("three"); model.translate()                                   // 窗里照常能改、能译
        #expect(await eventually { model.isDone && model.pairs == [TextLine("three", translation: "译three")] })
        spot.desk.surfaces.first?.close()
        #expect(await spot.isClean())
    }
    @Test("点出处：先转进窗口、收起选区，再打开网页；没点不打开", arguments: Place.allCases) func credit(_ place: Place) async throws {
        let spot = try Spot(place), link = try #require(URL(string: "https://niu.example.invalid"))
        spot.desk.local.routes = [RouteInfo(id: .system, title: "小牛翻译", symbol: "server.rack", isExternal: false, credit: VendorCredit(text: "由小牛翻译提供技术支持", link: link))]
        var opened: [URL] = [], wasReady: [Bool] = []
        spot.desk.panel.openLink = { [unowned spot] in opened.append($0); wasReady.append(!spot.selection.isOpen && spot.desk.surfaces.count == 1) }
        try await spot.start()
        try await spot.done()
        let model = try #require(spot.model)
        #expect(opened.isEmpty && spot.titles == ["由小牛翻译提供技术支持"] + Self.done)
        try spot.click("由小牛翻译提供技术支持")
        #expect(opened == [link] && wasReady == [true] && spot.desk.surfaces.first?.model === model)
        await spot.desk.settle()
        #expect(model.isDone && model.credit?.link == link && spot.desk.local.runs.count == 1 && opened.count == 1)
        spot.desk.surfaces.first?.close()
        #expect(await spot.isClean())
    }
    @Test("系统翻译译到一半进窗口：借的视图没了，在窗里重来一次") func movesWhileRunning() async throws {
        let spot = try Spot(.shot)
        spot.desk.local.onStart = { _ in }
        try await spot.start()
        #expect(await eventually { spot.desk.local.runs.count == 1 && spot.titles.contains("取消") })
        let model = try #require(spot.model)
        try spot.click("在窗口中打开")
        #expect(spot.desk.local.runs.map(\.cancels) == [1, 0])
        spot.desk.local.last?.finish()
        #expect(await eventually { model.isDone })
    }
    @Test("外接发出去以后进窗口：不重发，接着收") func movesWhileSending() async throws {
        let spot = try Spot(.shot)
        spot.desk.kit.prefer(TranslateBench.deepL)
        try await spot.start()
        #expect(await spot.reaches(.waiting(.confirm)))
        await spot.desk.settle()
        spot.selection.pressReturn()
        #expect(await spot.reaches(.running(.sending, partial: nil)))
        let model = try #require(spot.model)
        try spot.click("在窗口中打开")
        spot.desk.remote.last?.finish()
        #expect(await eventually { model.isDone } && spot.desk.remote.runs.count == 1 && spot.desk.remote.last?.cancels == 0)
    }
    @Test("下载语言包：点一下就换到窗口里接着下，用的是那扇窗", arguments: Place.allCases) func download(_ place: Place) async throws {
        let spot = try Spot(place)
        var stage: (any TranslationStage)?                                       // 真的引擎从头到尾握着它
        spot.desk.local.onStart = { run in
            stage = run.stage
            run.onProceed = { [unowned run] in run.send(.working(.downloading("ja"))) }
            run.send(.waiting(.pack("ja")))
        }
        try await spot.start()
        #expect(await spot.reaches(.waiting(.pack("ja"))))
        await spot.desk.settle()
        let model = try #require(spot.model)
        try spot.click("下载…")
        #expect(!spot.selection.isOpen && spot.desk.surfaces.count == 1)
        #expect(await eventually { model.phase == .running(.downloading("ja"), partial: nil) } && spot.desk.local.runs.count == 1)
        #expect((stage as? RegionStage)?.moved === spot.desk.surfaces.first)
    }
    @Test("改密钥、选一段：换到窗口里", arguments: [TranslationFailure.badKey, .refused("密钥或区域不对", .setUp), .tooLong(count: 52, limit: 50, unit: .segments)]) func moves(_ failure: TranslationFailure) async throws {
        let spot = try Spot(.shot)
        spot.desk.local.onStart = { $0.send(.failed(failure)) }
        try await spot.start()
        #expect(await spot.reaches(.failed(failure)))
        await spot.desk.settle()
        spot.selection.pressReturn()
        #expect(!spot.selection.isOpen && spot.desk.surfaces.count == 1)
        #expect(spot.bench.fakes.reveal.targets == (failure.isTooLong ? [] : [.services(purpose: "translate")]))
    }

    // MARK: 收场与开关

    enum Exit: CaseIterable { case escape, close, lost, disable }
    @Test("怎么走都不留图、选区、卡与请求", arguments: Place.allCases, Exit.allCases) func leaves(_ place: Place, _ exit: Exit) async throws {
        for isReading in [true, false] {
            let spot = try Spot(place), gate = Gate()
            if isReading { spot.script.gate = gate }
            spot.desk.kit.prefer(TranslateBench.deepL)
            let start = Task { try? await spot.start() }
            if isReading { #expect(await eventually { gate.arrivals == 1 }) } else { #expect(await spot.reaches(.waiting(.confirm))) }
            switch exit {
            case .escape: spot.selection.pressEscape(); if place == .shot { spot.selection.close() }
            case .close: spot.selection.close()
            case .lost: spot.selection.loseDisplay(); if place == .shot { spot.selection.close() }
            case .disable:
                let off = Task { try await spot.bench.runtime.disable(["translate.system", "translate.remote"]) }   // 引擎全关，公共部分跟着关
                await spot.desk.settle()
                gate.open()
                try await off.value
                if place == .shot { #expect(spot.selection.card == nil); spot.selection.close() }
            }
            gate.open()
            await start.value
            _ = await spot.task?.value
            #expect(await eventually { spot.bench.ledger.entries().isEmpty }, "\(isReading) \(spot.bench.ledger.entries())")
            #expect(spot.desk.surfaces.isEmpty && !spot.selection.isOpen && spot.desk.remote.runs.allSatisfy { $0.cancels == 1 && $0.proceeds == 0 })
        }
    }
    @Test("OCR 关着、引擎全关时两个动作都没有，「文字翻译」只看引擎；没有截图组件也能截图翻译") func availability() async throws {
        let spot = try Spot(.own), router = spot.bench.router
        func open() -> [Bool] {
            [router.availability(of: "translate.shot", kind: .empty, from: .menu), router.availability(of: "translate.image", kind: .image, from: .selectionToolbar),
             router.availability(of: "translate.text", kind: .text, from: .service)].map { $0 == nil }
        }
        #expect(open() == [true, true, true])
        try await spot.bench.runtime.disable(["ocr.text"])
        #expect(open() == [false, false, true])
        try spot.bench.runtime.enable(["ocr.text"])
        #expect(open() == [true, true, true])
        try await spot.bench.runtime.disable(["translate.system", "translate.remote"])
        #expect(open() == [false, false, false])
        #expect(router.availability(of: "translate.image", kind: .image, from: .menu) != nil)   // 只在截图工具栏里
    }
}
extension TranslationFailure {
    fileprivate var isTooLong: Bool { if case .tooLong = self { true } else { false } }
}
