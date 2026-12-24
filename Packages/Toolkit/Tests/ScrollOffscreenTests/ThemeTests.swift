import AppKit
@testable import CaptureCommon
@testable import CaptureScroll
import Contracts
import Foundation
import Look
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 长截图换主题 {
    @Test func 完成窗() async throws {
        let rig = try Rig(), result = try await rig.finished(), owner = rig.bench.ledger.host
        var shown: [DoneView] = []
        // 正文与概览的图要读一会儿，不在这里比；图从空着到读好，两次拍到的不是同一刻。
        let faults = await themeFaults("完成窗", width: 900, height: 560) {
            let view = DoneView(result.picture, owner: owner, note: "超过单张上限，只能分段保存")
            view.buttons = [FloatingBarButton("复制", height: 32) {}]
            view.toast = .init(.failure, "没有保存：磁盘已满")
            view.page.isHidden = true; view.overview.isHidden = true
            shown.append(view)
            return view
        }
        #expect(faults == [])
        shown = []
        await rig.close()
    }
    @Test func 概览栏_预览面板_提示与跟丢的牌子() async {
        #expect(await themeFaults("概览栏", width: LongOverview.width, height: 508) {
            let view = LongOverview()
            view.imageSize = CGSize(width: 1360, height: 5264); view.visible = 2636..<3652; view.seams = [900, 1800]
            view.thumbnail = TestImage.make(width: 240, height: 928)
            return view
        } == [])
        #expect(await themeFaults("预览面板") { SidePreview { _ in } } == [])
        #expect(await themeFaults("提示") { StatusStrip(ScrollHint.repeated.strip(canUndo: true) { _ in }!) } == [])
        #expect(await themeFaults("跟丢") { LostBadge() } == [])
    }
    @Test func 成图在各主题下逐像素相同() async throws {
        let rig = try Rig(), result = try await rig.finished(to: 700)
        // 复制、交接与保存都从这里取图。
        #expect(try themeVariants {
            let image = try result.picture.image(0..<result.picture.height, for: rig.bench.ledger.host)
            defer { image.release() }
            return try image.pngData()
        } == 1)
        await rig.close()
    }
}
