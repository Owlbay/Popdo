import AppKit
@testable import CaptureEditor
@testable import CapturePin
@testable import CaptureScroll
import Contracts
import CoreMedia
import LiveCapture
@testable import MacToolkit
import PluginRuntime
import Testing
import UniformTypeIdentifiers
import WorkBudget

/// 一张 360 × 3000 的长页面，每行内容都不同；只露出 600 行。不碰真实屏幕。
@MainActor private enum Paper {
    static let width = 360, height = 3000, viewport = 600
    static let target = ScreenTarget.region(CGRect(x: 0, y: 0, width: width, height: viewport), on: .init(id: 9999, uuid: "TEST", pixelWidth: 800, pixelHeight: 800, scale: 1))
    static let pixels: [UInt32] = (0..<height).flatMap { row -> [UInt32] in
        var bits = UInt64(row / 3 + 1) &* 0x9E37_79B9_7F4A_7C15
        bits = (bits ^ bits >> 29) &* 0xBF58_476D_1CE4_E5B9
        return (0..<width).map { x in x > 20 && x < 340 && bits >> (x / 8 % 60) & 1 == 1 && row % 24 < 16 ? 0xFF20_2020 : 0xFFFF_FFFF }
    }
    static func frame(at row: Int) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, viewport, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, []); defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for line in 0..<viewport {
            pixels[(row + line) * width..<(row + line + 1) * width].withUnsafeBytes { (CVPixelBufferGetBaseAddress(buffer)! + line * CVPixelBufferGetBytesPerRow(buffer)).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        }
        return buffer
    }
    /// 前 `rows` 行，一个像素不差。
    static func matches(_ image: CGImage, _ rows: Int) -> Bool {
        guard image.width == width, image.height == rows else { return false }
        let context = CGContext(data: nil, width: width, height: rows, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: rows))
        let read = context.data!.assumingMemoryBound(to: UInt32.self)
        return (0..<width * rows).allSatisfy { read[$0] | 0xFF00_0000 == pixels[$0] }
    }
}
/// 实时采集替身：准备好就开始，画面由测试送。
@MainActor private final class Reel: LiveCaptureService, LivePreparation, LiveSession {
    var countdown = LiveCountdown.off
    let canReveal = false
    private(set) var plan: LivePlan?, state = LiveState.ready, view: NSView?
    let target = Paper.target, geometry = LiveGeometry(width: Paper.width, height: Paper.viewport, scale: 1, fps: 12), audio = LiveAudio(), clock = SessionClock(), changes = ChangeSignal()
    private var sink: (any LiveSink)?, ending: LiveEnding?, waiters: [CheckedContinuation<LiveEnding, Never>] = [], time = 0.0
    func prepare(_ plan: LivePlan, for call: Invocation) async throws(ActionError) -> any LivePreparation { self.plan = plan; ending = nil; state = .ready; return self }
    func outcome() async throws(ActionError) -> LiveOutcome { .started(self) }
    func start(delivering sink: any LiveSink) async throws(ActionError) { self.sink = sink; state = .running; send(Paper.frame(at: 0)) }
    func send(_ buffer: CVPixelBuffer?) {
        time += 0.1
        sink?.video(LiveFrame(buffer: buffer, time: CMTime(seconds: time, preferredTimescale: 600), status: buffer == nil ? .idle : .complete))
    }
    func scroll(to row: Int) { send(Paper.frame(at: row)); send(nil) }
    func pause() async {}
    func resume() async throws(ActionError) {}
    func reconfirm() async -> Bool { false }
    func attach(_ view: NSView, at anchor: LiveAnchor) { self.view = view }
    func setFrame(_ style: LiveFrameStyle) {}
    func reveal() {}
    @discardableResult func stop() async -> LiveEnding {
        let end = ending ?? LiveEnding(.stopped, elapsed: .seconds(1))
        if ending == nil { ending = end; sink = nil; state = .ended(.stopped); waiters.forEach { $0.resume(returning: end) }; waiters = [] }
        return end
    }
    func ended() async -> LiveEnding { if let ending { return ending }; return await withCheckedContinuation { waiters.append($0) } }
}
@MainActor private final class Quiet: HintPresenting, DonePresenting {
    private(set) var shows = 0
    let run: ((ScrollCommand) -> Void)?
    init(_ run: ((ScrollCommand) -> Void)? = nil) { self.run = run }
    func show(_ hint: ScrollHint?, canUndo: Bool) {}
    func show() { shows += 1 }
    func close() {}
}
/// 保存面板替身，写盘仍走正式的 `SystemFiles`。
@MainActor private final class Drawer: FileDesk {
    let folder: URL
    private(set) var revealed: [URL] = []
    init(_ folder: URL) { self.folder = folder }
    func pick(_ request: FilePick) async -> URL? { folder }
    func place(_ suggestedName: String, type: UTType?) async -> URL? { folder.appending(path: suggestedName) }
    func open(_ file: URL) async throws {}
    func reveal(_ files: [URL]) { revealed += files }
    func preview(_ file: URL, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void { {} }
}
@MainActor private final class Asker: Prompts {
    var button: String?
    private(set) var asked: [String] = []
    func ask(_ question: Question) async -> Answer { asked.append(question.title); return Answer(button: button ?? question.escape!.id) }
}

/// 正式登记表里的全部功能一起装上，长截图从触发走到复制、保存与停用。规则在包测试里。不采屏、不要权限、不显示窗口。
@MainActor @Suite final class 长截图接入 {
    private let folder = temporaryFolder(), board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)")), permissions = NoPermissions()
    private let reel = Reel(), asker = Asker(), drawer: Drawer, app: Composition

    init() throws {
        ScrollRun.makeHints = { Quiet($1) }
        LongResult.makeWindow = { _, _ in Quiet() }
        let desk = folder.appending(path: "桌面")
        try FileManager.default.createDirectory(at: desk, withIntermediateDirectories: true)
        drawer = Drawer(desk)
        permissions.granted = [.screenCapture]
        app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, permissions: permissions, focus: FakeDesk().focus)
        let files = SystemFiles(desk: drawer)
        app.capabilities.register(.liveCapture) { [reel] _ in reel }
        app.capabilities.register(.prompts) { [asker] _ in asker }
        app.capabilities.register(.files) { files.service(for: $0) }
        app.capabilities.register(.clipboard) { [board] in SystemClipboard(owner: $0, pasteboard: board) }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private var component: ScrollComponent? { app.runtime.liveInstance(of: "capture.scroll") as? ScrollComponent }
    /// 等得久一点：真的在比对与编码，全套测试一起跑时更慢。
    private func soon(_ condition: () -> Bool) async -> Bool { for _ in 0..<1500 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(20)) }; return condition() }
    /// 从菜单触发，滚两次，在预览面板上按「完成」。
    private func capture() async throws -> LongResult {
        try app.runtime.enable(["capture.scroll"])
        let task = try app.center.start(Invocation(action: ScrollComponent.start, source: .menu))
        #expect(await soon { component?.run?.height == 600 })
        for row in [400, 800] { reel.scroll(to: row); #expect(await soon { component?.run?.height == 600 + row }) }
        #expect(await soon { app.center.sessions.first?.status == SessionStatus("360 × 1400") })
        app.center.control(.finish, session: try #require(app.center.sessions.first?.id))
        _ = try await task.value.get()
        return try #require(component?.results.last)
    }

    @Test func 默认关_开了才在菜单与快捷键里_没用过没有实例() throws {
        let app = app, catalog = app.center.catalog
        #expect(catalog.conflicts.isEmpty && catalog.owner(of: ScrollComponent.start) == "capture.scroll" && !app.runtime.switches.enabled.contains("capture.scroll"))
        #expect(!app.center.actions(for: .empty, from: .menu).contains { $0.id == ScrollComponent.start })
        try app.runtime.enable(["capture.scroll"])
        #expect(app.center.actions(for: .empty, from: .menu).contains { $0.id == ScrollComponent.start } && component == nil)
        #expect(catalog.actions.filter { $0.scope == "scrollResult" }.map(\.title) == ["保存", "复制", "关闭", "关闭"])
    }
    /// 整路：触发、拼接、完成、复制、保存、关窗，最后账上与磁盘都清干净。
    @Test func 从菜单触发到复制与保存_像素不差_关掉什么都不留() async throws {
        let result = try await capture()
        #expect(reel.plan?.title == "长截图" && reel.view is SidePreview && (result.window as? Quiet)?.shows == 1)
        #expect(result.view!.buttons.compactMap { $0.accessibilityLabel() }.contains("保存"))
        result.copyImage()
        #expect(await soon { result.isCopied })
        let copied = try #require(board.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))?.cgImage)
        #expect(Paper.matches(copied, 1400))
        try await result.saveNow()
        let saved = try FileManager.default.contentsOfDirectory(at: drawer.folder, includingPropertiesForKeys: nil)
        let image = try #require(NSBitmapImageRep(data: Data(contentsOf: saved[0]))?.cgImage)
        #expect(saved.count == 1 && Paper.matches(image, 1400))
        result.requestClose()
        #expect(await soon { component?.results.isEmpty == true } && asker.asked.isEmpty)
        #expect(!app.ledger.entries().contains { $0.holders.contains { $0.component == "capture.scroll" } })
    }
    /// 「缩小选区」重来后又截上了，与头一遍一样：菜单不写「正在收尾」，「完成」有用，别的截图被拦时回得去。
    @Test func 缩小选区重来的那一遍_菜单与提示都跟头一遍一样() async throws {
        try app.runtime.enable(["capture.scroll", "capture.shot"])
        let task = try app.center.start(Invocation(action: ScrollComponent.start, source: .menu)), id = try #require(app.center.sessions.first?.id)
        #expect(await soon { app.center.sessions.first?.status == SessionStatus("360 × 600") })
        let first = try #require(component?.run)
        func notice() -> NSAlert { FailureNotice.make("capture.shot.region", .busy("capture.scroll", id), catalog: app.center.catalog, openPlugins: {}, center: app.center).alert }
        #expect(notice().messageText == "正在长截图")
        (first.hints as? Quiet)?.run?(.shrink)
        #expect(await soon { component?.run.map { $0 !== first && $0.height == 600 } == true })
        #expect(await soon { app.center.sessions.first?.status == SessionStatus("360 × 600") })
        let blocked = notice()
        #expect(blocked.messageText == "正在长截图" && blocked.informativeText == "停止后才能截图。" && blocked.buttons.map(\.title) == ["回到长截图", "取消"])
        let menu = NSMenu(), content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime)
        content.menuNeedsUpdate(menu)
        #expect(menu.items.prefix(2).map(\.title) == ["长截图 360 × 600", "完成长截图"])
        try menu.choose("完成长截图")
        content.menuNeedsUpdate(menu)
        #expect(menu.items.prefix(2).map(\.title) == ["长截图 正在收尾", "取消长截图"])
        _ = try await task.value.get()
        let result = try #require(component?.results.last)
        #expect(component?.results.count == 1 && result.picture.height == 600)
        await result.discard()
    }
    /// 编辑、钉住、识字开着才有按钮，关了就没有；长截图照样能用。
    @Test func 完成窗的按钮跟着别的功能开关走() async throws {
        let others: Set<ComponentID> = ["capture.editor", "capture.pin", "ocr.text"]
        try app.runtime.enable(others)
        let result = try await capture()
        func names() -> [String] { result.view!.buttons.compactMap { $0.accessibilityLabel() } }
        #expect(await soon { Array(names().prefix(3)) == ["编辑", "钉住", "识字"] }, "\(names())")
        try await app.runtime.disable(others)
        #expect(await soon { Set(names()).isDisjoint(with: ["编辑", "钉住", "识字"]) }, "\(names())")
        await result.discard()
    }
    @Test func 停用时未保存的能存下() async throws {
        let result = try await capture()
        let item = try #require(component?.unsaved.first)
        #expect(item.title == "长截图" && item.detail == "1400 像素高，未保存")
        try await item.save()
        #expect(item.savedLocation() != nil && component?.unsaved.isEmpty == true)
        await result.discard()
        try await app.runtime.disable(["capture.scroll"])
        #expect(app.runtime.liveInstance(of: "capture.scroll") == nil)
    }
}

@MainActor private final class Relaxed: PressureSource {
    var tight: Set<Pressure> { [] }
    func observe(_ body: @escaping @MainActor () -> Void) -> Subscription { Subscription {} }
    nonisolated func freeSpace(at folder: URL, purgeable: Bool) -> Int64? { .max }
    nonisolated func volume(of folder: URL) -> String? { nil }
}

/// 真的窗口与面板。
@MainActor @Suite(.serialized, .ownsScreen) struct 长截图的窗口 {
    private final class Log: DoneCommands {
        var closes = 0
        func save() {}
        func copyImage() {}
        func requestClose() { closes += 1 }
    }
    /// 提示条在选区外面、不收键盘；「滚动过快」在选区里、鼠标穿过去。
    @Test func 提示条的位置_不抢键盘() throws {
        let screen = try #require(NSScreen.main).visibleFrame, place = CGRect(x: screen.midX - 200, y: screen.midY - 100, width: 400, height: 300)
        let before = Set(NSApp.windows.map(ObjectIdentifier.init)), hints = HintPanels(at: place) { _ in }
        func mine() -> [NSWindow] { NSApp.windows.filter { !before.contains(ObjectIdentifier($0)) && $0.isVisible } }
        hints.show(.begin, canUndo: false)
        #expect(mine().count == 1 && mine().allSatisfy { !$0.frame.intersects(place) && !$0.canBecomeKey })
        hints.show(.lost, canUndo: true)
        #expect(mine().contains { place.contains($0.frame) && $0.ignoresMouseEvents })
        hints.close()
        #expect(mine().isEmpty)
    }
    @Test func 完成窗开在前面_顶栏与红绿灯同一行_关闭按钮先问() async throws {
        let ledger = Ledger(), lease = ledger.hostLease(), owner = lease.owner, center = WorkCenter(pressure: Relaxed()), work = center.service(for: owner), job = try work.begin("长截图", .longCapture)
        let root = temporaryFolder(), take = try ScrollTake(format: PageFormat(width: Paper.width, scale: 1), root: root, owner: owner, workload: work, job: job)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await take.accept(ScrollFrame(buffer: Paper.frame(at: 0), time: .zero))
        let picture = try await take.finish(), log = Log(), view = DoneView(picture, owner: owner, note: nil), window = DoneWindow(view, commands: log)
        window.show()
        #expect(await eventually { window.isKeyWindow } && window.isVisible)
        window.layoutIfNeeded()
        let light = try #require(window.standardWindowButton(.closeButton))
        #expect(abs(light.convert(light.bounds, to: view).midY - 26) <= 1 && view.frame.size == CGSize(width: 900, height: 560))
        light.performClick(nil)
        #expect(log.closes == 1 && window.isVisible)
        window.close()
        await view.page.close(); picture.release(); job.finish(); lease.end()
    }
}
