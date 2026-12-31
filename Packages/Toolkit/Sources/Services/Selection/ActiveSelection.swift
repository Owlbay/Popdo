import AppKit
import Contracts
import StillCapture
import Words

/// 一块屏幕上的冻结画面与盖在上面的窗口。
@MainActor final class Stage {
    let screen: SelectionScreen
    /// 用户在另一块屏幕定下选区后为 nil。
    fileprivate(set) var frame: HeldFrame?
    fileprivate var candidates: [WindowCandidate]
    let panel: OverlayPanel
    var view: OverlayView { panel.overlay }
    /// 程序坞和菜单栏不在候选清单里，指向它们时不能穿透到后面的窗口。
    fileprivate func window(at point: CGPoint) -> WindowCandidate? {
        guard screen.windowArea.contains(point) else { return nil }
        return candidates.first { $0.frame.contains(point) }
    }
    /// 系统设置里写的显示器名。
    let name: String?
    init(screen: SelectionScreen, frame: HeldFrame, candidates: [WindowCandidate], isUnseen: Bool) {
        self.screen = screen; self.frame = frame; self.candidates = candidates
        panel = OverlayPanel(screen: screen, picture: frame.image, isUnseen: isUnseen)
        name = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == screen.display.id }?.localizedName
    }
}

/// 一次选区：输入怎样改变选区、谁在等结果、何时收场。画面只是 `scene(of:)` 的呈现。
@MainActor final class ActiveSelection: SelectionSession {
    /// 只会从 open 走出去一次。按 Esc 与断屏、锁屏一样当场收场，不等调用方，也不会被后来的回车盖掉。
    private enum Phase { case open, lost, cancelled, closed }
    private enum Choice: Equatable { case region(CGRect), window(WindowCandidate), display }
    private enum Drag {
        case new(from: CGPoint, now: Geometry.Adjusted?)
        case adjust(Geometry.Grip, CGRect, from: CGPoint)
        /// 点选窗口或屏幕，按下即选定，松手才算完。
        case click
    }
    enum Hint: Equatable {
        case region, caught, window, noWindow, keys, edge, oneScreen, windowClosed
        var text: Words {
            switch self {
            case .region: Words(main: tr("拖动框选"), detail: tr("Esc 取消"))
            case .caught: Words(main: tr("点按选中 · 拖动框选"), detail: tr("滚轮换大小 · Esc 取消"))
            case .window: Words(main: tr("点按窗口"), detail: tr("Esc 取消"))
            case .noWindow: Words(main: tr("没有可截的窗口"), detail: tr("Esc 取消"))
            case .keys: Words(main: tr("方向键移动 · ⌥ 调整大小 · ⇧ 每次 10 像素"))
            case .edge: Words(main: tr("已到屏幕边缘"))
            case .oneScreen: Words(main: tr("一次只能选一块屏幕"))
            case .windowClosed: Words(main: tr("窗口已关闭"), detail: tr("点按窗口重选"))
            }
        }
        var isEdge: Bool { self == .edge || self == .oneScreen }
    }

    let changes = ChangeSignal()
    private let options: SelectionOptions, owner: Owner
    private let capture: any StillCapture, environment: SelectionEnvironment
    private var onEnd: (@MainActor () -> Void)?
    private var phase = Phase.open
    private(set) var stages: [Stage]

    private var choice: Choice?
    /// 选中目标所在的屏幕。
    private var active: Stage?
    private var drag: Drag?
    /// 指针或键盘最后所在的屏幕，与该屏像素坐标。
    private var spot: (stage: Stage, point: CGPoint)
    private var hovered: (stage: Stage, window: WindowCandidate)?
    /// 区域模式里圈出的窗口或控件，点一下就选中。`levels` 由小到大，最后一层是整扇窗口。
    private struct Catch {
        var stage: Stage, window: WindowCandidate, levels: [CGRect], index = 0
        /// 用滚轮挑过大小：指针还在这块里就不再换。
        var isPinned = false
        var rect: CGRect { levels[index] }
    }
    private var caught: Catch?
    /// 正在问控件位置。同时只问一个，问的时候指针又动了，问完再问最新的。
    private var lookup: Task<Void, Never>?
    private var isLookupStale = false
    /// 高亮是用方向键移过去的，而不是指针恰好停在那里。
    private var isKeyboardHover = false
    private var hint: (stage: Stage, hint: Hint)?
    private var loupe: CGPoint?
    /// 使用方要说的话。跟着 `spot` 走，不记在哪块屏。
    private var notice: String?
    private var noticeEnd: Task<Void, Never>?
    private(set) var toolbar: ToolbarContainer?
    /// 内容版本与附属卡。
    private(set) lazy var dock = AccessoryDock { [weak self] in self?.toolbar?.card = $0 }
    /// `dock.version` 说的是哪个目标。
    private var followed: ScreenTarget?

    private let waiting = Waiting()
    /// 已确认、还没被 `confirmed()` 取走。
    private var isConfirmed = false
    private var asides: Set<UUID> = []
    private var escape: Subscription?
    private var watch: Subscription?
    private var shot: WindowShot?
    private var windowWatch: Task<Void, Never>?

    init(options: SelectionOptions, owner: Owner, stages: [Stage], capture: any StillCapture, events: any SystemEvents,
         environment: SelectionEnvironment, onEnd: @escaping @MainActor () -> Void) {
        self.options = options; self.owner = owner; self.stages = stages
        self.capture = capture; self.environment = environment; self.onEnd = onEnd
        let pointer = environment.pointer(), stage = stages.first { $0.screen.frame.contains(pointer) } ?? stages[0]
        spot = (stage, stage.view.pixel(at: CGPoint(x: pointer.x - stage.screen.frame.minX, y: stage.screen.frame.maxY - pointer.y)))
        for stage in stages { stage.view.send = { [weak self, weak stage] in if let stage { self?.handle($0, on: stage) } } }
        watch = events.observe { [weak self] in self?.handle($0) }
        dock.session = self

        switch options.mode {
        case .region: loupe = spot.point; hint = (stage, invitation(on: stage)); hover()
        case .window: hint = (stage, stages.contains { !$0.candidates.isEmpty } ? .window : .noWindow); hover()
        case .display: choice = .display; active = stage
        }
        followed = target
        render()
        show()
        announceHint()
        if options.mode == .display { announce(stages.count > 1 ? tr("方向键换屏，回车确认，Esc 取消") : tr("回车确认，Esc 取消")) }   // 屏幕上不写
    }

    // MARK: SelectionSession

    var target: ScreenTarget? {
        guard phase == .open, let choice, let active else { return nil }
        return switch choice {
        case .region(let rect): .region(rect, on: active.screen.display)
        case .window(let candidate): .window(candidate.window)
        case .display: .display(active.screen.display)
        }
    }
    var version: ContentVersion { dock.version }
    var isDragging: Bool { drag != nil }
    var accessory: ActionID? { dock.action }
    func dismissAccessory() { dock.dismiss() }
    func attach(_ view: NSView) {
        guard phase == .open else { return }
        toolbar?.card = nil
        toolbar?.removeFromSuperview()
        toolbar = ToolbarContainer(view)
        toolbar?.card = dock.card
        render()
    }
    func confirm() {
        guard target != nil, drag == nil else { return }
        isConfirmed = true; waiting.wake()
    }
    func confirmed() async throws(ActionError) -> ScreenTarget {
        while true {
            try checkOpen()
            if Task.isCancelled { throw .cancelled }
            if isConfirmed {
                isConfirmed = false
                // 回车之后、取走之前窗口可能刚好关了，那就继续等用户重新选。
                if let target { return target }
            }
            await waiting.pause()
        }
    }
    func image() async throws(ActionError) -> ImageRef {
        try checkOpen()
        guard let choice, let stage = active else { throw .stale }
        switch choice {
        case .region(let rect): return try await compose(stage.frame, crop: rect)
        case .display: return try await compose(stage.frame, crop: nil)
        case .window(let candidate):
            let shot = self.shot ?? shoot(candidate.window)   // 上次采集失败后重试
            let outcome = await waiting.value(while: { phase == .open && owner.isActive && self.shot === shot }) { await shot.outcome }
            try checkOpen()
            if Task.isCancelled { throw .cancelled }
            // 等待期间窗口关了，或用户改选了别的窗口。
            guard let outcome, self.shot === shot else { throw .stale }
            do throws(ActionError) { try outcome.get() } catch {
                dropShot()   // 只丢这一次采集。窗口仍是选中的，照旧留意它是否关闭
                throw error
            }
            return try await compose(shot.frame, crop: nil)
        }
    }
    func stepAside() -> @MainActor () -> Void {
        guard phase == .open else { return {} }
        let id = UUID()
        asides.insert(id)
        releaseEscape()
        for stage in stages { stage.panel.orderOut(nil) }
        return { [weak self] in
            guard let self, asides.remove(id) != nil, asides.isEmpty, phase == .open else { return }
            show()
        }
    }
    var isAside: Bool { phase == .open && !asides.isEmpty }
    func notify(_ text: String) -> Bool {
        guard phase == .open, asides.isEmpty else { return false }
        notice = text
        noticeEnd?.cancel()
        noticeEnd = Task { [weak self, environment] in
            try? await Task.sleep(for: environment.noticeTime)
            if !Task.isCancelled { self?.dropNotice(); self?.render() }
        }
        render()
        announce(text)
        return true
    }
    private func dropNotice() { notice = nil; noticeEnd?.cancel(); noticeEnd = nil }
    func close() {
        if phase == .open { end(.closed) } else { phase = .closed }
    }

    private func checkOpen() throws(ActionError) {
        switch phase {
        case .open: try owner.checkActive()
        case .lost: throw .stale
        case .cancelled, .closed: throw .cancelled
        }
    }
    /// 大屏一帧近百 MB，裁剪放到后台。
    private func compose(_ frame: HeldFrame?, crop: CGRect?) async throws(ActionError) -> ImageRef {
        guard let frame, let source = frame.image else { throw .stale }
        let scale = frame.scale, owner = owner
        let image = try await owner.run(tr("合成截图")) { try ImageRef(copying: source, crop: crop, scale: scale, owner: owner) } commit: { $0 }
        // 合成期间按了 Esc 或锁了屏：图不能再交出去，否则调用方会接着写剪贴板。
        do throws(ActionError) { try checkOpen() } catch { image.release(); throw error }
        return image
    }

    // MARK: 收场

    /// 唯一的收场：关窗、放手、收起幕布、让出占用。Esc、断屏与锁屏也立即走这里，不等组件调用 `close()`。
    private func end(_ phase: Phase) {
        let hadTarget = target != nil
        self.phase = phase
        releaseEscape()
        watch?.cancel(); watch = nil
        dropShot(); windowWatch?.cancel(); windowWatch = nil
        dropNotice()
        toolbar?.card = nil; toolbar?.removeFromSuperview(); toolbar = nil
        for stage in stages { stage.panel.dismiss(); stage.frame?.release(); stage.frame = nil }
        stages = []
        lookup?.cancel(); lookup = nil
        choice = nil; active = nil; hovered = nil; caught = nil; hint = nil; drag = nil; isConfirmed = false
        onEnd?(); onEnd = nil
        waiting.wake()
        dock.close()   // 会通知别人，排在自己收拾干净之后
        if hadTarget, phase != .closed { changes.send() }
    }
    private func handle(_ event: SystemEvent) {
        switch event {
        case .locked, .willSleep: end(.lost)
        case .displaysChanged:
            // 只看还在用的屏幕：选区定下之后，别的屏幕断开与它无关。
            if stages.contains(where: { $0.frame != nil && !environment.isCurrent(.display($0.screen.display)) }) { return end(.lost) }
            let now = environment.screens()
            stages.removeAll { stage in
                if let screen = now.first(where: { $0.display == stage.screen.display }) { stage.panel.setFrame(screen.frame, display: true); return false }
                if stage.frame == nil { stage.panel.dismiss() }
                return stage.frame == nil
            }
            if !stages.contains(where: { $0 === spot.stage }), let active { spot = (active, .zero); render() }
        case .unlocked, .didWake: break
        }
    }

    // MARK: 窗口

    /// 返回 false 表示没有选成，调用处不得接着确认：那会确认到别的窗口上。
    private func pick(_ candidate: WindowCandidate, on stage: Stage) -> Bool {
        guard environment.isCurrent(.window(candidate.window)) else { loseWindow(candidate.window); return false }
        if choice == .window(candidate) { return true }
        update(.window(candidate), on: stage)
        guard phase == .open else { return false }   // 使用方可能在 `changes` 里就收场了
        hint = nil
        shoot(candidate.window)
        watchWindow(candidate.window)
        return true
    }
    /// 从点定看到改选、关闭或收场为止，与采集成败无关。
    private func watchWindow(_ window: ScreenTarget.Window) {
        windowWatch?.cancel()
        windowWatch = Task { [weak self, environment] in
            while true {
                try? await Task.sleep(for: environment.windowCheck)
                if Task.isCancelled || self == nil { return }
                if !environment.isCurrent(.window(window)) { self?.loseWindow(window); return }
            }
        }
    }
    @discardableResult private func shoot(_ window: ScreenTarget.Window) -> WindowShot {
        dropShot()
        let shot = WindowShot(window, capture, owner)
        self.shot = shot
        shot.onStale = { [weak self, weak shot] in if let shot, self?.shot === shot { self?.loseWindow(window) } }
        return shot
    }
    /// 正等着这一帧的 `image()` 随即醒来，不必等系统返回。
    private func dropShot() {
        shot?.cancel(); shot = nil
        waiting.wake()
    }
    /// 用户要的窗口没了：不结束截图，回到选择（CAP-03）。绝不改用它后面那一扇，也不退回先前点定的那扇，除非用户自己再点。
    private func loseWindow(_ window: ScreenTarget.Window) {
        guard phase == .open else { return }
        for stage in stages { stage.candidates.removeAll { $0.window == window } }
        if hovered?.window.window == window { hovered = nil }
        dropShot(); windowWatch?.cancel(); windowWatch = nil
        update(nil, on: active ?? spot.stage)
        guard phase == .open else { return }
        hint = (spot.stage, .windowClosed)
        render()
        announceHint()
    }
    private func hover() {
        if options.catches { return reach() }
        guard options.mode == .window else { return }
        hovered = spot.stage.window(at: spot.point).map { (spot.stage, $0) }
        isKeyboardHover = false
    }
    /// 圈出指针下的东西。窗口清单与画面同时取得，当场就有；控件要问对方应用，稍后才到。
    private func reach() {
        let (stage, point) = spot
        guard choice == nil, drag == nil, let window = stage.window(at: point) else { caught = nil; return }
        let same = caught?.stage === stage && caught?.window == window
        if same, let caught, caught.isPinned, caught.rect.contains(point) { return }
        if !window.regions.isEmpty { caught = levels(window.regions, in: window); return }
        // 同一扇窗口里先留着旧框，等问到了再换，否则每动一下都要闪一次整扇窗口。
        if !same { caught = levels([], in: window) }
        ask()
    }
    private func levels(_ elements: [CGRect], in window: WindowCandidate) -> Catch? {
        let levels = Geometry.levels(elements, at: spot.point, in: window.frame, limit: spot.stage.screen.limit, least: spot.stage.view.pixels(8))
        return levels.isEmpty ? nil : Catch(stage: spot.stage, window: window, levels: levels)
    }
    private func ask() {
        isLookupStale = true
        guard lookup == nil else { return }
        lookup = Task { [weak self, environment] in
            while let self, !Task.isCancelled, isLookupStale, let asked = caught {
                isLookupStale = false
                let found = await environment.elements(spot.point, asked.window.window, asked.stage.screen.display)
                if Task.isCancelled { return }
                learn(found, about: asked)
            }
            self?.lookup = nil
        }
    }
    /// 等的时候指针可能又动了，所以按现在的位置重新筛一遍；换了窗口、挑过大小或已经按下就不用了。
    private func learn(_ found: [CGRect], about asked: Catch) {
        guard phase == .open, choice == nil, drag == nil, let caught, caught.stage === asked.stage, caught.window == asked.window,
              !(caught.isPinned && caught.rect.contains(spot.point)) else { return }
        self.caught = levels(found, in: asked.window)
        render()
    }
    /// 点下去或按回车时选中的那块。旧框还没来得及换、已不含指针时，退到整扇窗口。
    private var offer: CGRect? {
        guard let caught, choice == nil else { return nil }
        return caught.rect.contains(spot.point) ? caught.rect : caught.levels.last
    }
    private func changeLevel(isOuter: Bool) {
        guard var next = caught, choice == nil, drag == nil else { return }
        let index = next.index + (isOuter ? 1 : -1)
        guard next.levels.indices.contains(index) else { return }
        next.index = index; next.isPinned = true
        caught = next
        announce(Self.spoken(next.rect.size))
    }
    private func invitation(on stage: Stage) -> Hint { stage.candidates.isEmpty ? .region : .caught }
    private func stepWindow(_ step: Int) {
        // 跨两块屏的窗口在两边都有一份，切换时只算一次。
        var seen: Set<ScreenTarget.Window> = []
        let all = stages.flatMap { stage in stage.candidates.map { (stage: stage, window: $0) } }.filter { seen.insert($0.window.window).inserted }
        guard !all.isEmpty else { return NSSound.beep() }
        let from = hovered.map(\.window) ?? { if case .window(let chosen)? = choice { chosen } else { nil } }()
        let at = all.firstIndex { $0.window.window == from?.window }
        let index = at.map { ($0 + step + all.count) % all.count } ?? 0
        hovered = all[index]
        isKeyboardHover = true
        spot.stage = all[index].stage
        let size = all[index].window.frame.size, app = NSRunningApplication(processIdentifier: all[index].window.window.processID)?.localizedName
        let place = String(index + 1), count = String(all.count)
        announce(app.map { tr("\($0)，\(Self.spoken(size))，第 \(place) 扇，共 \(count) 扇") } ?? tr("\(Self.spoken(size))，第 \(place) 扇，共 \(count) 扇"))
    }

    // MARK: 输入

    private func handle(_ event: OverlayView.Event, on stage: Stage) {
        guard phase == .open else { return }
        switch event {
        case .moved(let point):
            if options.mode == .region, choice == nil, drag == nil, spot.stage !== stage { enter(stage) }
            spot = (stage, point)
            hover()
            loupe = options.mode == .region && choice == nil ? point : nil
        case .left:
            if spot.stage === stage, drag == nil { hovered = nil; caught = nil; loupe = nil }
        case .down(let point): spot = (stage, point); press(point, on: stage)
        case .dragged(let point): move(to: point, on: stage)
        case .up: release(on: stage)
        // 拖动到一半只接受取消，松手之后再微调。
        case .cancel:
            guard dock.action != nil else { return end(.cancelled) }
            // 拖动时卡是藏着的，只撤卡看不出反应：连这次拖动一起放弃，原来的选区留着。
            letGo()
            dock.dismiss()
        case .accept: if drag == nil, !dock.press() { accept() }
        case .select: if drag == nil { select() }
        case .switchScreen(let isBackward): if drag == nil { switchScreen(isBackward ? -1 : 1) }
        case .arrow(let dx, let dy, let resizes, let isCoarse): if drag == nil { arrow(dx, dy, resizes: resizes, by: isCoarse ? 10 : 1) }
        case .level(let isOuter): changeLevel(isOuter: isOuter)
        }
        follow()
        if phase == .open { render() }
    }
    /// 选中的目标变了，内容版本随之过期、附属卡撤掉。会通知使用方，只在一步做完之后调用。
    private func follow() {
        guard phase == .open, followed != target else { return }
        followed = target
        dock.advance()
    }
    private func press(_ point: CGPoint, on stage: Stage) {
        switch options.mode {
        case .display:
            update(.display, on: stage)
            drag = .click
        case .window:
            hover()
            guard let hovered else { giveBackKeyboard(); return NSSound.beep() }
            if pick(hovered.window, on: hovered.stage) { drag = .click }
        case .region:
            guard stage.frame != nil else { giveBackKeyboard(); return set(.oneScreen, on: stage) }
            if case .region(let rect)? = choice, let grip = Geometry.grip(at: point, on: rect, reach: stage.view.pixels(OverlayView.reach)) {
                drag = .adjust(grip, rect, from: point)
            } else {
                reach()   // 点一下可以不先移动指针，例如刚换到这块屏
                drag = .new(from: point, now: nil)
            }
        }
    }
    /// 点一下，系统就把键盘给了那块屏的面板；这一下没起作用，要还给选中目标所在的屏，否则 ⌘S 与 Tab 找不到工具栏。
    private func giveBackKeyboard() { if asides.isEmpty { active?.panel.makeKey() } }
    private func move(to point: CGPoint, on stage: Stage) {
        guard let drag else { return }
        let limit = stage.screen.limit, isStopped: Bool
        switch drag {
        case .click: return
        case .new(let start, let now):
            // 手抖一下不算框选，已有的选区因此不会被误点清掉。
            let least = stage.view.pixels(3)
            guard now != nil || max(abs(point.x - start.x), abs(point.y - start.y)) >= least else { return }
            let span = Geometry.span(from: start, to: point, in: limit)
            self.drag = .new(from: start, now: span ?? now)
            isStopped = span?.isStopped ?? false
        case .adjust(let grip, let rect, let start):
            let moved = Geometry.drag(rect, grip, by: CGPoint(x: point.x - start.x, y: point.y - start.y), in: limit)
            choice = .region(moved.rect)
            isStopped = moved.isStopped
        }
        if isStopped { set(edge, on: stage) } else { hint = nil }
        loupe = CGPoint(x: min(max(point.x, 0), limit.maxX - 1), y: min(max(point.y, 0), limit.maxY - 1))
    }
    private func release(on stage: Stage) {
        guard let drag else { return }
        letGo()
        if case .new(_, let now) = drag {
            // 没拖开就是点一下：选中圈出的那块。已经选定时没有圈，误点仍不清掉选区。
            guard let rect = now?.rect ?? offer else { return }
            settle(rect, on: stage)
            hint = nil
        }
        stage.view.announceValue()
        if options.confirmsOnRelease { confirm() }
    }
    private func letGo() {
        guard drag != nil else { return }
        drag = nil
        loupe = nil
        if hint?.hint.isEdge == true { hint = nil }
    }
    private func accept() {
        guard pickHovered() else { return }   // 高亮后直接回车，等于点选并确认
        if let offer, let caught { settle(offer, on: caught.stage); hint = nil }
        if target == nil { NSSound.beep() }
        confirm()
    }
    private func select() {
        switch options.mode {
        case .region:
            guard choice == nil else { return }
            settle(Geometry.centered(in: spot.stage.screen.limit), on: spot.stage)
            set(.keys, on: spot.stage)
            spot.stage.view.announceValue()
        case .window: _ = pickHovered()
        case .display: break
        }
    }
    /// 已经点定一扇之后，指针只是路过别的窗口，不能把目标换掉。没有要选的也算 true。
    private func pickHovered() -> Bool {
        guard options.mode == .window, let hovered, choice == nil || isKeyboardHover else { return true }
        return pick(hovered.window, on: hovered.stage)
    }
    /// 区域模式选定之前，键盘也要能到别的屏幕。选定之后别的屏幕已没有画面，不能再换。
    private func switchScreen(_ step: Int) {
        guard options.mode == .region, choice == nil, stages.count > 1, let index = stages.firstIndex(where: { $0 === spot.stage }) else { return NSSound.beep() }
        let next = (index + step + stages.count) % stages.count, stage = stages[next]
        enter(stage)
        spot = (stage, CGPoint(x: stage.screen.limit.midX, y: stage.screen.limit.midY))
        loupe = nil
        caught = nil   // 指针不在这块屏，没有东西可圈
        announce(tr("第 \(String(next + 1)) 块屏幕，共 \(String(stages.count)) 块，\(Self.spoken(stage.screen.limit.size))"))
    }
    /// 键盘焦点与提示一起移过去，空格会在哪块屏新建选区因此看得见。
    private func enter(_ stage: Stage) {
        if asides.isEmpty { stage.panel.makeKey() }
        hint = (stage, invitation(on: stage))
    }
    private func arrow(_ dx: Int, _ dy: Int, resizes: Bool, by step: CGFloat) {
        switch options.mode {
        case .region:
            guard case .region(let rect)? = choice, let active else { return select() }
            let x = CGFloat(dx) * step, y = CGFloat(dy) * step, limit = active.screen.limit
            let moved = resizes ? Geometry.resize(rect, x, y, in: limit) : Geometry.move(rect, x, y, in: limit)
            choice = .region(moved.rect)
            // 放大镜跟着正在动的那个角，不用鼠标也能对准像素。
            loupe = resizes ? CGPoint(x: moved.rect.maxX - 1, y: moved.rect.maxY - 1) : moved.rect.origin
            if moved.isStopped { set(edge, on: active) } else if hint?.hint.isEdge == true { hint = nil }
            active.view.announceValue()
        case .window: stepWindow(dx + dy)
        case .display:
            guard stages.count > 1, let active, let index = stages.firstIndex(where: { $0 === active }) else { return }
            let stage = stages[(index + dx + dy + stages.count) % stages.count]
            spot = (stage, CGPoint(x: stage.screen.limit.midX, y: stage.screen.limit.midY))
            update(.display, on: stage)
        }
    }
    private func settle(_ rect: CGRect, on stage: Stage) {
        // 选区定在哪块屏，其他屏的冻结画面就没用了。
        for other in stages where other !== stage { other.frame?.release(); other.frame = nil; other.view.picture = nil }
        update(.region(rect), on: stage)
    }
    /// `target` 由无变有、由有变无或换屏时通知；键盘焦点跟着目标走。
    private func update(_ new: Choice?, on stage: Stage) {
        let isNotable = (choice == nil) != (new == nil) || (active !== stage && active != nil && new != nil)
        choice = new
        if isNotable { updateEscape() }
        isConfirmed = false   // 先前的确认是对旧目标说的
        active = new == nil ? nil : stage
        if new != nil { hovered = nil; caught = nil; dropNotice() }
        if new != nil, asides.isEmpty { stage.panel.makeKey() }
        follow()   // 先于 `changes`，听到通知的人看到的已是新版本
        if isNotable, phase == .open { changes.send() }
    }

    // MARK: 呈现

    /// 只在尚未框选时兜底。已有选区时，Esc 仍按原来的顺序退出编辑、关闭卡片或取消截图。
    private func updateEscape() {
        guard options.mode == .region, phase == .open, choice == nil, asides.isEmpty else { return releaseEscape() }
        guard escape == nil else { return }
        escape = environment.reserveEscape { [weak self] in
            guard let self, phase == .open, choice == nil, asides.isEmpty else { return }
            end(.cancelled)
        }
    }
    private func releaseEscape() {
        escape?.cancel()
        escape = nil
    }
    private func show() {
        updateEscape()
        for stage in stages { stage.panel.orderFrontRegardless() }
        (active ?? spot.stage).panel.makeKeyAndOrderFront(nil)
    }
    private func render() {
        for stage in stages {
            if stage === active, let toolbar, toolbar.superview !== stage.view { stage.view.toolbar = toolbar }
            stage.view.scene = scene(of: stage)
        }
    }
    private func scene(of stage: Stage) -> OverlayView.Scene {
        var scene = OverlayView.Scene()
        let limit = stage.screen.limit
        if case .new(_, let now?) = drag, spot.stage === stage {
            scene.selection = now.rect
        } else if stage === active, let choice {
            switch choice {
            case .region(let rect): scene.selection = rect
            case .window(let candidate): scene.selection = candidate.frame.intersection(limit); scene.label = label(candidate)
            case .display: scene.selection = limit
            }
            scene.showsToolbar = drag == nil
        }
        if let hovered, hovered.stage === stage, choice != .window(hovered.window) {
            scene.outline = hovered.window.frame.intersection(limit)
            if scene.selection == nil { scene.label = label(hovered.window) }
        }
        if let caught, caught.stage === stage, scene.selection == nil { scene.outline = caught.rect }
        switch options.mode {
        case .region: scene.label = (scene.selection ?? scene.outline).map { Words(main: Self.text($0.size)) }
        case .window: scene.kind = .window
        case .display: scene.kind = .display; scene.label = Self.label(stage.name, limit.size)
        }
        if spot.stage === stage || active === stage { scene.loupe = loupe }
        if let hint, hint.stage === stage { scene.hint = hint.hint.text }
        if spot.stage === stage { scene.notice = notice }
        scene.cursor = cursor(on: stage)
        scene.value = value(on: stage)
        return scene
    }
    private func cursor(on stage: Stage) -> OverlayView.Cursor {
        guard options.mode == .region, stage.frame != nil else { return .arrow }
        if case .adjust(let grip, _, _)? = drag { return .grip(grip) }
        if drag == nil, case .region(let rect)? = choice, spot.stage === stage,
           let grip = Geometry.grip(at: spot.point, on: rect, reach: stage.view.pixels(OverlayView.reach)) { return .grip(grip) }
        return .cross
    }
    static func text(_ size: CGSize) -> String { "\(Int(size.width)) × \(Int(size.height))" }
    static func spoken(_ size: CGSize) -> String { tr("\(text(size)) 像素") }
    private static func label(_ name: String?, _ size: CGSize) -> Words { name.map { Words(main: $0, detail: text(size)) } ?? Words(main: text(size)) }
    /// 写窗口的完整尺寸，伸出屏幕的部分也算。
    private func label(_ candidate: WindowCandidate) -> Words {
        Self.label(NSRunningApplication(processIdentifier: candidate.window.processID)?.localizedName, candidate.frame.size)
    }
    private func value(on stage: Stage) -> String {
        guard stage === active, let choice else { return tr("尚未选定") }
        return switch choice {
        case .region(let rect): tr("\(Self.spoken(rect.size))，左 \(String(Int(rect.minX)))，上 \(String(Int(rect.minY)))")
        case .window(let candidate): tr("已选定窗口，\(Self.spoken(candidate.frame.size))")
        case .display: tr("已选定整块屏幕，\(Self.spoken(stage.screen.limit.size))")
        }
    }
    private func set(_ new: Hint, on stage: Stage) {
        guard phase == .open else { return }
        let isNew = hint?.hint != new || hint?.stage !== stage   // 同一句话换到另一块屏，也要再念一次
        hint = (stage, new)
        if isNew { announceHint() }
    }
    /// 单屏时说一次只能选一块屏幕没有意义。
    private var edge: Hint { stages.count > 1 ? .oneScreen : .edge }
    private func announceHint() { if let hint { announce(hint.hint.text.spoken) } }
    private func announce(_ text: String) { environment.announce(text) }
}

/// 点定窗口时采一次，之后复制失败重试也用这一帧。
@MainActor private final class WindowShot {
    private(set) var frame: HeldFrame?
    var onStale: () -> Void = {}
    private var task: Task<Result<Void, ActionError>, Never>!
    private var isCancelled = false
    init(_ window: ScreenTarget.Window, _ capture: any StillCapture, _ owner: Owner) {
        task = Task { [weak self] in
            let outcome = await result { () async throws(ActionError) in try await capture.capture(.window(window)) }
            guard let self, !isCancelled else { return .failure(.cancelled) }
            if case .success(let taken) = outcome { frame = HeldFrame(taken, owner: owner) }
            if case .failure(.stale) = outcome { onStale() }
            return outcome.map { _ in }
        }
    }
    var outcome: Result<Void, ActionError> { get async { await task.value } }
    func cancel() { isCancelled = true; task.cancel(); frame?.release(); frame = nil }
}
