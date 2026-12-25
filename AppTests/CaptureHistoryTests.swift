import AppKit
@testable import CapturePin
@testable import CaptureShot
@testable import ClipboardHistory
import Contracts
import Hotkeys
@testable import MacToolkit
@testable import Selection
import StillCapture
import Synchronization
import Testing

/// 1200×800 像素的一块蓝色，不碰真实屏幕。
private struct Blue: StillCapture {
    func checkAccess() throws(ActionError) {}
    func canExcludeOwnWindows() async throws(ActionError) -> Bool { true }
    func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate] { [] }
    func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame {
        guard case .display(let display) = target,
              let context = CGContext(data: nil, width: display.pixelWidth, height: display.pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw .stale }
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: display.pixelWidth, height: display.pixelHeight))
        return CapturedFrame(image: context.makeImage()!, scale: display.scale)
    }
}
@MainActor private final class Fronts: FrontApps {
    let current: String? = "com.example.editor", running: [ExcludedApp] = []
    func observe(_ body: @escaping @MainActor (String?) -> Void) -> Contracts.Subscription { Contracts.Subscription() }
    func icon(of bundleID: String) -> NSImage? { nil }
    func app(at url: URL) -> ExcludedApp? { nil }
}
/// 手动走的定时检查。
@MainActor private final class Clock {
    private var timers: [UUID: @MainActor () -> Void] = [:]
    func every(_ body: @escaping @MainActor () -> Void) -> Contracts.Subscription {
        let id = UUID()
        timers[id] = body
        return Contracts.Subscription { [weak self] in self?.timers[id] = nil }
    }
    func tick() { for body in timers.values { body() } }
}
/// 不向系统占任何键。
@MainActor private final class Keys: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {}
    func unregister(_ combo: KeyCombo) {}
}
/// 不弹保存面板，只数存了几次。
@MainActor private final class Files: ImageFiles {
    var saved = 0
    func pick() async throws(ActionError) -> ImageRef { throw .cancelled }
    func load(_ file: FileRef) async throws(ActionError) -> ImageRef { throw .cancelled }
    func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef { try await save(image, suggestedName: suggestedName) {} }
    func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef {
        onChosen(); saved += 1
        return FileRef(URL(filePath: "/tmp/\(suggestedName).png"), grant: .ownExport)
    }
}

/// A04、HIS-06：截图写剪贴板的那一头与历史看剪贴板的这一头接在同一块私有剪贴板上。截图、贴图、历史与选区都是正式的，全程不上屏。
@MainActor @Suite(.serialized) final class 截图进历史 {
    private let app: Composition, folder = temporaryFolder(), board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)"))
    private let clock = Clock(), files = Files()
    private var session: ActiveSelection?
    private final class Spy: SelectionService {
        let real: any SelectionService, seen: (ActiveSelection) -> Void
        init(_ real: any SelectionService, _ seen: @escaping (ActiveSelection) -> Void) { self.real = real; self.seen = seen }
        func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
            let session = try await real.begin(options)
            seen(session as! ActiveSelection)
            return session
        }
    }
    init() throws {
        let permissions = NoPermissions(), mine: [Registration] = [.hostData, .shot, .pin, .clipboardHistory]
        permissions.granted = [.screenCapture]
        app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                          permissions: permissions, focus: FakeDesk().focus, registrar: Keys(), secrets: ProviderBench.Drawer(), registrations: mine,
                          plugins: Composition.plugins(from: Composition.pluginHeaders, mine))
        _ = app.curtain.draw()       // 拉上就不再拉开，贴图不上屏；用例半路抛错、贴图没关时也一样
        let center = SelectionCenter(capture: Blue(), curtain: app.curtain, events: app.systemEvents, environment: SelectionEnvironment(
            screens: { [SelectionScreen(display: .init(id: 1, uuid: "小", pixelWidth: 1200, pixelHeight: 800, scale: 2), frame: CGRect(x: 80, y: 80, width: 600, height: 400))] },
            pointer: { .zero }, isCurrent: { _ in true }, sleep: { _ in }, windowCheck: .seconds(1), isUnseen: true))
        app.capabilities.register(.selection) { [weak self] in Spy(center.service(for: $0)) { self?.session = $0 } }
        app.capabilities.register(.clipboard) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
        app.capabilities.register(.imageFiles) { [files] _ in files }
        app.capabilities.register(.historyEnvironment) { [clock, feed = SystemPasteboardFeed(board), fronts = Fronts()] _ in
            HistoryEnvironment(feed: feed, frontApps: fronts, fileExists: { _ in true }, now: { Date() }, every: { _, _, body in clock.every(body) })
        }
        app.center.onFailure = { Issue.record("不该弹窗：\($0) \($1)") }
        board.clearContents(); board.setString("旧内容", forType: .string)
    }
    isolated deinit { session?.close(); board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }

    private func record() async throws -> HistoryComponent {
        var settings = HistorySettings(); settings.consentedAt = Date()
        try app.vault.preferences("clipboard.history", version: HistoryComponent.manifest.settingsVersion).save(settings)
        try app.runtime.enable(["clipboard.history", "capture.shot", "capture.pin"])
        _ = try await app.center.start(Invocation(action: "clipboard.history.watch", source: .resume)).value.get()
        let history = try #require(app.runtime.liveInstance(of: "clipboard.history") as? HistoryComponent)
        #expect(history.state == .recording)
        return history
    }
    /// 定时检查走一次，等它触发的入库做完，再看库里有什么。
    private func sample(_ history: HistoryComponent) async throws -> [HistoryRow] {
        clock.tick()
        #expect(await eventually { history.sampler?.working == nil })
        return try await history.rows([], nil, onlyFavorites: false)
    }
    /// 触发区域截图，框出 600×400 像素，点工具栏上的一个入口（可能收在菜单里），等它收场。返回没成的原因。
    private func shoot(_ id: String) async throws -> ActionError? {
        session = nil
        let task = try app.center.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { session?.stages.first != nil })
        let overlay = try #require(session?.stages.first?.panel.overlay)
        overlay.send(.down(CGPoint(x: 200, y: 200))); overlay.send(.dragged(CGPoint(x: 800, y: 600))); overlay.send(.up)
        func find(_ view: NSView) -> (() -> Void)? {
            guard let button = view as? NSButton else { return view.subviews.lazy.compactMap(find).first }
            if button.identifier?.rawValue == id { return { _ = button.sendAction(button.action, to: button.target) } }
            return button.menu?.items.firstIndex { $0.identifier?.rawValue == id }.map { index in { button.menu!.performActionForItem(at: index) } }
        }
        try #require(await eventually { overlay.toolbar.flatMap(find) != nil })
        let press = try #require(overlay.toolbar.flatMap(find))
        press()
        do throws(ActionError) { try await task.value.get().release(); return nil } catch { return error }
    }

    @Test func 截图复制一次_历史里恰好一条图片_再采样仍是一条() async throws {
        let history = try await record(), before = board.changeCount
        #expect(try await sample(history).isEmpty)
        #expect(try await shoot("copy") == nil)
        #expect(board.changeCount == before + 1)
        for _ in 0..<3 {
            let rows = try await sample(history)
            #expect(rows.map(\.kind) == [.image] && rows.map(\.title) == ["600 × 400"])
        }
        // 再截一张一样的只更新原项。
        #expect(try await shoot("copy") == nil)
        #expect(try await sample(history).count == 1 && board.changeCount == before + 2)
        try await finish()
    }
    @Test(arguments: ["cancel", "save", "capture.pin.pin"]) func 取消_仅保存_仅贴图_历史里一条都没有(_ way: String) async throws {
        let history = try await record(), before = board.changeCount, error = try await shoot(way)
        #expect(error == (way == "cancel" ? .cancelled : nil))
        let pins = app.runtime.liveInstance(of: "capture.pin") as? PinComponent
        #expect(files.saved == (way == "save" ? 1 : 0) && (pins?.pins.count ?? 0) == (way == "capture.pin.pin" ? 1 : 0))
        for _ in 0..<3 { #expect(try await sample(history).isEmpty) }
        #expect(board.changeCount == before && board.string(forType: .string) == "旧内容")
        // 历史一直在记：换成复制就有一条。
        #expect(try await shoot("copy") == nil)
        #expect(try await sample(history).map(\.kind) == [.image])
        pins?.pins.forEach { pins?.close($0) }
        try await finish()
    }
    /// 收尾时拉开幕布，没来得及关的贴图会弹到用户屏幕上。这里只看幕布，不真钉：万一又被改坏也不会弹窗。
    @Test func 用例半路断掉_幕布仍拉着() throws {
        var other: 截图进历史? = try 截图进历史()
        weak let left = other
        let curtain = try #require(other).app.curtain
        other = nil
        #expect(left == nil)
        #expect(curtain.isDrawn)
    }
    private func finish() async throws {
        app.runtime.askUnsaved = { Dictionary(uniqueKeysWithValues: $0.map { ($0.item.id, .discard) }) }
        try await app.runtime.disable(["clipboard.history", "capture.shot", "capture.pin"])
        #expect(await eventually { app.ledger.entries().isEmpty })
    }
}
