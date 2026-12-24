import AppKit
import Contracts
import Hotkeys
import Testing
import ToolkitTestSupport
@testable import WindowsLayout

/// 从按下鼠标到松手的全过程。窗口、指针、落点框都是假的。
@MainActor @Suite struct 拖动吸附 {
    private static let grip = CGPoint(x: 300, y: 110), left = CGRect(x: 0, y: 30, width: 720, height: 870)
    private static let edge = CGPoint(x: 0, y: 450), middle = CGPoint(x: 700, y: 450)

    /// 吸附开着的桌子；交接记下发出的动作，再像路由那样叫组件执行。
    private func desk(_ mode: SnapMode = .direct, _ change: (inout LayoutSettings) -> Void = { _ in }) async throws -> (Desk, FakeHandoff) {
        var settings = LayoutSettings(); settings.set(mode); change(&settings)
        let handoff = FakeHandoff(), desk = try await Desk(settings: settings, handoff: handoff)
        handoff.answer = { [weak desk, weak handoff] () async throws(ActionError) in
            guard let desk, let handoff, let call = handoff.calls.last, case .window(let window) = call.target else { return }
            _ = try await desk.component.perform(Invocation(action: call.action, source: call.entry, target: .window(window)))
        }
        try await sync(desk)
        return (desk, handoff)
    }
    private func sync(_ desk: Desk) async throws { _ = try await desk.component.perform(Invocation(action: LayoutComponent.sync, source: .settings)) }
    /// 按着标题栏拖到一处，窗口跟着走。
    private func drag(_ desk: Desk, _ window: ScreenTarget.Window = Desk.writing, to points: CGPoint...) {
        desk.pointer.send(.pressed, at: Self.grip)
        desk.pointer.send(.dragged, at: Self.grip)
        for point in points { move(desk, window, to: point) }
    }
    private func move(_ desk: Desk, _ window: ScreenTarget.Window = Desk.writing, to point: CGPoint) {
        desk.windows[window].traits.frame = Desk.home.offsetBy(dx: point.x - Self.grip.x, dy: point.y - Self.grip.y)
        desk.pointer.send(.dragged, at: point)
    }
    /// 在这里松手，不该吸附。交接在下一轮才发出，所以先看松手当时就定下的 `pendingDrop`，再让出几轮看有没有迟到的。
    private func releaseInVain(_ desk: Desk, _ handoff: FakeHandoff, at point: CGPoint = Self.edge, _ note: Comment? = nil, at place: SourceLocation = #_sourceLocation) async {
        desk.pointer.send(.released, at: point)
        #expect(desk.component.pendingDrop == nil && desk.preview.visible == nil, note, sourceLocation: place)
        for _ in 0..<20 { await Task.yield() }
        #expect(handoff.calls.isEmpty && desk.windows.writes.isEmpty, note, sourceLocation: place)
    }
    private static let basic: Set<PointerEvent.Kind> = [.pressed, .dragged, .released]

    // MARK: 松手才改

    @Test func 拖到左边_先有预览_松手才放_还原回到拖动之前() async throws {
        let (desk, handoff) = try await desk()
        drag(desk, to: Self.middle, Self.edge)
        #expect(desk.preview.visible == Self.left && desk.preview.below == Desk.writing)
        #expect(desk.windows.writes.isEmpty && handoff.calls.isEmpty, "松手前不提交")
        desk.pointer.send(.released, at: Self.edge)
        #expect(desk.preview.visible == nil)
        #expect(await eventually { desk.frame() == Self.left })
        #expect(handoff.calls.count == 1 && handoff.calls[0].action == "windows.leftHalf" && handoff.calls[0].entry == .windowSnap && handoff.calls[0].target == .window(Desk.writing))
        #expect(await eventually { desk.component.pendingDrop == nil } && desk.windows.writes.count == 1)
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.home)
    }
    /// A26：四角与各边，预览在哪就落在哪。
    @Test func 十处的预览与落位一致() async throws {
        let spots: [(CGPoint, LayoutAction)] = [(.init(x: 0, y: 0), .topLeft), (.init(x: 700, y: 0), .maximize), (.init(x: 1439, y: 0), .topRight), (.init(x: 0, y: 450), .leftHalf), (.init(x: 1439, y: 450), .rightHalf),
                                                (.init(x: 0, y: 899), .bottomLeft), (.init(x: 200, y: 899), .firstThird), (.init(x: 700, y: 899), .centerThird), (.init(x: 1200, y: 899), .lastThird), (.init(x: 1439, y: 899), .bottomRight)]
        for (point, action) in spots {
            let (desk, handoff) = try await desk { $0.screenMargin = 8; $0.windowGap = 8 }
            drag(desk, to: Self.middle, point)
            let landing = try #require(desk.preview.visible, "\(action)")
            desk.pointer.send(.released, at: point)
            #expect(await eventually { desk.frame() == landing } && handoff.calls.map(\.action) == [action.id], "\(action)")
        }
    }
    @Test func 移出就撤_换区只显示新的_中途经过不提交() async throws {
        let (desk, handoff) = try await desk()
        drag(desk, to: Self.edge)
        #expect(desk.preview.visible == Self.left)
        move(desk, to: Self.middle); #expect(desk.preview.visible == nil)
        move(desk, to: CGPoint(x: 1439, y: 450)); #expect(desk.preview.visible == CGRect(x: 720, y: 30, width: 720, height: 870))
        move(desk, to: CGPoint(x: 1439, y: 10)); #expect(desk.preview.visible == CGRect(x: 720, y: 30, width: 720, height: 435))
        move(desk, to: CGPoint(x: 1439, y: 12)); #expect(desk.preview.shown.count == 3, "没换地方不重画")
        move(desk, to: Self.middle)
        await releaseInVain(desk, handoff, at: Self.middle)
    }
    /// 松手的位置才算数，不是最后一次移动的位置。
    @Test func 松手时已经离开就不吸附() async throws {
        let (desk, handoff) = try await desk()
        drag(desk, to: Self.edge)
        #expect(desk.preview.visible == Self.left)
        await releaseInVain(desk, handoff, at: CGPoint(x: 30, y: 450))
    }
    /// 连按循环只算快捷键连着按的，吸附总是半屏，与预览一致。
    @Test func 开着连按切换大小_吸附仍是半屏() async throws {
        let (desk, _) = try await desk { $0.cycleSizes = true }, engine = desk.component.engine
        try await desk.run(.leftHalf, from: .hotkey)
        #expect(engine.cycle?.frame == Self.left, "这时再按一次快捷键就该换大小了")
        let display = try #require(engine.environment.displays.layout().displays.first)
        let report = try await engine.apply(.leftHalf, to: Desk.writing, drop: PendingDrop(window: Desk.writing, display: display, before: Desk.home)) { desk.saved }
        #expect(report.frame == Self.left && desk.frame() == Self.left)
        // 吸附之后的第一次快捷键也不换大小，第二次才换。
        try await desk.run(.leftHalf, from: .hotkey); #expect(desk.frame() == Self.left)
        try await desk.run(.leftHalf, from: .hotkey); #expect(desk.frame().width == 960)
    }

    // MARK: 不该触发的

    @Test func 普通点击什么也不查() async throws {
        let (desk, handoff) = try await desk()
        for _ in 0..<3 { desk.pointer.send(.pressed, at: Self.edge); await releaseInVain(desk, handoff) }
        #expect(desk.windows.state.withLock { $0.lists == 0 && $0.reads == 0 } && desk.preview.shown.isEmpty)
    }
    /// 拖文件、选文字时窗口不动：三十次之后不再问。
    @Test func 拖文件不触发_三十次后放弃() async throws {
        let (desk, handoff) = try await desk()
        desk.pointer.send(.pressed, at: Self.grip)
        for step in 0...40 { desk.pointer.send(.dragged, at: CGPoint(x: 300 - CGFloat(step) * 7.5, y: 450)) }
        #expect(desk.windows.state.withLock { $0.lookups } == DragTracker.patience)
        // 放弃之后窗口再动也不算这一次的。
        move(desk, to: Self.edge); await releaseInVain(desk, handoff)
        #expect(desk.preview.shown.isEmpty && desk.pointer.watched == [Self.basic])
    }
    @Test func 拉伸窗口边缘不触发() async throws {
        let (desk, handoff) = try await desk()
        desk.pointer.send(.pressed, at: Self.grip); desk.pointer.send(.dragged, at: Self.grip)
        desk.windows[Desk.writing].traits.frame = CGRect(x: 0, y: 100, width: 900, height: 600)
        desk.pointer.send(.dragged, at: Self.edge); move(desk, to: Self.edge)
        await releaseInVain(desk, handoff)
        #expect(desk.preview.shown.isEmpty)
    }
    @Test func 按在空处_本应用_悬浮层_排除的应用上都不算() async throws {
        let (desk, handoff) = try await desk { $0.exclude(.init(bundleID: "test.drawing", name: "画板")) }
        desk.pointer.send(.pressed, at: CGPoint(x: 1300, y: 800)); desk.pointer.send(.dragged, at: Self.edge); await releaseInVain(desk, handoff)
        let own = ScreenTarget.Window(number: 99, processID: 999)
        for window in [own, Desk.drawing] {
            desk.windows[window] = desk.windows[Desk.writing]
            desk.windows.raise(window)
            drag(desk, window, to: Self.edge); await releaseInVain(desk, handoff)
            desk.windows[window].traits.frame = Desk.home
        }
        #expect(desk.preview.shown.isEmpty)
        // 悬浮在上面的一层不是普通窗口：看的是它下面那扇，而那扇没有动。
        desk.windows.close(own); desk.windows.raise(Desk.writing)
        desk.windows[Desk.drawing].layer = 3; desk.windows.raise(Desk.drawing)
        drag(desk, Desk.drawing, to: Self.edge); await releaseInVain(desk, handoff)
        #expect(desk.preview.shown.isEmpty)
    }
    /// 排除的应用在前台时布局都不可用，路由也不会收：拖别的窗口就不画落点，免得画了又不放。
    @Test func 布局不可用时不出落点() async throws {
        let (desk, handoff) = try await desk { $0.exclude(.init(bundleID: "test.drawing", name: "画板")) }
        desk.apps.switchTo(502)
        drag(desk, to: Self.edge)
        #expect(desk.pointer.watched.count == 2 && desk.preview.shown.isEmpty, "认出在拖窗口，但不画")
        await releaseInVain(desk, handoff)
    }
    /// 拖的是最上面那扇，后面同一位置的不受影响。
    @Test func 重叠时只认最上面那扇() async throws {
        let (desk, handoff) = try await desk()
        desk.windows.raise(Desk.drawing)
        drag(desk, Desk.drawing, to: Self.edge)
        desk.pointer.send(.released, at: Self.edge)
        #expect(await eventually { desk.frame(Desk.drawing) == Self.left } && desk.frame() == Desk.home && handoff.calls.map(\.target) == [.window(Desk.drawing)])
    }
    @Test func 不能动的窗口_查到以后收掉预览() async throws {
        for change: (inout WindowTraits) -> Void in [{ $0.canMove = false }, { $0.subrole = "AXSystemDialog" }, { $0.isFullScreen = true }] {
            let (desk, handoff) = try await desk()
            change(&desk.windows[Desk.writing].traits)
            drag(desk, to: Self.edge)
            #expect(await eventually { desk.preview.visible == nil && desk.pointer.watched.count == 1 })
            await releaseInVain(desk, handoff)
        }
    }
    @Test func 大小固定的窗口_只有不改大小的热区有落点() async throws {
        let (desk, handoff) = try await desk { $0.set(.center, at: .top) }
        desk.windows[Desk.writing].traits.canResize = false
        drag(desk, to: Self.edge)
        #expect(await eventually { desk.preview.visible == nil })
        move(desk, to: CGPoint(x: 1439, y: 450)); #expect(desk.preview.visible == nil)
        move(desk, to: CGPoint(x: 700, y: 0)); #expect(desk.preview.visible == CGRect(x: 320, y: 165, width: 800, height: 600))
        desk.pointer.send(.released, at: CGPoint(x: 700, y: 0))
        #expect(await eventually { desk.frame() == CGRect(x: 320, y: 165, width: 800, height: 600) } && handoff.calls.map(\.action) == ["windows.center"])
    }
    @Test func 对方没回应先当它能动() async throws {
        let (desk, _) = try await desk()
        desk.windows[Desk.writing].fault = .unresponsive
        drag(desk, to: Self.edge)
        #expect(await eventually { desk.windows.state.withLock { $0.reads } == 1 })
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.preview.visible == Self.left)
    }
    /// 上一次拖动的查询晚回来，不影响这一次。
    @Test func 迟到的查询不算这一次的() async throws {
        let (desk, handoff) = try await desk()
        desk.windows[Desk.drawing].traits.canMove = false
        desk.windows.raise(Desk.drawing)
        drag(desk, Desk.drawing, to: Self.middle); desk.pointer.send(.released, at: Self.middle)   // 同一轮里，查询还没回来
        desk.windows[Desk.drawing].traits.frame = CGRect(x: 1000, y: 600, width: 200, height: 200)
        drag(desk, to: Self.edge)
        #expect(await eventually { desk.windows.state.withLock { $0.reads } == 2 })
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.preview.visible == Self.left)
        desk.pointer.send(.released, at: Self.edge)
        #expect(await eventually { desk.frame() == Self.left } && handoff.calls.count == 1)
    }

    // MARK: 取消

    @Test func 按Esc取消这一次_直到松手() async throws {
        let (desk, handoff) = try await desk()
        desk.pointer.send(.pressed, at: Self.grip)
        #expect(desk.pointer.watched == [Self.basic], "没在拖窗口时不听按键")
        drag(desk, to: Self.edge)
        #expect(Set(desk.pointer.watched) == [Self.basic, [.escape]])
        desk.pointer.send(.escape)
        #expect(desk.preview.visible == nil && desk.pointer.watched == [Self.basic])
        move(desk, to: Self.middle); move(desk, to: Self.edge); #expect(desk.preview.visible == nil)
        let dropped = desk.frame()
        await releaseInVain(desk, handoff)
        #expect(desk.frame() == dropped, "窗口留在用户放的地方")
        // 下一次照常。
        desk.windows[Desk.writing].traits.frame = Desk.home
        drag(desk, to: Self.edge); #expect(desk.preview.visible == Self.left)
    }
    @Test func 锁屏_睡眠_断屏_换了应用都取消() async throws {
        let reasons: [(Desk) -> Void] = [{ $0.bench.events.send(.locked) }, { $0.bench.events.send(.willSleep) }, { $0.bench.events.send(.displaysChanged) }, { $0.apps.switchTo(502) }]
        for (index, happen) in reasons.enumerated() {
            let (desk, handoff) = try await desk()
            drag(desk, to: Self.edge)
            desk.apps.switchTo(501)   // 被拖的窗口自己到前台，不算换
            #expect(desk.preview.visible == Self.left)
            happen(desk)
            #expect(desk.preview.visible == nil && desk.apps.watcherCount == 0, "\(index)")
            move(desk, to: Self.edge); await releaseInVain(desk, handoff, "\(index)")
        }
    }
    @Test func 松手前撤了权限_不提交_监听也撤掉() async throws {
        let (desk, handoff) = try await desk()
        drag(desk, to: Self.edge)
        desk.windows.state.withLock { $0.isTrusted = false }
        await releaseInVain(desk, handoff)
        #expect(desk.pointer.watched.isEmpty && desk.component.snapState == .waiting && desk.component.activities.isEmpty)
        // 给回来，信号一到就接着听，不重放上一次。
        desk.windows.state.withLock { $0.isTrusted = true }
        desk.fakes.permissions.changes.send()
        #expect(desk.component.snapState == .listening && handoff.calls.isEmpty && desk.preview.visible == nil)
    }
    @Test func 拖着的时候得知撤权_预览立刻收() async throws {
        let (desk, _) = try await desk()
        drag(desk, to: Self.edge)
        desk.windows.state.withLock { $0.isTrusted = false }
        desk.fakes.permissions.changes.send()
        #expect(desk.preview.visible == nil && desk.pointer.watched.isEmpty)
    }
    /// 没有信号、也还没松手：认出在拖之后问对方的那一次发现的。
    @Test func 拖着时查询发现没有权限_预览与监听都收() async throws {
        let (desk, handoff) = try await desk()
        drag(desk, to: Self.edge)
        #expect(desk.preview.visible == Self.left)
        desk.windows.state.withLock { $0.isTrusted = false }
        #expect(await eventually { desk.preview.visible == nil && desk.pointer.watched.isEmpty && desk.component.snapState == .waiting })
        await releaseInVain(desk, handoff)
    }
    @Test func 按下时发现没有权限() async throws {
        let (desk, _) = try await desk()
        desk.windows.state.withLock { $0.isTrusted = false }
        desk.pointer.send(.pressed, at: Self.grip)
        #expect(desk.pointer.watched.isEmpty && desk.component.snapState == .waiting && desk.windows.state.withLock { $0.lists } == 0)
    }

    // MARK: 截图与录制

    @Test func 截图或录制开始_预览立刻收_结束后接着听() async throws {
        let (desk, handoff) = try await desk()
        drag(desk, to: Self.edge)
        desk.isCapturing = true; handoff.changes.send()
        #expect(desk.preview.visible == nil && desk.pointer.watched.isEmpty && desk.component.snapState == .paused)
        #expect(desk.component.activities.map(\.state) == [.deferred(.recording)] && desk.component.activities.first?.control == LayoutComponent.snapToggle)
        await releaseInVain(desk, handoff)
        desk.isCapturing = false; handoff.changes.send()
        #expect(desk.component.snapState == .listening && desk.pointer.watched == [Self.basic] && desk.component.activities.map(\.state) == [.listening])
        // 这时松手，那次拖动已经作废。
        desk.pointer.send(.dragged, at: Self.edge); await releaseInVain(desk, handoff)
    }
    @Test func 幕布拉上时暂停() async throws {
        let (desk, _) = try await desk()
        drag(desk, to: Self.edge)
        let raise = desk.bench.curtain.draw()
        #expect(desk.preview.visible == nil && desk.component.snapState == .paused)
        raise()
        #expect(desk.component.snapState == .listening)
    }

    // MARK: 按住按键

    @Test func 按住按键才吸附_指针不动时按下松开也跟着变() async throws {
        let (desk, handoff) = try await desk(.modifier)
        #expect(desk.pointer.watched == [Self.basic.union([.modifiers])])
        drag(desk, to: Self.edge); #expect(desk.preview.visible == nil)
        desk.pointer.modifiers = [.option]; desk.pointer.send(.modifiers); #expect(desk.preview.visible == Self.left)
        desk.pointer.modifiers = []; desk.pointer.send(.modifiers); #expect(desk.preview.visible == nil)
        await releaseInVain(desk, handoff)
        desk.windows[Desk.writing].traits.frame = Desk.home
        desk.pointer.modifiers = [.option]
        drag(desk, to: Self.edge); desk.pointer.send(.released, at: Self.edge)
        #expect(await eventually { desk.frame() == Self.left } && handoff.calls.count == 1)
    }

    // MARK: 交出去以后

    /// 松手那一刻窗口没了：不改别的窗口。
    @Test func 松手后窗口已经关了() async throws {
        let (desk, handoff) = try await desk()
        drag(desk, to: Self.edge)
        desk.windows.close(Desk.writing)
        desk.pointer.send(.released, at: Self.edge)
        #expect(await eventually { desk.component.pendingDrop == nil && desk.fakes.notices.visible.map(\.title) == ["没有可移动的窗口"] })
        #expect(desk.windows.writes.isEmpty && desk.frame(Desk.drawing) == Desk.home && handoff.calls.count == 1)
    }
    /// 路由没有受理（如正好被停用）：不留到下一次用。
    @Test func 没有受理时不留下痕迹() async throws {
        let (desk, handoff) = try await desk()
        handoff.answer = { () throws(ActionError) in throw .notAccepted }
        drag(desk, to: Self.edge); desk.pointer.send(.released, at: Self.edge)
        #expect(desk.component.pendingDrop != nil)
        #expect(await eventually { desk.component.pendingDrop == nil } && desk.fakes.notices.shown.isEmpty && desk.windows.writes.isEmpty)
    }

    // MARK: 开关

    @Test func 关着时没有监听_快捷键照用() async throws {
        let desk = try await Desk()
        try await sync(desk)
        #expect(desk.pointer.watched.isEmpty && desk.bench.events.observerCount == 1 && desk.component.activities.isEmpty && desk.bench.ledger.entries().isEmpty)
        try await desk.run(.leftHalf, from: .hotkey)
        #expect(desk.frame() == Self.left && desk.pointer.watched.isEmpty)
    }
    @Test func 菜单开关_记住上次的方式_打勾跟着变() async throws {
        var settings = LayoutSettings(); settings.set(.modifier); settings.set(.off)
        let desk = try await Desk(settings: settings), toggle = LayoutComponent.snapToggle
        try await desk.bench.run(toggle)
        #expect(desk.saved.snap == .modifier && desk.component.snapState == .listening && desk.component.activities.map(\.control) == [toggle] && desk.bench.ledger.entries().map(\.label) == ["拖动吸附"])
        try await desk.bench.run(toggle)
        #expect(desk.saved.snap == .off && desk.saved.lastSnap == .modifier && desk.pointer.watched.isEmpty && desk.component.activities.isEmpty && desk.bench.ledger.entries().isEmpty && desk.preview.closes == 1)
        #expect(LayoutComponent.manifest.actions.first { $0.id == toggle }?.isToggle == true)
    }
    /// 设置开着但还没授权，菜单里没有勾；这时点它是要打开，不是关掉。
    @Test func 等授权时点菜单_给了就开始() async throws {
        var settings = LayoutSettings(); settings.set(.direct)
        let desk = try await Desk(settings: settings)
        desk.windows.state.withLock { $0.isTrusted = false }
        try await sync(desk)
        #expect(desk.component.snapState == .waiting && desk.pointer.watched.isEmpty)
        desk.windows.state.withLock { $0.isTrusted = true }
        try await desk.bench.run(LayoutComponent.snapToggle)
        #expect(desk.saved.snap == .direct && desk.component.snapState == .listening)
    }
    @Test func 问过没给时开关与键都放开() async throws {
        let desk = try await Desk()
        desk.bench.permissions.granted = []
        #expect(desk.component.availability(of: LayoutComponent.snapToggle) == nil)
        await #expect(throws: ActionError.needsPermission(.accessibility)) { try await desk.bench.run(LayoutComponent.snapToggle) }
        #expect(desk.component.availability(of: LayoutComponent.snapToggle) == .notAccepted && desk.saved.snap == .off)
    }
    @Test func 设置改了_监听跟着换() async throws {
        let (desk, _) = try await desk(), store = desk.fakes.vault.preferences("windows.layout", version: 1)
        drag(desk, to: Self.edge)
        LayoutSettings.update(in: store) { $0.set(.modifier) }
        try await sync(desk)
        #expect(desk.pointer.watched == [Self.basic.union([.modifiers])] && desk.preview.visible == nil)
        LayoutSettings.update(in: store) { $0.set(.off) }
        try await sync(desk)
        #expect(desk.pointer.watched.isEmpty)
    }
    @Test func 停用后什么都不剩() async throws {
        let (desk, handoff) = try await desk { $0.exclude(.init(bundleID: "test.other", name: "别的")) }
        drag(desk, to: Self.edge)
        let dragged = desk.frame()
        try await desk.bench.runtime.disable(["windows.layout"])
        #expect(desk.pointer.watched.isEmpty && desk.preview.visible == nil && desk.preview.closes == 1 && desk.apps.watcherCount == 0 && desk.bench.events.observerCount == 0)
        #expect(desk.bench.ledger.entries().isEmpty && desk.frame() == dragged && handoff.calls.isEmpty && desk.windows.writes.isEmpty)
    }
}
