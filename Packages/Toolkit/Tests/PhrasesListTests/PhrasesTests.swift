import AppKit
import Contracts
@testable import PhrasesList
import Testing
import ToolkitTestSupport

/// 只收文字，不碰系统剪贴板。
@MainActor private final class TextClipboard: Clipboard {
    var written: [String] = [], failure: ActionError?
    func write(_ content: Content) async throws(ActionError) {
        if let failure { throw failure }
        guard case .text(let text) = content else { throw .notAccepted }
        written.append(text)
    }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { throw .notAccepted }
}

/// 真实的运行时加本组件，短语文件放在临时目录里。
@MainActor private final class PhrasesBench {
    let bench = Bench(plugin: "phrases", PhrasesComponent.self), text = TextClipboard()
    var fakes: HostFakes { bench.fakes }
    /// 不是组件手里的那一个：改盘上的，组件内存里的不变。
    let shelf: PhraseStore, file: URL
    init(_ phrases: Phrase...) async throws {
        bench.addHostServices()
        bench.capabilities.register(.clipboard) { [text] _ in text }
        let folder = try bench.fakes.folders.make(.content, for: "phrases.list")
        shelf = PhraseStore(folder: folder); file = folder.appending(path: "phrases.json")
        for phrase in phrases { try await shelf.save(phrase) }
    }
    var component: PhrasesComponent { get throws { try bench.runtime.activate("phrases.list").0 as! PhrasesComponent } }

    @MainActor final class Answer { var batches: [SearchBatch] = [], task: Task<Void, Never>? }
    func start(_ text: String, tokens: [SearchToken] = [], session: UUID = UUID()) throws -> Answer {
        let answer = Answer()
        answer.task = try component.search("phrases", SearchRequest(session: session, text: text, tokens: tokens)) { answer.batches.append($0) }
        return answer
    }
    /// 最终的那一批。
    func search(_ text: String, session: UUID = UUID()) async throws -> SearchBatch {
        let answer = try start(text, session: session)
        await answer.task?.value
        let last = try #require(answer.batches.last)
        #expect(last.isFinal && answer.batches.dropLast().allSatisfy { !$0.isFinal } && last.failure == nil)
        return last
    }
    func act(_ id: String, on row: SearchResult) async throws(ActionError) {
        guard case .run(let run)? = row.actions.first(where: { $0.id == id })?.effect else { throw .notAccepted }
        try await run()
    }
}

@MainActor @Suite struct 搜短语 {
    private let company = Phrase(title: "公司地址", text: "虚构市样例路 88 号 3 栋 1201")

    // MARK: 找到

    @Test func 名称分四级_同级按名称排_内容排最后() async throws {
        let bench = try await PhrasesBench(Phrase(title: "备忘", text: "寄件地址写楼下"), company, Phrase(title: "地址簿", text: "一"), Phrase(title: "地址", text: "二"), Phrase(title: "备用地址", text: "三"))
        let found = try await bench.search("地址").items
        #expect(found.map(\.title) == ["地址", "地址簿", "备用地址", "公司地址", "备忘"] && found.map(\.level) == [0, 1, 3, 3, 4])
        let initials = try await bench.search("dz").items
        #expect(initials.map(\.title) == ["地址", "地址簿"] && initials.map(\.level) == [2, 2])
        for text in ["地址", "gsdz", "样例路"] { #expect(try await bench.search(text).items.contains { $0.id == company.id.uuidString }, "\(text)") }
    }
    @Test func 分词与命令一样_只看名称() async throws {
        let bench = try await PhrasesBench(company)
        #expect(try await bench.search("地址 公司").items.map(\.level) == [3])
        #expect(try await bench.search("样例路 虚构市").items.isEmpty)
    }
    @Test func 内容不分大小写与全半角_至少两个字_不比拼音() async throws {
        let bench = try await PhrasesBench(Phrase(title: "发票", text: "Ｐｏｐｄｏ 虚构公司\n税号 abc-1"))
        for text in ["popdo", "ＡＢＣ", "虚构", " 税号 "] { #expect(try await bench.search(text).items.map(\.level) == [4], "\(text)") }
        for text in ["税", "x", "xgs", "xugou"] { #expect(try await bench.search(text).items.isEmpty, "\(text)") }
    }
    @Test func 内容里同一个字的两种写法都认() async throws {
        let bench = try await PhrasesBench(Phrase(title: "店", text: "去 cafe\u{301} 坐坐"))
        #expect(try await bench.search("caf\u{E9}").items.count == 1)
    }

    // MARK: 一行的样子

    @Test func 起了标题的_第二行是内容_换行写成空格() async throws {
        let bench = try await PhrasesBench(Phrase(title: "客服回复", text: "您好，\n已经收到\r\n谢谢"))
        let row = try #require(try await bench.search("客服").items.first)
        #expect(row.subtitle == "您好， 已经收到 谢谢" && row.icon == .symbol("text.quote") && row.accessories == [.tag("短语")] && row.origin == "常用短语")
        #expect(row.category == nil && row.shortcut == nil)
        #expect(row.actions.map(\.title) == ["复制", "编辑…"] && row.actions.map(\.key) == [nil, nil])
        let symbols = row.actions.map(\.symbol) + PhrasesComponent.manifest.actions.map(\.symbol) + ["text.quote", "gearshape"]
        #expect(symbols.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
    }
    /// 最窄的字母也要占满一行：第二行最宽也不到 600 点。
    @Test func 内容给够一整行_放不下的省略末尾_再长才截掉() async throws {
        let bench = try await PhrasesBench(Phrase(title: "长", text: String(repeating: "i", count: 201)), Phrase(title: "长的", text: String(repeating: "i", count: 200)))
        let found = try await bench.search("长").items
        #expect(found.map(\.subtitle) == [String(repeating: "i", count: 200) + "…", String(repeating: "i", count: 200)] && found.allSatisfy(\.subtitleKeepsStart))
        #expect(NSAttributedString(string: String(repeating: "i", count: 200), attributes: [.font: NSFont.systemFont(ofSize: 12)]).size().width > 590)
    }
    @Test func 来源声明排在文件前面_不归类() { #expect(PhrasesComponent.manifest.sources.map(\.leadsFiles) == [true] && PhrasesComponent.manifest.sources[0].categories.isEmpty) }
    @Test func 没标题的_名称是第一个非空行_只有一行() async throws {
        let bench = try await PhrasesBench(Phrase(text: "\n  \n 您好，已收到 \n稍后回复"))
        let row = try #require(try await bench.search("您好").items.first)
        #expect(row.title == "您好，已收到" && row.level == 1 && row.subtitle == nil)
        let inside = try #require(try await bench.search("稍后").items.first)
        #expect(inside.title == "您好，已收到" && inside.level == 4 && inside.subtitle == "…  您好，已收到  稍后回复")
    }
    @Test func 没标题的_名称只取前六十字_后面的按内容找() async throws {
        let line = String(repeating: "一", count: 58) + "地址样例路"
        let bench = try await PhrasesBench(Phrase(text: "\n" + line + "\n第二行"))
        let row = try #require(try await bench.search("地址").items.first)
        #expect(row.title == String(line.prefix(60)) && row.level == 3 && row.subtitle == nil)
        #expect(try await bench.search("样例").items.map(\.level) == [4])
        #expect(try await bench.search("yangli").items.isEmpty)
    }
    @Test func 只有内容命中的_第二行从命中处之前十个字起() async throws {
        let bench = try await PhrasesBench(Phrase(title: "甲", text: "一二三四五六七八九十子丑寅\n卯样例路 88 号"), Phrase(title: "乙", text: "一二三四五六七八九十样例"), Phrase(title: "丙", text: "零一二三四五六七八九十样例"))
        let found = Dictionary(uniqueKeysWithValues: try await bench.search("样例").items.map { ($0.title, $0.subtitle) })
        #expect(found == ["甲": "…六七八九十子丑寅 卯样例路 88 号", "乙": "一二三四五六七八九十样例", "丙": "…一二三四五六七八九十样例"])
    }
    @Test func 至多列五条_还有的写在底栏() async throws {
        let bench = try await PhrasesBench(company, Phrase(title: "地址 1", text: "一"), Phrase(title: "地址 2", text: "一"), Phrase(title: "地址 10", text: "一"), Phrase(title: "记事", text: "地址在内容里"))
        let five = try await bench.search("地址")
        #expect(five.items.map(\.title) == ["地址 1", "地址 2", "地址 10", "公司地址", "记事"] && five.status == nil)
        try await bench.shelf.save(Phrase(title: "记账", text: "也有地址"))
        try bench.component.searchEnded(UUID())   // 不是这一次的，不理
        #expect(try await bench.search("地址").items.count == 5)
        let fresh = try await PhrasesBench(company, Phrase(title: "地址 1", text: "一"), Phrase(title: "地址 2", text: "一"), Phrase(title: "地址 10", text: "一"), Phrase(title: "记事", text: "地址在内容里"), Phrase(title: "记账", text: "也有地址"))
        let six = try await fresh.search("地址")
        #expect(six.items.map(\.title) == five.items.map(\.title) && six.status == "短语只列出前 5 条")
    }

    // MARK: 先后

    @Test func 名称先给_内容后给_每批都是全部() async throws {
        let bench = try await PhrasesBench(company, Phrase(title: "备忘", text: "寄件地址")), session = UUID()
        // 还没读进内存：两批都等读完。
        let first = try bench.start("地址", session: session)
        #expect(first.batches.isEmpty)
        await first.task?.value
        #expect(first.batches.map { $0.items.map(\.title) } == [["公司地址"], ["公司地址", "备忘"]] && first.batches.map(\.isFinal) == [false, true])
        let second = try bench.start("公司", session: session)
        #expect(second.batches.map { $0.items.map(\.title) } == [["公司地址"]] && !second.batches[0].isFinal)
        await second.task?.value
        #expect(second.batches.map(\.isFinal) == [false, true])
    }
    @Test func 空输入与带标签时零条_不读文件() async throws {
        let bench = try await PhrasesBench()
        try Data("坏的".utf8).write(to: bench.file)
        let token = SearchToken(id: "1", source: "files", title: "合同", symbol: "folder", value: "dir:合同", trail: [])
        for answer in [try bench.start(""), try bench.start(" \n"), try bench.start("地址", tokens: [token])] {
            #expect(answer.task == nil && answer.batches.count == 1 && answer.batches[0].isFinal && answer.batches[0].items.isEmpty && answer.batches[0].notices.isEmpty)
        }
    }
    @Test func 换了词_旧查询晚到的不给() async throws {
        let bench = try await PhrasesBench(company), session = UUID()
        let old = try bench.start("公司", session: session), new = try bench.start("地址", session: session)
        await old.task?.value; await new.task?.value
        #expect(old.batches.isEmpty && new.batches.last?.items.count == 1)
        // 已经在内存里的：旧的只有当场那一批。
        let ready = try bench.start("公司", session: session), blank = try bench.start("", session: session)
        await ready.task?.value
        #expect(ready.batches.map(\.isFinal) == [false] && blank.batches.map(\.isFinal) == [true])
    }
    @Test func 取消后内容就不比了() async throws {
        let search = await PhraseSearch([company])
        let task = Task { () throws -> Int in
            withUnsafeCurrentTask { $0?.cancel() }
            return try search.adding(contentOf: "样例", to: []).count
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
    @Test func 收起后晚到的不给_停用时等查询结束() async throws {
        let bench = try await PhrasesBench(company), session = UUID()
        let closed = try bench.start("地址", session: session)
        try bench.component.searchEnded(session)
        await closed.task?.value
        #expect(closed.batches.isEmpty)
        let stopped = try bench.start("地址"), component = try bench.component
        try await component.shutdown()
        #expect(stopped.batches.isEmpty && bench.bench.ledger.entries(of: "phrases.list").isEmpty)
        try await component.shutdown()   // 可以重来
    }

    // MARK: 动作

    @Test func 复制的字逐字相同() async throws {
        let text = "  第一行\r\n第二行\n\n👩‍👩‍👧‍👦 e\u{301}\t "
        let bench = try await PhrasesBench(Phrase(title: "样子", text: text)), session = UUID()
        let row = try #require(try await bench.search("样子", session: session).items.first)
        try bench.component.searchEnded(session)   // 面板先收起
        try await bench.act("copy", on: row)
        #expect(bench.text.written.map { Array($0.utf8) } == [Array(text.utf8)])
    }
    @Test func 复制按编号重新取_删掉了的不碰剪贴板() async throws {
        var phrase = company
        let bench = try await PhrasesBench(phrase), session = UUID()
        let row = try #require(try await bench.search("地址", session: session).items.first)
        try bench.component.searchEnded(session)
        phrase.text = "改过的"
        try await bench.shelf.save(phrase)
        try await bench.act("copy", on: row)
        #expect(bench.text.written == ["改过的"])
        // 上一次复制读进来的没有留着，不然看不出它已经删掉。
        try await bench.shelf.delete(phrase.id)
        await #expect(throws: ActionError.failed(.file, "这条短语已删除")) { try await bench.act("copy", on: row) }
        try Data("坏的".utf8).write(to: bench.file)
        await #expect(throws: ActionError.failed(.file, "短语读不出来")) { try await bench.act("copy", on: row) }
        #expect(bench.text.written == ["改过的"])
    }
    @Test func 写剪贴板失败原样交出去() async throws {
        let bench = try await PhrasesBench(company), failure = ActionError.failed(.clipboard, "没能写入剪贴板，再试一次")
        let row = try #require(try await bench.search("地址").items.first)
        bench.text.failure = failure
        await #expect(throws: failure) { try await bench.act("copy", on: row) }
    }
    @Test func 编辑与新建只带编号去设置() async throws {
        let bench = try await PhrasesBench(company)
        let row = try #require(try await bench.search("地址").items.first)
        try await bench.act("edit", on: row)
        try await bench.bench.run("phrases.list.new")
        try await bench.bench.run("phrases.list.prepare", from: .settings)
        #expect(bench.fakes.reveal.targets == [.feature("phrases", anchor: "phrases", argument: "edit:\(company.id.uuidString)"), .feature("phrases", anchor: "phrases", argument: "new")])
    }

    // MARK: 读不出来，丢掉内存

    @Test(arguments: ["不是 JSON", #"{"version":2,"phrases":{}}"#]) func 读不出来与新版存的_写一行提示_带去设置(_ content: String) async throws {
        let bench = try await PhrasesBench()
        try Data(content.utf8).write(to: bench.file)
        let batch = try await bench.search("地址")
        #expect(batch.items.isEmpty && batch.notices.map(\.text) == ["短语读不出来"] && batch.notices[0].category == nil)
        let button = try #require(batch.notices[0].button)
        #expect(button.title == "去设置")
        guard case .run(let run) = button.effect else { Issue.record("不是执行"); return }
        try await run()
        #expect(bench.fakes.reveal.targets == [.feature("phrases", anchor: "phrases")])
        #expect(try Data(contentsOf: bench.file) == Data(content.utf8))
    }
    @Test func 没有数据目录也只是一行提示() async throws {
        let bench = try await PhrasesBench()
        bench.fakes.folders.error = .failed(.file, "无法创建数据目录")
        #expect(try await bench.search("地址").notices.map(\.text) == ["短语读不出来"])
    }
    @Test func 没有短语时什么都不显示() async throws {
        let bench = try await PhrasesBench(), batch = try await bench.search("地址")
        #expect(batch.items.isEmpty && batch.notices.isEmpty && batch.status == nil)
    }
    @Test func 面板开着时用内存里的_收起后丢掉() async throws {
        let bench = try await PhrasesBench(company), session = UUID()
        _ = try await bench.search("地址", session: session)
        try await bench.shelf.delete(company.id)
        #expect(try await bench.search("公司", session: session).items.count == 1)
        let component = try bench.component
        component.searchEnded(session)
        #expect(await eventually { component.work.isEmpty })
        #expect(try await bench.search("地址").items.isEmpty)
    }

    // MARK: 清单

    @Test func 清单照规格() {
        let manifest = PhrasesComponent.manifest, source = manifest.sources[0]
        #expect(manifest.id == "phrases.list" && manifest.title == "常用短语" && manifest.enabledByDefault && manifest.permissions.isEmpty && manifest.background == nil)
        #expect(manifest.sources.count == 1 && source.id == "phrases" && source.title == "短语" && source.order == 15 && !source.understandsTokens && source.categories.isEmpty && !source.answersBlank)
        #expect(manifest.declaredCapabilities == [Capability.dataFolder.id, Capability.clipboard.id, Capability.reveal.id, Capability.files.id] && manifest.data == [DataDeclaration(kind: .content, title: "常用短语")])
        let new = manifest.actions[0], prepare = manifest.actions[1]
        #expect(new.id == "phrases.list.new" && new.title == "新建短语…" && new.entries == [.menu, .search, .hotkey] && new.suggestedKey == nil && new.aliases == ["片段", "常用语", "快捷短语", "模板"])
        #expect(prepare.id == "phrases.list.prepare" && prepare.entries == [.settings])
    }
}
