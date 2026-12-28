import AppKit
import QuartzCore

/// 一块屏的时钟。在主线程建好就交给滚动线程，下面几样只在那里用；建成时是暂停的。
///
/// 放开它没有返回值，也不会报错，所以有没有在出帧只看真的来没来过一帧。
protocol ScrollClock: AnyObject, Sendable {
    /// 这块屏占的地方，与事件的位置同一套坐标，原点在主屏左上角。
    var bounds: CGRect { get }
    /// 一帧多少秒。
    var frame: Double { get }
    /// 加进当前线程的运行循环。
    /// - Parameter tick: 每一帧的时刻，秒。
    func attach(_ tick: @escaping (Double) -> Void)
    func resume()
    func pause()
    /// 失效以后不再有帧。
    func invalidate()
}
protocol ScrollClocks: Sendable {
    /// 现在每块屏各一个。
    @MainActor func make() -> [any ScrollClock]
}

struct SystemClocks: ScrollClocks {
    @MainActor func make() -> [any ScrollClock] { NSScreen.screens.compactMap(SystemClock.init) }
}
/// `@unchecked`：建好以后只有滚动线程碰。
private final class SystemClock: ScrollClock, @unchecked Sendable {
    /// 时钟会留住它的目标，所以目标不能是时钟的主人，否则没交出去的就放不掉。
    private final class Ticker: NSObject {
        var tick: ((Double) -> Void)?
        @objc func fire(_ link: CADisplayLink) { tick?(link.timestamp) }
    }
    let bounds: CGRect, frame: Double
    private let ticker = Ticker(), link: CADisplayLink

    @MainActor init?(_ screen: NSScreen) {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
        bounds = CGDisplayBounds(id)
        frame = 1 / Double(max(screen.maximumFramesPerSecond, 1))
        link = screen.displayLink(target: ticker, selector: #selector(Ticker.fire(_:)))
        link.isPaused = true
    }
    func attach(_ tick: @escaping (Double) -> Void) {
        ticker.tick = tick
        link.add(to: .current, forMode: .common)
    }
    func resume() { link.isPaused = false }
    func pause() { link.isPaused = true }
    func invalidate() { link.invalidate(); ticker.tick = nil }
}
