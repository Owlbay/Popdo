import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport

/// 别的应用分几步写：先清空，过一会儿才写上内容或标记，计数只在清空时加一。真的读法，剪贴板是自己命名的，不碰用户的。
@MainActor @Suite final class 分步写入 {
    /// 正式的读法，只是判定放行之后能插进别的应用的一步。
    private final class Stepped: PasteboardFeed {
        let real: SystemPasteboardFeed, step = Mutex<(@Sendable () -> Void)?>(nil), looks = Mutex(0)
        init(_ board: NSPasteboard) { real = SystemPasteboardFeed(board) }
        var changeCount: Int { real.changeCount }
        let access = PasteboardAccess.allowed
        func snapshot(expecting count: Int, admit: @escaping @Sendable (PasteboardHeader) -> Bool) async -> PasteboardRead {
            looks.withLock { $0 += 1 }
            return await real.snapshot(expecting: count) { [self] header in
                let isAdmitted = admit(header)
                step.withLock { step in defer { step = nil }; return step }?()
                return isAdmitted
            }
        }
        func write(_ items: [PasteboardWrite]) async -> Int? { await real.write(items) }
        func openPrivacySettings() {}
    }
    private nonisolated(unsafe) let board = NSPasteboard(name: .init("local.mactoolkit.tests.\(UUID().uuidString)"))
    private let feed: Stepped, rig: Rig
    init() throws {
        feed = Stepped(board); rig = try Rig()
        rig.bench.capabilities.register(.historyEnvironment) { [feed, clock = rig.clock, front = rig.front] _ in
            HistoryEnvironment(feed: feed, frontApps: front, fileExists: { _ in true }, now: { clock.now }, every: { _, _, body in clock.every(body) })
        }
    }
    isolated deinit { board.releaseGlobally() }

    private static let text = "public.utf8-plain-text", mark = "org.nspasteboard.ConcealedType"
    private nonisolated static func put(_ item: [String: String], on board: NSPasteboard) {
        let new = NSPasteboardItem()
        for (type, value) in item { new.setString(value, forType: .init(type)) }
        board.writeObjects([new])
    }
    /// 下一次判定放行之后、取内容之前写上这一条。
    private func duringRead(_ item: [String: String]) { feed.step.withLock { [board = UnsafeSend(board)] in $0 = { Self.put(item, on: board.value) } } }
    private struct UnsafeSend: @unchecked Sendable { let value: NSPasteboard; init(_ value: NSPasteboard) { self.value = value } }

    @Test func 清空后正读着才写上的机密内容_不留下() async throws {
        let history = try await rig.start()
        duringRead([Self.text: "密码", Self.mark: ""])
        let count = board.clearContents()
        for _ in 0..<6 { await rig.tick() }
        #expect(board.changeCount == count && board.string(forType: .string) == "密码")       // 写上了，计数没再加
        #expect(try await rig.titles(history) == [] && rig.fakes.notices.shown.isEmpty)
        #expect(try await history.summary() == HistorySummary())
    }
    @Test func 内容先到_读着时才补上标记_不留下() async throws {
        let history = try await rig.start()
        board.clearContents(); Self.put([Self.text: "密码"], on: board)
        duringRead([Self.mark: ""])
        for _ in 0..<6 { await rig.tick() }
        #expect(board.pasteboardItems?.contains { $0.types.contains(.init(Self.mark)) } == true)
        #expect(try await rig.titles(history) == [])
    }
    @Test func 读到时还是空的_写完后下一次检查记下_只记一次() async throws {
        let history = try await rig.start(), count = board.clearContents()
        await rig.tick()
        #expect(try await rig.titles(history) == [])
        Self.put([Self.text: "晚到的"], on: board)
        await rig.tick()
        #expect(try await rig.titles(history) == ["晚到的"] && board.changeCount == count)
        let looks = feed.looks.withLock { $0 }
        for _ in 0..<6 { await rig.tick() }
        #expect(feed.looks.withLock { $0 } == looks && looks == 2)
    }
    @Test func 一直空着_看几次就停() async throws {
        let history = try await rig.start()
        board.clearContents()
        for _ in 0..<20 { await rig.tick() }
        #expect(feed.looks.withLock { $0 } == 4 && rig.labels == ["记录剪贴板"])
        // 停了以后照样认得新的变化。
        board.clearContents(); Self.put([Self.text: "新的"], on: board)
        await rig.tick()
        #expect(try await rig.titles(history) == ["新的"])
    }
    @Test func 等着再看时暂停过_之后写上的不补() async throws {
        let history = try await rig.start()
        board.clearContents(); await rig.tick()
        try history.setPaused(true, from: .menu)
        Self.put([Self.text: "暂停期间"], on: board)
        try history.setPaused(false, from: .menu)
        for _ in 0..<6 { await rig.tick() }
        #expect(try await rig.titles(history) == [])
    }
}
