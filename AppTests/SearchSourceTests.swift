import AppKit
import CommandRouting
import Contracts
@testable import Popdo
import SearchCommon
import SwiftUI
import Testing

/// 空输入也问的来源替身。
@MainActor private final class BlankSource: SearchSource {
    let descriptor = SearchSourceDescriptor(id: "文件", title: "文件", order: 20, understandsTokens: true, categories: [.folders, .files], answersBlank: true)
    private(set) var requests: [SearchRequest] = [], update: [(SearchBatch) -> Void] = []
    func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? { requests.append(request); self.update.append(update); return nil }
}
/// 组件里的来源替身：结果由测试送。不在文件夹里时 `甲/` 提成目录标签，路径与筛选照规格 search-navigation 第 2、3 节。
private final class Finder: Component, SearchProviding {
    static var created = 0, ended: [UUID] = [], error: ActionError?
    static var requests: [SearchRequest] = [], update: [@MainActor (SearchBatch) -> Void] = [], tasks: [Task<Void, Never>] = []
    static func reset() { created = 0; ended = []; error = nil; requests = []; update = []; tasks = [] }
    nonisolated static let manifest = ComponentManifest(id: "test.finder", title: "文件", enabledByDefault: true, actions: [
        ActionDescriptor(id: "tile.right", title: "右半屏", usesTarget: true), ActionDescriptor(id: "tile.settings", title: "右键设置"),
    ], sources: [SearchSourceDescriptor(id: "files", title: "文件", order: 20, understandsTokens: true, categories: [.folders, .files])])
    init(context: ComponentContext) throws(ActionError) { Self.created += 1; if let error = Self.error { throw error } }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        Self.requests.append(request); Self.update.append(update)
        let task = Task { _ = try? await Task.sleep(for: .seconds(60)) }
        Self.tasks.append(task)
        return task
    }
    nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? {
        var parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 1, let rest = parts.popLast() else { return nil }
        return (parts.map { SearchToken(id: $0, source: source, title: $0, symbol: "folder", value: "dir:\($0)") }, rest)
    }
    nonisolated static func lift(_ source: String, _ text: String, at place: SearchToken?) -> (tokens: [SearchToken], rest: String)? {
        if text == "/", let place { return ([place], "") }
        if text.hasPrefix("/") && text.count > 1 || place != nil && text.contains("/"), let end = text.lastIndex(of: "/") {
            let base = text.hasPrefix("/") || place?.value == "/" ? "" : place!.value
            return ([Self.place(base + "/" + text[..<end].split(separator: "/").joined(separator: "/"))], String(text[text.index(after: end)...]))
        }
        if text.hasSuffix("ext:pdf ") { return ([SearchToken(id: UUID().uuidString, source: source, title: "PDF", symbol: "", value: "ext:pdf", isFilter: true)], String(text.dropLast(8))) }
        return lift(source, text)
    }
    /// 文件夹的位置标签。编号与真的一样，每次都换。
    nonisolated static func place(_ path: String) -> SearchToken {
        func token(_ parts: ArraySlice<Substring>) -> SearchToken {
            SearchToken(id: UUID().uuidString, source: "files", title: parts.last.map(String.init) ?? "磁盘", symbol: "folder", value: "/" + parts.joined(separator: "/"))
        }
        let parts = path.split(separator: "/")[...]
        var place = token(parts); place.trail = parts.isEmpty ? [] : parts.indices.map { token(parts[..<$0]) }
        return place
    }
    func searchEnded(_ session: UUID) { Self.ended.append(session) }
    func shutdown() async throws(ActionError) {}
}

/// 不归类、排在文件前面的组件来源，如短语。
private final class Leader: Component, SearchProviding {
    static var texts: [String] = [], created = 0
    nonisolated static let manifest = ComponentManifest(id: "test.leader", title: "语", enabledByDefault: true, actions: [], sources: [SearchSourceDescriptor(id: "leader", title: "语", order: 15, leadsFiles: true)])
    init(context: ComponentContext) throws(ActionError) { Self.created += 1 }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? { Self.texts.append(request.text); update(.finished([item("语")])); return nil }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite(.serialized) final class 组件的搜索来源 {
    private let local = ManualSource("命令"), host: StubRuntime, center: CommandRouter, model: SearchModel
    private var changes: Subscription?
    init() {
        Finder.reset()
        var runtime: StubRuntime?
        center = CommandRouter.stub(Finder.self) { runtime = $0 }
        host = runtime!
        model = SearchModel(center: center, sources: [local], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        changes = center.changes.observe { [weak model] in model?.refresh() }
    }
    private func names() -> [String] { model.rows.map(\.id.item) }
    private func files(_ items: SearchResult...) { Finder.update.last!(.finished(items)) }

    /// 搜网页：只在首个模式、没有标签、全部答完、一条也没有时给，总在最后。
    @Test func 搜网页只在什么也没找到时给_前面只留一个_有添加目录时是它() throws {
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let app = Composition(defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, registrations: [], plugins: [])
        let local = ManualSource("命令")   // 套件自己那个模型也在问 `local`，最后一次问的不一定是这里的
        let model = SearchModel(center: center, sources: [local, WebSource(app.webSearch)], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        func buttons() -> [String] { model.stops.compactMap { model.button(at: $0)?.title } }
        func act(_ title: String) -> SearchResult.Action { .init(id: title, title: title, symbol: "folder") {} }
        model.open(); #expect(buttons().isEmpty)
        model.type("防水涂料对比"); local.update.last!(.finished([])); #expect(buttons().isEmpty)   // 文件还没答完
        Finder.update.last!(SearchBatch(items: [], isFinal: true, emptyActions: [act("换个目录…"), act("看不查找的规则")]))
        #expect(buttons() == ["换个目录…", "搜网页"] && model.focus == model.stops.first)
        // 个人文件夹没查时来源给的第二个是「添加目录…」（编号 add），让出来的是「换个目录…」。
        let add = SearchResult.Action(id: "add", title: "添加目录…", symbol: "folder") {}
        Finder.update.last!(SearchBatch(items: [], isFinal: true, emptyActions: [act("换个目录…"), add]))
        #expect(buttons() == ["添加目录…", "搜网页"] && model.focus == model.stops.first)
        files(); #expect(buttons() == ["清除输入", "搜网页"] && model.focus == model.stops.first)
        files(item("1")); #expect(buttons().isEmpty)
        Finder.update.last!(SearchBatch(items: [], isFinal: true, notices: [SearchNotice(id: "off", text: "归档盘未连接", symbol: "externaldrive")])); #expect(buttons().isEmpty)
        var guess = item("猜"); guess.isGuess = true; guess.category = .apps
        files(guess); #expect(buttons().isEmpty)
        model.choose(.files); Finder.update.last!(.finished([])); #expect(model.isEmptyResult && buttons() == ["清除输入"])
        model.choose(.all); local.update.last!(.finished([])); files(); #expect(buttons() == ["清除输入", "搜网页"])
        model.rewrite("报价", [SearchToken(id: "1", source: "files", title: "PDF", symbol: "", value: "ext:pdf", isFilter: true)]); files(); #expect(model.isEmptyResult && buttons() == ["清除输入"])
    }

    @Test func 旁白把几段连着念_英文的整句后面不再跟逗号() {
        #expect(spoken(["甲", "已失效，请重新选择", "来源 乙"], locale: Locale(identifier: "zh-Hans")) == "甲，已失效，请重新选择，来源 乙")
        let said = spoken(["The disk isn’t connected.", "File", "Opened 3 times."], locale: Locale(identifier: "en"))
        #expect(said == "The disk isn’t connected, File, Opened 3 times.")
    }
    @Test func 首次查询才创建实例_空输入与重查都不多问() {
        #expect(model.sources.map(\.id) == ["命令", "files"] && model.placeholder == "搜索")
        model.open(); model.type(" ")
        #expect(Finder.created == 0 && local.asked == ["", " "])
        model.type("合同")
        // 建实例会当场发一次变化：宿主的重查，组件的不重问。
        #expect(Finder.created == 1 && Finder.requests.map(\.text) == ["合同"] && local.asked == ["", " ", "合同", "合同"])
        center.changes.send()
        #expect(Finder.requests.count == 1 && local.asked.count == 5 && Finder.tasks[0].isCancelled == false)
    }

    @Test func 组件没给条数_答完了也只写至少这么多_给了才写确切数() {
        model.open(); model.type("合同")
        var command = item("命"); command.category = .commands; local.update.last!(.finished([command]))
        let rows = (0..<6).map { var row = item("文\($0)"); row.category = .files; return row }
        Finder.update.last!(.finished(rows))
        #expect(!model.isLoading && model.rows.last?.total == SearchCount(value: 6, isExact: false) && model.rows.last?.spokenDetail == "至少 6 项")
        Finder.update.last!(SearchBatch(items: rows, isFinal: true, counts: [.files: SearchCount(value: 6, isExact: true)]))
        #expect(model.rows.last?.total == SearchCount(value: 6, isExact: true) && model.rows.last?.spokenDetail == "6 项")
    }

    @Test func 组件关掉就撤下它的结果_重开再问_旧批次不收() {
        model.open(); model.type("合同")
        local.update.last!(.finished([item("x")])); files(item("1"))
        #expect(names() == ["x", "1"])
        let late = Finder.update[0]
        host.off = ["test.finder"]
        #expect(names() == ["x"] && Finder.tasks[0].isCancelled && model.phases["files"] == nil && model.placeholder == "搜索")
        local.update.last!(.finished([item("x")])); late(.finished([item("迟到")]))
        #expect(names() == ["x"] && !model.isLoading)
        host.off = []
        #expect(Finder.requests.map(\.text) == ["合同", "合同"] && model.isLoading)
        late(.finished([item("迟到")])); #expect(names() == ["x"])
    }

    @Test func 收起后没有在途查询_通知同一次会话结束() {
        model.open(); model.type("合同"); model.type("合同书")
        #expect(Finder.tasks.map(\.isCancelled) == [true, false] && Set(Finder.requests.map(\.session)).count == 1)
        model.close()
        #expect(Finder.tasks.allSatisfy(\.isCancelled) && local.tasks.allSatisfy(\.isCancelled) && Finder.ended == [Finder.requests[0].session])
        files(item("迟到")); #expect(model.rows.isEmpty && model.phases.isEmpty)
        model.open(); model.type("合同"); #expect(Finder.requests.last!.session != Finder.requests[0].session)
    }

    /// 面板收起时不订阅变化，用户多半正是这时去设置里开关组件。
    @Test func 收起期间关掉的来源_再打开就不问它_能查完() {
        changes = nil
        model.open(); model.close()
        host.off = ["test.finder"]
        model.open(); #expect(model.placeholder == "搜索")
        model.type("合同"); local.update.last!(.finished([]))
        #expect(!model.isLoading && model.isEmptyResult && Finder.requests.isEmpty)
    }
    @Test func 收起期间开启的来源_再打开就问它_也提条件() {
        host.off = ["test.finder"]
        model.open(); model.close(); changes = nil
        host.off = []
        model.open(); #expect(model.placeholder == "搜索")
        model.type("合同/报价")
        #expect(model.tokens.map(\.title) == ["合同"] && Finder.requests.map(\.text) == ["报价"])
    }

    @Test func 不归类的只在首个模式里写了字才问_别的模式_文件夹里_带着标签都没有() {
        Leader.texts = []; Leader.created = 0
        let apps = ManualSource("应用", order: 10, categories: [.apps]), files = ManualSource("文件", order: 20, understandsTokens: true, categories: [.folders, .files]), other = ManualSource("交入", order: 5)
        let model = SearchModel(center: CommandRouter.stub(Leader.self), sources: [apps, files, other], modes: .of(["apps", "files", "all"]), images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        func names() -> [String] { model.rows.map(\.id.item) }
        model.open(); defer { model.close() }; model.type("  "); #expect(Leader.created == 0 && model.mode == .apps)
        model.type("词"); #expect(Leader.texts == ["词"] && names() == ["语"] && model.selection?.item == "语")   // 应用还没答，它也不算垫底的
        var app = item("应", level: 1); app.category = .apps
        apps.update.last!(.finished([app])); other.update.last!(.finished([item("交")])); #expect(names() == ["语", "应", "交"] && model.blocks.allSatisfy { $0.heading == nil })
        for mode in [SearchMode.files, .all] { #expect(model.step(1) && model.mode == mode && names().isEmpty) }
        #expect(Leader.texts == ["词"] && model.step(1) && model.mode == .apps && Leader.texts == ["词", "词"] && names() == ["语"])
        let filter = SearchToken(id: "1", source: "文件", title: "图片", symbol: "", value: "kind:image", isFilter: true)
        model.rewrite("词", [filter]); #expect(model.mode == .files && names().isEmpty)
        model.remove(filter); #expect(model.mode == .files && names().isEmpty); model.choose(.apps); #expect(names() == ["语"])
        let asked = Leader.texts.count
        model.rewrite("", [Finder.place("/合同")]); model.type("里"); #expect(model.place != nil && names().isEmpty && Leader.texts.count == asked)
    }
    @Test func 失败时已给出的结果留着_重试只问它() {
        model.open(); model.type("合同")
        local.update.last!(.finished([item("x")]))
        Finder.update[0](.partial([item("1")])); Finder.update[0](SearchBatch(items: [item("1"), item("2")], isFinal: true, failure: .stale))
        #expect(names() == ["x", "1", "2"] && model.strips.map(\.id) == ["files"] && !model.isLoading)
        let asked = local.asked.count
        model.retry("files")
        #expect(names() == ["x", "1", "2"] && model.strips.isEmpty && model.status == "正在查文件" && Finder.requests.count == 2 && local.asked.count == asked)
    }
    @Test func 实例建不起来也是失败_不会一直等() {
        Finder.error = .needsSetup("先选目录")
        model.open(); model.type("合同"); local.update.last!(.finished([]))
        #expect(!model.isLoading && !model.isEmptyResult && model.strips.first?.error == .needsSetup("先选目录"))
    }

    // MARK: 排序与默认选中

    @Test func 先按级别再按来源次序_默认选中只定一次() {
        model.open(); model.type("合同")
        local.update.last!(.finished([item("c0", level: 0), item("c3", level: 3)]))
        #expect(model.selection?.item == "c0")
        files(item("f0", level: 0), item("f1", level: 1), item("f4", level: 4))
        #expect(names() == ["c0", "f0", "f1", "c3", "f4"])

        model.type("报价"); local.update.last!(.finished([item("c3", level: 3)]))
        files(item("f0", level: 0))
        #expect(names() == ["f0", "c3"] && model.selection?.item == "c3")     // 更靠前的晚到，不抢
    }
    @Test func 全部同步来源答完才定默认选中() {
        /// 当场答完的来源。
        final class Ready: SearchSource {
            let descriptor: SearchSourceDescriptor, items: [SearchResult]
            init(_ id: String, order: Int, _ items: [SearchResult]) { descriptor = SearchSourceDescriptor(id: id, title: id, order: order); self.items = items }
            func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? { update(.finished(items)); return nil }
        }
        let model = SearchModel(center: CommandRouter.stub(), sources: [Ready("后", order: 5, [item("精确", level: 0)]), Ready("先", order: 0, [item("包含", level: 3)])])
        var changes = 0
        model.onChange = { changes += 1 }
        model.open()
        #expect(model.rows.map(\.id.item) == ["精确", "包含"] && model.selection?.item == "精确" && changes == 1)
    }

    @Test func 选中的只是没列出来_照样能执行_真没了才禁用() {
        model.open(); model.type("合同"); local.update.last!(.finished([]))
        Finder.update[0](.partial([item("1", level: 3), item("2", level: 3)])); model.move(1)
        Finder.update[0](SearchBatch(items: [item("a"), item("b")], unlisted: ["1", "2"], isFinal: false))
        // 「1」默认选中过，也留着：↑ 要回得去。
        #expect(names() == ["1", "2", "a", "b"] && model.selection?.item == "2" && model.selected?.unavailable == nil && model.pending?.id == "open")
        Finder.update[0](SearchBatch(items: [], isFinal: true, failure: .stale))   // 查到一半失败：到手的都留着
        #expect(names() == ["1", "2", "a", "b"] && model.pending?.id == "open")
        model.retry("files"); Finder.update[1](SearchBatch(items: [item("a"), item("b")], unlisted: ["1"], isFinal: true))
        #expect(model.selected?.unavailable == "已失效，请重新选择" && model.pending == nil)
        model.move(1); #expect(names() == ["1", "a", "b"] && model.selection?.item == "a")
    }
    @Test func 被挤出的那行移开后还在原位_按回去执行的还是它_真没了才撤掉() async {
        var ran: [String] = []
        func row(_ id: String, level: Int = 0) -> SearchResult { item(id, level: level) { ran.append(id) } }
        func batch(_ ids: [String], unlisted: Set<String>, isFinal: Bool = false) -> SearchBatch { SearchBatch(items: ids.map { row($0) }, unlisted: unlisted, isFinal: isFinal) }
        model.open(); model.type("报价单"); local.update.last!(.finished([]))
        Finder.update[0](.partial([row("旧", level: 3)]))
        Finder.update[0](batch(["甲", "乙", "丙"], unlisted: ["旧"]))
        #expect(names() == ["旧", "甲", "乙", "丙"] && model.selection?.item == "旧")
        model.move(1); #expect(names() == ["旧", "甲", "乙", "丙"] && model.selection?.item == "甲")
        model.move(-1); #expect(model.selection?.item == "旧" && model.selected?.unavailable == nil)
        try? await model.pending?.perform(); #expect(ran == ["旧"])

        // 接着连「甲」也被挤出去：两行都在原位，来回都到得了。
        model.move(1); Finder.update[0](batch(["丁", "戊"], unlisted: ["旧", "甲", "乙", "丙"], isFinal: true))
        #expect(names() == ["旧", "甲", "丁", "戊"] && model.selection?.item == "甲")
        model.move(1); #expect(names() == ["旧", "甲", "丁", "戊"] && model.selection?.item == "丁")
        // 原词重查：还没查完时等着确认，查完仍有效的能用，真没了的撤掉。
        model.rewrite("报价单", []); Finder.update[1](batch(["丁"], unlisted: []))
        #expect(names() == ["旧", "甲", "丁"] && model.rows.map(\.unavailable) == ["正在重新确认", "正在重新确认", nil])
        Finder.update[1](batch(["丁"], unlisted: ["甲"], isFinal: true))
        #expect(names() == ["甲", "丁"] && model.rows.allSatisfy { $0.unavailable == nil } && model.selection?.item == "丁")
        model.type("报价"); Finder.update[2](batch(["丁"], unlisted: ["甲"], isFinal: true))   // 换了词就不留
        #expect(names() == ["丁"])
    }

    // MARK: 条件标签与右侧开关

    @Test func 写完整的条件提成标签_组词时不提_不为此创建实例() {
        model.open(); model.type("合同/", isComposing: true)
        #expect(model.tokens.isEmpty && model.query == "合同/")
        let created = Finder.created
        model.type("合同/")                                                 // 上屏后字没变也要提
        #expect(model.tokens.map(\.title) == ["合同"] && model.query == "" && Finder.created == created)
        #expect(Finder.requests.last?.tokens.map(\.value) == ["dir:合同"])   // 只有标签也要问
        model.type("2026/报价")
        #expect(model.tokens.map(\.title) == ["合同", "2026"] && model.query == "报价" && Finder.requests.last?.text == "报价")
    }
    @Test func 带标签时不问不认标签的来源_也不残留它的结果() {
        model.open(); model.type("合同"); local.update.last!(.finished([item("x")]))
        let asked = local.asked.count
        model.type("合同/报价"); center.changes.send()
        #expect(local.asked.count == asked && model.phases["命令"] == .finished && model.rows.isEmpty)
        files(item("1")); #expect(names() == ["1"] && !model.isLoading)
        #expect(model.removeLastToken() && model.query == "报价" && local.asked.last == "报价" && model.rows.isEmpty)
        #expect(!model.removeLastToken())
    }
    @Test func 点了开关只重查它的来源_选中的不换() {
        model.open(); model.type("合同")
        var isOn = false
        local.update.last!(.finished([item("x")]))
        Finder.update[0](SearchBatch(items: [item("1")], isFinal: true, controls: [SearchControl(id: "contents", title: "正文", isOn: false) { isOn.toggle() }]))
        model.move(1); let asked = local.asked.count
        let shown = model.controls[0]
        model.toggle(shown.control, of: shown.source)
        #expect(isOn && Finder.requests.map(\.text) == ["合同", "合同"] && local.asked.count == asked)
        files(item("1"), item("2")); #expect(model.selection?.item == "1" && model.pending != nil)
    }

    // MARK: 逐层浏览（规格 search-navigation 第 2 节）

    /// 能进入的一行。
    private func folder(_ path: String, level: Int = 0) -> SearchResult {
        var row = item(path, level: level); row.enter = Finder.place(path); row.title = row.enter!.title; row.category = .folders
        return row
    }
    private var path: String? { model.place?.value }

    @Test func 三层进退_回上级选中刚才出来的_Esc一次回到原处() {
        model.open(); model.type("合")
        local.update.last!(.finished([item("命")])); files(folder("/工作/甲", level: 1), folder("/工作/合", level: 1)); model.move(-1)
        #expect(model.selection?.item == "/工作/合")
        #expect(model.enter() && path == "/工作/合" && model.query == "" && model.placeholder == "" && Finder.requests.last?.tokens == model.tokens && model.selection == nil)
        files(folder("/工作/合/一"), folder("/工作/合/二")); model.move(1); model.enter()
        files(folder("/工作/合/二/三")); model.enter(); #expect(path == "/工作/合/二/三" && model.place?.trail?.map(\.value) == ["/", "/工作", "/工作/合", "/工作/合/二"])
        #expect(Finder.requests.last?.tokens.count == 1)   // 换掉，不追加
        files(item("文"))

        model.type("字"); #expect(model.leaveFolder() && path == "/工作/合/二" && model.query == "")
        Finder.update.last!(.partial([item("别的")])); #expect(model.selection == nil && model.pending == nil)   // 它还没到，先不定
        Finder.update.last!(.partial([item("别的"), folder("/工作/合/二/三")])); #expect(model.selection?.item == "/工作/合/二/三")
        model.leaveFolder(); files(folder("/工作/合/一"), folder("/工作/合/二")); #expect(model.selection?.item == "/工作/合/二")
        model.climb(to: 1); #expect(path == "/工作" && model.place?.trail?.map(\.value) == ["/"])                 // 点路径一次退几层，选中的是那一层里的
        files(folder("/工作/甲"), folder("/工作/合")); #expect(model.selection?.item == "/工作/合")
        model.leaveFolder(); files(folder("/别的")); #expect(path == "/" && model.selection?.item == "/别的")       // 刚才那个不在了，选第一项
        #expect(!model.leaveFolder() && path == "/")

        #expect(model.leave() && model.query == "合" && model.tokens.isEmpty && Finder.requests.last?.text == "合")
        local.update.last!(.finished([item("命")])); #expect(model.selection == nil)
        files(folder("/工作/甲", level: 1), folder("/工作/合", level: 1)); #expect(model.selection?.item == "/工作/合" && !model.leave())
    }
    @Test func 等着选回去时用户自己选了就不改() {
        model.open(); model.type("/甲/乙/"); model.leaveFolder()
        Finder.update.last!(.partial([item("1"), item("2")])); model.move(1); #expect(model.selection?.item == "1")
        files(item("1"), item("2"), folder("/甲/乙")); #expect(model.selection?.item == "1")
    }
    @Test func 带着筛选进去再回来_末尾没打空格的也算_原来的标签与文字都恢复() {
        model.open(); model.type("合同/"); model.type("报价 ext:pdf")
        #expect(model.tokens.map(\.title) == ["合同"])
        files(folder("/报价")); model.enter()
        #expect(model.tokens.map(\.title) == ["报价", "PDF"] && model.query == "")
        model.type("ext:pdf "); #expect(model.tokens.map(\.title) == ["报价", "PDF", "PDF"])
        files(folder("/报价/一")); model.enter(); #expect(model.tokens.map(\.title) == ["一", "PDF", "PDF"])
        model.leaveFolder(); #expect(model.tokens.map(\.title) == ["报价", "PDF", "PDF"])
        model.leave(); #expect(model.tokens.map(\.title) == ["合同"] && model.query == "报价 ext:pdf")
    }
    @Test func 合同斜杠2026_进入后不再受合同限制() {
        model.open(); model.type("合同/2026"); #expect(Finder.requests.last?.tokens.map(\.value) == ["dir:合同"])
        files(folder("/工作/2026")); model.enter(); #expect(Finder.requests.last?.tokens.map(\.value) == ["/工作/2026"])
    }
    @Test func 写路径_逐字打与整段粘贴一样_Esc回到空输入() {
        for texts in [["/甲/乙/报价"], ["/", "/甲", "/甲/", "乙", "乙/", "报", "报价"]] {
            model.open(); texts.forEach { model.type($0) }
            #expect(path == "/甲/乙" && model.query == "报价" && model.tokens.count == 1 && Finder.requests.last?.text == "报价", "\(texts)")
            #expect(model.leave() && model.tokens.isEmpty && model.query == "" && model.selection == nil); model.close()
        }
        // 已经在文件夹里再写绝对路径：换掉位置，Esc 仍回到最初。
        model.open(); model.type("词"); files(folder("/丙")); model.enter(); model.type("/甲/乙/"); #expect(path == "/甲/乙" && model.tokens.count == 1)
        model.leave(); #expect(model.query == "词")
    }
    @Test func 选了模式再写路径_出来还是那一个() {
        let model = SearchModel(center: center, sources: [ManualSource("应用", categories: [.apps]), ManualSource("命令", categories: [.commands]), ManualSource("文件夹里的", understandsTokens: true, categories: [.apps, .files])], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        for goesDeeper in [false, true] {
            model.open(); model.choose(.apps); model.type("/甲/"); #expect(model.place?.value == "/甲" && model.mode == .apps)
            if goesDeeper { files(folder("/甲/乙")); model.enter(); #expect(model.place?.value == "/甲/乙" && model.mode == .apps) }
            #expect(model.leave() && model.mode == .apps && model.query == "" && model.tokens.isEmpty); model.close()
        }
    }
    @Test func 单独一个斜杠吃掉_位置与结果都不动() {
        model.open(); model.type("/甲/"); files(item("1"), item("2")); model.move(1)
        let asked = Finder.requests.count; var changes = 0; model.onChange = { changes += 1 }
        model.type("/"); #expect(path == "/甲" && model.query == "" && model.selection?.item == "2" && Finder.requests.count == asked && changes == 1)
        model.type("词"); model.type("/"); #expect(path == "/甲" && model.query == "" && Finder.requests.last?.text == "")
    }
    @Test func 位置换成真实的_不重问_原词重试仍认得旧标签() {
        model.open(); model.type("/desktop/报价")
        let old = model.tokens, real = Finder.place("/桌面"), asked = Finder.requests.count
        Finder.update.last!(SearchBatch(items: [item("1"), item("2")], isFinal: true, place: real)); model.move(1)
        #expect(model.tokens == [real] && Finder.requests.count == asked)
        for tokens in [old, [Finder.place("/桌面")]] {
            model.rewrite("报价", tokens); #expect(model.selection?.item == "2" && model.tokens == [real] && Finder.requests.last?.tokens == [real])
        }
        files(item("1"), item("2")); model.rewrite("报", old); #expect(model.tokens == [real])   // 改了字也不退回旧标签
        model.type("/别处/"); model.rewrite("", old); #expect(path == "/desktop")                     // 换过地方就不再是同一处
    }
    @Test func 动作把范围换成文件夹也能Esc回来_换到上级也选中出来的那个() {
        model.open(); model.type("词"); files(item("1"), item("2")); model.move(1)
        model.rewrite("词", [Finder.place("/甲/乙")]); #expect(path == "/甲/乙")
        model.rewrite("", [Finder.place("/甲")]); files(item("x"), folder("/甲/乙")); #expect(model.selection?.item == "/甲/乙")
        model.leave(); files(item("1"), item("2")); #expect(model.query == "词" && model.selection?.item == "2")
        model.rewrite("", [Finder.place("/甲")]); model.close(); model.open(); #expect(model.place == nil && !model.leave())   // 收起就清空
    }
    @Test func 第一次列出之前算在等_更深的先到不算_失败也算有了答复() {
        model.open(); model.type("词"); #expect(!model.isListing)
        files(folder("/甲")); model.enter(); #expect(model.isListing)
        Finder.update.last!(SearchBatch(items: [], isFinal: false, place: Finder.place("/真甲"))); #expect(model.isListing && path == "/真甲")
        model.type("字"); #expect(model.isListing)                                     // 换词还是在等它
        var deep = item("深"); deep.isDeeper = true
        Finder.update.last!(.partial([deep])); #expect(model.isListing)
        Finder.update.last!(.partial([deep, item("1")])); #expect(!model.isListing && model.isLoading)
        model.type("字二"); #expect(!model.isListing)
        model.type("/乙/"); #expect(model.isListing); Finder.update.last!(SearchBatch(items: [], isFinal: true, failure: .stale)); #expect(!model.isListing)
        model.type("/丙/"); #expect(model.isListing); model.leave(); #expect(!model.isListing)
    }
    @Test func 不能进入的_失效的_进不去() {
        model.open(); model.type("词"); #expect(!model.enter())
        var gone = folder("/甲"); gone.unavailable = "文件夹不在了"
        files(item("1"), gone); #expect(!model.enter()); model.move(1); #expect(!model.enter() && model.query == "词")
    }

    // MARK: 提示条、空状态与改写

    private func rewrite(_ id: String, _ text: String, _ tokens: [SearchToken] = []) -> SearchResult.Action { SearchResult.Action(id: id, title: id, symbol: "xmark", effect: .rewrite(text: text, tokens: tokens)) }

    @Test func 有提示条就不说没有结果_空状态可带按钮() {
        model.open(); model.type("合同/报价")
        Finder.update.last!(SearchBatch(items: [], isFinal: true, notices: [SearchNotice(id: "off", text: "归档盘未连接", symbol: "externaldrive")], emptyActions: [rewrite("清除筛选", "报价")]))
        #expect(!model.isEmptyResult && model.strips.map(\.text) == ["归档盘未连接"] && model.strips[0].button == nil)
        #expect(SearchLayout.content(of: model) == 60)
        Finder.update.last!(SearchBatch(items: [], isFinal: true, emptyActions: [rewrite("清除筛选", "报价")]))
        #expect(model.isEmptyResult && model.emptyActions.map(\.id) == ["清除筛选"] && SearchLayout.content(of: model) == 116)
        model.rewrite("报价", [])
        #expect(model.tokens.isEmpty && model.query == "报价" && model.emptyActions.isEmpty && Finder.requests.last?.tokens.isEmpty == true)
    }
    @Test func 动作层可以盖住缩略图的下半部分_不为它多占高度() {
        model.open(); model.type("合同/")
        var row = item("1"); row.preview = .init(file: URL(filePath: "/不存在/报价单.pdf"))
        row.actions = (0..<4).map { .init(id: "\($0)", title: "\($0)", symbol: "doc") {} }
        files(row); #expect(SearchLayout.content(of: model) == 300)
        model.toggleActions(); #expect(SearchLayout.content(of: model) == 300)     // 画板 BaseSearchFileActions
        row.actions = (0..<16).map { .init(id: "\($0)", title: "\($0)", symbol: "doc") {} }; files(row)
        #expect(SearchLayout.layer(of: model) == 262 && SearchLayout.content(of: model) == 368)   // 再多就滚动，内容区也到顶
    }
    /// 画板 BaseSearchActions：线高 1、上下各留 5。
    @Test func 动作之间的分隔线占高度_上下键不停在线上_第一个前面不画() {
        func open(_ groups: [Int]) -> CGFloat {
            var row = item("1")
            row.actions = (0..<5).map { index in .init(id: "\(index)", title: "\(index)", symbol: "doc", startsGroup: groups.contains(index), effect: .run {}) }
            model.open(); model.type("合同"); files(row); model.toggleActions()
            defer { model.closeActions() }
            return SearchLayout.content(of: model)
        }
        let plain = open([])
        #expect(open([3]) == plain + 11 && open([1, 3]) == plain + 22 && open([0]) == plain)
        _ = open([3]); model.toggleActions()
        let walked = (0..<5).map { _ in defer { model.move(1) }; return model.pending?.id }
        #expect(walked == ["0", "1", "2", "3", "4"])
    }
    @Test func 原样写回只是重查_结果与选中留着() {
        model.open(); model.type("合同/报价"); files(item("1"), item("2")); model.move(1)
        model.rewrite("报价", model.tokens)
        #expect(names() == ["1", "2"] && model.selection?.item == "2" && model.isLoading && Finder.requests.count == 2)
    }
    @Test func 底栏写来源自己的状态_没有才写正在查谁() {
        model.open(); model.type("合同"); local.update.last!(.partial([item("x")]))
        #expect(model.status == "正在查命令、文件")
        Finder.update[0](SearchBatch(items: [], isFinal: false, status: "正在查正文")); #expect(model.status == "正在查正文，正在查命令")
        local.update.last!(.finished([item("x")])); #expect(model.status == "正在查正文")
        Finder.update[0](SearchBatch(items: [], isFinal: true, status: "接着输入文件名")); #expect(model.status == "接着输入文件名")
    }

    // MARK: 目标窗口

    @Test func 目标只给用得到它的动作_也只在选中它时显示() async throws {
        let target = ScreenTarget.window(.init(number: 7, processID: 9))
        let model = SearchModel(center: center, sources: [CommandSource(center: center, shortcut: { _ in nil })])
        model.open(target: target, app: TargetApp(name: "终端", icon: nil)); model.type("右")
        #expect(model.rows.map(\.item.title) == ["右半屏", "右键设置"] && model.targetApp?.name == "终端")
        model.move(1); #expect(model.targetApp == nil)
        let manual = SearchModel(center: center, sources: [local])
        manual.open(target: target); #expect(local.targets.last == target)
        model.close(); #expect(model.targetApp == nil)
    }
    @Test func 命令带级别() {
        let source = CommandSource(center: center, shortcut: { _ in nil })
        #expect(source.rows("右半屏").map(\.level) == [0] && source.rows("右").map(\.level) == [1, 1] && source.rows("ybp").map(\.level) == [2])
        #expect(source.rows("半屏").map(\.level) == [3] && Set(source.rows("").map(\.level)) == [0])
    }
}

/// 提标签与真的文件来源一样，从不给结果。
private final class Lifter: Component, SearchProviding {
    nonisolated static let manifest = ComponentManifest(id: "test.lifter", title: "文件", enabledByDefault: true, actions: [], sources: [SearchSourceDescriptor(id: "files", title: "文件", order: 20, understandsTokens: true)])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? { update(.finished([])); return nil }
    nonisolated static func lift(_ source: String, _ text: String, at place: SearchToken?) -> (tokens: [SearchToken], rest: String)? { FileQuery.lift(text, at: place) }
    func shutdown() async throws(ActionError) {}
}

/// 只造不显示的面板：按键直接交给它，不经过系统的分发。
@MainActor @Suite final class 搜索面板的按键 {
    private let source = ManualSource("a"), panel: SearchPanel
    private final class Alerts { var shown: [String] = [] }
    private let alerts = Alerts()
    init() {
        panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil },
                            ask: { [alerts] in alerts.shown.append("\($0.messageText)｜\($0.informativeText)"); return .cancel })
        panel.layoutIfNeeded(); panel.makeFirstResponder(panel.field)
        panel.model.open()
    }
    isolated deinit {}   // 见 `isReleasedOnMain`
    private func key(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }
    private func file(_ actions: SearchResult.Action...) -> SearchResult {
        var item = item("1"); item.quickLook = URL(filePath: "/不存在/报价单.pdf"); item.actions = actions
        return item
    }

    @Test func 动作按自己的键执行_空格只在动作层里算() async {
        var ran: [String] = []
        func action(_ id: String, _ key: KeyCombo?) -> SearchResult.Action { .init(id: id, title: id, symbol: "doc", key: key) { ran.append(id) } }
        var row = item("1"); row.actions = [action("打开", KeyCombo(36)), action("显示", KeyCombo(36, .command)), action("复制", KeyCombo(8, [.option, .command])), action("看", KeyCombo(49))]
        source.update[0](.finished([row]))
        #expect(panel.model.action(for: KeyCombo(49)) == nil && panel.model.action(for: KeyCombo(1, .command)) == nil)
        #expect(panel.performKeyEquivalent(with: key(36, "\r", .command)) && panel.performKeyEquivalent(with: key(8, "c", [.option, .command])))
        #expect(panel.performKeyEquivalent(with: key(40, "k", .command)) && panel.model.isActionsOpen)
        #expect(panel.model.action(for: KeyCombo(36)) == nil)              // 回车执行选中的，不看条目写了什么
        panel.sendEvent(key(49, " "))
        #expect(await eventually { ran == ["显示", "复制", "看"] })
        row.unavailable = "应用已移走"; source.update[0](.finished([row]))
        #expect(panel.model.action(for: KeyCombo(36, .command)) == nil)
    }
    /// 打完字立刻按 ↓ ↑ 回车：两个来源各分两批到，旧词的结果也混进来，1680 种先后逐个试。
    /// 只要已有一行高亮，结果再怎么到都不换掉它，回车执行的就是它；一条都还没有时回车不执行任何东西。
    @Test func 打完字立刻按上下键和回车_结果以任何次序到_执行的都是高亮的那一条() async throws {
        enum Step: CaseIterable { case first, second, other, others, late, down, up, enter }
        var orders: [[Step]] = []
        func arrange(_ left: [[Step]], _ done: [Step]) {
            if left.allSatisfy(\.isEmpty) { orders.append(done); return }
            for index in left.indices { if let step = left[index].first { var rest = left; rest[index].removeFirst(); arrange(rest, done + [step]) } }
        }
        arrange([[.first, .second], [.other, .others], [.late], [.down, .up, .enter]], [])
        #expect(orders.count == 1680)

        let a = ManualSource("a"), b = ManualSource("b"), panel = SearchPanel(center: CommandRouter.stub(), sources: [a, b], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.layoutIfNeeded(); panel.makeFirstResponder(panel.field)
        let editor = try #require(panel.field.currentEditor() as? NSTextView), model = panel.model
        model.onChange = {}   // 不看高度，省得每一步都重排一遍
        var ran: [String] = [], wanted: [String] = [], unanswered = 0, returned: [String: Int] = [:]
        for (round, order) in orders.enumerated() {
            func row(_ id: String, _ level: Int) -> SearchResult { item(id, level: level) { ran.append("\(round) \(id)") } }
            func press(_ selector: Selector) { #expect(panel.control(panel.field, textView: editor, doCommandBy: selector)) }
            model.open(); model.type("旧"); let late = a.update.last!
            model.type("新"); let first = a.update.last!, other = b.update.last!
            var origin: SearchModel.RowID?   // ↓ 离开的那一行；中间没有新结果时，↑ 要回到它
            for step in order {
                let rows = model.rows.map(\.id), chosen = model.selection, index = rows.firstIndex { $0 == chosen }
                var next = chosen
                switch step {
                case .first: first(.partial([row("a3", 3)]))
                case .second: first(.finished([row("a0", 0), row("a3", 3)]))
                case .other: other(.partial([row("b1", 1), row("b2", 2)]))
                case .others: other(SearchBatch(items: [row("b0", 0), row("b2", 2)], unlisted: ["b1"], isFinal: true))   // b1 被挤出去了
                case .late: late(.finished([row("旧", 0)]))
                case .down: press(#selector(NSResponder.moveDown(_:))); next = index.map { rows[min($0 + 1, rows.count - 1)] }
                case .up: press(#selector(NSResponder.moveUp(_:))); next = index.map { rows[max($0 - 1, 0)] }
                case .enter:
                    if model.pending != nil { press(#selector(NSResponder.insertNewline(_:))) }   // 没有可执行的时真按会响提示音，打扰用户
                    if let chosen { wanted.append("\(round) \(chosen.item)") } else { unanswered += 1; #expect(rows.isEmpty && model.pending == nil) }
                }
                switch step {
                case .down: origin = model.selection == chosen ? nil : chosen
                case .up: if let origin { #expect(model.selection == origin, "\(order)"); returned[origin.item, default: 0] += 1 }
                case .late, .enter: break
                default: origin = nil
                }
                if chosen == nil { #expect(model.selection == model.rows.first?.id) } else { #expect(model.selection == next && model.selected?.unavailable == nil, "\(order) 到 \(step)") }
            }
            #expect(!model.rows.contains { $0.id.item == "旧" })
        }
        #expect(await eventually { ran.count == wanted.count } && ran == wanted && unanswered == 48)
        #expect(returned["b1", default: 0] > 0, "\(returned)")   // 从被挤出去的那行离开再回来的，确实走到过
        model.close()
    }
    // MARK: 类别、换组与直达

    /// 两组各几条，都带类别。
    private func grouped(_ ran: @escaping @MainActor @Sendable (String) -> Void = { _ in }) -> SearchBatch {
        func row(_ id: String, _ category: SearchCategory) -> SearchResult { var row = item(id) { ran(id) }; row.category = category; return row }
        return .finished([row("夹1", .folders), row("夹2", .folders)] + (1...6).map { row("文\($0)", .files) })
    }
    private func flags(_ modifiers: NSEvent.ModifierFlags) {
        panel.sendEvent(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!)
    }
    @Test func 选项上下跳一组_动作层里不起作用() {
        source.update[0](grouped())
        let model = panel.model
        panel.sendEvent(key(125, "\u{F701}", .option)); #expect(model.selection?.item == "文1")
        panel.sendEvent(key(125, "\u{F701}", .option)); #expect(model.selection?.item == "文1")   // 到头不动
        model.move(1); panel.sendEvent(key(126, "\u{F700}", .option)); #expect(model.selection?.item == "夹1")
        model.toggleActions(); panel.sendEvent(key(125, "\u{F701}", .option))
        #expect(model.selection?.item == "夹1" && model.actionIndex == 0)
    }
    @Test func Cmd数字执行第几条_按住时显示编号_组末一行不编号() async {
        var ran: [String] = []
        source.update[0](grouped { ran.append($0) })
        let model = panel.model
        #expect(model.rows.map(\.id.item) == ["夹1", "夹2", "文1", "文2", "文3", "文4", "all.files"] && model.rows.allSatisfy { model.number(of: $0.id) == nil })
        flags(.command); #expect(model.rows.map { model.number(of: $0.id) } == [1, 2, 3, 4, 5, 6, nil])
        flags([]); #expect(model.rows.allSatisfy { model.number(of: $0.id) == nil })
        #expect(panel.performKeyEquivalent(with: key(22, "6", .command)))
        #expect(await eventually { ran == ["文4"] })
        #expect(panel.performKeyEquivalent(with: key(26, "7", .command)))   // 没有第七条，也不漏给别处
        model.toggleActions(); #expect(model.number(of: model.rows[0].id) == nil && panel.performKeyEquivalent(with: key(18, "1", .command)))
        try? await Task.sleep(for: .milliseconds(20)); #expect(ran == ["文4"])
    }
    @Test func 动作自己占了那个键就归动作() async {
        var ran: [String] = [], first = item("1") { ran.append("打开1") }
        first.actions.append(.init(id: "own", title: "自己的", symbol: "doc", key: KeyCombo(19, .command)) { ran.append("自己的") })
        source.update[0](.finished([first, item("2") { ran.append("打开2") }]))
        #expect(panel.performKeyEquivalent(with: key(19, "2", .command)))
        #expect(await eventually { !ran.isEmpty } && ran == ["自己的"])
    }
    @Test func Tab换模式_不移走焦点_动作层里不换_控制Tab不再使用() {
        let source = ManualSource("a", categories: [.files, .folders])
        let panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.layoutIfNeeded(); panel.makeFirstResponder(panel.field); panel.begin(); defer { panel.dismiss() }
        var said: [String] = []; panel.say = { said.append($0) }
        let editor = panel.field.currentEditor(), model = panel.model
        func press() { let focused = panel.firstResponder; panel.sendEvent(key(48, "\t", .control)); #expect(panel.firstResponder === focused); #expect(panel.control(model.isActionsOpen ? panel.layerField : panel.field, textView: editor as! NSTextView, doCommandBy: #selector(NSResponder.insertTab(_:)))) }
        #expect(model.showsModes && panel.frame.height == 60)   // 模式在输入行里，不另占高度
        press(); #expect(model.mode == .folders && source.requests.last?.category == .folders && panel.frame.height == 60)
        source.update.last!(grouped()); #expect(model.rows.map(\.id.item) == ["夹1", "夹2"] && panel.frame.height == 60 + 16 + 88 + 38)
        model.toggleActions(); press(); #expect(model.mode == .folders && model.isActionsOpen); model.closeActions()
        press(); press(); #expect(model.mode == .all && panel.firstResponder === editor && panel.field.stringValue.isEmpty)
        #expect(said == ["文件夹", "文件", "全部"])   // 旁白知道换到了哪个，没换的不念
    }
    @Test func 只用键盘从打开到选好筛选_字与模式都在_Esc不退回选之前() async throws {
        let source = ManualSource("a", understandsTokens: true, categories: [.files, .folders])
        let panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field); defer { panel.dismiss() }
        let model = panel.model, find = key(3, "f", .command); var said: [String] = [], beeps = 0, ran = 0; panel.say = { said.append($0) }; panel.beep = { beeps += 1 }; panel.pause = .seconds(60)
        func press(_ selector: Selector) { _ = panel.control(model.isActionsOpen ? panel.layerField : panel.field, textView: panel.firstResponder as! NSTextView, doCommandBy: selector) }
        let down = #selector(NSResponder.moveDown(_:)), enter = #selector(NSResponder.insertNewline(_:)), escape = #selector(NSResponder.cancelOperation(_:))
        func answer(_ items: [SearchResult] = []) {
            let request = source.requests.last!, isOn = request.tokens.map(\.value)
            func pick(_ value: String, _ title: String) -> SearchResult.Action {
                let token = SearchToken(id: value, source: "a", title: title, symbol: "", value: value, isFilter: true)
                return .init(id: value, title: title, symbol: "", effect: .rewrite(text: request.text, tokens: isOn.contains(value) ? [] : [token]), isOn: isOn.contains(value))
            }
            source.update.last!(SearchBatch(items: items, isFinal: true, controls: request.isAll ? [] : [SearchControl(id: "filter", title: "筛选", isOn: false, toggle: {}, symbol: "line.3.horizontal.decrease") {
                [.init(id: "kind", title: "种类", symbol: "", effect: .submenu { [pick("kind:image", "图片"), pick("kind:movie", "影片")] }), .init(id: "contents", title: "正文", symbol: "", staysOpen: true, effect: .run { ran += 1 })]
            }]))
        }
        answer(); #expect(!panel.performKeyEquivalent(with: find) && !model.isActionsOpen)               // 「全部」里没有按钮
        try #require(panel.field.currentEditor() as? NSTextView).insertText("报价", replacementRange: NSRange(location: NSNotFound, length: 0))
        press(#selector(NSResponder.insertTab(_:))); press(#selector(NSResponder.insertTab(_:))); #expect(model.mode == .files); answer()
        #expect(panel.performKeyEquivalent(with: find) && model.openControl != nil && panel.firstResponder === panel.layerField.currentEditor())
        press(enter); #expect(await eventually { model.page?.title == "种类" })
        press(escape); #expect(model.isActionsOpen && model.page?.title == "筛选"); press(enter); #expect(await eventually { model.page?.title == "种类" })
        said = []; press(down); press(enter)
        #expect(said == ["影片"] && !model.isActionsOpen && model.tokens.map(\.title) == ["影片"] && model.query == "报价" && model.mode == .files)
        #expect(panel.firstResponder === panel.field.currentEditor() && panel.field.stringValue == "报价" && source.requests.last?.scope == [.files])
        // 换过一次、再点一次去掉，都还在「文件」。
        answer([item("1")]); _ = panel.performKeyEquivalent(with: find); press(enter); #expect(await eventually { model.page?.title == "种类" })
        press(down); #expect(said.last == "影片，已勾选"); press(enter); #expect(model.tokens.isEmpty && model.mode == .files)
        // 开关做完原词重查它的来源；空格不看文件。
        var row = item("1"); row.quickLook = URL(filePath: "/不存在/报价单.pdf"); answer([row])
        _ = panel.performKeyEquivalent(with: find); panel.sendEvent(key(49, " ")); #expect(model.quickLook == nil); model.write("")
        let asked = source.requests.count; press(down); press(enter); #expect(said.last == "正文，已勾选" && !model.isActionsOpen)
        #expect(await eventually { source.requests.count > asked } && ran == 1 && model.query == "报价" && beeps == 0)
        #expect(panel.isOpen); press(escape); #expect(!panel.isOpen)                                      // 没有可退的一层，直接收起
    }
    @Test func 回车在组末一行是只看那一类_面板不收() throws {
        let source = ManualSource("a", categories: [.commands, .folders, .files])
        let panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field); defer { panel.dismiss() }
        let editor = try #require(panel.field.currentEditor() as? NSTextView)
        source.update[0](grouped())
        var said: [String] = []; panel.say = { said.append($0) }
        let model = panel.model
        model.select(model.rows.last!.id)
        #expect(model.opening == .files && model.pending == nil && !model.hasMoreActions)
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) && model.mode == .files && said == ["文件"])
    }

    @Test func 空格与CmdY看文件_Esc先收预览() {
        let look = SearchResult.Action(id: "preview", title: "预览", symbol: "eye", key: KeyCombo(49)) { Issue.record("面板自己看") }
        var plain = item("2"); plain.actions.removeLast()
        source.update[0](.finished([file(.init(id: "open", title: "打开", symbol: "doc") {}, look), plain]))
        #expect(panel.performKeyEquivalent(with: key(16, "y", .command)) && panel.model.quickLook != nil)
        panel.sendEvent(key(49, " ")); #expect(panel.model.quickLook == nil)
        panel.model.toggleActions(); panel.sendEvent(key(49, " ")); #expect(panel.model.quickLook != nil)
        #expect(panel.model.back() && panel.model.quickLook == nil && panel.model.isActionsOpen)
        panel.model.selectAction("preview"); panel.run(panel.model.pending!); #expect(panel.model.quickLook != nil)
        panel.model.closeActions(); panel.model.move(1)
        #expect(panel.model.quickLook == nil && !panel.model.togglePreview())   // 没有可看的就收起
    }
    @Test func 动作失败弹一次_取消与说过的不弹() async {
        for error in [ActionError.cancelled, .failed(.told, "说过了"), .failed(.file, "应用不在原处了")] {
            panel.run(.init(id: "open", title: "打开", symbol: "doc", failureTitle: "没有打开") { () throws(ActionError) in throw error })
        }
        panel.run(.init(id: "x", title: "x", symbol: "doc") { () throws(ActionError) in throw .failed(.file, "原因") })
        #expect(await eventually { alerts.shown.count == 2 } && alerts.shown == ["没有打开｜应用不在原处了", "没有完成｜原因"])
    }
    @Test func 改写查询时输入框跟着变_退格去掉末位标签() throws {
        let editor = try #require(panel.field.currentEditor() as? NSTextView)
        let token = SearchToken(id: "1", source: "a", title: "合同", symbol: "folder", value: "dir:合同")
        panel.run(.init(id: "here", title: "只在这里搜索", symbol: "folder", effect: .rewrite(text: "报价", tokens: [token])))
        #expect(panel.field.stringValue == "报价" && editor.selectedRange() == NSRange(location: 2, length: 0) && panel.model.tokens == [token])
        #expect(!panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.deleteBackward(_:))))   // 光标不在最前面，照常删字
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.deleteBackward(_:))) && panel.model.tokens.isEmpty && panel.model.query == "报价")
        #expect(!panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.deleteBackward(_:))))
        panel.model.clear(); #expect(panel.field.stringValue.isEmpty)
    }
    // MARK: 进出文件夹

    private func place(_ name: String, in trail: String...) -> SearchToken {
        func token(_ name: String) -> SearchToken { SearchToken(id: UUID().uuidString, source: "a", title: name, symbol: "folder", value: "at:\(name)") }
        var place = token(name); place.trail = trail.map(token)
        return place
    }
    /// 一个能进的文件夹加一个普通文件，光标在文件夹上。
    private func fill() { var row = item("夹"); row.enter = place("合同", in: "个人", "工作"); source.update.last!(.finished([row, item("文")])) }
    /// 来源认标签的面板，打开但不上屏。
    private func browsing() throws -> (panel: SearchPanel, source: ManualSource, editor: NSTextView) {
        let source = ManualSource("a", understandsTokens: true)
        let panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field)
        return (panel, source, try #require(panel.field.currentEditor() as? NSTextView))
    }
    @Test func Cmd下进入_Cmd上退回去_走不动就响_不移焦点_Tab不进出() {
        let editor = panel.field.currentEditor() as! NSTextView, model = panel.model
        var beeps = 0, said: [String] = []; panel.beep = { beeps += 1 }; panel.say = { said.append($0) }
        func press(_ selector: Selector) -> Bool { panel.control(panel.field, textView: editor, doCommandBy: selector) }
        func down() -> Bool { panel.performKeyEquivalent(with: key(125, "\u{F701}", .command)) }
        func up() -> Bool { panel.performKeyEquivalent(with: key(126, "\u{F700}", .command)) }
        let tab = #selector(NSResponder.insertTab(_:)), back = #selector(NSResponder.insertBacktab(_:))
        #expect(down() && beeps == 1)                                                           // 还没有选中的
        fill(); model.move(1); #expect(down() && beeps == 2 && model.place == nil && model.mode == .all)
        #expect(up() && beeps == 3)                                                             // 没在浏览
        model.move(-1); model.toggleActions(); #expect(press(tab) && press(back) && down() && beeps == 3 && model.place == nil && model.isActionsOpen)
        model.closeActions(); #expect(press(tab) && press(back) && beeps == 5 && model.place == nil)   // 只有「全部」能用，没有可换的
        #expect(down() && model.place?.title == "合同" && press(tab) && press(back) && beeps == 7 && model.place?.title == "合同")   // 在文件夹里不动
        #expect(up() && model.place?.title == "工作" && up() && model.place?.title == "个人")
        #expect(up() && beeps == 8 && model.place?.title == "个人")                              // 最外层
        #expect(said == ["合同", "工作", "个人"] && panel.firstResponder === editor)
    }
    @Test func 点底栏的按键与按下去一样() throws {
        let (panel, source, _) = try browsing(), model = panel.model; defer { panel.dismiss() }
        var said: [String] = [], beeps = 0; panel.say = { said.append($0) }; panel.beep = { beeps += 1 }
        let walk = try #require(panel.contentView as? NSHostingView<SearchView>).rootView.walk
        func shown() -> Offstage { Offstage(SearchView(model: model, field: NSTextField(), walk: walk) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model)) }
        var row = item("夹"); row.enter = place("合同", in: "个人"); source.update.last!(.finished([row]))
        try #require(shown().labeled("进入")).press(); #expect(model.place?.title == "合同")
        source.update.last!(.finished([item("文")])); try #require(shown().labeled("上一级")).press()
        #expect(model.place?.title == "个人" && said == ["合同", "个人"] && beeps == 0); walk(model.leaveFolder); #expect(beeps == 1)   // 已在最外层
        source.update.last!(.finished([item("文")])); try #require(shown().labeled("更多动作")).press(); #expect(model.isActionsOpen)
        model.edit(SearchEdit(text: "文") { _ in SearchOutcome(text: "") }, item("文").actions[0]); model.write("新名")
        try #require(shown().labeled("更多动作")).press(); #expect(model.page?.text == "新名" && panel.performKeyEquivalent(with: key(40, "k", .command)) && model.page?.text == "新名")
    }
    /// 进出以后底栏同一处换成了另一个按键：第二下不能退到别处，也不能多进一层。
    @Test func 双击底栏的按键_第二下不算() throws {
        /// 从队列里取出来的才算当前事件，界面靠它认连点。不分发，窗口不必上屏。
        func now(_ type: NSEvent.EventType, _ count: Int = 0) {
            let event = type == .applicationDefined ? NSEvent.otherEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)
                : NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: count, pressure: 1)
            NSApp.postEvent(event!, atStart: true); _ = NSApp.nextEvent(matching: .init(type: type), until: .distantPast, inMode: .default, dequeue: true)
        }
        let (panel, source, _) = try browsing(), model = panel.model; defer { panel.dismiss(); now(.applicationDefined) }
        func click(_ name: String, _ count: Int) throws {
            let list = Offstage(SearchView(model: model, field: NSTextField()) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model))
            now(.leftMouseUp, count); try #require(NSApp.currentEvent?.clickCount == count); try #require(list.labeled(name)).press()
        }
        var row = item("夹"), inner = item("里"); row.enter = place("合同", in: "个人"); inner.enter = place("里层", in: "个人", "合同")
        source.update.last!(.finished([row])); try click("进入", 1); #expect(model.place?.title == "合同")
        source.update.last!(.finished([item("文"), inner])); try click("上一级", 2); #expect(model.place?.title == "合同")
        model.move(1); try click("进入", 2); #expect(model.place?.title == "合同")
        model.move(-1); try click("上一级", 1); #expect(model.place?.title == "个人")
        source.update.last!(.finished([row])); try click("进入", 2); #expect(model.place?.title == "个人")
    }
    @Test func 退格先删字_再去筛选_最后才回上一级() throws {
        let (panel, source, editor) = try browsing(), model = panel.model; defer { panel.dismiss() }
        let filter = SearchToken(id: "pdf", source: "a", title: "PDF", symbol: "", value: "ext:pdf", isFilter: true)
        func delete() -> Bool { panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.deleteBackward(_:))) }
        model.rewrite("报", [filter, place("合同", in: "个人")])                                 // 位置总在最前
        #expect(model.tokens.map(\.title) == ["合同", "PDF"] && panel.field.stringValue == "报" && !delete())
        editor.deleteBackward(nil); #expect(model.query == "" && delete() && model.tokens.map(\.title) == ["合同"])
        model.type("报"); editor.setSelectedRange(NSRange(location: 0, length: 0)); #expect(!delete() && model.place?.title == "合同")   // 还有字，不走
        model.type(""); #expect(delete() && model.place?.title == "个人" && delete() && model.place?.title == "个人")   // 最外层就停住
        #expect(source.requests.last?.tokens.map(\.title) == ["个人"])
    }
    @Test func Esc回到进入前_再按才收起_先收动作层() throws {
        let (panel, source, editor) = try browsing(), model = panel.model
        func escape() { #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))) }
        editor.insertText("合同", replacementRange: NSRange(location: NSNotFound, length: 0))
        var row = item("夹"); row.enter = place("合同", in: "个人"); source.update.last!(.finished([item("1"), row])); model.move(1); model.enter()
        #expect(panel.field.stringValue.isEmpty && panel.field.placeholderAttributedString?.string == "")
        source.update.last!(.finished([item("文")])); model.toggleActions()
        escape(); #expect(!model.isActionsOpen && model.place != nil)
        escape(); #expect(panel.isOpen && panel.field.stringValue == "合同" && editor.selectedRange() == NSRange(location: 2, length: 0))
        source.update.last!(.finished([item("1"), row])); #expect(model.selection?.item == "夹")
        escape(); #expect(!panel.isOpen)
    }
    @Test func 组词时这些键都给输入法() throws {
        let (panel, source, editor) = try browsing(), model = panel.model; defer { panel.dismiss() }
        var row = item("夹"); row.enter = place("合同", in: "个人"); source.update.last!(.finished([row])); model.enter(); source.update.last!(.finished([row]))
        editor.setMarkedText("he", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.hasMarkedText())
        for selector in [#selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)), #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.cancelOperation(_:))] {
            #expect(!panel.control(panel.field, textView: editor, doCommandBy: selector))
        }
        _ = panel.performKeyEquivalent(with: key(126, "\u{F700}", .command)); #expect(model.place?.title == "合同" && editor.hasMarkedText())
    }
    // MARK: 按键在哪里有效（规格第 4 节那张表，一格一条）

    /// 一个文件，动作的键照规格；执行过的记在 `ran`。
    private final class Ran { var ids: [String] = [], named: [String] = [] }
    private func fileRow(_ ran: Ran) -> SearchResult {
        func action(_ id: String, _ key: KeyCombo? = nil, needsLayer: Bool = false) -> SearchResult.Action {
            .init(id: id, title: id, symbol: "doc", key: key, needsLayer: needsLayer, effect: .change { ran.ids.append(id); return SearchOutcome(text: "已\(id)") })
        }
        var row = file(action("打开"), .init(id: "预览", title: "预览", symbol: "eye", key: KeyCombo(49)) { Issue.record("面板自己看") }, action("在访达中显示", KeyCombo(36, .command)), action("复制文件", KeyCombo(8, .command)),
                       action("移到废纸篓", KeyCombo(51, .command), needsLayer: true),
                       .init(id: "改名", title: "改名…", symbol: "pencil", effect: .edit(SearchEdit(text: "报价单.pdf", selection: "报价单.pdf".startIndex..<"报价单.pdf".firstIndex(of: ".")!) { name in
                           ran.named.append(name); return SearchOutcome(text: "已改名")
                       })))
        row.title = "报价单.pdf"
        return row
    }
    private enum Place { case list, layer, filter, naming }
    /// 摆成表里的一列，搜索词是「报价」，光标在末尾。
    private func at(_ place: Place, _ ran: Ran) throws {
        try #require(panel.field.currentEditor() as? NSTextView).insertText("报价", replacementRange: NSRange(location: NSNotFound, length: 0))
        source.update.last!(.finished([fileRow(ran), item("2")]))
        if place == .naming { panel.perform(try #require(panel.model.selected?.item.actions.last)) } else if place != .list { panel.model.toggleActions() }
        if place == .filter { try #require(layerEditor).insertText("复制", replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }
    private var layerEditor: NSTextView? { panel.layerField.currentEditor() as? NSTextView }
    /// 按下一个键，与系统分发的次序一样：带 ⌘ 的先问窗口，没人要才当打字。返回面板有没有自己用掉。
    private func strike(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) -> Bool {
        if modifiers.contains(.command) { return panel.performKeyEquivalent(with: key(code, characters, modifiers)) }
        let editor = panel.firstResponder as? NSTextView, old = editor?.string
        panel.sendEvent(key(code, characters, modifiers))
        return editor?.string == old
    }
    private func enter() { _ = panel.control(panel.model.isActionsOpen ? panel.layerField : panel.field, textView: panel.firstResponder as! NSTextView, doCommandBy: #selector(NSResponder.insertNewline(_:))) }
    private func escape() { _ = panel.control(panel.model.isActionsOpen ? panel.layerField : panel.field, textView: panel.firstResponder as! NSTextView, doCommandBy: #selector(NSResponder.cancelOperation(_:))) }
    private func settled(_ ran: Ran, _ ids: [String]) async -> Bool { await eventually { ran.ids == ids && !panel.model.isWorking } }

    @Test func 回车_列表里做默认的_层里做选中的_打了字做筛出来的第一个_改名是提交() async throws {
        for (place, wanted) in [(Place.list, "打开"), (.layer, "打开"), (.filter, "复制文件")] {
            let ran = Ran(); panel.model.open(); try at(place, ran); enter(); #expect(await settled(ran, [wanted]), "\(place) \(ran.ids)")
        }
        let ran = Ran(); panel.model.open(); try at(.naming, ran)
        try #require(layerEditor).insertText("合同", replacementRange: NSRange(location: NSNotFound, length: 0)); enter()
        #expect(await eventually { ran.named == ["合同.pdf"] && !panel.model.isWorking } && ran.ids.isEmpty && panel.model.status == "已改名")
    }
    @Test func Esc_一层一层退_改名是放弃() throws {
        let ran = Ran()
        try at(.filter, ran); escape(); #expect(!panel.model.isActionsOpen && panel.model.query == "报价" && panel.field.currentEditor()?.selectedRange == NSRange(location: 2, length: 0))
        panel.model.toggleActions(); #expect(panel.model.page?.text == ""); panel.model.selectAction("改名"); enter(); #expect(!panel.model.page!.isMenu)
        escape(); #expect(panel.model.page?.isMenu == true); escape(); #expect(!panel.model.isActionsOpen && ran.named.isEmpty)
    }
    @Test func 空格_列表里是打字_预览开着时关掉它() throws {
        let ran = Ran(); try at(.list, ran)
        #expect(!strike(49, " ") && panel.field.stringValue == "报价 ")
        source.update.last!(.finished([fileRow(ran)])); panel.model.togglePreview(); #expect(panel.model.quickLook != nil)
        #expect(strike(49, " ") && panel.model.quickLook == nil && panel.field.stringValue == "报价 ")
    }
    @Test func 空格_层里没打字是预览() throws { try at(.layer, Ran()); #expect(strike(49, " ") && panel.model.quickLook != nil && panel.model.page?.text == "") }
    @Test func 空格_层里打了字就是打字() throws { try at(.filter, Ran()); #expect(!strike(49, " ") && panel.model.quickLook == nil && panel.model.page?.text == "复制 " && panel.model.actions.count == 1) }
    @Test func 空格_改名时能打进名称() throws { try at(.naming, Ran()); #expect(!strike(49, " ") && panel.model.quickLook == nil && panel.model.page?.text == " .pdf") }

    @Test func Cmd退格_列表里删到行首() async throws { let ran = Ran(); try at(.list, ran); #expect(!strike(51, "\u{7F}", .command)); try await nothing(ran) }
    @Test func Cmd退格_层里没打字是移到废纸篓_按住不放不接着删搜索词() async throws {
        let ran = Ran(); try at(.layer, ran)
        #expect(strike(51, "\u{7F}", .command)); #expect(await settled(ran, ["移到废纸篓"]))
        let held = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: true, keyCode: 51)!
        #expect(panel.performKeyEquivalent(with: held) && panel.field.stringValue == "报价" && panel.model.statusButton == nil && panel.model.status == "已移到废纸篓")
        #expect(!strike(51, "\u{7F}", .command))                                                  // 松开再按，就是删字了
    }
    @Test func Cmd退格_层里打了字是删到行首() async throws { let ran = Ran(); try at(.filter, ran); #expect(!strike(51, "\u{7F}", .command)); try await nothing(ran) }
    @Test func Cmd退格_改名时不动文件() async throws { let ran = Ran(); try at(.naming, ran); #expect(!strike(51, "\u{7F}", .command)); try await nothing(ran) }
    private func nothing(_ ran: Ran) async throws { try await Task.sleep(for: .milliseconds(20)); #expect(ran.ids.isEmpty && ran.named.isEmpty) }

    @Test func CmdC_列表里没选中字复制文件_选中了就让给输入框() async throws {
        let ran = Ran(); try at(.list, ran)
        panel.field.currentEditor()?.selectedRange = NSRange(location: 0, length: 1); #expect(!strike(8, "c", .command)); try await nothing(ran)
        panel.field.currentEditor()?.selectedRange = NSRange(location: 1, length: 0); #expect(strike(8, "c", .command)); #expect(await settled(ran, ["复制文件"]))
    }
    @Test func CmdC_层里没打字复制文件_不管搜索词是不是选中的() async throws {
        let ran = Ran(); try at(.list, ran); panel.field.currentEditor()?.selectedRange = NSRange(location: 0, length: 2); panel.model.toggleActions()
        #expect(strike(8, "c", .command)); #expect(await settled(ran, ["复制文件"]))
    }
    @Test func CmdC_层里打了字同列表() async throws {
        let ran = Ran(); try at(.filter, ran)
        layerEditor?.setSelectedRange(NSRange(location: 0, length: 2)); #expect(!strike(8, "c", .command)); try await nothing(ran)
        layerEditor?.setSelectedRange(NSRange(location: 2, length: 0)); #expect(strike(8, "c", .command)); #expect(await settled(ran, ["复制文件"]))
    }
    @Test func CmdC_改名时复制字() async throws {
        let ran = Ran(); try at(.naming, ran); #expect(layerEditor?.selectedRange() == NSRange(location: 0, length: 3))   // 后缀不选
        #expect(!strike(8, "c", .command)); layerEditor?.setSelectedRange(NSRange(location: 0, length: 0)); #expect(!strike(8, "c", .command)); try await nothing(ran)
    }
    @Test func 其他动作键_列表与层里都有效_改名时无效() async throws {
        for place in [Place.list, .layer, .filter] { let ran = Ran(); panel.model.open(); try at(place, ran); #expect(strike(36, "\r", .command)); #expect(await settled(ran, ["在访达中显示"]), "\(place)") }
        let ran = Ran(); panel.model.open(); try at(.naming, ran); #expect(!strike(36, "\r", .command) && !strike(16, "y", .command) && panel.model.quickLook == nil); try await nothing(ran)
    }
    // MARK: 右键菜单里写的键（规格 context-menu 第 2 节那张表）

    /// 各动作后面写的键，没写的为空。照菜单项本身读，不是照动作读。
    private func written(_ menu: NSMenu) -> [String: String] {
        let marks: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")], names = ["\r": "⏎", "\u{F701}": "↓", "\u{F700}": "↑"]
        return Dictionary(uniqueKeysWithValues: menu.items.filter { !$0.isSeparatorItem }.map { item in
            (item.title, item.keyEquivalent.isEmpty ? "" : marks.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined() + (names[item.keyEquivalent] ?? item.keyEquivalent.uppercased()))
        })
    }
    /// 右键第几行得到的菜单，不弹出来。
    private func menu(_ row: Int) async throws -> NSMenu {
        let view = await panel.rowMenuViews(count: panel.model.rows.count)[row]
        var menu: NSMenu?; view.pop = { found, _, _ in menu = found }
        view.rightMouseDown(with: NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        return try #require(menu)
    }
    /// 表里的每一行，键照文件来源与应用来源写的。
    private func fullRow(_ ran: Ran, _ id: String = "1") -> SearchResult {
        func action(_ title: String, _ key: KeyCombo? = nil, needsLayer: Bool = false) -> SearchResult.Action {
            .init(id: title, title: title, symbol: "doc", key: key, needsLayer: needsLayer, effect: .change { ran.ids.append(id + title); return SearchOutcome(text: "已做") })
        }
        var row = file(action("打开"), .init(id: "进入文件夹", title: "进入文件夹", symbol: "", key: KeyCombo(125, .command), effect: .rewrite(text: "", tokens: [SearchToken(id: "夹", source: "a", title: "合同", symbol: "", value: "dir:夹")])),
                       .init(id: "预览", title: "预览", symbol: "eye", key: KeyCombo(49)) { Issue.record("面板自己看") }, action("打开方式", KeyCombo(31, .command)), action("在访达中显示", KeyCombo(36, .command)),
                       action("看所在的文件夹", KeyCombo(126, .command)), action("在终端打开", KeyCombo(17, [.option, .command])), action("复制文件", KeyCombo(8, .command)), action("复制路径", KeyCombo(8, [.option, .command])),
                       action("移到废纸篓", KeyCombo(51, .command), needsLayer: true), action("退出", KeyCombo(12, [.shift, .command]), needsLayer: true))
        row.id = id; row.enter = SearchToken(id: "夹", source: "a", title: "合同", symbol: "folder", value: "dir:夹", trail: [])
        return row
    }
    @Test func 菜单只写列表里按得动的键() async throws {
        let ran = Ran(); panel.model.type("报价"); source.update.last!(.finished([fullRow(ran), item("2")]))
        #expect(written(try await menu(0)) == ["打开": "", "进入文件夹": "⌘↓", "预览": "", "打开方式": "⌘O", "在访达中显示": "⌘⏎", "看所在的文件夹": "⌘↑", "在终端打开": "⌥⌘T", "复制文件": "⌘C", "复制路径": "⌥⌘C", "移到废纸篓": "", "退出": ""])
        // 写了的按下去真的做那一件，没写的什么也不做。
        for action in fullRow(ran).actions {
            guard let key = action.key, action.id != "进入文件夹" else { continue }
            #expect(panel.model.action(for: key)?.id == (panel.model.menuKey(of: action, on: panel.model.selected!) == nil ? nil : action.id), "\(action.id)")
        }
        #expect(strike(125, "\u{F701}", .command) && panel.model.place?.title == "合同")
    }
    @Test func 进不去的不写进入的键_两个动作抢一个键只写按得到的() async throws {
        let ran = Ran(); var row = fullRow(ran); row.enter = nil; row.actions.append(.init(id: "后来的", title: "后来的", symbol: "", key: KeyCombo(8, .command)) {})
        panel.model.type("报价"); source.update.last!(.finished([row]))
        let keys = written(try await menu(0)); #expect(keys["进入文件夹"] == "" && keys["复制文件"] == "⌘C" && keys["后来的"] == "")
    }
    @Test func 菜单关着时按一次只执行一次_对着右键选中的那一行() async throws {
        let ran = Ran(); panel.model.type("报价"); source.update.last!(.finished([fullRow(ran), fullRow(ran, "2"), fullRow(ran, "3")]))
        for row in [0, 2, 1] { _ = try await menu(row) }                                          // 三份菜单都造过了，键也不能多生效
        #expect(!strike(51, "\u{7F}", .command) && !strike(12, "q", [.shift, .command])); try await nothing(ran)   // 菜单里没写的
        #expect(strike(8, "c", [.option, .command])); #expect(await settled(ran, ["2复制路径"])); try await Task.sleep(for: .milliseconds(20)); #expect(ran.ids == ["2复制路径"])
    }
    @Test func 右键过以后_输入框选中字时CmdC仍复制字_CmdZ仍撤销打字() async throws {
        let ran = Ran(); try at(.list, ran); _ = try await menu(0)
        panel.field.currentEditor()?.selectedRange = NSRange(location: 0, length: 1); #expect(!strike(8, "c", .command) && !strike(6, "z", .command)); try await nothing(ran)
        panel.field.currentEditor()?.selectedRange = NSRange(location: 1, length: 0); #expect(strike(8, "c", .command)); #expect(await settled(ran, ["复制文件"]))
    }
    /// 照真键盘造事件，只造不发。
    @Test func 菜单开着时按写出来的键_等于点那一项() async throws {
        func typed(_ code: UInt16, _ flags: CGEventFlags) throws -> NSEvent {
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)); event.flags = flags
            return try #require(NSEvent(cgEvent: event))
        }
        for (code, flags, title) in [(8, [.maskAlternate, .maskCommand], "复制路径"), (8, .maskCommand, "复制文件"), (36, .maskCommand, "在访达中显示"), (126, [.maskCommand, .maskSecondaryFn, .maskNumericPad], "看所在的文件夹")] as [(UInt16, CGEventFlags, String)] {
            let ran = Ran(); panel.model.open(); panel.model.type("报价"); source.update.last!(.finished([item("1"), fullRow(ran, "2")]))
            #expect(try await menu(1).performKeyEquivalent(with: typed(code, flags)), "\(title)"); #expect(await settled(ran, ["2\(title)"]), "\(title) \(ran.ids)")
        }
        let ran = Ran(); panel.model.open(); panel.model.type("报价"); source.update.last!(.finished([item("1"), fullRow(ran, "2")]))
        #expect(try await !menu(1).performKeyEquivalent(with: typed(51, .maskCommand))); try await nothing(ran)
    }

    /// 列表里有效的那一格在上面各条。
    @Test func 数字_换组_Tab_控制Tab_在层里与改名时都不起作用_也不打进去() async throws {
        for place in [Place.layer, .filter, .naming] {
            let ran = Ran(); panel.model.open(); try at(place, ran); let old = (panel.model.page?.id, panel.model.page?.text, panel.model.selection)
            #expect(strike(19, "2", .command) && strike(125, "\u{F701}", .option) && strike(126, "\u{F700}", .option) && strike(48, "\t", .control))
            for selector in [#selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:))] { #expect(panel.control(panel.layerField, textView: try #require(layerEditor), doCommandBy: selector)) }
            #expect(old == (panel.model.page?.id, panel.model.page?.text, panel.model.selection) && panel.model.mode == .all && panel.model.place == nil, "\(place)"); try await nothing(ran)
        }
    }
    // MARK: 按钮、卡片与撤销只用键盘

    private func command(_ selector: Selector) { _ = panel.control(panel.field, textView: panel.field.currentEditor() as! NSTextView, doCommandBy: selector) }
    private func down(_ count: Int = 1) { for _ in 0..<count { command(#selector(NSResponder.moveDown(_:))) } }
    private func write(_ text: String) { (panel.field.currentEditor() as! NSTextView).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }

    /// 第一次用：从写词到选好文件夹开始收录，一次鼠标也不碰。
    @Test func 选目录的卡从头到尾只用键盘() async throws {
        var said: [String] = [], beeps = 0, ran: [String] = [], isOn = ["桌面": true, "文稿": true]; panel.say = { said.append($0) }; panel.beep = { beeps += 1 }
        func fill(isDone: Bool = false) {
            func act(_ id: String) -> SearchResult.Action { .init(id: id, title: id, symbol: "folder", staysOpen: true, effect: .run { ran.append(id) }) }
            let card = SearchNotice(id: "卡", text: "选几个文件夹，就能按名称找文件\n只记文件名", button: act("开始"), options: ["桌面", "文稿"].map { name in SearchControl(id: name, title: name, isOn: isOn[name]!) { isOn[name]!.toggle() } }, moreButtons: [act("不用"), act("选其他…")])
            source.update.last!(SearchBatch(items: [item("1") { ran.append("应用") }], isFinal: true, notices: isDone ? [] : [card]))
        }
        write("报价"); fill()
        #expect(!strike(49, " ") && panel.field.stringValue == "报价 "); fill()                       // 停在结果行上，空格是打字
        down(); #expect(said == ["选几个文件夹，就能按名称找文件，桌面，已勾选"])
        #expect(strike(49, " ") && isOn["桌面"] == false && said.last == "桌面，未勾选" && panel.field.stringValue == "报价 ")
        let held = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: true, keyCode: 49)!
        panel.sendEvent(held); #expect(isOn["桌面"] == false)                                      // 按住不放只算一次
        fill(); enter(); #expect(beeps == 1 && ran.isEmpty)   // 勾选项上回车不开始
        down(2); #expect(said.last == "选其他…，按钮"); enter(); #expect(await eventually { ran == ["选其他…"] })
        fill(); #expect(panel.model.focus == .button("a/卡", "选其他…")); down(2); enter(); #expect(await eventually { ran == ["选其他…", "开始"] })
        fill(isDone: true); #expect(panel.model.selection?.item == "1" && isOn == ["桌面": false, "文稿": true] && panel.firstResponder === panel.field.currentEditor())
    }
    /// 选目录后系统一个个问：面板与词都留着，用户走开了才收。
    private func ask(_ body: @escaping @MainActor () async -> Void) -> SearchResult.Action { .init(id: "开始", title: "开始", symbol: "checkmark", staysOpen: true, effect: .run { await body() }, asksSystem: true) }
    /// 打开着、写了「报价」的面板，鼠标是假的。
    private func asking() throws -> (panel: SearchPanel, mouse: FakeMouse) {
        let mouse = FakeMouse(), panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), mouse: mouse, target: { nil }, ask: { _ in .cancel })
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field)
        try #require(panel.field.currentEditor() as? NSTextView).insertText("报价", replacementRange: NSRange(location: NSNotFound, length: 0))
        return (panel, mouse)
    }
    @Test func 等授权时失去键盘不收_连着几次_答完拿回键盘() async throws {
        let (panel, _) = try asking(); defer { panel.dismiss() }
        var isDone = false, regained = 0, tell: ((SearchPanel.FrontApp) -> Void)?; panel.regain = { regained += 1 }
        panel.watchSwitches = { body in tell = body; body(.init(id: 7, isOurs: false, isRegular: true)); return Subscription { tell = nil } }
        panel.run(ask { while !isDone { try? await Task.sleep(for: .milliseconds(1)) } })
        for _ in 0..<3 {
            panel.resignKey(); tell?(.init(id: 9, isOurs: false, isRegular: false)); #expect(panel.isOpen && panel.model.query == "报价")   // 授权窗
            tell?(.init(id: 7, isOurs: false, isRegular: true)); panel.becomeKey(); #expect(panel.isOpen && panel.field.stringValue == "报价")   // 关掉后前台还给原来的
        }
        panel.resignKey(); #expect(regained == 0); isDone = true
        #expect(await eventually { regained == 1 } && panel.isOpen && panel.model.query == "报价" && tell == nil)
        panel.resignKey(); #expect(!panel.isOpen)   // 之后照常
    }
    @Test(arguments: ["换到别的应用", "点了原来的应用", "鼠标按着失去键盘"]) func 等授权时走开就收起_照样加完(way: String) async throws {
        let (panel, mouse) = try asking(); defer { panel.dismiss() }
        var isGoing = false, isDone = false, regained = 0, tell: ((SearchPanel.FrontApp) -> Void)?; panel.regain = { regained += 1 }
        panel.watchSwitches = { body in tell = body; body(.init(id: 7, isOurs: false, isRegular: true)); return Subscription { tell = nil } }
        panel.run(ask { while !isGoing { try? await Task.sleep(for: .milliseconds(1)) }; isDone = true })
        switch way {
        case "换到别的应用": panel.resignKey(); #expect(panel.isOpen); tell?(.init(id: 8, isOurs: false, isRegular: true))
        case "点了原来的应用": panel.resignKey(); tell?(.init(id: 9, isOurs: false, isRegular: false)); mouse.isDown = true; tell?(.init(id: 7, isOurs: false, isRegular: true))
        default: mouse.isDown = true; panel.resignKey(); mouse.release()
        }
        #expect(!panel.isOpen && tell == nil); isGoing = true; #expect(await eventually { isDone }); try? await Task.sleep(for: .milliseconds(20)); #expect(regained == 0 && !panel.isOpen)
    }
    /// 选好文件夹后键盘先回到面板，授权窗再把它拿走，`FocusKeeper` 趁机把前台还给原来的应用。
    @Test func 就地选文件夹后接着问授权_面板还在_没加上的写在底栏() async throws {
        let (panel, _) = try asking(); defer { panel.dismiss() }
        var step = 0, regained = 0, tell: ((SearchPanel.FrontApp) -> Void)?, front: ((Bool) -> Void)?; panel.regain = { regained += 1 }
        panel.watchFront = { front = $0; return Subscription { front = nil } }
        panel.watchSwitches = { body in tell = body; body(.init(id: 7, isOurs: false, isRegular: true)); return Subscription { tell = nil } }
        func arrive(_ id: pid_t, isOurs: Bool = false, isRegular: Bool = true) { front?(isOurs); tell?(.init(id: id, isOurs: isOurs, isRegular: isRegular)) }
        panel.run(.init(id: "add", title: "添加目录…", symbol: "folder", failureTitle: "没有添加", staysOpen: true, opensWindow: true, effect: .run { () throws(ActionError) in
            while step == 0 { try? await Task.sleep(for: .milliseconds(1)) }; throw .failed(.file, "「归档盘」读不了")
        }, asksSystem: true))
        arrive(1, isOurs: true); panel.resignKey(); #expect(panel.isOpen); panel.becomeKey()
        panel.resignKey(); arrive(7); #expect(panel.isOpen && panel.model.query == "报价"); step = 1
        #expect(await eventually { regained == 1 } && panel.isOpen && panel.model.status == "没有添加：「归档盘」读不了")
    }
    /// 刚打开时的卡：在最上面，选中的是命令，回车不会碰到它；晚到时也不换选中。
    @Test func 刚打开的卡在最上面_晚到也不换选中_写了字照旧在组末() throws {
        let commands = ManualSource("命令"), files = BlankSource()
        let model = SearchModel(center: CommandRouter.stub(), sources: [commands, files], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        let card = SearchNotice(id: "卡", text: "选几个文件夹\n说明", button: ask {}, category: .files, options: [SearchControl(id: "a", title: "整个个人文件夹", isOn: true) {}])
        func command(_ id: String) -> SearchResult { var row = item(id); row.category = .commands; return row }
        model.open(); #expect(files.requests.count == 1)
        commands.update.last!(.finished([command("一"), command("二")])); files.update.last!(SearchBatch(items: [], isFinal: false))
        #expect(!model.isLoading && model.status == nil && model.selection?.item == "一" && model.blocks.allSatisfy { $0.title == nil }); let bare = SearchLayout.content(of: model)
        files.update.last!(SearchBatch(items: [], isFinal: true, notices: [card]))
        #expect(model.blocks.map(\.id) == [.strip("文件/卡"), .row(.init(source: "命令", item: "一")), .row(.init(source: "命令", item: "二"))] && model.blocks.allSatisfy { $0.title == nil })
        #expect(model.selection?.item == "一" && model.focus == nil && SearchLayout.content(of: model) == bare + SearchLayout.card(model.strips[0], in: SearchLayout.width - 16).height + 4)
        model.move(-1); #expect(model.focus == .button("文件/卡", "开始")); model.move(-1); #expect(model.focus == .option("文件/卡", "a")); model.move(2); #expect(model.selection?.item == "一" && model.focus == nil)   // 往上就走得到
        files.update.last!(.finished([])); #expect(model.strips.isEmpty && model.selection?.item == "一")   // 系统搜索开了，撤下
        model.type("报"); files.update.last!(SearchBatch(items: [], isFinal: true, notices: [card])); commands.update.last!(.finished([command("一")]))
        #expect(model.blocks.last?.id == .strip("文件/卡"))
    }
    @Test func 没有结果时回车按第一个按钮_上下键换到别的_空格仍是打字() async {
        var ran: [String] = [], beeps = 0; panel.beep = { beeps += 1 }
        func act(_ id: String) -> SearchResult.Action { .init(id: id, title: id, symbol: "folder", staysOpen: true, effect: .run { ran.append(id) }) }
        write("词"); enter(); #expect(beeps == 1)                                                   // 还在查
        let none = SearchBatch(items: [], isFinal: true, emptyActions: [act("换个目录…"), act("看不查找的规则")])
        source.update.last!(none); enter(); #expect(await eventually { ran == ["换个目录…"] })
        source.update.last!(none); down(); enter(); #expect(await eventually { ran == ["换个目录…", "看不查找的规则"] })
        source.update.last!(none); #expect(!strike(49, " ") && panel.field.stringValue == "词 ")
    }
    @Test func 停着的按钮与勾选项有一圈框_也标成选中() async throws {
        let model = panel.model, card = SearchNotice(id: "卡", text: "选几个文件夹", button: .init(id: "开始", title: "开始", symbol: "", run: {}), options: [SearchControl(id: "桌面", title: "桌面", isOn: true) {}], moreButtons: [.init(id: "不用", title: "不用", symbol: "", run: {})])
        model.type("词")
        source.update.last!(SearchBatch(items: [item("1")], isFinal: true, notices: [card]))
        /// 控件外面那一圈里有没有焦点框的颜色。
        func isRinged(_ name: String) throws -> Bool {
            let shown = Offstage(SearchView(model: model, field: NSTextField()) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model)), whole = shown.view.bounds
            let area = try #require(shown.labeled(name)).frame, image = try #require(shown.view.bitmapImageRepForCachingDisplay(in: whole)); shown.view.cacheDisplay(in: whole, to: image)
            let scale = CGFloat(image.pixelsWide) / whole.width, color = try #require(image.colorAt(x: Int((area.minX - 1.5) * scale), y: Int(area.midY * scale))?.usingColorSpace(.sRGB))
            return color.blueComponent - color.redComponent > 0.15
        }
        let names = ["桌面", "不用", "开始"]
        func marked() -> [String] { let shown = Offstage(SearchView(model: model, field: NSTextField()) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model)); return names.filter { shown.labeled($0)?.isSelected == true } }
        #expect(marked().isEmpty)
        for name in names {
            #expect(try !isRinged(name), "\(name)"); model.move(1); #expect(try isRinged(name) && marked() == [name], "\(name)")
        }
    }
    @Test func 回车归了按钮时_念完条数接着念是哪一个_自己走到的不重念() async {
        var said: [String] = []; panel.say = { said.append($0) }; panel.pause = .zero
        func act(_ id: String) -> SearchResult.Action { .init(id: id, title: id, symbol: "", run: {}) }
        let card = SearchNotice(id: "卡", text: "选几个文件夹，就能按名称找文件\n只记文件名", button: act("开始"), options: [SearchControl(id: "桌面", title: "桌面", isOn: true) {}], moreButtons: [act("不用")])
        func hears(_ text: String, _ batch: SearchBatch) async { said = []; write("词"); source.update.last!(batch); #expect(await eventually { !said.isEmpty } && said == [text]) }
        await hears("选几个文件夹，就能按名称找文件，开始，按钮", SearchBatch(items: [], isFinal: true, notices: [card]))
        command(#selector(NSResponder.moveUp(_:))); #expect(said.last == "不用，按钮")                  // 那句话刚念过
        var off = item("1"); off.unavailable = "没有开启"; off.category = .commands
        await hears("命令 1 项，选几个文件夹，就能按名称找文件，开始，按钮", SearchBatch(items: [off], isFinal: true, notices: [card]))
        await hears("没有结果，换个目录…，按钮", SearchBatch(items: [], isFinal: true, emptyActions: [act("换个目录…")]))
        await hears("没有结果，清除输入，按钮", .finished([]))
        await hears("重试a，按钮", .failed(.stale))
        var on = off; on.unavailable = nil; await hears("命令 1 项", SearchBatch(items: [on], isFinal: true, notices: [card]))
    }
    @Test func 选文件夹时取消了_卡过后自己撤下_回车不落到第一条结果上() async {
        var ran: [String] = [], beeps = 0; panel.beep = { beeps += 1 }
        let pick = SearchResult.Action(id: "选其他…", title: "选其他…", symbol: "", staysOpen: true, effect: .run { () throws(ActionError) in ran.append("选"); throw .cancelled })
        write("词"); source.update.last!(SearchBatch(items: [item("1") { ran.append("应用") }], isFinal: true, notices: [SearchNotice(id: "卡", text: "选几个文件夹", moreButtons: [pick])]))
        down(); enter(); #expect(await eventually { ran == ["选"] }); for _ in 0..<20 { await Task.yield() }
        source.update.last!(.finished([item("1") { ran.append("应用") }])); #expect(panel.model.selection == nil && panel.model.unavailable != nil)
        enter(); #expect(beeps == 1); down(); #expect(panel.model.selection?.item == "1" && ran == ["选"])
    }
    @Test func CmdZ_有打过的字就撤销打字_没有才按底栏的撤销_改名时只管字() async throws {
        var undone = 0
        func done() async throws {
            var row = item("1"); row.actions = [.init(id: "移走", title: "移走", symbol: "", effect: .change { SearchOutcome(text: "已移走") { undone += 1 } })]
            var other = fileRow(Ran()); other.id = "2"
            source.update.last!(.finished([row, other])); panel.model.select(panel.model.rows[0].id); panel.perform(row.actions[0]); #expect(await eventually { panel.model.statusButton == .undo })
        }
        write("报价"); #expect(!strike(6, "z", .command))                                              // 底栏没有「撤销」
        try await done(); #expect(!strike(6, "z", .command) && undone == 0)                          // 刚打的字还能撤销，归输入框
        panel.model.select(panel.model.rows[1].id); panel.model.toggleActions(); panel.model.closeActions()   // 开过动作层，打字的记录就断了
        let held = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: true, keyCode: 6)!
        _ = panel.performKeyEquivalent(with: held); #expect(undone == 0 && panel.model.statusButton == .undo)   // 按住撤字的，撤完不接着撤文件
        panel.perform(try #require(panel.model.selected?.item.actions.last)); #expect(panel.model.page?.isMenu == false && !strike(6, "z", .command) && undone == 0)
        escape(); #expect(strike(6, "z", .command)); #expect(await eventually { undone == 1 && !panel.model.isWorking } && panel.model.statusButton == nil && panel.field.stringValue == "报价")
        #expect(!strike(6, "z", .command) && undone == 1)
    }
    @Test func 换个目录后按Esc回到原来的词_再按才收起() throws {
        let (panel, source, editor) = try browsing(), model = panel.model
        func escape() { #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))) }
        editor.insertText("报价", replacementRange: NSRange(location: NSNotFound, length: 0))
        let pick = SearchToken(id: "1", source: "a", title: "选目录", symbol: "folder", value: "pick:报价")
        source.update.last!(SearchBatch(items: [], isFinal: true, emptyActions: [.init(id: "choose", title: "换个目录…", symbol: "folder", effect: .rewrite(text: "", tokens: [pick]))]))
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) && model.tokens == [pick] && panel.field.stringValue.isEmpty)
        escape(); #expect(panel.isOpen && panel.field.stringValue == "报价" && model.tokens.isEmpty && source.requests.last?.text == "报价")
        escape(); #expect(!panel.isOpen)
    }
    // MARK: 看所在的文件夹

    /// 照文件来源给的样子：名称是路径最后一段，⌘↑ 的键浏览时不带。
    private func found(_ path: String, hasKey: Bool = true, isDeeper: Bool = false) -> SearchResult {
        var row = item(path)
        row.quickLook = URL(filePath: path); row.isDeeper = isDeeper
        row.container = Finder.place((path as NSString).deletingLastPathComponent)
        row.actions.append(.init(id: "container", title: "看所在的文件夹", symbol: "folder", key: hasKey ? KeyCombo(126, .command) : nil, effect: .rewrite(text: "", tokens: [row.container!])))
        return row
    }
    private func folders() throws -> (panel: SearchPanel, source: ManualSource, up: () -> Void, escape: () -> Void) {
        let source = ManualSource("files", understandsTokens: true), panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.layoutIfNeeded(); panel.makeFirstResponder(panel.field)
        panel.say = { _ in }; panel.beep = { Issue.record("不该响提示音") }
        panel.model.open()
        let editor = try #require(panel.field.currentEditor() as? NSTextView), event = key(126, "\u{F700}", .command)
        return (panel, source, { #expect(panel.performKeyEquivalent(with: event)) },
                { #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))) })
    }
    @Test func 搜到更深处的文件_按Cmd上进到它那一层_还选中它_按Esc回到原来的搜索与选中() throws {
        let (panel, source, up, escape) = try folders(), model = panel.model
        model.type("票")
        source.update.last!(.finished([found("/甲/一票"), found("/甲/乙/丙/票")]))
        model.move(1)
        #expect(model.selection?.item == "/甲/乙/丙/票")
        up()
        #expect(model.place?.value == "/甲/乙/丙" && model.query == "" && model.selection == nil)
        source.update.last!(.partial([found("/甲/乙/丙/别的", hasKey: false), found("/甲/乙/丙/票", hasKey: false)]))
        #expect(model.selection?.item == "/甲/乙/丙/票")
        escape()
        #expect(model.place == nil && model.query == "票")
        source.update.last!(.finished([found("/甲/一票"), found("/甲/乙/丙/票")]))
        #expect(model.selection?.item == "/甲/乙/丙/票")
    }
    @Test func 浏览中选中更深处的文件_按Cmd上去的是上一级() throws {
        let (panel, source, up, _) = try folders(), model = panel.model
        model.rewrite("", [Finder.place("/甲/乙")])
        source.update.last!(.finished([found("/甲/乙/丙/丁/票", hasKey: false, isDeeper: true)]))
        #expect(model.selection?.item == "/甲/乙/丙/丁/票" && model.action(for: KeyCombo(126, .command)) == nil)
        up()
        #expect(model.place?.value == "/甲")
    }
    @Test func 浏览中加一个筛选不是看所在的文件夹_第一批没有原来那一行也当场选第一行() throws {
        let (panel, source, _, _) = try folders(), model = panel.model, here = Finder.place("/合同")
        model.rewrite("", [here])
        source.update.last!(.finished([found("/合同/a.pdf", hasKey: false)]))
        #expect(model.selection?.item == "/合同/a.pdf")
        model.rewrite("", [here, SearchToken(id: "f", source: "files", title: "图片", symbol: "", value: "kind:image", isFilter: true)])
        source.update.last!(.partial([found("/合同/b.png", hasKey: false), found("/合同/c.png", hasKey: false)]))
        #expect(model.selection?.item == "/合同/b.png")
    }
    @Test func 进去以后那一层换了挂载点_仍选中原来那一项_更深处同名的不算() throws {
        let (panel, source, up, _) = try folders(), model = panel.model
        model.type("票")
        source.update.last!(.finished([found("/甲/票")]))
        up()
        var batch = SearchBatch.partial([found("/甲 1/别的", hasKey: false), found("/甲 1/乙/票", hasKey: false, isDeeper: true), found("/甲 1/票", hasKey: false)])
        batch.place = Finder.place("/甲 1")
        source.update.last!(batch)
        #expect(model.place?.value == "/甲 1" && model.selection?.item == "/甲 1/票")
    }

    // MARK: 算式

    @Test func 逐字打算式当场出结果_斜杠不变标签_浏览时照旧往下走_回车复制() async throws {
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let panel = SearchPanel(center: CommandRouter.stub(Lifter.self), sources: [MathSource { board }], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field); defer { panel.dismiss() }
        let model = panel.model, editor = try #require(panel.field.currentEditor() as? NSTextView)
        /// 每打一个字后列着的那一行，没有是空的。
        func type(_ text: String) -> [String] {
            text.map { character in
                editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
                return model.rows.first?.item.title ?? ""
            }
        }
        #expect(type("1280/4") == ["", "", "", "", "", "320"] && model.tokens.isEmpty && panel.field.stringValue == "1280/4")
        model.clear(); #expect(type("3/4=") == ["", "", "", "0.75"] && model.tokens.isEmpty)
        model.clear(); #expect(type("２０２６／１２") == Array(repeating: "", count: 7) && model.tokens.isEmpty)
        // 接着写成了别的，就照旧是文件夹。
        #expect(type(" 合") == ["", ""] && model.tokens.map(\.title) == ["２０２６"] && model.query == "１２ 合")
        model.clear(); _ = type("合同/报价"); #expect(model.tokens.map(\.title) == ["合同"] && model.query == "报价")
        model.clear(); _ = type("/1/2"); #expect(model.place?.title == "1" && model.query == "2")
        _ = type("026/12"); #expect(model.place?.value == "at:/1/2026" && model.query == "12" && model.rows.isEmpty)
        model.clear(); #expect(type("1280*0.85").last == "1,088" && model.selection?.source == MathSource.id)
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(await eventually { board.string(forType: .string) == "1088" } && !panel.isOpen)
    }
    // MARK: 网址与搜网页

    @Test func 逐字打网址出打开那一行_不冒标签_没有结果时回车不开浏览器_走到搜网页才开() async throws {
        final class Browser { var opened: [String] = [] }
        let browser = Browser(), folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let app = Composition(defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, openWeb: { browser.opened.append($0.absoluteString); return true }, registrations: [], plugins: [])
        let panel = SearchPanel(center: CommandRouter.stub(Lifter.self), sources: [WebSource(app.webSearch)], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field); defer { panel.dismiss() }
        let model = panel.model, editor = try #require(panel.field.currentEditor() as? NSTextView)
        func type(_ text: String) { text.forEach { editor.insertText(String($0), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
        func press(_ command: Selector) { #expect(panel.control(panel.field, textView: editor, doCommandBy: command)) }
        for text in ["example.com/help", "https://example.com"] {
            model.clear(); type(text)
            #expect(model.rows.map(\.item.title) == ["打开 \(text)"] && model.tokens.isEmpty && panel.field.stringValue == text)
        }
        model.clear(); type("合同/报价"); #expect(model.tokens.map(\.title) == ["合同"] && model.query == "报价")
        // 没有结果时只有「清除输入」和「搜网页」：回车是前者。
        model.clear(); type("对比"); #expect(model.isEmptyResult && model.stops.count == 2)
        press(#selector(NSResponder.insertNewline(_:)))
        #expect(model.query.isEmpty && panel.isOpen)
        type("对比"); press(#selector(NSResponder.moveDown(_:)))
        #expect(model.focus.flatMap(model.button(at:))?.title == "搜网页" && browser.opened.isEmpty)
        press(#selector(NSResponder.insertNewline(_:)))
        #expect(await eventually { browser.opened == ["https://www.bing.com/search?q=%E5%AF%B9%E6%AF%94"] } && !panel.isOpen)
    }
    @Test func 不提标签_文件来源认出的条件一样() {
        for text in ["2026/12", "3/4=", "１/２", "2026/", "1/2/3 ", "example.com/help"] {
            let lifted = FileQuery.lift(text)
            #expect(WholeInput.isWhole(text) && lifted != nil && FileQuery(SearchRequest(session: UUID(), text: text)) == FileQuery(SearchRequest(session: UUID(), text: lifted!.rest, tokens: lifted!.tokens)), "\(text)")
        }
    }
    @Test func 套件在后台放掉_面板留到主线程才拆() {
        #expect(isReleasedOnMain { let suite = 搜索面板的按键(); return (suite, suite.panel) })
    }
    @Test func 指针顶在副屏上沿也认得出那块屏() {
        #expect(SearchPanel.index(of: CGPoint(x: 2000, y: 900), in: [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1440, height: 900)]) == 1)
    }
}

@MainActor @Suite struct 搜索面板的图标与缩略图 {
    /// 手动放行的取图。
    @MainActor private final class Loader {
        var asked: [URL] = [], isOpen = false
        func load(_ file: URL) async -> NSImage? {
            asked.append(file)
            while !isOpen { await Task.yield() }
            return NSImage(size: CGSize(width: 1, height: 1))
        }
    }
    private let icons = Loader(), previews = Loader(), images: SearchImages
    init() { images = SearchImages(icon: { [icons] in await icons.load($0) }, preview: { [previews] in await previews.load($0) }) }
    private func url(_ name: String) -> URL { URL(filePath: "/不存在/\(name)") }

    @Test func 收起后没有缓存_在途的回来也不存() async {
        let model = SearchModel(center: CommandRouter.stub(), sources: [], images: images)
        model.open(); images.needIcon(url("1")); images.needIcon(url("1")); images.needThumbnail(url("1"))
        #expect(await eventually { icons.asked.count == 1 && previews.asked.count == 1 } && !images.isIdle)
        model.close(); #expect(images.isIdle)
        icons.isOpen = true; previews.isOpen = true
        for _ in 0..<20 { await Task.yield() }
        #expect(images.icons.isEmpty && images.thumbnail == nil)
        model.open(); images.needIcon(url("2")); images.needThumbnail(url("2"))
        #expect(await eventually { images.isIdle } && images.icons.count == 1 && images.thumbnail?.file == url("2"))
        model.close(); #expect(images.icons.isEmpty && images.thumbnail == nil)
    }
    @Test func 缩略图只留选中的那一张() async {
        images.needThumbnail(url("1")); images.needThumbnail(url("2"))
        previews.isOpen = true
        #expect(await eventually { images.isIdle } && images.thumbnail?.file == url("2"))
        images.needThumbnail(url("3")); #expect(images.thumbnail == nil)
    }
    @Test func 只为露出来的行取图标() async {
        icons.isOpen = true
        let source = ManualSource("a"), model = SearchModel(center: CommandRouter.stub(), sources: [source], images: images), field = NSTextField()
        model.open()
        source.update[0](.finished((0..<200).map { var row = item("\($0)"); row.icon = .file(url("\($0)")); row.subtitle = "合同"; return row }))
        // 窗口不上屏，只为让列表真的排一遍。
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: SearchLayout.height(of: model)), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SearchView(model: model, field: field) {} run: { _ in })
        #expect(await eventually { window.contentView?.layoutSubtreeIfNeeded(); return !icons.asked.isEmpty && images.isIdle })
        #expect(icons.asked.count < 30)
    }
}
