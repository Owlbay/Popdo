import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 收图片、收影片的功能，只看动作列没列。
@MainActor private final class Studio: Component {
    nonisolated static let manifest = ComponentManifest(id: "studio", title: "工作台", enabledByDefault: true, actions: [
        ActionDescriptor(id: "studio.edit", title: "编辑", symbol: "pencil", accepts: [.image, .file], entries: [.resultPanel]),
        ActionDescriptor(id: "studio.convert", title: "转成动图", symbol: "film", accepts: [.video], entries: [.resultPanel]),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 访达交来的一个文件：只答这一行（规格 context-menu 第 5、7 节）。磁盘、索引、系统搜索都是替身。
@MainActor @Suite struct 只看一个文件 {
    private let bench = FilesBench(with: Studio.self)
    private static let folder = FilesBench.work + "/报错"

    private func token(_ path: String) throws -> SearchToken { try #require(FilesComponent.token("files", for: URL(filePath: path))) }
    private func facts(_ kind: FileHit.Kind = .file, inode: UInt64 = 7, readable: Bool = true, remote: Bool = false) -> FileFacts {
        FileFacts(kind: kind, isReadable: readable, modified: Date(timeIntervalSince1970: 1_790_000_000), isPlaceholder: remote, size: kind == .file ? 2048 : nil, device: 1, inode: inode)
    }
    private func ask(_ path: String, _ text: String = "", with others: [SearchToken] = [], only category: SearchCategory? = nil, scope: Set<SearchCategory>? = nil) async throws -> FilesBench.Answer {
        try await bench.start(text, [token(path)] + others, only: category, scope: scope).followed()
    }
    /// 一个动作看得见的部分。
    private func shape(_ actions: [SearchResult.Action]) -> [String] { actions.map { "\($0.id)|\($0.title)|\($0.symbol)|\(String(describing: $0.key))|\($0.startsGroup)|\($0.needsLayer)" } }

    // MARK: 标签

    @Test func 标签只由地址拼出_不建实例不看磁盘_别的来源与网址没有() throws {
        #expect(try FileToken(token("/甲/登录 报错.png")) == .only(path: "/甲/登录 报错.png") && token("/甲/登录 报错.png").title == "登录 报错.png")
        #expect(try FileToken(#require(FilesComponent.token("files", for: URL(filePath: "/甲/助手.app", directoryHint: .isDirectory)))) == .only(path: "/甲/助手.app"))
        #expect(FilesComponent.token("apps", for: URL(filePath: "/甲/a.png")) == nil && FilesComponent.token("files", for: URL(string: "https://example.com/a.png")!) == nil)
        let routed = try #require(bench.bench.router.searchToken("files", for: URL(filePath: "/甲/a.png")))
        #expect(FileToken(routed) == .only(path: "/甲/a.png") && bench.bench.instance(FilesComponent.self) == nil && bench.disk.looked.isEmpty)
    }

    // MARK: 答一行

    nonisolated private static let samples: [(name: String, kind: FileHit.Kind, category: SearchCategory)] = [
        ("登录报错.png", .file, .files), ("操作演示.mov", .file, .files), ("报价.pdf", .file, .files), ("没有后缀", .file, .files), ("助手.app", .folder, .apps), ("图库.photoslibrary", .folder, .files), ("草稿.tmp", .file, .files),
    ]
    @Test(arguments: samples.indices) func 只答这一行_动作与搜到它时相同(_ index: Int) async throws {
        let (name, kind, category) = Self.samples[index], path = Self.folder + "/" + name
        try bench.addRoots()
        bench.disk.folder(Self.folder); bench.disk.put(path, .found(facts(kind))); bench.disk.put(Self.folder + "/旁边的.png", .found(facts(inode: 8)))
        // 先照平时找一遍。应用不在文件夹里时归应用来源，所以进它所在的文件夹看；在那里不列「看所在的文件夹」。
        bench.spotlight.set { $0.names = [[file(path, kind: kind)]] }
        let place = FileToken.place(.init(root: nil, path: Self.folder)).token
        let found = try #require(try await (category == .apps ? bench.start("", [place]).followed() : bench.search("\"\(name)\"")).items.first { $0.id == path })
        // 换一个新的，读过什么从头记。用户的「不查找」与内置规则都挡着它。
        let fresh = FilesBench(with: Studio.self)
        try fresh.addRoots()
        fresh.settings.excludes += [.suffix("tmp"), .name("报错"), .path(Self.folder)]
        fresh.disk.folder(Self.folder); fresh.disk.put(path, .found(facts(kind))); fresh.disk.put(Self.folder + "/旁边的.png", .found(facts(inode: 8)))
        let answer = try await fresh.start("", [token(path)]).followed(), row = try #require(answer.items.first)
        #expect(answer.isDone && answer.items.count == 1 && row.id == path && row.title == name && row.category == category && row.unavailable == nil)
        #expect(shape(row.actions.filter { category != .apps || $0.id != "container" }) == shape(found.actions))
        #expect(row.icon == found.icon && row.origin == found.origin && row.quickLook == found.quickLook && row.dragFile == found.dragFile && row.preview == found.preview && row.details == found.details)
        #expect(row.actions.contains { $0.id == "studio.edit" } == name.hasSuffix(".png") && row.actions.contains { $0.id == "studio.convert" } == name.hasSuffix(".mov"))
        #expect(category == .apps || row.actions.contains { $0.id == "rename" } && row.actions.contains { $0.id == "trash" })
        #expect(answer.notices.isEmpty && answer.last?.controls.isEmpty == true && answer.last?.status == nil && answer.last?.emptyText == nil)
        #expect(await row.verify?() == nil)
        // 只看了它自己：不看上级，不列文件夹，不问索引与系统搜索。
        #expect(Set(fresh.disk.looked) == [path] && fresh.disk.opened.isEmpty && fresh.disk.listed.isEmpty && fresh.disk.asked.isEmpty)
        #expect(fresh.index.queries.isEmpty && fresh.spotlight.get { $0.probes.isEmpty && $0.searches.isEmpty })
    }
    /// 面板可能这样问：某一类、几类、「全部」（两个都没有）。
    nonisolated private static let asks: [(category: SearchCategory?, scope: Set<SearchCategory>?)] = [
        (nil, nil), (.apps, nil), (.folders, nil), (.files, nil), (.commands, nil), (nil, [.folders, .files]), (nil, [.files]), (nil, [.folders]), (nil, [.apps, .commands]), (nil, [.commands]),
    ]
    @Test(arguments: asks.indices) func 不论问的是哪一类都答这一行_只出现一次(_ index: Int) async throws {
        let (category, scope) = Self.asks[index]
        for (name, kind, own) in Self.samples {
            let path = Self.folder + "/" + name
            bench.disk.put(path, .found(facts(kind)))
            let answer = try await ask(path, only: category, scope: scope)
            #expect(answer.isDone && answer.items.map(\.id) == [path] && answer.items.first?.category == own && answer.notices.isEmpty && answer.batches.allSatisfy { $0.controls.isEmpty })
        }
        #expect(bench.index.queries.isEmpty && bench.spotlight.get { $0.probes.isEmpty && $0.searches.isEmpty })
    }
    @Test func 从没用过时也答_不为它让索引对账() async throws {
        let path = Self.folder + "/登录报错.png", answer = FilesBench.Answer()
        bench.disk.put(path, .found(facts()))
        answer.task = bench.bench.router.search("files", SearchRequest(session: UUID(), text: "", tokens: [try token(path)])) { answer.batches.append($0) }
        await answer.task?.value
        #expect(answer.isDone && answer.items.map(\.id) == [path] && bench.index.applied.isEmpty && bench.index.queries.isEmpty)
    }
    @Test func 还在云端的照搜索的规则列() async throws {
        let path = Self.folder + "/登录报错.png"
        bench.disk.put(path, .found(facts(remote: true)))
        let row = try #require(try await ask(path).items.first)
        #expect(row.isRemote && row.unavailable == nil && !row.actions.contains { $0.id == "studio.edit" } && row.actions.contains { $0.id == "openWith" })
    }
    @Test func 指向文件夹的链接归文件夹_动磁盘的仍认链接自己() async throws {
        let path = Self.folder + "/合同链接"
        bench.disk.put(path, .found(facts(.link))); bench.disk.lead(path)
        let answer = try await ask(path, scope: [.files]), row = try #require(answer.items.first)
        #expect(answer.items.count == 1 && row.category == .folders && row.enter != nil && row.actions.contains { $0.id == "enter" } && row.actions.contains { $0.id == "rename" })
    }
    @Test func 打开照样计次_固定与取消固定后还是这一行() async throws {
        let path = Self.folder + "/登录报错.png"
        bench.disk.put(path, .found(facts()))
        let answer = try await ask(path)
        try await bench.act("open", on: #require(answer.items.first))
        #expect(bench.settings.opens.ranks().recent.map(\.path) == [path])
        try await bench.act("pin", on: #require(answer.items.first))
        #expect(answer.items.map(\.id) == [path] && answer.items.first?.actions.contains { $0.id == "unpin" } == true)
        #expect(bench.settings.roots.isEmpty && bench.index.queries.isEmpty)
    }
    @Test func 换成了另一个_复核就停下() async throws {
        let path = Self.folder + "/登录报错.png"
        bench.disk.put(path, .found(facts()))
        let row = try #require(try await ask(path).items.first)
        bench.disk.put(path, .found(facts(inode: 9)))
        #expect(await row.verify?() == FileRows.gone)
    }

    // MARK: 看不成

    @Test func 不在了与看不到的_仍答一行写明原因() async throws {
        let path = Self.folder + "/登录报错.png"
        for (look, reason) in [(FileLook.missing, "文件不在原处了"), (.unknown, "没有权限")] {
            bench.disk.put(path, look)
            let answer = try await ask(path), row = try #require(answer.items.first)
            #expect(answer.isDone && answer.items.count == 1 && row.id == path && row.title == "登录报错.png" && row.unavailable == reason && row.actions.isEmpty)
            #expect(row.dragFile == nil && row.quickLook == nil && row.preview == nil && row.icon == .symbol("doc") && answer.last?.emptyText == nil && answer.last?.emptyActions.isEmpty == true && answer.last?.failure == nil)
        }
        #expect(Set(bench.disk.looked) == [path])
    }
    @Test func 看得到却读不了的_行尾写没有权限_动作照列() async throws {
        let path = Self.folder + "/登录报错.png"
        bench.disk.put(path, .found(facts(readable: false)))
        let row = try #require(try await ask(path).items.first)
        #expect(row.unavailable == nil && row.accessories.last == .text("没有权限") && row.actions.contains { $0.id == "trash" })
        // 断了的链接也读不了，不是没有权限。
        bench.disk.put(path, .found(facts(.link, readable: false)))
        #expect(try await ask(path).items.first?.accessories.contains(.text("没有权限")) == false)
    }
    @Test(arguments: [(RootStatus.Display.offline, "磁盘未连接"), (.denied, "没有权限")]) func 所在的搜索目录不在线或撤了权_一眼也不看(_ display: RootStatus.Display, _ reason: String) async throws {
        let path = Self.folder + "/登录报错.png"
        try bench.addRoots(display)
        bench.disk.put(path, .found(facts()))
        let answer = try await ask(path)
        #expect(answer.isDone && answer.items.map(\.unavailable) == [reason] && bench.disk.looked.isEmpty)
    }
    @Test func 所在的搜索目录只是自己不见了_文件还在就照常() async throws {
        let path = Self.folder + "/登录报错.png"
        try bench.addRoots(.missing)
        bench.disk.put(path, .found(facts()))
        let row = try #require(try await ask(path).items.first)
        #expect(row.unavailable == nil && !row.actions.isEmpty)
        #expect(await row.verify?() == nil)
    }

    // MARK: 又写了字

    @Test func 又写了字或加了条件_当作没有这个标签() async throws {
        let path = Self.folder + "/登录报错.png", other = FilesBench.work + "/报价.md"
        try bench.addRoots()
        bench.disk.put(path, .found(facts())); bench.disk.put(other, .found(facts(inode: 8)))
        bench.spotlight.set { $0.names = [[file(other)]] }
        let answer = try await ask(path, "报价"), plain = try await bench.search("报价")
        #expect(answer.titles == ["报价.md"] && answer.titles == plain.titles && bench.index.queries.count == 2 && bench.index.queries[0] == bench.index.queries[1])
        #expect(try await ask(path, with: [FileToken.suffix("md").token]).titles == ["报价.md"])
        #expect(try await ask(path, "报价", scope: [.apps]).items.isEmpty)   // 与没有标签时一样，应用归应用来源
        // 只有空白的不算写了字。
        #expect(try await ask(path, " ").items.map(\.id) == [path])
        #expect(!bench.disk.opened.contains(Self.folder))
    }
}
