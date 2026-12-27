import AppKit
import Contracts
import Look
import OCRCommon
import OCRTestSupport
@testable import OCRQuickCopy
import SwiftUI
import Testing
import ToolkitTestSupport

private let sources = ["Packages/Toolkit/Sources/Plugins/OCR/QuickCopy"]
private let made = ["Permission denied", "Downward arrow on a document"]   // 后一个是系统给图标起的名字，图标已标不念

/// 取字时选区下的那一条，以及宿主画的几种提示。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    @Test func 识别中的那一条() async throws {
        for (name, steps) in [("识别中", [(Int, Int)]()), ("长图", [(3, 8)])] {
            let desk = Desk()
            desk.engine.steps = steps
            let (task, gate) = try await desk.pause()
            if !steps.isEmpty { _ = await eventually { desk.strip.contains("3 / 8") } }
            let strip = try #require(desk.selection.toolbar)
            #expect(try Gallery.draw("OCRQuickCopyTests-\(name)", from: sources, made: made) { Offscreen.host(strip) } == [])
            task.cancel(); gate.open()
            _ = await task.value
        }
    }
    @Test func 提示() async throws {
        var words: [String] = []
        for texts in [["Permission denied"], ["Permission denied", "Permission denied"], []] {
            let desk = Desk(.of(texts))
            try await desk.pick()
            for notice in desk.fakes.notices.shown { words += [notice.title, notice.detail, notice.button, notice.spoken].compactMap(\.self) }
        }
        words += [ActionError.needsPermission(.screenCapture), .busy(nil, nil), .stale, .notAccepted].compactMap(Wording.text(for:))
        #expect(try Gallery.draw("OCRQuickCopyTests-提示", from: sources, made: made) {
            Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(words.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
        } == [])
    }
}
