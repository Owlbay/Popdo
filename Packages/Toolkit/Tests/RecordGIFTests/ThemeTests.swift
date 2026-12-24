import AppKit
@testable import RecordCommon
@testable import RecordGIF
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 动图窗换主题 {
    @Test func 选项一栏() async throws {
        let rig = try Rig(), video = try #require(await VideoFile.open(try await rig.movie()))
        #expect(await themeFaults("选项一栏", height: 300) {
            let panel = GIFPanel(video) { _ in }
            panel.size = "约 3.2 MB"
            return panel
        } == [])
    }
}
