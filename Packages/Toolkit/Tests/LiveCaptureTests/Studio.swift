import AppKit
import Contracts
import CoreMedia
import CoreVideo
@testable import LiveCapture
import MicrophoneAccess
import Synchronization
import Testing
import ToolkitTestSupport

/// 按脚本送帧的引擎，不碰屏幕。
final class FakeEngine: LiveEngine {
    struct Take: Sendable {
        var target: ScreenTarget, config: EngineConfig, output: any EngineOutput, stream: FakeStream
    }
    struct State {
        /// 依次用掉；用完即成功。
        var failures: [EngineFailure] = []
        /// 建流时停在这里。
        var gate: Gate?
        /// 停流时停在这里。
        var stopGate: Gate?
        /// 开成后自动送首帧。
        var sendsFirstFrame = true
        var takes: [Take] = []
        /// 建流与停流的先后。
        var log: [String] = []
    }
    let state = Mutex(State())
    var takes: [Take] { state.withLock { $0.takes } }
    var last: Take { takes.last! }
    var log: [String] { state.withLock { $0.log } }
    /// 宿主时钟，单位秒。测试往前拨。
    let clock = Mutex(100.0)
    static let shape = EngineFrame.Shape(content: CGRect(x: 0, y: 0, width: 60, height: 40), scale: 1)

    func start(_ target: ScreenTarget, _ config: EngineConfig, output: any EngineOutput) async throws(EngineFailure) -> any EngineStream {
        state.withLock { $0.log.append("建流") }
        await state.withLock { $0.gate }?.wait()
        if let failure = state.withLock({ $0.failures.isEmpty ? nil : $0.failures.removeFirst() }) { throw failure }
        let stream = FakeStream { [self] in await state.withLock { $0.stopGate }?.wait(); state.withLock { $0.log.append("停流") } }
        let sends = state.withLock { $0.takes.append(Take(target: target, config: config, output: output, stream: stream)); return $0.sendsFirstFrame }
        if sends { frame() }
        return stream
    }
    /// 从最近一个流送一帧，时间是现在。
    func frame(_ status: LiveFrame.Status = .complete, shape: EngineFrame.Shape = FakeEngine.shape, from index: Int? = nil) {
        let all = takes, now = clock.withLock { $0 }
        (index.map { all[$0] } ?? all.last!).output.frame(EngineFrame(buffer: nil, time: CMTime(seconds: now, preferredTimescale: 1000), status: status, shape: shape))
    }
    func sound(_ source: LiveSource, from index: Int? = nil) {
        let all = takes
        (index.map { all[$0] } ?? all.last!).output.samples(EngineSamples(buffer: Sound.empty, time: CMTime(seconds: clock.withLock { $0 }, preferredTimescale: 1000), source: source))
    }
}
final class FakeStream: EngineStream {
    private let onStop: @Sendable () async -> Void
    init(onStop: @escaping @Sendable () async -> Void) { self.onStop = onStop }
    func stop() async { await onStop() }
}
enum Sound {
    static var empty: CMSampleBuffer {
        var buffer: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil, sampleCount: 0,
                             sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &buffer)
        return buffer!
    }
}
/// 收帧的一方，只记时间。
final class Tape: LiveSink {
    let frames = Mutex<[(time: Double, status: LiveFrame.Status)]>([]), sounds = Mutex<[(time: Double, source: LiveSource)]>([])
    func video(_ frame: LiveFrame) { frames.withLock { $0.append((frame.time.seconds, frame.status)) } }
    func audio(_ samples: LiveSamples) { sounds.withLock { $0.append((samples.time.seconds, samples.source)) } }
    /// 收到的声音各在什么时间。
    var heard: [Double] { sounds.withLock { $0.map(\.time) } }
    var times: [Double] { frames.withLock { $0.map { ($0.time * 1000).rounded() / 1000 } } }
}

/// 只记调用的屏幕。
@MainActor final class HeadlessSurface: LiveSurface {
    private(set) var framing: Framing?, isAside = false, isClosed = false
    private(set) var outlines: [(style: LiveFrameStyle, place: LivePlace, isWindow: Bool)] = []
    private(set) var attached: (view: NSView, anchor: LiveAnchor)?, reveals = 0
    /// 给用户看过的尺寸，与等着的答复。
    private(set) var confirming: [String] = []
    private var answer: CheckedContinuation<Bool, Never>?
    func open(_ framing: Framing) { self.framing = framing }
    func setAside(_ isAside: Bool) { self.isAside = isAside }
    func closeFraming() { framing = nil }
    func outline(_ style: LiveFrameStyle, at place: LivePlace, isWindow: Bool) { outlines.append((style, place, isWindow)) }
    func attach(_ view: NSView, at anchor: LiveAnchor) { attached = (view, anchor) }
    func reveal() { reveals += 1 }
    func confirm(_ size: String) async -> Bool { confirming.append(size); return await withCheckedContinuation { answer = $0 } }
    func reply(_ value: Bool) { answer?.resume(returning: value); answer = nil }
    func close() { framing = nil; attached = nil; isClosed = true; reply(false) }
}

/// 一间假的录制间：屏幕、窗口、时钟、麦克风与用户都由测试摆布。闭包强引用自己：没停掉的会话过后还会回来问它，随测试进程一起走。
@MainActor final class Studio {
    let engine = FakeEngine(), events = FakeSystemEvents(), permissions = FakePermissions(), prompts = FakePrompts(), ledger = Ledger(), preferences: MemoryPreferences
    let owner: Owner, microphone: MicrophoneCenter
    static let mic = MicrophoneDevice(id: "mic", name: "内建麦克风"), other = MicrophoneDevice(id: "usb", name: "外接麦克风")
    var devices = [Studio.other, Studio.mic]
    var screens = [Studio.screen()]
    /// 由前到后。
    var windows = [Studio.window(7, CGRect(x: 40, y: 20, width: 120, height: 80)), Studio.window(8, CGRect(x: 0, y: 0, width: 180, height: 90), app: "备忘录")]
    /// 窗口在哪块屏上；没写的在第一块。
    var homes: [CGWindowID: Int] = [:]
    var pointer = CGPoint(x: 10, y: 10)
    var now = ContinuousClock.now
    private(set) var ticks: [Gate] = [], looks: [Gate] = []
    private(set) var said: [String] = []
    private(set) var surfaces: [HeadlessSurface] = []
    var surface: HeadlessSurface { surfaces.last! }
    var framing: Framing { surface.framing! }
    private(set) var center: LiveCaptureCenter!, environment: LiveEnvironment!

    init(preferences: MemoryPreferences = MemoryPreferences(), hasMicrophone: Bool = true) {
        self.preferences = preferences
        owner = Owner(component: "test.record", ledger: ledger)
        var list: () -> [MicrophoneDevice] = { [] }
        microphone = MicrophoneCenter(reveal: { _ in }, devices: { list() })
        permissions.granted = [.screenCapture]
        let environment = LiveEnvironment(
            screens: { [self] in screens }, windows: { [self] screen in screen == screens.first ? windows : [] },
            place: { [self] in place($0) }, pointer: { [self] in pointer }, defaultMicrophone: { "mic" },
            sleep: { [self] in
                let gate = Gate()
                if $0 == .seconds(1) { ticks.append(gate) } else { looks.append(gate) }
                await gate.wait()
            },
            check: .milliseconds(250), now: { [self] in now }, announce: { [self] in said.append($0) })
        self.environment = environment
        center = LiveCaptureCenter(engine: engine, environment: environment, surface: { [self] in let new = HeadlessSurface(); surfaces.append(new); return new },
                                   events: events, permissions: permissions, preferences: preferences,
                                   microphone: { [self] in hasMicrophone ? microphone.service(for: $0) : nil }, prompts: { [self] in prompts.service(for: $0) })
        list = { [self] in devices }
    }
    static func screen(_ id: CGDirectDisplayID = 1, name: String = "内建显示器", width: Int = 200, height: Int = 100, scale: CGFloat = 2, x: CGFloat = 0) -> LiveScreen {
        LiveScreen(display: .init(id: id, uuid: "屏\(id)", pixelWidth: width, pixelHeight: height, scale: scale), name: name,
                   frame: CGRect(x: x, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale))
    }
    static func window(_ number: CGWindowID, _ frame: CGRect, app: String = "终端") -> LiveWindow { LiveWindow(window: .init(number: number, processID: 1), app: app, frame: frame) }
    private func place(_ target: ScreenTarget) -> LivePlace? {
        switch target {
        case .display(let display): screens.first { $0.display == display }.map { LivePlace(screen: $0, rect: $0.limit) }
        case .region(let rect, let display): screens.first { $0.display == display }.map { LivePlace(screen: $0, rect: rect) }
        case .window(let window): windows.first { $0.window == window }.map { LivePlace(screen: screens[homes[window.number] ?? 0], rect: $0.frame) }
        }
    }
    static func plan(_ title: String = "录屏", target: ScreenTarget? = nil, audio: Set<LiveSource> = [.system, .microphone], countsDown: Bool = false,
                     modes: [LiveMode] = LiveMode.allCases, items: [LiveBarItem] = [], note: String? = nil, longest: Int? = nil,
                     refusal: @escaping @MainActor @Sendable (LiveGeometry) -> String? = { _ in nil }) -> LivePlan {
        LivePlan(title: title, modes: modes, target: target, audio: audio, countsDown: countsDown, frame: LiveFrameSpec(fps: 30, maxLongEdge: longest), items: items, note: note, refusal: refusal)
    }
    var region: ScreenTarget { .region(CGRect(x: 20, y: 10, width: 120, height: 80), on: screens[0].display) }
    var window: ScreenTarget { .window(windows[0].window) }

    // MARK: 用户与系统

    func prepare(_ plan: LivePlan, for call: Invocation = Invocation(action: "record", source: .menu), as owner: Owner? = nil) async throws(ActionError) -> any LivePreparation {
        try await center.service(for: owner ?? self.owner).prepare(plan, for: call)
    }
    /// 等在准备条上的一次。
    func waiting(_ preparation: any LivePreparation) -> Task<Result<LiveOutcome, ActionError>, Never> {
        Task { do throws(ActionError) { return .success(try await preparation.outcome()) } catch { return .failure(error) } }
    }
    /// 走到「就绪」。`mic` 打开麦克风，`system` 打开系统声音。
    func ready(_ target: ScreenTarget? = nil, mic: Bool = false, system: Bool = false) async throws -> any LiveSession {
        let preparation = try await prepare(Self.plan(target: target ?? region))
        if system { framing.system = true }
        if mic {
            permissions.granted.insert(.microphone)
            framing.send(.defaultMicrophone)
            #expect(await eventually { self.framing.microphone != nil })
        }
        framing.send(.start)
        guard case .started(let session) = try await preparation.outcome() else { throw ActionError.stale }
        return session
    }
    /// 开始录，首帧已送到。
    func running(_ target: ScreenTarget? = nil, mic: Bool = false, system: Bool = false) async throws -> (session: any LiveSession, tape: Tape) {
        let session = try await ready(target, mic: mic, system: system), tape = Tape()
        try await session.start(delivering: tape)
        return (session, tape)
    }
    /// 让主线程上排着的事都走完。只用来断言「没有发生」。
    func settle() async { for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(2)); for _ in 0..<50 { await Task.yield() } } }
    /// 时间往前走。
    func pass(_ seconds: Double) { now += .seconds(seconds); engine.clock.withLock { $0 += seconds } }
    /// 到点看一眼目标。
    func look() async {
        #expect(await eventually { !self.looks.isEmpty })
        let gates = looks
        looks = []
        gates.forEach { $0.open() }
        #expect(await eventually { !self.looks.isEmpty || self.center.occupancy == nil })
    }
    /// 有人在等下一次核对目标。
    var isLooking: Bool { !looks.isEmpty }
    var microphoneUser: MicrophoneUser? { microphone.service(for: ledger.host).user }
    /// 没有席位、没有占用、没有窗口、没有订阅。
    var isClean: Bool { center.occupancy == nil && ledger.entries().isEmpty && surfaces.allSatisfy(\.isClosed) && events.observerCount == 0 }
}
extension Result where Failure == ActionError {
    var failure: ActionError? { if case .failure(let error) = self { error } else { nil } }
}
/// 抛出的 `ActionError`；没抛返回 nil。
@MainActor func thrown(_ body: () async throws -> Void) async -> ActionError? {
    do { try await body(); return nil } catch { return error as? ActionError ?? .failed(.internalError, "\(error)") }
}
