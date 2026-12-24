import Foundation
import LiveCapture
import Look
@testable import RecordCommon
@testable import RecordVideo
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 录屏设置换主题 {
    @Test func 倒计时与未完成的录屏() async throws {
        let rig = try Rig(), id = try rig.library.begin(LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), FakeLiveCapture.region, hasAudio: false)
        try Data("没录完".utf8).write(to: rig.library.movie(id))
        let video = rig.bench.settingsContext(for: rig.id), bench = Bench(plugin: "record", RecordControls.self)
        _ = bench.addLiveCapture()
        let controls = bench.settingsContext(for: "record.controls")
        defer { video.close(); controls.close() }
        #expect(await themeFaults("两行设置") { Offscreen.host(CardGroup { CountdownRow(controls); UnfinishedRow(video) }, width: 588).window } == [])
    }
}
