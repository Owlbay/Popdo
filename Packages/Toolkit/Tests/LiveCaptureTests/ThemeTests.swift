import Contracts
import CoreGraphics
@testable import LiveCapture
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 取景层换主题 {
    @Test func 压暗_准备条与牌子() async throws {
        let studio = Studio()
        studio.screens = [Studio.screen(name: "内建显示器", width: 2400, height: 1440)]
        studio.permissions.granted.insert(.microphone)
        let region = ScreenTarget.region(CGRect(x: 400, y: 320, width: 1200, height: 720), on: studio.screens[0].display)
        let items: [LiveBarItem] = [.segment(label: "输出", options: [.init(id: "video", title: "视频"), .init(id: "gif", title: "动图")], selected: "video"), .button(id: "open", title: "打开视频…", symbol: "film")]
        let result = studio.waiting(try await studio.prepare(Studio.plan(target: region, countsDown: true, items: items)))
        #expect(await themeFaults("取景层", width: 1200, height: 720) { FramingView(studio.framing, screen: 0) } == [])
        studio.framing.send(.cancel)
        #expect(await result.value.failure == .cancelled)
    }
    @Test func 倒计时() async { #expect(await themeFaults("倒计时") { CountPill(skip: {}, cancel: {}) } == []) }
}
