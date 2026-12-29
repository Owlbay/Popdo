import AppKit
@testable import CapturePin
import CommandRouting
import Contracts
import ExternalRequests
import Look
@testable import Popdo
import Providers
import SwiftUI
import Testing
import TranslateCommon
import TranslateModel
@testable import TranslatePanel
@testable import TranslateSystem

/// 系统翻译的替身：不碰系统框架，也就不会弹出下载语言包的窗。
private struct Local: SystemTranslator {
    func supported() async -> [LanguageID] { ["en", "ja", "zh-Hans", "zh-Hant"] }
    func status(from: LanguageID, to: LanguageID) async -> PackStatus { from == to || Set([from, to]) == ["zh-Hans", "zh-Hant"] ? .unsupported : .installed }
    func detect(_ text: String) async -> LanguageID? { text == "你好" ? "zh-Hant" : "en" }
    func translate(_ segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool, on stage: any TranslationStage) async throws(TranslationFailure) -> [String] { segments.map { "本机\($0)" } }
}
/// 只记录、不显示的一扇翻译窗。
@MainActor private final class Surface: PanelSurface {
    let model: PanelModel, events: PanelEvents
    private(set) var isClosed = false
    init(_ model: PanelModel, _ events: PanelEvents) { self.model = model; self.events = events }
    var window: NSWindow? { nil }
    func mount(_ view: NSView) -> @MainActor () -> Void { {} }
    func stepAside() -> @MainActor () -> Void { {} }
    func bringForward() { events.onFront() }
    func close() { isClosed = true; events.onClose() }
}
/// 清单就是正式贴图的，只是收下内容不开窗。真的贴图在下面要屏幕的那一套里。
@MainActor private final class QuietPin: Component {
    nonisolated static let manifest = PinComponent.manifest
    static var received: [(entry: EntryID, lines: [TextLine])] = []
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard call.action == "capture.pin.pin", case .lines(let lines) = call.input else { throw .notAccepted }
        Self.received.append((call.source, lines))
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}

/// 正式登记的翻译、服务配置、发送边界、路由、设置定位与失败提示接在一起。
/// 系统翻译、网络、确认框、钥匙串、剪贴板、提示窗是替身；翻译窗换成不显示的。
@MainActor private final class Stage {
    static let text = "Login failed: incorrect password", engines: [ComponentID] = ["translate.system", "translate.model", "translate.api"], action: ActionID = "translate.text"
    let folder = temporaryFolder(), shell = RecordingShell(), wire = ProviderBench.Wire(), reviewer = ProviderBench.Reviewer(), secrets = ProviderBench.Drawer()
    let board = NSPasteboard(name: .init("PopdoTests-\(UUID().uuidString)"))
    let app: Composition
    /// 弹过的提示：标题、正文、按钮。
    private(set) var asked: [(title: String, text: String, buttons: [String])] = []
    /// 按下写着它的那个，没有就按第一个。
    var answer = ""
    private(set) var surfaces: [Surface] = []

    /// - Parameter saved: 上一版存下的服务配置，原样放进偏好再启动。
    init(pin: Registration = Registration(plugin: "capture", components: [QuietPin.self]), saved: String? = nil) throws {
        QuietPin.received = []
        let defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path))
        if let saved { defaults.set(Data(#"{"version":1,"payload":"\#(Data(saved.utf8).base64EncodedString())"}"#.utf8), forKey: "preferences.host.providers") }
        let (wire, reviewer, board) = (wire, reviewer, board)
        let outside = Registration(services: { app in
            let center = ExternalCenter(directory: app.serviceRelay, transport: wire, reviewer: reviewer, log: { _ in })
            app.serviceDirectory = app.providers.source
            app.providers.connect(center, as: app.ledger.host)
            app.capabilities.register(.external) { center.client(for: $0) }
            app.capabilities.register(.providers) { [providers = app.providers] _ in providers }
            app.capabilities.register(.clipboard) { SystemClipboard(owner: $0, pasteboard: board) }
        })
        let registrations: [Registration] = [.hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .hostServices, outside, pin, .ocrExternal, .speechExternal,
                                             .translatePanel, .translateSystem, .translateModel, .translateAPI, .translateVendors]
        app = Composition(shell: shell, defaults: defaults, dataFolder: folder.appending(path: "Data"),
                          permissions: NoPermissions(), focus: FakeDesk().focus, secrets: secrets, registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        app.dialogs.present = { [weak self] alert, _ in
            guard let self else { return .cancel }   // 用例中途失败时，台子可能先没了
            asked.append((alert.messageText, alert.informativeText, alert.buttons.map(\.title)))
            return NSApplication.ModalResponse(rawValue: (alert.buttons.first { $0.title == answer } ?? alert.buttons[0]).tag)
        }
        PanelPreferences.update(app.vault.preferences("translate.panel", version: 1)) { $0.target = "zh-Hans" }   // 不随这台电脑的语言变
    }
    isolated deinit { board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }

    func set(_ on: Set<ComponentID>) async throws {
        try await app.runtime.disable(Set(Self.engines).subtracting(on))
        try app.runtime.enable(on)
        try tame()
    }
    /// 每次重开都是新实例，都要在用之前换掉碰系统的那一步。
    private func tame() throws {
        if app.runtime.isOn("translate.system") {
            let system = try #require(app.runtime.activate("translate.system").0 as? TranslateSystemComponent).system
            system.translator = Local(); system.home = { "zh-Hans" }
        }
        if app.runtime.isOn("translate.panel") {
            try #require(app.runtime.activate("translate.panel").0 as? TranslatePanelComponent).present = { [weak self] model, _, _, events in
                let surface = Surface(model, events)
                self?.surfaces.append(surface)
                return surface
            }
        }
    }
    func open(_ input: Content = .text(Stage.text), from entry: EntryID = .service, version: ContentVersion? = nil) async throws -> PanelModel {
        try tame()
        _ = try await app.center.start(Invocation(action: Self.action, source: entry, input: input, version: version)).value.get()
        return try #require(surfaces.last?.model)
    }
    func reply(_ kind: ProviderKind, _ text: String = "登录失败") {
        let body = switch kind.id {
        case ProviderKind.deepL.id: #"{"translations":[{"detected_source_language":"EN","text":"\#(text)"}]}"#
        case ProviderKind.youdao.id: #"{"errorCode":"0","translation":["\#(text)"],"l":"en2zh-CHS"}"#
        case ProviderKind.google.id: #"{"data":{"translations":[{"translatedText":"\#(text)","detectedSourceLanguage":"en"}]}}"#
        case ProviderKind.azure.id: #"{"value":[{"detectedLanguage":{"language":"en","score":1},"translations":[{"text":"\#(text)","language":"zh-Hans"}]}]}"#
        case ProviderKind.niutrans.id: #"{"from":"en","to":"zh","tgtText":"\#(text)"}"#
        case ProviderKind.libreTranslate.id: #"{"translatedText":"\#(text)"}"#
        default: #"{"choices":[{"message":{"content":"\#(text)"},"finish_reason":"stop"}]}"#
        }
        wire.reply = .init(text: body)
    }
    /// 测过的一份，可以设成首选。
    @discardableResult func add(_ kind: ProviderKind, preferred: Bool = false) async throws -> ServiceID {
        var draft = ProviderDraft(kind, for: .translate)
        if kind.hasModels { draft.values = [.name: "本机模型", .address: "http://127.0.0.1:11434", .model: "demo"] }
        else if kind.id == ProviderKind.libreTranslate.id { draft.values[.address] = "http://localhost:5001" }
        else {
            draft.secret = Secret(kind.id == ProviderKind.deepL.id ? "demo:fx" : "demo-secret")
            if kind.fields.contains(where: { $0.id == .account }) { draft.values[.account] = "demo-app" }
        }
        reply(kind)
        draft.test = await app.providers.test(draft)
        let id = try await app.providers.save(draft)
        if preferred { try app.providers.setPreferred(id, for: .translate) }
        return id
    }
    /// 等着点「发送…」。
    func waiting(_ input: Content = .text(Stage.text)) async throws -> PanelModel {
        let model = try await open(input)
        try #require(await eventually { model.phase == .waiting(.confirm) }, "\(model.phase)")
        return model
    }
    func settle() async { for _ in 0..<100 { await Task.yield() } }

    var menu: NSMenu {
        let menu = NSMenu()
        MenuContent(center: app.center, shortcut: { _ in nil }, runtime: app.runtime).menuNeedsUpdate(menu)
        return menu
    }
    /// OCR、听写的结果窗里看得到哪些去处。
    func offers(_ kind: Content.Kind) -> [ActionID] { app.center.handoff(for: app.ledger.host).actions(at: .resultPanel, for: kind, target: nil).map(\.id) }
}
extension PanelModel { fileprivate var isDone: Bool { if case .done = phase { true } else { false } } }

@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct 翻译整路 {
    // MARK: 随引擎开关

    @Test(arguments: 0..<8) func 八种开关组合_菜单_搜索_系统服务_结果窗一起出现一起消失(_ mask: Int) async throws {
        let stage = try Stage(), on = Set(Stage.engines.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)), isOn = !on.isEmpty
        try await stage.set(on)
        let menu = stage.menu, tools = menu.items.first { $0.title == "全部工具" }?.submenu?.items.map(\.title) ?? []
        #expect(menu.items.contains { $0.title == "文字翻译" } == isOn && tools.contains("文字翻译") == isOn)
        let found = CommandSource(center: stage.app.center, shortcut: { _ in nil }).rows("翻译")
        #expect(found.contains { $0.title == "文字翻译" } == isOn)
        #expect((stage.app.center.availability(of: Stage.action, kind: .text, from: .service) == nil) == isOn)
        #expect(stage.offers(.lines).contains(Stage.action) == isOn && stage.offers(.text).contains(Stage.action) == isOn)

        // 系统服务的菜单项藏不掉，所以关着时要说清楚。
        var notices: [ActionError] = [], reads = 0
        let service = SelectedTextService(center: stage.app.center) { [center = stage.app.center] in notices.append($1); center.onFailure($0, $1) }
        service.handle(Stage.action) { reads += 1; return Stage.text }
        guard !isOn else {
            #expect(await eventually { stage.surfaces.count == 1 })
            #expect(reads == 1 && notices.isEmpty && stage.asked.isEmpty && stage.surfaces.first?.model.text == Stage.text)
            return
        }
        // 三个引擎的开关都在「翻译」页，所以停到那一页。
        #expect(await eventually { stage.shell.calls == ["settings:translate"] }, "\(stage.shell.calls)")
        #expect(stage.app.pluginCenter.landing == SettingsLanding(page: "translate"))
        #expect(reads == 0 && notices == [.disabled("translate.panel")] && stage.surfaces.isEmpty)
        #expect(stage.asked.map(\.title) == ["没有翻译"] && stage.asked.first?.text == "「翻译」未开启" && stage.asked.first?.buttons == ["去开启", "取消"])
    }
    @Test func 正式登记里_文字翻译在首层排在截图识字后面() throws {
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let permissions = NoPermissions()
        permissions.granted = [.screenCapture]
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, permissions: permissions,
                              focus: FakeDesk().focus, secrets: ProviderBench.Drawer()), menu = NSMenu()
        MenuContent(center: app.center, shortcut: { _ in nil }, runtime: app.runtime).menuNeedsUpdate(menu)
        #expect(menu.items.prefix { !$0.isSeparatorItem }.map(\.title) == ["搜索", "区域截图", "截图 OCR", "文字翻译"])
    }
    @Test func 开着窗时引擎全关_窗跟着关_再开就是新的一扇() async throws {
        let stage = try Stage(), model = try await stage.open()
        #expect(await eventually { model.shown == "本机\(Stage.text)" })
        try await stage.app.runtime.disable(Set(Stage.engines))
        #expect(stage.surfaces.first?.isClosed == true && stage.app.ledger.entries().isEmpty)
        try stage.app.runtime.enable(["translate.system"])
        let fresh = try await stage.open(.text("again"))
        #expect(await eventually { fresh.shown == "本机again" } && stage.surfaces.count == 2)
    }

    // MARK: OCR、贴图

    @Test func 从识字交来的_图改过就清掉_在途的请求也停() async throws {
        let stage = try Stage(), image = ContentSource()
        try await stage.set(["translate.system", "translate.api"])
        try await stage.add(.deepL, preferred: true)
        let sent = stage.wire.requests.count, model = try await stage.open(.lines([TextLine(Stage.text)]), from: .resultPanel, version: image.current)
        #expect(await eventually { model.phase == .waiting(.confirm) } && model.recognized == 1)
        stage.wire.reply.isHeld = true
        model.press(.send)
        #expect(await eventually { stage.wire.requests.count == sent + 1 })
        image.advance()
        #expect(model.phase == .outdated && model.text.isEmpty && model.notice?.text == "图片改过了")
        stage.wire.release(#"{"translations":[{"detected_source_language":"EN","text":"迟到"}]}"#)
        await stage.settle()
        #expect(model.phase == .outdated && model.shown == nil && stage.wire.requests.count == sent + 1)
        #expect(await eventually { stage.app.ledger.entries().isEmpty })
    }
    @Test func 钉住_双语逐段经正式路由交给贴图_关掉贴图就没有这个按钮_译文还能复制() async throws {
        let stage = try Stage(), model = try await stage.open(.text("one\ntwo"))
        #expect(await eventually { model.isDone && model.canPin })
        model.pin()
        #expect(await eventually { QuietPin.received.count == 1 })
        #expect(QuietPin.received.first?.entry == .resultPanel && QuietPin.received.first?.lines == [TextLine("one", translation: "本机one"), TextLine("two", translation: "本机two")])
        try await stage.app.runtime.disable(["capture.pin"])
        #expect(await eventually { !model.canPin })
        model.pin(); model.copy()
        #expect(await eventually { stage.board.string(forType: .string) == "本机one\n本机two" })
        #expect(QuietPin.received.count == 1 && model.trouble == nil && stage.asked.isEmpty)
        try stage.app.runtime.enable(["capture.pin"])
        #expect(await eventually { model.canPin })
    }
    @Test func 你好译成简体中文_说原文已经是() async throws {
        let stage = try Stage(), model = try await stage.open(.text("你好"))
        #expect(await eventually { model.phase == .failed(.sameLanguage("zh-Hans")) })
        #expect(model.notice == PanelNotice(lead: .none, text: "原文已经是简体中文", buttons: [.pickTarget]))
    }

    // MARK: 译文的出处

    @Test(arguments: [
        (ProviderKind.google, "translation.googleapis.com", "由 Google 翻译提供支持", false), (.azure, "api.cognitive.microsofttranslator.com", nil, true),
        (.niutrans, "api.niutrans.com", "由小牛翻译提供技术支持", true), (.libreTranslate, "localhost", nil, true),
    ] as [(ProviderKind, String, String?, Bool)])
    func 出处随服务出现_换回系统翻译就没有_谷歌的不能钉住(_ kind: ProviderKind, _ host: String, _ credit: String?, _ pins: Bool) async throws {
        let stage = try Stage()
        try await stage.set(["translate.system", "translate.api"])
        try await stage.add(kind)
        let model = try await stage.open()
        #expect(await eventually { model.isDone && model.canPin } && model.credit == nil)
        model.setRoute(try #require(model.routes.first { $0.title == kind.title }))
        #expect(await eventually { model.phase == .waiting(.confirm) } && model.credit == nil)   // 还没有译文
        model.press(.send)
        #expect(await eventually { model.shown == "登录失败" && model.isDone }, "\(model.phase)")
        #expect(stage.wire.requests.last?.url?.host() == host && model.credit?.text == credit && model.canPin == pins)
        model.pin()
        await stage.settle()
        #expect(await eventually { QuietPin.received.count == (pins ? 1 : 0) })
        model.setRoute(try #require(model.routes.first { !$0.isExternal }))
        #expect(await eventually { model.shown == "本机\(Stage.text)" && model.canPin } && model.credit == nil)
    }

    // MARK: 每次外发都确认

    @Test func 换服务要重新确认_只发给新选的那家_重开窗回到首选() async throws {
        let stage = try Stage()
        try await stage.set(Set(Stage.engines))
        try await stage.add(.deepL, preferred: true); try await stage.add(.youdao); try await stage.add(.model)
        let base = (sent: stage.wire.requests.count, asked: stage.reviewer.asked.count), model = try await stage.waiting()
        for (index, (kind, host, title)) in [(ProviderKind.deepL, "api-free.deepl.com", "DeepL"), (.youdao, "openapi.youdao.com", "有道"), (.model, "127.0.0.1", "本机模型")].enumerated() {
            if index > 0 {
                model.setRoute(try #require(model.routes.first { $0.title == title }))
                #expect(await eventually { model.phase == .waiting(.confirm) })
                await stage.settle()
                #expect(stage.wire.requests.count == base.sent + index && stage.reviewer.asked.count == base.asked + index && !model.isDone)   // 换过去也不自己发
            }
            stage.reply(kind)
            model.press(.send)
            #expect(await eventually { model.shown == "登录失败" }, "\(title) \(model.phase)")
            #expect(stage.wire.requests.count == base.sent + index + 1 && stage.reviewer.asked.count == base.asked + index + 1 && stage.wire.requests.last?.url?.host() == host)
        }
        #expect(try await stage.waiting().route.title == "DeepL")
    }
    @Test func 改原文要重新确认_发出去的是改过的() async throws {
        let stage = try Stage()
        try await stage.set(["translate.api"])
        try await stage.add(.deepL, preferred: true)
        let sent = stage.wire.requests.count, asked = stage.reviewer.asked.count, model = try await stage.waiting()
        model.edit("Permission denied")   // 停在待发送时改
        await stage.settle()
        #expect(stage.wire.requests.count == sent && stage.reviewer.asked.count == asked && model.phase == .idle)
        for text in ["Permission denied", "Retry later"] {
            model.edit(text)
            model.translate()
            #expect(await eventually { model.shown == "登录失败" && model.isDone })
            #expect(stage.reviewer.asked.last?.content == .text(text))
        }
        #expect(stage.wire.requests.count == sent + 2 && stage.reviewer.asked.count == asked + 2)
    }
    @Test func 没成时不重发_重试要重新确认_余额与额度分开说() async throws {
        let stage = try Stage()
        try await stage.set(["translate.api"])
        try await stage.add(.deepL); try await stage.add(.youdao, preferred: true)
        let sent = stage.wire.requests.count, asked = stage.reviewer.asked.count, model = try await stage.waiting()
        stage.wire.reply = .init(error: URLError(.networkConnectionLost))
        model.press(.send)
        #expect(await eventually { model.notice?.text == "没收到结果，可能已计费" })
        await stage.settle()
        #expect(stage.wire.requests.count == sent + 1 && stage.reviewer.asked.count == asked + 1 && model.text == Stage.text)
        stage.reviewer.choice = .cancel
        model.press(.retry(asks: true))
        #expect(await eventually { stage.reviewer.asked.count == asked + 2 && model.phase == .waiting(.confirm) })
        #expect(stage.wire.requests.count == sent + 1)
        stage.reviewer.choice = .confirm
        stage.wire.reply = .init(text: #"{"errorCode":"401"}"#)
        model.press(.send)
        #expect(await eventually { model.notice?.text == "有道余额不足" })
        model.setRoute(try #require(model.routes.first { $0.title == "DeepL" }))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        stage.wire.reply = .init(status: 456)
        model.press(.send)
        #expect(await eventually { model.notice?.text == "DeepL 额度用完了" })
        #expect(stage.wire.requests.count == sent + 3 && stage.reviewer.asked.count == asked + 4)
    }
    @Test(arguments: [true, false]) func 点取消或关窗_一个请求都没有(_ cancels: Bool) async throws {
        let stage = try Stage()
        try await stage.set(["translate.model"])
        try await stage.add(.model, preferred: true)
        let sent = stage.wire.requests.count, asked = stage.reviewer.asked.count, model = try await stage.waiting()
        if cancels {
            stage.reviewer.choice = .cancel
            model.press(.send)
            #expect(await eventually { stage.reviewer.asked.count == asked + 1 && model.phase == .waiting(.confirm) })
        }
        stage.surfaces.last?.close()
        await stage.settle()
        #expect(stage.wire.requests.count == sent && stage.reviewer.asked.count == asked + (cancels ? 1 : 0))
        #expect(await eventually { stage.app.ledger.entries().isEmpty })
    }
    @Test func 只用系统自带_三样外接全停_在途的作废_关掉后不重放_本机照常() async throws {
        let stage = try Stage()
        try await stage.set(Set(Stage.engines))
        let ids = [try await stage.add(.deepL, preferred: true), try await stage.add(.youdao), try await stage.add(.model)]
        let model = try await stage.waiting(), sent = stage.wire.requests.count
        stage.wire.reply.isHeld = true
        model.press(.send)
        #expect(await eventually { stage.wire.requests.count == sent + 1 && stage.app.providers.inFlight == 1 })
        stage.app.providers.setSystemOnly(true)
        #expect(await eventually { model.phase == .blocked(.systemOnly) })
        #expect(model.notice == PanelNotice(lead: .none, text: "已设为只用系统自带", buttons: [.useSystem]))
        #expect(await eventually { stage.app.providers.inFlight == 0 })
        #expect(model.routes.filter(\.isExternal).map(\.state) == [.systemOnly, .systemOnly, .systemOnly])
        stage.wire.release(#"{"translations":[{"detected_source_language":"EN","text":"迟到"}]}"#)
        for id in ids {   // 测试与刷新列表也一样
            let draft = try #require(stage.app.providers.draft(of: id)), test = await stage.app.providers.test(draft)
            #expect(throws: ExternalError.systemOnly) { try test.result.get() }
        }
        #expect(model.shown == nil && stage.wire.requests.count == sent + 1)
        model.press(.useSystem)
        #expect(await eventually { model.shown == "本机\(Stage.text)" })
        let fresh = try await stage.open()
        #expect(await eventually { fresh.isDone && !fresh.route.isExternal })
        stage.app.providers.setSystemOnly(false)
        await stage.settle()
        #expect(stage.wire.requests.count == sent + 1)
        #expect(try await stage.waiting().route.title == "DeepL")   // 存着的首选还在
    }

    // MARK: 旧数据

    /// 上一版存的样子，逐字写死：读不出来，用户就得重填。
    private static let saved = #"""
    {"records":[
    {"id":"old-1","name":"DeepL","kind":"deepl","purpose":"translate","address":"https://api-free.deepl.com","credential":{"id":"key-1","version":1,"origin":"https://api-free.deepl.com"},"health":{"connection":"ok","verdicts":{"":{"state":{"verified":{}},"streams":false}},"models":[]}},
    {"id":"old-2","name":"有道","kind":"youdao","purpose":"translate","address":"https://openapi.youdao.com","account":"demo-app","credential":{"id":"key-2","version":1,"origin":"https://openapi.youdao.com"},"health":{"connection":"ok","verdicts":{"":{"state":{"verified":{}},"streams":false}},"models":[]}}
    ],"preferred":["translate","old-1"],"isSystemOnly":false,"trash":[],"hasOrphans":false}
    """#
    @Test func 上一版存的DeepL与有道_不用重填也不用重测_首选还在() async throws {
        let stage = try Stage(saved: Self.saved)
        _ = await stage.secrets.write(Secret("demo:fx"), "key-1"); _ = await stage.secrets.write(Secret("demo-secret"), "key-2")
        try await stage.set(["translate.api"])
        #expect(!stage.app.providers.isSystemOnly && stage.app.providers.entries.map(\.service.name) == ["DeepL", "有道"])
        let model = try await stage.waiting()
        #expect(model.route.title == "DeepL" && model.routes.map(\.state) == [.ready, .ready])
        for (index, kind) in [ProviderKind.deepL, .youdao].enumerated() {
            model.setRoute(try #require(model.routes.first { $0.title == kind.title }))
            #expect(await eventually { model.phase == .waiting(.confirm) })
            stage.reply(kind)
            model.press(.send)
            #expect(await eventually { model.shown == "登录失败" && model.isDone }, "\(kind.title) \(model.phase)")
            #expect(stage.wire.requests.count == index + 1 && model.credit == nil)
        }
        #expect(stage.wire.requests.first?.value(forHTTPHeaderField: "Authorization") == "DeepL-Auth-Key demo:fx")
    }

    // MARK: 服务页

    /// 与正式的「服务」页同一个模型，确认删除走装配里的提示窗。
    private func page(_ stage: Stage) -> ProviderSettingsModel {
        let model = ProviderSettingsModel(directory: stage.app.providers, ask: { alert, _ in await stage.app.dialogs.show(alert) }, window: { nil })
        model.start()
        return model
    }
    @Test(arguments: [
        (ProviderKind.deepL, [.address: "https://api.deepl.com", .secret: "demo"], [.address: "https://api-free.deepl.com", .secret: "demo:fx"], "api-free.deepl.com"),
        (.youdao, [.account: "demo-app", .secret: "demo-secret"], [.account: "demo-app-2", .secret: "demo-secret-2"], "openapi.youdao.com"),
        (.model, [.name: "本机模型", .address: "http://127.0.0.1:11434", .model: "demo"], [.address: "https://llm.example.invalid/v1", .secret: "demo-secret", .model: "demo-2"], "llm.example.invalid"),
    ] as [(ProviderKind, [ProviderField.ID: String], [ProviderField.ID: String], String)])
    func 添加_测试_设首选_改_重新测试_删(_ kind: ProviderKind, _ first: [ProviderField.ID: String], _ second: [ProviderField.ID: String], _ host: String) async throws {
        let stage = try Stage(), page = page(stage)
        try await stage.set(["translate.api", "translate.model"])
        page.add()
        #expect(page.kinds.map(\.title) == ["DeepL", "有道", "谷歌翻译", "微软翻译", "小牛翻译", "LibreTranslate", "模型接口", "PaddleOCR", "whisper.cpp"])
        page.sheet?.kind = kind.id; page.proceed()
        let form = try #require(page.sheet?.form)
        if kind.hasModels { form.purpose = .translate }
        for (field, text) in first { form.set(text, for: field) }
        stage.reply(kind)
        form.test()
        #expect(await eventually { form.isVerified }, "\(form.failure ?? "") \(form.draft.test.debugDescription)")
        #expect(stage.reviewer.asked.count == 1 && stage.reviewer.asked[0].isTest && stage.wire.requests.count == 1)
        form.save()
        #expect(await eventually { page.sheet == nil && page.entries.count == 1 })
        let id = page.entries[0].id
        page.choose(id, for: .translate)
        #expect(stage.app.providers.preferred(for: .translate) == id)
        // 面板当场用得上。
        #expect(try await stage.waiting().route.id.service == id.rawValue)

        page.edit(id)
        let edit = try #require(page.sheet?.form)
        #expect(edit.text(.secret).isEmpty)
        for (field, text) in second { edit.set(text, for: field) }
        edit.set("改过名", for: .name)
        #expect(!edit.isVerified && edit.canTest)
        edit.save()
        #expect(await eventually { page.sheet == nil })
        let old = stage.wire.requests.count
        #expect(page.entries[0].service.name == "改过名" && page.entries[0].service.endpoint.host == host)
        #expect(stage.app.providers.choices(for: .translate).last?.state == .needsTest)   // 旧的验证不沿用
        page.choose(nil, for: .translate); page.choose(id, for: .translate)               // 没测过的先测试，通过了才设
        #expect(await eventually { stage.app.providers.preferred(for: .translate) == id }, "\(stage.asked)")
        #expect(stage.wire.requests.count == old + 1 && stage.wire.requests.last?.url?.host() == host)
        #expect(Set(stage.secrets.items.values) == Set([second[.secret]].compactMap(\.self)))   // 换下来的密钥不留

        page.edit(id)
        stage.answer = "删除"
        try #require(page.sheet?.form).remove()
        #expect(await eventually { page.entries.isEmpty && page.sheet == nil })
        #expect(stage.asked.map(\.title) == ["删除「改过名」？"] && stage.secrets.items.isEmpty)
        let model = try await stage.open()
        #expect(model.phase != .waiting(.confirm) && stage.wire.requests.count == old + 1)
    }
    @Test func 装着的每一家都能添加_编号不重复_说明与申请入口都在() throws {
        let stage = try Stage(), page = page(stage)
        let manifest = ComponentManifest(id: "test", title: "", enabledByDefault: true, actions: [], optional: [Capability.translationVendors.id])
        let vendors = try stage.app.capabilities.context(for: stage.app.ledger.host, manifest: manifest).service(.translationVendors).map(\.kind)
        #expect(vendors == ["deepl", "youdao", "google", "azure", "niutrans", "libretranslate"])
        page.add()
        #expect(Set(page.kinds.map(\.id)).count == page.kinds.count)
        for vendor in vendors {
            let kind = try #require(page.kinds.first { $0.id.rawValue == vendor }, "\(vendor)")
            #expect(kind.uses == [.translate] && (vendor == "youdao" || kind.note != nil && kind.signUp != nil), "\(vendor)")
        }
    }
    @Test(arguments: [(ServicePurpose.translate, "你好，世界。", ProviderVerified.yes), (.ocr, "TAP 2468", .yes), (.ocr, "看不见图", .no)]) func 三种用途的模型接口都能添加并测试(_ purpose: ServicePurpose, _ text: String, _ verified: ProviderVerified) async throws {
        let stage = try Stage(), page = page(stage)
        page.add(); page.sheet?.kind = "model"; page.proceed()
        let form = try #require(page.sheet?.form)
        #expect(Set(form.kind.uses) == [.ocr, .translate, .transcribe])
        form.purpose = purpose
        for (field, value) in [.name: "模型", .address: "http://127.0.0.1:11434", .model: "demo"] as [ProviderField.ID: String] { form.set(value, for: field) }
        stage.reply(.model, text)
        form.test()
        #expect(await eventually { !form.isTesting })
        #expect(form.isVerified == (verified == .yes) && stage.wire.requests.count == 1)
    }
    enum ProviderVerified { case yes, no }
    @Test func 转写用的模型接口也能添加并测试() async throws {
        let stage = try Stage(), page = page(stage)
        page.add(); page.sheet?.kind = "model"; page.proceed()
        let form = try #require(page.sheet?.form)
        form.purpose = .transcribe
        for (field, value) in [.name: "转写", .address: "http://127.0.0.1:8080/v1", .model: "demo"] as [ProviderField.ID: String] { form.set(value, for: field) }
        stage.wire.reply = .init(text: #"{"text":"好"}"#)
        form.test()
        #expect(await eventually { form.isVerified })
    }

    // MARK: 设置里的去处

    @Test func 面板与设置里的几个按钮都去到对的地方() async throws {
        let stage = try Stage(), app = stage.app
        try await stage.set(["translate.api", "translate.model"])
        // 正式的设置内容，窗口从不显示。
        let settings = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let view = NSHostingView(rootView: PopdoSettingsView(model: settings) { _ in }.shortcutControls(app.shortcuts)), window = UnseenWindow(view, size: CGSize(width: 820, height: 760))
        defer { window.contentView = nil }
        var landing: SettingsLanding?   // 页面一出现就会取走，在开窗那一刻记下
        stage.shell.onCall = { [unowned stage] in
            landing = app.pluginCenter.landing
            // 「添加服务…」会弹出表单，挂上去就真的上屏了，所以不换页。怎么弹由「服务页」那一套测。
            if landing?.adding != nil { app.pluginCenter.landing = nil; return }
            if let page = stage.shell.calls.last?.split(separator: ":").last { settings.open(String(page)) }
        }
        settings.open("translate")

        func names() -> [String] { elements(view).map(\.name) }
        #expect(await eventually { Set(names()).isSuperset(of: ["译成", "语言包", "管理语言包"]) }, "\(names())")
        #expect(elements(view).contains { $0.role == "AXPopUpButton" && $0.name == "译成" }); #expect(elements(view).count { $0.name == "添加服务…" } == 2)   // 两种外接都开着
        // 去了「服务」页，并停在「翻译」那一行：停下时会把去处取走。
        func arrives(_ press: () throws -> Void) async throws {
            let count = stage.shell.calls.count
            try press()
            #expect(stage.shell.calls.count == count + 1 && stage.shell.calls.last == "settings:services")
            #expect(settings.current?.id == "services" && landing == SettingsLanding(page: "services", anchor: "translate"))
            #expect(await eventually { view.layoutSubtreeIfNeeded(); return app.pluginCenter.landing == nil && names().contains("只用系统自带") })
            settings.open("translate")
            #expect(await eventually { names().contains("语言包") })
        }
        // 两行各一个，各带自己的类型。
        func adds() throws -> [[String]] {
            try elements(view).filter { $0.name == "添加服务…" && $0.role == "AXButton" }.map { button in
                press(button.node)
                let place = try #require(landing)
                #expect(stage.shell.calls.last == "settings:services" && place == SettingsLanding(page: "services", anchor: "translate", adding: place.adding))
                return place.adding ?? []
            }
        }
        #expect(try Set(adds()) == [["deepl", "youdao", "google", "azure", "niutrans", "libretranslate"], ["model"]])
        try await arrives { try press("服务", in: view) }
        // 面板里的两个出路。
        let model = try await stage.open()
        #expect(await eventually { model.notice?.buttons == [.changeService] || model.notice?.buttons == [.setUp] }, "\(model.phase)")
        try await arrives { model.press(.setUp) }
        try await stage.add(.deepL, preferred: true)
        for _ in 0..<50 { await Task.yield() }
        #expect(names().count { $0 == "添加服务…" } == 2)   // 配过一家也还在
        let sending = try await stage.waiting()
        stage.wire.reply = .init(status: 403)
        sending.press(.send)
        #expect(await eventually { sending.notice == PanelNotice(lead: .failure, text: "DeepL 不接受这个密钥", buttons: [.editKey]) })
        try await arrives { sending.press(.editKey) }
        settings.close()
    }

    // 旁白看得到的名字，从外到里。
    private func elements(_ view: NSView) -> [(node: NSObject, name: String, role: String)] {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))   // 没有旁白在用时 SwiftUI 不建这棵树
        view.layoutSubtreeIfNeeded()
        func read(_ node: NSObject, _ name: String, _ old: NSAccessibility.Attribute) -> Any? {
            if node.responds(to: Selector(name)) { return node.perform(Selector(name))?.takeUnretainedValue() }
            let legacy = NSSelectorFromString("accessibilityAttributeValue:")
            return node.responds(to: legacy) ? node.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
        }
        func walk(_ node: NSObject, _ depth: Int) -> [(NSObject, String, String)] {
            if depth > 40 { return [] }
            let name = [read(node, "accessibilityLabel", .description), read(node, "accessibilityTitle", .title), read(node, "accessibilityValue", .value)].lazy.compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
            return [(node, name, read(node, "accessibilityRole", .role) as? String ?? "")] + (read(node, "accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { walk($0, depth + 1) }
        }
        return walk(view, 0)
    }
    private static let pressing = Selector(("accessibilityPerformPress"))
    private func press(_ name: String, in view: NSView) throws {
        press(try #require(elements(view).last { ($0.name == name || $0.name.hasPrefix(name + "、")) && $0.role == "AXButton" && $0.node.responds(to: Self.pressing) }?.node, "\(elements(view).map { "\($0.role) \($0.name)" })"))
    }
    private func press(_ node: NSObject) {
        let action = Self.pressing
        _ = unsafeBitCast(node.method(for: action), to: (@convention(c) (NSObject, Selector) -> Bool).self)(node, action)
    }
}

/// 真的贴图、真的翻译窗：要屏幕和键盘。
@MainActor @Suite(.serialized, .ownsScreen) struct 翻译上屏 {
    @Test func 真窗口_带着原文打开就译好_命令回车再译_空格复制_钉出双语贴图_关窗贴图还在() async throws {
        let stage = try Stage(pin: .pin), app = stage.app
        let system = try #require(app.runtime.activate("translate.system").0 as? TranslateSystemComponent).system
        system.translator = Local(); system.home = { "zh-Hans" }
        let panel = try #require(app.runtime.activate("translate.panel").0 as? TranslatePanelComponent), present = panel.present
        var opened: PanelModel?
        panel.present = { opened = $0; return present($0, $1, $2, $3) }
        _ = try await app.center.start(Invocation(action: Stage.action, source: .menu, input: .text("one"))).value.get()
        let model = try #require(opened), window = try #require(NSApp.windows.compactMap { $0 as? PanelWindow }.first { $0.isVisible }), controller = try #require(window.controller)
        defer { controller.close() }
        #expect(await eventually { window.isKeyWindow && window.firstResponder === controller.view.source.text && model.shown == "本机one" })
        press(18, "1", in: window)   // 光标在最前
        #expect(await eventually { model.text == "1one" && model.shown == "本机one" })
        press(36, "\r", .command, in: window)
        #expect(await eventually { model.shown == "本机1one" && model.isDone } && model.text == "1one")
        func name(_ view: AnyObject?) -> String? { (view as? NSControl)?.cell?.accessibilityLabel() }
        #expect(await eventually { controller.view.stops.map(name).last == "复制" })   // 按钮比状态晚一拍换
        for _ in controller.view.stops where name(window.firstResponder) != "复制" { press(48, "\t", in: window) }
        press(49, " ", in: window)
        #expect(await eventually { stage.board.string(forType: .string) == "本机1one" })
        press(53, "\u{1B}", in: window)
        #expect(window.firstResponder === controller.view.source.text)
        model.pin()
        let pin = try #require(app.runtime.activate("capture.pin").0 as? PinComponent)
        #expect(await eventually { pin.pins.count == 1 })
        guard case .lines(let lines) = pin.pins[0].content else { Issue.record("不是双语"); return }
        #expect(lines == [TextLine("1one", translation: "本机1one")])
        controller.close()
        #expect(pin.pins.count == 1 && pin.pins[0].panel.isVisible)
        pin.pins.forEach(pin.close)
    }
}
