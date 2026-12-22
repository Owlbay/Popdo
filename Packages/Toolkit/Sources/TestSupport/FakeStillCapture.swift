import Contracts
import CoreGraphics
import StillCapture
import Synchronization

/// 采集替身：画面是合成位图，全程不碰真实屏幕。可以报错、卡住，并记下采过什么。
public final class FakeStillCapture: StillCapture {
    public struct State: Sendable {
        public var error: ActionError?
        /// 未授权：连倒计时都不该开始。
        public var accessError: ActionError?
        /// 过滤器排除不掉本应用的窗口，要靠幕布。
        public var canExclude = true
        /// 头几次先答排除不掉，模拟浮窗迟迟没有真的撤下。
        public var exclusionMisses = 0
        /// 整屏画面，不写就按屏幕尺寸给 `TestImage`。
        public var displayFrame: CapturedFrame?
        public var windows: [WindowCandidate] = []
        /// 窗口编号 → 采到的画面，没写的给 `TestImage`。
        public var windowFrames: [CGWindowID: CapturedFrame] = [:]
        /// 已关闭的窗口，采它抛 `.stale`。
        public var closed: Set<CGWindowID> = []
        public var captured: [ScreenTarget] = []
        /// 采集开始时停在这里，模拟系统迟迟不返回。
        public var gate: Gate?
        /// 每次采集前执行，可查看那一刻的状态。
        public var onCapture: @MainActor @Sendable () -> Void = {}
    }
    private let state: Mutex<State>
    public init(error: ActionError? = nil) { state = Mutex(State(error: error)) }
    public var now: State { state.withLock { $0 } }
    public func set(_ change: (inout sending State) -> Void) { state.withLock { change(&$0) } }

    public func checkAccess() throws(ActionError) { if let error = now.accessError { throw error } }
    public func canExcludeOwnWindows() async throws(ActionError) -> Bool {
        state.withLock {
            if $0.exclusionMisses > 0 { $0.exclusionMisses -= 1; return false }
            return $0.canExclude
        }
    }
    public func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate] {
        if let error = now.error { throw error }
        return now.windows
    }
    public func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame {
        let state = now
        await state.onCapture()
        self.state.withLock { $0.captured.append(target) }
        await state.gate?.wait()
        if let error = state.error { throw error }
        switch target {
        case .display(let display), .region(_, let display):
            return state.displayFrame ?? CapturedFrame(image: TestImage.make(width: display.pixelWidth, height: display.pixelHeight), scale: display.scale)
        case .window(let window):
            if now.closed.contains(window.number) { throw .stale }
            return state.windowFrames[window.number] ?? CapturedFrame(image: TestImage.make(), scale: 2)
        }
    }
}
