import Contracts
import ExternalRequests
@testable import Popdo
import Selection
import SwiftUI
import Testing

/// 只有清单的组件，编号由测试给。
@MainActor private final class Plain: Component {
    nonisolated static let manifest = ComponentManifest(id: "test.plain", title: "普通", enabledByDefault: false, actions: [])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Common: Component {
    nonisolated static let manifest = ComponentManifest(id: "test.common", title: "公共", enabledByDefault: false, actions: [], isShared: true)
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Directory: ServiceDirectory {
    let changes = ChangeSignal()
    var isSystemOnly = false
    func configuration(of id: ServiceID) -> ServiceConfiguration? { nil }
    func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret { throw .unauthorized }
    func reviewConsent(of id: ServiceID) -> ReviewConsent? { nil }
    func setReviewConsent(_ consent: ReviewConsent?, of id: ServiceID) {}
}
private struct Text: ExternalAdapter {
    func draft(_ input: String, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft { RequestDraft(content: .text(input)) }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { Authentication() }
    func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
}

/// 不显示任何窗口：设置窗只造模型，搜索只取来源。
@MainActor @Suite final class 登记骨架 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func launch(_ registrations: [Registration] = Composition.registrations, plugins: [PluginManifest] = Composition.plugins) throws -> Composition {
        Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                    permissions: NoPermissions(), focus: desk.focus, registrations: registrations, plugins: plugins)
    }
    private func context(_ app: Composition, _ capability: CapabilityID) -> ComponentContext {
        app.capabilities.context(for: app.ledger.host, manifest: ComponentManifest(id: "test", title: "", enabledByDefault: true, actions: [], optional: [capability]))
    }

    @Test func 十一个功能的次序与类别() {
        let headers = Composition.pluginHeaders
        #expect(headers.map(\.title) == ["搜索", "截图", "常用短语", "剪贴板", "OCR", "翻译", "语音输入", "录制", "窗口", "鼠标", "查快捷键"])
        #expect(headers.map(\.order) == [5, 10, 15, 20, 40, 50, 60, 70, 80, 85, 90])
        #expect(headers.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil })
        // 除了鼠标都归了类，它用功能名自成一组，快捷键页和菜单照样有地方放它的动作。
        let catalog = Catalog(host: HostComponent.manifest, plugins: headers.map { header in
            var plugin = header
            plugin.components = [ComponentManifest(id: ComponentID(rawValue: "\(header.id.rawValue).x"), title: "", enabledByDefault: true,
                                                   actions: [ActionDescriptor(id: ActionID(rawValue: "\(header.id.rawValue).go"), title: "")])]
            return plugin
        })
        #expect(headers.map { ActionCategory.of(ActionID(rawValue: "\($0.id.rawValue).go"), in: catalog) }
            == [.find, .image, .find, .find, .language, .language, .language, .record, .window, nil, .find])
    }

    @Test func 只有公共部分的功能不列出() {
        let headers = [PluginManifest(id: "a", title: "甲", components: []), PluginManifest(id: "b", title: "乙", components: []), PluginManifest(id: "c", title: "丙", components: [])]
        let plugins = Composition.plugins(from: headers, [Registration(plugin: "a", components: [Common.self]),
                                                          Registration(plugin: "b", components: [Common.self]), Registration(plugin: "b", components: [Plain.self])])
        #expect(plugins.map(\.id) == ["b"] && plugins[0].components.map(\.id) == ["test.common", "test.plain"])
    }

    @Test func 登记的页面与搜索来源接在固定的后面() throws {
        let extra = Registration(pages: { app in app.liveOccupancy() != nil ? [] : [SidebarEntry("extra", "另一页", symbol: "gearshape", section: .general) { EmptyView() }] },
                                 searchSources: { _ in [ManualSource("extra")] })
        let app = try launch(Composition.registrations + [extra]), model = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        let features = Composition.plugins.map(\.id.rawValue)
        let general = ["general", "hotkeys", "services", "permissions", "running", "about"]
        #expect(!features.isEmpty && model.entries.map(\.id) == general + ["extra"] + features)
        app.liveOccupancy = { .cancelled }
        #expect(model.entries.map(\.id) == general + features)   // 每次现取，页面能随状态进出
        let sources = app.makeSearchSources()
        #expect(sources.count == 5 && sources[0] is CommandSource && sources[1] is FeatureSource && sources[2] is IntakeSource && sources[3].descriptor.id == "extra" && sources[4] is WebSource)   // 网址总在最后
    }

    @Test func 登记的页面按规格的次序插进上段() throws {
        func page(_ id: String, _ section: SidebarEntry.Section = .general) -> Registration {
            Registration(pages: { _ in [SidebarEntry(id, id, symbol: "star", section: section) { EmptyView() }] })
        }
        // 登记的先后故意与侧栏相反；下段放一页与「快捷键」同号的，它不该被提到前面。
        let extra = [page("other"), page("running"), page("z", .feature), page("hotkeys", .feature), page("services"), page("general")]
        let app = try launch(extra, plugins: []), model = app.makeSettings(autosaveName: "").model
        let upper = ["general", "hotkeys", "services", "permissions", "running", "about", "other"]
        #expect(model.entries.map(\.id) == upper + ["z", "hotkeys"])
        model.open("features"); defer { model.close() }   // 「功能」总页临时列出时在最前
        #expect(model.entries.map(\.id) == ["features"] + upper + ["z", "hotkeys"])
    }

    @Test func 启动时按次序各接一次线_取得到外壳焦点与提示窗() throws {
        var calls: [String] = []
        let first = Registration(services: { _ in calls.append("services") }, launch: { app in
            calls.append("一"); app.shell?.openSearch(); app.focus.hold().end()
            #expect(app.dialogs.window() == nil)
        })
        let app = try launch([first, Registration(launch: { _ in calls.append("二") })], plugins: [])
        #expect(calls == ["services"] && shell.calls.isEmpty)   // 装配时不接线
        app.launch()
        #expect(calls == ["services", "一", "二"] && shell.calls == ["search"])
    }

    @Test func 登记完之后才换上的服务目录_外接请求看得到() async throws {
        let app = try launch(), client = try context(app, Capability.external.id).service(.external), call = ExternalCall(Text(), input: "x", service: "s")
        await #expect(throws: ExternalError.noService) { try await client.confirm(call) }   // 真的服务配置，一个都没添加
        var changes = 0
        let watching = app.serviceRelay.changes.observe { changes += 1 }
        let old = Directory(), new = Directory()
        old.isSystemOnly = true
        app.serviceDirectory = old; #expect(changes == 1)
        await #expect(throws: ExternalError.systemOnly) { try await client.confirm(call) }
        app.serviceDirectory = new; #expect(changes == 2)   // 换掉就算变化，旧确认当场作废
        await #expect(throws: ExternalError.noService) { try await client.confirm(call) }
        old.changes.send(); #expect(changes == 2)
        new.isSystemOnly = true; new.changes.send(); #expect(changes == 3)
        await #expect(throws: ExternalError.systemOnly) { try await client.confirm(call) }
        #expect(app.ledger.entries().isEmpty)
        withExtendedLifetime(watching) {}
    }

    @Test func 登记完之后才换上的实时占用_选区看得到() async throws {
        let app = try launch(), selection = try context(app, Capability.selection.id).service(.selection), session = InvocationID()
        app.liveOccupancy = { .busy("record.video", session) }
        // 先取消再开始：万一没有问到占用，也停在采集之前，不会在屏幕上拉出选区。
        let error = await Task { () -> ActionError? in
            withUnsafeCurrentTask { $0?.cancel() }
            do throws(ActionError) { _ = try await selection.begin(SelectionOptions(mode: .region)); return nil } catch { return error }
        }.value
        #expect(error == .busy("record.video", session))
    }

    @Test func 登记不会留住整个装配() throws {
        weak var gone: Composition?
        do { let app = try launch(); app.launch(); gone = app }
        #expect(gone == nil)
    }
}
