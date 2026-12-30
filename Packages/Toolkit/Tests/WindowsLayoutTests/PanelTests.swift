import AppKit
import Contracts
import Testing
import SwiftUI
import ToolkitTestSupport
@testable import WindowsLayout

/// 布局面板（WIN-15）。窗口、屏幕、授权都是替身，面板那扇窗也不会真的建。
@MainActor @Suite struct 布局面板 {
    private static let left = CGRect(x: 0, y: 30, width: 720, height: 870)
    private enum Key { static let left: UInt16 = 0x7B, right: UInt16 = 0x7C, down: UInt16 = 0x7D, up: UInt16 = 0x7E, enter: UInt16 = 0x24, escape: UInt16 = 0x35, tab: UInt16 = 0x30, space: UInt16 = 0x31 }

    /// 打开面板，等后台那次询问回来。
    private func open(_ desk: Desk, on window: ScreenTarget.Window? = Desk.writing, from entry: EntryID = .menu) async throws -> (model: PanelModel, surface: FakePanel) {
        try await desk.bench.run(LayoutComponent.panel, from: entry, target: window.map { .window($0) })
        let surface = try #require(desk.panels.made.last)
        #expect(await eventually { desk.bench.ledger.entries().map(\.label) == ["布局面板"] })
        return (surface.model, surface)
    }
    private func press(_ model: PanelModel, _ keys: UInt16...) { for key in keys { #expect(model.handle(key)) } }
    private func settings(_ change: (inout LayoutSettings) -> Void) -> LayoutSettings { var settings = LayoutSettings(); change(&settings); return settings }
    private let writingApp = AppIdentity(bundleID: "test.writing", name: "写作")
    private func excluded(_ desk: Desk) { LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) { $0.exclude(writingApp) } }

    // MARK: 打开、锁定、收起

    @Test func 三个入口都能打开_锁定那一刻的窗口_再来一次就收起() async throws {
        let action = try #require(LayoutComponent.manifest.actions.first { $0.id == LayoutComponent.panel })
        #expect(action.usesTarget && action.permissions.isEmpty && action.entries == [.menu, .search, .hotkey] && action.suggestedKey == nil)
        #expect(NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil) != nil)
        for entry in [EntryID.menu, .search, .hotkey] {
            let desk = try await Desk(), (model, surface) = try await open(desk, from: entry)
            #expect(model.window == Desk.writing && model.app == writingApp && surface.shows == 1 && surface.areas == [desk.main.visible], "\(entry)")
            // 锁定之后前面换了别的窗口，作用的还是原来那扇。
            desk.windows.raise(Desk.drawing)
            press(model, Key.right, Key.enter)
            #expect(await eventually { desk.frame() == Self.left } && desk.frame(Desk.drawing) == Desk.home, "\(entry)")

            _ = try await open(desk)
            try await desk.bench.run(LayoutComponent.panel, from: entry, target: .window(Desk.drawing))
            #expect(desk.component.panel == nil && desk.panels.made.count == 2 && desk.panels.made[1].closes > 0, "\(entry)")
        }
    }
    /// 打开时什么都没选：误按回车、空格不动窗口。
    @Test func 打开时没有选中_直接回车什么也不做() async throws {
        let desk = try await Desk(), (model, _) = try await open(desk)
        #expect(model.focus == nil && desk.preview.shown.isEmpty)
        press(model, Key.enter, Key.space)
        #expect(desk.component.panel != nil && desk.windows.writes.isEmpty)
    }
    @Test func 各种收起_账上都清零_窗口不动() async throws {
        let ways: [(String, @MainActor (Desk, FakePanel) async throws -> Void)] = [
            ("Esc", { _, surface in _ = surface.model.handle(Key.escape) }),
            ("点外面", { _, surface in surface.close() }),
            ("换了应用", { desk, _ in desk.apps.switchTo(502) }),
            ("锁屏", { desk, _ in desk.bench.events.send(.locked) }),
            ("睡眠", { desk, _ in desk.bench.events.send(.willSleep) }),
            ("关掉组件", { desk, _ in try await desk.bench.runtime.disable(["windows.layout"]) }),
        ]
        for (name, close) in ways {
            let desk = try await Desk(), (model, surface) = try await open(desk)
            press(model, Key.right)
            #expect(desk.preview.visible == Self.left && desk.apps.watcherCount == 1, "\(name)")
            try await close(desk, surface)
            #expect(await eventually { desk.bench.ledger.entries().isEmpty }, "\(name)")
            #expect(desk.preview.visible == nil && desk.preview.closes >= 1 && desk.apps.watcherCount == 0 && surface.closes > 0, "\(name)")
            #expect(desk.windows.writes.isEmpty && desk.bench.instance(LayoutComponent.self)?.panel == nil, "\(name)")
            // 收起以后迟到的操作什么也不做。
            model.run(.leftHalf); model.hover(.rightHalf, true); model.reload()
            #expect(desk.preview.visible == nil && desk.windows.writes.isEmpty, "\(name)")
        }
    }
    /// 对方应用反应慢，第一扇的查询还没回来就又开了几扇：关掉组件时照样等到它。
    @Test(arguments: [[11], [0], [11, 0, 22]]) func 查询没回来就再打开_关掉组件也不残留(_ later: [Int]) async throws {
        let known = [11: Desk.writing, 22: Desk.drawing]
        let desk = try await Desk(grace: .seconds(30)), stall = DispatchSemaphore(value: 0)
        desk.windows.state.withLock { $0.stall = stall }
        try await desk.bench.run(LayoutComponent.panel, target: .window(Desk.writing))
        #expect(await eventually { desk.windows.state.withLock { $0.stall == nil } })
        for window in later {
            desk.component.panel?.close()
            try await desk.bench.run(LayoutComponent.panel, target: known[window].map { .window($0) })
        }
        // 后开的不必等前面那次。
        #expect(await eventually { desk.component.panel?.state == (later.last == 0 ? .noWindow : .ready) && desk.bench.ledger.entries().map(\.label).sorted() == ["布局面板", "查看窗口"] })
        var isOff = false
        let off = Task { defer { isOff = true }; try await desk.bench.runtime.disable(["windows.layout"]) }
        #expect(await eventually { isOff } == false, "没等它就关完了")
        stall.signal()
        try await off.value
        #expect(desk.bench.ledger.entries().isEmpty && desk.windows.writes.isEmpty)
    }
    /// 从搜索打开时，原来的应用会重新到前台。
    @Test func 原来的应用回到前台_不收起() async throws {
        let desk = try await Desk(), (_, surface) = try await open(desk)
        desk.apps.switchTo(501)
        #expect(desk.component.panel != nil && surface.closes == 0)
        surface.close()
        desk.apps.switchTo(502)
        _ = try await open(desk, on: nil)
        desk.apps.switchTo(502)
        #expect(desk.component.panel != nil)
        desk.apps.switchTo(501)
        #expect(desk.component.panel == nil)
    }
    @Test func 十轮开关没有残留() async throws {
        let desk = try await Desk()
        for round in 1...10 {
            let (model, _) = try await open(desk)
            press(model, Key.right, Key.right)
            if round % 2 == 0 { press(model, Key.escape) } else { try await desk.bench.runtime.disable(["windows.layout"]); try desk.bench.runtime.enable(["windows.layout"]); try await desk.start() }
            #expect(await eventually { desk.bench.ledger.entries().isEmpty } && desk.apps.watcherCount == 0 && desk.preview.visible == nil, "\(round)")
        }
        #expect(desk.panels.made.count == 10 && desk.windows.writes.isEmpty && desk.bench.failures.isEmpty)
    }

    // MARK: 预览与执行（A25）

    /// 把能选的每一格都走一遍，写入次数一直是零；预览与真的执行出来的一致。
    @Test func 预览不写窗口_执行只写一次_落点一致_能还原() async throws {
        for (screens, name) in [([Desk.tall], "接着竖屏"), ([], "一块屏")] {
            let desk = try await Desk(settings: settings { $0.screenMargin = 8; $0.windowGap = 8 })
            desk.displays.displays += screens
            for action in LayoutAction.allCases where action != .restore && (action.displayStep == nil || !screens.isEmpty) {
                desk.windows[Desk.writing].traits.frame = Desk.home
                let (model, _) = try await open(desk), before = desk.windows.writes.count
                model.hover(action, true)
                let landing = try #require(desk.preview.visible, "\(name) \(action)")
                #expect(desk.windows.writes.count == before && desk.frame() == Desk.home && desk.preview.below == nil, "\(name) \(action)")
                press(model, Key.enter)
                #expect(desk.preview.visible == nil && desk.component.panel == nil, "先收起再动窗口")
                #expect(await eventually { desk.windows.writes.count == before + 1 && desk.bench.router.sessions.isEmpty }, "\(name) \(action)")
                #expect(desk.frame() == landing, "\(name) \(action)")

                let (again, _) = try await open(desk)
                again.hover(.restore, true)
                #expect(desk.preview.visible == Desk.home, "\(name) \(action)")
                again.run(.restore)
                #expect(await eventually { desk.frame() == Desk.home && desk.bench.router.sessions.isEmpty }, "\(name) \(action)")
            }
            #expect(desk.bench.failures.isEmpty && desk.frame(Desk.drawing) == Desk.home)
        }
    }
    @Test func 连按切换大小时_预览的是下一步() async throws {
        let desk = try await Desk(settings: settings { $0.cycleSizes = true })
        for width: CGFloat in [720, 960, 480] {
            let (model, _) = try await open(desk)
            press(model, Key.right)
            #expect(desk.preview.visible?.width == width)
            press(model, Key.enter)
            #expect(await eventually { desk.frame().width == width && desk.bench.router.sessions.isEmpty })
        }
    }
    @Test func 执行时走自己的入口_失败照样有提示() async throws {
        let handoff = FakeHandoff(), desk = try await Desk(handoff: handoff), (model, _) = try await open(desk)
        desk.windows[Desk.writing].canPlace = false
        model.run(.maximize)
        #expect(await eventually { desk.fakes.notices.visible.map(\.title) == ["「写作」的窗口不能移动"] })
        #expect(handoff.calls.map(\.action) == ["windows.maximize"] && handoff.calls[0].entry == .windowPanel && handoff.calls[0].target == .window(Desk.writing))
    }
    /// 指针扫过几格：先进新的、后出旧的也不丢；离开就收掉落点框。
    @Test func 悬停换格与离开() async throws {
        let desk = try await Desk(), (model, _) = try await open(desk)
        model.hover(.leftHalf, true); model.hover(.rightHalf, true); model.hover(.leftHalf, false)
        #expect(model.chosen == .rightHalf && desk.preview.visible?.minX == 720)
        model.hover(.restore, true)   // 变淡的
        #expect(model.chosen == nil && desk.preview.visible == nil)
        model.hover(.maximize, true); model.hover(.maximize, false)
        #expect(model.focus == nil && desk.preview.visible == nil && desk.windows.writes.isEmpty)
    }

    // MARK: 键盘

    @Test func 方向键跳过变淡的格_每一格都走得到() async throws {
        let desk = try await Desk(), (model, _) = try await open(desk), all = LayoutAction.allCases
        // 一块屏、没有还原记录：还原、上一屏、下一屏变淡。
        #expect(Set(all).subtracting(model.enabled) == [.restore, .previousDisplay, .nextDisplay])
        var walked: [LayoutAction] = []
        for _ in 0..<18 { press(model, Key.right); walked.append(try #require(model.chosen)) }
        #expect(walked == all.filter(model.enabled.contains))
        press(model, Key.right)
        #expect(model.chosen == .lastTwoThirds)
        press(model, Key.up); #expect(model.chosen == .larger)
        press(model, Key.up); #expect(model.chosen == .center)
        press(model, Key.right, Key.right); #expect(model.chosen == .maxHeight)
        press(model, Key.down); #expect(model.chosen == .smaller)     // 正下方是还原，取最近的
        press(model, Key.left, Key.left, Key.left, Key.left, Key.left, Key.left); #expect(model.chosen == .maxHeight)
        #expect(!model.handle(0x00))
    }
    @Test func 大小固定时贴边与换屏都走得到() async throws {
        let desk = try await Desk()
        desk.displays.displays.append(Desk.tall); desk.windows[Desk.writing].traits.canResize = false
        let (model, _) = try await open(desk)
        #expect(await eventually { model.state == .sizeFixed } && model.enabled == [.leftHalf, .rightHalf, .center, .previousDisplay, .nextDisplay])
        press(model, Key.down); #expect(model.chosen == .leftHalf)
        press(model, Key.right); #expect(model.chosen == .rightHalf)
        press(model, Key.right); #expect(model.chosen == .center)
        press(model, Key.down); #expect(model.chosen == .previousDisplay)
        press(model, Key.right); #expect(model.chosen == .nextDisplay)
        press(model, Key.up); #expect(model.chosen == .center)
        press(model, Key.space)
        #expect(await eventually { desk.frame() == CGRect(x: 320, y: 165, width: 800, height: 600) })
    }
    @Test func Tab在格子与右上角的按钮之间换() async throws {
        let desk = try await Desk(), (model, _) = try await open(desk)
        press(model, Key.tab); #expect(model.focus == .button && desk.preview.visible == nil)
        press(model, Key.tab); #expect(model.chosen == .leftHalf)
        press(model, Key.tab, Key.enter)
        #expect(desk.fakes.reveal.targets == [.feature("windows")] && desk.component.panel == nil && desk.windows.writes.isEmpty)
    }

    /// 键盘焦点不在格子上，旁白要靠播报才知道换到了哪里；与格子自己的名字相同。
    @Test func 键盘换选会念出来_悬停不念() async throws {
        let desk = try await Desk(), arrow = KeyCombo(0x7B, [.control, .option])
        desk.fakes.shortcuts.combos = ["windows.leftHalf": arrow]
        let (model, surface) = try await open(desk)
        model.hover(.maximize, true); model.hover(.maximize, false)
        #expect(surface.said.isEmpty)
        press(model, Key.right, Key.right); #expect(surface.said == ["左半屏，\(arrow.spokenText)", "右半屏"])
        press(model, Key.left, Key.left); #expect(surface.said.count == 3)     // 已经在头上，没有换就不念
        press(model, Key.tab); #expect(surface.said.last == "窗口设置")
        press(model, Key.tab, Key.enter); #expect(surface.said.count == 5 && desk.component.panel == nil)

        desk.displays.displays = [Desk.tall]
        let (tall, other) = try await open(desk)
        tall.hover(.centerThird, true); press(tall, Key.left)
        #expect(other.said == ["上三分之一"])
    }

    // MARK: 状态（WinPanelStates）

    @Test func 有另一块屏_有还原记录_全部可用_键照实显示() async throws {
        let desk = try await Desk(), arrow = KeyCombo(0x7B, [.control, .option])
        desk.displays.displays.append(Desk.tall)
        try await desk.run(.leftHalf)
        desk.fakes.shortcuts.combos = ["windows.leftHalf": arrow]
        let (model, surface) = try await open(desk)
        #expect(model.state == .ready && !model.isPortrait && model.enabled.count == 21 && model.keys == [.leftHalf: arrow])
        surface.close()
        desk.fakes.shortcuts.paused = ["windows.layout"]      // 「快捷键」开关关着
        #expect(try await open(desk).model.keys.isEmpty)
        // 用户自己挪过，就没有可还原的了。
        desk.windows[Desk.writing].traits.frame = Desk.home.offsetBy(dx: 50, dy: 0)
        desk.component.panel?.refresh()
        #expect(desk.component.panel?.enabled.count == 20)
    }
    @Test func 没有窗口_不该动的窗口_都说没有可移动的窗口() async throws {
        let ways: [(String, @MainActor (Desk) -> ScreenTarget.Window?)] = [
            ("没有目标", { _ in nil }),
            ("本应用自己的", { _ in ScreenTarget.Window(number: 5, processID: 999) }),
            ("最小化", { $0.windows[Desk.writing].traits.isMinimized = true; return Desk.writing }),
            ("全屏", { $0.windows[Desk.writing].traits.isFullScreen = true; return Desk.writing }),
            ("不能移动", { $0.windows[Desk.writing].traits.canMove = false; return Desk.writing }),
            ("对不上", { $0.windows[Desk.writing].fault = .notFound; return Desk.writing }),
        ]
        for (name, make) in ways {
            let desk = try await Desk(), window = make(desk), (model, _) = try await open(desk, on: window)
            #expect(await eventually { model.state == .noWindow }, "\(name)")
            #expect(model.enabled.isEmpty, "\(name)")
            press(model, Key.right, Key.enter); model.run(.leftHalf)
            #expect(model.focus == nil && desk.windows.writes.isEmpty && desk.component.panel != nil, "\(name)")
        }
    }
    @Test func 对方没有及时回应_先当它能动() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].fault = .unresponsive
        let (model, _) = try await open(desk)
        #expect(model.state == .ready && model.enabled.count == 18)
    }
    /// 面板开着时窗口没了：换格、执行之前都会发现，编号换了主人也不动别的窗口。
    @Test func 开着时窗口关了_给出状态_不动别的窗口() async throws {
        let desk = try await Desk(), (model, _) = try await open(desk)
        press(model, Key.right)
        #expect(desk.preview.visible != nil)
        desk.windows.close(Desk.writing)
        press(model, Key.enter)
        #expect(model.state == .noWindow && model.enabled.isEmpty && model.focus == nil && desk.preview.visible == nil && desk.component.panel != nil)
        press(model, Key.right, Key.enter)
        #expect(desk.windows.writes.isEmpty && desk.frame(Desk.drawing) == Desk.home)
    }
    /// 核对之后、执行之前才关：由路由判定，说一声。
    @Test func 按下那一刻才关() async throws {
        let handoff = FakeHandoff(), desk = try await Desk(handoff: handoff), (model, _) = try await open(desk)
        handoff.answer = { () throws(ActionError) in throw .stale }
        model.run(.leftHalf)
        #expect(await eventually { desk.fakes.notices.visible.map(\.title) == ["没有可移动的窗口"] } && desk.windows.writes.isEmpty)
    }
    @Test func 开着时插拔屏幕_重摆并重算() async throws {
        let desk = try await Desk(), main = desk.main, (model, surface) = try await open(desk)
        model.hover(.leftHalf, true)
        desk.plug(main, Desk.tall)
        #expect(model.enabled.contains(.nextDisplay) && desk.preview.visible == Self.left && surface.areas.count == 2)
        // 主屏拔掉，窗口留在竖屏上。
        desk.windows[Desk.writing].traits.frame = CGRect(x: 1500, y: 100, width: 800, height: 600)
        desk.plug(Desk.tall)
        #expect(model.isPortrait && !model.enabled.contains(.nextDisplay) && surface.areas.last == Desk.tall.visible)
        #expect(desk.preview.visible == CGRect(x: 1440, y: -170, width: 540, height: 1890) && desk.windows.writes.isEmpty && model.state == .ready)
    }
    @Test func 窗口在竖屏上_三分类是上中下() async throws {
        let desk = try await Desk()
        desk.displays.displays.append(Desk.tall)
        desk.windows[Desk.writing].traits.frame = CGRect(x: 1500, y: 100, width: 800, height: 600)
        let (model, surface) = try await open(desk)
        #expect(model.isPortrait && surface.areas == [Desk.tall.visible])
        model.hover(.firstThird, true)
        #expect(desk.preview.visible == CGRect(x: 1440, y: -170, width: 1080, height: 630))
        model.run(.firstThird)
        #expect(await eventually { desk.frame() == CGRect(x: 1440, y: -170, width: 1080, height: 630) })
    }
    @Test func 应用已排除_照样能打开_取消排除后马上可用() async throws {
        let desk = try await Desk(settings: settings { $0.exclude(writingApp) })
        try await desk.sync(.settings)
        #expect(desk.component.availability(of: "windows.leftHalf") == .notAccepted && desk.component.availability(of: LayoutComponent.panel) == nil)
        let (model, surface) = try await open(desk)
        #expect(model.state == .excluded && model.enabled.isEmpty)
        press(model, Key.tab, Key.enter)
        #expect(surface.said == ["取消排除", "窗口设置"])   // 按钮换了用处也要念
        #expect(desk.saved.excluded.isEmpty && model.state == .ready && model.enabled.count == 18 && desk.component.availability(of: "windows.leftHalf") == nil)
        model.run(.leftHalf)
        #expect(await eventually { desk.frame() == Self.left })
    }

    // MARK: 权限

    private func revoke(_ desk: Desk) { desk.bench.permissions.granted = []; desk.windows.state.withLock { $0.isTrusted = false } }
    /// 当场就给，是用户已经先去系统设置里打开了；平常的样子见下面「去系统设置里打开」。
    @Test func 没问过权限_去允许_当场给了就能用() async throws {
        let desk = try await Desk()
        revoke(desk)
        desk.bench.permissions.onRequest = { [weak desk] _ in desk?.windows.state.withLock { $0.isTrusted = true }; return true }
        let (model, surface) = try await open(desk)
        #expect(model.state == .needsPermission && model.enabled.isEmpty && desk.bench.permissions.asked.isEmpty)
        press(model, Key.enter)   // 它是主按钮，不必先选中
        #expect(await eventually { model.state == .ready && surface.closesOnResign })
        #expect(surface.stays == [true, false] && surface.shows == 2 && desk.bench.permissions.asked == [.accessibility] && model.enabled.count == 18)
        model.run(.leftHalf)
        #expect(await eventually { desk.frame() == Self.left })
    }
    @Test func 去允许却没给_面板留着说明_再按就去系统设置() async throws {
        let desk = try await Desk()
        revoke(desk)
        desk.bench.permissions.onRequest = { _ in false }
        let (model, surface) = try await open(desk)
        model.pressButton(); model.pressButton()   // 连按只问一次
        #expect(await eventually { surface.stays == [true, false] })
        #expect(model.state == .needsPermission && desk.component.panel != nil && desk.bench.permissions.asked == [.accessibility] && desk.bench.failures.isEmpty)
        model.pressButton()
        #expect(desk.fakes.reveal.targets == [.permission(.accessibility)] && desk.component.panel == nil)
        // 问过没给：入口收起、键放开（WIN-02）。
        #expect(desk.component.availability(of: LayoutComponent.panel) == .notAccepted)
    }
    /// 系统的请求不等用户答复就返回没给，随后系统设置到了前台：面板收起，不重放，授权后重新打开就能用（WIN-02）。
    @Test func 去系统设置里打开_面板收起_授权后重新打开() async throws {
        let desk = try await Desk()
        desk.apps.processes[503] = AppIdentity(bundleID: "com.apple.systempreferences", name: "系统设置")
        try await desk.sync(.settings)
        revoke(desk)
        desk.bench.permissions.onRequest = { _ in false }
        let (model, surface) = try await open(desk)
        press(model, Key.enter)
        #expect(await eventually { surface.stays == [true, false] } && desk.component.panel != nil)
        desk.apps.switchTo(503)
        #expect(desk.component.panel == nil && surface.closes > 0 && desk.apps.watcherCount == 0)
        #expect(await eventually { desk.bench.ledger.entries().isEmpty })
        #expect(desk.component.availability(of: LayoutComponent.panel) == .notAccepted)

        desk.bench.permissions.granted = [.accessibility]; desk.windows.state.withLock { $0.isTrusted = true }
        desk.fakes.permissions.changes.send()
        #expect(desk.component.availability(of: LayoutComponent.panel) == nil && desk.panels.made.count == 1 && desk.windows.writes.isEmpty)
        let (again, _) = try await open(desk)
        #expect(again.state == .ready && again.enabled.count == 18)
    }
    @Test func 开着时撤权_给回来() async throws {
        let desk = try await Desk(), (model, _) = try await open(desk)
        press(model, Key.right)
        revoke(desk); desk.fakes.permissions.changes.send()
        #expect(model.state == .needsPermission && desk.preview.visible == nil && model.focus == nil)
        desk.bench.permissions.granted = [.accessibility]; desk.windows.state.withLock { $0.isTrusted = true }
        desk.fakes.permissions.changes.send()
        #expect(await eventually { model.state == .ready } && desk.windows.writes.isEmpty)
    }
    @Test func 问着权限时关掉组件_没有残留() async throws {
        let desk = try await Desk(), gate = Gate()
        revoke(desk)
        desk.bench.permissions.onRequest = { _ in await gate.wait(); return true }
        let (model, surface) = try await open(desk)
        model.pressButton()
        try await desk.bench.runtime.disable(["windows.layout"])
        #expect(desk.bench.ledger.entries().isEmpty && surface.closes > 0 && surface.shows == 1)
        gate.open()
    }
}

/// 画板 WinPanel、WinPanelStates。放在从不显示的窗口里排版。
@MainActor @Suite struct 布局面板界面 {
    private func page(_ desk: Desk, on window: ScreenTarget.Window? = Desk.writing, wait state: PanelModel.State) async throws -> (page: Offscreen, model: PanelModel) {
        try await desk.bench.run(LayoutComponent.panel, target: window.map { .window($0) })
        let model = try #require(desk.component.panel)
        #expect(await eventually { model.state == state && desk.bench.ledger.entries().count == 1 })
        return (.host(PanelView(model: model)), model)
    }
    private func texts(_ page: Offscreen) -> [String] { page.elements.compactMap { ($0.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? $0.label } }

    @Test func 绑了键的高一些_旁白读得到名称与键() async throws {
        let desk = try await Desk(), (plain, _) = try await page(desk, wait: .ready)
        #expect(plain.size == CGSize(width: 540, height: 216))
        desk.component.panel?.close()
        desk.fakes.shortcuts.combos = ["windows.leftHalf": KeyCombo(0x7B, [.control, .option]), "windows.restore": KeyCombo(0x33, [.control, .option])]
        let (page, model) = try await page(desk, wait: .ready), left = try #require(page.find("windows.panel.leftHalf"))
        #expect(page.size == CGSize(width: 540, height: 270))
        #expect(left.role == .button && left.isEnabled && left.label == "左半屏，\(KeyCombo(0x7B, [.control, .option]).spokenText)")
        #expect(page.find("windows.panel.restore")?.isEnabled == false && page.find("windows.panel.restore")?.label == "还原")
        #expect(texts(page).contains("写作") && page.find("windows.panel.button")?.label == "窗口设置")
        // 7 列 3 行，一格不少；相邻两格的范围挨着，指针扫过去落点框不闪。
        let cells = LayoutAction.allCases.compactMap { page.find("windows.panel.\($0.rawValue)")?.frame }
        #expect(cells.count == 21 && Set(cells.map { $0.minY.rounded() }).count == 3 && abs(cells[1].minX - cells[0].maxX) < 1, "\(cells)")
        left.press()
        #expect(await eventually { desk.frame() == CGRect(x: 0, y: 30, width: 720, height: 870) } && desk.component.panel == nil)
        _ = model
    }
    @Test func 各种状态的头部() async throws {
        var excluded = LayoutSettings(); excluded.exclude(AppIdentity(bundleID: "test.writing", name: "写作"))
        let cases: [(PanelModel.State, LayoutSettings?, [String], String)] = [
            (.noWindow, nil, ["没有可移动的窗口"], "窗口设置"), (.needsPermission, nil, ["移动窗口需要「\(Permission.accessibility.shortName)」权限"], "去允许"),
            (.sizeFixed, nil, ["写作", "窗口大小固定"], "窗口设置"), (.excluded, excluded, ["写作", "已排除"], "取消排除"),
        ]
        for (state, settings, words, button) in cases {
            let desk = try await Desk(settings: settings)
            if state == .needsPermission { desk.windows.state.withLock { $0.isTrusted = false } }
            if state == .sizeFixed { desk.windows[Desk.writing].traits.canResize = false }
            let (page, _) = try await page(desk, on: state == .noWindow ? nil : Desk.writing, wait: state)
            #expect(page.size == CGSize(width: 540, height: 216) && words.allSatisfy(texts(page).contains), "\(state) \(texts(page))")
            #expect(page.find("windows.panel.button")?.label == button, "\(state)")
            #expect(LayoutAction.allCases.filter { page.find("windows.panel.\($0.rawValue)")?.isEnabled == true } == (state == .sizeFixed ? [.leftHalf, .rightHalf, .center] : []), "\(state)")
        }
    }
    @Test func 竖屏上换成竖屏的叫法() async throws {
        let desk = try await Desk()
        desk.displays.displays = [Desk.tall]
        let (page, _) = try await page(desk, wait: .ready)
        #expect(["firstThird", "centerThird", "lastThird", "firstTwoThirds", "lastTwoThirds"].map { page.find("windows.panel.\($0)")?.label } == ["上三分之一", "中三分之一", "下三分之一", "上三分之二", "下三分之二"])
        #expect(page.size.height == 216)
    }
    @Test func 摆在可用区右上角_离边八点() {
        #expect(LayoutPanel.corner(CGSize(width: 540, height: 270), in: CGRect(x: 1440, y: 40, width: 1200, height: 800)) == CGRect(x: 2092, y: 562, width: 540, height: 270))
    }
    /// 真的那扇面板，只建不显示：按键先交给状态，带修饰键的放行，关掉时告诉状态。
    @Test func 面板窗口接得住键盘_关掉就收尾() async throws {
        let desk = try await Desk(), (_, model) = try await page(desk, wait: .ready), panel = LayoutPanel(model)
        func press(_ key: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws {
            panel.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key)))
        }
        #expect(panel.style.takesKeyboard && panel.style.closesOnResign && !panel.isVisible && panel.title == "窗口布局" && panel.styleMask.contains(.nonactivatingPanel))
        panel.place(in: desk.main.visible)
        #expect(panel.frame.size == CGSize(width: 540, height: 216) && panel.frame.maxX == 1432)
        try press(0x7C, [.function, .numericPad]); #expect(model.chosen == .leftHalf)   // 方向键自带这两个标记
        try press(0x7C, [.control, .option]); #expect(model.chosen == .leftHalf)
        try press(0x35)
        #expect(desk.component.panel == nil && desk.windows.writes.isEmpty)
        let (_, next) = try await self.page(desk, wait: .ready), other = LayoutPanel(next)
        other.close()
        #expect(desk.component.panel == nil && desk.preview.visible == nil)
    }
}
