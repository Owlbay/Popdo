import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

/// 取词借剪贴板的那一段不进历史。真实的组件与存储；剪贴板是私有的，定时检查由测试叫。
@MainActor @Suite final class 取词借用剪贴板 {
    @MainActor private final class Fronts: FrontApps {
        let current: String? = "com.example.editor", running: [ExcludedApp] = []
        func observe(_ body: @escaping @MainActor (String?) -> Void) -> Subscription { Subscription {} }
        func icon(of bundleID: String) -> NSImage? { nil }
        func app(at url: URL) -> ExcludedApp? { nil }
    }
    private let board = NSPasteboard(name: .init("local.popdo.tests.\(UUID().uuidString)")), borrow = FakeClipboardBorrow()
    private let bench = Bench([PluginManifest(id: "clipboard", title: "剪贴板", components: [HistoryComponent.manifest])], types: [HistoryComponent.self], grace: .seconds(30))
    private var check: @MainActor () -> Void = {}
    isolated deinit { board.releaseGlobally() }

    private func start() async throws -> HistoryComponent {
        let id = HistoryComponent.manifest.id, fakes = bench.addHostServices(), feed = SystemPasteboardFeed(board), fronts = Fronts(), borrow = borrow
        bench.capabilities.register(.clipboardBorrow) { _ in borrow }
        bench.capabilities.register(.historyEnvironment) { [weak self] _ in
            HistoryEnvironment(feed: feed, frontApps: fronts, fileExists: { _ in true }, now: { Date(timeIntervalSince1970: 1_798_000_000) },
                               every: { _, _, body in self?.check = body; return Subscription {} })
        }
        var settings = HistorySettings()
        settings.consentedAt = Date(timeIntervalSince1970: 1_798_000_000)
        try fakes.vault.preferences(id, version: HistoryComponent.manifest.settingsVersion).save(settings)
        try bench.runtime.enable([id])
        let history = try #require(try bench.runtime.activate(id).0 as? HistoryComponent)
        _ = try await history.perform(Invocation(action: "clipboard.history.watch", source: .resume))
        #expect(history.state == .recording)
        return history
    }
    /// 写上一段文字，返回写完的计数。
    @discardableResult private func put(_ text: String) -> Int { board.clearContents(); board.setString(text, forType: .string); return board.changeCount }
    /// 检查一次，等它触发的入库做完，返回历史里现有的。
    private func recorded(_ history: HistoryComponent) async throws -> Set<String> {
        check()
        await history.sampler?.working?.value
        return try await Set(history.rows([], nil, onlyFavorites: false).map(\.title))
    }

    @Test func 借用期间不采样_还原后也不记() async throws {
        let history = try await start()
        put("原有的")
        #expect(try await recorded(history) == ["原有的"])
        borrow.begin()
        put("选中的")
        #expect(try await recorded(history) == ["原有的"])
        // 还原的换一段字：真去记了就看得出来。
        borrow.end(restored: put("还原的"))
        #expect(try await recorded(history) == ["原有的"])
        put("之后复制的")
        #expect(try await recorded(history) == ["原有的", "之后复制的"])
    }
    @Test func 没还原时照常记下别人刚写的() async throws {
        let history = try await start()
        borrow.begin()
        put("选中的"); put("中途复制的")
        #expect(try await recorded(history) == [])
        borrow.end(restored: nil)
        #expect(try await recorded(history) == ["中途复制的"])
        put("之后复制的")
        #expect(try await recorded(history) == ["中途复制的", "之后复制的"])
    }
}
