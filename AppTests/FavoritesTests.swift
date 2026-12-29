import AppKit
import CommandRouting
import Contracts
import Foundation
import PluginRuntime
@testable import Popdo
import SwiftUI
import Testing
import Words

/// 正在录：停止要一直在菜单里。
@MainActor private final class Rolling: Component {
    nonisolated static let manifest = ComponentManifest(id: "test.rolling", title: "假录屏", enabledByDefault: true, actions: [
        ActionDescriptor(id: "rolling.go", title: "假录屏", symbol: "record.circle", controls: [.finish]),
        ActionDescriptor(id: "rolling.stop", title: "停止假录屏", role: .control(.finish)),
        ActionDescriptor(id: "rolling.show", title: "显示藏起来的", role: .whileLive),
        ActionDescriptor(id: "rolling.new", formerIDs: ["rolling.old"], title: "改过编号的", symbol: "tag"),
    ])
    static var report: (@MainActor (SessionStatus) -> Void)?
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        Self.report = call.report; call.report(SessionStatus("00:01"))
        try? await Task.sleep(for: .seconds(60))
        throw .cancelled
    }
    func shutdown() async throws(ActionError) {}
}

/// 全部不显示窗口：菜单只造内容，搜索只取来源。
@MainActor @Suite(.serialized) final class 菜单栏常用项 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk(), defaults: UserDefaults
    init() throws { defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch() -> Composition {
        let app = Composition(shell: shell, defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus,
                    registrations: Composition.registrations + [Registration(plugin: "test", components: [Rolling.self])],
                    plugins: Composition.plugins + [PluginManifest(id: "test", title: "测试", components: [Rolling.manifest])])
        app.dialogs.present = { _, _ in .cancel }   // 接线走全，但绝不真的弹窗
        return app
    }
    private func saved(_ app: Composition) throws -> [ActionID]? {
        try app.vault.preferences("host.favorites", version: 1).load(Favorites.self) { _, _ in throw ActionError.stale }?.order
    }
    private func menu(_ app: Composition) -> NSMenu {
        let menu = NSMenu()
        MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime, favorites: app.favorites).menuNeedsUpdate(menu)
        return menu
    }
    private let search: ActionID = "host.search", shot: ActionID = "capture.shot.region", ocr: ActionID = "ocr.text.region", translate: ActionID = "translate.text", window: ActionID = "capture.shot.window"

    // MARK: 规则

    @Test func 没定制过跟着默认表_不可用的不列_也不写偏好() async throws {
        let app = launch(), store = app.favorites
        #expect(store.visible == [search, shot, ocr, translate] && store.isFull)
        try await app.runtime.disable(["ocr.text"])
        #expect(try store.visible == [search, shot, translate] && !store.isFull && saved(app) == nil)
        try app.runtime.enable(["ocr.text"]); #expect(store.visible == [search, shot, ocr, translate])
    }
    @Test func 关掉再开回到原位_满了就只在全部工具里() async throws {
        let app = launch(), store = app.favorites
        store.move(ocr, to: 1); #expect(try saved(app) == [search, ocr, shot, translate])   // 第一次改时才把默认表写进去
        try await app.runtime.disable(["ocr.text"])
        store.move(translate, to: 0); #expect(try saved(app) == [translate, ocr, search, shot] && store.visible == [translate, search, shot])   // 关着的那个占着原来的位置
        try app.runtime.enable(["ocr.text"]); #expect(store.visible == [translate, ocr, search, shot])
        try await app.runtime.disable(["ocr.text"])
        #expect(store.pin(window)); #expect(try saved(app) == [translate, search, shot, window])   // 有名额给此刻用得上的，挤掉关着的
        try app.runtime.enable(["ocr.text"])
        #expect(store.visible == [translate, search, shot, window] && menu(app).tools?.titles.contains("截图 OCR") == true && menu(app).titles.prefix(4) == ["文字翻译", "搜索", "区域截图", "窗口截图"])
    }
    @Test func 第五个不让加_先移走一个就能加() throws {
        let app = launch(), store = app.favorites
        #expect(try !store.pin(window) && saved(app) == nil && store.pin(shot))   // 已经在里面的不算加
        store.unpin(shot)
        #expect(store.pin(window) && store.visible == [search, ocr, translate, window] && !store.pin(shot))
    }
    @Test func 挤掉不可用的_靠后的先走() async throws {
        let app = launch(), store = app.favorites
        store.move(translate, to: 0)
        try await app.runtime.disable(["ocr.text", "capture.shot"])
        #expect(store.visible == [translate, search])
        #expect(store.pin("host.search") && store.pin("capture.pin.fromClipboard"))
        #expect(try saved(app) == [translate, search, shot, "capture.pin.fromClipboard"])   // OCR 排在截图后面，先走
    }
    @Test func 能固定的只有开始类动作_设置功能退出不占名额() {
        let app = launch(), store = app.favorites
        for id in ["host.settings", "host.plugins", "host.quit", "host.welcome", "rolling.stop", "rolling.show", "没有这个"] as [ActionID] { #expect(!store.canPin(id) && !store.pin(id), "\(id)") }
        // 候选照登记算：在菜单里点得到、又是开始类的都能固定。
        let expected = app.center.actions(for: .empty, target: nil, from: .menu).filter { $0.role == .start && $0.isListed && !["host.settings", "host.plugins", "host.quit"].contains($0.id) }.map(\.id)
        #expect(expected.count > 10 && expected.allSatisfy(store.canPin))
    }
    @Test func 旧编号换成现在的_目录里没有的留着不显示也不执行() throws {
        let app = launch()
        try app.vault.preferences("host.favorites", version: 1).save(Favorites(order: ["rolling.old", "gone.go", search]))
        let next = launch(), store = next.favorites
        #expect(store.visible == ["rolling.new", search] && menu(next).titles.prefix(3) == ["改过编号的", "搜索", "-"])
        store.move(search, to: 0)
        #expect(try saved(next) == [search, "gone.go", "rolling.new"])
    }
    @Test func 上一版存下的原样读得出来() throws {
        defaults.set(stored(#"{"order":["capture.shot.window","host.search","ocr.text.region","translate.text"]}"#), forKey: "preferences.host.favorites")
        let app = launch()
        #expect(app.favorites.visible == [window, search, ocr, translate] && menu(app).titles.prefix(4) == ["窗口截图", "搜索", "截图 OCR", "文字翻译"] && !app.vault.hasBackup("host.favorites"))
        defaults.set(stored("{}"), forKey: "preferences.host.favorites"); #expect(launch().favorites.visible == [search, shot, ocr, translate])   // 没定制过
    }
    @Test func 读不出来就按没定制过_改了才存_原数据另存着() throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.host.favorites")
        let app = launch()
        #expect(app.favorites.visible == [search, shot, ocr, translate])
        app.favorites.unpin(search)
        #expect(app.vault.hasBackup("host.favorites") && launch().favorites.visible == [shot, ocr, translate])
    }

    // MARK: 菜单

    @Test func 菜单首层照常用项_全取消也有全部工具设置退出() throws {
        let app = launch()
        #expect(menu(app).titles == ["搜索", "区域截图", "截图 OCR", "文字翻译", "-", "全部工具", "设置…", "退出"])
        app.favorites.visible.forEach(app.favorites.unpin)
        #expect(menu(app).titles == ["全部工具", "设置…", "退出"] && menu(app).tools?.titles.contains("区域截图") == true)
        #expect(app.favorites.visible.isEmpty)
    }
    @Test func 取消固定后停止仍在菜单里() async throws {
        let app = launch()
        app.favorites.visible.forEach(app.favorites.unpin)
        #expect(app.favorites.pin("rolling.go"))
        let task = try app.center.start(Invocation(action: "rolling.go", source: .menu))
        #expect(await eventually { menu(app).titles.contains("停止假录屏") })
        #expect(app.favorites.isPinned("rolling.go") && menu(app).titles == ["假录屏 00:01", "停止假录屏", "-", "全部工具", "设置…", "退出"])   // 活动行里有了，不再列一遍
        app.favorites.unpin("rolling.go")
        #expect(menu(app).titles.prefix(3) == ["假录屏 00:01", "停止假录屏", "-"] && menu(app).titles.suffix(3) == ["全部工具", "设置…", "退出"])
        app.center.sessions.first.map { app.center.cancel($0.id) }; _ = await task.value
        try await app.runtime.disable(["test.rolling"])
    }

    // MARK: 搜索

    private func source(_ app: Composition) throws -> CommandSource { try #require(app.makeSearchSources().first as? CommandSource) }

    @Test func 空词时常用项排最前_行尾有图钉_有词时只看匹配() throws {
        let app = launch(), source = try source(app)
        #expect(source.rows("").prefix(4).map(\.id) == ["capture.shot.region", "ocr.text.region", "translate.text", source.rows("")[3].id])   // 搜索自己不在搜索里
        #expect(source.rows("").filter { !$0.accessories.isEmpty }.map(\.title) == ["区域截图", "截图 OCR", "文字翻译"])
        app.favorites.unpin(search); app.favorites.pin(window); app.favorites.move(window, to: 0)
        #expect(source.rows("").first?.title == "窗口截图")
        #expect(source.rows("区域").first?.title == "区域截图")
    }
    @Test func 更多动作末尾固定与取消_满了去通用页说明() async throws {
        let app = launch(), source = try source(app)
        func act(_ id: ActionID) throws -> SearchResult.Action { try #require(source.rows("").first { $0.id == id.rawValue }?.actions.last) }
        #expect(try act(shot).title == "取消固定" && act(shot).symbol == "pin.slash" && act(shot).startsGroup && act(shot).staysOpen)
        #expect(source.rows("设置").first { $0.id == "host.settings" }?.actions.map(\.id) == ["run"])
        // 满着：照样能点，去通用页看原因，不是没反应。
        let full = try act(window)
        #expect(full.title == "固定" && full.symbol == "pin" && !full.staysOpen)
        try await full.perform()
        #expect(app.favorites.isOverLimit && shell.calls == ["settings:general"] && !app.favorites.isPinned(window))
        try await act(shot).perform(); #expect(!app.favorites.isPinned(shot) && !app.favorites.isOverLimit)
        #expect(try act(window).staysOpen)
        try await act(window).perform(); #expect(app.favorites.visible == [search, ocr, translate, window])
    }
    /// 命令进的是「常用」，英文不说 Pin：那是贴图，和把文件、应用固定在搜索里。
    @Test(.enabled(if: Words.language == .en)) func 命令的固定在英文里说成常用() async throws {
        let app = launch(), source = try source(app), store = app.favorites
        func row(_ id: ActionID) throws -> SearchResult { try #require(source.rows("").first { $0.id == id.rawValue }) }
        #expect(try row(shot).actions.last?.title == "Remove from Favorites" && row(shot).accessories == [.symbol("pin.fill", name: "In Favorites")])
        #expect(try row(window).actions.last?.title == "Add to Favorites" && row(window).accessories.isEmpty)
        store.start(); defer { store.stop() }
        let page = Offstage(FavoritesSection(store: store), width: 588), remove = try #require(page.labeled("Remove “Capture Area” from Favorites"))
        #expect(page.words.contains("Remove from Favorites") && !page.words.contains { $0.contains("Unpin") })
        remove.press(); #expect(store.visible == [search, ocr, translate])
    }
    @Test func 面板里固定后不收起_就地看得见() async throws {
        let app = launch(); app.favorites.unpin(search)
        let model = SearchModel(center: app.center, sources: app.makeSearchSources())
        model.open(); model.select(.init(source: CommandSource.id, item: window.rawValue)); model.toggleActions()
        try await #require(model.selected?.item.actions.last).perform()
        model.settle()
        #expect(!model.isActionsOpen && model.selection?.item == window.rawValue && model.selected?.item.accessories == [.symbol("pin.fill", name: "已固定")])
        #expect(model.rows.map(\.id.item).firstIndex(of: window.rawValue) == 3)
        model.close(); model.settle(); #expect(model.rows.isEmpty)   // 做完时面板已经收起，不再重查
    }

    @Test func 面板里执行固定_面板留着就地重查_满了收起去说明() async throws {
        let app = launch(); app.favorites.unpin(search)
        let panel = SearchPanel(center: app.center, sources: app.makeSearchSources(), images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }, ask: { _ in .cancel }), model = panel.model
        panel.layoutIfNeeded(); panel.begin(); defer { panel.dismiss() }                          // 开着，只差上屏
        func pin(_ id: ActionID) throws { model.select(.init(source: CommandSource.id, item: id.rawValue)); model.toggleActions(); panel.run(try #require(model.selected?.item.actions.last)) }
        try pin(window)
        #expect(await eventually { model.selected?.item.accessories.isEmpty == false } && !model.isActionsOpen && !model.rows.isEmpty && app.favorites.isPinned(window) && panel.isOpen)
        try pin("capture.shot.display")
        #expect(await eventually { shell.calls == ["settings:general"] } && app.favorites.isOverLimit && !panel.isOpen)
    }

    // MARK: 通用页

    @Test func 通用页_几行几个_添加的菜单按类别排_不可用的不列() async throws {
        let app = launch(), store = app.favorites
        store.start(); defer { store.stop() }
        #expect(store.shown.map(\.title) == ["搜索", "区域截图", "截图 OCR", "文字翻译"])
        try await app.runtime.disable(["ocr.text"])
        #expect(store.shown.count == 3 && store.candidates.allSatisfy { !$0.id.rawValue.hasPrefix("ocr.") })   // 跟着功能开关变
        let titles = store.candidates.map(\.title)
        #expect(titles.prefix(2) == ["新建短语…", "全部快捷键"] && titles.contains("窗口截图") && !titles.contains("管理功能…") && !titles.contains("搜索"))
        #expect(try #require(titles.firstIndex(of: "窗口截图")) < #require(titles.firstIndex(of: "从剪贴板钉住")))
        store.stop(); let old = store.shown.count
        try app.runtime.enable(["ocr.text"]); #expect(store.shown.count == old)                       // 页面不在就不跟
    }
    @Test func 拖过半行才换位_不出头尾() {
        func place(_ from: Int, _ moved: CGFloat) -> Int { RowDrag<ActionID>.place(from, moved: moved, of: 4) }
        #expect(place(2, -7) == 2 && place(2, -21) == 1 && place(1, 60) == 2 && place(0, -300) == 0 && place(3, 300) == 3)
    }
    @Test func 那一组的文字与按钮() async throws {
        let app = launch(), store = app.favorites
        store.start(); defer { store.stop() }
        let page = Offstage(FavoritesSection(store: store), width: 588)
        #expect(Set(["菜单栏常用项", "搜索", "拖动排序", "取消固定「搜索」", "取消固定「文字翻译」"]).isSubset(of: page.texts) && !page.texts.contains("添加常用项"))
        #expect(page.texts.contains("4 / 4"))
        page.labeled("取消固定「区域截图」")?.press()
        #expect(await eventually { page.texts.contains("添加常用项") } && store.visible == [search, ocr, translate])
        #expect(page.texts.contains("3 / 4"))
        store.pin(shot); store.isOverLimit = true
        #expect(await eventually { page.texts.contains("最多 4 个，先移走一个") })
        store.unpin(shot); #expect(await eventually { !page.texts.contains("最多 4 个，先移走一个") })
    }
}
