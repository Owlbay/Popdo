import AppKit
@testable import ClipboardHistory
import Contracts
@testable import MacToolkit
import Testing

/// 装配后的真实应用里走一遍：真的面板、键盘与按键分发。剪贴板是自己命名的，不碰用户的。
@MainActor @Suite(.serialized, .ownsScreen) final class 剪贴板历史接入 {
    private final class Fronts: FrontApps {
        let current: String? = "com.example.editor", running: [ExcludedApp] = []
        func observe(_ body: @escaping @MainActor (String?) -> Void) -> Subscription { Subscription() }
        func icon(of bundleID: String) -> NSImage? { nil }
        func app(at url: URL) -> ExcludedApp? { nil }
    }
    private final class Folder: DataFolder {
        let root: URL
        init(_ root: URL) { self.root = root }
        func url(_ kind: DataClass) throws(ActionError) -> URL { root }
    }
    private let app: Composition, board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)")), folder = temporaryFolder()
    private let front = NSWorkspace.shared.frontmostApplication
    private var history: HistoryComponent? { app.runtime.liveInstance(of: "clipboard.history") as? HistoryComponent }
    private var panel: HistoryPanel? { NSApp.windows.lazy.compactMap { $0 as? HistoryPanel }.first { $0.isVisible } }

    init() throws {
        app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: folder, permissions: NoPermissions(), focus: FocusKeeper(),
                          registrations: [.clipboardHistory], plugins: Composition.plugins(from: Composition.pluginHeaders, [.clipboardHistory]))
        let feed = SystemPasteboardFeed(board), root = folder.appending(path: "history")
        app.capabilities.register(.dataFolder) { _ in Folder(root) }
        app.capabilities.register(.historyEnvironment) { _ in
            HistoryEnvironment(feed: feed, frontApps: Fronts(), fileExists: { _ in true }, now: { Date() }, every: { _, _, _ in Subscription() })
        }
        var settings = HistorySettings()
        settings.consentedAt = Date()
        try app.vault.preferences("clipboard.history", version: HistoryComponent.manifest.settingsVersion).save(settings)
        try app.runtime.enable(["clipboard.history"])
    }
    isolated deinit { board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }

    /// 照真实应用的次序：启动时恢复记录，实例在了才能暂停。库里先有一条带格式的文字，再打开面板。
    private func open() async throws -> (HistoryPanel, Task<Content, any Error>) {
        app.launch()
        try #require(await eventually { history?.state == .recording && app.center.sessions.isEmpty })
        _ = try await app.center.start(Invocation(action: "clipboard.history.pause", source: .menu)).value.get()
        let history = try #require(history)
        _ = try await history.use("放一条") { store throws(StoreError) in
            try await store.ingest(.text("二期报价", rich: ["public.rtf": Data("{\\rtf1 x}".utf8)]), HistorySettings().limits, now: Date(), generation: 1)
        }
        let opening = Task { try await app.center.start(Invocation(action: "clipboard.history.open", source: .menu)).value.get() }
        #expect(await eventually { panel?.isKeyWindow == true })
        let panel = try #require(panel)
        #expect(await eventually { history.jobs.isEmpty })      // 列表查完了
        return (panel, opening)
    }
    private func finish(_ opening: Task<Content, any Error>) async throws {
        #expect(await eventually { panel == nil })
        #expect(try await opening.value.kind == .empty)
        #expect(NSWorkspace.shared.frontmostApplication == front)
        try await app.runtime.disable(["clipboard.history"])
        #expect(app.ledger.entries().isEmpty)
    }

    @Test func 唤起即可输入_不抢前台_Shift回车只写文字() async throws {
        let (panel, opening) = try await open()
        #expect(panel.firstResponder === panel.field.currentEditor() && panel.field.currentEditor() != nil && NSWorkspace.shared.frontmostApplication == front)
        press(36, "\r", .shift, in: panel)
        try await finish(opening)
        #expect(board.string(forType: .string) == "二期报价" && board.data(forType: .rtf) == nil)
    }
    @Test func 回车带格式复制() async throws {
        let (panel, opening) = try await open()
        press(36, "\r", in: panel)
        try await finish(opening)
        #expect(board.string(forType: .string) == "二期报价" && board.data(forType: .rtf) != nil)
    }
    @Test func Esc先收动作再收面板_什么都不写() async throws {
        let (panel, opening) = try await open(), change = board.changeCount
        press(40, "k", .command, in: panel)
        press(53, "\u{1B}", in: panel); #expect(panel.isVisible)
        press(53, "\u{1B}", in: panel); #expect(!panel.isVisible)
        try await finish(opening)
        #expect(board.changeCount == change)
    }
    @Test func 键盘给了别的窗口就收起() async throws {
        let (_, opening) = try await open()
        let other = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 80, height: 40), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.makeKeyAndOrderFront(nil)
        #expect(await eventually { panel == nil })
        other.close()
        try await finish(opening)
    }
}
