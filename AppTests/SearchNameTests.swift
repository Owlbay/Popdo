import AppWords
import Contracts
import Foundation
@testable import Popdo
import Testing

/// 真实的清单，组件都打开。清单只算一次，同一个进程换不了语言，所以分两次跑：第二次在命令前面加 `TEST_RUNNER_POPDO_LANGUAGE=en`。
@MainActor @Suite(.serialized) final class 中英互搜 {
    private let folder = temporaryFolder(), app: Composition
    deinit { try? FileManager.default.removeItem(at: folder) }
    init() throws {
        app = Composition(defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"))
        try app.runtime.enable(Set(app.center.catalog.components.filter { !$0.isShared }.map(\.id)))
    }

    /// 搜索面板的取法。
    private var actions: [ActionDescriptor] { app.center.actions(for: .empty, from: .search) }
    private func rows(_ query: String) -> [SearchResult] { CommandSource(center: app.center, shortcut: { _ in nil }).rows(query) }
    /// 在设置侧栏里查：列出来的页，与页下面的行。
    private func pages(_ query: String) -> [String] { sidebar(query).compactMap { if case .page(let page) = $0.id { page } else { nil } } }
    private func sidebar(_ query: String) -> [SidebarRow] {
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        let model = SidebarModel { [app] in app.pluginCenter.entries(shortcuts: app.shortcuts) {} }
        model.query = query
        return model.rows
    }

    @Test(arguments: [("settings", "host.settings"), ("设置", "host.settings"), ("sz", "host.settings"), ("preferences", "host.settings"), ("偏好设置", "host.settings"),
                      ("quit", "host.quit"), ("退出", "host.quit"), ("dark mode", "host.appearance.dark"), ("夜间", "host.appearance.dark"),
                      ("clipboard", "clipboard.history.open"), ("剪贴板", "clipboard.history.open"), ("translate", "translate.text"), ("翻译", "translate.text")]) func 两种界面里两种语言都搜得到(_ query: String, _ id: String) {
        #expect(rows(query).contains { $0.id == id }, "\(rows(query).map(\.title))")
    }
    /// 名称里没有这个词的动作，按所在功能的名称也找得到，但排在名称对得上的后面。
    @Test(arguments: [("screenshot", "截图")]) func 功能名的另一种语言也算(_ english: String, _ chinese: String) throws {
        for query in [english, chinese] {
            let found = rows(query), own = try #require(app.center.catalog.plugins.first { $0.id == "capture" }).components.flatMap(\.actions).map(\.id.rawValue)
            let shown = Set(actions.map(\.id.rawValue))
            #expect(Set(found.map(\.id)).isSuperset(of: Set(own).intersection(shown)) && Set(found.map(\.id)).count == found.count, "\(found.map(\.title))")
            #expect(found.first?.id == "capture.shot.region" && found.map(\.level) == found.map(\.level).sorted())
        }
    }
    /// 「搜索」就在搜索面板里，面板不列它；快捷键页按同一份名称查。
    @Test(arguments: ["search", "搜索", "ss", "command palette", "命令面板"]) func 打开搜索的动作两种语言都对得上(_ query: String) {
        #expect(CommandSearch.rank(app.center.catalog.host.actions.filter { $0.scope == .global }, query: query).first?.id == "host.search")
    }
    /// 改过的旧叫法只留在中文别名里。
    @Test func 旧叫法按中文找得到_英文里没有() throws {
        #expect(rows("插件中心").contains { $0.id == "host.plugins" })
        let one = try #require(actions.first { $0.id == "host.plugins" })
        #expect(!(one.aliases + one.searchNames.title + one.searchNames.aliases).contains { $0.lowercased().contains("plugin") })
    }

    @Test(.enabled(if: Words.language == .zhHans), arguments: [
        ("screenshot", "capture.shot.region"), ("pin", "capture.pin.fromClipboard"), ("record", "record.video.start"), ("dictation", "speech.dictation.start"), ("OCR", "ocr.text.region"),
        ("record gif", "record.gif.start"), ("shortcuts", "shortcuts.map.show"), ("left half", "windows.leftHalf"), ("scrolling", "capture.scroll.start"), ("annotate image", "capture.editor.openFile"),
    ]) func 中文界面里英文的首条(_ query: String, _ id: String) { #expect(rows(query).first?.id == id, "\(rows(query).map(\.title))") }

    @Test(.enabled(if: Words.language == .zhHans)) func 中文界面里英文不显示也不念() throws {
        let row = try #require(rows("screenshot").first)
        #expect(row.title == "区域截图" && row.details.first { $0.label == "也叫" }?.value == "截图、截屏")
    }
    @Test(.enabled(if: Words.language == .zhHans)) func 中文界面里中文的结果与只认中文时一样() {
        for query in ["截图", "jt", "jietu", "录屏", "钉", "c", "zuo", "窗口"] {
            #expect(CommandSearch.rank(actions, query: query).map(\.id) == CommandSearch.rank(actions.map(Self.ownOnly), query: query).map(\.id), "\(query)")
        }
    }
    @Test(.enabled(if: Words.language == .zhHans)) func 中文界面里侧栏按英文找得到那一页() {
        let clipboard = pages("clipboard"), translate = pages("translate")
        #expect(clipboard.contains("clipboard") && translate == ["translate"], "\(clipboard) \(translate)")
        // 组件与动作的英文名也带过去了，别名命中时标的是动作自己那一行。
        #expect(pages("dictation") == ["speech"] && sidebar("snip").contains { $0.title == "区域截图" } && sidebar("zoology").isEmpty)
    }

    /// macOS 27 把两个中文名改了：新旧两个叫法、中英文，都要找得到「权限与数据」那一页。
    @Test(arguments: ["权限", "无障碍", "辅助功能", "隐私与安全", "隐私与安全性", "录屏", "录屏与系统录音", "麦克风", "语音识别", "accessibility", "screen recording", "privacy"]) func 权限的新旧名字都找得到权限页(_ query: String) {
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        let model = app.makeSettings(autosaveName: "").model
        model.query = query
        #expect(model.rows.contains { $0.id == .page("permissions") }, "\(model.rows.map(\.title))")
        model.query = "没有这个词"; #expect(model.rows.isEmpty)
    }

    @Test(arguments: [("快捷键", "hotkeys"), ("keyboard shortcuts", "hotkeys"), ("权限与数据", "permissions"), ("permissions", "permissions"),
                      ("服务", "services"), ("services", "services"),
                      ("microsoft", "services"), ("微软", "services"), ("azure", "services"), ("谷歌", "services"), ("google", "services"), ("deepl", "services"), ("正在运行", "running"), ("running", "running"),
                      ("关于", "about"), ("about", "about"), ("版本", "about"), ("version", "about"), ("更新", "about"), ("update", "about")]) func 固定的几页两种语言都找得到(_ query: String, _ id: String) {
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        let model = app.makeSettings(autosaveName: "").model
        model.query = query
        #expect(model.rows.contains { $0.id == .page(id) }, "\(model.rows.map(\.title))")
    }

    /// 名称已经配了两种语言的动作。别的几组还没搬，英文界面里仍是中文。
    private var moved: [ActionDescriptor] { actions.filter { !$0.title.unicodeScalars.contains(where: \.properties.isIdeographic) } }
    private static func ownOnly(_ action: ActionDescriptor) -> ActionDescriptor { var action = action; action.searchNames = SearchNames(); return action }
    private func found(_ query: String) -> Set<String> { Set(CommandSearch.rank(moved, query: query).map(\.id.rawValue)) }

    @Test(.enabled(if: Words.language == .en)) func 英文界面里中文与拼音都找得到() {
        let shots: Set = ["capture.shot.region", "capture.shot.window", "capture.shot.display", "capture.shot.region.after3", "capture.shot.region.after5", "capture.scroll.start", "capture.scroll.horizontal", "ocr.text.region", "translate.shot"]
        #expect(moved.first { $0.id == "capture.shot.region" }?.title == "Capture Area" && moved.count > 30)
        #expect(found("截图") == shots)
        // 拼音只从头算起：窗口截图、全屏截图、延时截图不算。「剪贴板 OCR」「剪贴板历史」的首字母也是 jt 开头。
        #expect(found("jt") == ["capture.shot.region", "ocr.text.region", "translate.shot", "ocr.text.clipboard", "clipboard.history.open"])
        #expect(found("jietu") == ["capture.shot.region", "ocr.text.region", "translate.shot"])
        #expect(CommandSearch.rank(moved, query: "截图").first?.id == "capture.shot.region" && CommandSearch.rank(moved, query: "图钉").first?.id == "capture.pin.fromClipboard")
    }
    @Test(.enabled(if: Words.language == .en)) func 英文界面里短的不多出来() {
        for query in ["an", "c", "s", "re"] {
            let own = CommandSearch.rank(moved.map(Self.ownOnly), query: query).map(\.id.rawValue)
            #expect(!own.isEmpty && found(query) == Set(own), "\(query)")
        }
    }
    @Test(.enabled(if: Words.language == .en)) func 英文界面里侧栏按中文找得到那一页() {
        #expect(pages("剪贴板").contains("clipboard") && pages("fanyi").contains("translate") && pages("听写") == ["speech"])
    }
}
