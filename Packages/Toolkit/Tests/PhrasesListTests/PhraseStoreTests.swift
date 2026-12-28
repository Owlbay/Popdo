import Foundation
@testable import PhrasesList
import Testing

/// 一个临时目录，用完删掉。
private final class Shelf {
    let folder = FileManager.default.temporaryDirectory.appending(path: "Phrases-\(UUID().uuidString)")
    var file: URL { folder.appending(path: "phrases.json") }
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    deinit {
        try? allow(0o700, folder)
        try? FileManager.default.removeItem(at: folder)
    }
    func allow(_ mode: Int, _ place: URL) throws { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: place.path) }
    func put(_ text: String) throws { try Data(text.utf8).write(to: file) }
    var data: Data { get throws { try Data(contentsOf: file) } }
    var names: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() } }
    /// 另开一个来读，不靠内存里的那份。
    func reread() async throws -> [Phrase] { try await PhraseStore(folder: folder).all() }
    func fill(_ count: Int) async throws -> [Phrase] {
        let phrases = (0..<count).map { Phrase(title: "第 \($0) 条", text: "内容", created: day) }
        let list = phrases.map { #"{"id":"\#($0.id)","title":"\#($0.title!)","text":"内容","created":"2026-12-28T10:00:00Z","modified":"2026-12-28T10:00:00Z"}"# }
        try put(#"{"version":1,"phrases":[\#(list.joined(separator: ","))]}"#)
        return phrases
    }
}
private let day = Date(timeIntervalSince1970: 1_798_452_000)   // 2026-12-28T10:00:00Z
private let newer = #"{"version":2,"phrases":{"不认识的写法":true}}"#

@Suite struct 短语的存取 {
    @Test func 没有文件是零条_只读不建文件() async throws {
        let shelf = try Shelf()
        #expect(try await PhraseStore(folder: shelf.folder).all().isEmpty)
        #expect(try shelf.names.isEmpty)
    }
    @Test func 增改删后重新读出一致() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder)
        // 日期带零头，存到秒：内存里的与盘上的也要一样。
        var home = Phrase(title: "公司地址", text: "虚构市样例路 88 号", created: day + 0.7), reply = Phrase(text: "您好", created: day)
        try await store.save(home); try await store.save(reply)
        #expect(try await store.all() == shelf.reread())
        #expect(try await store.all().map(\.id) == [home.id, reply.id])

        home.text = "虚构市样例路 99 号"; home.modified = day + 60
        try await store.save(home)
        let changed = try await shelf.reread()
        #expect(try await store.all() == changed)
        #expect(changed.map(\.text) == ["虚构市样例路 99 号", "您好"] && changed[0].created == day && changed[0].modified == day + 60)

        try await store.delete(home.id)
        #expect(try await store.all() == shelf.reread())
        #expect(try await store.all() == [reply])
        reply.title = "问候"
        try await store.save(reply)
        #expect(try await shelf.reread() == [reply])
        #expect(try shelf.names == ["phrases.json"])   // 临时文件不留下
    }
    @Test func 文件照规格的样子() async throws {
        let shelf = try Shelf(), phrase = Phrase(title: "公司地址", text: "a/b", created: day)
        try await PhraseStore(folder: shelf.folder).save(phrase)
        let root = try #require(try JSONSerialization.jsonObject(with: shelf.data) as? [String: Any])
        #expect(root["version"] as? Int == 1 && Set(root.keys) == ["version", "phrases"])
        #expect(root["phrases"] as? [[String: String]] == [["id": phrase.id.uuidString, "title": "公司地址", "text": "a/b", "created": "2026-12-28T10:00:00Z", "modified": "2026-12-28T10:00:00Z"]])
    }
    @Test(arguments: ["第一行\n第二行\r\n\r第四行\n", "  前后都有空格\t ", "👩‍👩‍👧‍👦 🇨🇳 é e\u{301}", "\"引号\" \\反斜杠/ \u{0}\u{2028}\u{FEFF}"])
    func 内容原样(_ text: String) async throws {
        let shelf = try Shelf()
        try await PhraseStore(folder: shelf.folder).save(Phrase(text: text))
        // 逐字节比：== 会把写法不同、看着一样的字当成相同。
        #expect(try await Array(shelf.reread()[0].text.utf8) == Array(text.utf8))
    }
    @Test func 空白标题存成没有标题() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder)
        try await store.save(Phrase(title: " \n ", text: "一")); try await store.save(Phrase(title: "", text: "二"))
        #expect(try await shelf.reread().allSatisfy { $0.title == nil })
        #expect(try await store.all().allSatisfy { $0.title == nil })
    }
    @Test func 同时存两条都在() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder), phrases = (0..<20).map { Phrase(text: "\($0)", created: day) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for phrase in phrases { group.addTask { try await store.save(phrase) } }
            try await group.waitForAll()
        }
        #expect(try await Set(shelf.reread().map(\.id)) == Set(phrases.map(\.id)))
        #expect(try await store.all() == shelf.reread())
    }
    @Test func 读过就留在内存_丢掉后重新读() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder)
        try await store.save(Phrase(text: "一", created: day))
        _ = try await shelf.fill(3)
        #expect(try await store.all().count == 1)
        await store.forget()
        #expect(try await store.all().count == 3)
    }
    @Test func 删已经不在的_说不在了_不动文件() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder)
        try await store.save(Phrase(text: "一"))
        let before = try shelf.data
        await #expect(throws: PhraseError.gone) { try await store.delete(UUID()) }
        #expect(try shelf.data == before)
    }

    // MARK: 上限

    @Test func 第501条不能新建_已有的还能改能删() async throws {
        let shelf = try Shelf(), old = try await shelf.fill(499), store = PhraseStore(folder: shelf.folder)
        try await store.save(Phrase(text: "第 500 条"))
        let before = try shelf.data
        await #expect(throws: PhraseError.tooMany) { try await store.save(Phrase(text: "第 501 条")) }
        #expect(try shelf.data == before)
        #expect(try await store.all().count == 500)
        var first = old[0]; first.text = "改过"
        try await store.save(first)
        #expect(try await shelf.reread().count == 500)
        #expect(try await shelf.reread()[0].text == "改过")
        try await store.delete(first.id)
        try await store.save(Phrase(text: "腾出来的"))
        #expect(try await shelf.reread().count == 500)
    }
    @Test func 标题60字与内容4000字的边界() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder), family = "👨‍👩‍👧"
        let most = Phrase(title: String(repeating: family, count: 60), text: String(repeating: "字", count: 4000), created: day)
        try await store.save(most)
        let before = try shelf.data
        await #expect(throws: PhraseError.tooLong) { try await store.save(Phrase(title: String(repeating: "字", count: 61), text: "一")) }
        await #expect(throws: PhraseError.tooLong) { try await store.save(Phrase(text: String(repeating: "字", count: 4001))) }
        #expect(try shelf.data == before)
        #expect(try await store.all() == [most])
    }

    // MARK: 文件出问题

    /// 每一种写入都要被拒绝，文件逐字节不变。
    private func refuses(_ store: PhraseStore, _ shelf: Shelf, _ reason: PhraseError, _ id: UUID = UUID()) async throws {
        let before = try shelf.data
        await #expect(throws: reason) { try await store.save(Phrase(text: "新的")) }
        await #expect(throws: reason) { try await store.save(Phrase(id: id, text: "改的")) }
        await #expect(throws: reason) { try await store.delete(id) }
        #expect(try shelf.data == before)
        #expect(try shelf.names == ["phrases.json"])
    }
    @Test(arguments: ["", "{", "[]", #"{"phrases":[]}"#, #"{"version":0,"phrases":[]}"#, #"{"version":1}"#, #"{"version":1,"phrases":[{"id":"不是编号","text":"一"}]}"#])
    func 坏文件不能写(_ text: String) async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder)
        try shelf.put(text)
        await #expect(throws: PhraseError.unreadable) { try await store.all() }
        try await refuses(store, shelf, .unreadable)
    }
    @Test func 新版存的只读不写_也不能重新开始() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder)
        try shelf.put(newer)
        await #expect(throws: PhraseError.tooNew) { try await store.all() }
        try await refuses(store, shelf, .tooNew)
        await #expect(throws: PhraseError.tooNew) { try await store.startOver() }
        #expect(try shelf.data == Data(newer.utf8) && shelf.names == ["phrases.json"])
    }
    @Test func 读进内存以后才坏的也不能盖() async throws {
        for (text, reason) in [("{", PhraseError.unreadable), (newer, .tooNew)] {
            let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder), phrase = Phrase(text: "一", created: day)
            try await store.save(phrase)
            try shelf.put(text)
            try await refuses(store, shelf, reason, phrase.id)
            #expect(try await store.all() == [phrase])
        }
    }
    @Test func 没权限读_不当成没有_给了权限就好() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder)
        try await store.save(Phrase(text: "一"))
        let before = try shelf.data
        await store.forget()
        try shelf.allow(0o000, shelf.file)
        await #expect(throws: PhraseError.unreadable) { try await store.all() }
        await #expect(throws: PhraseError.unreadable) { try await store.save(Phrase(text: "二")) }
        try shelf.allow(0o600, shelf.file)
        #expect(try shelf.data == before)
        #expect(try await store.all().count == 1)
    }
    @Test func 写不进_文件与内存都不变() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder), phrase = Phrase(text: "一", created: day)
        try await store.save(phrase)
        let before = try shelf.data
        try shelf.allow(0o500, shelf.folder)
        await #expect(throws: PhraseError.failed) { try await store.save(Phrase(text: "二")) }
        await #expect(throws: PhraseError.failed) { try await store.save(Phrase(id: phrase.id, text: "改的")) }
        await #expect(throws: PhraseError.failed) { try await store.delete(phrase.id) }
        #expect(try await store.all() == [phrase])
        #expect(try shelf.data == before && shelf.names == ["phrases.json"])
        try shelf.allow(0o700, shelf.folder)
        try await store.save(Phrase(text: "二"))
        #expect(try await shelf.reread().count == 2)
    }
    @Test func 磁盘满另说_藏在里层的也认得() async throws {
        let shelf = try Shelf(), phrase = Phrase(text: "一", created: day)
        try await PhraseStore(folder: shelf.folder).save(phrase)
        let before = try shelf.data, inner = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        for error in [CocoaError(.fileWriteOutOfSpace) as NSError, inner, NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue, userInfo: [NSUnderlyingErrorKey: inner])] {
            let store = PhraseStore(folder: shelf.folder) { _, _ in throw error }
            await #expect(throws: PhraseError.full) { try await store.save(Phrase(text: "二")) }
            await #expect(throws: PhraseError.full) { try await store.delete(phrase.id) }
            #expect(try await store.all() == [phrase])
        }
        #expect(try shelf.data == before)
    }

    // MARK: 重新开始

    @Test func 重新开始留了底_再存从零条起() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder), broken = "{ 坏了一半"
        try shelf.put(broken)
        try await store.startOver(at: day)
        #expect(try await store.all().isEmpty)
        let kept = try #require(try shelf.names.first)
        #expect(try shelf.names.count == 1 && kept.wholeMatch(of: /phrases-damaged-\d{8}-\d{6}\.json/) != nil, "\(kept)")
        #expect(try Data(contentsOf: shelf.folder.appending(path: kept)) == Data(broken.utf8))
        try await store.save(Phrase(text: "一"))
        #expect(try await shelf.reread().count == 1)

        // 同一秒又坏一次：不盖掉上一份底，也不动这一份。
        try shelf.put("又坏了")
        await #expect(throws: PhraseError.failed) { try await store.startOver(at: day) }
        #expect(try shelf.data == Data("又坏了".utf8))
        #expect(try Data(contentsOf: shelf.folder.appending(path: kept)) == Data(broken.utf8))
        try await store.startOver(at: day + 1)
        #expect(try shelf.names.count == 2 && !shelf.names.contains("phrases.json"))
    }
    @Test func 改名不成就不动() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder)
        try shelf.put("{")
        try shelf.allow(0o500, shelf.folder)
        await #expect(throws: PhraseError.failed) { try await store.startOver() }
        #expect(try shelf.data == Data("{".utf8) && shelf.names == ["phrases.json"])
        await #expect(throws: PhraseError.unreadable) { try await store.all() }
    }
    @Test func 好文件与没有文件_重新开始什么也不改() async throws {
        let shelf = try Shelf(), store = PhraseStore(folder: shelf.folder)
        try await store.startOver()
        #expect(try shelf.names.isEmpty)
        try await store.save(Phrase(text: "一"))
        let before = try shelf.data
        try await store.startOver()
        #expect(try shelf.data == before && shelf.names == ["phrases.json"])
        #expect(try await store.all().count == 1)
    }
}

@Suite struct 短语的名称 {
    @Test func 有标题用标题_没有用内容第一个非空行() {
        #expect(Phrase(title: "公司地址", text: "一").name == "公司地址")
        #expect(Phrase(text: "\n  \t\n  您好，已收到 \n第二行").name == "您好，已收到")
        #expect(Phrase(title: "  ", text: "一\r\n二").name == "一")
        #expect(Phrase(text: " \n ").name == "")
    }
}
