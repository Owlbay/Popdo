import AppKit
import Contracts
@testable import Popdo
import Testing
import TranslateCommon
import TranslateGoogle
@testable import TranslatePanel
import Words

/// 谷歌一条路线，要什么译文当场给什么，不联网。
@MainActor private final class GoogleDesk: EngineDirectory, TranslationEngine, TranslationStage {
    private final class Run: TranslationRun {
        let events: AsyncStream<TranslationEvent>
        init(_ output: TranslationOutput) { events = AsyncStream { $0.yield(.finished(output)); $0.finish() } }
        func proceed() {}
        func cancel() {}
    }
    let changes = ChangeSignal(), routes = [RouteInfo(id: .system, title: Words.language == .en ? "Google Translate" : "谷歌翻译", symbol: "server.rack", isExternal: false, credit: GoogleVendor().credit)]
    var engines: [EngineInfo] { [EngineInfo(id: routes[0].id.engine, title: routes[0].title, isOn: true)] }
    var window: NSWindow? { nil }
    func mount(_ view: NSView) -> @MainActor () -> Void { {} }
    func stepAside() -> @MainActor () -> Void { {} }
    func engine(for route: TranslationRoute) throws(ActionError) -> any TranslationEngine { self }
    func observe(_ body: @escaping @MainActor () -> Void) -> Subscription { changes.observe(body) }
    func languages(for route: TranslationRoute) async -> (from: [LanguageOption], to: [LanguageOption]) { ([], []) }
    func start(_ request: TranslationRequest, on stage: any TranslationStage) -> any TranslationRun {
        let parts = request.segments.map { "登录失败：密码不正确 \($0.filter(\.isNumber))" }
        return Run(TranslationOutput(text: parts.joined(separator: "\n"), segments: parts, from: "en"))
    }

    /// 译好了的面板状态。
    func done(lines count: Int) async throws -> PanelModel {
        let model = PanelModel(.lines((1...count).map { TextLine("Login failed: incorrect password \($0)", confidence: 1) }), target: "zh-Hans",
                               tools: .init(owner: Ledger().host, directory: self, preference: nil, clipboard: nil, handoff: nil, reveal: nil))
        model.stage = self
        model.begin()
        try #require(await eventually { model.shown != nil && model.credit != nil })
        return model
    }
    /// 最窄、并排最窄、平时的窗口，和选区下面的卡。
    static let places: [(name: String, size: CGSize?)] = [("窗口-最窄", CGSize(width: 360, height: 360)), ("窗口-并排最窄", CGSize(width: 640, height: 300)), ("窗口", PanelLayout.standard), ("选区卡", nil)]
    static func window(_ model: PanelModel, _ size: CGSize?) -> NSWindow {
        if let size { return UnseenWindow(PanelView(model), size: size) }
        let card = RegionCard(model) { _ in }, content = NSView()
        let window = UnseenWindow(content, size: CGSize(width: card.intrinsicContentSize.width + 48, height: card.intrinsicContentSize.height + 48))
        card.frame = CGRect(origin: CGPoint(x: 24, y: 24), size: card.intrinsicContentSize)
        content.addSubview(card)
        return window
    }
}

/// 图在应用的资源里，包测试读不到，所以在这里看。
@MainActor @Suite struct 译文旁的谷歌标志 {
    private static let looks = [NSAppearance.Name.aqua, .darkAqua], size = CGSize(width: 176, height: 16)

    private func logo() throws -> NSImage {
        let name = try #require(GoogleVendor().credit?.image)
        return try #require(NSImage(named: name))
    }
    /// 两倍大小的一块画布。
    private func canvas(_ size: CGSize) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
        rep.size = size
        return rep
    }
    private func picture(_ view: NSView) -> NSBitmapImageRep {
        let rep = canvas(view.bounds.size)
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
    private func draw(_ logo: NSImage, in place: CGRect, on rep: NSBitmapImageRep, _ look: NSAppearance) {
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        look.performAsCurrentDrawingAppearance { logo.draw(in: place) }
    }
    /// 一块里每个像素的四个数。`place` 左上角为原点。
    private func pixels(_ rep: NSBitmapImageRep, _ place: CGRect) -> [[Int]] {
        var one = [Int](repeating: 0, count: 4)
        return (Int(place.minY * 2)..<Int(place.maxY * 2)).flatMap { y in (Int(place.minX * 2)..<Int(place.maxX * 2)).map { x in rep.getPixel(&one, atX: x, y: y); return one } }
    }

    @Test func 按名字读得到_浅色有彩色_深色全白_大小照原图() throws {
        let logo = try logo()
        #expect(logo.size == Self.size && !logo.isTemplate)
        var seen: [[[Int]]] = []
        for name in Self.looks {
            let rep = canvas(Self.size)
            draw(logo, in: CGRect(origin: .zero, size: Self.size), on: rep, try #require(NSAppearance(named: name)))
            seen.append(pixels(rep, CGRect(origin: .zero, size: Self.size)).filter { $0[3] == 255 })
        }
        #expect(seen.allSatisfy { $0.count > 500 })
        #expect(seen[0].contains { $0[2] > $0[0] + 100 } && seen[0].contains { $0[0] > $0[2] + 100 })   // 蓝与红
        #expect(seen[1].allSatisfy { $0[0] > 240 && $0[1] > 240 && $0[2] > 240 })
    }
    /// 拿掉标志画一次底，把原图照原大小叠上去，应与界面上看到的一样：没有被裁、被压、变样，也没有另垫东西。
    @Test(arguments: [2, 40]) func 哪里都完整_长译文滚到哪都不动(_ lines: Int) async throws {
        let desk = GoogleDesk(), model = try await desk.done(lines: lines), logo = try logo()
        for (name, size) in GoogleDesk.places {
            for look in Self.looks {
                let window = GoogleDesk.window(model, size), content = try #require(window.contentView), appearance = try #require(NSAppearance(named: look))
                window.appearance = appearance
                content.layoutSubtreeIfNeeded()
                func find(_ view: NSView) -> CreditButton? { view as? CreditButton ?? view.subviews.lazy.compactMap(find).first }
                func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
                let credit = try #require(find(content)), note = "\(name) \(look.rawValue)"
                for end in [false, true] {
                    if end {
                        for scroll in scrolls(content) { scroll.contentView.scroll(to: CGPoint(x: 0, y: max((scroll.documentView?.frame.height ?? 0) - scroll.contentSize.height, 0))) }
                        content.layoutSubtreeIfNeeded()
                    }
                    let place = credit.convert(credit.bounds, to: nil), top = CGRect(x: place.minX, y: content.bounds.height - place.maxY, width: place.width, height: place.height)
                    #expect(place.size == Self.size && credit.visibleRect.contains(credit.bounds) && content.bounds.contains(place), "\(note)：\(place) \(credit.visibleRect)")
                    let seen = picture(content)
                    credit.alphaValue = 0
                    let bare = picture(content)
                    credit.alphaValue = 1
                    let ground = pixels(bare, top)
                    draw(logo, in: place, on: bare, appearance)
                    let wanted = pixels(bare, top)
                    #expect(wanted != ground && zip(pixels(seen, top), wanted).allSatisfy { zip($0, $1).allSatisfy { abs($0 - $1) <= 2 } }, "\(note)")
                }
                #expect(credit.cell?.accessibilityLabel() == GoogleVendor().credit?.text && credit.cell?.accessibilityRole() == .link && credit.toolTip == credit.title, "\(note)")
            }
        }
    }
}

extension 各语言出图 {
    /// 短译文，与要滚动的长译文。
    @Test(drawing) func 译文旁的出处() async throws {
        let desk = GoogleDesk()
        for (length, lines) in [("短", 2), ("长", 40)] {
            let model = try await desk.done(lines: lines)
            for (name, size) in GoogleDesk.places { await stage.check("译文出处-\(name)-\(length)") { GoogleDesk.window(model, size) } }
        }
    }
}
