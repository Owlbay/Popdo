import AppKit
import Contracts
import Look
import OCRCommon
import OCRTestSupport
@testable import OCRVision
import Testing
import ToolkitTestSupport

/// 窗口建好但从不显示，按键直接交给它。
@MainActor @Suite(.serialized) struct 校对窗口 {
    private func open(_ desk: Desk, onClose: @escaping () -> Void = {}) async throws -> ReviewController {
        let model = try await desk.review(), controller = ReviewController(model, cascade: 0, onClose: onClose)
        controller.announce = { _ in }
        controller.window.contentView?.layoutSubtreeIfNeeded()
        return controller
    }
    private func press(_ controller: ReviewController, _ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: controller.window.windowNumber, context: nil,
                                     characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat, keyCode: code)!
        if flags.contains(.command) { _ = controller.window.performKeyEquivalent(with: event) } else { controller.window.sendEvent(event) }
    }
    private func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons) }
    private func titles(_ view: NSView) -> [String] { buttons(view).filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap { $0.cell?.accessibilityLabel() } }

    @Test func 顶栏按钮随勾选写行数_没有翻译就没有那个按钮() async throws {
        let desk = Desk(), controller = try await open(desk)
        #expect(titles(controller.topBar) == ["识别服务", "缩小范围", "复制"])
        desk.handoff.offers = [FakeHandoff.translate]
        controller.model.toggle(0); controller.model.toggle(1)
        #expect(await eventually { titles(controller.topBar) == ["识别服务", "缩小范围", "翻译 2 行", "复制 2 行"] })
        controller.model.copy()
        #expect(await eventually { titles(controller.topBar).last == "已复制" })
    }
    @Test func 只用键盘_上下走_空格勾选_回车改字_再回车结束() async throws {
        let desk = Desk(), controller = try await open(desk), model = controller.model, table = controller.body.table
        #expect(controller.window.firstResponder === table && model.focused == 0)
        press(controller, 125, "\u{F701}")
        #expect(model.focused == 1)
        press(controller, 49, " ")
        #expect(model.chosen.map(\.id) == [1])
        press(controller, 48, "\t")
        #expect(model.focused == 2)
        press(controller, 36, "\r")
        let editor = try #require(controller.window.firstResponder as? NSTextView)
        #expect(table.editing?.id == 2)
        editor.insertText(" more", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(model.rows[2].text == "three more")
        press(controller, 36, "\r", .command)   // 编辑中也能复制
        #expect(await eventually { desk.clipboard.texts == ["two"] })
        press(controller, 36, "\r")
        #expect(controller.window.firstResponder === table && table.editing == nil && model.rows[2].text == "three more")
    }
    /// 表格只许选中一行，系统因此认为没有「全选」可做；这里的全选是勾选。
    @Test func 主菜单的全选在行上可用_没有行时不可用() async throws {
        let desk = Desk(), controller = try await open(desk), table = controller.body.table, item = NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        #expect(table.validateUserInterfaceItem(item))
        table.selectAll(nil)
        #expect(controller.model.isAllOn == true)
        controller.model.close()
        #expect(!table.validateUserInterfaceItem(item))
    }
    /// 识别刚完、行还没画出来时来源就改了：表格还按旧行数要格子。
    @Test func 行还没画出来图就改了_不崩() async throws {
        let source = ContentSource(), desk = Desk(), model = try await desk.open(version: source.current), controller = ReviewController(model, cascade: 0) {}
        #expect(await eventually { model.phase == .ready && controller.body.table.numberOfRows == 3 })
        source.advance()
        #expect(model.rows.isEmpty && controller.body.table.numberOfRows == 3)
        _ = controller.body.table.tableView(controller.body.table, viewFor: nil, row: 2)
        #expect(await eventually { controller.body.table.numberOfRows == 0 })
    }
    @Test func 改到一半按Esc_回到改之前() async throws {
        let controller = try await open(Desk()), model = controller.model
        press(controller, 36, "\r")
        (controller.window.firstResponder as? NSTextView)?.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(model.rows[0].text == "onex")
        press(controller, 53, "\u{1b}")
        #expect(model.rows[0].text == "one" && controller.window.firstResponder === controller.body.table)
    }
    @Test func 没有可退的了_按Esc关窗_在行上_按钮上都行_按住不放不算() async throws {
        for isOnButton in [false, true] {
            var closed = 0
            let controller = try await open(Desk()) { closed += 1 }, window = controller.window
            press(controller, 36, "\r"); try #require(controller.body.table.editing != nil)
            press(controller, 53, "\u{1b}"); #expect(closed == 0 && window.firstResponder === controller.body.table)   // 先退出改字
            if isOnButton { window.makeFirstResponder(try #require(controller.topBar.stops.first)) }
            press(controller, 53, "\u{1b}", isRepeat: true); #expect(closed == 0)
            press(controller, 53, "\u{1b}"); #expect(closed == 1)
        }
    }
    @Test func Tab走完各行到按钮_一圈回来_空格按下按钮() async throws {
        let controller = try await open(Desk()), window = controller.window, table = controller.body.table
        var names: [String] = []
        press(controller, 48, "\t"); press(controller, 48, "\t")
        for _ in 0..<12 {
            press(controller, 48, "\t")
            guard let control = window.firstResponder as? NSControl, control !== table else { break }
            names.append(control.cell?.accessibilityLabel() ?? "")
            if names.last == "全选" { press(controller, 49, " ") }
        }
        #expect(names == ["全选", "复制时", "识别服务", "缩小范围", "复制"], "\(names)")
        #expect(window.firstResponder === table && controller.model.isAllOn == true)
        #expect(await eventually { titles(controller.topBar).last == "复制 3 行" })
    }
    @Test func 全选命令勾上所有行() async throws {
        let controller = try await open(Desk())
        controller.window.firstResponder?.tryToPerform(#selector(NSResponder.selectAll(_:)), with: nil)
        #expect(controller.model.isAllOn == true)
    }
    @Test func 拿不准的行才有警告图标() async throws {
        var some = Recognition.of(["低", "没有评分"])
        some.lines[0].confidence = 0.3; some.lines[1].confidence = nil
        let controller = try await open(Desk(some)), table = controller.body.table
        let marks = (0..<2).map { index in table.view(atColumn: 0, row: index, makeIfNecessary: true)!.subviews.filter { $0.accessibilityLabel() == "可能认错" && !$0.isHidden }.count }
        #expect(marks == [1, 0])
    }
    @Test func 点原图上的框等于勾选那一行_拖出矩形就只认那一块() async throws {
        let desk = Desk(), controller = try await open(desk), model = controller.model, original = controller.body.original
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: original.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let box = try #require(original.box(of: model.rows[1]))
        original.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: box.midX, y: box.midY)))
        #expect(model.chosen.map(\.id) == [1] && model.focused == 1)
        // 没有在缩小范围时拖动不算数。
        original.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 0, y: 0))); original.mouseUp(with: mouse(.leftMouseUp, .zero))
        #expect(model.region == nil)
        model.isCropping = true
        let from = CGPoint(x: box.minX + 4, y: box.minY + 2)
        original.mouseDown(with: mouse(.leftMouseDown, from))
        original.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: from.x + 50, y: from.y + 20)))
        original.mouseUp(with: mouse(.leftMouseUp, .zero))
        #expect(model.region == CGRect(x: 10, y: 30, width: 50, height: 20) && !model.isCropping)
    }
    @Test func 缩小范围时按Esc退出_焦点在行上_按钮上_改字时都一样() async throws {
        let controller = try await open(Desk()), model = controller.model, window = controller.window, table = controller.body.table, original = controller.body.original
        let button = try #require(controller.topBar.stops.first { $0.cell?.accessibilityLabel() == "缩小范围" })
        for home in [table, button] as [NSView] {
            window.makeFirstResponder(home)
            model.isCropping = true
            press(controller, 53, "\u{1b}")
            #expect(!model.isCropping && window.firstResponder === home)
        }
        window.makeFirstResponder(table)
        press(controller, 36, "\r")
        (window.firstResponder as? NSTextView)?.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        model.isCropping = true
        press(controller, 53, "\u{1b}")
        #expect(!model.isCropping && table.editing != nil && model.rows[0].text == "onex")   // 一次只退一层
        press(controller, 53, "\u{1b}")
        #expect(table.editing == nil && model.rows[0].text == "one")
        // 拖到一半按 Esc，再接着缩小范围，松手不把先前那半截当成范围。
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: original.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let box = try #require(original.box(of: model.rows[1]))
        model.isCropping = true
        original.mouseDown(with: mouse(.leftMouseDown, box.origin))
        original.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: box.maxX, y: box.maxY)))
        press(controller, 53, "\u{1b}")
        controller.body.update()
        model.isCropping = true
        original.mouseUp(with: mouse(.leftMouseUp, .zero))
        #expect(model.region == nil && model.isCropping)
    }
    @Test func 纯文本结果里_Tab去按钮_不进文字_一圈回来() async throws {
        let cloud = FakeOcrEngine.external("视觉模型", .success(.of(["plain"], confidence: nil, order: .unknown, hasFrames: false))), desk = Desk(source: FakeEngineSource([cloud]))
        let model = try await desk.review()
        model.choose(cloud.info.id)
        model.act(.send)
        #expect(await eventually { model.phase == .ready })
        let controller = ReviewController(model, cascade: 0) {}, window = controller.window
        controller.announce = { _ in }
        let text = try #require(window.firstResponder as? NSTextView)
        var names: [String] = []
        for _ in 0..<8 {
            press(controller, 48, "\t")
            guard let control = window.firstResponder as? NSControl else { break }
            names.append(control.cell?.accessibilityLabel() ?? "")
        }
        #expect(names == ["复制时", "识别服务", "缩小范围", "复制"], "\(names)")
        #expect(window.firstResponder === text && model.plainText == "plain")
        press(controller, 48, "\u{19}", .shift)
        #expect((window.firstResponder as? NSControl)?.cell?.accessibilityLabel() == "复制" && model.plainText == "plain")
    }
    /// 外接服务的纯文本结果，已经认完。
    private func plain(_ words: String, _ cloud: FakeOcrEngine, version: ContentVersion?) async throws -> (Desk, ReviewController, NSTextView) {
        cloud.result = .success(.of([words], confidence: nil, order: .unknown, hasFrames: false))
        let desk = Desk(source: FakeEngineSource([cloud], preferred: cloud.info.id)), model = try await desk.open(version: version), controller = ReviewController(model, cascade: 0) {}
        controller.announce = { _ in }
        model.act(.send)
        #expect(await eventually { model.phase == .ready && controller.window.firstResponder is NSTextView })
        return (desk, controller, try #require(controller.window.firstResponder as? NSTextView))
    }
    /// 全删、改几个字两种都试：全删时前后都是空的，只看文字发现不了。
    @Test(arguments: [("", NSRange(location: 0, length: 20)), ("XX", NSRange(location: 8, length: 5))]) func 纯文本改过字_图又改了_撤销不出旧字(_ typed: String, _ range: NSRange) async throws {
        let cloud = FakeOcrEngine.external(), source = ContentSource(), (desk, controller, text) = try await plain("account 12345 secret", cloud, version: source.current), model = controller.model
        let undo = try #require(controller.window.undoManager)
        text.insertText(typed, replacementRange: range)
        #expect(undo.canUndo && !model.plainText.contains("12345"))
        source.advance()
        #expect(await eventually { text.isHiddenOrHasHiddenAncestor })
        #expect(!undo.canUndo && !undo.canRedo && text.string.isEmpty)
        undo.undo()
        #expect(text.string.isEmpty && model.rows.isEmpty && model.phase == .changed)
        // 同一个来源交来新图，进同一扇窗口。
        cloud.result = .success(.of(["new"], confidence: nil, order: .unknown, hasFrames: false))
        try await desk.open(version: source.current)
        #expect(desk.model === model)
        model.act(.send)
        #expect(await eventually { model.phase == .ready && text.string == "new" })
        undo.undo()
        #expect(text.string == "new" && model.plainText == "new" && !text.isHiddenOrHasHiddenAncestor)
        // 新字照样能撤销。
        text.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        #expect(model.plainText == "xnew" && undo.canUndo)
        undo.undo()
        #expect(text.string == "new" && model.plainText == "new")
    }
    /// 撤销只改文字框，不会自己告诉模型；没跟上的话，复制出去的还是撤销之前的字。
    @Test func 改字后撤销与重做_复制的就是看到的字() async throws {
        let (_, whole, text) = try await plain("one", .external(), version: nil), lines = try await open(Desk())
        press(lines, 36, "\r")
        for (controller, editor) in [(whole, text), (lines, try #require(lines.window.firstResponder as? NSTextView))] {
            let model = controller.model, undo = try #require(editor.undoManager)
            editor.insertText("x", replacementRange: NSRange(location: 3, length: 0))
            #expect(editor.string == "onex" && model.rows[0].text == "onex")
            undo.undo()
            #expect(editor.string == "one" && model.rows[0].text == "one")
            undo.redo()
            #expect(editor.string == "onex" && model.rows[0].text == "onex")
        }
    }
    @Test func 纯文本改过字_换成系统或缩小范围_撤销不动新结果() async throws {
        for isNarrowing in [true, false] {
            let cloud = FakeOcrEngine.external(), (_, controller, text) = try await plain("account 12345", cloud, version: nil), model = controller.model, undo = try #require(controller.window.undoManager)
            text.insertText("XX", replacementRange: NSRange(location: 8, length: 5))
            #expect(undo.canUndo)
            if isNarrowing { model.crop(to: CGRect(x: 10, y: 10, width: 50, height: 40)); model.act(.send) } else { model.choose(.system) }
            // 界面比模型晚一拍，等文字也跟上。
            #expect(await eventually { model.phase == .ready && !undo.canUndo && text.string == (isNarrowing ? model.plainText : "") })
            let words = model.plainText
            undo.undo()
            #expect(model.plainText == words && text.string == (isNarrowing ? words : ""))
        }
    }
    @Test func 首选服务用不了时_服务选择空着_不写成系统() async throws {
        let desk = Desk(source: FakeEngineSource([], preferred: OcrEngineID("ext.gone"))), controller = ReviewController(try await desk.open(), cascade: 0) {}
        controller.announce = { _ in }
        let engine = try #require(controller.topBar.stops.first { $0 is NSPopUpButton } as? NSPopUpButton)
        #expect(engine.indexOfSelectedItem == -1 && engine.titleOfSelectedItem == nil && engine.itemTitles.first == "系统")
        controller.model.choose(.system)
        #expect(await eventually { engine.titleOfSelectedItem == "系统" })
    }
    @Test func 旁白_窗口显示出来才算念过_同一个状态只念一次() async throws {
        let cloud = FakeOcrEngine.external(), desk = Desk(source: FakeEngineSource([cloud], preferred: cloud.info.id)), controller = ReviewController(try await desk.open(), cascade: 0) {}
        var said: [String] = [], isShown = false
        controller.isSeen = { isShown }; controller.announce = { said.append($0) }
        controller.speak()
        #expect(controller.model.phase == .unsent && said.isEmpty)
        isShown = true
        controller.speak(); controller.speak()
        #expect(said == ["还没发送"])
    }
    @Test func 没有图时只有文字这一栏() async throws {
        let desk = Desk()
        try await desk.review()
        _ = try await desk.stand!.perform(Invocation(action: OcrID.review, source: .resultPanel, input: .lines([TextLine("别人的")])))
        let controller = ReviewController(desk.model, cascade: 0) {}
        #expect(titles(controller.topBar) == ["复制"] && controller.body.original.enclosingScrollView?.isHidden == true)
    }
    @Test func 首选外接时_交来的现成结果仍按系统逐行显示_再选外接才等发送() async throws {
        let cloud = FakeOcrEngine.external(), desk = Desk(source: FakeEngineSource([cloud], preferred: cloud.info.id))
        try await desk.open()   // 装上组件
        try desk.stand!.real.openReview(try desk.image(), origin: .screenshot, result: .of(["Perrnission", "retry"], confidence: 0.3))
        let picked = desk.model
        _ = try await desk.stand!.perform(Invocation(action: OcrID.review, source: .resultPanel, input: .lines([TextLine("Perrnission", confidence: 0.3), TextLine("retry", confidence: 0.3)])))
        let given = desk.model
        #expect(picked !== given && picked.hasPicture && !given.hasPicture)
        for model in [picked, given] {
            let controller = ReviewController(model, cascade: 0) {}
            controller.announce = { _ in }
            #expect(model.engine.info.id == .system && model.phase == .ready && model.rows.count == 2 && model.rows.allSatisfy(\.isDoubtful))
            func table(_ view: NSView) -> NSTableView? { view as? NSTableView ?? view.subviews.lazy.compactMap(table).first }
            #expect(table(controller.body)?.isHiddenOrHasHiddenAncestor == false)
            model.toggle(0)
            controller.topBar.update()
            #expect(titles(controller.topBar).contains("复制 1 行"))
        }
        let controller = ReviewController(picked, cascade: 0) {}, menu = try #require(controller.topBar.stops.first { $0 is NSPopUpButton } as? NSPopUpButton)
        controller.announce = { _ in }
        #expect(menu.titleOfSelectedItem == "系统")
        picked.choose(cloud.info.id)
        #expect(picked.phase == .unsent && picked.rows.isEmpty && picked.engine.info.id == cloud.info.id)
        #expect(cloud.calls.isEmpty && desk.engine.calls.isEmpty)
    }
    @Test func 用不了的服务在菜单里写明原因_选不了() async throws {
        let bad = FakeOcrEngine(.init(id: OcrEngineID("ext.bad"), title: "旧模型", symbol: "cube", isOnDevice: false, needsConfirmation: true, givesLines: false, problem: "密钥无效"))
        let source = FakeEngineSource([FakeOcrEngine.external(), bad]), controller = try await open(Desk(source: source)), model = controller.model
        func items(_ view: NSView) -> [NSMenuItem] { (view as? NSPopUpButton)?.itemArray ?? view.subviews.flatMap(items) }
        #expect(items(controller.topBar).filter { !$0.isSeparatorItem }.map(\.title) == ["系统", "视觉模型", "旧模型", "服务设置…"])
        #expect(items(controller.topBar).filter { !$0.isSeparatorItem }.map(\.isEnabled) == [true, true, false, true] && items(controller.topBar)[2].badge?.stringValue == "密钥无效")
        model.choose(bad.info.id)
        #expect(model.engine.info.id == .system && model.phase == .ready)
        // 设置里修好之后，开着的窗口当场跟上。
        source.engines = [FakeOcrEngine.external()]
        #expect(await eventually { items(controller.topBar).filter { !$0.isSeparatorItem }.count == 3 })
    }
    /// 公共状态条显示着换了话会自己念，窗口也念一遍就重了：换话时换一条新的，只有进度就地走。
    @Test func 右栏的状态用公共状态条_进度占满宽度且就地走_换了话就换一条() async throws {
        func inside(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(inside) }
        var asked: [ReviewStrip.Act] = []
        let strip = InsetStripView { asked.append($0) }, stage = Offscreen.host(strip, width: 404, height: 48)
        var line: StatusStrip? { strip.subviews.first as? StatusStrip }
        strip.show(.init(lead: .progress(1.0 / 8), text: "1 / 8", acts: [.cancel]))
        stage.layOut(width: 404, height: 48)
        let first = try #require(line), gauge = try #require(inside(first).lazy.compactMap { $0 as? NSProgressIndicator }.first)
        #expect(first.frame.size == CGSize(width: 404, height: 48) && gauge.frame.width > 250 && first.intrinsicContentSize.height == 48)
        strip.show(.init(lead: .progress(3.0 / 8), text: "3 / 8", acts: [.cancel]))
        #expect(line === first && gauge.doubleValue == 3.0 / 8 && first.content.text == "3 / 8" && gauge.superview === first)
        strip.show(.init(lead: .failure, text: "识别失败", acts: [.retry, .dismiss]))
        let second = try #require(line)
        #expect(second !== first && strip.subviews.count == 1 && titles(strip) == ["重试", "关闭"] && stage.labels.contains("识别失败"))
        buttons(strip).forEach { $0.performClick(nil) }
        #expect(asked == [.retry, .dismiss])
    }
    /// 公共状态条的按钮不能又有图标又有字，这一种仍是自己画的。
    @Test func 外接识别中的停止带图标_一条之内换来换去不留旧的() async throws {
        var asked: [ReviewStrip.Act] = []
        let strip = InsetStripView { asked.append($0) }, stage = Offscreen.host(strip, width: 404, height: 48)
        strip.show(.init(lead: .none, text: "还没发送", acts: [.send]))
        #expect(strip.subviews.first is StatusStrip && titles(strip) == ["发送…"])
        strip.show(.init(lead: .busy, text: "视觉模型", acts: [.stop]))
        stage.layOut(width: 404, height: 48)
        let stop = try #require(buttons(strip).first)
        #expect(strip.subviews.count == 1 && strip.subviews.first is ReviewStripView && titles(strip) == ["停止"] && stop.image != nil && stop.frame.height == 28)
        stop.performClick(nil)
        strip.show(.init(lead: .warning, text: "图片改过了"))
        #expect(asked == [.stop] && strip.subviews.count == 1 && strip.subviews.first is StatusStrip && titles(strip).isEmpty)
    }
    @Test func 各种状态右栏只出该有的() async throws {
        let empty = try await open(Desk(.of([])))
        #expect(titles(empty.body).isEmpty && !empty.topBar.stops.isEmpty)
        let stopped = Desk(), gate = Gate()
        stopped.engine.gate = gate
        let model = try await stopped.open(), controller = ReviewController(model, cascade: 0) {}
        #expect(titles(controller.body) == ["取消"])
        model.stop()
        #expect(await eventually { titles(controller.body) == ["识别"] })
        gate.open()
    }
}

@MainActor @Suite struct 识字设置 {
    @Test func 改复制时_写进偏好_重新打开还在() async throws {
        let bench = Bench(plugin: "ocr", OcrStandIn.self), context = bench.settingsContext(for: "ocr.text")
        let screen = Offscreen.host(OcrSettings(context), width: 588)
        #expect(screen.elements.contains { $0.value as? String == "保留换行" || $0.label == "保留换行" })
        // 菜单要弹出来才点得到，这里直接走它背后那一步。
        OcrSettings(context).choose(.mergeParagraphs)
        #expect(OcrPreferences.load(from: context.preferences).copyStyle == .mergeParagraphs)
        let again = Offscreen.host(OcrSettings(bench.settingsContext(for: "ocr.text")), width: 588)
        #expect(again.elements.contains { $0.value as? String == "合并段落" || $0.label == "合并段落" })
        #expect(bench.instance(OcrStandIn.self) == nil)   // 看设置不创建实例
        #expect(screen.find("ocr.services") == nil)   // 没有外接 OCR 就没有「服务」一行
    }
    @Test func 服务一行写首选的名字_点了去服务页() throws {
        let cloud = FakeOcrEngine.external(), source = FakeEngineSource([cloud]), bench = Bench(plugin: "ocr", OcrStandIn.self)
        bench.capabilities.register(.ocrEngines) { _ in source }
        let context = bench.settingsContext(for: "ocr.text"), screen = Offscreen.host(OcrSettings(context), width: 588), row = try #require(screen.find("ocr.services"))
        #expect(screen.elements.contains { $0.label?.contains("服务") == true && $0.label?.contains("系统") == true })
        row.press()
        #expect(bench.fakes.reveal.targets == [.services(purpose: "ocr")])
        #expect(OcrSettings.service(source) == "系统")
        source.preferred = cloud.info.id
        #expect(OcrSettings.service(source) == "视觉模型")
        source.engines = []
        #expect(OcrSettings.service(source) == "用不了")
    }
}
