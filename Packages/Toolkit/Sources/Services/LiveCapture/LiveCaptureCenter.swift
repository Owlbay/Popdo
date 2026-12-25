import Contracts
import CoreGraphics
import MicrophoneAccess
import Words

/// 全应用唯一的实时采集中心。按 Owner 各发一份门面，在 App 的 `LiveCapture+Registration.swift` 里登记。
@MainActor public final class LiveCaptureCenter {
    private let engine: any LiveEngine, environment: LiveEnvironment, makeSurface: () -> any LiveSurface
    private let events: any SystemEvents, permissions: any PermissionAccess, preferences: any Preferences
    private let microphone: (Owner) -> (any MicrophoneService)?, prompts: (Owner) -> (any Prompts)?
    private var seat: LiveSeat?
    /// 存在 `service.liveCapture`。声音不在里面：每次都从关开始（VID-02）。
    private struct Memory: Codable { var mode: LiveMode?, countdown = LiveCountdown.three }
    private lazy var memory: Memory = (try? preferences.load(Memory.self) { _, _ in throw ActionError.stale }) ?? Memory()

    /// - Parameters:
    ///   - preferences: 编号为 `service.liveCapture` 的宿主偏好。
    ///   - microphone: 按使用者领麦克风协调服务；没有登记返回 nil，准备条上就没有麦克风。
    ///   - prompts: 按使用者领询问窗；没有登记返回 nil，音源不可用时按「不录」处理。
    public convenience init(events: any SystemEvents, permissions: any PermissionAccess, preferences: any Preferences,
                            microphone: @escaping (Owner) -> (any MicrophoneService)?, prompts: @escaping (Owner) -> (any Prompts)?) {
        self.init(engine: SystemLiveEngine(), environment: .system, surface: { ScreenSurface() }, events: events, permissions: permissions,
                  preferences: preferences, microphone: microphone, prompts: prompts)
    }
    init(engine: any LiveEngine, environment: LiveEnvironment, surface: @escaping () -> any LiveSurface, events: any SystemEvents, permissions: any PermissionAccess,
         preferences: any Preferences, microphone: @escaping (Owner) -> (any MicrophoneService)?, prompts: @escaping (Owner) -> (any Prompts)?) {
        self.engine = engine; self.environment = environment; makeSurface = surface
        self.events = events; self.permissions = permissions; self.preferences = preferences; self.microphone = microphone; self.prompts = prompts
    }
    public func service(for owner: Owner) -> any LiveCaptureService { Service(center: self, owner: owner) }
    /// 现在占着屏幕的一方，准备、录制与暂停期间都有。选区据此暂缓新的静态采集。
    public var occupancy: (component: ComponentID, invocation: InvocationID)? { seat.map { ($0.owner.component, $0.session) } }

    private final class Service: LiveCaptureService {
        let center: LiveCaptureCenter, owner: Owner
        init(center: LiveCaptureCenter, owner: Owner) { self.center = center; self.owner = owner }
        func prepare(_ plan: LivePlan, for call: Invocation) async throws(ActionError) -> any LivePreparation { try center.prepare(plan, call, owner) }
        var countdown: LiveCountdown {
            get { center.memory.countdown }
            set { if owner.isActive { center.memory.countdown = newValue; center.save() } }
        }
    }
    /// 存不下只是下次不记得，不打断录制。
    private func save() { try? preferences.save(memory) }

    private func prepare(_ plan: LivePlan, _ call: Invocation, _ owner: Owner) throws(ActionError) -> any LivePreparation {
        try owner.checkActive()
        if let occupancy { throw .busy(occupancy.component, occupancy.invocation) }
        if !permissions.isGranted(.screenCapture) { throw .needsPermission(.screenCapture) }
        let screens = environment.screens()
        guard !screens.isEmpty, let first = plan.modes.first else { throw .failed(.capture, tr("没有可以录的屏幕")) }
        if let target = plan.target, environment.place(target) == nil { throw .stale }
        // 路由已经答应取消的，不再闪一下取景层。
        if Task.isCancelled { throw .cancelled }
        let kit = LiveKit(engine: engine, environment: environment, events: events, permissions: permissions,
                          microphone: plan.audio.contains(.microphone) ? microphone(owner) : nil, prompts: prompts(owner))
        let mode = memory.mode.flatMap { plan.modes.contains($0) ? $0 : nil } ?? (plan.modes.contains(.region) ? .region : first)
        let framing = Framing(plan: plan, screens: screens, mode: mode, countdown: memory.countdown, devices: kit.microphone.map { service in { service.devices } }, environment: environment)
        framing.remember = { [weak self] mode, countdown in
            guard let self else { return }
            // 只有一种方式的（长截图）不算用户选过。
            if plan.modes.count > 1 { memory.mode = mode }
            memory.countdown = countdown
            save()
        }
        let seat = LiveSeat(owner: owner, session: call.id, surface: makeSurface()) { [weak self] in self?.seat = nil }
        self.seat = seat
        return LivePreparing(kit: kit, seat: seat, plan: plan, framing: framing)
    }
}
