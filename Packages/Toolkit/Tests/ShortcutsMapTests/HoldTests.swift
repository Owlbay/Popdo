import AppKit
import Contracts
import Hotkeys
import KeyDirectory
@testable import ShortcutsMap
import SwiftUI
import Testing
import ToolkitTestSupport

/// 按住显示：按下出现，松开收起，不收键盘。快捷键中心是真的，登记器是假的，不碰系统。
@MainActor @Suite struct 按住显示 {
    private static let show: ActionID = "shortcuts.map.show", key = KeyCombo(40, [.control, .option])
    private let directory = 面板.many(), registrar = FakeRegistrar(), desk: Desk, hotkeys: HotkeyCenter
    init() throws {
        desk = try Desk(directory)
        hotkeys = desk.bench.startHotkeys(registrar, bindings: [Self.show: HotkeyBinding(Self.key, hold: true)])
    }
    private var sessions: [Session] { desk.bench.router.sessions }
    /// 按下，等整表出来。
    private func press() async throws -> MapModel {
        registrar.press(Self.key)
        #expect(await eventually { desk.component.panel?.model.stage == .sheet })
        return try desk.model
    }

    // MARK: 出现与收起

    @Test func 按下出现_松开当场收起_不留会话_还能再按() async throws {
        for _ in 0..<2 {
            let model = try await press(), panel = try desk.panel
            #expect(panel.isVisible && panel.appearances == [model.size] && sessions.map(\.action.id) == [Self.show])
            registrar.release(Self.key)
            #expect(desk.component.panel == nil && !panel.isVisible && model.snapshot == nil)
            #expect(await eventually { sessions.isEmpty })
        }
        #expect(desk.bench.failures.isEmpty && directory.reads == 2)
    }
    @Test func 按一下的照旧立刻返回_开着也没有会话_松开不收() async throws {
        try hotkeys.bind(Self.show, to: HotkeyBinding(Self.key))
        let model = try await press()
        #expect(await eventually { sessions.isEmpty })
        registrar.release(Self.key)
        #expect(try desk.panel.isVisible && desk.panel.style.takesKeyboard && !model.isHeld && model.status == .conflicts(1))
        registrar.press(Self.key)
        #expect(await eventually { desk.component.panel == nil && sessions.isEmpty })
    }
    @Test func 读完之前松开_取消读取_不显示() async throws {
        directory.menuGate = Gate(); desk.clock = Gate()
        registrar.press(Self.key)
        #expect(await eventually { directory.menuGate!.arrivals == 1 })
        let panel = try desk.panel, model = panel.model
        #expect(model.stage == .waiting)
        registrar.release(Self.key)
        #expect(desk.component.panel == nil && !model.isReading)
        directory.menuGate!.open(); desk.clock!.open()
        #expect(await eventually { sessions.isEmpty })
        try? await Task.sleep(for: .milliseconds(20))
        #expect(panel.appearances.isEmpty && model.snapshot == nil && desk.bench.failures.isEmpty)
    }
    @Test func 正在读取的小块_松开也收起() async throws {
        directory.menuGate = Gate(); desk.clock = Gate()
        registrar.press(Self.key)
        #expect(await eventually { directory.menuGate!.arrivals == 1 })
        desk.clock!.open()
        let panel = try desk.panel
        #expect(await eventually { panel.model.stage == .reading && panel.isVisible })
        registrar.release(Self.key)
        directory.menuGate!.open()
        #expect(await eventually { sessions.isEmpty })
        #expect(!panel.isVisible && panel.appearances.count == 1 && desk.component.panel == nil)
    }
    @Test func 刚按下就松开_一次也不打开() async {
        registrar.press(Self.key); registrar.release(Self.key)
        #expect(await eventually { sessions.isEmpty })
        #expect(desk.component.panel == nil && directory.log.isEmpty && desk.bench.failures.isEmpty)
    }
    @Test func 改绑_改成按一下_清除_锁屏_休眠都收起() async throws {
        let ways: [() throws -> Void] = [{ try hotkeys.bind(Self.show, to: HotkeyBinding(save, hold: true)) }, { try hotkeys.bind(Self.show, to: HotkeyBinding(Self.key)) },
                                         { hotkeys.clear(Self.show) }, { desk.bench.events.send(.locked) }, { desk.bench.events.send(.willSleep) }]
        for (index, end) in ways.enumerated() {
            _ = try await press()
            try end()
            #expect(await eventually { desk.component.panel == nil && sessions.isEmpty }, "\(index)")
            try hotkeys.bind(Self.show, to: HotkeyBinding(Self.key, hold: true))
        }
        #expect(desk.bench.failures.isEmpty)
    }
    @Test func 停用时会话结束_账上为零() async throws {
        let model = try await press(), panel = try desk.panel
        try await desk.bench.runtime.disable(["shortcuts.map"])
        #expect(sessions.isEmpty && !panel.isVisible && model.snapshot == nil && desk.bench.instance(MapComponent.self) == nil)
        #expect(desk.bench.ledger.entries().isEmpty && desk.bench.failures.isEmpty)
        registrar.release(Self.key)
    }
    @Test func 收起后面板与模型都放掉() async throws {
        weak var model: MapModel?, panel: MapPanel?
        model = try await press(); panel = desk.component.panel
        registrar.release(Self.key)
        #expect(await eventually { model == nil && panel == nil })
    }

    // MARK: 只有一张

    @Test func 收键盘的整表开着时不叠第二张_松开也不收它() async throws {
        let model = try await desk.open(), panel = try desk.panel
        registrar.press(Self.key)
        #expect(await eventually { sessions.isEmpty })
        #expect(desk.component.showWhileHeld() == nil)
        registrar.release(Self.key)
        #expect(desk.component.panel === panel && panel.isVisible && !model.isHeld && directory.reads == 1)
    }
    @Test func 按住时从别处再打开_收起_会话也结束() async throws {
        _ = try await press()
        try await desk.bench.run(Self.show)
        #expect(desk.component.panel == nil)
        #expect(await eventually { sessions.isEmpty })
        registrar.release(Self.key)
        #expect(desk.bench.failures.isEmpty)
    }
    /// 长按 ⌘ 也走这个入口，没有会话。
    @Test func 凭据拿着就开着_放掉就收起_别处收起了也不误收下一张() async throws {
        var shown = desk.component.showWhileHeld()
        #expect(shown != nil && desk.component.panel?.model.isHeld == true && sessions.isEmpty)
        registrar.press(Self.key)
        #expect(await eventually { sessions.isEmpty })                                         // 已经有一张，不叠
        #expect(desk.component.panel != nil)
        shown = nil
        #expect(desk.component.panel == nil)
        shown = desk.component.showWhileHeld()
        try desk.panel.close()
        _ = try await press()
        shown = nil
        #expect(desk.component.panel != nil)
        registrar.release(Self.key)
        #expect(desk.component.panel == nil)
    }

    // MARK: 只能看

    @Test func 不收键盘_也不等按键() async throws {
        let model = try await press(), panel = try desk.panel
        #expect(!panel.canBecomeKey && !panel.style.takesKeyboard && !panel.style.closesOnResign && panel.field.window == nil && panel.field.currentEditor() == nil)
        let close = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
        #expect(!panel.performKeyEquivalent(with: close) && panel.isVisible)
        #expect(!model.canListen)
        model.listen()
        #expect(!model.isListening && desk.hosts.shortcuts.pauseCount == 0)
        registrar.release(Self.key)
    }
    @Test func 与按一下的同样分栏_底栏只写松开收起_行不能点() async throws {
        let plain = try await desk.open(), layout = plain.layout, size = plain.size
        try desk.panel.close()
        let model = try await press(), page = Offscreen.host(MapView(model: model, field: NSTextField()))
        #expect(model.layout == layout && model.size == size && page.size == size && model.status == .held)
        #expect(page.elements.contains { $0.value as? String == "松开收起" })
        #expect(page.elements.allSatisfy { $0.role != .button && $0.role != .textField }, "\(page.elements.filter { $0.role == .button }.map(\.label))")
        for name in ["动作 1", "新建"] { let spoken = try #require(model.row(name)).spoken; #expect(page.labeled(spoken) != nil, "\(name)") }
        try model.pick("动作 1")
        #expect(model.selection == nil && model.destination == nil)
        registrar.release(Self.key)
    }
    @Test func 可以滚动() async throws {
        directory.menu = 面板.wide()
        let model = try await press(), panel = try desk.panel
        #expect(model.layout.scrolls && model.first == 0)
        panel.roll(x: 0, y: -1, isPrecise: false, phase: [], momentum: [], at: 0)
        #expect(model.first == 1)
        registrar.release(Self.key)
    }
    @Test func 没有权限_有说明没有去允许() async throws {
        desk.hosts.permissions.access.granted = []
        let model = try await press(), page = Offscreen.host(MapView(model: model, field: NSTextField()))
        #expect(model.list?.notice == .needsPermission(app: "画板") && page.elements.contains { $0.value as? String == "列出「画板」的快捷键" })
        #expect(page.labeled("去允许") == nil && page.elements.allSatisfy { $0.role != .button })
        model.allow()
        #expect(desk.component.panel != nil && desk.hosts.permissions.access.asked.isEmpty)
        registrar.release(Self.key)
    }
}
