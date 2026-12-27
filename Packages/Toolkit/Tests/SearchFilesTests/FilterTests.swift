import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 输入行右侧的「筛选」：每一项都等于手打一个条件。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) final class 筛选 {
    private let bench = FilesBench()
    private var contracts: String { FilesBench.contracts }

    private func menu(_ answer: FilesBench.Answer) throws -> [SearchResult.Action] {
        let open = try #require(answer.last?.controls.first { $0.id == "filter" }?.menu)
        return open()
    }
    private func list(_ group: String, _ answer: FilesBench.Answer) async throws -> [SearchResult.Action] {
        guard case .submenu(let load)? = try menu(answer).first(where: { $0.id == group })?.effect else { throw ActionError.notAccepted }
        return try await load()
    }
    private func choose(_ group: String, _ title: String, _ answer: FilesBench.Answer) async throws -> (text: String, tokens: [SearchToken]) {
        try #require(bench.rewrite(try await list(group, answer).first { $0.title == title }))
    }
    private func ask(_ text: String, _ tokens: [SearchToken] = [], only category: SearchCategory? = .files) async throws -> FilesBench.Answer {
        let answer = try await bench.start(text, tokens, only: category)
        await answer.task?.value
        return answer
    }
    private func titles(_ text: String, _ tokens: [SearchToken] = [], only category: SearchCategory?) async throws -> [String] { try menu(try await ask(text, tokens, only: category)).map(\.title) }
    private func written(_ text: String) -> [SearchToken] { FilesComponent.lift("files", text + " ")?.tokens ?? [] }
    private func checked(_ group: String, _ answer: FilesBench.Answer) async throws -> [String] { try await list(group, answer).filter(\.isOn).map(\.title) }

    // MARK: 里面有什么

    @Test func 在文件与文件夹类和浏览时才有_文件夹与应用只有时间() async throws {
        let answer = try await ask("报价"), menu = try menu(answer), filter = try #require(answer.last?.controls.last)
        #expect(filter.title == "筛选" && !filter.isOn && filter.symbol?.isEmpty == false && menu.map(\.title) == ["种类", "时间", "大小", "正文"] && menu.map(\.startsGroup) == [false, false, false, true])
        #expect(try await list("kind", answer).map(\.title) == ["图片", "影片", "音频", "文稿", "压缩包", "代码"])
        #expect(try await list("time", answer).map(\.title) == ["今天", "昨天", "最近 7 天", "本月", "今年"])
        #expect(try await list("size", answer).map(\.title) == ["大于 10 MB", "大于 100 MB", "大于 1 GB"])
        for text in ["报价", ""] { #expect(try await titles(text, only: .folders) == ["时间"]) }
        #expect(try await ask("", only: .files).last?.controls.map(\.title) == ["筛选"])

        bench.disk.folder(contracts); bench.disk.put("\(contracts)/报价.md"); let place = FileToken.place(.init(root: nil, path: contracts)).token
        #expect(try await titles("", [place], only: nil).starts(with: ["种类", "时间", "大小"]))
        for category in [SearchCategory.folders, .apps] { #expect(try await titles("报", [place], only: category) == ["时间"], "\(category)") }
        // 「全部」里、选目录时、文件夹读不了时没有。
        for (text, tokens) in [("报价", []), ("", []), ("", [FileToken.choosing(text: "").token]), ("", [FileToken.place(.init(root: nil, path: "/没有")).token])] as [(String, [SearchToken])] {
            #expect(try await ask(text, tokens, only: nil).last?.controls.isEmpty == true, "\(text) \(tokens)")
        }
    }
    @Test(arguments: [("kind", "图片", "种类:图片"), ("kind", "影片", "种类:影片"), ("kind", "音频", "种类:音频"), ("kind", "文稿", "种类:文稿"), ("kind", "压缩包", "种类:压缩包"), ("kind", "代码", "种类:代码"),
                      ("time", "今天", "改于:今天"), ("time", "昨天", "改于:昨天"), ("time", "本月", "改于:本月"), ("time", "今年", "改于:今年"),
                      ("size", "大于 10 MB", "大小:>10mb"), ("size", "大于 100 MB", "大小:>100mb"), ("size", "大于 1 GB", "大小:>1gb")])
    func 每一项与手打的写法得到同样的标签和同样的查询(_ group: String, _ title: String, _ text: String) async throws { try await compare(group, title, text) }
    @Test func 最近7天与手打的写法得到同样的标签和同样的查询() async throws { try await compare("time", "最近 7 天", "改于:最近7天") }
    private func compare(_ group: String, _ title: String, _ text: String) async throws {
        try bench.addRoots()
        let next = try await choose(group, title, ask("报价")), typed = try #require(FilesComponent.lift("files", "报价 \(text) "))
        #expect(next.text == "报价" && next.tokens.count == 1 && next.tokens.allSatisfy(\.isFilter))
        #expect(next.tokens.map(\.value) == typed.tokens.map(\.value) && next.tokens.map(\.title) == typed.tokens.map(\.title))
        let chosen = try await ask(next.text, next.tokens), query = bench.index.queries.last
        _ = try await ask("报价", typed.tokens)
        #expect(query?.hasFilters == true && query == bench.index.queries.last)
        // 再点一次是去掉。
        #expect(try await checked(group, chosen) == [title])
        let off = try await choose(group, title, chosen); #expect(off.text == "报价" && off.tokens.isEmpty)
    }

    // MARK: 加上、换掉、去掉

    @Test func 同一项里换着选是替换_别的标签_文字与先后都留着() async throws {
        let folder = FileToken.folder("合同").token, answer = try await ask("报价 -草稿", [folder] + written("种类:图片") + written("改于:今天") + written("ext:pdf"))
        #expect(try await choose("kind", "影片", answer).tokens.map(\.title) == ["合同", "影片", "今天", "PDF"])
        let next = try await choose("size", "大于 1 GB", answer)
        #expect(next.text == "报价 -草稿" && next.tokens.first == folder && next.tokens.dropLast().map(\.title) == ["合同", "图片", "今天", "PDF"] && next.tokens.last?.value == written("大小:>1gb")[0].value)
        #expect(try await choose("time", "今天", answer).tokens.map(\.title) == ["合同", "图片", "PDF"])
    }
    @Test func 手打的并列标签都画勾_选别的全部替掉_点其中一个只去掉它() async throws {
        let answer = try await ask("报价", written("种类:图片") + written("种类:影片") + written("大小:>1mb") + written("大小:<5mb"))
        #expect(try await checked("kind", answer) == ["图片", "影片"])
        #expect(try await checked("size", answer).isEmpty)
        #expect(try await choose("kind", "音频", answer).tokens.map(\.value) == ["kind:audio", "size:>1000000b", "size:<5000000b"])
        #expect(try await choose("kind", "图片", answer).tokens.map(\.value) == ["kind:movie", "size:>1000000b", "size:<5000000b"])
        #expect(try await choose("size", "大于 10 MB", answer).tokens.map(\.value) == ["kind:image", "kind:movie", "size:>10000000b"])
    }
    @Test func 写完整了还没打空格的也算_换掉时从文字里拿走_选别的项不动它() async throws {
        let answer = try await ask("报价 种类:图片")
        #expect(try await checked("kind", answer) == ["图片"])
        let swapped = try await choose("kind", "影片", answer), off = try await choose("kind", "图片", answer), other = try await choose("time", "今天", answer)
        #expect(swapped.text == "报价" && swapped.tokens.map(\.title) == ["影片"] && off.text == "报价" && off.tokens.isEmpty)
        #expect(other.text == "报价 种类:图片" && other.tokens.map(\.title) == ["今天"])
    }
    @Test func 正在浏览时只在这个文件夹里生效_只看这一层还在() async throws {
        bench.disk.folder(contracts); bench.disk.put("\(contracts)/盖章页.jpg"); bench.disk.put("\(contracts)/报价.md")
        bench.spotlight.set { $0.names = [[file("\(FilesBench.contracts)/里/旧.png"), file("\(FilesBench.work)/外.png")]] }
        let place = FileToken.place(.init(root: nil, path: contracts)).token, next = try await choose("kind", "图片", ask("", [place], only: nil))
        #expect(next.tokens.first == place && next.tokens.map(\.title) == ["合同", "图片"])
        let inside = try await ask(next.text, next.tokens, only: nil)
        #expect(inside.titles == ["盖章页.jpg", "旧.png"] && inside.last?.controls.map(\.title) == ["按时间", "只看这一层", "筛选"] && bench.spotlight.get(\.searches).last?.scopes == [contracts])
    }

    // MARK: 正文

    @Test func 正文是开关_开着时右侧另有实心的_系统搜索关着就不列() async throws {
        func contents(_ answer: FilesBench.Answer) throws -> SearchResult.Action? { try menu(answer).first { $0.id == "contents" } }
        let answer = try await ask("报价"), off = try #require(try contents(answer))
        guard case .run(let run) = off.effect, !off.isOn, off.staysOpen else { Issue.record("不是开关"); return }
        try await run(); #expect(bench.settings.searchesContent)
        let on = try await ask("报价")
        #expect(try contents(on)?.isOn == true && on.last?.controls.map(\.title) == ["正文", "筛选"] && on.last?.controls.first?.isOn == true && on.last?.controls.first?.menu == nil)
        let blank = try await ask(""), folders = try await ask("报价", only: .folders)
        #expect(blank.last?.controls.map(\.title) == ["正文", "筛选"] && folders.last?.controls.map(\.title) == ["筛选"])
        bench.settings.searchesContent = false; bench.spotlight.set { $0.missing = nil }
        let none = try await ask("报价"); #expect(try contents(none) == nil)
    }
    @Test func 还没问过系统搜索的_展开时才问_开着就补上_关着一直不列() async throws {
        for isOn in [true, false] {
            let bench = FilesBench(); bench.spotlight.set { $0.missing = isOn ? [] : nil }; bench.disk.folder(contracts); bench.disk.put("\(contracts)/甲.md")
            let answer = try await bench.start("", [FileToken.place(.init(root: nil, path: contracts)).token]); await answer.task?.value
            #expect(bench.spotlight.get(\.probes).isEmpty)
            let count = answer.batches.count
            #expect(try menu(answer).map(\.id) == ["kind", "time", "size"])
            #expect(await eventually { !bench.spotlight.get(\.probes).isEmpty && (!isOn || answer.batches.count == count + 1) })
            try await Task.sleep(for: .milliseconds(20)); #expect(answer.batches.count == (isOn ? count + 1 : count))
            #expect(try menu(answer).map(\.id) == ["kind", "time", "size"] + (isOn ? ["contents"] : []))
        }
    }

    // MARK: 结果还在路上

    @Test func 每次问都先给筛选_与上次问的一模一样也给() async throws {
        bench.spotlight.set { $0.names = [[file("\(FilesBench.work)/报价.md")]] }
        let session = UUID(), first = try await bench.start("报价", session: session, only: .files)
        #expect(first.batches.count == 1 && !first.isDone && first.last?.controls.map(\.id) == ["filter"]); await first.task?.value
        let again = try await bench.start("报价", session: session, only: .files)
        // 这期间面板可能看过「命令」、已经清空。只带按钮，面板才认得出不是答复，不拿它盖掉还列着的。
        let head = try #require(again.last)
        #expect(again.batches.count == 1 && !head.isFinal && head.controls.map(\.id) == ["filter"] && head.items.isEmpty && head.unlisted.isEmpty && head.counts.isEmpty && head.notices.isEmpty && head.status == nil)
        await again.task?.value; #expect(again.titles == ["报价.md"])
        let all = try await bench.start("报价", session: session); #expect(all.batches.isEmpty)   // 「全部」里没有按钮，不必先给
    }
}
