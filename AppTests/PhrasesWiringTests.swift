import AppKit
import Contracts
import Foundation
import OSLog
@testable import PhrasesList
import PluginRuntime
@testable import Popdo
import Testing

/// 用正式的登记表走一遍「常用短语」的各处接线。不显示任何窗口；剪贴板是自己命名的一块，别的功能都关掉，不会去查用户的应用与文件。
@MainActor @Suite(.serialized) final class 常用短语装配 {
    private let id: ComponentID = "phrases.list", folder = temporaryFolder(), desk = FakeDesk()
    private let board = NSPasteboard(name: .init("PopdoTests-phrases-\(UUID().uuidString)"))
    /// 内容带换行与首尾空格，标题与正文都是别处不会出现的字。
    private let phrase = Phrase(title: "虚构短语标题甲", text: "  虚构市样例路 88 号\n3 栋 1201 \n")
    deinit { try? FileManager.default.removeItem(at: folder) }

    private var suite: String { folder.appending(path: "defaults").path }
    private func launch() throws -> Composition {
        let app = Composition(defaults: try #require(UserDefaults(suiteName: suite)), dataFolder: folder.appending(path: "Data"), focus: desk.focus, pasteboard: board)
        app.dialogs.present = { alert, _ in Issue.record("不该弹窗：\(alert.messageText)"); return .cancel }
        return app
    }
    /// 别的功能关掉：它们的搜索来源会去查这台电脑上的应用与文件。
    private func alone() async throws -> Composition {
        let app = try launch()
        try await app.runtime.disable(Set(app.center.catalog.components.filter { !$0.isShared && $0.id != id }.map(\.id)))
        return app
    }
    private func store(_ app: Composition) throws -> PhraseStore { PhraseStore(folder: try app.data.directory(for: id, kind: .content)) }
    private func panel(_ app: Composition) -> SearchModel {
        SearchModel(center: app.center, sources: app.makeSearchSources(), images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
    }
    private func found(_ model: SearchModel) -> [SearchModel.Row] { model.rows.filter { $0.id.source == "phrases" } }
    /// 打开面板打几个字，等各来源答完。
    private func search(_ text: String, _ app: Composition) async -> SearchModel {
        let model = panel(app)
        model.open(); model.type(text)
        #expect(await eventually { !model.isLoading })
        return model
    }
    /// 不用界面：清除与重置照宿主现成的那一份，询问一律答应。
    private func center(_ app: Composition) -> PluginCenterModel {
        let center = PluginCenterModel(runtime: app.runtime, center: app.center, ledger: app.ledger, vault: app.vault, data: app.data, permissions: NoPermissions(),
                                       hotkeys: app.hotkeys, hostItems: [], ask: { _ in .alertFirstButtonReturn })
        center.wiring = app.pluginCenter.wiring
        return center
    }

    @Test func 新装时是开的() throws {
        let app = try launch()
        #expect(app.runtime.isOn(id) && app.center.catalog.plugin(of: id) == "phrases")
        #expect(ActionCategory.of("phrases.list.new", in: app.center.catalog) == .find)
    }

    @Test func 只有剪贴板历史关着的旧开关记录_升级后是开的() throws {
        let history = ComponentManifest(id: "clipboard.history", title: "", enabledByDefault: false, actions: [])
        var book = SwitchBook()
        book.adopt(Catalog(host: HostComponent.manifest, plugins: [PluginManifest(id: "clipboard", title: "", components: [history])]))
        #expect(book.known == ["clipboard.history"] && book.enabled.isEmpty)
        try PreferenceVault(defaults: try #require(UserDefaults(suiteName: suite))).preferences("host.switches", version: 1).save(book)
        let app = try launch()
        #expect(app.runtime.isOn(id) && !app.runtime.isOn("clipboard.history"))
    }

    @Test func 刚打开面板没有实例_不读短语() async throws {
        let app = try await alone(), model = panel(app)
        model.open(); defer { model.close() }
        #expect(app.runtime.liveInstance(of: id) == nil && app.data.existingDirectory(for: id, kind: .content) == nil)
    }

    @Test func 从面板搜到_回车后剪贴板逐字相同_偏好与日志里没有内容() async throws {
        let started = Date(), app = try await alone()
        try await store(app).save(phrase)
        for query in ["短语标题", "样例路"] {
            let model = await search(query, app)
            #expect(found(model).map(\.item.title) == ["虚构短语标题甲"], "\(query)")
            model.close()
        }
        let model = await search("样例路", app)
        model.select(try #require(found(model).first).id)
        let enter = try #require(model.selected?.item.actions.first)
        #expect(enter.title == "复制" || enter.title == "Copy")
        model.close()   // 面板先收起、动作后做
        board.clearContents(); defer { board.releaseGlobally() }
        try await enter.perform()
        #expect(board.string(forType: .string).map { Array($0.utf8) } == Array(phrase.text.utf8))

        let secrets = ["虚构短语标题甲", "虚构市样例路"]
        let stored = try #require(UserDefaults.standard.persistentDomain(forName: suite))
        // 每一项偏好外面包着版本号，内容是再编码过的一段，要解开才看得到字。
        struct Envelope: Decodable { let payload: Data }
        let preferences = stored.map { key, value in
            guard let data = value as? Data else { return "\(key) \(value)" }
            let inner = (try? JSONDecoder().decode(Envelope.self, from: data))?.payload ?? data
            return "\(key) " + String(decoding: inner, as: UTF8.self)
        }.joined(separator: "\n")
        #expect(preferences.contains("phrases.list"))   // 读到的确实是这一份
        let log = try OSLogStore(scope: .currentProcessIdentifier)
        let lines = try log.getEntries(at: log.position(date: started)).map(\.composedMessage).joined(separator: "\n")
        for secret in secrets { #expect(!preferences.contains(secret) && !lines.contains(secret), "\(secret)") }
        try await app.runtime.disable([id])
    }

    @Test func 关掉就搜不到_再开还在() async throws {
        let app = try await alone()
        try await store(app).save(phrase)
        let model = await search("样例路", app)
        #expect(found(model).count == 1)
        model.close()
        try await app.runtime.disable([id])
        let closed = await search("样例路", app)
        #expect(found(closed).isEmpty && app.runtime.liveInstance(of: id) == nil)
        closed.close()
        try app.runtime.enable([id])
        let again = await search("样例路", app)
        #expect(found(again).map(\.item.title) == ["虚构短语标题甲"])
        again.close()
        try await app.runtime.disable([id])
    }

    @Test func 重置设置后短语还在() async throws {
        let app = try launch()
        try await store(app).save(phrase)
        await center(app).resetPreferences(id)
        let kept = try await store(app).all()
        #expect(kept.map(\.text) == [phrase.text] && app.runtime.isOn(id))
    }

    @Test func 清除后目录是空的_功能关着() async throws {
        let app = try launch()
        try await store(app).save(phrase)
        #expect(app.data.existingDirectory(for: id, kind: .content) != nil)
        await center(app).eraseData(id)
        let left = app.data.existingDirectory(for: id, kind: .content).flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) }
        #expect((left ?? []).isEmpty && !app.runtime.isOn(id))
    }
}
