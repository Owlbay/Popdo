import Contracts
import CoreMedia
import Synchronization

/// 一个流到使用者之间的那一段：把宿主时钟换算成会话时间，拦下取景变了的帧，关上之后一帧不漏地丢掉。
/// 每次开始、继续各用一个新的，所以旧流迟到的帧进不了新的一段。
final class LivePipe: EngineOutput {
    struct State {
        var isOpen = true
        /// 首帧先扣在这里，等主线程核对过目标再放行。等的时候又来了新的，只留最新一张。
        var held: EngineFrame?
        /// 放行的首帧的宿主时间，会话时间从这里接着 `base` 走。放行之前什么都不送。
        var origin: CMTime?
        /// 确认过的样子。后面各段沿用，直到用户重新确认。
        var shape: EngineFrame.Shape?
        /// 送出去的最后一刻，会话时间。
        var last: CMTime
    }
    enum Event: Sendable {
        /// 首帧到了，等 `admit()`。
        case arrived(EngineFrame.Shape)
        case reframed, stopped(EngineFailure)
    }
    private let state: Mutex<State>
    private let sink: any LiveSink, base: CMTime, followsShape: Bool, report: @Sendable (Event) -> Void

    /// - Parameters:
    ///   - base: 前面几段一共录了多久。
    ///   - followsShape: 逐帧比对取景。只有窗口要比；屏幕的分辨率变化另有系统通知。
    ///   - report: 在采集队列上调用。
    init(sink: any LiveSink, base: Duration, shape: EngineFrame.Shape?, followsShape: Bool, report: @escaping @Sendable (Event) -> Void) {
        let base = CMTime(base)
        self.sink = sink; self.base = base; self.followsShape = followsShape; self.report = report
        state = Mutex(State(shape: shape, last: base))
    }
    /// 送帧也在这把锁里，所以返回之后不会再有一帧送出去。返回送到了会话时间的哪一刻。
    @discardableResult func close() -> Duration { state.withLock { $0.isOpen = false; $0.held = nil; return Duration($0.last) } }

    func frame(_ frame: EngineFrame) {
        let event = state.withLock { state -> Event? in
            guard state.isOpen else { return nil }
            if frame.status == .complete {
                if followsShape, let shape = state.shape, !frame.shape.matches(shape) { state.isOpen = false; state.held = nil; return .reframed }
                state.shape = state.shape ?? frame.shape
                if state.origin == nil {
                    defer { state.held = frame }
                    return state.held == nil ? .arrived(frame.shape) : nil
                }
            }
            send(frame, &state)
            return nil
        }
        if let event { report(event) }
    }
    /// 放行扣着的首帧，会话时间从它算起。返回 false 即已经关上，另有报告在路上。
    func admit() -> Bool {
        state.withLock { state in
            guard state.isOpen, let first = state.held else { return false }
            state.held = nil
            state.origin = first.time
            send(first, &state)
            return true
        }
    }
    private func send(_ frame: EngineFrame, _ state: inout State) {
        guard let time = place(frame.time, &state) else { return }
        sink.video(LiveFrame(buffer: frame.buffer, time: time, status: frame.status, contentRect: frame.shape.content))
    }
    func samples(_ samples: EngineSamples) {
        state.withLock { state in
            // 首帧放行之前的声音丢掉：那时还没开始算时间。
            guard state.isOpen, let time = place(samples.time, &state) else { return }
            sink.audio(LiveSamples(buffer: samples.buffer, time: time, source: samples.source))
        }
    }
    func stopped(_ failure: EngineFailure) {
        if state.withLock({ state in defer { state.isOpen = false; state.held = nil }; return state.isOpen }) { report(.stopped(failure)) }
    }
    private func place(_ time: CMTime, _ state: inout State) -> CMTime? {
        guard let origin = state.origin, time >= origin else { return nil }
        let placed = base + (time - origin)
        state.last = max(state.last, placed)
        return placed
    }
}

extension CMTime {
    init(_ duration: Duration) {
        let (seconds, attoseconds) = duration.components
        self.init(value: seconds * 1_000_000_000 + attoseconds / 1_000_000_000, timescale: 1_000_000_000)
    }
}
extension Duration {
    init(_ time: CMTime) { self = .nanoseconds(time.convertScale(1_000_000_000, method: .default).value) }
}
