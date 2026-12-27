import AppKit
import Contracts
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 选区里的译文卡照画板 LangRegionTrans 与 LangStatesTrans 摆。只排版，不显示。
@MainActor @Suite struct RegionCardTests {
    static let board: [(String, String)] = [("Login failed: incorrect password", "登录失败：密码不正确"), ("Permission denied (publickey)", "权限不足（公钥）")]
    static func lines(_ pairs: [(String, String)] = board, confidence: Double = 1) -> [TextLine] { pairs.map { TextLine($0.0, confidence: confidence) } }
    static func translate(_ desk: Desk, _ pairs: [(String, String)] = board) {
        desk.local.onStart = { $0.send(.finished(TranslationOutput(text: pairs.map(\.1).joined(separator: "\n"), segments: pairs.map(\.1), from: "en"))) }
    }
    private func shown(_ view: NSView) -> [NSControl] { view.isHidden ? [] : (view as? NSControl).map { [$0] } ?? view.subviews.flatMap(shown) }
    private func laid(_ model: PanelModel, act: @escaping @MainActor (RegionCard.Act) -> Void = { _ in }) -> RegionCard {
        let card = RegionCard(model, act: act), home = Offscreen.host(card)
        home.layOut(width: card.intrinsicContentSize.width, height: card.intrinsicContentSize.height)
        withExtendedLifetime(home) {}
        return card
    }
    private func frame(_ view: NSView, in card: NSView) -> CGRect { view.convert(view.bounds, to: card) }
    private func name(_ control: NSControl) -> String { control.cell?.accessibilityLabel() ?? "" }

    @Test("两段译文的尺寸、次序与画板一致") func board() async throws {
        let desk = Desk()
        Self.translate(desk)
        let card = laid(await desk.done(.lines(Self.lines()))), foot = shown(card).filter { $0 is NSButton }
        #expect(card.frame.size == CGSize(width: 470, height: 164))
        #expect(foot.map(name) == ["翻译方向", "这次用的翻译服务", "钉住译文", "在窗口中打开", "复制译文"])
        #expect(foot.compactMap { ($0 as? PanelButton)?.face.title } == ["英语 → 简体中文", "系统翻译", "复制译文"])
        let frames = foot.map { frame($0, in: card) }
        #expect(frames.map(\.height) == [28, 28, 32, 32, 32] && frames.allSatisfy { $0.midY == 138 })
        #expect(frames[0].minX == 10 && frames[1].minX == frames[0].maxX + 6 && frames[4].maxX == 460)
        #expect(frames[3].maxX + 6 == frames[4].minX && frames[2].maxX + 6 == frames[3].minX && frames[2].width == 32 && frames[3].width == 32)
        #expect(card.main?.face.title == "复制译文")
    }
    @Test("待发送、发送中、出错时一句话在上，回车是那句话的强调色按钮") func states() async throws {
        let desk = Desk()
        desk.kit.prefer(TranslateBench.deepL)
        let model = desk.open(.lines(Self.lines()))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        let waiting = laid(model)
        #expect(waiting.frame.height == 94 && waiting.main?.face.title == "发送…" && waiting.spoken == "DeepL")
        #expect(waiting.keyStops.map(name) == ["发送…", "翻译方向", "这次用的翻译服务", "在窗口中打开"])   // Tab 照看到的次序，从上往下
        desk.remote.last?.send(.failed(.badKey))
        #expect(await eventually { if case .failed = model.phase { true } else { false } })
        #expect(laid(model).main?.face.title == "改密钥…")
    }
    @Test("出处在译文与底栏之间，上下各 14；译文再长它也在滚动的外面") func credit() async throws {
        let desk = Desk()
        Self.translate(desk)
        desk.local.routes = [Credits.route(Credits.niu)]
        var acts: [String] = []
        let card = laid(await desk.done(.lines(Self.lines()))) { acts.append("\($0)") }, credit = try #require(shown(card).first { $0 is CreditButton })
        #expect(card.frame.size == CGSize(width: 470, height: 194) && name(credit) == "由小牛翻译提供技术支持")
        #expect(frame(credit, in: card).minX == 18 && frame(credit, in: card).minY == 122 && credit.frame.height == 16)
        #expect(shown(card).filter { $0 is PanelButton }.map { frame($0, in: card).midY }.allSatisfy { $0 == 168 })
        #expect(card.keyStops.map(name) == ["由小牛翻译提供技术支持", "翻译方向", "这次用的翻译服务", "钉住译文", "在窗口中打开", "复制译文"] && card.main?.face.title == "复制译文")
        credit.sendAction(credit.action, to: credit.target)
        #expect(acts == ["credit"])

        let many = (0..<40).map { ("line \($0)", "第\($0)行") }
        Self.translate(desk, many)
        desk.local.routes = [Credits.route(Credits.google, "谷歌翻译")]
        let long = laid(await desk.done(.lines(Self.lines(many)))), stuck = try #require(shown(long).first { $0 is CreditButton })
        #expect(long.frame.height == 346 && frame(stuck, in: long).minY == 274 && !shown(long).map(name).contains("钉住译文"))
    }
    @Test("段数对不上时整块译文在上、整块原文在下，不伪造对应") func unmatched() async throws {
        let desk = Desk()
        desk.local.onStart = { $0.send(.finished(TranslationOutput(text: "合成一段", segments: ["合成一段"], from: "en"))) }
        let model = await desk.done(.lines(Self.lines()))
        #expect(model.pairs == [TextLine("Login failed: incorrect password\nPermission denied (publickey)", translation: "合成一段")])
    }
    @Test("很多行时卡不再长高，在里面滚；名字再长，底部也不出界、不相叠") func long() async throws {
        let desk = Desk(), many = (0..<40).map { ("line \($0)", "第\($0)行") }
        Self.translate(desk, many)
        desk.local.routes = [RouteInfo(id: .system, title: "公司内网的那台翻译服务器（测试环境）", symbol: "display", isExternal: false)]
        let model = await desk.done(.lines(Self.lines(many, confidence: 0.5)))
        desk.kit.handoff.offers = [FakeResultHandoff.pin, ActionDescriptor(id: "ocr.text.review", title: "校对", accepts: [.lines], entries: [.resultPanel])]
        #expect(await eventually { model.needsReview })
        let card = laid(model), frames = shown(card).filter { $0 is NSButton }.map { frame($0, in: card) }
        #expect(card.frame.height == 316 && frames.count == 6)
        #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX } && frames.allSatisfy { $0.minX >= 10 && $0.maxX <= 460 })
        // 改过原文，评分说的就不是现在的字了。
        model.edit("x")
        #expect(!model.needsReview)
    }
    /// 界面语言一个进程只定一次，所以另起一个英文的。
    @Test("英文的字长：卡与自己开的选区里那一条都放得下，收短的看得到全文") func english() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            #expect(Languages.name("zh-Hans") == "Chinese, Simplified")   // 确实是英文界面
            try await RegionCardTests().fitsEnglish()
        }
    }
    private func fitsEnglish() async throws {
        let desk = Desk()
        Self.translate(desk)
        let model = await desk.done(.lines(Self.lines(confidence: 0.5)))
        let plain = shown(laid(model)).compactMap { $0 as? PanelButton }
        #expect(plain.count == 3 && plain.allSatisfy { $0.frame.width == $0.intrinsicContentSize.width })
        // 再多一个「校对」、一个「钉住」，语向与服务就另占一行，都不收短：收短了分不出简繁。
        desk.kit.handoff.offers = [FakeResultHandoff.pin, ActionDescriptor(id: "ocr.text.review", title: "校对", accepts: [.lines], entries: [.resultPanel])]
        #expect(await eventually { model.needsReview })
        let card = laid(model), buttons = shown(card).filter { $0 is NSButton }, frames = buttons.map { frame($0, in: card) }
        #expect(buttons.count == 6 && zip(frames.dropFirst(2), frames.dropFirst(3)).allSatisfy { $0.maxX <= $1.minX } && frames[0].maxX <= frames[1].minX && frames.allSatisfy { $0.minX >= 10 && $0.maxX <= RegionCard.width - 10 })
        #expect(buttons.allSatisfy { $0.frame.width == $0.intrinsicContentSize.width } && (buttons[1] as? PanelButton)?.face.symbol == "display")
        #expect(Set(frames.prefix(2).map(\.midY)).count == 1 && Set(frames.dropFirst(2).map(\.midY)).count == 1 && frames[0].maxY < frames[2].minY)
        #expect(card.frame.height == laid(await desk.done(.lines(Self.lines()))).frame.height + 38)
        model.setTarget("zh-Hant")
        #expect(await eventually { model.isDone && model.needsReview })
        #expect(shown(laid(model)).allSatisfy { $0.frame.width == $0.intrinsicContentSize.width })
        // 服务的名字长到一整行也放不下，才收短，悬停看得到全文。
        desk.local.routes = [RouteInfo(id: .system, title: String(repeating: "Long Name ", count: 12), symbol: "display", isExternal: false)]
        let named = await desk.done(.lines(Self.lines(confidence: 0.5))), long = shown(laid(named)).compactMap { $0 as? PanelButton }
        #expect(long[1].frame.maxX == RegionCard.width - 10 && long[1].frame.minX > long[0].frame.maxX && long[1].toolTip == long[1].face.title)
        for notice in [PanelNotice.reading, .noText, .moved] {
            let bar = RegionBar(notice) { _ in }, home = Offscreen.host(bar)
            home.layOut(width: bar.intrinsicContentSize.width, height: bar.intrinsicContentSize.height)
            withExtendedLifetime(home) {}
            let frames = shown(bar).map { frame($0, in: bar) }.sorted { $0.minX < $1.minX }
            #expect(frames.allSatisfy(bar.bounds.contains) && zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX })
        }
    }
    @Test("选区里那一条，中文仍是 318 宽") func bar() {
        #expect([PanelNotice.reading, .noText, .moved].map { RegionBar($0) { _ in }.intrinsicContentSize } == Array(repeating: CGSize(width: 318, height: 44), count: 3))
    }
    @Test("语向按钮里分源语言与目标语言两栏") func direction() {
        let options = [LanguageOption(id: "en"), LanguageOption(id: "zh-Hans")]
        let menu = PanelMenus.direction(from: PanelMenus.languages(options, selected: nil, hasAuto: true) { _ in }, to: PanelMenus.languages(options, selected: "zh-Hans", hasAuto: false) { _ in })
        #expect(menu.items.map(\.title) == ["源语言", "目标语言"] && menu.items.allSatisfy { $0.submenu?.items.isEmpty == false })
        #expect(PanelCopy.direction(nil, detected: nil, to: "zh-Hans") == "自动检测 → 简体中文" && PanelCopy.direction("ja", detected: "en", to: "en") == "日语 → 英语")
    }
}
