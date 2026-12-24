import AppKit
import Contracts
import Foundation
@testable import MacToolkit
import PluginRuntime
import Testing

/// 存数据的组件；创建过几次实例单独记着。
@MainActor private final class Diary: Component {
    nonisolated static let manifest = ComponentManifest(id: "test.diary", title: "日记", enabledByDefault: false, actions: [
        ActionDescriptor(id: "test.write", title: "写一条"),
    ], optional: [Capability.dataFolder.id], data: [DataDeclaration(kind: .content, title: "日记")])
    static var made = 0
    /// 收尾时做什么：挡住或抛错，好停在「停止中」「释放失败」。
    static var onShutdown: @MainActor () async throws(ActionError) -> Void = {}
    let folder: any DataFolder
    init(context: ComponentContext) throws(ActionError) { folder = try context.service(.dataFolder); Self.made += 1 }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) { try await Self.onShutdown() }
}

/// 维护用不到的几样，只为造得出上下文。应用测试不链接包里的替身。
@MainActor private final class Nothing: Prompts, Revealing, PermissionGate, Shortcuts {
    let changes = ChangeSignal()
    var isOwnPaused = false
    func ask(_ question: Question) async -> Answer { Answer(button: "") }
    func reveal(_ target: RevealTarget) {}
    func isGranted(_ permission: Permission) -> Bool { false }
    func wasAsked(_ permission: Permission) -> Bool { false }
    func request(_ permission: Permission) async throws(ActionError) -> Bool { false }
    func combo(for action: ActionID) -> KeyCombo? { nil }
    func pauseGlobalKeys() -> Subscription { Subscription() }
}

/// 不显示窗口。唤醒与日期变更发到各自独有的通知中心，不碰系统的。
@MainActor @Suite(.serialized) final class 数据目录与维护 {
    private let folder = temporaryFolder(), desk = FakeDesk(), shell = RecordingShell()
    private let workspace = NotificationCenter(), clock = NotificationCenter()
    private lazy var events = SystemEventMonitor(workspace: workspace, distributed: NotificationCenter(), local: NotificationCenter())
    private var calls = 0, closed = 0
    private let id: ComponentID = "test.diary"
    init() { Diary.made = 0; Diary.onShutdown = {} }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(recovering: Bool = false, _ work: @escaping Maintenance.Work = { _ in }) throws -> Composition {
        let registrations = [Registration.hostData, Registration(plugin: "test", components: [Diary.self], maintenance: [id: work])]
        let app = Composition(shell: shell, recovering: recovering, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)),
                              dataFolder: folder.appending(path: "Data"), permissions: NoPermissions(), focus: desk.focus, registrations: registrations,
                              plugins: Composition.plugins(from: [PluginManifest(id: "test", title: "测试", components: [])], registrations))
        app.settingsContext = { [weak self, weak app, data = app.data] id in
            guard let app, let manifest = app.center.catalog.component(id) else { return nil }
            let (owner, end) = app.ledger.hostLease(), nothing = Nothing()
            return SettingsContext(component: id, preferences: app.vault.preferences(id, version: 1), prompts: nothing, reveal: nothing,
                                   permissions: nothing, shortcuts: nothing, center: app.center, host: app.runtime,
                                   folder: { data.existingDirectory(for: id, kind: $0) },
                                   services: app.capabilities.context(for: owner, manifest: manifest), onClose: { end(); self?.closed += 1 })
        }
        return app
    }
    /// 留下几份数据，返回所在目录。
    @discardableResult private func leave(_ app: Composition, _ count: Int = 1) throws -> URL {
        let url = try app.data.directory(for: id, kind: .content)
        for index in 0..<count { try Data(count: 1).write(to: url.appending(path: "\(index)")) }
        return url
    }
    private func left(_ url: URL) throws -> Int { try FileManager.default.contentsOfDirectory(atPath: url.path).count }
    private func wake() { workspace.post(name: NSWorkspace.didWakeNotification, object: nil) }
    private func newDay() { clock.post(name: .NSCalendarDayChanged, object: nil) }
    private func start(_ app: Composition) { app.maintenance.start(events: events, notifications: clock) }
    /// 正在跑的都结束；没有正在跑的，多让几次也不会冒出来。
    private func rest() async { for _ in 0..<20 { await Task.yield() } }

    // MARK: 数据目录

    @Test func 组件从能力表领到自己的目录_停用后再要即拒绝() async throws {
        let app = try launch()
        try app.runtime.enable([id])
        _ = try await app.center.start(Invocation(action: "test.write", source: .menu)).value.get()
        let door = try #require(app.runtime.liveInstance(of: id) as? Diary).folder
        let url = try door.url(.recovery)
        #expect(url.path == folder.appending(path: "Data/test.diary/recovery").path)
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o700)
        try await app.runtime.disable([id])
        #expect(throws: ActionError.disabled(id)) { try door.url(.cache) }
        #expect(app.data.existingDirectory(for: id, kind: .cache) == nil)
    }

    @Test func 设置区用宿主租约_给的仍是那个组件的目录() throws {
        let app = try launch(), (owner, end) = app.ledger.hostLease()
        let door = SystemDataFolder(vault: app.data, component: id, owner: owner)
        #expect(try door.url(.cache).path == folder.appending(path: "Data/test.diary/cache").path)
        end()
        #expect(throws: ActionError.disabled(.host)) { try door.url(.cache) }
    }

    // MARK: 维护的时机

    @Test func 启动_唤醒_换日各维护一次_从不创建实例() async throws {
        let app = try launch { [unowned self] context in
            calls += 1
            #expect(context.component == id && context.liveInstance() == nil && !context.isEnabled && context.folder(.content) != nil)
        }
        try leave(app)
        start(app); #expect(await eventually { closed == 1 })
        wake(); #expect(await eventually { closed == 2 })
        newDay(); #expect(await eventually { closed == 3 })
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)   // 别的系统事件不算
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        await rest()
        #expect(calls == 3 && closed == 3 && Diary.made == 0 && app.runtime.liveInstance(of: id) == nil)
        #expect(app.runtime.state(of: id) == .off && app.ledger.entries().isEmpty)
    }

    @Test func 启动接线走登记里的那条路() async throws {
        let app = try launch { [unowned self] _ in calls += 1 }
        try leave(app)
        app.launch()
        #expect(await eventually { closed == 1 } && calls == 1)
    }

    @Test func 没有数据_开着_在跑都不维护() async throws {
        let app = try launch { [unowned self] _ in calls += 1 }
        start(app); await rest(); #expect(calls == 0)   // 没有数据，也不因此建出目录
        #expect(DataClass.allCases.allSatisfy { app.data.existingDirectory(for: id, kind: $0) == nil })
        try leave(app); try app.runtime.enable([id])
        #expect(app.runtime.state(of: id) == .idle)
        wake(); newDay(); await rest(); #expect(calls == 0)   // 开着、没有实例
        _ = try await app.center.start(Invocation(action: "test.write", source: .menu)).value.get()
        wake(); await rest(); #expect(calls == 0 && Diary.made == 1)
        try await app.runtime.disable([id])
        wake(); #expect(await eventually { calls == 1 })
    }

    /// 开关已经关了，旧实例却还在动同一份数据。
    @Test func 停止中与没放干净时不维护_放干净后才维护() async throws {
        let app = try launch { [unowned self] _ in calls += 1 }
        try leave(app); try app.runtime.enable([id])
        _ = try await app.center.start(Invocation(action: "test.write", source: .menu)).value.get()
        var release: CheckedContinuation<Void, Never>?
        Diary.onShutdown = { () async throws(ActionError) in
            await withCheckedContinuation { release = $0 }
            throw .failed(.file, "没收好")
        }
        let closing = Task { [id] in try await app.runtime.disable([id]) }
        #expect(await eventually { release != nil })
        #expect(app.runtime.state(of: id) == .stopping && !app.runtime.switches.enabled.contains(id))
        start(app); wake(); newDay(); await rest(); #expect(calls == 0)
        release?.resume()
        await #expect(throws: ActionError.failed(.release, "没收好")) { try await closing.value }
        #expect(app.runtime.state(of: id) == .releaseFailed("没收好"))
        wake(); newDay(); await rest(); #expect(calls == 0)
        Diary.onShutdown = {}
        try await app.runtime.release(id)
        #expect(app.runtime.state(of: id) == .off)
        wake(); #expect(await eventually { calls == 1 })
    }

    @Test func 恢复模式下不维护也不听系统事件() async throws {
        let app = try launch(recovering: true) { [unowned self] _ in calls += 1 }
        try leave(app)
        #expect(app.runtime.state(of: id) == .off)
        start(app); wake(); newDay(); await rest()
        #expect(calls == 0 && !events.isListening)
    }

    @Test func 没有登记维护就不听系统事件() throws {
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                              permissions: NoPermissions(), focus: desk.focus, registrations: [.hostData], plugins: [])
        start(app)
        #expect(!events.isListening)
        let other = try launch()
        start(other); #expect(events.isListening)
    }

    @Test func 上一轮没做完时不再起一轮() async throws {
        let app = try launch { [unowned self] _ in calls += 1; while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) } }
        try leave(app)
        start(app); #expect(await eventually { calls == 1 })
        wake(); newDay(); await rest()
        #expect(calls == 1)
        #expect(await app.maintenance.settle([id]) && closed == 1)
    }

    // MARK: 与开启、清数据互斥

    @Test func 收住时维护已经退出_不再删任何文件() async throws {
        var isOut = false
        let app = try launch { [unowned self] context in
            guard let folder = context.folder(.content) else { return }
            for index in 0..<1000 {
                if Task.isCancelled { break }
                try? FileManager.default.removeItem(at: folder.appending(path: "\(index)"))
                calls += 1
                try? await Task.sleep(for: .milliseconds(1))
            }
            isOut = true
        }
        let url = try leave(app, 1000)
        start(app); #expect(await eventually { calls >= 5 })
        #expect(await app.maintenance.settle([id]))
        let count = try left(url)
        #expect(isOut && closed == 1 && count > 0 && count == 1000 - calls)
        try await Task.sleep(for: .milliseconds(50))
        #expect(try left(url) == count)
        #expect(await app.maintenance.settle([id]))   // 没有在做的，立即返回
        wake(); #expect(await eventually { calls > 1000 - count })   // 收住只管这一轮
        #expect(await app.maintenance.settle([id]))
    }

    @Test func 还没轮到就被收住的_一次也不做() async throws {
        let app = try launch { [unowned self] _ in calls += 1 }
        try leave(app)
        start(app)
        #expect(await app.maintenance.settle([id]))
        #expect(calls == 0 && closed == 1)
    }

    @Test func 不响应取消的维护_五秒后返回假() async throws {
        var release: CheckedContinuation<Void, Never>?
        let app = try launch { _ in await withCheckedContinuation { release = $0 } }
        try leave(app)
        start(app); #expect(await eventually { release != nil })
        let begun = ContinuousClock.now
        #expect(await app.maintenance.settle([id]) == false)
        let took = ContinuousClock.now - begun
        #expect(took >= .seconds(5) && took < .seconds(8))
        #expect(await app.maintenance.settle(["别的组件"]))   // 只等点名的
        release?.resume()
        #expect(await app.maintenance.settle([id]) && closed == 1)
    }

    @Test func 握着凭据期间不开始新的一轮() async throws {
        let app = try launch { [unowned self] _ in calls += 1 }
        try leave(app)
        let hold = app.maintenance.hold([id])
        start(app); wake(); await rest()
        #expect(calls == 0)
        hold.cancel()
        wake(); #expect(await eventually { calls == 1 })
    }

    @Test func 正在维护也不会留住整个装配() async throws {
        weak var gone: Composition?
        var release: CheckedContinuation<Void, Never>?
        do {
            let app = try launch { _ in await withCheckedContinuation { release = $0 } }
            try leave(app); start(app)
            #expect(await eventually { release != nil })
            gone = app
        }
        #expect(gone == nil && closed == 0)   // 维护还停在半路
        release?.resume()
        #expect(await eventually { closed == 1 })
    }
}
