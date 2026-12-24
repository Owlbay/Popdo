import AppKit
import Contracts
@testable import MacToolkit
import Testing
import TranslateCommon

/// 只记下发起了什么。
@MainActor private final class Desk: CommandCenter {
    let catalog = Catalog(host: HostComponent.manifest, plugins: []), changes = ChangeSignal(), sessions: [Session] = []
    var error: ActionError?
    private(set) var started: [Invocation] = [], notices: [(ActionID, ActionError)] = [], asked: [(ActionID, Content.Kind?, EntryID)] = []
    private(set) lazy var service = SelectedTextService(center: self) { [unowned self] in notices.append(($0, $1)) }
    func availability(of action: ActionID, kind: Content.Kind?, from entry: EntryID) -> ActionError? { asked.append((action, kind, entry)); return error }
    func actions(for kind: Content.Kind, target: ScreenTarget?, from entry: EntryID) -> [ActionDescriptor] { [] }
    func start(_ call: Invocation) throws(ActionError) -> Task<Result<Content, ActionError>, Never> { started.append(call); return Task { .success(.empty) } }
    func control(_ control: SessionControl, session: InvocationID) {}
    func cancel(_ session: InvocationID) {}
}
/// 空的翻译引擎，只为让面板的动作可用。
@MainActor private final class Engine: Component {
    nonisolated static let manifest = ComponentManifest(id: "translate.test", title: "测试引擎", enabledByDefault: true, actions: [], provides: [.translateEngine])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite final class 系统选词 {
    private let desk = Desk(), folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func 不可用时只提示原因_不读选中的文字() {
        desk.error = .missing(.translateEngine)
        var reads = 0
        desk.service.handle("translate.text") { reads += 1; return "a" }
        #expect(reads == 0 && desk.started.isEmpty)
        #expect(desk.notices.map(\.0) == ["translate.text"] && desk.notices.first?.1 == .missing(.translateEngine))
    }
    @Test func 可用时读一次_空白什么也不做() {
        var reads = 0
        for text in ["", " \n\t", nil] { desk.service.handle("translate.text") { reads += 1; return text } }
        #expect(reads == 3 && desk.started.isEmpty && desk.notices.isEmpty)
    }
    @Test(arguments: ["capture.pin.pin", "/Applications/Safari.app", "yixia://run?action=host.settings", "退出"])
    func 像命令的文字也只当文字_动作由菜单项定(_ text: String) throws {
        // 具名的私有粘贴板，不是用户的剪贴板。
        let board = NSPasteboard(name: NSPasteboard.Name("SelectedTextServiceTests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString(text, forType: .string)
        var error: NSString = ""
        desk.service.translateSelection(board, userData: "host.quit", error: &error)
        let call = try #require(desk.started.first)
        guard case .text(let sent) = call.input else { Issue.record("不是文字"); return }
        #expect(desk.started.count == 1 && call.action == "translate.text" && call.source == .service && sent == text && call.target == nil)
        #expect(desk.asked.count == 1 && desk.asked[0].1 == .text && desk.asked[0].2 == .service)
    }
    @Test func 服务菜单只收纯文字_每一项都有处理的方法() throws {
        let items = try #require(Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])
        #expect(items.map { ($0["NSMenuItem"] as? [String: String])?["default"] } == ["翻译所选文字"])
        for item in items {
            let message = try #require(item["NSMessage"] as? String)
            #expect(desk.service.responds(to: Selector((message + ":userData:error:"))))
            #expect(item["NSPortName"] as? String == Bundle.main.executableURL?.lastPathComponent)
            #expect(item["NSSendTypes"] as? [String] == ["public.utf8-plain-text", "NSStringPboardType"] && item["NSReturnTypes"] == nil)
        }
    }

    @Test func 装配好以后_有引擎才可用_首选取自服务页() async throws {
        func make(_ extra: [Registration]) throws -> Composition {
            let all = Composition.registrations + extra
            return Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)), dataFolder: folder,
                               permissions: NoPermissions(), focus: FakeDesk().focus, registrations: all, plugins: Composition.plugins(from: Composition.pluginHeaders, all))
        }
        let app = try make([Registration(plugin: "translate", components: [Engine.self])]), action: ActionID = "translate.text"
        #expect(app.center.availability(of: action, kind: .text, from: .service) == nil)
        for id in app.center.catalog.components.filter({ $0.provides.contains(.translateEngine) }).map(\.id) { try await app.runtime.disable([id]) }
        #expect(app.center.availability(of: action, kind: .text, from: .service) != nil)
        let preference = ProviderPreference(app.providers)
        #expect(preference.preferred == .builtIn && preference.title == "系统翻译")
        #expect(app.runtime.liveInstance(of: "translate.panel") == nil)
    }
}
