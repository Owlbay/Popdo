import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 规格第 7 节，与第 1 节「文件」空输入。
@MainActor @Suite struct 常用的文件在前 {
    private let bench = FilesBench()
    private static let work = FilesBench.work, far = "/Volumes/归档盘"
    init() throws { try bench.addRoots(); bench.disk.folder(FilesBench.home); bench.disk.folder(Self.work) }

    private func put(_ path: String, _ inode: UInt64, kind: FileHit.Kind = .file) { bench.disk.put(path, .found(FileFacts(kind: kind, device: 1, inode: inode))) }
    /// 从前打开过。
    private func opened(_ path: String, _ inode: UInt64, kind: FileHit.Kind = .file, daysAgo: Double = 1) {
        put(path, inode, kind: kind)
        bench.settings.opens.add(path, id: "\(inode)", now: .now - daysAgo * 86400)
    }
    private func recent() -> [String] { bench.settings.opens.ranks().recent.map(\.path) }

    // MARK: 排序

    @Test func 同一级别里常打开的在前_不越级_换掉了的不算() async throws {
        let names = ["报价.md", "报价单.md", "报价单二.md", "报价单第三版.md", "新报价.md"].map { Self.work + "/" + $0 }
        for (index, path) in names.enumerated() { put(path, UInt64(index + 1)) }
        bench.spotlight.set { $0.names = [names.map { file($0) }] }
        let plain = ["报价.md", "报价单.md", "报价单二.md", "报价单第三版.md", "新报价.md"]
        #expect(try await bench.search("报价").titles == plain)
        opened(names[3], 4); opened(names[4], 5); opened(names[4], 5)
        #expect(try await bench.search("报价").titles == ["报价.md", "报价单第三版.md", "报价单.md", "报价单二.md", "新报价.md"])
        put(names[3], 40)   // 原处换成了另一个文件
        #expect(try await bench.search("报价").titles == plain)
    }
    /// 索引、系统搜索每类只给前 200 条。
    @Test func 常用的名称再长也不会因为名额满了而不见() async throws {
        let long = Self.work + "/报价单 二零二六年最终确认的那一版.md"
        opened(long, 7)
        bench.index.answer = { _ in IndexAnswer(hits: (0..<200).map { FileHit(path: "\(Self.work)/报价\($0).md", kind: .file, level: 1, root: bench.workID, inode: UInt64($0 + 100)) }, counts: [.files: SearchCount(value: 200, isExact: false)]) }
        let answer = try await bench.search("报价")
        #expect(answer.isDone && answer.items.first?.id == long && answer.items.count == 200)
        #expect(await answer.items[0].verify?() == nil)
        #expect(try await bench.search("合同").items.allSatisfy { $0.id != long })
        #expect(try await bench.search("报价", only: .folders).items.isEmpty)
        // 系统搜索那一路自己也只留 200 条。
        bench.index.answer = { _ in IndexAnswer() }
        for index in 0..<300 { put("\(Self.work)/报价\(index).md", UInt64(index + 100)) }
        bench.spotlight.set { $0.names = [(0..<300).map { file("\(Self.work)/报价\($0).md") } + [file(long)]] }
        #expect(try await bench.search("报价").items.first?.id == long)
    }

    @Test func 在文件夹里找_更深处常用的不因名额不见_盘不在线照样答完() async throws {
        let deep = Self.work + "/甲/报价单 最终确认的那一版.md", outside = FilesBench.home + "/别处/报价.md", token = FileToken.place(.init(root: bench.workID, path: "")).token
        bench.disk.folder(Self.work + "/甲"); opened(deep, 7); opened(outside, 8)
        let answer = try await bench.start("报价", [token]).followed()
        #expect(answer.isDone && answer.items.map(\.id) == [deep] && answer.items[0].isDeeper)
        #expect(try await bench.start("", [token]).followed().titles == ["甲"])   // 没写字只列这一层
        bench.index.roots[0].display = .offline
        let offline = try await bench.start("报价", [token]).followed()
        #expect(offline.isDone && offline.items.isEmpty && offline.last?.emptyText == "磁盘未连接")
    }

    // MARK: 记

    @Test func 打开成功才记_打开方式也算_别的动作不算_索引不对账() async throws {
        let path = Self.work + "/报价.md", folder = Self.work + "/报价夹"
        put(path, 3); put(folder, 4, kind: .folder)
        bench.spotlight.set { $0.names = [[file(path), file(folder, kind: .folder)]] }
        let answer = try await bench.search("报价"), item = try #require(answer.items.first { $0.id == path }), applied = bench.index.applied.count
        bench.fakes.files.error = .failed(.file, "打不开")
        await #expect(throws: ActionError.self) { try await bench.act("open", on: item) }
        bench.fakes.files.error = nil
        for id in ["reveal", "copyPath", "copyName", "preview", "terminal"] { try await bench.act(id, on: item) }
        #expect(recent().isEmpty)
        bench.fakes.fileWork.applications = { _ in [URL(filePath: "/应用/甲.app")] }
        guard case .submenu(let list)? = item.actions.first(where: { $0.id == "openWith" })?.effect else { Issue.record("没有打开方式"); return }
        let choices = try await list()
        #expect(recent().isEmpty)   // 只是展开
        guard case .run(let with) = choices[0].effect, case .run(let other) = choices[1].effect else { Issue.record("不能执行"); return }
        await #expect(throws: ActionError.cancelled) { try await other() }
        #expect(recent().isEmpty)
        try await with(); #expect(recent() == [path])
        try await bench.act("open", on: item)
        #expect(bench.settings.opens.ranks().score(path, id: "3") > 1.99)
        try await bench.act("open", on: #require(answer.items.first { $0.id == folder }))
        #expect(recent() == [folder, path] && bench.settings.roots.count == 2)
        #expect(bench.index.applied.count == applied)
        // 存下的只有位置、文件号、次数与日期，没有输入过的字。
        let saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(bench.settings.openCounts)) as? [String: Any])
        #expect(Set(saved.keys) == ["items"] && (saved["items"] as? [[String: Any]])?.allSatisfy { Set($0.keys) == ["path", "id", "count", "last"] } == true)
    }
    @Test func 过了90天的收起面板时删掉_索引不对账() async throws {
        opened(Self.work + "/新.md", 2); opened(Self.work + "/旧.md", 1, daysAgo: 91)
        #expect(bench.settings.opens.ranks(.now - 5 * 86400).recent.count == 2)
        let session = UUID(); _ = try await bench.search("甲", session: session)
        let applied = bench.index.applied.count
        try await bench.component().searchEnded(session)
        #expect(bench.settings.opens.ranks(.now - 5 * 86400).recent.map(\.path) == [Self.work + "/新.md"] && bench.index.applied.count == applied)
    }

    // MARK: 空输入

    @Test func 文件类别没写字_列最近打开的_不在了换掉了略过了的不列() async throws {
        func path(_ name: String) -> String { Self.work + "/" + name }
        opened(path("前天.md"), 1, daysAgo: 2); opened(path("昨天.md"), 3); opened(path("昨天.md"), 3); opened(path("今天很长的名称.md"), 2, daysAgo: 0)
        opened(path("夹"), 4, kind: .folder); opened(path("甲.app"), 5, kind: .folder)
        opened(path("没了.md"), 6); bench.disk.put(path("没了.md"), .missing)
        opened(path("换了.md"), 7); put(path("换了.md"), 70)
        bench.disk.folder(path("node_modules")); opened(path("node_modules/包.js"), 8)
        bench.disk.folder(path("target")); bench.disk.put(path("Cargo.toml")); opened(path("target/产物.o"), 9)   // 内置规则略过的
        opened(path("一年前.md"), 10, daysAgo: 365)
        let answer = try await bench.start(" ", only: .files).followed()
        #expect(answer.titles == ["今天很长的名称.md", "昨天.md", "前天.md"] && answer.isDone && answer.last?.counts[.files] == SearchCount(value: 3, isExact: true))
        #expect(answer.items.allSatisfy { $0.verify != nil && $0.actions.first?.id == "open" } && answer.notices.isEmpty && answer.last?.controls.isEmpty == true)
        #expect(bench.index.queries.isEmpty && bench.spotlight.get { $0.searches.isEmpty })
        #expect(try await bench.start("", only: .folders).followed().titles.first == "个人")   // 「文件夹」照旧列去处
        bench.settings.opens.clear()
        #expect(try await bench.start("", only: .files).followed().last?.emptyText == "输入文件名")
    }
    @Test func 打开过的都不在了_写输入文件名() async throws {
        opened(Self.work + "/没了.md", 6); bench.disk.put(Self.work + "/没了.md", .missing)
        let answer = try await bench.start("", only: .files).followed()
        #expect(answer.isDone && answer.items.isEmpty && answer.last?.emptyText == "输入文件名")
    }

    // MARK: 撤了权、不在线、不答复

    private func mount(_ path: String) async throws {
        try await bench.component().files.mounts = { [Mount(path: "/", device: 1, isReadOnly: false), Mount(path: path, device: 2, isReadOnly: false)] }
        bench.disk.folder(path)
    }
    private func addFar(_ display: RootStatus.Display) {
        let id = UUID()
        bench.settings.roots.append(RootRecord(id: id, title: "归档", path: Self.far, volume: "f", relative: ""))
        bench.index.roots.append(RootStatus(id: id, title: "归档", path: Self.far, display: display))
    }
    private var looksFar: Bool { bench.disk.looked.contains { FilePlaces.contains($0, in: Self.far) } }

    @Test(arguments: [RootStatus.Display.denied, .offline]) func 目录撤了权或不在线_不再去看里面打开过的(_ display: RootStatus.Display) async throws {
        try await mount(Self.far); addFar(display)
        opened(Self.work + "/报价近.md", 1); opened(Self.far + "/报价远.md", 2)
        #expect(try await bench.search("报价").titles == ["报价近.md"] && !looksFar)
        #expect(try await bench.start("", only: .files).followed().titles == ["报价近.md"] && !looksFar)
        bench.index.roots[2].display = .current   // 又能看了就照列
        #expect(try await bench.search("报价").items.count == 2 && looksFar)
    }
    @Test func 等盘答复时目录撤了权_答了也不再看里面的() async throws {
        try await mount(Self.far); addFar(.current)
        opened(Self.far + "/报价远.md", 2)
        bench.disk.stick(Self.far); defer { bench.disk.unstick() }
        let answer = try await bench.start("报价")
        #expect(await eventually { bench.disk.stuckCalls == 1 })
        bench.index.roots[2].display = .denied
        bench.disk.unstick(); await answer.task?.value
        #expect(answer.isDone && answer.items.isEmpty && !bench.disk.looked.contains(Self.far + "/报价远.md"))
    }
    @Test func 打开过的在不答复的盘上_照样答完_答了再补() async throws {
        try await mount(Self.far)
        opened(Self.far + "/远.md", 2)
        bench.disk.stick(Self.far); defer { bench.disk.unstick() }
        let answer = try await bench.start("远")
        #expect(await eventually { answer.isDone } && answer.items.isEmpty && answer.last?.emptyText?.hasPrefix("没有结果") == true)
        bench.disk.unstick(); await answer.task?.value
        #expect(answer.isDone && answer.titles == ["远.md"] && answer.last?.emptyText == nil)
    }
    @Test func 在文件夹里找_更深处的盘不答复_照样答完_答了再补() async throws {
        let inner = Self.work + "/甲"
        try await mount(inner)
        opened(inner + "/报价远.md", 2)
        bench.disk.stick(inner); defer { bench.disk.unstick() }
        let answer = try await bench.start("报价", [FileToken.place(.init(root: bench.workID, path: "")).token])
        #expect(await eventually { answer.isDone } && answer.items.isEmpty)
        bench.disk.unstick(); await answer.task?.value
        #expect(answer.isDone && answer.titles == ["报价远.md"])
    }
    @Test func 一块盘不答复_别的先列出来_接着打字不再停住更多线程() async throws {
        try await mount(Self.far)
        opened(Self.work + "/近.md", 1); opened(Self.far + "/远.md", 2)
        bench.disk.stick(Self.far); defer { bench.disk.unstick() }
        let session = UUID(), answer = try await bench.start("", session: session, only: .files)
        #expect(await eventually { answer.titles == ["近.md"] && answer.isDone })
        for _ in 0..<5 { _ = try await bench.start("md", session: session) }
        let last = try await bench.start("", session: session, only: .files)
        #expect(await eventually { last.titles == ["近.md"] } && bench.disk.stuckCalls == 1)
        opened(Self.far + "/build", 3, kind: .folder)
        bench.index.skippedHits = [FileHit(path: Self.work + "/build", kind: .folder, level: 0, root: bench.workID, inode: 30)]
        let build = try await bench.start("build", session: session)
        #expect(await eventually { build.last?.notices.map(\.id) == ["skipped"] && build.isDone })   // 别的说明不等它
        bench.disk.unstick(); await build.task?.value
        #expect(build.isDone && build.titles == ["build"] && build.notices.isEmpty)
        #expect(try await bench.start("", only: .files).followed().titles == ["远.md", "近.md"])
    }
}
