import AppKit
import CommandHold
import Contracts
@testable import ShortcutsMap
import SwiftUI
import Testing
import ToolkitTestSupport

/// 长按 ⌘：订阅、出现与收起。监听是假的，不碰系统。
@MainActor @Suite struct 长按显示 {
    private let desk: Desk, preferences: any Preferences
    private var hold: FakeCommandHold { desk.commandHold }
    init() throws {
        desk = try Desk(面板.many())
        preferences = desk.hosts.vault.preferences("shortcuts.map", version: 1)
    }
    /// 存下开关，再照宿主启动时那样发起一次。
    private func turn(_ isOn: Bool) async throws {
        try preferences.save(MapSettings(holdsCommand: isOn))
        try await desk.bench.run(MapComponent.sync, from: .resume)
    }
    private func wantsResume() -> Bool { MapComponent.wantsResume(ResumeProbe(preferences: preferences) { _ in nil }) }

    @Test func 开关默认关_以前存的读成关_原样留着() throws {
        struct Old: Codable, Equatable { var expanded = ["own", "system"], opensApp = true }
        #expect(!MapSettings().holdsCommand && !wantsResume())
        try preferences.save(Old())
        #expect(!wantsResume() && desk.hosts.vault.damaged.isEmpty)
        #expect(try preferences.load(Old.self) { _, _ in throw ActionError.stale } == Old())
        try preferences.save(MapSettings(holdsCommand: true))
        #expect(wantsResume())
        try preferences.save(MapSettings(holdsCommand: false))
        #expect(!wantsResume())
    }
    @Test func 关着时对齐_打开整表_都不订阅() async throws {
        try await turn(false)
        try await desk.open()
        #expect(hold.visits == 0 && desk.component.activities.isEmpty)
    }
    @Test func 开着时订阅一次_按下出现_松开收起_不收键盘_没有会话() async throws {
        try await turn(true); try await turn(true)
        #expect(hold.visits == 1 && desk.component.panel == nil)
        for _ in 0..<2 {
            hold.press()
            let panel = try desk.panel, model = panel.model
            #expect(await eventually { model.stage == .sheet })
            #expect(model.isHeld && panel.isVisible && !panel.canBecomeKey && desk.bench.router.sessions.isEmpty)
            hold.release()
            #expect(desk.component.panel == nil && !panel.isVisible && model.snapshot == nil)
        }
        #expect(desk.bench.failures.isEmpty)
    }
    @Test func 正在运行里有一行_写功能的名字_关掉就没有() async throws {
        try await turn(true)
        #expect(desk.component.activities == [Activity(id: "commandHold", title: "查快捷键", symbol: "command", detail: "长按 ⌘ 显示", state: .listening)])
        try await turn(false)
        #expect(desk.component.activities.isEmpty)
    }
    @Test func 关掉就撤掉订阅_正在显示的收起() async throws {
        try await turn(true)
        hold.press()
        let panel = try desk.panel
        #expect(await eventually { panel.model.stage == .sheet })
        try await turn(false)
        #expect(hold.count == 0 && desk.component.panel == nil && !panel.isVisible)
        try await turn(true)
        #expect(hold.count == 1 && hold.visits == 2)
    }
    @Test func 停用时撤掉订阅_正在显示的收起_账上为零() async throws {
        try await turn(true)
        hold.press()
        let panel = try desk.panel
        try await desk.bench.runtime.disable(["shortcuts.map"])
        #expect(hold.count == 0 && !panel.isVisible && desk.bench.instance(MapComponent.self) == nil)
        #expect(desk.bench.ledger.entries().isEmpty && desk.bench.failures.isEmpty)
    }
    @Test func 收键盘的整表开着时不叠_松开也不收它() async throws {
        try await turn(true)
        let model = try await desk.open(), panel = try desk.panel
        hold.press(); hold.release()
        #expect(desk.component.panel === panel && panel.isVisible && !model.isHeld && desk.directory.reads == 1)
    }
    @Test func 宿主没有提供监听_整表照常_没有那一行() async throws {
        let desk = try Desk(面板.many(), without: [Capability.commandHold.id])
        try desk.hosts.vault.preferences("shortcuts.map", version: 1).save(MapSettings(holdsCommand: true))
        try await desk.bench.run(MapComponent.sync, from: .resume)
        #expect(desk.component.activities.isEmpty)
        try await desk.open()
    }
}

/// 功能页上「长按 ⌘ 显示」那一行。组件不先建实例，与正式的一样。
@MainActor @Suite struct 长按的开关 {
    private let bench = Bench([PluginManifest(id: "shortcuts", title: "查快捷键", components: [MapComponent.manifest])], types: [MapComponent.self], grace: .seconds(2))
    private let hold = FakeCommandHold(), context: SettingsContext
    private var gate: FakePermissionGate { bench.fakes.permissions }
    private var saved: Bool { MapSettings.load(from: context.preferences).holdsCommand }
    private var instance: MapComponent? { bench.instance(MapComponent.self) }
    init() {
        let bench = bench, hold = hold, directory = FakeDirectory()
        bench.addHostServices().permissions.access.granted = []
        bench.capabilities.register(.keyDirectory) { _ in directory }
        bench.capabilities.register(.commandHold) { _ in hold }
        context = bench.settingsContext(for: "shortcuts.map")
    }
    private func show() -> Offscreen { .host(MapHoldSection(context), width: 588) }
    private func words(_ page: Offscreen) -> [String] { page.elements.flatMap { [$0.label, $0.value as? String] }.compactMap(\.self) }
    private func button(_ page: Offscreen) -> Offscreen.Element? { page.elements.first { $0.label == "去允许「\(Permission.accessibility.shortName)」" } }

    @Test func 默认关_只有一行_看它不建实例也不问权限() throws {
        let page = show()
        #expect(words(page).contains("长按 ⌘ 显示") && words(page).contains("按住不放出现，松开收起") && button(page) == nil && page.size.height == 42)
        #expect(!HoldModel(context).isOn && instance == nil && gate.reasons.isEmpty && hold.visits == 0)
    }

    enum Access: CaseIterable { case granted, neverAsked, denied }
    /// 先存，再请求，再对齐：请求那一刻已经存好，还没有实例。
    @Test(arguments: Access.allCases) func 打开(_ access: Access) async throws {
        gate.access.granted = access == .granted ? [.accessibility] : []
        gate.access.askedBefore = access == .denied ? [.accessibility] : []
        var steps: [String] = []
        gate.access.onRequest = { _ in steps.append("存了 \(saved)，实例 \(instance != nil)"); return false }
        let model = HoldModel(context)
        model.watch()
        model.set(true)
        #expect(model.isOn && saved)
        #expect(await eventually { hold.count == 1 && instance?.activities.count == 1 })
        #expect(steps == (access == .granted ? [] : ["存了 true，实例 false"]) && gate.reasons == (access == .granted ? [] : ["列出当前应用的快捷键"]))
        #expect(model.isOn && saved && model.needsPermission == (access != .granted))
        // 之后授权了：说明自己收起，不用重开，也不再订阅一次。
        gate.access.granted = [.accessibility]; gate.changes.send()
        #expect(!model.needsPermission && model.isOn && hold.visits == 1)
    }
    @Test func 没给权限_行下写原因_去允许走同一个请求() async throws {
        try context.preferences.save(MapSettings(holdsCommand: true))
        gate.access.askedBefore = [.accessibility]
        let page = show(), name = Permission.accessibility.shortName
        #expect(words(page).contains("需要「\(name)」权限") && page.size.height > 42)
        gate.access.onRequest = { _ in true }
        try #require(button(page)).press()
        #expect(await eventually { page.layOut(width: 588); return button(page) == nil })
        #expect(gate.reasons == ["列出当前应用的快捷键"] && bench.fakes.reveal.targets.isEmpty && saved)
    }
    @Test func 点开关就是打开与关掉() async throws {
        gate.access.granted = [.accessibility]
        let page = show()
        func press() throws { try #require(page.elements.first { $0.label == "长按 ⌘ 显示" && [.checkBox, .button].contains($0.role) }).press() }
        try press()
        #expect(await eventually { hold.count == 1 && saved })
        page.layOut(width: 588)
        try press()
        #expect(await eventually { hold.count == 0 && !saved })
        #expect(instance?.activities.isEmpty == true)
    }
    @Test func 没有实例时关掉_不为它建() async throws {
        try context.preferences.save(MapSettings(holdsCommand: true))
        HoldModel(context).set(false)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!saved && instance == nil && hold.visits == 0)
    }
    @Test func 请求期间又关掉_不建实例() async throws {
        let answer = Gate(), model = HoldModel(context)
        gate.access.onRequest = { _ in await answer.wait(); return true }
        model.set(true)
        #expect(await eventually { answer.arrivals == 1 })
        model.set(false)
        answer.open()
        #expect(await eventually { gate.access.granted == [.accessibility] })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!model.isOn && instance == nil && hold.visits == 0)
    }
    @Test func 请求期间离开这一页_照样生效() async throws {
        let answer = Gate()
        gate.access.onRequest = { _ in await answer.wait(); return true }
        HoldModel(context).set(true)
        #expect(await eventually { answer.arrivals == 1 })
        context.close()
        #expect(await eventually { hold.count == 1 })
        answer.open()
    }
    @Test func 功能关着时只存_不问也不说_开启后由宿主发起() async throws {
        try await bench.runtime.disable(["shortcuts.map"])
        let model = HoldModel(context)
        model.set(true)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.isOn && saved && !model.needsPermission && gate.reasons.isEmpty && instance == nil)
        #expect(MapComponent.wantsResume(ResumeProbe(preferences: context.preferences) { _ in nil }))
    }
    @Test func 别处改了跟着变_离开页面就不再听() throws {
        let model = HoldModel(context)
        model.watch()
        try context.preferences.save(MapSettings(holdsCommand: true)); context.changes.send()
        #expect(model.isOn && model.needsPermission)
        model.leave()
        try context.preferences.save(MapSettings()); context.changes.send()
        #expect(model.isOn)
    }
}
