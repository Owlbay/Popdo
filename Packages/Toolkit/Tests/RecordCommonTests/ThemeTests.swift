import AppKit
import Contracts
import LiveCapture
import Look
@testable import RecordCommon
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 录制换主题 {
    @Test func 控制条_结果窗连同播放条与取段条() async throws {
        let rig = try WriterRig(), writer = try await rig.open()
        await rig.feed(0..<2)
        _ = try await writer.finish(at: .seconds(2))
        let player = ClipPlayer(try #require(LocalVideo(rig.url)), duration: .seconds(2))
        defer { player.close() }
        // 放在写完视频之后：画图占着主线程，一开头就画，会挤掉「一眨眼就完的不说」那条掐 300 毫秒的。
        let clock = SessionClock(elapsed: .seconds(42)), audio = LiveAudio(system: "全部应用", microphone: "话筒")
        for (name, content) in [("录制中", RecordBar.Content(.recording, clock: clock, audio: audio)), ("暂停", .init(.paused, clock: clock)), ("取景变了", .init(.reframed("窗口大小变了"), clock: clock)), ("快满了", .init(.recording, clock: clock, minutes: 2))] {
            #expect(await themeFaults(name, width: 400, height: 44) { RecordBar(content) { _ in } } == [])
        }
        func faults(_ name: String, _ foot: @escaping () -> NSView) async -> [String] {
            await themeFaults(name, width: 900, height: 530) {
                let view = ResultView(title: "视频", detail: "1240 × 760，18.4 MB", stage: NSView(), ratio: 1240.0 / 760, foot: foot())
                view.buttons = [FloatingBarButton("放弃", symbol: "trash") {}, FloatingBarButton("保存…", height: 32) {}]
                view.toast = .init(.failure, "没有保存：磁盘已满", buttons: [.init("换个位置…", isPrimary: false) {}])
                return view
            }
        }
        #expect(await faults("播放条") { PlaybackBar(player, hasAudio: true) } == [])
        #expect(await faults("取段条") { TrimBar(duration: .seconds(80)) } == [])
    }
}
