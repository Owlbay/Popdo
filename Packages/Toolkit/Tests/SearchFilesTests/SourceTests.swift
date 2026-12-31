import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 文件搜索来源 {
    private let bench = FilesBench()
    private var work: String { FilesBench.work }
    private var outside: String { FilesBench.home + "/Elsewhere" }

    private func prepare(_ source: FilesSettings.Source, _ count: Int) throws {
        try bench.addRoots()
        bench.settings.source = source
        let id = bench.workID
        let hits = (0..<count).map { FileHit(path: "\(work)/plan-\($0).md", kind: .file, level: 1, root: id) }
        bench.index.answer = { _ in IndexAnswer(hits: hits) }
        let files = [file(outside + "/plan.md"), file(work + "/plan-0.md")]
        bench.spotlight.set { $0.names = [files] }
    }

    @Test func 仅查独立索引时不探测系统_不在历史固定和别名里绕过范围() async throws {
        try prepare(.indexOnly, 1)
        let file = outside + "/plan.md"
        bench.disk.put(file)
        bench.disk.folder(outside)
        bench.settings.opens.add(file, id: "file")
        let place = SavedPlace(VolumeSpot(volume: "boot", relative: String(outside.dropFirst())), path: outside)
        bench.settings.aliases = [FolderAlias(place: place, alias: "plan")]
        bench.settings.pins = [PinnedFile(place: place, isFolder: true, pinnedAt: Date())]
        bench.settings.searchesContent = true
        #expect(try await bench.search("").items.isEmpty)
        #expect(try await bench.search("", only: .files).items.isEmpty)
        let result = try await bench.search("plan", scope: [.files, .folders])
        #expect(result.isDone && result.items.map(\.id) == [work + "/plan-0.md"])
        #expect(result.last?.controls.contains { $0.id == "contents" } == false)
        let filter = try #require(result.last?.controls.first { $0.id == "filter" }?.menu)
        #expect(!filter().contains { $0.id == "contents" })
        #expect(bench.spotlight.get { $0.probes.isEmpty && $0.searches.isEmpty })
        #expect(!bench.disk.looked.contains(file) && !bench.disk.looked.contains(outside))
    }

    @Test func 仅查独立索引没有目录时给出添加入口_绝不扩大范围() async throws {
        bench.settings.source = .indexOnly
        let result = try await bench.search("plan", only: .files)
        #expect(result.isDone && result.items.isEmpty && result.last?.emptyActions.count == 1)
        #expect(bench.spotlight.get { $0.probes.isEmpty && $0.searches.isEmpty })
        #expect(bench.disk.opened.isEmpty && bench.disk.listed.isEmpty)
    }

    @Test func 优先查目录等答复_不足三条才补查_相同路径去重() async throws {
        try prepare(.indexFirst, 2)
        let gate = Gate()
        bench.index.gate = gate
        let result = try await bench.start("plan")
        #expect(await eventually { gate.arrivals == 1 })
        #expect(bench.spotlight.get(\.probes).isEmpty)
        gate.open()
        await result.task?.value
        #expect(result.isDone && result.items.count == 3)
        #expect(bench.spotlight.get(\.searches).count == 1)
    }

    @Test func 三条命中不再查系统_主动查正文仍按需查询() async throws {
        try prepare(.indexFirst, 3)
        let result = try await bench.search("plan", only: .files)
        #expect(result.isDone && result.items.count == 3)
        #expect(bench.spotlight.get { $0.probes.isEmpty && $0.searches.isEmpty })
        bench.settings.searchesContent = true
        let hit = file(outside + "/other.md")
        bench.spotlight.set { $0.contents = [[hit]] }
        let more = try await bench.search("plan", only: .files)
        #expect(more.isDone && more.items.count == 4 && more.items.last?.level == 4)
        #expect(bench.spotlight.get(\.searches).map(\.inContents) == [true])
    }

    @Test func 混合搜索仍查两路_改来源不清空偏好或重扫() async throws {
        try prepare(.mixed, 4)
        bench.settings.searchesContent = true
        let result = try await bench.search("plan")
        #expect(result.isDone && result.items.count == 5 && bench.spotlight.get(\.searches).count == 2)
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        model.start()
        defer { model.stop() }
        let before = bench.index.applied.count
        model.source = .indexOnly
        #expect(!model.searchesContent && bench.settings.searchesContent)
        model.source = .indexFirst
        #expect(model.searchesContent && bench.settings.roots.count == 2 && bench.index.applied.count == before)
    }

    @Test func 索引优先没有目录或只有词中命中时也要查系统() async throws {
        bench.settings.source = .indexFirst
        let path = outside + "/API.swift"
        bench.spotlight.set { $0.names = [[file(path)]] }
        #expect(try await bench.search("api").titles == ["API.swift"])
        try bench.addRoots()
        let hits = (0..<5).map { FileHit(path: "\(work)/capital-\($0).md", kind: .file, level: 3, root: bench.workID) }
        bench.index.answer = { _ in IndexAnswer(hits: hits) }
        let result = try await bench.search("api")
        #expect(result.isDone && result.titles == ["API.swift"])
        #expect(bench.spotlight.get(\.searches).count == 2)
    }

    @Test func 切到仅独立索引时丢弃迟到的系统结果() async throws {
        try prepare(.mixed, 1)
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        model.start()
        defer { model.stop() }
        bench.spotlight.set { $0.holdsNames = true; $0.names = [] }
        let result = try await bench.start("plan")
        #expect(await eventually { bench.spotlight.get { !$0.held.isEmpty } })
        model.source = .indexOnly
        bench.spotlight.release([file(outside + "/plan.md")])
        #expect(await eventually { result.isDone && result.titles == ["plan-0.md"] })
        #expect(bench.spotlight.get(\.searches).count == 1)
    }

    @Test func 可临时补查系统_换词后恢复原来的来源() async throws {
        try prepare(.indexFirst, 3)
        let session = UUID()
        let local = try await bench.search("plan", session: session)
        let control = try #require(local.last?.controls.first { $0.id == "systemNames" })
        control.toggle()
        let all = try await bench.search("plan", session: session)
        #expect(all.items.count == 4 && all.last?.controls.first { $0.id == "systemNames" }?.isOn == true)
        let next = try await bench.search("pla", session: session)
        #expect(next.items.count == 3 && bench.spotlight.get(\.searches).count == 1)
        #expect(bench.settings.source == .indexFirst)
    }

    @Test func 看应用时没有结果_不请用户添加目录() async throws {
        bench.settings.source = .indexOnly
        let result = try await bench.search("plan", only: .apps)
        #expect(result.isDone && result.items.isEmpty && result.last?.emptyText == nil && result.last?.emptyActions.isEmpty == true)
    }

    @Test func 在文件夹里命中够了_也能临时补查系统() async throws {
        try prepare(.indexFirst, 0)
        bench.disk.folder(work)
        let hits = (0..<3).map { FileHit(path: "\(work)/里面/plan-\($0).md", kind: .file, level: 1, root: bench.workID) }
        bench.index.answer = { _ in IndexAnswer(hits: hits) }
        bench.spotlight.set { $0.names = [[file("\(work)/里面/Plan.app", kind: .folder)]] }
        let session = UUID(), here = FileToken.place(.init(root: nil, path: work)).token
        let local = try await bench.start("plan", [here], session: session)
        await local.task?.value
        #expect(local.isDone && local.items.count == 3 && bench.spotlight.get(\.searches).isEmpty)
        try #require(local.last?.controls.first { $0.id == "systemNames" }).toggle()
        let all = try await bench.start("plan", [here], session: session)
        await all.task?.value
        #expect(all.isDone && all.titles.contains("Plan.app") && all.items.count == 4)
    }
}
