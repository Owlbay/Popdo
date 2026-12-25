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

    @Test func 旧来源与旧的命令中心带着位置来问_等于没有位置() {
        #expect(Plain.lift("files", "合同/", at: Self.place("at:/个人"))?.rest == "files:合同/")
        let center: any CommandCenter = PlainCenter()
        #expect(center.liftSearch("files", "合同/", at: Self.place("at:/个人"))?.rest == "files:合同/")
    }

    @Test func 新字段别的模块都写得进去() async throws {
        #expect(SearchCategory.allCases.map(\.rawValue) == ["commands", "apps", "folders", "files"])
        let place = Self.place("at:/个人"), more = SearchResult.Action(id: "no", title: "不用", symbol: "xmark", effect: .run {})
        let action = SearchResult.Action(id: "with", title: "预览.app", symbol: "app", icon: .file(URL(filePath: "/预览.app")), isDestructive: true, needsLayer: true,
                                         confirmation: "确定？", opensWindow: true, effect: .submenu { [more] })
        guard case .submenu(let layer) = action.effect else { Issue.record("不是下一层"); return }
        #expect(try await layer().map(\.id) == ["no"])
        #expect(action.icon == .file(URL(filePath: "/预览.app")) && action.confirmation == "确定？")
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
        #expect(await plain.validate("") == nil && plain.confirm("") == nil && plain.text[plain.selection] == name)
    }

    @Test func 文件能力的钥匙与文件戳() {
        #expect(Capability.fileWork.id == "host.fileWork")
        let file = FileStamp(url: URL(filePath: "/甲"), device: 1, inode: 2)
        #expect(file != FileStamp(url: file.url, device: 1, inode: 3) && file != FileStamp(url: file.url, device: 2, inode: 2))
        #expect(FileMove(file: file).original == nil && FileMove(file: file, original: file).original == file)
    }
}
