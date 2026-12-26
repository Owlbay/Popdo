import ExternalRequests
@testable import OCRExternal
import Providers
import SwiftUI
import Testing
import ToolkitTestSupport

/// 用不了的原因写在服务菜单与「服务」页里，这里只列出来。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    @Test func 原因() async throws {
        let desk = Desk()
        let id = try await desk.add(isTested: false)
        var words = [desk.providers.problem(of: id), desk.providers.problem(of: ServiceID("没有这一份"))].compactMap(\.self)
        var draft = ProviderDraft(.paddleOCR, for: .ocr)
        draft.values = [.name: "PaddleOCR", .address: "https://paddle.example.invalid"]
        desk.transport.script = .init(text: PaddleSample.answer(#""rec_texts":["甲"],"rec_scores":[0.9],"rec_polys":[[[0,0],[9,0],[9,9]]]"#))
        // 测试不过的原因随配置存盘，换了界面语言也不能换字（拉长版与英文下跑到这里才看得出）。
        let verdict = "\(await desk.providers.test(draft).result)"
        #expect(verdict.contains("incompatible") && !verdict.contains("［") && !verdict.contains("sample image"), "\(verdict)")
        #expect(words.count == 2)
        #expect(try Gallery.draw("OCRExternalTests-原因", from: ["Packages/Toolkit/Sources/Plugins/OCR/External"]) {
            Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(words, id: \.self) { Text(verbatim: $0) } }.padding(16).frame(width: 640, alignment: .leading))
        } == [])
    }
}
