import AppKit
import QuartzCore

/// 只在排窗期间运行。用经过的时间取样，目标应用忙时跳过迟到的帧。
struct WindowMotion: Sendable {
    let start: CGRect
    let displayID: CGDirectDisplayID
    static let duration: TimeInterval = 0.280

    /// 与预览相同的 cubic-bezier(.35, 0, .25, 1)。先求时间轴上的参数，纵轴两端速度为零。
    static func progress(_ time: Double) -> CGFloat {
        guard time > 0 else { return 0 }
        guard time < 1 else { return 1 }
        var low = 0.0, high = 1.0
        for _ in 0..<16 {
            let t = (low + high) / 2
            let x = t * (1.05 + t * (-1.35 + 1.3 * t))
            if x < time { low = t } else { high = t }
        }
        let t = (low + high) / 2
        return t * t * (3 - 2 * t)
    }

    static func frame(from start: CGRect, to end: CGRect, time: Double) -> CGRect {
        let p = progress(time)
        if p == 0 { return start }
        if p == 1 { return end }
        func point(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + ((b - a) * p).rounded() }
        let x = point(start.minX, end.minX), y = point(start.minY, end.minY)
        return CGRect(x: x, y: y, width: point(start.maxX, end.maxX) - x, height: point(start.maxY, end.maxY) - y)
    }

    /// 终点由原来的落位逻辑精确写入。显示器不在了、取消、或对方单帧响应过慢时提前结束。
    func play(to end: CGRect, stop: @Sendable () -> Bool,
              write: (CGRect, CGRect) throws(WindowFault) -> Void) async throws(WindowFault) {
        let distance = max(abs(start.minX - end.minX), abs(start.minY - end.minY), abs(start.maxX - end.maxX), abs(start.maxY - end.maxY))
        guard distance >= 8, !stop(), let clock = await WindowClock(displayID) else { return }
        defer { Task { @MainActor in clock.finish() } }
        var previous = start
        for await tick in clock.frames {
            let now = CACurrentMediaTime()
            guard !stop(), now < clock.deadline else { break }
            let rect = Self.frame(from: start, to: end, time: tick)
            guard rect != previous, rect != end else { continue }
            try write(previous, rect)
            previous = rect
            if CACurrentMediaTime() - now > 1.0 / 30 { break }
        }
    }
}

/// 每次动作跟随目标屏幕的刷新节奏。辅助功能写入在后台串行执行，只保留一个最新时刻。
@MainActor private final class WindowClock: NSObject {
    nonisolated let frames: AsyncStream<Double>
    nonisolated let deadline: CFTimeInterval
    private let output: AsyncStream<Double>.Continuation
    private var link: CADisplayLink?
    private var timeout: Task<Void, Never>?

    init?(_ displayID: CGDirectDisplayID) {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == displayID }) else { return nil }
        (frames, output) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        deadline = CACurrentMediaTime() + WindowMotion.duration
        super.init()
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        let rate = Float(screen.maximumFramesPerSecond)
        if rate > 0 { link.preferredFrameRateRange = CAFrameRateRange(minimum: min(rate, 60), maximum: rate, preferred: rate) }
        self.link = link
        link.add(to: .main, forMode: .common)
        // 屏幕休眠或拔掉时可能没有下一帧，独立的截止时间也会结束等待。
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(WindowMotion.duration)) } catch { return }
            self?.finish()
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let remaining = deadline - link.timestamp
        guard remaining > 0 else { return finish() }
        output.yield(1 - remaining / WindowMotion.duration)
    }
    func finish() {
        link?.invalidate()
        link = nil
        timeout?.cancel()
        timeout = nil
        output.finish()
    }
}
