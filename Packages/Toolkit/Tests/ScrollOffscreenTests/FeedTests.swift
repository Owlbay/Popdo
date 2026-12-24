@testable import CaptureScroll
import CoreMedia
import LiveCapture
import Testing

@Suite struct 停稳判断 {
    private let feed = FrameFeed(), rows = Page.blank(20)
    private func send(_ time: Double, _ status: LiveFrame.Status = .complete) {
        feed.video(LiveFrame(buffer: status == .idle ? nil : Page.frame(rows).buffer, time: CMTime(seconds: time, preferredTimescale: 600), status: status))
    }
    private func taken() -> Double? { feed.take().frame.map { $0.time.seconds } }

    @Test func 首帧马上可取_取过就没有了() {
        send(0)
        #expect(taken() == 0 && taken() == nil)
    }
    @Test func 滚动途中不给_没变的一声就算停下_给最后那一帧() {
        send(0); _ = feed.take()
        for step in 1...5 { send(Double(step) * 0.03) }
        #expect(taken() == nil)
        send(0.2, .idle)
        #expect(taken() == 0.15)
        send(0.25, .idle)
        #expect(taken() == nil)   // 没有新画面就没有新的停稳
    }
    /// 有的系统停下之后什么也不送。
    @Test func 一小会儿没有新帧也算停下() async throws {
        send(0); _ = feed.take()
        send(0.03)
        let start = ContinuousClock.now
        for await _ in feed.signals where start.duration(to: .now) > .milliseconds(100) { break }
        #expect(taken() == 0.03)
    }
    @Test func 连着动两秒说一声_停下就不说了() {
        send(0); _ = feed.take()
        for step in 1...60 { send(1 + Double(step) / 30) }
        #expect(!feed.take().isRestless)
        send(3.1)
        #expect(feed.take().isRestless && taken() == nil)
        send(3.2, .idle)
        let (frame, isRestless) = feed.take()
        #expect(frame != nil && !isRestless)
    }
    /// 没取走就又停了一次，只留最新的，不越攒越多。
    @Test func 处理不过来只留最新一帧() {
        send(0)
        for step in 1...4 { send(Double(step)); send(Double(step), .idle) }
        #expect(taken() == 4 && taken() == nil)
    }
}
