import Contracts
import MicrophoneAccess
import Words

/// 会话要用到的外界，准备与录制共用一份。
@MainActor struct LiveKit {
    var engine: any LiveEngine
    var environment: LiveEnvironment
    var events: any SystemEvents
    var permissions: any PermissionAccess
    /// 没有协调服务就没有麦克风按钮。
    var microphone: (any MicrophoneService)?
    /// 宿主没给询问窗时一律按「取消」那个按钮，也就是不录那一路。
    var prompts: (any Prompts)?

    func ask(_ question: Question) async -> String { await prompts?.ask(question).button ?? question.buttons.first { $0.role == .cancel }?.id ?? "" }
}
extension Question {
    /// 音源不可用时的询问。`refuse` 是不录这一路。
    static func sound(_ title: String, _ refuse: String, _ other: String, icon: String) -> Question {
        Question(title: title, icon: .init(icon), buttons: [.init(id: "refuse", title: refuse, role: .cancel), .init(id: "other", title: other, role: .primary)])
    }
    static var systemSoundFailed: Question { .sound(tr("系统声音无法录制"), tr("不录系统声音"), tr("重试"), icon: "speaker.slash") }
    static var microphoneFailed: Question { .sound(tr("麦克风用不了"), tr("不录麦克风"), tr("重试"), icon: "mic.slash") }
    static var microphoneDenied: Question { .sound(tr("麦克风没有权限"), tr("不录麦克风"), tr("打开系统设置"), icon: "mic.slash") }
    static func microphoneBusy(_ user: String) -> Question {
        Question(title: String(format: tr(key: .init("microphone.busy", defaultValue: "%1$@正在用麦克风", comment: "询问窗的标题，英文每个实词大写。占位是正在用的功能")), user), icon: .init("mic"), buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "refuse", title: tr("不录麦克风"), role: .primary)])
    }
}

/// 从显示取景层到开始或放弃。鼠标、按键、时钟与系统事件都排进同一条队里依次处理，「点开始」与「窗口关了」因此不会交错。
@MainActor final class LivePreparing: LivePreparation {
    /// `stop` 只为叫醒队列，原因在 `verdict`。
    private enum Step { case request(Framing.Request), tick(Int), stop }
    private let kit: LiveKit, seat: LiveSeat, plan: LivePlan, framing: Framing
    private let steps: AsyncStream<Step>, queue: AsyncStream<Step>.Continuation
    private var watches: [Subscription] = [], looking: Task<Void, Never>?, turningOn: Task<Void, Never>?
    /// 第几次倒计时；取消后迟到的滴答认得出来。
    private var turn = 0
    private var isOver = false, isAside = false
    /// 已经取消、锁屏或停用。当场记下，比队里排在前面的「开始」优先。
    private var verdict: ActionError?

    init(kit: LiveKit, seat: LiveSeat, plan: LivePlan, framing: Framing) {
        self.kit = kit; self.seat = seat; self.plan = plan; self.framing = framing
        (steps, queue) = AsyncStream.makeStream()
        seat.holder = self
        framing.send = { [weak self] in self?.received($0) }
        watches = [
            kit.events.observe { [weak self, environment = kit.environment] event in
                switch event {
                case .locked, .willSleep: self?.fail(.stale)
                case .displaysChanged: if environment.screens() != framing.screens { self?.fail(.stale) }
                case .unlocked, .didWake: break
                }
            },
            // 组件停用后可能再没有人来取结果，所以这里当场收走。
            seat.owner.onRevoke { [weak self, component = seat.owner.component] in self?.fail(.disabled(component)); self?.end() },
        ]
        seat.surface.open(framing)
        looking = Task { [weak self, environment = kit.environment] in
            while !Task.isCancelled {
                await environment.sleep(environment.check)
                guard let self, !Task.isCancelled else { return }
                if !framing.refresh() { turn += 1 }
            }
        }
    }
    private func fail(_ error: ActionError) {
        guard verdict == nil else { return }
        verdict = error
        queue.yield(.stop)
    }
    private func received(_ request: Framing.Request) {
        guard !isOver else { return }
        switch request {
        case .microphone(let device): setMicrophone(device)
        case .defaultMicrophone: setMicrophone(kit.environment.defaultMicrophone() ?? "")
        case .cancel: fail(.cancelled)
        case .start: if framing.isReady { queue.yield(.request(request)) }   // 按下的那一刻还不能开始的，不留着等能开始了再算
        default: queue.yield(.request(request))
        }
    }

    func outcome() async throws(ActionError) -> LiveOutcome {
        for await step in steps {
            if let verdict { end(); throw verdict }
            if Task.isCancelled { break }
            switch step {
            case .request(.leave(let item)):
                let target = framing.target
                end()
                return .left(item: item, target: target)
            case .request(.start):
                guard framing.isReady else { continue }
                let total = plan.countsDown ? framing.countdown.rawValue : 0
                if total == 0 { if let session = begin() { return .started(session) } } else { count(total, of: total) }
            case .request(.skip):
                if case .counting = framing.stage, let session = begin() { return .started(session) }
            case .tick(let turn):
                guard turn == self.turn, case .counting(let left, let total) = framing.stage else { continue }
                if left > 1 { count(left - 1, of: total) } else if let session = begin() { return .started(session) }
            case .request(.microphone), .request(.defaultMicrophone), .request(.cancel), .stop: break
            }
        }
        // 走到这里就是 Task 取消了。
        end()
        throw .cancelled
    }
    private func count(_ left: Int, of total: Int) {
        turn += 1
        framing.count(left, of: total)
        Task { [queue, turn, environment = kit.environment] in await environment.sleep(.seconds(1)); queue.yield(.tick(turn)) }
    }
    /// 倒计时里窗口可能刚关或变大，最后再看一眼。
    private func begin() -> ActiveLive? {
        guard framing.refresh() else { return nil }
        guard framing.refusal == nil, let target = framing.target, let place = framing.place, let geometry = framing.geometry else {
            framing.proceed()   // 录不了了：回到选择，准备条带着原因重新出现
            return nil
        }
        close()
        framing.send = { _ in }
        seat.surface.closeFraming()
        seat.surface.outline(.solid, at: place, isWindow: framing.mode == .window)
        return ActiveLive(kit: kit, seat: seat, spec: plan.frame, target: target, place: place, geometry: geometry,
                          audio: framing.audio, microphone: seat.microphone == nil ? nil : framing.microphone?.id)
    }
    /// 不再等、不再看。
    private func close() {
        isOver = true
        looking?.cancel(); turningOn?.cancel()
        watches = []
    }
    private func end() { if !isOver { close(); seat.free() } }
    var canReveal: Bool { !isOver && !isAside && verdict == nil }
    func reveal() { if canReveal { seat.surface.reveal() } }

    // MARK: 麦克风

    private func setMicrophone(_ device: String?) {
        turningOn?.cancel()
        guard let device else { seat.releaseMicrophone(); framing.microphone = nil; return }
        turningOn = Task { [weak self] in await self?.turnOn(device) }
    }
    /// 打开开关时才请求权限、才占用（VID-02）。没成就一直是关着的，准备条上看得到。
    private func turnOn(_ wanted: String) async {
        guard let service = kit.microphone else { return }
        if !kit.permissions.isGranted(.microphone) {
            if kit.permissions.wasAsked(.microphone) {
                if await ask(.microphoneDenied) == "other" { kit.permissions.openSettings(.microphone) }
                return
            }
            // 说明与系统的窗都已经问过用户，答了不允许就不再追问。
            guard await aside({ [permissions = kit.permissions] in await permissions.request(.microphone, reason: tr("录制时才收音。")) }), isLive else { return }
        }
        var found = service.devices
        while found.isEmpty {
            guard await ask(.microphoneFailed) == "other", isLive else { return }
            found = service.devices
        }
        let device = found.first { $0.id == wanted } ?? found[0]
        if seat.microphone == nil {
            do throws(ActionError) { seat.microphone = try service.acquire(as: plan.title, for: seat.session) } catch {
                if case .busy = error { _ = await ask(.microphoneBusy(service.user?.title ?? tr("别的功能"))) }
                return
            }
        }
        framing.microphone = device
    }
    private var isLive: Bool { !isOver && !Task.isCancelled }
    private func ask(_ question: Question) async -> String { await aside { [kit] in await kit.ask(question) } }
    private func aside<Value: Sendable>(_ body: @MainActor () async -> Value) async -> Value {
        isAside = true
        seat.surface.setAside(true)
        defer { isAside = false; if !isOver { seat.surface.setAside(false) } }
        return await body()
    }
}
