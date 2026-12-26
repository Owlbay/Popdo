import AppKit
import CapabilityAccess
import Contracts
@testable import Popdo
import Testing

/// 不受取消影响的一次等待，系统的弹窗就是这样。
@MainActor private final class Answer {
    private var waiting: [CheckedContinuation<Bool, Never>] = []
    var count: Int { waiting.count }
    func wait() async -> Bool { await withCheckedContinuation { waiting.append($0) } }
    func give(_ granted: Bool) { waiting.forEach { $0.resume(returning: granted) }; waiting = [] }
}

/// 权限在 `perform` 里问的组件。怎么收场由测试决定；它从不自己清理。
@MainActor private final class Asker: Component {
    static var ending: (Bool) -> ActionError? = { _ in nil }
    nonisolated static let manifest = ComponentManifest(id: "test.asker", title: "听写", enabledByDefault: true, actions: [
        ActionDescriptor(id: "asker.go", title: "听写", requires: [Capability.permissions.id]),
    ], permissions: [.microphone: "收音。", .accessibility: "写进输入框。", .speechRecognition: "转成文字。"])
    private let gate: any PermissionGate
    init(context: ComponentContext) throws(ActionError) { gate = try context.service(.permissions) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        let granted = try await gate.request(.microphone)
        if let error = Self.ending(granted) { throw error }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}
/// 与上面写了同一项、说法不同的另一个组件；权限写在动作上，由路由请求。
@MainActor private final class Mover: Component {
    nonisolated static let manifest = ComponentManifest(id: "test.mover", title: "窗口", enabledByDefault: true, actions: [
        ActionDescriptor(id: "mover.go", title: "移动", permissions: [.accessibility]),
    ], permissions: [.accessibility: "移动窗口。"])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 正式的登记与路由，系统的授权、说明窗、系统设置、回到前台与授权变化的通知全是替身：不显示任何窗口，不请求任何权限。
@MainActor @Suite(.serialized) final class 按需权限 {
    private let folder = temporaryFolder(), desk = FakeDesk(), app: Composition, center: PermissionCenter, state = State()
    /// 不听全应用共用的那两处：同时在跑的要屏幕的套件会真的让应用回到前台，通知次数就数不准。
    private let notifications = NotificationCenter(), trustChanged = Notification.Name("test.\(UUID().uuidString)")
    /// 说明窗与系统两边发生过的事。
    @MainActor private final class State {
        var granted: Set<Permission> = [], answered: Set<Permission> = []
        /// 弹过的说明窗、向系统请求过的、打开过的系统设置面板。
        var explained: [NSAlert] = [], requested: [Permission] = [], opened: [String] = []
        /// 用户在说明窗里点的按钮；nil 即停着没点，只有取消能收起。
        var click: String? = "继续"
        var system: (Permission) async -> Bool = { _ in false }
        func show(_ alert: NSAlert) async -> NSApplication.ModalResponse {
            explained.append(alert)
            guard let click else {
                try? await Task.sleep(for: .seconds(60))
                return .cancel
            }
            // 点了窗里没有的按钮就是测试写错了。
            guard let button = alert.buttons.first(where: { $0.title == click }) else { Issue.record("说明窗里没有「\(click)」"); return .cancel }
            return NSApplication.ModalResponse(rawValue: button.tag)
        }
    }
    init() throws {
        desk.windows = { [] }; desk.isActive = false                              // 同样不看真实的窗口与键盘：说明窗的占用结束时会替开着的窗口接着占用
        let state = state, defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path))
        // 与真实系统一样：麦克风、语音识别由系统说问过没有，另两项由我们自己记。
        let permissions = SystemPermissions(system: .init(isGranted: { state.granted.contains($0) },
                                                          request: { state.requested.append($0); return await state.system($0) },
                                                          wasAsked: { [.microphone, .speechRecognition].contains($0) ? state.answered.contains($0) : nil }),
                                            defaults: defaults, focus: desk.focus, open: { state.opened.append($0.query() ?? "") }, show: state.show)
        app = Composition(shell: RecordingShell(), defaults: defaults, dataFolder: folder, permissions: permissions, focus: desk.focus,
                          registrations: [.permissions(notifications: notifications, trustChanged: trustChanged), Registration(plugin: "test", components: [Asker.self, Mover.self])],
                          plugins: [PluginManifest(id: "test", title: "测试", components: [Asker.manifest, Mover.manifest])])
        center = try Self.center(of: app)
        Asker.ending = { _ in nil }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private static func center(of app: Composition) throws -> PermissionCenter {
        try app.capabilities.context(for: app.ledger.host, manifest: ComponentManifest(id: "test", title: "", enabledByDefault: true, actions: [],
                                                                                     optional: [Capability.permissionCenter.id])).service(.permissionCenter)
    }
    private func ask(_ gate: any PermissionGate, _ permission: Permission) -> Task<Result<Bool, ActionError>, Never> {
        Task { () -> Result<Bool, ActionError> in do throws(ActionError) { return .success(try await gate.request(permission)) } catch { return .failure(error) } }
    }
    private func watch(_ count: @escaping @MainActor () -> Void) -> Subscription { center.changes.observe(count) }

    // MARK: 放行

    @Test func 只放行那个组件清单里写了用途的_说明窗用的就是那句() async throws {
        let (lease, end) = app.ledger.hostLease()
        let asker = center.gate(for: "test.asker", owner: lease), mover = center.gate(for: "test.mover", owner: lease)
        #expect(await ask(mover, .microphone).value == .failure(.notAccepted))
        #expect(await ask(asker, .screenCapture).value == .failure(.notAccepted))
        #expect(await ask(center.gate(for: .host, owner: lease), .accessibility).value == .failure(.notAccepted))   // 宿主自己的清单里什么都没写
        #expect(state.explained.isEmpty && state.requested.isEmpty)
        state.click = "以后"
        #expect(await ask(asker, .accessibility).value == .success(false))
        #expect(await ask(mover, .accessibility).value == .success(false))
        #expect(state.explained.map(\.informativeText) == ["写进输入框。", "移动窗口。"] && state.explained.allSatisfy { $0.messageText == "允许\(Permission.accessibility.shortName)" })
        #expect(state.requested.isEmpty && !asker.wasAsked(.accessibility))   // 只看了说明，还没向系统请求
        end()
        #expect(await ask(asker, .accessibility).value == .failure(.disabled(.host)) && state.explained.count == 2)
    }

    @Test func 给组件发的按它自己的编号放行_没声明能力的领不到() async throws {
        func context(_ capabilities: Set<CapabilityID>) -> ComponentContext {
            app.capabilities.context(for: app.ledger.host, manifest: ComponentManifest(id: "test.asker", title: "", enabledByDefault: true, actions: [], optional: capabilities))
        }
        #expect(throws: ActionError.missing("host.permissions")) { try context([]).service(.permissions) }
        // 这里的 Owner 是宿主，所以放行的是宿主的清单：组件编号取自 Owner，不取自清单。
        #expect(await ask(try context([Capability.permissions.id]).service(.permissions), .microphone).value == .failure(.notAccepted))
        // 组件真的跑起来时 Owner 是它自己。
        state.system = { [state] in state.granted.insert($0); return true }
        try await app.center.start(Invocation(action: "asker.go", source: .menu)).value.get()
        #expect(state.explained.map(\.informativeText) == ["收音。"] && state.requested == [.microphone])
    }

    @Test func 已经给了就不再问() async throws {
        state.granted = [.microphone]
        let gate = center.gate(for: "test.asker", owner: app.ledger.host)
        #expect(gate.isGranted(.microphone) && !gate.isGranted(.accessibility))
        #expect(await ask(gate, .microphone).value == .success(true) && state.explained.isEmpty && state.requested.isEmpty)
    }

    // MARK: 问过与没问过

    @Test(arguments: [Permission.speechRecognition, .accessibility, .microphone, .screenCapture])
    func 第一次走系统弹窗_问过没给改为打开系统设置(permission: Permission) async throws {
        state.system = { [state] in state.answered.insert($0); return false }
        #expect(await center.request(permission, for: "test.asker") == false)
        #expect(state.requested == [permission] && state.opened.isEmpty && app.permissions.wasAsked(permission) && !app.permissions.isGranted(permission))
        state.click = "打开系统设置"
        #expect(await center.request(permission, for: "test.asker") == false)
        let panes: [Permission: String] = [.speechRecognition: "Privacy_SpeechRecognition", .accessibility: "Privacy_Accessibility",
                                           .microphone: "Privacy_Microphone", .screenCapture: "Privacy_ScreenCapture"]
        #expect(state.opened == [panes[permission]] && state.explained.count == 2)
        // 辅助功能再请求一次，系统就会再弹一次窗，所以问过之后不再请求；另外几项系统自己记得，不会再弹。
        if permission == .accessibility { #expect(state.requested == [permission]) }
    }

    @Test func 语音识别第一次就给了_不去系统设置() async throws {
        state.system = { [state] in state.granted.insert($0); return true }
        #expect(await ask(center.gate(for: "test.asker", owner: app.ledger.host), .speechRecognition).value == .success(true))
        #expect(state.explained.map(\.informativeText) == ["转成文字。"] && state.requested == [.speechRecognition] && state.opened.isEmpty)
    }

    // MARK: 取消

    @Test(arguments: [false, true]) func 系统一直不答复_取消或作废都立即离开_迟到的答复没人听(isRevoked: Bool) async throws {
        let answer = Answer(), (lease, end) = app.ledger.hostLease()
        state.system = { _ in await answer.wait() }
        var heard = 0
        let watching = watch { heard += 1 }, told = isRevoked ? 0 : 1            // 取消的当场说一次：系统的窗已经出来过
        let task = ask(center.gate(for: "test.asker", owner: lease), .microphone)
        #expect(await eventually { answer.count == 1 })
        if isRevoked { end() } else { task.cancel() }
        #expect(await task.value == .failure(.cancelled) && answer.count == 1 && heard == told)   // 系统的窗还开着
        answer.give(true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(heard == told && state.opened.isEmpty)
        withExtendedLifetime(watching) {}
    }

    @Test(arguments: [false, true]) func 说明窗开着时取消或作废_窗收起_不向系统请求(isRevoked: Bool) async throws {
        let (lease, end) = app.ledger.hostLease(), gate = center.gate(for: "test.asker", owner: lease)
        state.click = nil; state.answered = [.microphone]                         // 问过之后的说明窗才一直占着焦点，看得出收起没有
        let task = ask(gate, .microphone)
        #expect(await eventually { state.explained.count == 1 })
        #expect(desk.focus.isListening)
        if isRevoked { end() } else { task.cancel() }
        #expect(await task.value == .failure(.cancelled))
        // 说明窗真的收起了，才轮得到下一次。
        try #require(await eventually { !desk.focus.isListening })
        state.click = "以后"
        #expect(await ask(center.gate(for: "test.asker", owner: app.ledger.host), .microphone).value == .success(false))
        #expect(state.explained.count == 2 && state.requested.isEmpty && state.opened.isEmpty)
    }

    @Test func 还没开始就取消了_什么都不弹() async throws {
        let gate = center.gate(for: "test.asker", owner: app.ledger.host)
        let error = await Task { () -> ActionError? in
            withUnsafeCurrentTask { $0?.cancel() }
            do throws(ActionError) { _ = try await gate.request(.microphone); return nil } catch { return error }
        }.value
        #expect(error == .cancelled && state.explained.isEmpty)
    }

    @Test func 组件不清理就停用_不被系统的窗拖住() async throws {
        let answer = Answer()
        state.system = { _ in await answer.wait() }
        let running = try app.center.start(Invocation(action: "asker.go", source: .menu))
        #expect(await eventually { answer.count == 1 })
        try await app.runtime.disable(["test.asker"])   // 释放失败会抛错
        #expect(await running.value.failure == .cancelled)
        #expect(app.runtime.liveInstance(of: "test.asker") == nil && app.ledger.entries().isEmpty && answer.count == 1)
        answer.give(false)
    }

    // MARK: 经路由

    @Test func 没给之后按约定收场_说明窗只出现一次() async throws {
        var failures: [ActionError] = []
        app.center.onFailure = { failures.append($1) }   // 正式的会真的弹窗
        for ending in [ActionError.failed(.told, "没有麦克风权限"), .cancelled] {
            state.explained = []; failures = []
            Asker.ending = { $0 ? nil : ending }
            #expect(try await app.center.start(Invocation(action: "asker.go", source: .menu)).value.failure == ending)
            #expect(state.explained.count == 1)
            #expect(failures == (ending == .cancelled ? [] : [ending]))
        }
        // 反例：抛 `.needsPermission` 时路由不知道用户刚答过，宿主会再弹一扇。约定就是为了避免它。
        failures = []
        Asker.ending = { _ in .needsPermission(.microphone) }
        _ = try await app.center.start(Invocation(action: "asker.go", source: .menu)).value
        #expect(failures == [.needsPermission(.microphone)])
    }

    // MARK: 变化

    @Test func 请求结束与回到前台时通知_已经给了的不算一次请求() async throws {
        let notifications = NotificationCenter()
        let center = PermissionCenter(access: app.permissions, catalog: app.center.catalog, notifications: notifications, trustChanged: .init("test.\(UUID().uuidString)"))
        let gate = center.gate(for: "test.asker", owner: app.ledger.host)
        var heard = 0
        let watching = center.gate(for: "test.mover", owner: app.ledger.host).changes.observe { heard += 1 }   // 别人请求的也收得到
        _ = await ask(gate, .microphone).value; #expect(heard == 1)
        state.click = "以后"
        _ = await ask(gate, .microphone).value; #expect(heard == 2)
        await center.request(.microphone, for: "test.asker"); #expect(heard == 3)
        notifications.post(name: NSApplication.didBecomeActiveNotification, object: nil); #expect(heard == 4)
        state.granted = [.microphone]
        _ = await ask(gate, .microphone).value
        _ = await ask(gate, .screenCapture).value
        #expect(heard == 4)
        withExtendedLifetime(watching) {}
    }

    /// 窗口布局靠它重算能不能用、放开快捷键：权限写在动作上，自己从不请求。
    @Test func 路由替动作请求的_结束时也通知一次() async throws {
        var heard = 0, failures: [ActionError] = []
        app.center.onFailure = { failures.append($1) }   // 正式的会真的弹窗
        let watching = center.gate(for: "test.mover", owner: app.ledger.host).changes.observe { heard += 1 }
        func run() async throws -> ActionError? { try await app.center.start(Invocation(action: "mover.go", source: .menu)).value.failure }
        state.click = "以后"
        #expect(try await run() == .needsPermission(.accessibility) && heard == 1)
        state.click = "继续"
        #expect(try await run() == .needsPermission(.accessibility) && heard == 2 && app.permissions.wasAsked(.accessibility))
        state.click = "打开系统设置"
        #expect(try await run() == .needsPermission(.accessibility) && heard == 3)
        state.granted = [.accessibility]
        #expect(try await run() == nil && heard == 3 && failures.isEmpty)
        withExtendedLifetime(watching) {}
    }

    @Test func 路由的请求取消后_迟到的答复不通知() async throws {
        let answer = Answer()
        state.system = { _ in await answer.wait() }
        var heard = 0
        let watching = watch { heard += 1 }
        let running = try app.center.start(Invocation(action: "mover.go", source: .menu))
        #expect(await eventually { answer.count == 1 })
        app.center.cancel(try #require(app.center.sessions.first).id)
        #expect(await running.value.failure == .cancelled)
        answer.give(true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(heard == 0)
        withExtendedLifetime(watching) {}
    }

    /// 其余用例听的都是替身，正式的登记接没接在本应用上在这里核对。别的套件此时也可能让应用回到前台，所以只看有没有，不数次数。
    @Test func 正式的登记_本应用回到前台时通知() throws {
        let real = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "real").path)), dataFolder: folder,
                               permissions: app.permissions, focus: desk.focus, registrations: [.hostPermissions], plugins: [])
        var isHeard = false
        let watching = try Self.center(of: real).changes.observe { isHeard = true }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(isHeard)
        withExtendedLifetime(watching) {}
    }

    /// 走真实的广播，名字是自己的，别的应用不会理会。
    @Test func 系统广播授权变化时通知_中心没了就不再听() async throws {
        let name = Notification.Name("test.\(UUID().uuidString)")
        var heard = 0
        var center: PermissionCenter? = PermissionCenter(access: app.permissions, catalog: app.center.catalog, notifications: NotificationCenter(), trustChanged: name)
        let watching = try #require(center).changes.observe { heard += 1 }
        DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
        #expect(await eventually { heard == 1 })
        weak let gone = center
        center = nil
        #expect(gone == nil)
        withExtendedLifetime(watching) {}
    }

    // MARK: 设置定位用的入口

    @Test func 设置定位_用途取那个组件的_没写就用声明过的各组件的() async throws {
        state.click = "以后"
        await center.request(.accessibility, for: "test.mover")
        await center.request(.microphone, for: "test.mover")
        await center.request(.accessibility, for: .host)
        #expect(state.explained.map(\.informativeText) == ["移动窗口。", "收音。", "写进输入框。\n移动窗口。"])
        center.openSettings(.accessibility)
        #expect(state.opened == ["Privacy_Accessibility"])
        state.granted = [.accessibility]
        #expect(await center.request(.accessibility, for: "test.mover") && state.explained.count == 3)
    }
}
