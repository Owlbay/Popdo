import AppKit
import AppWords
import Contracts
import Hotkeys
import PluginRuntime
@testable import Popdo
import SwiftUI
import Testing

/// 应用偏好域里那一个值的替身，绝不碰真的。直接改 `stored` 即模拟在系统设置里改了。
@MainActor private final class LanguageDesk {
    var stored: [String]?, saves: [[String]?] = [], reopened = 0
    init(_ stored: [String]? = nil) { self.stored = stored }
    func center(_ declared: [String] = ["en", "zh-Hans", "Base"]) -> LanguageCenter {
        LanguageCenter(declared: declared, load: { self.stored }, save: { self.stored = $0; self.saves.append($0) }, reopen: { self.reopened += 1 })
    }
}

/// 有没保存内容的组件：退出时要问，存不存得成由用例定。
@MainActor private final class Drafting: Component {
    nonisolated static let manifest = ComponentManifest(id: "language.draft", title: "草稿", enabledByDefault: true, actions: [ActionDescriptor(id: "draft.show", title: "显示")])
    static var isSaved = true, saveError: ActionError?, shutdowns = 0
    private let source = ContentSource()
    init(context: ComponentContext) throws(ActionError) {}
    var unsaved: [UnsavedItem] {
        Self.isSaved ? [] : [UnsavedItem(id: source.current, title: "图", save: { () async throws(ActionError) in if let error = Self.saveError { throw error }; Self.isSaved = true })]
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) { Self.shutdowns += 1 }
}

/// 记下每一步与走到那一步时的样子。锁是真的文件锁，只是在临时目录里。
@MainActor private final class Round {
    let app: Composition, keys = DeskKeys(), folder: URL
    var log: [String] = [], opens = true, prepares = 0, quits = 0
    /// 给了就不真的收尾。
    var refusal: ActionError?
    private var lock: InstanceLock?
    private(set) var isLockFree = false, relaunch: Relaunch!

    init(_ folder: URL) throws {
        self.folder = folder
        app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, focus: FakeDesk().focus, registrar: keys,
                          registrations: [Registration(plugin: "language", components: [Drafting.self])],
                          plugins: [PluginManifest(id: "language", title: "草稿", symbol: "doc", components: [Drafting.manifest])])
        lock = InstanceLock(at: file)
        relaunch = Relaunch(.init(
            quit: { [unowned self] in quits += 1 },
            prepare: { [unowned self] in prepares += 1; if let refusal { return refusal }; return await app.prepareToQuit() },
            withdrawKeys: { [unowned self] in log.append("撤键"); return app.hotkeys.pauseAll() },
            yieldLock: { [unowned self] in log.append("让锁"); lock = nil },
            open: { [unowned self] in
                isLockFree = InstanceLock(at: file) != nil
                log.append("开新的，占着 \(keys.combos.count) 个键"); return opens
            },
            tellFailure: { [unowned self] in log.append("提示，占着 \(keys.combos.count) 个键") }))
    }
    private var file: URL { folder.appending(path: "instance.lock") }
    var isLocked: Bool { InstanceLock(at: file) == nil }
    /// 系统来问一次，走 `AppDelegate.applicationShouldTerminate` 的那两步。返回最后的答复；空是当场回绝。
    func terminate() async -> Bool? {
        guard relaunch.begin() else { return nil }
        let reason = await relaunch.finish()
        relaunch.quitReturned()
        return reason == nil
    }
}

@MainActor @Suite(.serialized) final class 语言选项 {
    private let folder = temporaryFolder()
    init() { Drafting.isSaved = true; Drafting.saveError = nil; Drafting.shutdowns = 0 }
    deinit { try? FileManager.default.removeItem(at: folder) }

    // MARK: 选了什么

    @Test(arguments: [
        (nil, nil), ([], nil), (["zh-Hans-JP"], .zhHans), (["zh-CN"], .zhHans), (["en-GB"], .en), (["en-GB", "zh-Hans"], .en),
        (["zh-Hant-TW"], nil), (["ja"], nil), (["zh-Hant-TW", "en-TW"], nil),   // 只看第一个
    ] as [([String]?, Language?)]) func 存的值对到哪个选项(stored: [String]?, option: Language?) {
        let center = LanguageDesk(stored).center()
        #expect(center.selection == option && !center.needsReopen)
    }
    @Test func 三种选择写进去的值_跟随系统是删掉() {
        let desk = LanguageDesk(), center = desk.center()
        #expect(center.languages == [.zhHans, .en] && desk.saves.isEmpty)
        for language in [Language.en, .zhHans, nil] { center.choose(language); #expect(center.selection == language) }
        #expect(desk.saves == [["en"], ["zh-Hans"], nil] && desk.stored == nil)
    }
    @Test func 与启动时的选项不同才要重新打开_选回去就不要() {
        let desk = LanguageDesk(["en-GB"]), center = desk.center()
        center.choose(.zhHans); #expect(center.needsReopen)
        center.choose(.en); #expect(!center.needsReopen)
        center.choose(nil); #expect(center.needsReopen)
        #expect(!desk.center().needsReopen)                                       // 重新打开以后
        // 从「跟随系统」换到看起来一样的「简体中文」也算：打开面板等可能不同。
        let other = LanguageDesk().center()
        other.choose(.zhHans); #expect(other.needsReopen)
    }
    @Test func 在系统设置里改了_回来就跟上() {
        let desk = LanguageDesk(), center = desk.center()
        desk.stored = ["en-US"]; center.read()
        #expect(center.selection == .en && center.needsReopen && desk.saves.isEmpty)
        desk.stored = nil; center.read(); #expect(center.selection == nil && !center.needsReopen)
    }

    // MARK: 通用页上的样子

    private func launch(_ language: LanguageCenter?) throws -> Composition {
        Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, focus: FakeDesk().focus, language: language,
                    registrations: [.hostAppearance], plugins: [])
    }
    /// 经正式的登记拿到这一页，接线也在内。
    private func page(_ app: Composition, height: CGFloat = 400) throws -> Offstage {
        let entry = try #require(app.registered[0].pages(app).first { $0.id == "general" })
        return Offstage(entry.content().background(.page), width: 636, height: height)
    }
    private func finds(_ query: String, _ app: Composition) -> [String] {
        let model = SidebarModel { app.registered[0].pages(app) }
        model.open(nil); model.query = query
        return model.rows.map(\.title)
    }
    @Test func 只有一种语言或没给时_没有这一行_也查不到() throws {
        for language in [LanguageDesk(["en"]).center(["zh-Hans"]), LanguageDesk().center(["zh-Hans", "Base"]), LanguageDesk().center([]), nil] {
            #expect(language?.canChoose != true)
            language?.choose(.en)                                                 // 即使要重新打开，也不露出来
            let app = try launch(language), texts = try page(app).words
            #expect(texts.contains("外观") && !texts.contains { $0.contains("语言") || $0.contains("Language") || $0.contains("重新打开") || $0 == "English" }, "\(texts)")
            #expect(finds("语言", app).isEmpty && finds("Language", app).isEmpty)
        }
    }
    /// 总开关没打开时正式的应用只声明简体中文，走的是「没有」；打开后走「有」。两头都另给一份写死的，现在就都走到。
    @Test(arguments: [Bundle.main.localizations, ["zh-Hans"], ["en", "zh-Hans"]]) func 这一行有没有_只看主程序包声明了几种(declared: [String]) throws {
        let hasBoth = declared.contains("zh-Hans") && declared.contains("en")
        let app = try launch(LanguageDesk().center(declared)), texts = try page(app).words
        #expect(texts.contains("外观") && texts.contains("语言 Language") == hasBoth, "\(declared)：\(texts)")
        #expect(finds("语言", app).contains("语言 Language") == hasBoth && finds("Language", app).contains("语言 Language") == hasBoth)
    }
    @Test func 选了别的就出现重新打开_选回去就收起_旁白念得出() async throws {
        let desk = LanguageDesk(), app = try launch(desk.center()), page = try page(app)
        #expect(page.texts.filter { $0 == "语言 Language" }.count >= 1 && !page.texts.contains("重新打开后生效"))
        func menu(_ view: NSView) -> NSPopUpButton? { view as? NSPopUpButton ?? view.subviews.lazy.compactMap(menu).first }
        let button = try #require(menu(page.view))
        #expect(button.itemArray.filter { !$0.isHidden }.map(\.title) == ["跟随系统", "简体中文", "English"])
        /// 旁白在这个菜单上念的：名字与选着的。
        func spoken() -> [String?] { page.elements.first { $0.role == NSAccessibility.Role.popUpButton.rawValue }.map { [$0.label, $0.value as? String] } ?? [] }
        #expect(spoken() == ["语言 Language", "跟随系统"] && button.canBecomeKeyView && button.acceptsFirstResponder)
        func pick(_ title: String) {
            button.select(button.itemArray.first { $0.title == title && !$0.isHidden })
            _ = button.target?.perform(button.action, with: button)
        }
        pick("English")
        #expect(desk.saves == [["en"]])
        #expect(await eventually { page.texts.contains("重新打开后生效") && spoken().last == "English" })
        #expect(desk.reopened == 0)                                               // 选了只记下来
        try #require(page.elements.first { $0.label == "重新打开" && $0.role == NSAccessibility.Role.button.rawValue }).press()
        #expect(desk.reopened == 1)
        pick("跟随系统")
        #expect(await eventually { !page.texts.contains("重新打开后生效") && spoken().last == "跟随系统" } && desk.stored == nil)
        // 从系统设置回来。
        desk.stored = ["zh-Hans-CN"]
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(await eventually { page.texts.contains("重新打开后生效") && spoken().last == "简体中文" })
    }
    @Test func 设置里两种叫法都查得到() throws {
        let app = try launch(LanguageDesk().center())
        for query in ["语言", "Language", "language", "yuyan"] { #expect(finds(query, app).last == "语言 Language", "\(query)：\(finds(query, app))") }
    }

    // MARK: 重新打开

    private func round() throws -> Round {
        let round = try Round(folder)
        _ = try round.app.runtime.activate("language.draft")
        try round.app.hotkeys.bind("host.search", to: HotkeyBinding(KeyCombo(38, [.control, .option])))
        #expect(round.keys.combos.count == 1 && round.isLocked)
        return round
    }
    @Test func 开成了_先撤键让锁再开_只收尾一次_可以退出() async throws {
        let round = try round()
        round.relaunch.request(); round.relaunch.request()                        // 连点两次
        #expect(round.quits == 1 && round.prepares == 0 && round.keys.combos.count == 1)
        #expect(await round.terminate() == true)
        #expect(round.log == ["撤键", "让锁", "开新的，占着 0 个键"] && round.isLockFree)
        #expect(round.prepares == 1 && Drafting.shutdowns == 1 && round.keys.combos.isEmpty)
        // 等着系统收走的那一刻再点、再退出，都不会再来一遍。
        round.relaunch.request()
        #expect(await round.terminate() == nil && round.quits == 1 && round.prepares == 1 && round.log.count == 3)
    }
    @Test func 没开成_提示一次_照样可以退出_不再收尾() async throws {
        let round = try round(); round.opens = false
        round.relaunch.request()
        #expect(await round.terminate() == true)
        #expect(round.log == ["撤键", "让锁", "开新的，占着 0 个键", "提示，占着 0 个键"])
        #expect(round.prepares == 1 && Drafting.shutdowns == 1 && round.keys.combos.isEmpty && !round.isLocked)   // 键和锁都不拿回来
    }
    @Test func 取消或没保存成_留在原处_以后的普通退出不会又开一份() async throws {
        let round = try round(); Drafting.isSaved = false
        var answer: UnsavedDecision?
        round.app.runtime.askUnsaved = { items in answer.map { answer in Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, answer) }) } }
        round.relaunch.request()
        #expect(await round.terminate() == false)                                 // 取消
        answer = .save; Drafting.saveError = .failed(.file, "磁盘满了")
        round.relaunch.request()
        #expect(await round.terminate() == false)                                 // 没保存成
        #expect(round.quits == 2 && round.log.isEmpty && round.isLocked && round.keys.combos.count == 1 && Drafting.shutdowns == 0)
        #expect(round.app.runtime.admission(of: "language.draft") == nil)         // 功能照常
        Drafting.saveError = nil
        #expect(await round.terminate() == true && round.log.isEmpty && round.isLocked && Drafting.shutdowns == 1)
    }
    @Test func 有功能正在关_同样不开() async throws {
        let round = try round(); round.refusal = .busy("language.draft", nil)
        round.relaunch.request()
        #expect(await round.terminate() == false && round.log.isEmpty && round.isLocked)
        round.refusal = nil
        #expect(await round.terminate() == true && round.log.isEmpty)
    }
    @Test func 已经在问退出时再点_不算() async throws {
        let round = try round(); Drafting.isSaved = false
        round.app.runtime.askUnsaved = { items in
            round.relaunch.request()                                              // 问着的时候点
            #expect(await round.terminate() == nil)                               // 再按一次退出也不另开一轮
            return Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, UnsavedDecision.discard) })
        }
        #expect(await round.terminate() == true && round.quits == 0 && round.log.isEmpty && round.prepares == 1)
    }
    /// 有提示窗贴着窗口时，系统不来问就作罢。
    @Test func 系统没来问就回来了_去掉记号_还能再点() async throws {
        let round = try round()
        round.relaunch.request(); round.relaunch.quitReturned()
        round.relaunch.request(); #expect(round.quits == 2)
        round.relaunch.quitReturned()
        #expect(await round.terminate() == true && round.log.isEmpty)
    }

    // MARK: 新的一份停在哪

    @Test func 带着参数停在通用页_不看别的_不带时与原来相同() throws {
        let app = try launch(LanguageDesk().center())
        #expect(app.pageAtLaunch(atLogin: false, reopened: true) == "general" && app.pageAtLaunch(atLogin: false, reopened: false) == nil)
        let broken = Composition(shell: RecordingShell(), recovering: true, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "other").path)), dataFolder: folder, focus: FakeDesk().focus,
                                 registrations: [.hostAppearance], plugins: [])
        #expect(broken.pageAtLaunch(atLogin: false, reopened: true) == "general")
        #expect(broken.pageAtLaunch(atLogin: false, reopened: false) == "features" && broken.pageAtLaunch(atLogin: true, reopened: false) == nil)
        let settings = broken.makeSettings(autosaveName: "")
        _ = settings.prepare(broken.pageAtLaunch(atLogin: false, reopened: true)); defer { settings.model.close(); broken.pluginCenter.stop(); broken.shortcuts.stop() }
        #expect(settings.model.current?.id == "general" && settings.window?.isVisible == false)
        #expect(!CommandLine.arguments.contains(Relaunch.argument) && Relaunch.argument.hasPrefix("--"))   // 不带横线的，系统会当成要打开的文件
    }
}

/// 真的打开那扇窗，只在用户离开时跑。
@MainActor @Suite(.serialized, .ownsScreen) struct 语言选项上屏 {
    @Test func 重新打开后_直接停在通用页_不开首次设置() throws {
        let app = Composition(), settings = app.makeSettings(autosaveName: "")
        defer { settings.window?.close(); app.firstRun.window?.close() }
        app.openAtLaunch(settings, reopened: true)
        #expect(settings.window?.isVisible == true && settings.model.current?.id == "general" && app.firstRun.window == nil)
    }
}
