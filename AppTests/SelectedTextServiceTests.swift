import AppKit
@testable import CapturePin
import Contracts
@testable import Popdo
import SearchCommon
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
/// 具名的私有粘贴板，不是用户的剪贴板。文字等人来读才给，因此看得出读没读过。
@MainActor private final class Handed: NSObject {
    let board = NSPasteboard(name: NSPasteboard.Name("SelectedTextServiceTests.\(UUID().uuidString)"))
    private let text: String
    private(set) var reads = 0
    init(_ text: String) { self.text = text; super.init(); board.declareTypes([.string], owner: self) }
    @objc func pasteboard(_ sender: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) { reads += 1; sender.setString(text, forType: type) }
}
@MainActor private final class Told: Notices {
    private(set) var shown: [Notice] = []
    func show(_ notice: Notice, onButton: (@MainActor () -> Void)?) { shown.append(notice) }
    func dismiss(key: String) {}
}
/// 菜单项的方法名、它固定做的动作、调用它。
private struct Entry: Sendable, CustomTestStringConvertible {
    let message: String, action: ActionID, call: @MainActor @Sendable (SelectedTextService, NSPasteboard, String?) -> Void
    var testDescription: String { message }
    static let all = [
        Entry(message: "translateSelection", action: "translate.text") { var error: NSString = ""; $0.translateSelection($1, userData: $2, error: &error) },
        Entry(message: "pinSelection", action: "capture.pin.pin") { var error: NSString = ""; $0.pinSelection($1, userData: $2, error: &error) },
    ]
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
    @Test(arguments: Entry.all, ["capture.pin.pin", "translate.text", "/Applications/Safari.app", "yixia://run?action=host.settings", "退出"])
    private func 像命令的文字也只当文字_动作由菜单项定(_ entry: Entry, _ text: String) throws {
        let handed = Handed(text)
        defer { handed.board.releaseGlobally() }
        entry.call(desk.service, handed.board, "host.quit")
        let call = try #require(desk.started.first)
        guard case .text(let sent) = call.input else { Issue.record("不是文字"); return }
        #expect(desk.started.count == 1 && call.action == entry.action && call.source == .service && sent == text && call.target == nil && handed.reads == 1)
        #expect(desk.asked.count == 1 && desk.asked[0].0 == entry.action && desk.asked[0].1 == .text && desk.asked[0].2 == .service)
    }
    @Test func 服务菜单八项收什么_菜单项与处理的方法一一对应() throws {
        let items = try #require(Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])
        #expect(items.map { ($0["NSMenuItem"] as? [String: String])?["default"] } == ["翻译所选文字", "钉住所选文字", "在 Popdo 里搜索", "用 Popdo 处理…", "用 Popdo 编辑", "用 Popdo 提取文字", "用 Popdo 钉住", "用 Popdo 转成动图"])
        #expect(items.map { $0["NSMessage"] as? String } == Entry.all.map(\.message) + ["searchFolder", "handleFile", "editImage", "readImageText", "pinImage", "convertVideo"])
        let files = ["searchFolder": ["public.folder"], "handleFile": ["public.data", "com.apple.package"], "editImage": ["public.image"], "readImageText": ["public.image"], "pinImage": ["public.image"], "convertVideo": ["public.movie"]]
        for item in items {
            #expect(item["NSPortName"] as? String == Bundle.main.executableURL?.lastPathComponent)
            let file = files[try #require(item["NSMessage"] as? String)]
            #expect(item["NSSendTypes"] as? [String] == (file == nil ? ["public.utf8-plain-text", "NSStringPboardType"] : nil) && item["NSSendFileTypes"] as? [String] == file && item["NSReturnTypes"] == nil)
            #expect(item["NSKeyEquivalent"] == nil)   // 键由用户在系统设置里定
        }
        // 系统按「方法名:userData:error:」找处理者，两边从实物里各取一份来比，哪边多一个都算漏。
        var count: UInt32 = 0
        let methods = try #require(class_copyMethodList(SelectedTextService.self, &count))
        defer { free(methods) }
        let suffix = ":userData:error:", handled = (0..<Int(count)).map { NSStringFromSelector(method_getName(methods[$0])) }.filter { $0.hasSuffix(suffix) }
        #expect(handled.sorted() == items.compactMap { $0["NSMessage"] as? String }.map { $0 + suffix }.sorted())
    }

    /// 键就是 `default`：系统按它记住用户改过的快捷键，英文只写在这张表里。菜单项从实物里取全，以后新加一项忘了写英文就会在这里失败。
    @Test func 服务菜单每一项都有中英两份() throws {
        let items = try #require(Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]]).compactMap { ($0["NSMenuItem"] as? [String: String])?["default"] }
        let zh = try #require(systemText("ServicesMenu", "zh-Hans")), en = try #require(systemText("ServicesMenu", "en"))
        #expect(items.filter { zh[$0] != $0 || en[$0] == nil }.isEmpty)
        #expect(en == ["翻译所选文字": "Translate Selected Text", "钉住所选文字": "Pin Selected Text", "在 Popdo 里搜索": "Search in Popdo",
                       "用 Popdo 处理…": "Use Popdo…", "用 Popdo 编辑": "Edit with Popdo", "用 Popdo 提取文字": "Extract Text with Popdo", "用 Popdo 钉住": "Pin with Popdo", "用 Popdo 转成动图": "Convert to GIF with Popdo"])
    }

    /// 真的贴图、路由、设置定位与失败提示。全程拉着幕布，贴图不上屏幕；剪贴板是具名的，提示只记不弹。
    @Test func 钉住所选文字_开着钉成一张文字_关着一次都不读_提示去开启() async throws {
        let shell = RecordingShell(), clipboard = NSPasteboard(name: NSPasteboard.Name("SelectedTextServiceTests.\(UUID().uuidString)"))
        defer { clipboard.releaseGlobally() }
        let registrations: [Registration] = [.hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .hostServices, .pin]
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)), dataFolder: folder,
                              permissions: NoPermissions(), focus: FakeDesk().focus, secrets: ProviderBench.Drawer(), registrations: registrations,
                              plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        app.capabilities.register(.clipboard) { SystemClipboard(owner: $0, pasteboard: clipboard) }
        var asked: [(text: String, buttons: [String])] = []
        app.dialogs.present = { alert, _ in
            asked.append((alert.informativeText, alert.buttons.map(\.title)))
            return NSApplication.ModalResponse(rawValue: alert.buttons[0].tag)
        }
        let lift = app.curtain.draw(); defer { lift() }
        let service = SelectedTextService(center: app.center) { [center = app.center] in center.onFailure($0, $1) }, pin = Entry.all[1], untouched = clipboard.changeCount

        let blank = Handed(" \n\t"), text = Handed("Login failed: incorrect password"), closed = Handed("关着时不该看到")
        defer { for handed in [blank, text, closed] { handed.board.releaseGlobally() } }
        pin.call(service, blank.board, nil)
        #expect(blank.reads == 1 && app.runtime.state(of: "capture.pin") == .idle)
        pin.call(service, text.board, "translate.text")
        func pins() -> [PinComponent.Pin] { (app.runtime.liveInstance(of: "capture.pin") as? PinComponent)?.pins ?? [] }
        #expect(await eventually { pins().count == 1 })
        guard case .text(let pinned)? = pins().first?.content else { Issue.record("没有钉成文字"); return }
        #expect(pinned == "Login failed: incorrect password" && text.reads == 1 && pins().first?.panel.isVisible == false && asked.isEmpty)
        let component = try #require(app.runtime.liveInstance(of: "capture.pin") as? PinComponent)
        component.pins.forEach(component.close)

        try await app.runtime.disable(["capture.pin"])
        pin.call(service, closed.board, nil)
        #expect(await eventually { !shell.calls.isEmpty })
        #expect(closed.reads == 0 && pins().isEmpty && asked.map(\.text) == ["「贴图」未开启"] && asked.first?.buttons == ["去开启", "取消"])
        #expect(app.pluginCenter.landing?.component == "capture.pin", "\(shell.calls)")
        #expect(clipboard.changeCount == untouched)
    }

    /// 正式登记交给系统的那个处理者：打开搜索并停在文件夹里，选了几个只用第一个并说明，来源关着时提示去开启。
    @Test func 在这里搜索_经正式登记打开搜索_几个只用第一个_关着去开启() async throws {
        let shell = RecordingShell(), notices = Told(), board = NSPasteboard(name: NSPasteboard.Name("SelectedTextServiceTests.\(UUID().uuidString)")); defer { board.releaseGlobally() }
        let registrations: [Registration] = [.hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .hostServices, .searchFiles, .translatePanel, Registration(services: { $0.capabilities.register(.notices) { _ in notices } })]
        var service: SelectedTextService?, asked: [(title: String, text: String, buttons: [String])] = [], error: NSString = ""
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)), dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus,
                              registrar: DeskKeys(), secrets: ProviderBench.Drawer(), pasteboard: Composition.deskBoard, transport: NoNetwork(), downloads: NoDownloads(), serviceMenu: { service = $0 as? SelectedTextService }, openWeb: { _ in false }, registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        app.dialogs.present = { alert, _ in asked.append((alert.messageText, alert.informativeText, alert.buttons.map(\.title))); return NSApplication.ModalResponse(rawValue: alert.buttons[0].tag) }
        app.launch(); let handler = try #require(service)
        func hand(_ names: String...) throws {
            let urls = names.map { folder.appending(path: $0, directoryHint: .isDirectory) }
            for url in urls { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            board.clearContents(); board.writeObjects(urls.map { $0 as NSURL }); handler.searchFolder(board, userData: "host.quit", error: &error)
        }
        try hand("合同"); #expect(shell.calls == ["search:合同"] && notices.shown.isEmpty)
        #expect(FileToken(try #require(shell.places.first)) == .place(.init(root: nil, path: folder.standardizedFileURL.appending(path: "合同").path)))
        try hand("发票", "合同"); #expect(shell.calls == ["search:合同", "search:发票"] && notices.shown.map(\.title) == ["只在「发票」里搜索"] && notices.shown.first?.detail == "一次只能选一个文件夹" && notices.shown.first?.button == nil)
        // 访达给的可能是按编号写的地址。
        let url = folder.appending(path: "报 价"); try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        board.clearContents(); board.setString((try #require((url as NSURL).fileReferenceURL()) as NSURL).absoluteString!, forType: .fileURL)
        handler.searchFolder(board, userData: nil, error: &error); #expect(shell.places.last?.title == "报 价")
        // 只有文字、什么都没有的，不当成文件夹。
        for text in [folder.path, nil] { board.clearContents(); if let text { board.setString(text, forType: .string) }; handler.searchFolder(board, userData: nil, error: &error) }
        // 混着选时只认文件夹，文件不算「选了几个」；只有文件时什么也不做。
        let file = folder.appending(path: "报价.pdf"); try Data("x".utf8).write(to: file)
        for urls in [[file], [file, url]] { board.clearContents(); board.writeObjects(urls.map { $0 as NSURL }); handler.searchFolder(board, userData: nil, error: &error) }
        #expect(shell.calls == ["search:合同", "search:发票", "search:报 价", "search:报 价"] && notices.shown.count == 1, "\(shell.calls)")
        #expect(shell.places.count == 4 && asked.isEmpty && app.runtime.liveInstance(of: "search.files") == nil)

        try await app.runtime.disable(["search.files"])
        try hand("合同"); #expect(await eventually { app.pluginCenter.landing?.component == "search.files" })
        #expect(shell.places.count == 4 && asked.map(\.text) == ["「文件」未开启"] && asked.first?.buttons == ["去开启", "取消"])
    }

    /// 「用 Popdo 处理…」走正式登记：文件来源开着交标签，关着退到拖入用的那一层。文件一眼也不看。
    @Test func 处理一个文件_来源开着交标签_关着交给拖入那一层_说不清的不打开() async throws {
        let shell = RecordingShell(), board = NSPasteboard(name: NSPasteboard.Name("SelectedTextServiceTests.\(UUID().uuidString)")); defer { board.releaseGlobally() }
        let registrations: [Registration] = [.hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .hostServices, .searchFiles, .translatePanel]
        var service: SelectedTextService?, asked: [String] = [], error: NSString = ""
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)), dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus,
                              registrar: DeskKeys(), secrets: ProviderBench.Drawer(), pasteboard: Composition.deskBoard, transport: NoNetwork(), downloads: NoDownloads(), serviceMenu: { service = $0 as? SelectedTextService }, openWeb: { _ in false }, registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        app.dialogs.present = { alert, _ in asked.append(alert.informativeText); return .cancel }
        app.launch(); let handler = try #require(service)
        func hand(_ urls: URL...) { board.clearContents(); board.writeObjects(urls.map { $0 as NSURL }); handler.handleFile(board, userData: "host.quit", error: &error) }
        let picture = folder.appending(path: "登录 报错.png"), package = folder.appending(path: "助手.app", directoryHint: .isDirectory), gone = folder.appending(path: "不见了.pdf")
        try Data("x".utf8).write(to: picture); try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)

        // 不见了的照样打开面板，原因由那一行写。
        for url in [picture, package, gone] { hand(url) }
        #expect(shell.calls == ["file:登录 报错.png", "file:助手.app", "file:不见了.pdf"] && asked.isEmpty)
        #expect(shell.files.map(FileToken.init) == [picture, package, gone].map { .only(path: $0.standardizedFileURL.path) })
        // 按编号写的地址换成路径；文件已经不在的连名字也没有，打不开。
        board.clearContents(); board.setString((try #require((picture as NSURL).fileReferenceURL()) as NSURL).absoluteString!, forType: .fileURL)
        handler.handleFile(board, userData: nil, error: &error); #expect(shell.files.last?.title == "登录 报错.png" && shell.files.count == 4)
        board.clearContents(); board.setString("file:///.file/id=1.18446744073709551614", forType: .fileURL)   // 哪个文件都不是
        handler.handleFile(board, userData: nil, error: &error); #expect(await eventually { asked == ["读不了「文件」"] } && shell.calls.count == 4, "\(asked) \(shell.calls)")
        // 选了两个；只有文字、什么都没有。
        hand(package, gone); #expect(await eventually { asked.last == "一次只能处理一个" })
        for text in [package.path, nil] { board.clearContents(); if let text { board.setString(text, forType: .string) }; handler.handleFile(board, userData: nil, error: &error) }
        #expect(shell.calls.count == 4 && asked.count == 2 && app.runtime.liveInstance(of: "search.files") == nil)

        try await app.runtime.disable(["search.files"]); hand(package)
        #expect(shell.calls.last == "intake:助手.app" && shell.intakes.map(\.grant) == [.service] && shell.files.count == 4 && asked.count == 2)
        hand(package, gone); #expect(await eventually { asked.count == 3 } && asked.last == "一次只能处理一个" && shell.intakes.count == 1)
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
