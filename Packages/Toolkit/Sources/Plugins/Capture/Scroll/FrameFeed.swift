import CoreGraphics
import CoreMedia
import CoreVideo
import Dispatch
import LiveCapture
import Synchronization

/// 从画面流里挑出停稳的那几帧：收过完整帧之后，接着收到一次「没变」，或有一小会儿没有新帧。滚动途中的帧带着半截内容，比了也是错的。
/// 手里至多两张缓冲（最新的、停稳待取的），免得占住系统的缓冲池。
final class FrameFeed: LiveSink {
    /// 两个帧间隔没有新画面就算停下；一直停不下来，过这么久就说一声。
    static let quiet = DispatchTimeInterval.milliseconds(170), restless = CMTime(seconds: 2, preferredTimescale: 600)
    private struct State { var latest: ScrollFrame?, ready: ScrollFrame?, movingSince: CMTime?, count = 0, isRestless = false, hasFirst = false }
    private let state = Mutex(State()), signal: AsyncStream<Void>.Continuation
    /// 有东西可取时响一下；没取走之前的几下合成一下。
    let signals: AsyncStream<Void>
    init() { (signals, signal) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1)) }

    func video(_ frame: LiveFrame) {
        guard frame.status == .complete, let buffer = frame.buffer else { return settle(nil) }
        let (isWorth, count) = state.withLock { state -> (Bool, Int?) in
            let next = ScrollFrame(buffer: buffer, time: frame.time)
            state.count += 1
            // 第一帧就是固定的首帧，不等它停稳。
            if !state.hasFirst { state.hasFirst = true; state.ready = next; return (true, nil) }
            state.latest = next
            if state.movingSince == nil { state.movingSince = frame.time }
            guard !state.isRestless, let since = state.movingSince, frame.time - since >= Self.restless else { return (false, state.count) }
            state.isRestless = true
            return (true, state.count)
        }
        if isWorth { signal.yield() }
        if let count { DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + Self.quiet) { [weak self] in self?.settle(count) } }
    }
    func audio(_ samples: LiveSamples) {}

    /// - Parameter count: 等到时间的是第几帧之后；其间又来了新帧就不算。
    private func settle(_ count: Int?) {
        let isSettled = state.withLock { state -> Bool in
            guard count == nil || count == state.count, let latest = state.latest else { return false }
            state.ready = latest; state.latest = nil; state.movingSince = nil; state.isRestless = false
            return true
        }
        if isSettled { signal.yield() }
    }
    /// 停稳的那一帧，取走就没有了；以及是不是一直停不下来。
    func take() -> (frame: ScrollFrame?, isRestless: Bool) { state.withLock { state in defer { state.ready = nil }; return (state.ready, state.isRestless) } }
    func close() { signal.finish() }
}
extension FrameFeed {
    /// 第一帧是不是广色域。系统按那块屏幕的色彩空间给像素。
    var isWideGamut: Bool { state.withLock { ($0.ready ?? $0.latest).flatMap { CVImageBufferGetColorSpace($0.buffer)?.takeUnretainedValue().isWideGamutRGB } ?? false } }
}
