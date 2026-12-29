import AppKit
import Contracts
import SwiftUI
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport
import Words

private let sources = ["Packages/Toolkit/Sources/Plugins/Translate"]
private let long = "公司内网的那台翻译服务器（测试环境）", english = "Login failed: incorrect password", chinese = "登录失败：密码不正确"
private let made = [long, "DeepL", "System Translation", "系统翻译", english, chinese, "Permission denied (publickey)", "权限不足（公钥）", "Too many requests", "额度不足",
                    "The secure element signs every transaction.", "安全元件给每笔交易签名。", "Powered by Example", "由示例厂商提供技术支持"]
    + (Languages.all + ["pt-BR", "bo"]).map(Languages.name)   // 语言名是系统给的
private let credit = VendorCredit(text: Words.language == .en ? "Powered by Example" : "由示例厂商提供技术支持", link: URL(string: "https://example.invalid"))
private let system = RouteInfo(id: .system, title: Words.language == .en ? "System Translation" : "系统翻译", symbol: "display", isExternal: false)

/// 从上往下摆的几样东西，各占一行。
private final class Board: NSView {
    override var isFlipped: Bool { true }
    init(_ rows: [NSView], width: CGFloat, height: (NSView) -> CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: width + 32, height: 0))
        var y: CGFloat = 16
        for row in rows { row.frame = CGRect(x: 16, y: y, width: width, height: height(row)); addSubview(row); y += row.frame.height + 16 }
        frame.size.height = y
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

/// 写法见 `LookTests/LanguageRenderTests.swift`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private func draw(_ name: String, _ make: () throws -> Offscreen) throws {
        let leaks = try Gallery.draw("TranslatePanelTests-\(name)", from: sources, made: made, make)
        #expect(leaks == [], "\(name)")
    }
    private func desk() -> Desk {
        let desk = Desk()
        desk.local.routes = [system]
        return desk
    }
    private func window(_ name: String, _ model: PanelModel) throws {
        for (kind, size) in [("宽", PanelLayout.standard), ("并排最窄", CGSize(width: 640, height: 300)), ("最窄", CGSize(width: 360, height: 420))] {
            try draw("窗口-\(name)-\(kind)") { Offscreen.host(PanelView(model), width: size.width, height: size.height) }
        }
    }
    private func card(_ name: String, _ model: PanelModel) throws {
        try draw("选区卡-\(name)") {
            let card = RegionCard(model) { _ in }
            return Offscreen.host(card, width: card.intrinsicContentSize.width, height: card.intrinsicContentSize.height)
        }
    }
    /// 开着的引擎各演一种情形。译文与出处都是测试给的。
    @Test func 窗口() async throws {
        let desk = desk()
        try window("还没有原文", desk.open())
        let missed = desk.open()
        missed.lacksAccess = true
        try window("没有权限", missed)
        RegionCardTests.translate(desk)
        try window("译好了", await desk.done(.lines(RegionCardTests.lines())))
        let copied = await desk.done(.text(english))
        copied.press(.copy)
        #expect(await eventually { copied.hasCopied })
        try window("已复制", copied)
        desk.kit.clipboard.error = .notAccepted
        let hand = await desk.done(.text(english))
        hand.press(.copy)
        #expect(await eventually { hand.trouble != nil })
        try window("没有复制", hand)
        hand.edit(english + ".")
        try window("原文已改", hand)
        desk.local.onStart = { $0.send(.working(.receiving), .partial(chinese)) }
        let running = desk.open(.text(english))
        #expect(await eventually { running.shown == chinese })
        try window("接收中", running)
        running.press(.cancel)
        desk.local.last?.drop()
        #expect(await eventually { if case .unfinished = running.phase { true } else { false } })
        try window("未完成", running)
        desk.local.routes = [RouteInfo(id: .system, title: long, symbol: "server.rack", isExternal: false, credit: credit)]
        RegionCardTests.translate(desk)
        let named = await desk.done(.lines(RegionCardTests.lines()))
        named.setSource("pt-BR")
        named.setTarget("zh-Hant")
        #expect(await eventually { named.isDone })
        try window("名字都长", named)
        let (sending, run) = try await desk.sending(english)
        try window("发送中", sending)
        run.send(.failed(.badKey))
        #expect(await eventually { if case .failed = sending.phase { true } else { false } })
        try window("密钥不对", sending)
    }
    @Test func 选区里的卡() async throws {
        let desk = desk()
        try card("还没开始", desk.open())
        RegionCardTests.translate(desk)
        let done = await desk.done(.lines(RegionCardTests.lines()))
        try card("译好了", done)
        desk.kit.handoff.offers = [FakeResultHandoff.pin, ActionDescriptor(id: "ocr.text.review", title: "校对", accepts: [.lines], entries: [.resultPanel])]
        let unsure = await desk.done(.lines(RegionCardTests.lines(confidence: 0.5)))
        #expect(await eventually { unsure.needsReview })
        try card("要校对", unsure)
        desk.local.routes = [RouteInfo(id: .system, title: long, symbol: "server.rack", isExternal: false, credit: credit)]
        let named = await desk.done(.lines(RegionCardTests.lines(confidence: 0.5)))
        named.setTarget("zh-Hant")
        #expect(await eventually { named.isDone && named.needsReview })
        try card("名字都长", named)
        desk.local.routes = [system]
        desk.local.onStart = { $0.send(.working(.receiving), .partial(chinese)) }
        let running = desk.open(.lines(RegionCardTests.lines()))
        #expect(await eventually { running.shown == chinese })
        try card("接收中", running)
        let (sending, run) = try await desk.sending(english)
        try card("发送中", sending)
        run.send(.failed(.timeout(billed: false)))
        #expect(await eventually { if case .failed = sending.phase { true } else { false } })
        try card("没收完整", sending)
    }
    @Test func 每一句话() throws {
        let deepL = TranslateBench.deepL, named = RouteInfo(id: deepL.id, title: long, symbol: "server.rack", isExternal: true)
        let states: [PanelPhase] = [.running(.downloading("ja"), partial: nil), .running(.sending, partial: nil), .waiting(.pack("zh-Hant")), .waiting(.confirm), .unfinished(""), .stale(""), .outdated, .failed(.systemOnly),
                                    .blocked(.allOff), .blocked(.noService(engine: system.title)), .blocked(.closed(engine: system.title)), .blocked(.preferredMissing), .blocked(.gone(service: "DeepL")), .blocked(.gone(service: system.title))]
        let failures: [TranslationFailure] = [.unknownLanguage, .sameLanguage("zh-Hans"), .unsupported("bo"), .tooLong(count: 5312, limit: 5000, unit: .characters), .tooLong(count: 1052, limit: 1000, unit: .segments), .tooLong(count: 140, limit: 128, unit: .kilobytes),
                                              .needsSetup, .badKey, .forbidden, .rateLimited, .quota(.monthly), .quota(.balance), .offline, .unreachable, .server(503), .server(nil),
                                              .timeout(billed: true), .timeout(billed: false), .clockSkew, .redirected, .badReply, .cancelled]
        func board(_ name: String, _ phases: [PanelPhase], _ route: RouteInfo, _ style: NoticeView.Style, _ width: CGFloat) throws {
            try draw("提示-\(name)") {
                let rows = phases.compactMap { PanelCopy.notice(for: $0, route: route, canUseSystem: true) }.map { NoticeView($0, style) { _, _ in } }
                let board = Board(rows, width: width) { ($0 as! NoticeView).height(width: width) }
                return Offscreen.host(board, width: board.frame.width, height: board.frame.height)
            }
        }
        // 各按最窄的宽度排：窗口并排时的半边、选区里的卡、窄窗里跟在译文后面（那时只会有两种）。
        for (name, style, width) in [("窗口", NoticeView.Style.page, 271), ("选区卡", .card, 442)] as [(String, NoticeView.Style, CGFloat)] {
            try board("状态-\(name)", states, deepL, style, width)
            try board("失败-\(name)", failures.map { .failed($0) }, deepL, style, width)
            try board("失败-中文名-\(name)", failures.map { .failed($0) }, system, style, width)
            try board("失败-长名字-\(name)", failures.map { .failed($0) }, named, style, width)
        }
        try board("译文后面", [.unfinished(""), .stale("")], deepL, .row, 320)
    }
    /// 自己开的选区里那一条，与它要放下的几句话。
    @Test func 选区里的一条() throws {
        let bars = [("识别中", PanelNotice.reading), ("没有文字", .noText), ("图片改过了", .moved)]
        for (name, notice) in bars { try draw("选区条-\(name)") { let bar = RegionBar(notice) { _ in }; return Offscreen.host(bar, width: bar.intrinsicContentSize.width, height: bar.intrinsicContentSize.height) } }
    }
    @Test func 设置区() throws {
        let kit = TranslateBench([TranslatePanelComponent.self]), context = kit.bench.settingsContext(for: "translate.panel")
        kit.preference.title = system.title
        defer { context.close() }
        try draw("设置区") { Offscreen.host(TranslateDefaultsCard(context), width: 588) }
        kit.bench.permissions.granted = []
        try draw("设置区-没有权限") { Offscreen.host(TranslateDefaultsCard(context), width: 588) }
    }
    /// 菜单由系统画，离屏出不来：把每一项的字和旁白照次序列出来。
    @Test func 菜单里的字() async throws {
        let desk = desk()
        desk.remote.routes = [TranslateBench.deepL, RouteInfo(id: TranslateBench.youdao.id, title: long, symbol: "server.rack", isExternal: true, state: .issue(Words.language == .en ? "Too many requests" : "额度不足"))]
        let model = await desk.done(.text(english))
        let options = Languages.all.map { LanguageOption(id: $0, needsDownload: $0 == "ja") }
        let menus = [("服务", PanelMenus.routes(model)),
                     ("语向", PanelMenus.direction(from: PanelMenus.languages(options, selected: nil, hasAuto: true) { _ in }, to: PanelMenus.languages(options, selected: "zh-Hans", hasAuto: false) { _ in }))]
        for (name, menu) in menus {
            func rows(_ menu: NSMenu, _ level: CGFloat) -> [(String, String, CGFloat)] {
                menu.items.flatMap { [($0.isSeparatorItem ? "—" : $0.attributedTitle?.string ?? $0.title, $0.accessibilityLabel() ?? "", level)] + ($0.submenu.map { rows($0, level + 1) } ?? []) }
            }
            let all = rows(menu, 0)
            try draw("菜单-\(name)") {
                Offscreen.host(VStack(alignment: .leading, spacing: 4) {
                    ForEach(all.indices, id: \.self) { at in
                        HStack { Text(verbatim: all[at].0); Spacer(minLength: 24); Text(verbatim: all[at].1).foregroundStyle(.secondary) }.padding(.leading, all[at].2 * 20)
                    }
                }.padding(16).fixedSize())
            }
        }
    }
}
