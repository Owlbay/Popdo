import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport

@Suite struct 归类 {
    private let png = PasteboardImage(type: "public.png", data: Data([1]))

    @Test func 有文件引用就是文件组() {
        let files = [URL(filePath: "/a/乙.txt"), URL(filePath: "/a/甲.txt")]
        #expect(Snapshot.sort(PasteboardSnapshot(text: "乙.txt", image: png, files: files)) == .files(files))
        #expect(Snapshot.title(of: files) == "乙.txt 等 2 个" && Snapshot.title(of: [files[1]]) == "甲.txt")
    }
    @Test func 只带网址的图是图片_表格的渲染图算文字() {
        #expect(Snapshot.sort(PasteboardSnapshot(image: png)) == .image(png))
        #expect(Snapshot.sort(PasteboardSnapshot(text: "https://a.example/1.png", image: png)) == .image(png))
        #expect(Snapshot.sort(PasteboardSnapshot(text: "单价\t数量", image: png)) == .text("单价\t数量", rich: [:]))
    }
    @Test func 单个带协议的网址才是网址() {
        for text in ["https://docs.example.invalid/spec/upload-limit", " https://wiki.example/报价/模板\n", "ftp://a.example"] { #expect(Snapshot.isURL(text), "\(text)") }
        for text in ["docs.example.invalid", "看 https://a.example", "https://a.example https://b.example", "://", "https://", ""] { #expect(!Snapshot.isURL(text), "\(text)") }
    }
    @Test func 空的和不认识的跳过() {
        #expect(Snapshot.sort(PasteboardSnapshot()) == nil && Snapshot.sort(PasteboardSnapshot(text: " \n ")) == nil)
    }
    @Test func 富文本太大只留文字() {
        let small = ["public.rtf": Data(count: 10)], big = ["public.html": Data(count: 1 << 20), "public.rtf": Data(count: 1)]
        #expect(Snapshot.sort(PasteboardSnapshot(text: "a", rich: small)) == .text("a", rich: small))
        #expect(Snapshot.sort(PasteboardSnapshot(text: "a", rich: big)) == .text("a", rich: [:]))
    }
    @Test func 标题取第一行非空文字() {
        #expect(Snapshot.title(of: "\n   \n  周四前把报价发出  \n第二行") == "周四前把报价发出")
        #expect(Snapshot.title(of: String(repeating: "长", count: 300)).count == 200)
    }
    @Test func 判定的次序() {
        func judge(_ types: Set<String> = ["public.utf8-plain-text"], source: String? = nil, seen: Set<String> = ["a"], excluded: Set<String> = []) -> Screening.Verdict {
            Screening.judge(PasteboardHeader(types: types, declaredSource: source), seen: seen, excluded: excluded)
        }
        #expect(judge() == .record)
        for mark in Screening.marks { #expect(judge([mark, "public.png"]) == .marked, "\(mark)") }
        #expect(Screening.marks.count == 7)
        #expect(judge([Screening.remote]) == .remote)
        #expect(judge(seen: []) == .unknownSource && judge(source: "", seen: []) == .unknownSource)
        #expect(judge(source: "b", seen: []) == .record)
        #expect(judge(seen: ["a", "bad"], excluded: ["bad"]) == .excluded && judge(source: "bad", excluded: ["bad"]) == .excluded)
    }
}

/// 自己命名的私有剪贴板，用完释放，不碰用户的。
@MainActor @Suite final class 系统剪贴板读写 {
    private let board = NSPasteboard(name: .init("local.mactoolkit.tests.\(UUID().uuidString)"))
    private var feed: SystemPasteboardFeed { SystemPasteboardFeed(board) }
    isolated deinit { board.releaseGlobally() }

    private func put(_ items: [[String: Data]]) {
        board.clearContents()
        board.writeObjects(items.map { item in
            let new = NSPasteboardItem()
            for (type, data) in item { new.setData(data, forType: .init(type)) }
            return new
        })
    }
    @Test func 写回后的计数就是现在的计数_读得回来() async throws {
        let feed = feed, count = try #require(await feed.write([PasteboardWrite(["public.utf8-plain-text": Data("你好".utf8), "public.rtf": Data("{\\rtf1 hi}".utf8)])]))
        #expect(count == feed.changeCount)
        guard case .content(let snapshot) = await feed.snapshot(expecting: count, admit: { $0.types.isSuperset(of: ["public.utf8-plain-text", "public.rtf"]) }) else { Issue.record("没读到"); return }
        #expect(snapshot == PasteboardSnapshot(text: "你好", rich: ["public.rtf": Data("{\\rtf1 hi}".utf8)]))
        #expect(await feed.snapshot(expecting: count - 1) { _ in true } == .changed)
        #expect(await feed.snapshot(expecting: count) { _ in false } == .rejected)
    }
    @Test func 声明的来源与标记先交出去() async {
        put([["public.utf8-plain-text": Data("x".utf8), "org.nspasteboard.source": Data("com.example.vault".utf8)]])
        _ = await feed.snapshot(expecting: board.changeCount) { #expect($0.declaredSource == "com.example.vault"); return false }
        put([["public.utf8-plain-text": Data("x".utf8), "org.nspasteboard.ConcealedType": Data(), "org.nspasteboard.source": Data("com.example.vault".utf8)]])
        _ = await feed.snapshot(expecting: board.changeCount) { #expect($0.declaredSource == nil && $0.types.contains("org.nspasteboard.ConcealedType")); return false }
    }
    /// 清空让计数加一，随后写上的不再加：判定时看到的类型可能已经过时。
    @Test func 判定之后才写上标记_取到的也不交出去() async {
        nonisolated(unsafe) let board = board
        @Sendable func write(_ item: [String: String]) {
            let new = NSPasteboardItem()
            for (type, value) in item { new.setString(value, forType: .init(type)) }
            board.writeObjects([new])
        }
        for (first, late) in [([:], ["public.utf8-plain-text": "密码", "org.nspasteboard.ConcealedType": ""]), (["public.utf8-plain-text": "密码"], ["org.nspasteboard.TransientType": ""])] {
            let count = board.clearContents()
            if !first.isEmpty { write(first) }
            let isLate = Mutex(true)
            let read = await feed.snapshot(expecting: count) { header in
                let isAdmitted = Screening.judge(header, seen: ["a"], excluded: []) == .record
                if isLate.withLock({ defer { $0 = false }; return $0 }) { write(late) }
                return isAdmitted
            }
            if case .content(let snapshot) = read { Issue.record("交出了 \(snapshot)") }
            #expect(board.changeCount == count)
            #expect(await feed.snapshot(expecting: count) { Screening.judge($0, seen: ["a"], excluded: []) == .record } == .rejected)
        }
    }
    @Test func 多个文件按次序_中文路径也对() async {
        let files = [URL(filePath: "/tmp/验收 清单.pdf"), URL(filePath: "/tmp/备件.numbers")]
        let count = await feed.write(files.map { PasteboardWrite(["public.file-url": Data($0.absoluteString.utf8)]) })
        guard case .content(let snapshot) = await feed.snapshot(expecting: count ?? 0, admit: { _ in true }) else { Issue.record("没读到"); return }
        #expect(snapshot.files.map(\.path) == files.map(\.path) && snapshot.text == nil)
    }
    @Test func 多种图片格式只取PNG() async {
        put([["public.tiff": Sample.tiff(), "public.png": Sample.png()]])
        guard case .content(let snapshot) = await feed.snapshot(expecting: board.changeCount, admit: { _ in true }) else { Issue.record("没读到"); return }
        #expect(snapshot.image == PasteboardImage(type: "public.png", data: Sample.png()))
    }
}
