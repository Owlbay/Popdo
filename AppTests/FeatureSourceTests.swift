import AppWords
import CapabilityAccess
import Contracts
import Foundation
import PluginRuntime
@testable import Popdo
import Testing

/// 默认关着、也提供搜索来源：关着时不许见到查询词，也不许有实例。
@MainActor private final class Closed: Component, SearchProviding {
    static var created = 0, asked: [String] = []
    nonisolated static let manifest = ComponentManifest(id: "test.closed", title: "假听写", enabledByDefault: false, actions: [
        ActionDescriptor(id: "closed.go", title: "假开始", aliases: ["听一段", "假旧称"], symbol: "mic"), ActionDescriptor(id: "closed.b", title: "假二"), ActionDescriptor(id: "closed.c", title: "假三"),
        ActionDescriptor(id: "closed.d", title: "假四"), ActionDescriptor(id: "closed.menu", title: "假菜单", entries: [.menu]),
        ActionDescriptor(id: "closed.live", title: "假活着", role: .whileLive),
    ], sources: [SearchSourceDescriptor(id: "closed", title: "假来源", order: 30)])
    init(context: ComponentContext) throws(ActionError) { Self.created += 1 }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        Self.asked.append(request.text); update(SearchBatch(items: [], isFinal: true)); return nil
    }
}

/// 数问了几次，按测试说的答；不弹窗。
@MainActor private final class Desk: Prompts {
    var asked = 0, agrees = true
    func ask(_ question: Question) async -> Answer { asked += 1; return Answer(button: agrees ? "yes" : "no") }
}

@MainActor @Suite(.serialized) final class 功能未开启 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk()
    private let dialogs = Desk()
    private var confirmed: Int { dialogs.asked }
    private var agrees: Bool { get { dialogs.agrees } set { dialogs.agrees = newValue } }
    deinit { try? FileManager.default.removeItem(at: folder) }
    init() { Closed.created = 0; Closed.asked = [] }

    private func launch(recovering: Bool = false, edit: (inout PluginManifest) -> Void = { _ in }) throws -> Composition {
        let own = Registration(plugin: "test", components: [Closed.self], beforeEnable: ["test.closed": { await $0.prompts.ask(Question(title: "开吗？", buttons: [])).button == "yes" }])
        let registrations = Composition.registrations(only: "capture", "translate") + [own]
        var plugins = Composition.plugins(from: Composition.pluginHeaders + [PluginManifest(id: "test", title: "假语音", symbol: "waveform", order: 99, components: [])], registrations)
        for index in plugins.indices { edit(&plugins[index]) }
        let app = Composition(shell: shell, recovering: recovering, defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)), dataFolder: folder,
                           permissions: NoPermissions(), focus: desk.focus, registrations: registrations, plugins: plugins)
        app.dialogs.present = { _, _ in .cancel }   // 接线走全，但绝不真的弹窗
        app.capabilities.register(.prompts) { [dialogs] _ in dialogs }
        return app
    }
    private func launchAll(recovering: Bool = false) throws -> Composition {
        Composition(shell: shell, recovering: recovering, defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)), dataFolder: folder, permissions: NoPermissions(), focus: desk.focus)
    }
    private func rows(_ app: Composition, _ query: String) -> [SearchResult] {
        var items: [SearchResult] = []
        _ = app.makeSearchSources()[1].search(SearchRequest(session: UUID(), text: query), target: nil) { items = $0.items }
        return items
    }

    @Test func 空词不出行_关着的动作按标题别名拼音都查得到() throws {
        let app = try launch()
        #expect(rows(app, "").isEmpty && rows(app, "  ").isEmpty && rows(app, "没有这个").isEmpty)
        for query in ["假开始", "听一段", "假旧称", "jks"] {
            let row = try #require(rows(app, query).first, "\(query)")
            #expect(row.title == "假开始" && row.isDimmed && row.accessories == [.button(tr("去开启"))] && row.origin == "假语音" && row.actions.map(\.title) == [tr("去开启")], "\(query)")
        }
        // 只在菜单里的、要有实例才有的不列；一个组件最多三行。
        #expect(rows(app, "假").filter { $0.id.hasPrefix("action.") }.map(\.title) == ["假开始", "假二", "假三"])
        #expect(rows(app, "假菜单").isEmpty && rows(app, "假活着").isEmpty)
    }
    @Test func 回车走唯一的开启入口_没答应就不开_开了由命令接手() async throws {
        let app = try launch(), model = SearchModel(center: app.center, sources: app.makeSearchSources())
        model.open(); model.type("假开始")
        #expect(model.pending?.title == tr("去开启") && Closed.asked.isEmpty && Closed.created == 0)
        agrees = false; try await #require(model.pending).perform(); model.settle()
        #expect(confirmed == 1 && !app.runtime.isOn("test.closed") && model.pending?.title == tr("去开启"))
        agrees = true; try await #require(model.pending).perform(); model.settle()
        #expect(confirmed == 2 && app.runtime.isOn("test.closed"))
        // 停在接手的那条命令上，不停在失效的行上。
        #expect(model.selection == .init(source: CommandSource.id, item: "closed.go") && model.unavailable == nil && !model.rows.contains { $0.id.source == "features" && $0.item.isDimmed })
        model.close(); try await app.runtime.disable(["test.closed"])
    }
    @Test func 关着的组件见不到查询词_也不为搜索建实例() throws {
        let app = try launch(), model = SearchModel(center: app.center, sources: app.makeSearchSources())
        model.open(); for text in ["假", "假开", "假开始", "私人的话"] { model.type(text) }
        #expect(Closed.asked.isEmpty && Closed.created == 0 && !app.center.searchSources.contains { $0.source.id == "closed" })
        #expect(app.ledger.entries().isEmpty)
        model.close()
    }
    /// 两种界面里都用中文词搜。
    @Test func 功能名与组件名_开着的去它的页_关着的去开启_排在动作后面() async throws {
        let app = try launch()
        // 名字里带「截图」、还没开的动作（如长截图）排在前面；同名的组件不再列一行。
        let found = rows(app, "截图"), title = app.center.catalog.plugins.first { $0.id == "capture" }?.title, shots = found.filter { $0.title == title }, shot = try #require(shots.first)
        #expect(shot.id == "plugin.capture" && shot.origin == tr("设置") && !shot.isDimmed && shot.level == 3 && shots.count == 1 && found.last?.id == shot.id)
        #expect(found.dropLast().allSatisfy { $0.isDimmed && $0.id.hasPrefix("action.") })
        try await #require(shot.actions.first).perform(); #expect(shell.calls == ["settings:capture"])
        let pin = try #require(rows(app, "贴图").first { $0.id == "component.capture.pin" })
        try await #require(pin.actions.first).perform(); #expect(shell.calls.last == "settings:capture" && app.pluginCenter.landing?.component == "capture.pin")
        let voice = try #require(rows(app, "假语音").first)
        #expect(voice.id == "plugin.test" && voice.isDimmed && voice.accessories == [.button(tr("去开启"))])
        try await #require(voice.actions.first).perform()
        #expect(app.runtime.isOn("test.closed") && confirmed == 1 && rows(app, "假语音").first?.isDimmed == false)
        try await app.runtime.disable(["test.closed"])
    }
    /// 译名各写各的，差一点、碰巧相同都可能：前者看编号，后者与功能那一行分不出，不再列。
    @Test func 是一回事的译名不同也不多一行_与功能碰巧同名的不列两行() throws {
        let titles: [ComponentID: String] = ["capture.shot": "Capture Screen", "capture.scroll": "Capture Scrolling", "capture.pin": "Capture"]
        let app = try launch { plugin in
            guard plugin.id == "capture" else { return }
            plugin.title = "Capture"
            for index in plugin.components.indices { if let title = titles[plugin.components[index].id] { plugin.components[index].title = title } }
        }
        #expect(rows(app, "capture").map(\.id) == ["action.capture.scroll.start", "action.capture.scroll.horizontal", "plugin.capture"])
    }
    /// 「语音输入」与「听写」英文都是 Dictation；中文是两个词，各有一行。恢复模式里每个组件都按开着的列。
    @Test func 听写开着_译成同一个词只列功能_中文搜听写仍有组件那一行() throws {
        let app = try launchAll(recovering: true)
        if Words.language == .en { #expect(rows(app, "dictation").map(\.id) == ["plugin.speech"]) } else {
            #expect(rows(app, "听写").map(\.id) == ["component.speech.dictation"] && rows(app, "语音输入").map(\.id) == ["plugin.speech"])
        }
    }
    /// 真实清单，两种语言各跑一次（见「中英互搜」）。
    @Test(arguments: [false, true]) func 用任何名称搜都没有分不出的两行(recovering: Bool) throws {
        let app = try launchAll(recovering: recovering), catalog = app.center.catalog
        for title in Set(catalog.plugins.map(\.title) + catalog.components.map(\.title) + catalog.components.flatMap(\.actions).map(\.title)) {
            let seen = rows(app, title).map { [$0.title, $0.origin] + $0.actions.map(\.title) }
            #expect(Set(seen).count == seen.count, "\(title)：\(seen)")
        }
    }
    /// 新加的组件与功能、动作同名而没写进名单，会多列一行；名单里的编号改了也在这里失败。
    @Test(.enabled(if: Words.language == .zhHans)) func 一回事的名单与中文名称对得上() {
        var features: Set<ComponentID> = [], components: [ComponentID: ActionID] = [:]
        for plugin in Composition.plugins {
            for part in plugin.components where !part.isShared {
                if part.title == plugin.title { features.insert(part.id) } else { components[part.id] = part.actions.first { $0.title == part.title && $0.entries.contains(.search) }?.id }
            }
        }
        #expect(FeatureSource.wholeFeature == features && FeatureSource.wholeComponent == components)
    }
    /// 首次打开窗的次序：勾选时问，点「开始」不再问第二遍；没问过的照问。
    @Test func 勾选时答应过的_开启时不再问() async throws {
        let app = try launch()
        agrees = false; #expect(await app.pluginCenter.agrees(to: "test.closed") == nil)
        agrees = true; let consent = try #require(await app.pluginCenter.agrees(to: "test.closed"))
        #expect(confirmed == 2 && !app.runtime.isOn("test.closed"))
        #expect(await app.pluginCenter.agrees(to: "capture.shot") == Consent() && confirmed == 2)      // 没有确认的直接答应
        app.finishFirstRun(.started([:], FirstRunChoice(components: ["test.closed": true], agreed: ["test.closed": consent])))
        #expect(await eventually { app.runtime.isOn("test.closed") } && confirmed == 2)
        try await app.runtime.disable(["test.closed"])
        app.finishFirstRun(.started([:], FirstRunChoice(components: ["test.closed": true])))
        #expect(await eventually { app.runtime.isOn("test.closed") } && confirmed == 3)
        try await app.runtime.disable(["test.closed"])
    }
    @Test func 公共部分的动作_开的是整个功能() async throws {
        let app = try launch()
        try await app.runtime.disable(plugin: "translate")
        let row = try #require(rows(app, "文字翻译").first)
        #expect(row.id == "action.translate.text")
        try await #require(row.actions.first).perform()
        #expect(app.runtime.isOn("translate.system") && app.runtime.isOn("translate.panel"))
    }
    @Test func 恢复模式不说去开启() throws {
        let app = try launch(recovering: true)
        #expect(rows(app, "假开始").isEmpty && rows(app, "假语音").map(\.isDimmed) == [false])
    }
    /// 规格点名的叫法，用正式清单查。
    @Test func 常见叫法都找得到() throws {
        let app = try launchAll()
        for (query, id) in [("钉图", "capture.pin.fromClipboard"), ("置顶", "capture.pin.fromClipboard"), ("图钉", "capture.pin.fromClipboard"), ("插件中心", "host.plugins"), ("管理插件", "host.plugins"), ("听写", "action.speech.dictation.start"), ("分屏", "action.windows.leftHalf")] {
            let found = app.makeSearchSources().flatMap { source in
                var items: [SearchResult] = []; _ = source.search(SearchRequest(session: UUID(), text: query), target: nil) { items = $0.items }; return items
            }
            #expect(found.contains { $0.id == id }, "\(query)：\(found.map(\.id))")
        }
    }
}
