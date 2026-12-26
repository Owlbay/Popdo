import AppKit
import Contracts
import Hotkeys
import Testing
import ToolkitTestSupport
@testable import WindowsLayout

@MainActor @Suite struct 入口与可用性 {
    private let left = CGRect(x: 0, y: 30, width: 720, height: 870)

    /// A33：菜单、搜索、快捷键作用于触发前那扇窗，结果一致。
    @Test func 三个入口落在同一扇窗的同一处() async throws {
        for entry in [EntryID.menu, .search, .hotkey] {
            let desk = try await Desk()
            desk.apps.switchTo(502)   // 触发之后前台换了应用
            try await desk.run(.leftHalf, on: Desk.writing, from: entry)
            #expect(desk.frame() == left && desk.frame(Desk.drawing) == Desk.home, "\(entry)")
        }
    }
    @Test func 二十一个动作的编号_次序_标题与建议键() {
        let actions = LayoutComponent.manifest.actions.filter { LayoutAction($0.id) != nil }
        #expect(actions.map(\.id.rawValue) == ["leftHalf", "rightHalf", "topHalf", "bottomHalf", "center", "maximize", "maxHeight", "topLeft", "topRight", "bottomLeft", "bottomRight",
                                               "larger", "smaller", "restore", "firstThird", "centerThird", "lastThird", "firstTwoThirds", "lastTwoThirds", "previousDisplay", "nextDisplay"].map { "windows." + $0 })
        #expect(actions.map(\.title) == ["左半屏", "右半屏", "上半屏", "下半屏", "居中", "最大化", "最大高度", "左上角", "右上角", "左下角", "右下角", "放大", "缩小", "还原",
                                         "左三分之一", "中三分之一", "右三分之一", "左三分之二", "右三分之二", "上一屏", "下一屏"])
        // ← → ↑ ↓ C ⏎，1 2 3 4，⌫，D F G E T，← →；最大高度、放大、缩小没有。
        let codes: [UInt16?] = [0x7B, 0x7C, 0x7E, 0x7D, 0x08, 0x24, nil, 0x12, 0x13, 0x14, 0x15, nil, nil, 0x33, 0x02, 0x03, 0x05, 0x0E, 0x11, 0x7B, 0x7C]
        #expect(actions.map { $0.suggestedKey?.keyCode } == codes)
        #expect(actions.compactMap(\.suggestedKey).allSatisfy { $0.modifiers.isSuperset(of: [.control, .option]) && !$0.modifiers.contains(.command) })
        #expect(Set(actions.compactMap(\.suggestedKey)).count == 18)
        for action in actions {
            #expect(action.usesTarget && action.permissions == [.accessibility] && action.accepts == [.empty])
            #expect(NSImage(systemSymbolName: action.symbol ?? "", accessibilityDescription: nil) != nil, "\(action.title) 的图标 \(action.symbol ?? "")")
        }
        let sorted = actions.sorted { $0.placement.order < $1.placement.order }
        #expect(sorted.map(\.placement.section) == sorted.map(\.placement.section).sorted() && sorted.last?.title == "还原")
        // 竖屏的叫法也搜得到。
        let turned = LayoutAction.allCases.filter { $0.title(isPortrait: true) != $0.title() }
        #expect(turned.count == 4 && turned.allSatisfy { one in actions.first { $0.id == one.id }?.aliases == ["窗口布局", one.title(isPortrait: true)] })
    }
    @Test func 默认关闭_不占键() async throws {
        #expect(!LayoutComponent.manifest.enabledByDefault)
        let desk = try await Desk(), registrar = FakeRegistrar()
        let keys = desk.bench.startHotkeys(registrar)
        #expect(registrar.handlers.isEmpty && registrar.attempts == 0 && keys.state(of: "windows.leftHalf") == .unbound)
    }
    /// 冲突不覆盖旧键；清除按键不影响菜单与搜索。
    @Test func 绑键冲突与清除() async throws {
        let desk = try await Desk(), registrar = FakeRegistrar(), old = KeyCombo(0x7B, [.control, .command])
        let keys = desk.bench.startHotkeys(registrar, bindings: ["windows.leftHalf": HotkeyBinding(old)])
        registrar.occupied = [KeyCombo(0x7B, [.control, .option])]
        let failed = keys.apply(Dictionary(uniqueKeysWithValues: LayoutAction.allCases.compactMap { action in keys.suggested(for: action.id).map { (action.id, $0) } }))
        #expect(Array(failed.keys) == ["windows.leftHalf"] && keys.shortcut(for: "windows.leftHalf") == old && keys.state(of: "windows.rightHalf") == .active)
        #expect(throws: BindFailure.usedBy("windows.rightHalf")) { try keys.bind("windows.larger", to: HotkeyBinding(KeyCombo(0x7C, [.control, .option]))) }
        keys.clear("windows.leftHalf")
        #expect(keys.shortcut(for: "windows.leftHalf") == nil && registrar.handlers[old] == nil)
        try await desk.run(.leftHalf, from: .search)
        #expect(desk.frame() == left)
        try await desk.bench.runtime.disable(["windows.layout"])
        #expect(await eventually { registrar.handlers.isEmpty })
    }
    @Test func 只有一块屏时换屏不出现也不占键() async throws {
        let desk = try await Desk(), registrar = FakeRegistrar()
        let keys = desk.bench.startHotkeys(registrar, bindings: ["windows.nextDisplay": HotkeyBinding(KeyCombo(0x7C, [.control, .option, .shift])), "windows.leftHalf": HotkeyBinding(KeyCombo(0x7B, [.control, .option]))])
        #expect(desk.component.availability(of: "windows.nextDisplay") == .notAccepted && desk.component.availability(of: "windows.previousDisplay") == .notAccepted)
        #expect(keys.state(of: "windows.nextDisplay") == .suspended(.notAccepted) && keys.state(of: "windows.leftHalf") == .active)
        #expect(await desk.failure(.nextDisplay) == .notAccepted)
        #expect(desk.windows.writes.isEmpty)
    }

    // MARK: 目标与权限

    /// 执行前窗口没了：由路由判定，组件收不到，自然没有写入。
    @Test func 目标失效就取消() async {
        let bench = RouterBench(LayoutComponent.self)
        bench.targetIsCurrent = false
        await #expect(throws: ActionError.stale) { try await bench.router.start(Invocation(action: "windows.leftHalf", source: .menu, target: .window(Desk.writing))).value.get() }
        #expect(bench.instance(LayoutComponent.self) == nil)
    }
    @Test func 没给权限_不读不写_拒绝之后不占键() async throws {
        let desk = try await Desk(), registrar = FakeRegistrar()
        let keys = desk.bench.startHotkeys(registrar, bindings: ["windows.leftHalf": HotkeyBinding(KeyCombo(0x7B, [.control, .option]))])
        desk.bench.permissions.granted = []
        // 没问过时留着入口，点了才说明并请求。
        #expect(desk.component.availability(of: "windows.leftHalf") == nil)
        #expect(await desk.failure(.leftHalf) == .needsPermission(.accessibility))
        #expect(desk.bench.permissions.asked == [.accessibility] && desk.windows.state.withLock { $0.reads } == 0 && desk.windows.writes.isEmpty)
        try await desk.sync(.settings)   // 开始听授权变化
        desk.fakes.permissions.changes.send()
        #expect(await eventually { keys.state(of: "windows.leftHalf") == .suspended(.notAccepted) } && registrar.handlers.isEmpty)
        desk.bench.permissions.granted = [.accessibility]
        desk.fakes.permissions.changes.send()
        #expect(await eventually { keys.state(of: "windows.leftHalf") == .active })
        try await desk.run(.leftHalf); #expect(desk.frame() == left)
    }
    /// 用着用着在系统设置里关了：读写都被拒，报缺权限，不当成应用的问题。
    @Test func 中途撤销权限() async throws {
        let desk = try await Desk()
        desk.windows.state.withLock { $0.isTrusted = false }
        #expect(await desk.failure(.leftHalf) == .needsPermission(.accessibility))
        #expect(desk.frame() == Desk.home && desk.fakes.notices.shown.isEmpty && desk.component.engine.book.windows.isEmpty)
    }

    // MARK: 排除

    @Test func 排除的应用_不动它的窗口_在前台时把键还给它() async throws {
        var settings = LayoutSettings(); settings.exclude(.init(bundleID: "test.drawing", name: "画板"))
        let desk = try await Desk(settings: settings), registrar = FakeRegistrar()
        let keys = desk.bench.startHotkeys(registrar, bindings: ["windows.leftHalf": HotkeyBinding(KeyCombo(0x7B, [.control, .option]))])
        try await desk.run(.leftHalf)
        #expect(await desk.failure(.leftHalf, on: Desk.drawing) == .notAccepted)
        #expect(desk.frame(Desk.drawing) == Desk.home && desk.fakes.notices.shown.isEmpty)
        desk.apps.switchTo(502)
        #expect(await eventually { keys.state(of: "windows.leftHalf") == .suspended(.notAccepted) } && registrar.handlers.isEmpty)
        desk.apps.switchTo(501)
        #expect(await eventually { keys.state(of: "windows.leftHalf") == .active })
    }
    /// 正式的路由与快捷键中心。「布局面板」「拖动吸附」的键也还给它，菜单与搜索里的入口一直在：「取消排除」就在面板里。
    @Test func 排除的应用在前台_面板与吸附只放开键_切走就拿回来() async throws {
        let extra = [LayoutComponent.panel, LayoutComponent.snapToggle], half: ActionID = "windows.leftHalf", combos = [KeyCombo(0x23, [.control, .option]), KeyCombo(0x01, [.control, .option]), KeyCombo(0x7B, [.control, .option])]
        var settings = LayoutSettings(); settings.exclude(.init(bundleID: "test.drawing", name: "画板"))
        let desk = try await Desk(settings: settings), registrar = FakeRegistrar(), router = desk.bench.router
        let keys = desk.bench.startHotkeys(registrar, bindings: Dictionary(uniqueKeysWithValues: zip(extra + [half], combos.map { HotkeyBinding($0) })))
        func isListed(_ id: ActionID) -> Bool { [EntryID.menu, .search].allSatisfy { entry in router.actions(for: .empty, from: entry).contains { $0.id == id } } }
        try await desk.sync(.resume)
        #expect(Set(registrar.handlers.keys) == Set(combos))
        for _ in 1...2 {
            desk.apps.switchTo(502)
            #expect(registrar.handlers.isEmpty && !isListed(half))
            for id in extra { #expect(keys.state(of: id) == .suspended(.notAccepted) && keys.shortcut(for: id) == nil && isListed(id), "\(id)") }
            desk.apps.switchTo(501)
            #expect(Set(registrar.handlers.keys) == Set(combos) && isListed(half) && extra.allSatisfy(isListed))
        }
        // 排除期间被别的应用占了去：回来时记成冲突，再切一次就重新试。
        desk.apps.switchTo(502); registrar.occupied = [combos[0]]; desk.apps.switchTo(501)
        #expect(keys.state(of: LayoutComponent.panel) == .conflicted(.occupied) && keys.state(of: LayoutComponent.snapToggle) == .active)
        registrar.occupied = []; desk.apps.switchTo(502); desk.apps.switchTo(501)
        #expect(Set(registrar.handlers.keys) == Set(combos))
        // 在面板里取消排除，键当场回来。
        desk.apps.switchTo(502)
        try await desk.bench.run(LayoutComponent.panel, target: .window(Desk.drawing))
        let model = try #require(desk.component.panel)
        #expect(model.state == .excluded && registrar.handlers.isEmpty)
        model.pressButton()
        #expect(model.state == .ready && Set(registrar.handlers.keys) == Set(combos))
    }
    @Test func 没有排除名单时不听前台变化() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf)
        #expect(desk.apps.watcherCount == 0)
        LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) { $0.exclude(.init(bundleID: "test.drawing", name: "画板")) }
        try await desk.sync(.settings)
        #expect(desk.apps.watcherCount == 1)
        LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) { $0.excluded = [] }
        try await desk.sync(.settings)
        #expect(desk.apps.watcherCount == 0)
    }
    @Test func 提示上的排除_加进名单并立即生效() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].traits.canMove = false
        #expect(await desk.failure(.leftHalf) == told("「写作」的窗口不能移动"))
        #expect(desk.fakes.notices.press("排除"))
        #expect(desk.saved.excluded == [ExcludedApp(bundleID: "test.writing", name: "写作")] && desk.fakes.notices.visible.isEmpty)
        #expect(desk.component.availability(of: "windows.leftHalf") == .notAccepted)
        #expect(await desk.failure(.leftHalf) == .notAccepted)
    }
    /// 「还原」「重试」发出的是对同一扇窗的还原，不看现在前台是谁。
    @Test func 提示上的还原与重试() async throws {
        let handoff = FakeHandoff(), desk = try await Desk(handoff: handoff)
        func press(_ button: String, count: Int) async {
            desk.apps.switchTo(502)
            #expect(desk.fakes.notices.press(button))
            #expect(await eventually { handoff.calls.count == count })
            #expect(handoff.calls.last.map { $0.action == "windows.restore" && $0.entry == .windowPanel && $0.target == .window(Desk.writing) } == true)
        }
        desk.windows[Desk.writing].least = CGSize(width: 780, height: 400)
        try await desk.run(.firstThird)
        desk.windows[Desk.writing].ignoresSize = true
        await press("还原", count: 1)
        #expect(await eventually { desk.fakes.notices.visible.map(\.title) == ["只还原了位置"] })
        desk.windows[Desk.writing].ignoresSize = false
        await press("重试", count: 2)
        #expect(await eventually { desk.frame() == Desk.home } && desk.fakes.notices.visible.isEmpty && desk.frame(Desk.drawing) == Desk.home)
    }
    @Test func 按下还原时窗口已经没了() async throws {
        let handoff = FakeHandoff(), desk = try await Desk(handoff: handoff)
        handoff.answer = { () throws(ActionError) in throw .stale }
        desk.windows[Desk.writing].least = CGSize(width: 780, height: 400)
        try await desk.run(.firstThird)
        #expect(desk.fakes.notices.press("还原"))
        #expect(await eventually { desk.fakes.notices.visible.map(\.title) == ["没有可移动的窗口"] })
    }
    @Test func 没有打包的程序不给排除按钮() async throws {
        let desk = try await Desk()
        desk.apps.processes[501] = AppIdentity(bundleID: nil, name: "脚本")
        desk.windows[Desk.writing].traits.canMove = false
        #expect(await desk.failure(.leftHalf) == told("「脚本」的窗口不能移动"))
        #expect(desk.fakes.notices.visible.first?.button == nil)
        desk.apps.processes = [:]
        #expect(await desk.failure(.leftHalf) == told("这个应用的窗口不能移动"))
    }

    // MARK: 交接

    /// 拖动吸附松手：落在指定的屏，还原点是拖动之前的位置，只认同一扇窗，用一次就没了。
    @Test func 吸附松手按拖动前的位置还原() async throws {
        let desk = try await Desk(), other = screen(CGRect(x: 1440, y: 30, width: 1440, height: 870), uuid: "副屏"), before = CGRect(x: 40, y: 60, width: 640, height: 480)
        desk.displays.displays.append(other)
        desk.component.pendingDrop = PendingDrop(window: Desk.writing, display: other, before: before)
        try await desk.call(.leftHalf, from: .windowSnap)
        #expect(desk.frame() == CGRect(x: 1440, y: 30, width: 720, height: 870) && desk.component.pendingDrop == nil)
        try await desk.run(.restore)
        #expect(desk.frame() == before)
        desk.component.pendingDrop = PendingDrop(window: Desk.drawing, display: other, before: before)
        try await desk.call(.leftHalf, from: .windowSnap)
        #expect(desk.frame() == left && desk.component.pendingDrop == nil)
    }
    @Test func 宿主没提供提示与偏好时照样能排() async throws {
        let desk = try await Desk(without: [Capability.notices.id, Capability.preferences.id, Capability.permissions.id])
        try await desk.run(.leftHalf)
        #expect(desk.frame() == left)
        #expect(await desk.failure(.leftHalf, on: nil) == told("没有可移动的窗口"))
    }
}

@MainActor @Suite struct 开启前确认 {
    private func ask(_ desk: Desk) async -> (Bool, SettingsContext) {
        let context = desk.bench.settingsContext(for: "windows.layout")
        return (await LayoutConsent.ask(context), context)
    }
    @Test func 没有同类工具_不问_首次不占快捷键() async throws {
        let desk = try await Desk(isReady: false), (isOn, context) = await ask(desk)
        #expect(isOn && desk.fakes.prompts.asked.isEmpty && context.shortcuts.isOwnPaused && desk.saved.didSetUpKeys && desk.saved.snap == .off)
        // 用户自己打开过快捷键，再开关组件不替他改回去。
        context.shortcuts.isOwnPaused = false
        #expect(await ask(desk).0 && !context.shortcuts.isOwnPaused)
        #expect(!desk.isLive)
    }
    /// 询问窗的标题每个实词大写；同一句作提示时只大写句首。
    @Test func 英文的标题与提示() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            await MainActor.run {
                #expect(LayoutNotice.displayGoneTitle == "The Original Display Was Disconnected" && LayoutNotice.displayGone == "The original display was disconnected")
            }
        }
    }
    @Test func 有同类工具_问一次_默认只用菜单() async throws {
        let desk = try await Desk(isReady: false)
        desk.apps.running = ["com.knollsoft.Rectangle", "com.apple.finder"]
        #expect(await ask(desk).0 == false)   // 按了取消
        #expect(!desk.saved.didSetUpKeys)
        let question = try #require(desk.fakes.prompts.asked.first)
        #expect(question.title == "「Rectangle」也在管理窗口" && question.detail == "同时使用会重复响应。" && question.buttons.map(\.title) == ["取消", "打开"])
        #expect(question.icon?.symbol == "exclamationmark.triangle" && question.icon?.tone == .warning)
        var before = "menu"
        #expect(question.choice?.options.map(\.title) == ["只用菜单", "菜单和快捷键", "菜单、快捷键和拖动吸附"] && question.choice?.selected == "menu")
        for (choice, isPaused, snap) in [("menu", true, SnapMode.off), ("keys", false, .off), ("all", false, .direct), ("menu", true, .off)] {
            desk.fakes.prompts.answer = { _ in Answer(button: "open", choice: choice) }
            let (isOn, context) = await ask(desk)
            #expect(isOn && context.shortcuts.isOwnPaused == isPaused && desk.saved.didSetUpKeys && desk.saved.snap == snap, "\(choice)")
            #expect(desk.fakes.prompts.asked.last?.choice?.selected == before, "默认选中现在的用法")
            before = choice
        }
    }
    /// 两条路都是组件还关着就定下要吸附：开起来之前把权限问了，没给也照开。
    @Test func 开起来就要吸附的_先问权限() async throws {
        for (isRival, isGiven) in [(true, false), (true, true), (false, false), (false, true)] {
            let desk = try await Desk(isReady: false), note: Comment = "同类工具 \(isRival)，给了 \(isGiven)"
            try await desk.bench.runtime.disable(["windows.layout"])
            desk.bench.permissions.granted = []; desk.windows.state.withLock { $0.isTrusted = false }
            desk.bench.permissions.onRequest = { [weak desk] _ in desk?.windows.state.withLock { $0.isTrusted = isGiven }; return isGiven }
            if isRival {
                desk.apps.running = ["com.knollsoft.Rectangle"]
                desk.fakes.prompts.answer = { _ in Answer(button: "open", choice: "all") }
            } else {
                LayoutSettingsModel(context: desk.bench.settingsContext(for: "windows.layout"), environment: desk.environment).setSnap(.direct)
                for _ in 0..<20 { await Task.yield() }
                #expect(desk.bench.permissions.asked.isEmpty, "关着时先不问")
            }
            #expect(await ask(desk).0, note)
            #expect(desk.bench.permissions.asked == [.accessibility] && desk.saved.snap == .direct, note)
            try desk.bench.runtime.enable(["windows.layout"])
            try await desk.start()
            try await desk.sync(.resume)
            #expect(desk.component.snapState == (isGiven ? .listening : .waiting), note)
            // 问过仍没给的，再开也不追着问。
            #expect(await ask(desk).0 && desk.bench.permissions.asked == [.accessibility], note)
        }
    }
    @Test func 不要吸附或没答应开_不问权限() async throws {
        let desk = try await Desk(isReady: false)
        desk.bench.permissions.granted = []
        #expect(await ask(desk).0)
        desk.apps.running = ["com.knollsoft.Rectangle"]
        for (button, choice) in [("open", "menu"), ("open", "keys"), ("cancel", "all")] {
            desk.fakes.prompts.answer = { _ in Answer(button: button, choice: choice) }
            #expect(await ask(desk).0 == (button == "open"))
        }
        #expect(desk.bench.permissions.asked.isEmpty)
    }
    @Test func 名单里的都核对过() {
        #expect(KnownTools.names.count == 5 && KnownTools.names["com.knollsoft.Rectangle"] == "Rectangle")
    }
}
