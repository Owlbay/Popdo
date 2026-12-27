import AppKit
import Contracts
import CoreMedia
import CoreVideo
import LiveCapture

/// 实时采集替身：测试扮演用户与系统。默认停在准备条上，等 `begin()`、`cancel()` 或 `leave(_:)`；
/// 设了 `answer` 就自动作答。不显示窗口、不采屏、不要权限。
@MainActor public final class FakeLiveCapture {
    /// 准备条上的一次等待怎样结束。
    public enum Answer { case start(ScreenTarget, LiveAudio), leave(String), fail(ActionError) }
    /// 设了就不停在准备条上。
    public var answer: Answer?
    /// 下一次 `prepare` 抛出它。
    public var nextError: ActionError?
    /// 下一个会话的 `start` 抛出它，会话随即结束。
    public var nextStartError: ActionError?
    /// 与 `nextStartError` 一起设：那个会话的 `fault`。
    public var nextStartFault: LiveFault?
    /// 之后的会话 `start` 时送的首帧；不设就是一块纯色。
    public var firstFrame: CVPixelBuffer?
    /// 之后的会话 `start` 停在首帧之前，等 `arrive()`；停下会话也会放开它。
    public var holdsStart = false
    public var countdown = LiveCountdown.three
    public private(set) var plans: [LivePlan] = []
    /// 还停在准备条上。
    public var isPreparing: Bool { preparation != nil }
    /// 准备条正让开给授权或询问的窗。
    public var isAside = false
    /// 准备条被带回来几次。
    public private(set) var reveals = 0
    /// 最近一个会话；结束后仍留着供查看。
    public private(set) var session: FakeLiveSession?
    /// 占着席位的一方，接到 `Composition.liveOccupancy` 的位置上。
    public private(set) var occupancy: (component: ComponentID, invocation: InvocationID)?
    fileprivate var preparation: Preparation?
    public static let display = ScreenTarget.Display(id: 1, uuid: "TEST", pixelWidth: 200, pixelHeight: 100, scale: 2)
    public static let region = ScreenTarget.region(CGRect(x: 0, y: 0, width: 120, height: 80), on: display)
    public init() {}

    public func service(for owner: Owner) -> any LiveCaptureService { Door(fake: self, owner: owner) }
    fileprivate func prepare(_ plan: LivePlan, _ call: Invocation, _ owner: Owner) throws(ActionError) -> any LivePreparation {
        try owner.checkActive()
        if let error = nextError { nextError = nil; throw error }
        if let occupancy { throw .busy(occupancy.component, occupancy.invocation) }
        plans.append(plan)
        occupancy = (owner.component, call.id)
        let preparation = Preparation(fake: self, owner: owner, plan: plan)
        self.preparation = preparation
        if let answer { reply(answer) }
        return preparation
    }
    private func reply(_ answer: Answer) {
        guard let preparation else { return }
        self.preparation = nil
        switch answer {
        case .start(let target, let audio):
            let session = FakeLiveSession(target: target, audio: audio, frame: preparation.plan.frame, firstFrame: firstFrame, startError: nextStartError, startFault: nextStartFault, isHeld: holdsStart, owner: preparation.owner) { [weak self] in self?.occupancy = nil }
            nextStartError = nil; nextStartFault = nil
            self.session = session
            preparation.resolve(.success(.started(session)))
        case .leave(let item): occupancy = nil; preparation.resolve(.success(.left(item: item, target: preparation.plan.target)))
        case .fail(let error): occupancy = nil; preparation.resolve(.failure(error))
        }
    }
    // 用户动作

    /// 点「开始」并走完倒计时。不给目标就用 `plan.target`，再没有就是 `FakeLiveCapture.region`。
    public func begin(_ target: ScreenTarget? = nil, audio: LiveAudio = LiveAudio()) { reply(.start(target ?? preparation?.plan.target ?? Self.region, audio)) }
    /// 点准备条上使用者的项。
    public func leave(_ item: String) { reply(.leave(item)) }
    /// Esc 或 ×。
    public func cancel() { reply(.fail(.cancelled)) }

    fileprivate final class Preparation: LivePreparation {
        weak var fake: FakeLiveCapture?
        let owner: Owner, plan: LivePlan
        private var result: Result<LiveOutcome, ActionError>?, waiter: CheckedContinuation<Void, Never>?, revoked: Subscription?
        init(fake: FakeLiveCapture, owner: Owner, plan: LivePlan) {
            self.fake = fake; self.owner = owner; self.plan = plan
            revoked = owner.onRevoke { [weak self] in self?.abandon() }
        }
        func resolve(_ result: Result<LiveOutcome, ActionError>) {
            if self.result == nil { self.result = result }
            revoked = nil
            waiter?.resume(); waiter = nil
        }
        var canReveal: Bool { fake.map { $0.preparation === self && !$0.isAside } ?? false }
        func reveal() { if canReveal { fake?.reveals += 1 } }
        private func abandon() { if fake?.preparation === self { fake?.cancel() } }
        func outcome() async throws(ActionError) -> LiveOutcome {
            await withTaskCancellationHandler {
                await withCheckedContinuation { if result == nil { waiter = $0 } else { $0.resume() } }
            } onCancel: { Task { @MainActor in self.abandon() } }
            return try result!.get()
        }
    }
    private final class Door: LiveCaptureService {
        let fake: FakeLiveCapture, owner: Owner
        init(fake: FakeLiveCapture, owner: Owner) { self.fake = fake; self.owner = owner }
        func prepare(_ plan: LivePlan, for call: Invocation) async throws(ActionError) -> any LivePreparation { try fake.prepare(plan, call, owner) }
        var countdown: LiveCountdown { get { fake.countdown } set { fake.countdown = newValue } }
    }
}

/// 可脚本化的会话。帧由测试用 `send` 送，时间由测试给；`clock` 跟着最后一帧走。
@MainActor public final class FakeLiveSession: LiveSession {
    public let target: ScreenTarget, geometry: LiveGeometry
    public private(set) var audio: LiveAudio
    public private(set) var state = LiveState.ready { didSet { if state != oldValue { changes.send() } } }
    public private(set) var clock = SessionClock()
    public let changes = ChangeSignal()
    public private(set) var fault: LiveFault?
    /// `resume` 时假装取景已经变了。
    public var framingChanged = false
    /// `reconfirm` 的答复。
    public var confirms = true
    /// 贴着的控制条与最近一次的黄框样子。
    public private(set) var attached: (view: NSView, anchor: LiveAnchor)?
    public private(set) var frameStyle = LiveFrameStyle.solid
    public private(set) var reveals = 0
    /// `stop()` 叫过几次；收尾只有一次。
    public private(set) var stops = 0
    /// `start` 停在首帧之前。
    public var isStarting: Bool { starting != nil }
    private let format: OSType, firstFrame: CVPixelBuffer?, startError: ActionError?, startFault: LiveFault?, isHeld: Bool, onEnd: () -> Void
    private var starting: CheckedContinuation<Void, Never>?
    private var sink: (any LiveSink)?, ending: LiveEnding?, waiters: [CheckedContinuation<LiveEnding, Never>] = [], revoked: Subscription?
    fileprivate init(target: ScreenTarget, audio: LiveAudio, frame: LiveFrameSpec, firstFrame: CVPixelBuffer?, startError: ActionError?, startFault: LiveFault?, isHeld: Bool, owner: Owner, onEnd: @escaping () -> Void) {
        self.target = target; self.audio = audio; self.firstFrame = firstFrame; self.startError = startError; self.startFault = startFault; self.isHeld = isHeld; self.onEnd = onEnd
        format = frame.pixelFormat == .bgra ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let (width, height, scale): (Int, Int, CGFloat) = switch target {
        case .display(let display): (display.pixelWidth, display.pixelHeight, display.scale)
        case .region(let rect, let display): (Int(rect.width), Int(rect.height), display.scale)
        case .window: (120, 80, 2)
        }
        geometry = LiveGeometry(width: width & ~1, height: height & ~1, scale: scale, fps: frame.fps)
        revoked = owner.onRevoke { [weak self] in self?.end(.ownerDeactivated) }
    }
    /// 与正式实现一样，返回前已送过首帧。
    public func start(delivering sink: any LiveSink) async throws(ActionError) {
        guard state == .ready, self.sink == nil else { throw .stale }
        if let startError { fault = startFault; end(.failed("没有开始")); throw startError }
        self.sink = sink
        if isHeld { await withCheckedContinuation { starting = $0 } }
        guard ending == nil else { throw .stale }
        run()
        send(firstFrame, at: 0)
    }
    /// 首帧到了。
    public func arrive() { starting?.resume(); starting = nil }
    public func pause() async { if state == .running { halt(.byUser) } }
    public func resume() async throws(ActionError) {
        guard case .paused(let why) = state else { if state == .running { return }; throw .stale }
        if framingChanged || why == .framingChanged { state = .paused(.framingChanged); throw .stale }
        run()
    }
    public func reconfirm() async -> Bool {
        guard case .paused = state, confirms else { return false }
        framingChanged = false
        run()
        return true
    }
    public func attach(_ view: NSView, at anchor: LiveAnchor) { if ending == nil { attached = (view, anchor) } }
    public func setFrame(_ style: LiveFrameStyle) { if ending == nil { frameStyle = style } }
    public func reveal() { if ending == nil { reveals += 1 } }
    @discardableResult public func stop() async -> LiveEnding { stops += 1; end(.stopped); return ending! }
    public func ended() async -> LiveEnding { if let ending { return ending }; return await withCheckedContinuation { waiters.append($0) } }

    private func run() { clock.runningSince = .now; state = .running }
    private func halt(_ why: LivePause) { clock.runningSince = nil; state = .paused(why) }

    // 系统动作

    /// 送一帧。`seconds` 是会话时间；没在录时送不出去，返回 false。
    @discardableResult public func send(_ buffer: CVPixelBuffer? = nil, at seconds: Double, status: LiveFrame.Status = .complete) -> Bool {
        guard state == .running, let sink else { return false }
        clock = SessionClock(elapsed: .seconds(max(seconds, clock.elapsed.seconds)), runningSince: .now)
        let pixels = status == .idle ? nil : buffer ?? Self.pixels(width: geometry.width, height: geometry.height, format: format)
        sink.video(LiveFrame(buffer: pixels, time: CMTime(seconds: seconds, preferredTimescale: 600), status: status,
                             contentRect: CGRect(x: 0, y: 0, width: CGFloat(geometry.width) / geometry.scale, height: CGFloat(geometry.height) / geometry.scale)))
        return true
    }
    @discardableResult public func send(_ samples: LiveSamples) -> Bool {
        guard state == .running, let sink else { return false }
        sink.audio(samples)
        return true
    }
    /// 取景变了：停在 `.paused(.framingChanged)`。
    public func changeFraming() { if state == .running { framingChanged = true; halt(.framingChanged) } }
    /// 被动结束，如 `.locked`、`.targetClosed`。只有第一次算数。
    public func end(_ reason: LiveEnding.Reason) {
        guard ending == nil else { return }
        let ending = LiveEnding(reason, elapsed: clock.elapsed)
        self.ending = ending
        clock.runningSince = nil; sink = nil; attached = nil; revoked = nil
        onEnd()
        state = .ended(reason)
        waiters.forEach { $0.resume(returning: ending) }; waiters = []
        arrive()
    }
    /// 一块纯色的缓冲。
    public nonisolated static func pixels(width: Int, height: Int, format: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return buffer!
    }
}
extension Duration { fileprivate var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 } }
