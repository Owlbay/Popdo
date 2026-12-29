import Contracts
import Foundation
import Testing
import ToolkitTestSupport

/// 只写老要求的来源：带位置的提取靠默认实现。
@MainActor private final class Plain: SearchProviding {
    nonisolated static let manifest = ComponentManifest(id: "plain", title: "旧来源", enabledByDefault: true, actions: [], sources: [.init(id: "files", title: "文件", order: 20)])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? { nil }
    nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? { ([], "\(source):\(text)") }
}
/// 只写老要求的命令中心：带位置的提取同样靠默认实现。
@MainActor private final class PlainCenter: CommandCenter {
    let catalog = Catalog(host: FakeHostComponent.manifest, plugins: []), changes = ChangeSignal()
    var sessions: [Session] { [] }
    func availability(of action: ActionID, kind: Content.Kind?, from entry: EntryID) -> ActionError? { nil }
    func actions(for kind: Content.Kind, target: ScreenTarget?, from entry: EntryID) -> [ActionDescriptor] { [] }
    func start(_ call: Invocation) throws(ActionError) -> Task<Result<Content, ActionError>, Never> { throw .stale }
    func control(_ control: SessionControl, session: InvocationID) {}
    func cancel(_ session: InvocationID) {}
    func liftSearch(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? { ([], "\(source):\(text)") }
}

@MainActor @Suite struct 搜索契约 {
    static func place(_ value: String, _ title: String = "合同", trail: [SearchToken]? = []) -> SearchToken {
        SearchToken(id: UUID().uuidString, source: "files", title: title, symbol: "folder", value: value, trail: trail)
    }

    @Test func 两次分别造出的同一处判为同一处() {
        let first = Self.place("at:/工作/合同"), second = Self.place("at:/工作/合同", "Contracts", trail: [Self.place("at:/工作", trail: nil)])
        #expect(first != second && first.isSamePlace(as: second) && second.isSamePlace(as: first))
        #expect(!first.isSamePlace(as: Self.place("at:/工作/合同/2026")))
        var other = first; other.source = "archive"
        #expect(!first.isSamePlace(as: other))
    }

    @Test func 没有位置与最外层是两回事() {
        let plain = SearchToken(id: "1", source: "files", title: "PDF", symbol: "", value: "ext:pdf"), top = Self.place("at:/个人")
        #expect(plain.trail == nil && !plain.isFilter && top.trail == [])
        let inner = Self.place("at:/个人/工作", trail: [plain])
        #expect(inner.trail?.count == 1 && inner.trail?.first?.trail == nil)
    }

    @Test func 旧写法照样能编译_新字段都是默认值() {
        let action = SearchResult.Action(id: "open", title: "打开", symbol: "doc", effect: .run {})
        #expect(action.icon == nil && !action.isDestructive && !action.needsLayer && action.confirmation == nil && !action.opensWindow)
        let item = SearchResult(id: "1", title: "合同", icon: .symbol("doc"), origin: "文件", level: 0, actions: [action])
        #expect(item.category == nil && item.dragFile == nil && !item.isRemote && item.enter == nil && !item.isDeeper && item.verify == nil)
        let batch = SearchBatch(items: [item], isFinal: true)
        #expect(batch.counts.isEmpty && batch.emptyText == nil && batch.place == nil)
        let notice = SearchNotice(id: "n", text: "目录不见了")
        #expect(notice.category == nil && notice.options.isEmpty && notice.moreButtons.isEmpty)
        #expect(SearchSourceDescriptor(id: "files", title: "文件", order: 20).categories.isEmpty && SearchRequest(session: UUID(), text: "").category == nil)
    }

    /// 搜索补充加的字段：旧写法造出来的都等于「没有」。
    @Test func 旧写法的来源声明_刚打开时不问它() {
        #expect(!SearchSourceDescriptor(id: "files", title: "文件", order: 20).answersBlank)
        #expect(!SearchSourceDescriptor(id: "files", title: "文件", order: 20, understandsTokens: true, categories: [.files]).answersBlank)
        #expect(Plain.manifest.sources.map(\.answersBlank) == [false])
    }
    @Test func 旧写法的请求_没说要哪几类_类别与范围都没写才是全部() {
        func ask(_ category: SearchCategory? = nil, _ scope: Set<SearchCategory>? = nil) -> SearchRequest { SearchRequest(session: UUID(), text: "", category: category, scope: scope) }
        #expect(SearchRequest(session: UUID(), text: "", tokens: [], category: .files).scope == nil)
        #expect(ask().isAll && !ask(.files).isAll && !ask(nil, [.folders, .files]).isAll && ask(nil, [.folders, .files]).scope == [.folders, .files])
    }
    @Test func 旧写法的来源声明_不排在文件前面_写了才是() {
        #expect(!SearchSourceDescriptor(id: "phrases", title: "短语", order: 15).leadsFiles && Plain.manifest.sources.map(\.leadsFiles) == [false])
        let new = SearchSourceDescriptor(id: "phrases", title: "短语", order: 15, leadsFiles: true)
        #expect(new.leadsFiles && new != .init(id: "phrases", title: "短语", order: 15))
    }
    @Test func 旧写法的结果_第二行省略开头_写了才留住开头() {
        #expect(!Self.old.subtitleKeepsStart)
        #expect(SearchResult(id: "1", title: "公司地址", icon: .symbol("text.quote"), subtitle: "虚构市", origin: "常用短语", level: 0, actions: [], subtitleKeepsStart: true).subtitleKeepsStart)
    }
    @Test func 旧写法的结果_没有所在文件夹() { #expect(Self.old.container == nil) }
    @Test func 旧写法的结果_不是猜的() { #expect(!Self.old.isGuess) }
    @Test func 旧写法的结果_没固定() { #expect(Self.old.pinnedAt == nil) }
    @Test func 旧写法的动作_不画勾() { #expect(!Self.act.isOn) }
    @Test func 旧写法的动作_不弹授权窗() { #expect(!Self.act.asksSystem) }
    @Test func 旧写法的开关_没有图标() { #expect(SearchControl(id: "body", title: "正文", isOn: true) {}.symbol == nil) }
    @Test func 旧写法的开关_尾随闭包仍是切换_不会当成下一层() {
        var count = 0
        let control = SearchControl(id: "body", title: "正文", isOn: false) { count += 1 }
        control.toggle()
        #expect(count == 1 && control.menu == nil)
    }
    @Test func 旧写法的一批答复_没有那行小字() { #expect(SearchBatch(items: [Self.old], isFinal: true).missNotice == nil) }

    static var act: SearchResult.Action { .init(id: "open", title: "打开", symbol: "doc", opensWindow: true, effect: .run {}) }
    static var old: SearchResult { .init(id: "1", title: "合同", icon: .symbol("doc"), origin: "文件", level: 0, actions: [act], isDeeper: true, verify: { nil }) }

    @Test func 搜索补充的新字段写什么就是什么() {
        #expect(SearchSourceDescriptor(id: "apps", title: "应用", order: 10, answersBlank: true).answersBlank)
        #expect(SearchSourceDescriptor(id: "apps", title: "应用", order: 10, answersBlank: true) != .init(id: "apps", title: "应用", order: 10))
        let place = Self.place("at:/个人/合同"), time = Date(timeIntervalSince1970: 1)
        func item(guess: Bool = false, deeper: Bool = false) -> SearchResult {
            .init(id: "1", title: "报价", icon: .symbol("doc"), origin: "文件", level: 0, actions: [], isDeeper: deeper, container: place, isGuess: guess, pinnedAt: time)
        }
        #expect(item().container?.isSamePlace(as: place) == true && item().enter == nil && item().pinnedAt == time)
        // 每次只开一个：同是 Bool 的接反了照样能编译。
        #expect(item(guess: true).isGuess && !item(guess: true).isDeeper && !item(deeper: true).isGuess)
        func flags(on: Bool = false, asks: Bool = false, opens: Bool = false) -> [Bool] {
            let action = SearchResult.Action(id: "image", title: "图片", symbol: "photo", opensWindow: opens, effect: .run {}, isOn: on, asksSystem: asks)
            return [action.isOn, action.asksSystem, action.opensWindow]
        }
        #expect(flags(on: true) == [true, false, false] && flags(asks: true) == [false, true, false] && flags(opens: true) == [false, false, true])
        let filter = SearchControl(id: "filter", title: "筛选", isOn: false, toggle: {}, symbol: "line.3.horizontal.decrease", menu: { [Self.act] })
        #expect(filter.symbol == "line.3.horizontal.decrease" && filter.menu?().map(\.id) == ["open"])
        let batch = SearchBatch(items: [], isFinal: true, missNotice: SearchNotice(id: "miss", text: "没找到文件，个人文件夹没查", category: .files))
        #expect(batch.missNotice?.category == .files && batch.notices.isEmpty)
    }

    @Test func 旧来源与旧的命令中心带着位置来问_等于没有位置() {
        #expect(Plain.lift("files", "合同/", at: Self.place("at:/个人"))?.rest == "files:合同/")
        let center: any CommandCenter = PlainCenter()
        #expect(center.liftSearch("files", "合同/", at: Self.place("at:/个人"))?.rest == "files:合同/")
    }

    @Test func 旧来源与旧的命令中心答不了一个文件() {
        let file = URL(filePath: "/dev/null/登录报错.png"), center: any CommandCenter = PlainCenter()
        #expect(Plain.token("files", for: file) == nil && center.searchToken("files", for: file) == nil)
        #expect(FileRef(file, grant: .service).grant == .service && FileRef(file, grant: .service) != FileRef(file, grant: .drop))
    }

    @Test func 新字段别的模块都写得进去() async throws {
        #expect(SearchCategory.allCases.map(\.rawValue) == ["commands", "apps", "folders", "files"])
        let place = Self.place("at:/个人"), more = SearchResult.Action(id: "no", title: "不用", symbol: "xmark", effect: .run {})
        let action = SearchResult.Action(id: "with", title: "预览.app", symbol: "app", icon: .file(URL(filePath: "/预览.app")), isDestructive: true, needsLayer: true,
                                         confirmation: "确定？", opensWindow: true, effect: .submenu { [more] }, progressTitle: "正在打开")
        guard case .submenu(let layer) = action.effect else { Issue.record("不是下一层"); return }
        #expect(try await layer().map(\.id) == ["no"])
        #expect(action.icon == .file(URL(filePath: "/预览.app")) && action.confirmation == "确定？" && action.progressTitle == "正在打开" && more.progressTitle == nil)
        let item = SearchResult(id: "1", title: "合同", icon: .symbol("folder"), origin: "文件", level: 0, actions: [action], category: .folders,
                                dragFile: URL(filePath: "/合同"), isRemote: true, enter: place, isDeeper: true, verify: { "不在原处了" })
        #expect(await item.verify?() == "不在原处了" && item.enter?.isSamePlace(as: place) == true)
        #expect(item.category == .folders && item.dragFile == URL(filePath: "/合同"))
        let batch = SearchBatch(items: [item], isFinal: true,
                                notices: [SearchNotice(id: "n", text: "选几个文件夹", category: .files, options: [SearchControl(id: "desktop", title: "桌面", isOn: true) {}], moreButtons: [more])],
                                counts: [.files: SearchCount(value: 200, isExact: false)], emptyText: "查了：个人", place: place)
        #expect(batch.counts[.files] != SearchCount(value: 200, isExact: true) && batch.notices[0].options.map(\.id) == ["desktop"])
        #expect(batch.notices[0].category == .files && batch.notices[0].moreButtons.map(\.id) == ["no"])
        #expect(batch.emptyText == "查了：个人" && batch.place == place)
        #expect(SearchSourceDescriptor(id: "files", title: "文件", order: 20, categories: [.folders, .files]).categories.count == 2)
        #expect(SearchRequest(session: UUID(), text: "", category: .files).category == .files && FileRef(URL(filePath: "/合同"), grant: .searchResult).grant == .searchResult)
    }

    /// 每次只开一个：同是 Bool 的两个参数接反了照样能编译，一起开着看不出来。
    @Test func 是非字段各记各的() {
        func action(_ destructive: Bool = false, _ layer: Bool = false, _ window: Bool = false) -> [Bool] {
            let action = SearchResult.Action(id: "a", title: "", symbol: "", isDestructive: destructive, needsLayer: layer, opensWindow: window, effect: .run {})
            return [action.isDestructive, action.needsLayer, action.opensWindow, action.startsGroup, action.staysOpen]
        }
        #expect(action(true) == [true, false, false, false, false])
        #expect(action(false, true) == [false, true, false, false, false])
        #expect(action(false, false, true) == [false, false, true, false, false])
        func item(_ remote: Bool = false, _ deeper: Bool = false) -> [Bool] {
            let item = SearchResult(id: "1", title: "", icon: .symbol(""), origin: "", level: 0, actions: [], isRemote: remote, isDeeper: deeper)
            return [item.isRemote, item.isDeeper, item.isDimmed]
        }
        #expect(item(true) == [true, false, false] && item(false, true) == [false, true, false])
        #expect(SearchToken(id: "1", source: "files", title: "PDF", symbol: "", value: "ext:pdf", isFilter: true).isFilter)
    }

    @Test func 改动的结果带着撤销_就地改名默认全选() async throws {
        var undone = 0
        let change = SearchResult.Action.Effect.change { SearchOutcome(text: "已移到废纸篓", undo: { undone += 1 }) }
        guard case .change(let run) = change else { Issue.record("不是改动"); return }
        let outcome = try await run()
        try await outcome.undo?()
        #expect(outcome.text == "已移到废纸篓" && undone == 1 && SearchOutcome(text: "已复制").undo == nil && !outcome.keepsRow && SearchOutcome(text: "已复制", keepsRow: true).keepsRow)

        let name = "报价单👨‍👩‍👧.xlsx", stem = name.startIndex..<name.lastIndex(of: ".")!
        let edit = SearchEdit(text: name, selection: stem, validate: { $0.isEmpty ? "名称不能是空的" : nil }, confirm: { $0.hasSuffix(".xlsx") ? nil : "改后缀？" }) { SearchOutcome(text: $0) }
        #expect(edit.text[edit.selection] == "报价单👨‍👩‍👧" && edit.confirm("甲.pdf") == "改后缀？" && edit.confirm("甲.xlsx") == nil)
        #expect(await edit.validate("") == "名称不能是空的")
        #expect(try await edit.commit("甲.xlsx").text == "甲.xlsx")
        let plain = SearchEdit(text: name) { SearchOutcome(text: $0) }
        #expect(await plain.validate("") == nil && plain.confirm("") == nil && plain.text[plain.selection] == name && plain.button == nil)
    }

    @Test func 文件能力的钥匙与文件戳() {
        #expect(Capability.fileWork.id == "host.fileWork")
        let file = FileStamp(url: URL(filePath: "/甲"), device: 1, inode: 2)
        #expect(file != FileStamp(url: file.url, device: 1, inode: 3) && file != FileStamp(url: file.url, device: 2, inode: 2))
        #expect(FileMove(file: file).original == nil && FileMove(file: file, original: file).original == file)
    }
}
