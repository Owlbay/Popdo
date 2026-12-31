import AppKit
import Contracts
import StillCapture
import Words

/// 全应用唯一的选区中心。按 Owner 各发一份门面，在 App 的 `Selection+Registration.swift` 里登记。
@MainActor public final class SelectionCenter {
    private let capture: any StillCapture, curtain: Curtain, events: any SystemEvents
    private let liveSession: () -> ActionError?
    private let environment: SelectionEnvironment
    /// 从受理到收场都算占用，倒计时也在内。
    private var occupant: ComponentID?
    /// 正开着的选区，附属卡挂在它上面。
    private weak var current: ActiveSelection?

    public typealias EscapeRegistration = @MainActor (@escaping @MainActor () -> Void) -> Subscription?

    /// - Parameter liveSession: 实时会话占用着屏幕时返回 `.busy`，此时不新开静态采集（SES-01）。由实时采集服务接上。
    public convenience init(capture: any StillCapture, curtain: Curtain, events: any SystemEvents,
                            reserveEscape: @escaping EscapeRegistration = { _ in nil }, liveSession: @escaping () -> ActionError? = { nil }) {
        var environment = SelectionEnvironment.system
        environment.reserveEscape = reserveEscape
        self.init(capture: capture, curtain: curtain, events: events, liveSession: liveSession, environment: environment)
    }
    init(capture: any StillCapture, curtain: Curtain, events: any SystemEvents,
         liveSession: @escaping () -> ActionError? = { nil }, environment: SelectionEnvironment) {
        self.capture = capture; self.curtain = curtain; self.events = events
        self.liveSession = liveSession; self.environment = environment
    }
    public func service(for owner: Owner) -> any SelectionService { Service(center: self, owner: owner) }

    /// 能力 `.selectionAccessory` 的门面。
    public func accessories(for owner: Owner) -> any SelectionAccessories { Accessories(center: self, owner: owner) }

    private final class Accessories: SelectionAccessories {
        let center: SelectionCenter, owner: Owner
        init(center: SelectionCenter, owner: Owner) { self.center = center; self.owner = owner }
        func attach(_ card: NSView, for call: Invocation, primary: (@MainActor () -> Void)?) throws(ActionError) -> any AccessorySlot {
            try owner.checkActive()
            guard let current = center.current else { throw .stale }
            return try current.dock.attach(card, for: call, owner: owner, primary: primary)
        }
    }
    private final class Service: SelectionService {
        let center: SelectionCenter, owner: Owner
        init(center: SelectionCenter, owner: Owner) { self.center = center; self.owner = owner }
        func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
            try await center.begin(options, owner)
        }
    }

    private func begin(_ options: SelectionOptions, _ owner: Owner) async throws(ActionError) -> any SelectionSession {
        try owner.checkActive()
        if let occupant { throw .busy(occupant, nil) }
        if let busy = liveSession() { throw busy }
        try capture.checkAccess()
        occupant = owner.component
        var lift: @MainActor () -> Void = {}
        do throws(ActionError) {
            let stages = try await freeze(options, owner) { lift = curtain.draw() }
            let session = ActiveSelection(options: options, owner: owner, stages: stages, capture: capture, events: events, environment: environment) { [weak self] in
                lift()
                self?.occupant = nil; self?.current = nil
            }
            current = session
            return session
        } catch {
            lift()
            occupant = nil
            throw error
        }
    }

    /// 倒计时，再冻结全部屏幕。返回之前屏幕上只出现过倒计时窗，且已收起。
    private func freeze(_ options: SelectionOptions, _ owner: Owner, hideFloats: () -> Void) async throws(ActionError) -> [Stage] {
        let environment = environment, capture = capture, waiting = Waiting()
        let before = environment.screens()
        guard !before.isEmpty else { throw .failed(.capture, tr("没有可以截取的屏幕")) }
        var stopped: ActionError?
        func stop(_ reason: ActionError) { stopped = stopped ?? reason; waiting.wake() }
        func wait<Value: Sendable>(_ work: @escaping @MainActor () async -> Value) async throws(ActionError) -> Value {
            let value = await waiting.value(while: { stopped == nil && owner.isActive }, of: work)
            if let stopped { throw stopped }
            try owner.checkActive()
            guard let value else { throw .cancelled }
            return value
        }
        let watch = events.observe { event in
            switch event {
            case .locked, .willSleep: stop(.stale)
            case .displaysChanged: if !before.allSatisfy({ environment.isCurrent(.display($0.display)) }) { stop(.stale) }
            case .unlocked, .didWake: break
            }
        }
        defer { watch.cancel() }

        if options.delay != .none {
            let pointer = environment.pointer(), screen = before.first { $0.frame.contains(pointer) } ?? before[0]
            let panel = CountdownPanel(on: screen.frame) { stop(.cancelled) }
            defer { panel.close() }
            for left in stride(from: options.delay.rawValue, to: 1, by: -1) {
                panel.show(left)
                try await wait { await environment.sleep(.seconds(1)) }
            }
            // 倒计时窗占着键盘焦点。提前一点收起，焦点回到原应用后再冻结，画面里它才是平常的样子。
            panel.show(1)
            try await wait { await environment.sleep(.milliseconds(800)) }
            panel.close()
            try await wait { await environment.sleep(.milliseconds(200)) }
        }

        // 冻结屏幕可能耗时；选区面板出现前也能退出，迟到的帧由 Waiting 丢弃。
        let escape = options.mode == .region ? environment.reserveEscape { stop(.cancelled) } : nil
        defer { escape?.cancel() }
        let screens = environment.screens()
        guard before.allSatisfy({ old in screens.contains { $0.display == old.display } }) else { throw .stale }
        if !(try await wait { await result { () async throws(ActionError) in try await capture.canExcludeOwnWindows() } }.get()) {
            hideFloats()
            // 贴图听到幕布后各自收起，等窗口服务器真的撤掉它们；个别窗口不理会幕布时最多等半秒，不能因此截不了图。
            for _ in 0..<10 {
                try await wait { try? await Task.sleep(for: .milliseconds(50)) }
                if try await wait({ await result { () async throws(ActionError) in try await capture.canExcludeOwnWindows() } }).get() { break }
            }
        }
        let shots = try await wait { await Self.shoot(screens, options, capture) }.get()
        return try zip(screens, shots).map { screen, shot throws(ActionError) in
            // 采集前后换了分辨率：坐标已对不上，不能拿旧尺寸去裁新画面。
            guard shot.frame.image.width == screen.display.pixelWidth, shot.frame.image.height == screen.display.pixelHeight else { throw .stale }
            return Stage(screen: screen, frame: HeldFrame(shot.frame, owner: owner), candidates: shot.windows, isUnseen: environment.isUnseen)
        }
    }

    private struct Shot { var frame: CapturedFrame, windows: [WindowCandidate] }
    /// 所有屏幕同时采，任何一块失败就整体失败。
    private nonisolated static func shoot(_ screens: [SelectionScreen], _ options: SelectionOptions,
                                          _ capture: any StillCapture) async -> Result<[Shot], ActionError> {
        await withTaskGroup(of: (Int, Result<Shot, ActionError>).self) { group in
            for (index, screen) in screens.enumerated() {
                group.addTask {
                    (index, await result { () async throws(ActionError) in
                        async let windows = result { () async throws(ActionError) in options.mode == .window || options.catches ? try await capture.windows(on: screen.display) : [] }
                        let frame = try await capture.capture(.display(screen.display))
                        // 区域截图没有窗口清单也能框选，不能因此截不了图。
                        let found = await windows
                        return Shot(frame: frame, windows: try options.catches ? ((try? found.get()) ?? []) : found.get())
                    })
                }
            }
            var shots = [Shot?](repeating: nil, count: screens.count)
            for await (index, one) in group {
                switch one {
                case .success(let shot): shots[index] = shot
                case .failure(let error): group.cancelAll(); return .failure(error)
                }
            }
            return .success(shots.compactMap(\.self))
        }
    }
}

/// 冻结画面，在账本上记一条（第 7 节）。放手后像素立即归还。
@MainActor final class HeldFrame {
    private(set) var image: CGImage?
    let scale: CGFloat
    private let hold: Hold
    init(_ frame: CapturedFrame, owner: Owner) {
        image = frame.image; scale = frame.scale
        hold = owner.ledger.hold(label: tr("冻结画面 \(String(frame.image.width))×\(String(frame.image.height))"), bytes: frame.image.bytesPerRow * frame.image.height, for: owner)
    }
    func release() { image = nil; hold.release() }
}
