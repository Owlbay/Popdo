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
    func press(_ code: UInt16, _ text: String, _ modifiers: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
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
    @Test("失败时译文一侧写原因和出路，按钮能点") func failure() async throws {
        let desk = Desk(), (model, run) = try await desk.sending(), screen = Screen(desk, model)
        run.send(.failed(.badKey))
        #expect(await eventually { screen.words.contains("DeepL 不接受这个密钥") })
        #expect(screen.button("复制")?.isEnabled == false && screen.button("钉住译文") == nil)
        screen.button("改密钥…")?.performClick(nil)
        #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "translate")])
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
}
