import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import LiveCapture
@testable import Popdo
import ScrollEvents
import Selection
import Synchronization
import Testing
import WindowsLayout

/// 剪贴板历史的替身：看计数、看类型、读内容都算碰了剪贴板。
private final class CountedFeed: PasteboardFeed {
    private let count = Mutex(0)
    var touches: Int { count.withLock { $0 } }
    private func touch() { count.withLock { $0 += 1 } }
    var changeCount: Int { touch(); return 1 }
    let access = PasteboardAccess.allowed
    func snapshot(expecting count: Int, admit: @escaping @Sendable (PasteboardHeader) -> Bool) async -> PasteboardRead { touch(); return .rejected }
    func types(expecting count: Int) async -> Set<String>? { touch(); return nil }
    func write(_ items: [PasteboardWrite]) async -> Int? { nil }
    func openPrivacySettings() {}
}
/// 用户的剪贴板、静态与实时采集的入口。只数用了几次，用了就按取消算。
@MainActor private final class Doors: Clipboard, SelectionService, LiveCaptureService {
    private(set) var reads = 0, captures = 0
    var countdown = LiveCountdown.off
    func write(_ content: Content) async throws(ActionError) {}
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { reads += 1; throw .cancelled }
    func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession { captures += 1; throw .cancelled }
    func prepare(_ plan: LivePlan, for call: Invocation) async throws(ActionError) -> any LivePreparation { captures += 1; throw .cancelled }
}
/// 开启前的确认一律答应。
@MainActor private final class Agreeing: Prompts {
    func ask(_ question: Question) async -> Answer { Answer(button: question.buttons.last { $0.role != .cancel }?.id ?? "", choice: question.choice?.selected) }
}

/// 登记表与检查清单对得上（T07）。清单里没有的组件不会被测到，没有人提供的依赖要到用户点了才发现。
@MainActor @Suite(.serialized) final class 交付清单 {
    /// 组件、插件、默认开关、拥有清单的目标，与 `scripts/stage-reports/combos.json` 相同，由包测试 ReleaseMatrix 核对。
    /// 抄一份而不读那个文件：测试跑在应用进程里，读仓库里的文件会让系统弹出「访问桌面文件夹」的授权。
    private static let listed = [
        "search.apps search on SearchApps",
        "search.files search on SearchFiles",
        "capture.shot capture on CaptureShot",
        "capture.editor capture on CaptureEditor",
        "capture.pin capture on CapturePin",
        "capture.shelf capture off CaptureShelf",
        "capture.scroll capture off CaptureScroll",
        "phrases.list phrases on PhrasesList",
        "clipboard.history clipboard off ClipboardHistory",
        "ocr.text ocr on OCRVision",
        "translate.system translate on TranslateSystem",
        "translate.model translate off TranslateModel",
        "translate.api translate off TranslateAPI",
        "speech.dictation speech off SpeechDictation",
        "record.video record off RecordVideo",
        "record.gif record off RecordGIF",
        "windows.layout windows off WindowsLayout",
        "mouse.scroll mouse off MouseScroll",
        "shortcuts.map shortcuts on ShortcutsMap",
    ]
    /// 没有开关、随插件在的公共部分。
    private static let shared: Set<ComponentID> = ["translate.panel", "record.controls"]
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func make() throws -> Composition {
        Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)), dataFolder: folder,
                    permissions: NoPermissions(), focus: FakeDesk().focus)
    }
    private let feed = CountedFeed(), doors = Doors(), prompts = Agreeing()
    /// 用同一份偏好再装配一次，即重新打开应用。看得见的外界换成会数数的；网络替身自己就不许发。
    private func launch(_ name: String) throws -> Composition {
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: name).path)), dataFolder: folder.appending(path: "Data-\(name)"),
                              permissions: NoPermissions(), focus: FakeDesk().focus)
        var history = HistoryEnvironment.system(app.pasteboard); history.feed = feed
        app.capabilities.register(.historyEnvironment) { [history] _ in history }
        app.capabilities.register(.clipboard) { [doors] _ in doors }
        app.capabilities.register(.selection) { [doors] _ in doors }
        app.capabilities.register(.liveCapture) { [doors] _ in doors }
        app.capabilities.register(.scrollEvents) { _ in NoScroll() }      // 正式的会在系统里装上能改写滚轮的拦截器
        app.capabilities.register(.prompts) { [prompts] _ in prompts }
        app.dialogs.present = { alert, _ in Issue.record("不该弹窗：\(alert.messageText)"); return .cancel }
        app.useSystemKeys()
        return app
    }
    /// 等启动时起的活自己做完。不能用 `settle`：它先取消，还没轮到的一行都不会做，下面数出来的零就不算数。
    private func finishedLaunching(_ app: Composition) async -> Bool {
        let isDone = await eventually { app.maintenance.isIdle }
        for _ in 0..<20 { await Task.yield() }      // 不归维护管的，也让它轮到
        return isDone
    }
    /// 打开关着的历史库办一件事。按几乎无限长的保存时间看，到期没删的也数得出来。
    private func inHistory<T: Sendable>(_ app: Composition, _ work: (HistoryStore, Quota.Limits) async throws -> T) async throws -> T {
        let database = try #require(app.data.existingDirectory(for: "clipboard.history", kind: .content))
        await Turn.take(database); defer { Turn.pass(database) }
        let store = HistoryStore(folder: database)
        try await store.open()
        let result = try await work(store, Quota.Limits(keep: 1e9, count: 1000, bytes: 1 << 40))
        await store.close()
        return result
    }
    private var touched: Int { feed.touches + doors.reads + doors.captures }

    @Test func 每个组件的编号_归属_默认开关与目标都和清单一致() {
        for registration in Composition.registrations {
            for type in registration.components where !Self.shared.contains(type.manifest.id) {
                let manifest = type.manifest, module = String(reflecting: type).split(separator: ".")[0]
                let entry = "\(manifest.id) \(registration.plugin?.rawValue ?? "") \(manifest.enabledByDefault ? "on" : "off") \(module)"
                #expect(Self.listed.contains(entry), "\(entry) 与清单不符")
            }
        }
    }
    @Test func 没有冲突_每个动作要的能力都有人提供() throws {
        let app = try make(), catalog = app.center.catalog, provided = catalog.components.reduce(into: Set()) { $0.formUnion($1.provides) }
        // 只有公共部分的功能不列出，别的一个都不能少。
        let missing = Composition.registrations.flatMap(\.components).map { $0.manifest.id }.filter { catalog.component($0) == nil }
        #expect(catalog.conflicts.isEmpty && missing.allSatisfy(Self.shared.contains), "\(missing)")
        for action in catalog.actions { for need in action.requires { #expect(provided.contains(need) || app.capabilities.contains(need), "\(action.id) 需要 \(need)") } }
    }
    /// LIT-05：只开一项时其余没有执行实例；开着不等于在运行，没用过的那一项自己也没有。
    @Test func 逐项只开一个_全都没有实例_账上为零() async throws {
        let app = try make(), all = app.center.catalog.components.map(\.id).filter { !Self.shared.contains($0) }
        for id in all {
            try await app.runtime.disable(Set(all))
            try app.runtime.enable([id])
            #expect(app.runtime.switches.enabled == [id])
            #expect(all.allSatisfy { app.runtime.liveInstance(of: $0) == nil } && app.ledger.entries().isEmpty, "\(id)")
        }
    }
    /// A01、A19：走设置页那条开关的路。每次开了都真的建出实例再关，关一次就查一次账。
    @Test func 每个开关来回十次_重新打开后不变_全关时什么都不碰() async throws {
        let app = try launch("常用"), catalog = app.center.catalog, all = catalog.components.map(\.id).filter { !Self.shared.contains($0) }, center = app.pluginCenter
        app.launch()
        for id in all where app.runtime.isOn(id) { await center.setComponent(id, on: false) }
        for id in all {
            for _ in 0..<10 {
                await center.setComponent(id, on: true); _ = try app.runtime.activate(id)
                #expect(app.runtime.switches.enabled == [id])
                if id == "clipboard.history" { #expect(await eventually { !app.ledger.entries(of: id).isEmpty }) }      // 只有它一开就一直占着东西，等真的开始记录再关
                await center.setComponent(id, on: false)
                #expect(app.runtime.switches.enabled.isEmpty && app.ledger.entries().isEmpty, "\(id)：\(app.ledger.entries().map(\.label))")
            }
        }
        #expect(touched > 0)      // 开着的历史会看剪贴板，说明下面的零不是没接上

        // 全关后重新打开，启动走完。先留一条早就到期的历史：它被清掉，说明关着时的维护真的做过。
        _ = try await inHistory(app) { try await $0.ingest(.text("早就到期的", rich: [:]), $1, now: .now - 400 * 86400, generation: 0) }
        #expect(try await inHistory(app) { try await $0.summary($1, now: .now).count } == 1)
        let closed = try launch("常用"), before = touched
        #expect(closed.runtime.switches.enabled.isEmpty)
        closed.launch()
        #expect(await finishedLaunching(closed))
        #expect(try await inHistory(closed) { try await $0.summary($1, now: .now).count } == 0)
        #expect(touched == before && all.allSatisfy { closed.runtime.liveInstance(of: $0) == nil } && closed.ledger.entries().isEmpty)

        // 总开关。第一次打开、默认又都关着的先问要哪几项，全勾上；以后照上次的选择开。
        for plugin in catalog.plugins {
            let ids = Set(plugin.components.map(\.id)).subtracting(Self.shared)
            await closed.pluginCenter.setPlugin(plugin.id, on: true)
            if !ids.isSubset(of: closed.runtime.switches.enabled) { await closed.pluginCenter.open(ids) }
            for _ in 0..<10 {
                await closed.pluginCenter.setPlugin(plugin.id, on: false)
                #expect(ids.isDisjoint(with: closed.runtime.switches.enabled) && !closed.ledger.entries().flatMap(\.holders).contains { ids.contains($0.component) }, "\(plugin.id)")
                await closed.pluginCenter.setPlugin(plugin.id, on: true)
                #expect(ids.isSubset(of: closed.runtime.switches.enabled), "\(plugin.id)")
            }
        }
        // 全开着再重新打开：一个不少，每个动作在菜单与搜索里各只有一处。
        let open = try launch("常用")
        #expect(open.runtime.switches.enabled == Set(all))
        let menu = NSMenu(), commands = CommandSource(center: open.center, shortcut: open.shortcut)
        MenuContent(center: open.center, shortcut: open.shortcut, runtime: open.runtime).menuNeedsUpdate(menu)
        let listed = open.center.actions(for: .empty, from: .menu).map(\.id).filter { !["host.settings", "host.quit"].contains($0) }
        #expect(menu.tools?.entries.map(\.title).sorted() == listed.compactMap { catalog.action($0)?.title }.sorted())
        #expect(Set(menu.titles.filter { $0 != "-" }).count == menu.titles.filter { $0 != "-" }.count && Set(listed).count == listed.count)
        let found = commands.rows("").map(\.id)
        #expect(found.count == Set(found).count && Set(found) == Set(open.center.actions(for: .empty, from: .search).map(\.id.rawValue)) && found.count > listed.count)
        for plugin in catalog.plugins { await closed.pluginCenter.setPlugin(plugin.id, on: false) }
        #expect(closed.runtime.switches.enabled.isEmpty && closed.ledger.entries().isEmpty)
    }
    /// A19：第一次打开应用，什么都没选就关掉那扇窗。
    @Test func 首次打开直接关窗_不碰剪贴板_不采集_不联网() async throws {
        let app = try launch("新装")
        app.launch(); app.finishFirstRun(.closed)
        #expect(await finishedLaunching(app))
        #expect(app.runtime.isOn("capture.shot") && touched == 0 && app.ledger.entries().isEmpty && app.center.sessions.isEmpty)
        #expect(app.center.catalog.components.allSatisfy { app.runtime.liveInstance(of: $0.id) == nil })
    }
    /// A40：录制两项默认都关，第一次开整个功能先问；勾选窗用正式的那一扇，不上屏。
    @Test func 第一次打开录制先问要哪几项_勾一项只开那一项() async throws {
        let app = try launch("录制"), center = app.pluginCenter, before = app.runtime.switches.enabled
        center.start(); defer { center.stop() }
        await center.setPlugin("record", on: true)
        let row = try #require(center.choosing)
        #expect(row.id == "record" && app.runtime.switches.enabled == before)
        var chosen: Set<ComponentID>?
        let page = Offstage(ChooseComponentsView(plugin: row) { chosen = $0 }, width: 420, height: 260)
        #expect(row.components.map(\.title) == ["视频", "动图"])
        func box(_ title: String) -> Offstage.Element? { page.elements.first { $0.role == NSAccessibility.Role.checkBox.rawValue && $0.label?.hasPrefix(title) == true } }
        #expect(await eventually { box("视频") != nil && box("动图") != nil }, "\(page.elements.map { "\($0.role ?? "") \($0.label ?? "")" })")      // 列表晚一轮才摆出行
        #expect(page.labeled("打开")?.isEnabled == false)
        box("动图")?.press()
        #expect(await eventually { page.labeled("打开")?.isEnabled == true })
        page.labeled("打开")?.press()
        #expect(chosen == ["record.gif"])
        await center.open(try #require(chosen))
        #expect(app.runtime.switches.enabled == before.union(["record.gif"]) && center.choosing == nil)
        #expect(app.center.actions(for: .empty, from: .search).map(\.id).filter { $0.rawValue.hasPrefix("record.") }.allSatisfy { app.center.catalog.owner(of: $0) == "record.gif" })
    }
}
