import AppKit
import Contracts
import Look
import OCRCommon
import OCRTestSupport
@testable import OCRVision
import SwiftUI
import Testing
import ToolkitTestSupport

private let vision = "Packages/Toolkit/Sources/Plugins/OCR/Vision"
/// 认出来的字是用户的内容，各语言都用这几行。
private let lines = ["周四下午三点交付", "测试环境的账号", "今晚发出来"]
private let made = lines + [lines.joined(separator: "\n"), "视觉模型", "PaddleOCR", "warning", "Downward arrow on a document"]   // 末两个是系统给图标起的名字，图标已标不念

/// 校对窗口、结果卡、设置区，以及画不进图里的清单。窗口不建。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private static var some: Recognition {
        var some = Recognition.of(lines, order: .uncertain(.columns))
        some.lines[1].confidence = 0.3
        return some
    }
    /// 系统引擎的名字跟正式的一样，跟着界面语言。
    private func set(_ result: Recognition = .of(lines), offers: [ActionDescriptor] = [], source: FakeEngineSource? = nil) -> Desk {
        Desk(result, offers: offers, source: source, system: FakeOcrEngine(VisionEngine.info))
    }
    private func draw(_ name: String, _ make: () -> Offscreen) throws {
        #expect(try Gallery.draw("OCRVisionTests-\(name)", from: [vision], made: made, make) == [], "\(name)")
    }
    private func window(_ name: String, _ model: ReviewModel, _ size: CGSize = ReviewController.size, _ edit: (ReviewModel) -> Void = { _ in }) throws {
        edit(model)
        try draw("校对-\(name)") {
            let page = Offscreen.host(ReviewController.stack(ReviewTopBar(model), ReviewBody(model)), width: size.width, height: size.height)
            page.layOut(width: size.width, height: size.height)
            return page
        }
    }
    private func card(_ name: String, _ model: ReviewModel) throws {
        try draw("结果卡-\(name)") { Offscreen.host(RegionCard(model, act: { _ in }, copy: {}, review: {})) }
    }
    private func external(_ result: Result<Recognition, OcrFailure> = .success(.of([])), givesLines: Bool = false) -> FakeEngineSource {
        let engine = FakeOcrEngine.external("视觉模型", givesLines: givesLines, result)
        return FakeEngineSource([engine], preferred: engine.info.id)
    }

    @Test func 有字() async throws {
        let desk = set(Self.some, offers: [FakeHandoff.translate]), model = try await desk.review()
        model.toggle(0); model.toggle(1)
        try window("默认", model)
        // 按钮上画短的，悬停提示与旁白说全。
        let bar = ReviewTopBar(model), language = ProcessInfo.processInfo.environment["POPDO_LANGUAGE"]
        let buttons = try #require(bar.subviews.first as? NSStackView).arrangedSubviews.compactMap { $0 as? LabelButton }
        if language != "long" {
            #expect(buttons.compactMap(\.toolTip) == (language == "en" ? ["Translate 2 Lines", "Copy 2 Lines"] : ["翻译 2 行", "复制 2 行"]))
            model.toggle(1); bar.update()
            #expect(buttons.compactMap(\.toolTip) == (language == "en" ? ["Translate 1 Line", "Copy 1 Line"] : ["翻译 1 行", "复制 1 行"]))
            model.toggle(1)
        }
        try window("最窄", model, ReviewController.minimum)
        try card("默认", model)
        model.hideNote()
        try card("没有提醒", model)
        for order in [Recognition.Doubt.seam, .cut] {
            model.show(Recognition.of(lines, order: .uncertain(order)))
            try window("顺序-\(order)", model)
        }
    }
    @Test func 可选服务() async throws {
        let engine = FakeOcrEngine.external(), bad = FakeOcrEngine(.init(id: OcrEngineID("ext.PaddleOCR"), title: "PaddleOCR", symbol: "cube", isOnDevice: false,
                                                                         needsConfirmation: true, givesLines: true, problem: "视觉模型"))
        let desk = set(Self.some, offers: [FakeHandoff.translate], source: FakeEngineSource([engine, bad])), model = try await desk.review()
        try window("可选服务", model)
        try card("可选服务", model)
    }
    @Test func 长图与缩小范围() async throws {
        let desk = set(), gate = Gate()
        desk.engine.gate = gate; desk.engine.steps = [(3, 8)]
        let model = try await desk.open()
        _ = await eventually { model.phase == .recognizing(done: 3, total: 8) }
        try window("长图", model)
        try card("长图", model)
        model.stop()
        try window("停下", model)
        try card("停下", model)
        gate.open()
    }
    @Test func 失败与没有字() async throws {
        for (name, failure) in [("超大", OcrFailure.tooLarge(bytes: 12 << 20, limit: 10 << 20)), ("超限", .tooLarge(bytes: 12 << 20, limit: nil)), ("用不了", .unavailable("视觉模型")), ("识别失败", .failed)] {
            let desk = set()
            desk.engine.result = .failure(failure)
            let model = try await desk.open()
            _ = await eventually { model.phase == .failed(failure) }
            try window(name, model)
            try card(name, model)
        }
        let desk = set(.of([])), model = try await desk.review()
        try window("没有文字", model)
        try card("没有文字", model)
    }
    @Test func 外接() async throws {
        let desk = set(source: external()), model = try await desk.open()
        try window("还没发送", model)
        try card("还没发送", model)
        let whole = set(source: external(.success(.of(lines, confidence: nil, order: .unknown, hasFrames: false)))), other = try await whole.open()
        other.recognize()
        _ = await eventually { other.phase == .ready }
        // 替身的结果写的是系统引擎，这里要的是整段文字的样子。
        try window("整段文字", other)
    }
    /// 超大与用不了实际只出在外接服务上：卡里这时放得下服务菜单和两个按钮。
    @Test func 外接失败() async throws {
        for (name, failure) in [("超大", OcrFailure.tooLarge(bytes: 12 << 20, limit: 10 << 20)), ("超限", .tooLarge(bytes: 12 << 20, limit: nil)), ("用不了", .unavailable("视觉模型"))] {
            let desk = set(source: external(.failure(failure))), model = try await desk.open()
            model.recognize()
            _ = await eventually { model.phase == .failed(failure) }
            try window("外接\(name)", model)
            try card("外接\(name)", model)
        }
    }
    /// 来源的名字长时，最窄的顶栏也要认得出。
    @Test func 最窄的顶栏() async throws {
        let desk = set(Self.some, offers: [FakeHandoff.translate]), model = try await desk.open(from: .editorToolbar)
        _ = await eventually { model.phase == .ready }
        model.toggle(0); model.toggle(1)
        try window("最窄来自编辑", model, ReviewController.minimum)
    }
    /// 认定了的结果卡上是带图标的「在窗口中校对」；缩小过范围的顶栏换成「识别整张」。
    @Test func 认定与缩小过() async throws {
        let desk = set(), model = try await desk.review()
        try card("认定", model)
        // 正式引擎把识别的范围写在结果里，替身要自己带上。
        var part = Recognition.of(lines)
        part.region = CGRect(x: 0, y: 0, width: 100, height: 50)
        desk.engine.result = .success(part)
        model.crop(to: part.region)
        _ = await eventually { model.phase == .ready }
        #expect(model.region != nil)
        try window("缩小过", model)
    }
    @Test func 外接识别中() async throws {
        let source = external(), gate = Gate()
        try #require(source.engines.first as? FakeOcrEngine).gate = gate
        let desk = set(source: source), model = try await desk.open()
        model.recognize()
        try window("外接识别中", model)
        try card("外接识别中", model)
        model.stop(); gate.open()
    }
    /// 外接服务的名字比「系统」长，最窄的顶栏这时最挤。
    @Test func 最窄的外接() async throws {
        let desk = set(offers: [FakeHandoff.translate], source: external(.success(.of(lines)), givesLines: true)), model = try await desk.open(from: .editorToolbar)
        model.recognize()
        _ = await eventually { model.phase == .ready }
        model.toggle(0); model.toggle(1)
        try window("最窄外接", model, ReviewController.minimum)
        guard ProcessInfo.processInfo.environment["POPDO_LANGUAGE"] != "long" else { return }   // 拉长版的按钮本身就比窗口宽
        // 真的语言都不把窗口撑宽，按钮完整。
        let size = ReviewController.minimum, bar = ReviewTopBar(model), page = Offscreen.host(ReviewController.stack(bar, ReviewBody(model)), width: size.width, height: size.height)
        page.layOut(width: size.width, height: size.height)
        #expect(bar.frame.width <= size.width)
        for button in try #require(bar.subviews.first as? NSStackView).arrangedSubviews.compactMap({ $0 as? LabelButton }) {
            #expect(button.frame.width >= button.intrinsicContentSize.width && button.frame.maxX <= size.width - 12)
        }
    }
    @Test func 图改过了() async throws {
        let source = ContentSource(), desk = set(), model = try await desk.review(version: source.current)
        source.advance()
        try window("图改过了", model)
    }
    @Test func 设置区() throws {
        for source in [nil, FakeEngineSource([FakeOcrEngine.external()])] {
            let bench = Bench(plugin: "ocr", OcrStandIn.self)
            if let source { bench.capabilities.register(.ocrEngines) { _ in source } }
            let context = bench.settingsContext(for: "ocr.text")
            defer { context.close() }
            try draw("设置\(source == nil ? "" : "-有服务")") { Offscreen.host(OcrSettings(context), width: 588) }
        }
    }
    @Test func 清单() async throws {
        let manifest = OcrComponent.manifest
        var words = [manifest.title, manifest.summary] + manifest.actions.flatMap { [$0.title] + $0.entryTitles.values + [$0.failureTitle].compactMap(\.self) }
        words += Array(manifest.permissions.values) + Array(manifest.scopeTitles.values)
        let desk = set(), gate = Gate()
        try await desk.bench.run(OcrID.clipboard)
        for notice in desk.fakes.notices.shown { words += [notice.title, notice.button].compactMap(\.self) }
        desk.engine.gate = gate; desk.engine.steps = [(3, 8)]
        let model = try await desk.open()
        _ = await eventually { model.phase == .recognizing(done: 3, total: 8) }
        for one in desk.stand?.activities ?? [] { words += [one.title, one.detail ?? ""] }
        model.stop(); gate.open()
        words += [ActionError.busy(nil, nil), .stale, .notAccepted].compactMap(Wording.text(for:))
        words += [OcrOrigin.screenshot, .clipboard, .pin, .editor].compactMap(Wording.origin)
        words += [Wording.copied, Wording.recognizing, Wording.button(Wording.copy, 1), Wording.button(Wording.translate, 2), Wording.count(1, of: 1), Wording.count(2, of: 6), Wording.unavailable("")]
        try draw("清单") {
            Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(words.filter { !$0.isEmpty }.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
        }
    }
}
