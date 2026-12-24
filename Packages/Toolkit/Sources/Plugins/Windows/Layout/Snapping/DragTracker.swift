import Contracts
import CoreGraphics

/// 跟着一次拖动：先确认真的在移动窗口，再看指针在不在热区，松手时交出去（WIN-09、WIN-10）。
/// 只读窗口列表、只画落点框，从不在拖动途中改窗口。
@MainActor final class DragTracker {
    /// 窗口位置一直没变，拖的就是文件或文字。
    static let patience = 30
    /// 在接缝同一侧停这么久才算要吸附，路过的不算（WIN-11）。
    static let dwell = Duration.milliseconds(300)

    private struct Drag {
        let window: ScreenTarget.Window, app: AppIdentity?
        /// 按下的位置，和那时窗口的矩形。
        let down: CGPoint, before: CGRect
        var stills = 0, last: PointerEvent?
        /// 确认在移动之后才有。
        var displays: DisplayLayout?
        var canResize = true
        var hit: SnapHit?, shown: CGRect?
        /// 停在哪条接缝的哪一侧，停够了没有。
        var side: Side?, hasDwelt = false
    }
    private struct Side: Equatable { let display: String, edge: HotZones.Edge }
    private enum Phase {
        case idle, pressed(CGPoint), dragging(Drag)
        /// 放弃了或取消了，等松手。
        case over
    }

    var environment: @MainActor () -> LayoutEnvironment = { .system }
    /// 这个动作现在做得了吗；做不了就不画落点。
    var accepts: @MainActor (LayoutAction) -> Bool = { _ in true }
    var onDrop: @MainActor (LayoutAction, PendingDrop) -> Void = { _, _ in }
    /// 按下或松手时发现权限没了。
    var onUntrusted: @MainActor () -> Void = {}

    private let owner: Owner
    private var settings = LayoutSettings(), phase = Phase.idle, serial = 0
    private var watch: Subscription?, kinds: Set<PointerEvent.Kind> = [], hold: Hold?
    /// 只在拖着窗口时才有。
    private var escapeWatch: Subscription?, frontWatch: Subscription?
    private var probe: Task<Void, Never>?, dwelling: Task<Void, Never>?
    init(owner: Owner) { self.owner = owner }

    // MARK: 开与关

    /// 装上监听；已经装着就只换设置。
    func start(_ settings: LayoutSettings) {
        self.settings = settings
        let wanted: Set<PointerEvent.Kind> = settings.snap == .modifier ? [.pressed, .dragged, .released, .modifiers] : [.pressed, .dragged, .released]
        guard watch == nil || kinds != wanted else { return }
        reset()
        kinds = wanted
        watch = environment().pointer.watch(wanted) { [weak self] in self?.receive($0) }
        if hold == nil { hold = owner.ledger.hold(label: "拖动吸附", for: owner) }
    }
    func stop() {
        guard watch != nil else { return }
        reset()
        watch = nil
        environment().preview.close()
        hold?.release(); hold = nil
    }
    /// 停下并等还没回来的查询。
    func finish() async {
        stop()
        await probe?.value
        probe = nil
    }
    /// 这一次不吸附了，用户照常拖完。
    func cancel() {
        if case .idle = phase { return }
        reset()
        phase = .over
    }
    private func reset() {
        if case .dragging(let drag) = phase, drag.shown != nil { environment().preview.hide() }
        phase = .idle
        serial += 1   // 还在路上的查询不再算数
        escapeWatch = nil; frontWatch = nil
        dwelling?.cancel(); dwelling = nil
    }

    // MARK: 一次拖动

    private func receive(_ event: PointerEvent) {
        switch event.kind {
        case .pressed:
            reset()
            guard environment().windows.isTrusted else { return onUntrusted() }
            phase = .pressed(event.point)
        case .dragged:
            switch phase {
            case .idle, .over: return
            case .pressed(let down): find(at: down)
            case .dragging(let drag): if drag.displays == nil { check(drag) }
            }
            judge(event)
        case .modifiers: judge(event)
        case .escape: cancel()
        case .released:
            judge(event)
            guard case .dragging(let drag) = phase, let hit = drag.hit else { return reset() }
            reset()   // 落点框先收，再动窗口
            guard environment().windows.isTrusted else { return onUntrusted() }
            onDrop(hit.action, PendingDrop(window: drag.window, display: hit.display, before: drag.before))
        }
    }
    /// 第一次拖动才看按在哪扇窗上；普通的点击什么也不查。
    private func find(at down: CGPoint) {
        let environment = environment()
        phase = .over
        guard let found = environment.windows.onScreen().first(where: { $0.layer == 0 && $0.frame.contains(down) }),
              found.window.processID != environment.ownProcess else { return }
        let app = environment.apps.identity(of: found.window.processID)
        if !settings.excludes(app) { phase = .dragging(Drag(window: found.window, app: app, down: down, before: found.frame)) }
    }
    /// 位置变了而大小没变，才是在移动窗口。只问窗口列表，不打扰对方应用。
    private func check(_ old: Drag) {
        var drag = old
        let environment = environment()
        guard let now = environment.windows.info(drag.window)?.frame, abs(now.width - drag.before.width) < 1, abs(now.height - drag.before.height) < 1 else { return cancel() }
        guard !now.origin.isClose(to: drag.before.origin) else {
            drag.stills += 1
            if drag.stills >= Self.patience { cancel() } else { phase = .dragging(drag) }
            return
        }
        drag.displays = environment.displays.layout()
        phase = .dragging(drag)
        escapeWatch = environment.pointer.watch([.escape]) { [weak self] in self?.receive($0) }
        // 拖后面的窗口时它的应用会到前台，那不算换了应用。
        frontWatch = environment.apps.onFrontChange { [weak self, app = drag.app] in if $0 != app { self?.cancel() } }
        inspect(drag.window, on: drag.displays!)
    }
    private func judge(_ event: PointerEvent) {
        guard case .dragging(var drag) = phase, let displays = drag.displays else { return }
        // 窗口跟着指针走，不必再问它在哪里。
        let current = drag.before.offsetBy(dx: event.point.x - drag.down.x, dy: event.point.y - drag.down.y)
        var hit = HotZones.hit(event.point, in: displays, settings: settings, modifiers: event.modifiers) { displays.isSeam($0, of: $1, at: event.point) }
        let side = hit.flatMap { hit in hit.seam.map { Side(display: hit.display.uuid, edge: $0) } }
        if side != drag.side {
            // 离开或越到另一块屏，都从头算。
            drag.side = side; drag.hasDwelt = false
            dwelling?.cancel(); dwelling = side == nil ? nil : dwell()
        }
        drag.last = event
        if side != nil, !drag.hasDwelt { hit = nil }
        if let action = hit?.action, !accepts(action) || !drag.canResize && action.needsResizing { hit = nil }
        let landing = hit.flatMap { Geometry.target(for: $0.action, current: current, on: $0.display, settings: settings) }
        drag.hit = landing == nil ? nil : hit
        if landing != drag.shown {
            if let landing { environment().preview.show(landing, below: drag.window) } else { environment().preview.hide() }
            drag.shown = landing
        }
        phase = .dragging(drag)
    }

    /// 指针停住就没有事件了，停够了得自己再判一次。
    private func dwell() -> Task<Void, Never> {
        let wait = environment().wait
        return Task { [weak self] in
            await wait(Self.dwell)
            guard !Task.isCancelled, let self, case .dragging(var drag) = phase, let last = drag.last else { return }
            drag.hasDwelt = true
            phase = .dragging(drag)
            judge(last)
        }
    }

    // MARK: 能不能动

    private enum Finding: Sendable { case movable, sizeFixed, notMovable, untrusted }
    /// 确认在移动之后问一次对方，结果晚到时用编号认是不是这一次。
    private func inspect(_ window: ScreenTarget.Window, on displays: DisplayLayout) {
        let environment = environment(), system = environment.windows, mine = serial, owner = owner, earlier = probe
        probe = Task { [weak self] in
            await earlier?.value
            let finding = try? await owner.run("查看窗口", work: { () -> Finding in
                do throws(WindowFault) {
                    switch Targeting.inspect(try system.inspect(window, timeout: 0.25), displays: displays) {
                    case .movable: return .movable
                    case .sizeFixed: return .sizeFixed
                    case .immovable, .notAWindow: return .notMovable
                    }
                } catch {
                    // 没来得及回应的先当它能动，松手时执行的那一步会再判。
                    switch error {
                    case .untrusted: return .untrusted
                    case .unresponsive: return .movable
                    default: return .notMovable
                    }
                }
            }, commit: { $0 })
            guard let self, let finding, serial == mine, case .dragging(var drag) = phase else { return }
            switch finding {
            case .movable: break
            case .notMovable: cancel()
            case .untrusted: cancel(); onUntrusted()
            case .sizeFixed:
                drag.canResize = false
                // 已经画出来的收掉，下一次移动按新的规则再判。
                if let action = drag.hit?.action, action.needsResizing { environment.preview.hide(); drag.hit = nil; drag.shown = nil }
                phase = .dragging(drag)
            }
        }
    }
}
