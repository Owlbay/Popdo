import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 一次问几类：默认的「文件」模式同时要文件夹与文件（规格 search-modes 第 7 节）。磁盘、索引、系统搜索都是替身。
@MainActor @Suite struct 一次问几类 {
    private let bench = FilesBench()
    private static let work = FilesBench.work, both: Set<SearchCategory> = [.folders, .files]

    private func ask(_ text: String, scope: Set<SearchCategory> = Self.both) async throws -> FilesBench.Answer { try await bench.search(text, scope: scope) }
    /// 从 Popdo 打开过，也还在。
    private func opened(_ name: String, kind: FileHit.Kind = .file) {
        let path = Self.work + "/" + name
        bench.disk.put(path, .found(FileFacts(kind: kind)))
        bench.settings.opens.add(path, id: FileHit(path: path, kind: kind, level: 0).openID)
    }

    @Test func 文件夹与文件一起列_按像不像混排_应用不列() async throws {
        bench.spotlight.set { $0.names = [[file("\(Self.work)/报价单.md"), file("\(Self.work)/报价", kind: .folder), file("\(Self.work)/旧报价", kind: .folder), file("\(Self.work)/报价助手.app", kind: .folder)]] }
        let answer = try await ask("报价")
        #expect(answer.isDone && answer.titles == ["报价", "报价单.md", "旧报价"] && answer.items.map(\.category) == [.folders, .files, .folders])
        #expect(answer.last?.counts == [.folders: SearchCount(value: 2, isExact: true), .files: SearchCount(value: 1, isExact: true)])
    }
    @Test func 有筛选_结果没到时就给_种类与大小都在() async throws {
        for text in ["报价", ""] {
            let answer = try await bench.start(text, scope: Self.both)
            #expect(answer.batches.first?.controls.map(\.id) == ["filter"], "「\(text)」")
            await answer.task?.value
            let filter = try #require(answer.last?.controls.first { $0.id == "filter" }?.menu)
            #expect(filter().map(\.id).starts(with: ["kind", "time", "size"]), "「\(text)」")
        }
    }

    // MARK: 空白时

    @Test func 空白时列最近打开过的文件与文件夹_刚打开的在前() async throws {
        try bench.addRoots()
        opened("前天.md"); opened("合同夹", kind: .folder); opened("今天.md")
        let answer = try await ask(" ")
        #expect(answer.isDone && answer.titles == ["今天.md", "合同夹", "前天.md"] && answer.notices.isEmpty && bench.index.queries.isEmpty && bench.spotlight.get(\.searches).isEmpty)
    }
    @Test(arguments: [false, true]) func 空白时没有打开过的_又没选过目录_给选目录卡_点过不用也给(declined: Bool) async throws {
        bench.spotlight.set { $0.missing = nil }; bench.settings.hasDeclinedFolders = declined
        let answer = try await ask("")
        #expect(answer.isDone && answer.items.isEmpty && answer.last?.notices.map(\.id) == ["setup"] && bench.spotlight.get(\.searches).isEmpty && bench.disk.opened.isEmpty)
        // 只看文件的照旧不给。
        #expect(try await bench.search("", only: .files).notices.isEmpty)
    }
    /// 「文件夹」另开一个模式时，「文件」只要文件：面板写成 `scope: [.files]`，与从「全部文件」进来的 `category: .files` 不同。
    @Test func 空白时只要文件的一组_列打开过的文件_没有就给选目录卡() async throws {
        bench.spotlight.set { $0.missing = nil }
        let card = try await ask("", scope: [.files]); #expect(card.isDone && card.items.isEmpty && card.last?.notices.map(\.id) == ["setup"])
        opened("合同夹", kind: .folder); opened("今天.md")
        let answer = try await ask("", scope: [.files]); #expect(answer.isDone && answer.titles == ["今天.md"] && answer.notices.isEmpty)
    }
    @Test func 空白时有打开过的就不给卡_中途也不闪() async throws {
        bench.spotlight.set { $0.missing = nil }; opened("今天.md")
        let answer = try await ask("")
        #expect(answer.isDone && answer.titles == ["今天.md"] && answer.batches.allSatisfy(\.notices.isEmpty))
    }
    @Test func 空白时打开过的迟迟看不到_先不出卡_看过了确实不在才补() async throws {
        bench.spotlight.set { $0.missing = nil }; opened("没了.md")
        let path = Self.work + "/没了.md"
        bench.disk.put(path, .missing); bench.disk.stick(path); defer { bench.disk.unstick() }
        let answer = try await bench.start("", scope: Self.both)
        #expect(await eventually { answer.isDone } && answer.batches.allSatisfy(\.notices.isEmpty) && bench.disk.stuckCalls == 1)
        bench.disk.unstick(); await answer.task?.value
        #expect(answer.isDone && answer.items.isEmpty && answer.last?.notices.map(\.id) == ["setup"])
    }
    @Test func 空白时选过目录_或系统搜索开着_写输入文件名() async throws {
        let on = try await ask("")
        #expect(on.isDone && on.notices.isEmpty && on.last?.emptyText == "输入文件名")
        bench.spotlight.set { $0.missing = nil }; try bench.addRoots()
        let added = try await ask("")
        #expect(added.isDone && added.notices.isEmpty && added.last?.emptyText == "输入文件名")
    }

    // MARK: 写了字

    @Test func 没找到时没有没找到文件那行小字() async throws {
        bench.spotlight.set { $0.missing = nil }; try bench.addRoots()
        #expect(try await bench.search("流水").last?.missNotice != nil)
        let answer = try await ask("流水")
        #expect(answer.isDone && answer.items.isEmpty && answer.batches.allSatisfy { $0.missNotice == nil } && answer.last?.emptyText?.hasPrefix("没有结果") == true)
    }
    @Test func 名额用满时底栏说只列出前多少项_一类满了就算_凑起来够数的不算() async throws {
        func give(folders: Int, files: Int) {
            bench.spotlight.set { $0.names = [(0..<folders).map { file("\(Self.work)/报价夹\($0)", kind: .folder) } + (0..<files).map { file("\(Self.work)/报价\($0).md") }] }
        }
        for (folders, files, count) in [(0, 201, 200), (3, 201, 203), (201, 3, 203), (201, 201, 400)] {
            give(folders: folders, files: files); let answer = try await ask("报价")
            #expect(answer.items.count == count && answer.last?.status == "只列出前 \(count) 项，再多写几个字")
        }
        for (folders, files) in [(150, 150), (200, 200)] {
            give(folders: folders, files: files); let answer = try await ask("报价")
            #expect(answer.items.count == folders + files && answer.last?.status == nil)
        }
        // 索引自己只给前 200 条，并说后面还有。
        bench.spotlight.set { $0.names = [] }; try bench.addRoots()
        bench.index.answer = { _ in IndexAnswer(hits: (0..<200).map { FileHit(path: "\(Self.work)/报价\($0).md", kind: .file, level: 1) }, counts: [.files: SearchCount(value: 200, isExact: false)]) }
        #expect(try await ask("报价").last?.status == "只列出前 200 项，再多写几个字")
    }

    @Test func 在文件夹里不另筛_应用也列() async throws {
        bench.disk.folder(Self.work); bench.disk.folder(Self.work + "/合同"); bench.disk.put(Self.work + "/报价.md"); bench.disk.folder(Self.work + "/助手.app")
        let place = FileToken.place(.init(root: nil, path: Self.work)).token
        let all = try await bench.start("", [place]).followed(), answer = try await bench.start("", [place], scope: Self.both).followed()
        #expect(answer.isDone && answer.items.count == 3 && answer.titles == all.titles && answer.items.contains { $0.category == .apps })
    }

    // MARK: 不是两类都要

    @Test func 一类也不沾时当场答零条_不建索引_也不问系统() {
        let place = FileToken.place(.init(root: nil, path: Self.work)).token
        bench.settings.searchesContent = true
        for (text, tokens) in [("", []), ("报价", []), ("", [place]), ("", [FileToken.choosing(text: "").token])] as [(String, [SearchToken])] {
            let answer = FilesBench.Answer()
            answer.task = bench.bench.router.search("files", SearchRequest(session: UUID(), text: text, tokens: tokens, scope: [.commands])) { answer.batches.append($0) }
            #expect(answer.task == nil && answer.batches.count == 1 && answer.isDone && answer.items.isEmpty && answer.notices.isEmpty && answer.last?.controls.isEmpty == true && answer.last?.emptyActions.isEmpty == true, "「\(text)」")
        }
        #expect(bench.index.applied.isEmpty && bench.index.queries.isEmpty && bench.disk.opened.isEmpty && bench.disk.looked.isEmpty && bench.spotlight.get { $0.probes.isEmpty && $0.searches.isEmpty })
    }
    @Test func 里面只有一类归这里的_等于只看那一类_应用不在文件夹里时答空() async throws {
        bench.spotlight.set { $0.names = [[file("\(Self.work)/报价单.md"), file("\(Self.work)/报价", kind: .folder)]] }
        #expect(try await ask("报价", scope: [.apps, .files]).titles == ["报价单.md"])
        #expect(try await ask("报价", scope: [.folders, .commands]).titles == ["报价"])
        #expect(try await ask("", scope: [.folders]).titles.first == "个人")
        let apps = try await ask("报价", scope: [.apps, .commands]); #expect(apps.isDone && apps.items.isEmpty && apps.last?.emptyText == nil)
    }
}
