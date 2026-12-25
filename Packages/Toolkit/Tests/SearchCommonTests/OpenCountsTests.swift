import Contracts
import Foundation
@testable import SearchCommon
import Testing
import ToolkitTestSupport

@Suite struct 打开次数 {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)
    private func day(_ days: Double) -> Date { start + days * 86400 }

    @Test func 至多500条_去掉最久没打开的() {
        var opens = OpenCounts()
        for index in 0..<500 { opens.add("/\(index)", id: nil, now: day(Double(index) / 100)) }
        #expect(opens.items.count == 500)
        opens.add("/0", id: nil, now: day(6))   // 又打开了一次，最久没打开的变成 /1
        opens.add("/新的", id: nil, now: day(7))
        #expect(opens.items.count == 500 && opens.items.last?.path == "/新的")
        #expect(opens.items.contains { $0.path == "/0" } && !opens.items.contains { $0.path == "/1" } && opens.items.contains { $0.path == "/2" })
    }
    @Test func 九十天没再打开就删_没满的留着() {
        var opens = OpenCounts()
        opens.add("/旧", id: "1", now: start); opens.add("/近", id: "2", now: day(1))
        #expect(!opens.hasExpired(day(89.9)) && opens.hasExpired(day(90)))
        #expect(opens.ranks(day(90)).recent.map(\.path) == ["/近"] && opens.ranks(day(90)).score("/旧", id: "1") == 0)   // 还没来得及删，也不再算
        opens.prune(day(90))
        #expect(opens.items.map(\.path) == ["/近"])
        opens.add("/新", id: "3", now: day(91))   // 记新的时顺手删
        #expect(opens.items.map(\.path) == ["/新"])
    }
    @Test func 次数随时间减半_最近常开的排过从前常开的() {
        var opens = OpenCounts()
        for _ in 0..<8 { opens.add("/从前", id: nil, now: start) }
        for _ in 0..<3 { opens.add("/最近", id: nil, now: day(28)) }
        let early = opens.ranks(start), late = opens.ranks(day(28))
        #expect(early.score("/从前", id: nil) == 8 && late.score("/从前", id: nil) == 2 && late.score("/最近", id: nil) == 3)
        opens.add("/从前", id: nil, now: day(28))
        #expect(opens.ranks(day(28)).score("/从前", id: nil) == 3)
        #expect(early.score("/最近", id: nil) == 3)   // 电脑的时间往回调了，不会越算越大
        #expect(opens.ranks(day(28)).recent.map(\.path) == ["/从前", "/最近"])
    }
    @Test func 同一位置换了别的_从头记() {
        var opens = OpenCounts()
        opens.add("/a", id: "1", now: start); opens.add("/a", id: "1", now: start)
        #expect(opens.ranks(start).score("/a", id: "1") == 2 && opens.ranks(start).score("/a", id: "2") == 0 && opens.ranks(start).score("/a", id: nil) == 0)
        opens.add("/a", id: "2", now: start)
        #expect(opens.items.count == 1 && opens.ranks(start).score("/a", id: "2") == 1 && opens.ranks(start).score("/a", id: "1") == 0)
    }
    @Test func 关掉就清掉_也不再记() throws {
        var opens = OpenCounts()
        opens.add("/a", id: "1"); opens.isOn = false
        #expect(opens.isEmpty && !opens.isOn)
        opens.add("/a", id: "1"); #expect(opens.isEmpty)
        let back = try JSONDecoder().decode(OpenCounts.self, from: JSONEncoder().encode(opens))
        #expect(back == opens && !back.isOn)
        opens.isOn = true; #expect(opens == OpenCounts())
    }
}

/// 打开次数与目录清单在同一份偏好里，它出了事不能连累别的。
@MainActor @Suite struct 打开次数存在偏好里 {
    /// 上一版真正写下的一整份。
    private let old = Data(#"{"searchesContent":true,"cacheGroupsOff":["web"],"onlyThisLevel":true,"terminalPath":"\/应用\/甲.app","excludes":[{"hidden":{}},{"name":{"_0":"node_modules"}}],"roots":[{"title":"工作","isPaused":true,"relative":"w\/工作","id":"6F1B3C52-0D8E-4B6A-9B7C-1E2D3F4A5B6C","volume":"V","path":"\/w\/工作"}],"sortedByTime":{"\/w":true}}"#.utf8)

    @Test func 旧版存下的目录清单还在_记了次数以后也还在() throws {
        let preferences = MemoryPreferences(old), before = FilesSettings.load(preferences)
        #expect(before.roots.map(\.path) == ["/w/工作"] && before.excludes == [.hidden, .name("node_modules")] && before.searchesContent && before.offCacheGroups == [.web] && before.staysOnLevel && before.sortsByTime("/w") && before.terminal?.path == "/应用/甲.app")
        #expect(before.opens.isOn && before.opens.isEmpty)
        let new = try #require(preferences.editOpens(of: FilesSettings.self) { $0.add("/w/工作/甲.txt", id: "7") })
        var read = FilesSettings.load(preferences)
        #expect(read == new && read.opens.ranks().score("/w/工作/甲.txt", id: "7") > 0.99)
        read.opens.clear(); #expect(read == before)
    }
    /// T13 记的是文件号。
    @Test func 从前记着文件号的读得出来_目录清单还在_再打开时从头记() throws {
        let item = #"{"path":"/w/工作/甲.txt","id":"7","count":5,"last":\#(Date.now.timeIntervalSinceReferenceDate)}"#
        let data = Data((#"{"openCounts":{"items":["# + item + "]}," + String(decoding: old, as: UTF8.self).dropFirst()).utf8)
        let preferences = MemoryPreferences(data), read = FilesSettings.load(preferences)
        #expect(read.roots.map(\.path) == ["/w/工作"] && read.offCacheGroups == [.web] && read.opens.items.count == 1 && read.opens.ranks().score("/w/工作/甲.txt", id: "file") == 0)
        let new = try #require(preferences.editOpens(of: FilesSettings.self) { $0.add("/w/工作/甲.txt", id: "file") })
        #expect(new.roots == read.roots && new.opens.items.count == 1 && (0.99...1).contains(new.opens.ranks().score("/w/工作/甲.txt", id: "file")))
    }
    @Test func 次数那一段坏了只丢它自己() throws {
        for bad in [#""坏了""#, #"{"items":[{"path":1}],"isOff":true}"#, #"{"items":"?","isOff":"?"}"#] {
            let data = Data((#"{"openCounts":"# + bad + "," + String(decoding: old, as: UTF8.self).dropFirst()).utf8)
            let read = try JSONDecoder().decode(FilesSettings.self, from: data)
            #expect(read.roots.count == 1 && read.opens.isEmpty && read.opens.isOn == !bad.contains("true"))
        }
    }
    @Test func 整份读不出来时不写_存不下不当成记了() {
        let preferences = MemoryPreferences(Data(#"{"roots":"以后的样子"}"#.utf8)), before = preferences.data
        #expect(preferences.editOpens(of: FilesSettings.self) { $0.add("/a", id: "1") } == nil && preferences.data == before)
        let full = MemoryPreferences(); full.canSave = false
        #expect(full.editOpens(of: FilesSettings.self) { $0.add("/a", id: "1") } == nil)
        #expect(MemoryPreferences().editOpens(of: FilesSettings.self) { $0.add("/a", id: "1") }?.opens.isEmpty == false)   // 从没存过的照记
    }
}
