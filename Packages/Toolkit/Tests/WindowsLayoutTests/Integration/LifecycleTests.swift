import Contracts
import CoreGraphics
import Hotkeys
import Testing
import ToolkitTestSupport
@testable import WindowsLayout

/// 每样东西都用上，再关掉，看有没有留下的。
@MainActor @Suite struct 启停 {
    private static let key = KeyCombo(0x7B, [.control, .option]), grip = CGPoint(x: 300, y: 110)

    @Test func 十轮之后没有残留_窗口停在原处_设置不变() async throws {
        var settings = LayoutSettings(); settings.set(.modifier); settings.seamSnap = true; settings.cycleSizes = true
        settings.exclude(.init(bundleID: "test.other", name: "别的"))
        let desk = try await Desk(isReady: false, settings: settings), registrar = FakeRegistrar(), main = desk.main
        let keys = desk.bench.startHotkeys(registrar, bindings: ["windows.leftHalf": HotkeyBinding(Self.key), "windows.nextDisplay": HotkeyBinding(KeyCombo(0x7C, [.control, .option, .shift]))])
        let hostObservers = desk.bench.events.observerCount   // 快捷键中心自己的
        for round in 1...10 {
            if round > 1 { try desk.bench.runtime.enable(["windows.layout"]) }
            desk.plug(main, Desk.tall)
            desk.windows[Desk.writing].traits.frame = Desk.home
            try await desk.start()
            _ = try await desk.component.perform(Invocation(action: LayoutComponent.sync, source: .resume))
            #expect(await eventually { registrar.handlers.count == 2 }, "\(round)")
            #expect(desk.apps.watcherCount == 1 && desk.bench.events.observerCount == hostObservers + 1 && desk.pointer.watched.count == 1 && desk.bench.ledger.entries().map(\.label) == ["拖动吸附"], "\(round)")
            try await desk.run(.leftHalf, on: Desk.drawing); try await desk.run(.nextDisplay, on: Desk.drawing)
            // 拖到接缝上，等着计时；单数轮再让落点框出来。
            desk.pointer.modifiers = [.option]
            desk.pointer.send(.pressed, at: Self.grip); desk.pointer.send(.dragged, at: Self.grip)
            desk.windows[Desk.writing].traits.frame = Desk.home.offsetBy(dx: 1136, dy: 340)
            desk.pointer.send(.dragged, at: CGPoint(x: 1436, y: 450))
            #expect(await eventually { desk.wait.asked.count == round } && desk.pointer.watched.count == 2, "\(round)")
            if round % 2 == 1 { desk.wait.pass(); #expect(await eventually { desk.preview.visible != nil }) }
            let component = desk.component, frames = [desk.frame(), desk.frame(Desk.drawing)], writes = desk.windows.writes.count

            try await desk.bench.runtime.disable(["windows.layout"])
            desk.wait.pass()   // 还没到点的那次，关掉之后才到
            for _ in 0..<20 { await Task.yield() }
            #expect(desk.pointer.watched.isEmpty && desk.preview.visible == nil && desk.preview.closes == round && desk.apps.watcherCount == 0 && desk.bench.events.observerCount == hostObservers, "\(round)")
            #expect(await eventually { registrar.handlers.isEmpty } && desk.bench.ledger.entries().isEmpty && !desk.isLive, "\(round)")
            #expect(component.engine.book.windows.isEmpty && component.engine.cycle == nil && component.pendingDrop == nil && component.snapState == .off, "\(round)")
            #expect([desk.frame(), desk.frame(Desk.drawing)] == frames && desk.windows.writes.count == writes, "\(round)")
        }
        withExtendedLifetime(keys) {}
        #expect(desk.saved == settings && desk.bench.failures.isEmpty)
    }
    /// 关掉以后插拔屏幕、换应用、动鼠标都没有反应。
    @Test func 关掉以后什么也不响应() async throws {
        var settings = LayoutSettings(); settings.set(.direct); settings.exclude(.init(bundleID: "test.drawing", name: "画板"))
        let desk = try await Desk(settings: settings), main = desk.main
        _ = try await desk.component.perform(Invocation(action: LayoutComponent.sync, source: .resume))
        try await desk.bench.runtime.disable(["windows.layout"])
        var changes = 0
        let watch = desk.bench.router.changes.observe { changes += 1 }
        desk.plug(main, Desk.tall); desk.apps.switchTo(502); desk.fakes.permissions.changes.send()
        desk.pointer.send(.pressed, at: Self.grip); desk.pointer.send(.dragged, at: Self.grip)
        #expect(changes == 0 && desk.windows.state.withLock { $0.lists == 0 && $0.reads == 0 && $0.writes.isEmpty })
        watch.cancel()
    }
    /// 两块屏上，排除的应用在前台、撤权、键被别人占着，三样各自只影响自己那一处。
    @Test func 排除_撤权_键被占_互不牵连() async throws {
        var settings = LayoutSettings(); settings.exclude(.init(bundleID: "test.drawing", name: "画板"))
        let desk = try await Desk(settings: settings), registrar = FakeRegistrar(), next = LayoutAction.nextDisplay.id, half = LayoutAction.leftHalf.id
        desk.displays.displays.append(Desk.tall)
        registrar.occupied = [Self.key]
        let keys = desk.bench.startHotkeys(registrar, bindings: [half: HotkeyBinding(Self.key), next: HotkeyBinding(KeyCombo(0x7C, [.control, .option, .shift]))])
        _ = try await desk.component.perform(Invocation(action: LayoutComponent.sync, source: .resume))
        #expect(await eventually { keys.state(of: next) == .active } && keys.state(of: half) != .active)
        try await desk.run(.leftHalf)   // 键被占着，菜单照用
        // 排除的应用到前台：键放开，它的窗口不动。
        desk.apps.switchTo(502)
        #expect(await eventually { keys.state(of: next) == .suspended(.notAccepted) } && registrar.handlers.isEmpty)
        #expect(await desk.failure(.nextDisplay, on: Desk.drawing) == .notAccepted)
        // 离开后再试一次；这时那个键也空出来了。
        registrar.occupied = []
        desk.apps.switchTo(501)
        #expect(await eventually { keys.state(of: next) == .active && keys.state(of: half) == .active })
        // 撤权。
        desk.bench.permissions.granted = []; desk.windows.state.withLock { $0.isTrusted = false }
        #expect(await desk.failure(.nextDisplay) == .needsPermission(.accessibility))
        desk.fakes.permissions.changes.send()
        #expect(await eventually { registrar.handlers.isEmpty } && desk.frame(Desk.drawing) == Desk.home && desk.windows.writes.count == 1)
        // 给回来，由用户重新调用，不重放。
        desk.bench.permissions.granted = [.accessibility]; desk.windows.state.withLock { $0.isTrusted = true }
        desk.fakes.permissions.changes.send()
        #expect(await eventually { keys.state(of: next) == .active } && desk.windows.writes.count == 1)
        try await desk.run(.nextDisplay, from: .hotkey)
        #expect(desk.frame() == CGRect(x: 1440, y: -170, width: 540, height: 1890))
    }
}
