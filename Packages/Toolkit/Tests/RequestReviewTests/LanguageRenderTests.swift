import AppKit
import ExternalRequests
@testable import RequestReview
import SwiftUI
import Testing
import ToolkitTestSupport

private let sources = ["Packages/Toolkit/Sources/Shared/RequestReview", "Packages/Toolkit/Sources/Services/ExternalRequests"]

/// 写法见 `LookTests/LanguageRenderTests.swift`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    @Test func 发送前的确认() async throws {
        let data = 发送确认框(), asr = "https://asr.example.invalid"
        // 与画板同一批服务。行名「语言」由各适配器给，译成 Language 后比原来的列宽，另画一张。
        let english = try await data.summary("Cloud", asr, purpose: .transcribe, model: "transcribe-1", alternative: "Record Again",
                                             RequestDraft(body: .data(Data(count: 384_000), contentType: "audio/wav"), content: .audio(ReviewAudio(data: Data(count: 384_000), seconds: 1, levels: [0.5])), details: [ReviewRow("Language", "English")]))
        let all = [("文字", try await data.deepL), ("图片", try await data.picture(data.png)), ("测试", try await data.test), ("录音", try await data.recording("云端转写", asr, "transcribe-1", .metered)), ("录音长标签", english)]
        for (name, summary) in all {
            let made = summary.rows.flatMap { [$0.title, $0.value] } + [summary.title, summary.confirm, summary.alternative ?? "", summary.remember ?? ""] + ["Login failed: incorrect password\nPermission denied (publickey)", "Hello, world."]
            #expect(try Gallery.draw("RequestReviewTests-\(name)", from: sources, made: made) { Offscreen.host(RequestReviewView(summary: summary) { _ in }.background(.page)) } == [])
        }
    }
    @Test func 只用系统自带的询问() throws {
        #expect(try Gallery.draw("RequestReviewTests-只用系统自带", from: sources) {
            let alert = RequestReviewSheet.systemOnlyAlert(running: 2)
            alert.layout()
            let view = alert.window.contentView!
            return Offscreen.host(view, width: view.frame.width, height: view.frame.height)
        } == [])
    }
}
