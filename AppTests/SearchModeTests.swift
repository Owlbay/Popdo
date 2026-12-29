import AppKit
import CommandRouting
import Contracts
import Foundation
@testable import Popdo
import Testing

/// 默认配置下的面板：停在一个模式，Tab 切换（规格 search-modes 第 2 至 5、7 节）。用真的两个来源核对的几条在 `SearchPluginTests`。
@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct 搜索模式 {
    let commands = ManualSource("命令", categories: [.commands]), other = ManualSource("交入", order: 5)
    let apps = ManualSource("应用", order: 10, answersBlank: true, categories: [.apps])
    let files = ManualSource("文件", order: 20, understandsTokens: true, answersBlank: true, categories: [.apps, .folders, .files])

    func model(_ modes: SearchModes? = nil, _ more: [any SearchSource] = []) -> SearchModel {
        let model = SearchModel(center: CommandRouter.stub(), sources: [commands, apps, files, other] + more, modes: modes ?? SearchModes(preferences: ProviderBench.Store()), images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        model.open()
        return model
    }
    func panel(_ modes: SearchModes, _ sources: [any SearchSource]? = nil) -> SearchPanel {
        let panel = SearchPanel(center: CommandRouter.stub(), sources: sources ?? [commands, apps, files, other], modes: modes, images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field); panel.pause = .seconds(60)
        return panel
    }
    func row(_ id: String, _ category: SearchCategory? = nil, pinned: Double? = nil, file: String? = nil) -> SearchResult {
        var row = item(id); row.category = category; row.pinnedAt = pinned.map(Date.init(timeIntervalSince1970:)); row.quickLook = file.map { URL(filePath: $0) }
        return row
    }
    func ids(_ model: SearchModel) -> [String] { model.rows.map(\.id.item) }
    func headings(_ model: SearchModel) -> [String] { model.blocks.compactMap(\.heading) }
    func answer(_ source: ManualSource, _ rows: SearchResult...) { source.update.last!(.finished(rows)) }
    let filter = SearchToken(id: "1", source: "文件", title: "图片", symbol: "", value: "kind:image", isFilter: true)
    let place = SearchToken(id: "2", source: "文件", title: "合同", symbol: "folder", value: "at:/合同", trail: [])

    // MARK: 有哪些、什么次序（第 2、7 节）

    @Test func 没存过_停在应用_换到文件再换回来_词不变() {
        let model = model()
        #expect(model.modes == [.apps, .files] && model.mode == .apps && model.placeholder == "搜索应用" && model.showsModes)
        model.type("报价"); #expect(apps.requests.last?.category == .apps && apps.requests.last?.text == "报价" && commands.requests.isEmpty)   // 「命令」关着，哪里都不列
        let asked = files.requests.count
        answer(apps, row("报价助手", .apps)); answer(other); #expect(ids(model) == ["报价助手"] && headings(model).isEmpty && model.selection?.item == "报价助手" && model.summary == "应用 1 项")
        #expect(model.step(1) && model.mode == .files && model.query == "报价" && model.placeholder == "搜索文件")
        #expect(files.requests.count == asked + 1 && files.requests.last?.text == "报价" && files.requests.last?.category == nil && files.requests.last?.scope == [.folders, .files])
        #expect(model.step(1) && model.mode == .apps && model.query == "报价")
    }
    @Test func Tab与反着的Tab各绕一圈_照自己的次序_念名称() throws {
        let panel = panel(.of(["commands", "all", "folders", "files", "apps"])), model = panel.model; defer { panel.dismiss() }
        var said: [String] = [], beeps = 0; panel.say = { said.append($0) }; panel.beep = { beeps += 1 }
        func press(_ selector: Selector) { #expect(panel.control(panel.field, textView: panel.field.currentEditor() as! NSTextView, doCommandBy: selector)) }
        #expect(model.mode == .commands && panel.field.placeholderAttributedString?.string == "搜索命令")
        for _ in 0..<5 { press(#selector(NSResponder.insertTab(_:))) }
        #expect(said == ["全部", "文件夹", "文件", "应用", "命令"] && model.mode == .commands); said = []
        for _ in 0..<5 { press(#selector(NSResponder.insertBacktab(_:))) }
        #expect(said == ["应用", "文件", "文件夹", "全部", "命令"] && model.mode == .commands && beeps == 0)
        // 只有一个能用：响一声，不画。
        let single = self.panel(.of(["files"])); defer { single.dismiss() }
        single.beep = { beeps += 1 }; #expect(single.control(single.field, textView: single.field.currentEditor() as! NSTextView, doCommandBy: #selector(NSResponder.insertTab(_:))))
        #expect(beeps == 1 && single.model.mode == .files && !single.model.showsModes)
    }
    @Test func 文件夹没开时并进文件_不分组不收成四条_条数相加_开了就分出去() {
        var model = model(.of(["files", "apps"])); model.type("报价")
        let rows = (0..<6).map { row("夹\($0)", .folders) } + (0..<6).map { row("文\($0)", .files) }
        files.update.last!(SearchBatch(items: rows.reversed(), isFinal: true, counts: [.folders: SearchCount(value: 6, isExact: true), .files: SearchCount(value: 200, isExact: false)]))
        #expect(ids(model) == rows.reversed().map(\.id) && headings(model).isEmpty && model.rows.allSatisfy { $0.total == nil })
        answer(other); #expect(model.summary == "文件 至少 206 项" && model.rows.last?.kind == "文件夹")
        model.close()
        model = self.model(.of(["files", "folders"])); model.type("报价")
        #expect(files.requests.last?.scope == [.files] && files.requests.last?.category == nil)
        files.update.last!(.finished(rows)); #expect(ids(model) == (0..<6).map { "文\($0)" })
        #expect(model.step(1) && files.requests.last?.category == .folders && files.requests.last?.scope == nil)
        files.update.last!(.finished(rows)); #expect(ids(model) == (0..<6).map { "夹\($0)" })
    }
    @Test func 打开时读一次_开着时改了不变_下次打开才生效() {
        let modes = SearchModes(preferences: ProviderBench.Store()), model = model(modes)
        modes.change { $0.arrange([.commands]); $0.turn(.commands, on: true) }
        #expect(model.modes == [.apps, .files] && model.mode == .apps)
        model.close(); model.open(); #expect(model.modes == [.commands, .apps, .files] && model.mode == .commands)
    }
    @Test func 偏好里不认识的编号_照样读得出来_再存一次还在_最后一个关不掉() throws {
        let store = ProviderBench.Store()
        try store.save(SearchModeChoice(order: ["files", "notes", "apps"], on: ["notes", "apps"]))
        let modes = SearchModes(preferences: store); #expect(modes.choice.modes == [.files, .apps, .folders, .commands, .all] && modes.choice.listed == [.apps])
        modes.change { $0.turn(.apps, on: false) }; #expect(modes.choice.listed == [.apps])
        modes.change { $0.turn(.files, on: true); $0.arrange([.all, .apps, .files, .folders, .commands]) }
        let saved = SearchModes(preferences: store).choice
        #expect(saved.order == ["all", "notes", "apps", "files", "folders", "commands"] && saved.on?.contains("notes") == true && saved.listed == [.apps, .files])
        // 一个认识的都没有，当作没存过。
        try store.save(SearchModeChoice(order: ["notes"], on: ["notes"])); #expect(SearchModes(preferences: store).choice.listed == [.apps, .files])
    }

    // MARK: 首个模式（第 3 节）

    @Test func 固定的先画_不分种类都列_应用清单晚到也不抢选中_同一条只列一次() {
        let model = model()
        // 先照「全部」问固定的，答完才问自己那一类。
        #expect(apps.requests.map(\.isAll) == [true] && files.requests.map(\.isAll) == [true] && commands.requests.isEmpty && model.rows.isEmpty)
        answer(other, row("打开图片")); #expect(model.selection == nil)   // 排在最后的那几行不能先被选中
        answer(files, row("号1", .files, pinned: 2, file: "/工作/报价.txt")); #expect(files.requests.count == 1 && model.selection?.item == "号1" && headings(model).first == "固定")
        answer(apps, row("流水账", .apps, pinned: 1)); #expect(apps.requests.count == 2 && apps.requests[1].category == .apps && model.isLoading)
        #expect(ids(model) == ["流水账", "号1", "打开图片"] && model.selection?.item == "号1")
        answer(apps, row("备忘录", .apps), row("流水账", .apps, pinned: 1), row("语音备忘录", .apps))
        #expect(ids(model) == ["流水账", "号1", "备忘录", "语音备忘录", "打开图片"] && headings(model) == ["固定", "应用"] && model.selection?.item == "号1" && !model.isLoading)
        // 换到「文件」没有这些，只有它自己的；换回来又有。
        #expect(model.step(1) && files.requests.count == 2 && files.requests.last?.scope == [.folders, .files]); answer(files, row("/工作/报价.txt", .files, pinned: 2, file: "/工作/报价.txt"))
        #expect(ids(model) == ["/工作/报价.txt"] && headings(model).isEmpty)
        #expect(model.step(1) && files.requests.last?.isAll == true && apps.requests.last?.isAll == true)
    }
    @Test func 首个是文件时同一个来源先后问两次_行号不同也只列一次_先给的卡只有一张() {
        let model = model(.of(["files"])), card = SearchNotice(id: "setup", text: "选几个文件夹", button: .init(id: "开始", title: "开始", symbol: "") {}, category: .files, options: [SearchControl(id: "a", title: "桌面", isOn: true) {}])
        files.update.last!(SearchBatch(items: [], isFinal: false)); #expect(files.requests.count == 1)   // 没答完不问第二次，问了就丢了卡
        files.update.last!(SearchBatch(items: [row("号1", .folders, pinned: 1, file: "/工作")], isFinal: true, notices: [card])); #expect(files.requests.count == 2 && files.requests.last?.scope == [.folders, .files])
        files.update.last!(SearchBatch(items: [row("/工作", .folders, pinned: 1, file: "/工作"), row("/别的", .folders, file: "/别的")], isFinal: true, notices: [card])); answer(other); answer(apps)
        #expect(ids(model) == ["号1", "/别的"] && headings(model) == ["固定", "文件"] && model.strips.count == 1 && model.blocks.first?.isLead == true && model.selection?.item == "号1")
        // 取消固定：两次都重问，行还在，还选着它。
        model.settle(); #expect(files.requests.count == 3 && files.requests.last?.isAll == true)
        answer(files); #expect(files.requests.count == 4 && model.selection?.item == "/工作" && model.selected?.unavailable == nil)
        answer(files, row("/工作", .folders, file: "/工作"), row("/别的", .folders, file: "/别的")); #expect(ids(model) == ["/工作", "/别的"] && headings(model).isEmpty && model.selection?.item == "/工作")
    }
    @Test func 算式_网址_交入只在首个模式() throws {
        let folder = temporaryFolder(), board = NSPasteboard.withUniqueName(); defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let web = Composition(defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, registrations: [], plugins: []).webSearch
        let model = model(nil, [MathSource { board }, WebSource(web)])
        func titles() -> [String] { model.rows.map(\.item.title) }
        for (text, title) in [("1280*0.85", "1,088"), ("example.com", "打开 example.com")] {
            model.type(text); answer(apps); answer(other, row("交")); #expect(titles() == [title, "标题交"] && model.selected?.item.title == title)
            #expect(model.step(1)); answer(files); #expect(titles().isEmpty && model.isEmptyResult); #expect(model.step(1))
        }
        // 什么也没找到：首个模式给「搜网页」，别的不给。
        func buttons() -> [String] { model.stops.compactMap { model.button(at: $0)?.title } }
        model.type("防水涂料"); answer(apps); answer(other); #expect(buttons() == ["清除输入", "搜网页"])
        #expect(model.step(1)); answer(files); #expect(buttons() == ["清除输入"])
    }
    @Test func 首个是全部时与以前一样_只问一次_空着时列命令() {
        let model = model(.of(["all", "files"])); #expect(model.mode == .all && model.placeholder == "搜索" && files.requests.count == 1 && apps.requests.count == 1)
        answer(commands, row("命")); answer(files); answer(apps, row("流水账", .apps, pinned: 1)); answer(other)
        #expect(ids(model) == ["流水账", "命"] && headings(model) == ["固定", "命令"] && files.requests.count == 1 && apps.requests.count == 1)
        // 不是首个时，空着只有命令：不问固定的，也不给交入的几行。
        model.close(); let second = self.model(.of(["apps", "all"])), asked = (files.requests.count, other.requests.count); #expect(second.step(1) && second.mode == .all)
        answer(commands, row("命")); #expect(ids(second) == ["命"] && files.requests.count == asked.0 && other.requests.count == asked.1)
    }

    // MARK: 进出文件夹、改写（第 5 节）

    @Test func 进出文件夹_里面不按模式筛_Tab不离开_Esc回到原来的模式_词_选中的行() {
        let panel = panel(SearchModes(preferences: ProviderBench.Store())), model = panel.model; defer { panel.dismiss() }
        var beeps = 0; panel.beep = { beeps += 1 }; panel.say = { _ in }
        func press(_ selector: Selector) { #expect(panel.control(panel.field, textView: panel.field.currentEditor() as! NSTextView, doCommandBy: selector)) }
        (panel.field.currentEditor() as! NSTextView).insertText("合同", replacementRange: NSRange(location: NSNotFound, length: 0)); press(#selector(NSResponder.insertTab(_:))); #expect(model.mode == .files)
        var folder = row("夹", .folders); folder.enter = place; let listing = [row("文", .files), folder]
        files.update.last!(.finished(listing)); model.move(1); #expect(model.enter() && files.requests.last?.isAll == true && !model.showsModes && model.placeholder.isEmpty)
        files.update.last!(.finished([row("里应", .apps), row("里夹", .folders), row("里文", .files)])); #expect(Set(ids(model)) == ["里应", "里夹", "里文"])
        press(#selector(NSResponder.insertTab(_:))); press(#selector(NSResponder.insertBacktab(_:))); #expect(beeps == 2 && model.place != nil)
        press(#selector(NSResponder.cancelOperation(_:))); #expect(model.place == nil && model.mode == .files && model.query == "合同" && files.requests.last?.scope == [.folders, .files])
        files.update.last!(.finished(listing)); #expect(model.selection?.item == "夹")
        // 从外面交来一个文件夹：同样进去，退回来还是原来的。
        model.rewrite("", [place]); #expect(model.place != nil && model.leave() && model.mode == .files)
    }
    @Test func 标签让模式答不了时换到列文件的_一个也没开就用全部_去掉标签又回来() {
        var model = model(.of(["apps", "folders", "files"])); model.type("报价"); model.rewrite("报价", [filter])
        #expect(model.mode == .folders && model.modes == [.folders, .files] && files.requests.last?.category == .folders); model.close()   // 排在最前的
        model = self.model(.of(["apps", "commands"])); model.type("报价"); model.rewrite("报价", [filter]); #expect(model.mode == .all && files.requests.last?.isAll == true)
        model.remove(filter); #expect(model.mode == .apps && model.modes == [.apps, .commands]); model.close()
        // 答得了的不换。
        model = self.model(); #expect(model.step(1)); model.rewrite("报价", [filter]); #expect(model.mode == .files && !model.leave())
    }
    @Test func 换个目录_没有位置的换到列文件的模式_文件夹分出去了也列得出要选的_Esc回原处() {
        let model = model(.of(["apps", "files", "folders"])), pick = SearchToken(id: "p", source: "文件", title: "选目录", symbol: "folder", value: "pick:")
        model.type("报价"); model.rewrite("", [pick]); #expect(model.mode == .files && files.requests.last?.scope == [.folders, .files])
        files.update.last!(.finished([row("工作", .folders)])); #expect(ids(model) == ["工作"])
        #expect(model.leave() && model.mode == .apps && model.query == "报价" && model.tokens.isEmpty)
    }
    /// 来源只答一行，它归哪一类都要列得出来（规格 context-menu 第 5 节）。
    @Test(arguments: [["apps", "files"], ["files", "apps"], ["folders", "apps"], ["apps", "commands"], ["all"], ["folders", "files"]]) func 只看交来的一个文件_哪些模式开着都列得出(_ on: [String]) {
        let one = SearchToken(id: "o", source: "文件", title: "登录报错.png", symbol: "doc", value: "only:/登录报错.png")
        for category in [SearchCategory.files, .apps, .folders] {
            let model = model(.of(on)), home = model.mode; model.type("报价"); model.look(at: one, isNew: false)
            #expect(model.mode == ([SearchMode.files, .folders].filter { on.contains($0.rawValue) }.min { on.firstIndex(of: $0.rawValue)! < on.firstIndex(of: $1.rawValue)! } ?? .all) && !model.showsModes && !model.step(1))
            #expect(files.requests.last?.tokens == [one] && files.requests.last?.isAll == true && commands.requests.allSatisfy(\.tokens.isEmpty))
            files.update.last!(.finished([row("它", category)])); #expect(ids(model) == ["它"] && headings(model).isEmpty && model.isActionsOpen && model.summary == "标题它")
            model.closeActions(); #expect(model.leave() && model.mode == home && model.query == "报价" && model.tokens.isEmpty && !model.leave()); model.close()
        }
    }
    @Test func 全部文件_开着对应的模式就换过去_没开就临时只看这一类_Esc回来还选着它() {
        func fill() {
            answer(commands, row("命")); answer(apps); answer(other)
            files.update.last!(SearchBatch(items: (0..<9).map { row("文\($0)", .files) }, isFinal: true, counts: [.files: SearchCount(value: 200, isExact: false)]))
        }
        func enter(_ panel: SearchPanel) {
            panel.model.type("报价"); fill(); panel.model.select(.init(source: "", item: "all.files")); #expect(panel.model.opening == .files)
            #expect(panel.control(panel.field, textView: panel.field.currentEditor() as! NSTextView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        }
        var said: [String] = []
        let paired = panel(.of(["all", "files"])); paired.say = { said.append($0) }; enter(paired)
        #expect(paired.model.mode == .files && paired.model.zoom == nil && said == ["文件"] && files.requests.last?.scope == [.folders, .files] && !paired.model.leave()); paired.dismiss()

        let alone = panel(.of(["all", "apps"])), model = alone.model; alone.say = { said.append($0) }; enter(alone); defer { alone.dismiss() }
        #expect(model.mode == .all && model.zoom?.category == .files && said == ["文件", "文件"] && files.requests.last?.category == .files && model.query == "报价")
        files.update.last!(.finished((0..<9).map { row("文\($0)", .files) })); #expect(ids(model).count == 9 && headings(model).isEmpty)
        #expect(model.leave() && model.zoom == nil && model.mode == .all && files.requests.last?.isAll == true); fill()
        #expect(model.selection?.item == "all.files" && !model.leave())
        // 临时看着时按 Tab：从「全部」往下换。
        #expect(model.pending == nil); model.open(.files); #expect(model.step(1) && model.mode == .apps && model.zoom == nil)
    }

    // MARK: 设置里的那一组（第 6 节）

    /// 从偏好里重新读一遍，看到的才是存下的。
    private func saved(_ preferences: ProviderBench.Store) throws -> SearchModeChoice { try #require(try preferences.load(SearchModeChoice.self) { _, _ in throw ActionError.stale }) }
    private func page(_ modes: SearchModes, off: Set<ComponentID> = []) -> Offstage {
        Offstage(SearchModesSection(modes: modes) { !off.contains($0) }, width: 588)
    }

    @Test func 设置里开关与排序_马上存下() async throws {
        let preferences = ProviderBench.Store(), modes = SearchModes(preferences: preferences), shown = page(modes)
        #expect(Set(["搜索模式", "应用", "文件", "文件夹", "命令", "全部", "含文件夹", "打开时先看它", "拖动排序"]).isSubset(of: shown.texts) && !shown.texts.contains("未开启"))
        shown.labeled("开启文件夹")?.press()
        #expect(await eventually { !shown.texts.contains("含文件夹") })
        #expect(try saved(preferences).enabled == [.apps, .files, .folders])
        // 把「命令」挪到最前：旁白的「上移」与拖动、⌥↑ 走同一处。
        for _ in 0..<3 {
            let row = try #require(shown.elements.first { $0.label == "命令" && $0.actions.contains { $0.name == "上移" } })
            let up = try #require(row.actions.first { $0.name == "上移" })
            _ = up.handler?()
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(try saved(preferences).modes == [.commands, .apps, .files, .folders, .all])
        shown.labeled("开启命令")?.press()
        #expect(await eventually { (try? saved(preferences).listed.first) == .commands })
        #expect(model(SearchModes(preferences: preferences)).mode == .commands)   // 下次打开停在它
    }
    @Test func 只剩一个开着时它的开关不能关() async throws {
        let preferences = ProviderBench.Store(), modes = SearchModes(preferences: preferences), shown = page(modes)
        #expect(try #require(shown.labeled("开启应用")).isEnabled)
        shown.labeled("开启文件")?.press()
        #expect(await eventually { shown.labeled("开启应用")?.isEnabled == false })
        #expect(try #require(shown.labeled("开启文件")).isEnabled)
        modes.change { $0.turn(.apps, on: false) }
        #expect(try saved(preferences).listed == [.apps])
    }
}
