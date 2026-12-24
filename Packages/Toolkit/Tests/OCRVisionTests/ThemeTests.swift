import AppKit
import Contracts
import OCRCommon
import OCRTestSupport
@testable import OCRVision
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 识字换主题 {
    private static func recognition() -> Recognition {
        var some = Recognition.of(["周四下午三点交付", "测试环境的账号", "今晚发出来"])
        some.lines[1].confidence = 0.3
        return some
    }
    @Test func 校对窗口() async throws {
        let desk = Desk(Self.recognition()), model = try await desk.review()
        var open: [ReviewController] = []
        func faults(_ name: String, _ edit: (ReviewController) -> Void = { _ in }) async -> [String] {
            await themeFaults(name, onPage: true) {
                let controller = ReviewController(model, cascade: 0) {}
                controller.announce = { _ in }
                open.append(controller)
                controller.window.contentView?.layoutSubtreeIfNeeded()
                edit(controller)
                return controller.window
            }
        }
        model.toggle(0)
        #expect(await faults("校对窗口") == [])
        #expect(await faults("改字中") { $0.body.table.selectRowIndexes([2], byExtendingSelection: false); $0.body.table.beginEditing() } == [])
        model.isCropping = true
        #expect(await faults("缩小范围") == [])
    }
    @Test func 选区里的卡() async throws {
        let desk = Desk(Self.recognition()), model = try await desk.review()
        #expect(await themeFaults("结果卡") { RegionCard(model, act: { _ in }, copy: {}, review: {}) } == [])
    }
    @Test func 设置区() async {
        let bench = Bench(plugin: "ocr", OcrStandIn.self)
        bench.capabilities.register(.ocrEngines) { _ in FakeEngineSource([FakeOcrEngine.external()]) }
        let context = bench.settingsContext(for: "ocr.text")
        defer { context.close() }
        #expect(await themeFaults("设置区") { Offscreen.host(OcrSettings(context), width: 588).window } == [])
    }
}
