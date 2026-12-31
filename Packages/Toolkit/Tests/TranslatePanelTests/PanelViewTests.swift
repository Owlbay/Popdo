import AppKit
import Contracts
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 界面、焦点与按键分发是真的，窗口从不显示。
@MainActor private final class Screen {
    let desk: Desk, model: PanelModel, controller: PanelController
    var view: PanelView { controller.view }
    var panel: PanelWindow { controller.panel }

    init(_ desk: Desk, _ model: PanelModel, _ size: CGSize = PanelLayout.standard, onClose: @escaping () -> Void = {}) {
        _ = NSApplication.shared
        self.desk = desk; self.model = model
        controller = PanelController(model, size: size, events: PanelEvents(onFront: {}, onResize: { _ in }, onClose: onClose))
        model.stage = controller
        view.focusSource()
        layOut()
    }
    func layOut() { view.layoutSubtreeIfNeeded() }
    func controls(_ view: NSView? = nil) -> [NSControl] {
        let view = view ?? self.view
        if view.isHidden { return [] }
        return ((view as? NSControl).map { [$0] } ?? []) + view.subviews.flatMap { controls($0) }
    }
    func button(_ name: String) -> NSButton? { controls().lazy.compactMap { $0 as? NSButton }.first { $0.cell?.accessibilityLabel() == name } }
    func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: self.view) }
    var words: [String] { controls().compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty } }
    func press(_ code: UInt16, _ text: String, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: isRepeat, keyCode: code)!
        if modifiers.contains(.command) { _ = panel.performKeyEquivalent(with: event) } else { panel.sendEvent(event) }
    }
    var focus: String {
        if panel.firstResponder === view.source.text { return "原文" }
        return (panel.firstResponder as? NSControl)?.cell?.accessibilityLabel() ?? "窗口"
    }
}

@MainActor @Suite struct PanelViewTests {
    @Test("宽窗左右并排、语言在顶栏；窄窗上下排、语言另起一行") func arrangement() async throws {
        let desk = Desk(), model = await desk.done()
        let wide = Screen(desk, model), from = try #require(wide.button("源语言"))
        #expect(wide.frame(from).maxY < PanelBar.height)
        #expect(wide.view.source.frame.minY == PanelBar.height && wide.view.target.frame.minY == PanelBar.height)
        #expect(wide.view.source.frame.maxX + 1 == wide.view.target.frame.minX)
        // 与右边两个按钮在同一条中线上。
        #expect(wide.frame(from).midY == wide.frame(try #require(wide.button("这次用的翻译服务"))).midY)
        wide.panel.setContentSize(CGSize(width: 400, height: 420))
        wide.layOut()
        #expect(wide.frame(from).minY > PanelBar.height)
        #expect(wide.view.source.frame.minX == 0 && wide.view.source.frame.maxY + 1 == wide.view.target.frame.minY)
        for button in wide.controls() { #expect(wide.view.bounds.contains(wide.frame(button))) }
    }
    @Test("并排时能拖回默认高度，变窄才要更高") func minimumSize() async throws {
        let desk = Desk(), screen = Screen(desk, desk.open()), panel = screen.panel, least = panel.contentMinSize
        #expect(least.width <= PanelLayout.standard.width && least.height <= PanelLayout.standard.height)
        func resized(_ width: CGFloat, _ height: CGFloat) -> CGSize {
            let frame = panel.frameRect(forContentRect: CGRect(x: 0, y: 0, width: width, height: height)).size
            return panel.contentRect(forFrameRect: CGRect(origin: .zero, size: screen.controller.windowWillResize(panel, to: frame))).size
        }
        #expect(resized(900, 100) == CGSize(width: 900, height: 300) && resized(500, 100) == CGSize(width: 500, height: 360))
    }
    @Test("名字再长，最窄时顶栏也不互相压住") func longNames() async throws {
        let desk = Desk()
        var long = TranslateBench.deepL
        long.title = "公司内部网关上的翻译模型（测试环境）"
        desk.remote.routes = [long]
        desk.kit.prefer(long)
        let model = desk.open(.lines([TextLine("a"), TextLine("b")])), screen = Screen(desk, model, CGSize(width: 360, height: 360))
        #expect(await eventually { screen.button("复制") != nil })
        screen.layOut()
        let row = screen.view.bar.subviews.filter { !$0.isHidden }.map(\.frame).sorted { $0.minX < $1.minX }
        for (left, right) in zip(row, row.dropFirst()) { #expect(left.maxX <= right.minX) }
    }
    /// 界面语言一个进程只定一次，所以另起一个英文的。
    @Test("英文的字长：各种宽度下顶栏与语言都不出界、不相叠，收短的看得到全文") func english() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            #expect(Languages.name("zh-Hans") == "Chinese, Simplified")   // 确实是英文界面
            try await PanelViewTests.fitsEnglish()
        }
    }
    private static func fitsEnglish() async throws {
        let desk = Desk(), model = await desk.done(.lines(Array(repeating: TextLine("a"), count: 1234))), screen = Screen(desk, model)
        desk.kit.handoff.offers = [FakeResultHandoff.pin]
        for width in stride(from: 360, through: 1000, by: 20) {
            screen.panel.setContentSize(CGSize(width: CGFloat(width), height: 420))
            screen.layOut()
            let buttons = screen.controls().filter { $0 is NSButton || $0 === screen.view.bar.subviews[1] }, frames = buttons.map(screen.frame)
            #expect(frames.allSatisfy(screen.view.bounds.contains), "\(width)")
            for (index, one) in frames.enumerated() { #expect(!frames.dropFirst(index + 1).contains(where: one.intersects), "\(width)") }
            for case let button as PanelButton in buttons where button.frame.width < button.intrinsicContentSize.width { #expect(button.toolTip == button.face.title, "\(width)") }
        }
        // 最窄时语言那一行左右各留 12，最常见的一对不收短；服务名写得全，行数让出来。
        screen.panel.setContentSize(CGSize(width: 360, height: 420))
        screen.layOut()
        let row = try ["Source Language", "Target Language"].map { try #require(screen.button($0) as? PanelButton, "\(screen.controls().compactMap { $0.cell?.accessibilityLabel() })") }
        #expect(screen.frame(row[0]).minX >= 12 && screen.frame(row[1]).maxX <= 348, "\(row.map(screen.frame))")
        for button in row { #expect(button.frame.width >= button.leastWidth, "\(button.face.title)") }
        let route = try #require(screen.button("Service for This Translation") as? PanelButton)
        #expect(route.frame.width >= route.leastWidth && screen.words.contains("1,234 lines") == false, "\(route.frame) \(route.leastWidth) \(screen.words)")
        // 默认大小下一样都不用收短，语言选择就在顶栏里。
        screen.panel.setContentSize(PanelLayout.standard)
        screen.layOut()
        let count = try #require(screen.controls().first { ($0 as? NSTextField)?.stringValue == "1,234 lines" })
        #expect(count.toolTip == nil && count.frame.width >= count.cell!.cellSize.width)
        #expect(screen.controls().allSatisfy { !($0 is PanelButton) || $0.frame.width == $0.intrinsicContentSize.width } && screen.view.languages.isInBar)
    }
    @Test("从宽拖窄：语言选择离开顶栏后，不再给它留地方，与直接开成那么窄的一样") func narrowing() async throws {
        try await PanelViewTests.narrows()
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            #expect(Languages.name("zh-Hans") == "Chinese, Simplified")
            try await PanelViewTests.narrows()
        }
    }
    private static func narrows() async throws {
        let desk = Desk(), screen = Screen(desk, await desk.done())
        for width in [500, 360] as [CGFloat] {
            let size = CGSize(width: width, height: 420), other = Desk(), fresh = Screen(other, await other.done(), size)
            screen.panel.setContentSize(PanelLayout.standard)
            screen.layOut()
            #expect(screen.view.languages.isInBar)
            screen.panel.setContentSize(size)
            screen.layOut()
            #expect(!screen.view.languages.isInBar && screen.view.bar.subviews.map(\.frame) == fresh.view.bar.subviews.map(\.frame), "\(width)")
            if width == 500 { #expect(screen.controls().allSatisfy { !($0 is PanelButton) || $0.frame.width == $0.intrinsicContentSize.width }) }
        }
    }
    @Test("打字改的是原文，译文随即过期并划掉") func typing() async throws {
        let desk = Desk(), model = await desk.done(.text("one")), screen = Screen(desk, model)
        screen.view.source.text.insertText("!", replacementRange: NSRange(location: 3, length: 0))
        #expect(model.text == "one!" && model.phase == .stale("译one"))
        #expect(await eventually { screen.words.contains("原文已改") })
        #expect(screen.view.target.text.textStorage?.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) as? Int == 1)
    }
    @Test("选中一段就只送那一段") func selecting() async throws {
        let desk = Desk(), model = await desk.done(.text("one\ntwo")), screen = Screen(desk, model)
        screen.view.source.text.setSelectedRange(NSRange(location: 4, length: 3))
        #expect(model.selection == "two")
        screen.view.source.text.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(model.selection == nil)
    }
    @Test("对调后原文框换成译文，可以撤销") func swapping() async throws {
        let desk = Desk(), model = await desk.done(.text("one")), screen = Screen(desk, model)
        #expect(await eventually { screen.button("对调")?.isEnabled == true })
        screen.button("对调")?.performClick(nil)
        #expect(await eventually { screen.view.source.text.string == "译one" })
        screen.view.source.text.undoManager?.undo()
        #expect(await eventually { model.text == "one" })
    }
    @Test("图改过之后原文框当场清空，⌘Z、没上屏的字都找不回来；界面写「图片改过了」", arguments: [false, true]) func outdated(_ isComposing: Bool) async throws {
        let desk = Desk(), image = ContentSource(), model = await desk.done(.lines([TextLine("one")]), following: image.current), screen = Screen(desk, model), text = screen.view.source.text
        text.insertText("!", replacementRange: NSRange(location: 3, length: 0))
        if isComposing { text.setMarkedText("mima", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: 4, length: 0)) }
        image.advance()
        #expect(text.string.isEmpty && !text.hasMarkedText() && model.text.isEmpty && model.phase == .outdated)
        text.undoManager?.undo()
        #expect(text.string.isEmpty && model.text.isEmpty)
        #expect(await eventually { screen.words.contains("图片改过了") })
        #expect(screen.view.target.text.string.isEmpty && screen.button("翻译")?.isEnabled == false && screen.button("钉住译文") == nil)
        text.insertText("two", replacementRange: NSRange(location: 0, length: 0))
        #expect(model.text == "two" && model.phase == .idle && model.canUseMain)
    }
    @Test("⌘⏎ 开始翻译，不往原文里加换行") func commandReturn() async throws {
        let desk = Desk(), model = desk.open(), screen = Screen(desk, model)
        model.edit("one")
        screen.press(36, "\r", .command)
        #expect(await eventually { model.shown == "译one" })
        #expect(model.text == "one")
    }
    @Test("只用键盘：Tab 走遍各按钮，空格执行，Esc 回原文") func keyboard() async throws {
        let desk = Desk(), model = await desk.done(), screen = Screen(desk, model)
        #expect(await eventually { screen.button("复制") != nil && screen.button("钉住译文") != nil && screen.button("对调")?.isEnabled == true })
        screen.layOut()
        var passed: [String] = []
        repeat { screen.press(48, "\t"); passed.append(screen.focus) } while passed.last != "原文" && passed.count < 20
        #expect(passed == ["源语言", "对调", "目标语言", "这次用的翻译服务", "钉住译文", "复制", "原文"])
        screen.press(48, "\t", .shift)
        #expect(screen.focus == "复制")
        screen.press(49, " ")
        #expect(await eventually { desk.kit.clipboard.texts == ["译a"] })
        screen.press(53, "\u{1b}")
        #expect(screen.focus == "原文" && model.text == "a")
    }
    @Test("Esc 关窗：在按钮上先回原文，组词时归输入法，按住不放不算") func escape() async throws {
        var closed = 0
        let desk = Desk(), model = await desk.done(), screen = Screen(desk, model) { closed += 1 }, text = screen.view.source.text
        screen.press(48, "\t"); try #require(screen.focus != "原文")
        screen.press(53, "\u{1b}"); #expect(screen.focus == "原文" && closed == 0)
        screen.press(53, "\u{1b}", isRepeat: true); #expect(closed == 0)
        text.setMarkedText("ding", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        screen.press(53, "\u{1b}"); #expect(closed == 0)
        text.unmarkText()
        screen.press(53, "\u{1b}"); #expect(closed == 1 && screen.controller.window == nil)
    }
    @Test("失败时译文一侧写原因和出路，按钮能点") func failure() async throws {
        let desk = Desk(), (model, run) = try await desk.sending(), screen = Screen(desk, model)
        run.send(.failed(.badKey))
        #expect(await eventually { screen.words.contains("DeepL 不接受这个密钥") })
        #expect(screen.button("复制")?.isEnabled == false && screen.button("钉住译文") == nil)
        screen.button("改密钥…")?.performClick(nil)
        #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "translate")])
    }
    @Test("说清原因的错误原样写出，按钮照它带的给") func refused() async throws {
        for (remedy, title) in [(TranslationFailure.Remedy.setUp, "服务设置…"), (.changeService, "换服务")] {
            let desk = Desk(), (model, run) = try await desk.sending(), screen = Screen(desk, model)
            run.send(.failed(.refused("密钥或区域不对", remedy)))
            #expect(await eventually { screen.words.contains("密钥或区域不对") && screen.button(title) != nil })
            #expect(["服务设置…", "换服务"].filter { screen.button($0) != nil } == [title])
        }
    }

    // MARK: 出处

    private func credited(_ credit: VendorCredit = Credits.niu, _ text: String = "one", _ size: CGSize = PanelLayout.standard) async throws -> (Screen, CreditButton) {
        let desk = Desk()
        desk.local.routes = [Credits.route(credit)]
        let screen = Screen(desk, await desk.done(.text(text)), size)
        #expect(await eventually { screen.button(credit.text) != nil })
        screen.layOut()
        return (screen, try #require(screen.button(credit.text) as? CreditButton))
    }
    @Test("出处紧跟译文，左边对齐，高 16；原文改了，「原文已改」排在它下面") func creditUnderText() async throws {
        let (screen, credit) = try await credited(), text = screen.view.target.text
        #expect(credit.frame.height == 16 && screen.frame(credit).minY == screen.frame(text).maxY + 10 && screen.frame(credit).minX == screen.frame(text).minX)
        #expect(credit.focusRingMaskBounds == credit.bounds && screen.view.stops.contains(credit))
        screen.model.edit("two")
        #expect(await eventually { screen.button("翻译") != nil && screen.words.contains("原文已改") })
        screen.layOut()
        let notice = try #require(screen.controls(screen.view.target).first { ($0 as? NSButton)?.cell?.accessibilityLabel() == "翻译" })
        #expect(!credit.isHidden && screen.frame(notice).minY >= screen.frame(credit).maxY + 10)
        screen.model.edit("")
        #expect(await eventually { credit.isHidden })
    }
    @Test("译文很长时出处停在底边，不跟着滚，也不压住译文", arguments: [PanelLayout.standard, CGSize(width: 360, height: 360)]) func creditStays(_ size: CGSize) async throws {
        let (screen, credit) = try await credited(Credits.google, (0..<60).map { "line \($0)" }.joined(separator: "\n"), size)
        let pane = screen.view.target, scroll = try #require(screen.view.target.text.enclosingScrollView), place = screen.frame(credit), inset = pane.size.inset.height
        #expect(place.maxY == screen.frame(pane).maxY - inset && screen.frame(scroll).maxY == place.minY - 10 && scroll.frame.minY == 0)
        let page = try #require(scroll.documentView)
        #expect(page.frame.height > scroll.frame.height)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: page.frame.height - scroll.frame.height))
        screen.layOut()
        #expect(screen.frame(credit) == place && screen.frame(pane.text).maxY <= screen.frame(scroll).maxY)   // 滚到头，最后一行完整露出
        // 短译文又回到紧跟着的位置。
        screen.model.edit("short"); screen.model.translate()
        #expect(await eventually { screen.model.shown == "译short" && pane.text.string == "译short" })
        screen.layOut()
        #expect(screen.frame(credit).minY == screen.frame(pane.text).maxY + 10 && scroll.frame == pane.bounds)
    }
    @Test("没有出处时与原来一样，不留空位") func noCredit() async throws {
        let desk = Desk(), screen = Screen(desk, await desk.done(.text("one")))
        await desk.settle()
        screen.layOut()
        let credit = try #require(screen.view.target.subviews.compactMap { $0 as? CreditButton }.first)
        #expect(credit.isHidden && screen.view.target.text.enclosingScrollView?.frame == screen.view.target.bounds && !screen.view.stops.contains(credit))
    }
    @Test("点出处才打开网页，用键盘也行；谷歌的没有「钉住」") func creditOpens() async throws {
        let (screen, credit) = try await credited(Credits.google)
        var opened: [URL] = []
        screen.model.openLink = { opened.append($0) }
        #expect(screen.button("钉住译文") == nil && opened.isEmpty)
        credit.performClick(nil)
        #expect(opened == [Credits.google.link])
        screen.press(48, "\t")
        #expect(screen.focus == Credits.google.text)
        screen.press(49, " ")
        #expect(opened.count == 2)
    }
    @Test("有图时高 16、按原比例，悬停与旁白说得出是什么；读不到就写字，没有链接就点不动") func creditPicture() throws {
        let name = "test-credit-\(UUID())", picture = NSImage(size: CGSize(width: 244, height: 32), flipped: false) { NSColor.systemRed.setFill(); $0.fill(); return true }
        #expect(picture.setName(name))
        defer { picture.setName(nil) }
        let button = CreditButton {}
        #expect(button.isHidden)
        button.credit = VendorCredit(text: "由 Google 翻译提供支持", image: name, link: URL(string: "https://a.example.invalid"))
        #expect(!button.isHidden && button.isEnabled && button.intrinsicContentSize == CGSize(width: 122, height: 16))
        #expect(button.toolTip == "由 Google 翻译提供支持" && button.cell?.accessibilityLabel() == "由 Google 翻译提供支持")
        let drawn = Offscreen.image(of: Offscreen.host(button, width: 122, height: 16).view)
        #expect(Array(TestImage.pixel(drawn, drawn.width / 2, drawn.height / 2).prefix(3)) != Array(TestImage.pixel(Offscreen.image(of: Offscreen.host(NSView(), width: 122, height: 16).view), 122, 16).prefix(3)))
        button.credit = VendorCredit(text: "由 Google 翻译提供支持", image: "没有这张图")
        #expect(button.toolTip == nil && !button.isEnabled && button.intrinsicContentSize.height == 16 && button.intrinsicContentSize.width > 100 && button.intrinsicContentSize.width != 122)
        button.credit = nil
        #expect(button.isHidden)
    }

    @Test("没带上选中的文字：原文框下写一行，两个按钮点得到、Tab 走得到，撤走后原文框占满", arguments: [PanelLayout.standard, CGSize(width: 360, height: 360)]) func accessHint(_ size: CGSize) async throws {
        let desk = Desk(), model = desk.open(), screen = Screen(desk, model, size), pane = screen.view.source
        func names() -> [String] { screen.controls(pane).compactMap { ($0 as? PanelButton)?.face.title } }
        let scroll = try #require(pane.text.enclosingScrollView)
        #expect(names().isEmpty && scroll.frame == pane.bounds)
        var presses: [String] = []
        model.requestAccess = { presses.append("开启") }
        model.hideAccessHint = { presses.append("不再提示"); model.lacksAccess = false }
        model.lacksAccess = true
        #expect(await eventually { names() == ["开启…", "不再提示"] })
        screen.layOut()
        #expect(screen.words.contains("要带上选中的文字，需要「\(Permission.accessibility.shortName)」权限"))
        let hint = try #require(pane.subviews.compactMap { $0 as? NoticeView }.first)
        #expect(!hint.frame.intersects(scroll.frame) && pane.bounds.contains(hint.frame) && scroll.frame.minY == hint.frame.maxY && scroll.frame.height >= 40, "\(hint.frame) \(scroll.frame)")
        screen.press(48, "\t")
        #expect(screen.focus == "开启…")
        screen.press(49, " ")
        screen.press(48, "\t")
        #expect(screen.focus == "不再提示")
        screen.press(36, "\r")
        #expect(presses == ["开启", "不再提示"])
        #expect(await eventually { names().isEmpty })
        screen.layOut()
        #expect(scroll.frame == pane.bounds)
    }

    @Test("关窗只收一次，引擎借来的视图也撤走") func closing() async throws {
        let desk = Desk(), model = await desk.done()
        var closes = 0
        let screen = Screen(desk, model) { closes += 1 }
        let guest = NSView(), remove = screen.controller.mount(guest)
        #expect(guest.window === screen.panel && screen.controller.window != nil)
        remove()
        #expect(guest.superview == nil)
        screen.controller.close(); screen.controller.close()
        #expect(closes == 1 && screen.controller.window == nil)
    }
}

@MainActor @Suite struct PanelMenuTests {
    /// 右边带一小段的，标题里制表符后面是那一段。
    private func name(_ item: NSMenuItem) -> String { String(item.title.prefix { $0 != "\t" }) }
    @Test("源语言菜单先是「自动检测」，需要下载的念得出来；目标语言没有自动") func languages() throws {
        _ = NSApplication.shared
        var picked: [LanguageID?] = []
        let options = [LanguageOption(id: "ja", needsDownload: true), LanguageOption(id: "en")]
        let menu = PanelMenus.languages(options, selected: nil, hasAuto: true) { picked.append($0) }
        #expect(menu.items.first?.title == "自动检测" && menu.items.first?.state == .on && menu.items[1].isSeparatorItem)
        #expect(Set(menu.items.dropFirst(2).map(name)) == ["日语", "英语"])
        let japanese = try #require(menu.items.first { name($0) == "日语" })
        #expect(japanese.accessibilityLabel() == "日语，需要下载语言包" && japanese.attributedTitle != nil)
        menu.performActionForItem(at: menu.index(of: japanese)); menu.performActionForItem(at: 0)
        #expect(picked == ["ja", nil])
        let target = PanelMenus.languages(options, selected: "en", hasAuto: false) { _ in }
        #expect(target.items.count == 2 && target.items.filter { $0.state == .on }.map(\.title) == ["英语"])
    }
    @Test("路线菜单写明「仅这次」，用不了的灰显并写原因，末项去服务设置") func routes() async throws {
        let desk = Desk()
        var broken = TranslateBench.youdao
        broken.state = .issue("密钥无效")
        desk.remote.routes = [TranslateBench.deepL, broken]
        let model = await desk.done(), menu = PanelMenus.routes(model)
        #expect(menu.items.map(name) == ["仅这次", "系统翻译", "DeepL", "有道", "", "服务设置…"])
        #expect(menu.items.map(\.state) == [.off, .on, .off, .off, .off, .off])
        #expect(!menu.items[3].isEnabled && menu.items[3].accessibilityLabel() == "有道，密钥无效")
        menu.performActionForItem(at: 2)
        #expect(model.route == TranslateBench.deepL)
        menu.performActionForItem(at: 5)
        #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "translate")])
    }
}

@MainActor @Suite struct TranslateDefaultsCardTests {
    @Test("显示当前首选，首选变了跟着变；点「服务」去服务页；不造组件实例") func card() async throws {
        let kit = TranslateBench([TranslatePanelComponent.self]), context = kit.bench.settingsContext(for: "translate.panel")
        let screen = Offscreen.host(TranslateDefaultsCard(context), width: 520)
        func shows(_ text: String) -> Bool { screen.elements.contains { ($0.label ?? "").contains(text) || ($0.value as? String ?? "").contains(text) } }
        #expect(await eventually { shows("系统翻译") && shows("跟随系统") })
        kit.prefer(TranslateBench.deepL)
        #expect(await eventually { shows("DeepL") })
        screen.elements.last { $0.role == .button && ($0.label ?? "").contains("服务") }?.press()
        #expect(kit.bench.fakes.reveal.targets == [.services(purpose: "translate")])
        #expect(kit.bench.instance(TranslatePanelComponent.self) == nil && kit.bench.instance(FakeLocalEngine.self) == nil)
    }
    @Test("两个开关默认都开，各改各的一项") func switches() async throws {
        let kit = TranslateBench([TranslatePanelComponent.self]), context = kit.bench.settingsContext(for: "translate.panel"), screen = Offscreen.host(TranslateDefaultsCard(context), width: 520)
        func isOn(_ name: String) -> Bool? { (screen.labeled(name)?.value as? NSNumber)?.boolValue }
        #expect(await eventually { isOn("打开时带上选中的文字") == true && isOn("停止输入后自动翻译") == true })
        screen.labeled("打开时带上选中的文字")?.press()
        #expect(await eventually { PanelPreferences.load(context.preferences) == PanelPreferences(fillsSelection: false) })
        screen.labeled("停止输入后自动翻译")?.press()
        #expect(await eventually { PanelPreferences.load(context.preferences) == PanelPreferences(autoTranslates: false, fillsSelection: false) })
        #expect(isOn("打开时带上选中的文字") == false && isOn("停止输入后自动翻译") == false)
    }
    @Test("缺权限时写在开关旁边，点「开启…」去请求，给了就收起；关掉开关也不写") func access() async throws {
        let kit = TranslateBench([TranslatePanelComponent.self]), context = kit.bench.settingsContext(for: "translate.panel"), name = Permission.accessibility.shortName
        kit.bench.permissions.granted = []
        kit.bench.permissions.onRequest = { _ in true }
        let screen = Offscreen.host(TranslateDefaultsCard(context), width: 520)
        func isShown() -> Bool { screen.labeled("需要「\(name)」权限") != nil && screen.labeled("开启「\(name)」") != nil }
        #expect(await eventually { isShown() })
        screen.labeled("打开时带上选中的文字")?.press()
        #expect(await eventually { !isShown() })
        screen.labeled("打开时带上选中的文字")?.press()
        #expect(await eventually { isShown() })
        #expect(kit.bench.permissions.asked.isEmpty)
        screen.labeled("开启「\(name)」")?.press()
        #expect(await eventually { !isShown() })
        #expect(kit.bench.permissions.asked == [.accessibility])
    }
}
