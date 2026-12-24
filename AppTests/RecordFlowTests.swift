import AppKit
import AVFoundation
import Contracts
import CoreMedia
@testable import LiveCapture
@testable import MacToolkit
@testable import RecordCommon
@testable import RecordGIF
@testable import RecordVideo
import Synchronization
import Testing
import UniformTypeIdentifiers

/// 不碰屏幕的引擎：开流即送首帧，之后由测试送。时间是宿主时钟上的，可以走得比真的快。
private final class ScriptedEngine: LiveEngine {
    struct State { var output: (any EngineOutput)?, size = (width: 0, height: 0), time = CMClockGetTime(CMClockGetHostTimeClock()).seconds, starts = 0, stops = 0 }
    let state = Mutex(State())
    func start(_ target: ScreenTarget, _ config: EngineConfig, output: any EngineOutput) async throws(EngineFailure) -> any EngineStream {
        state.withLock { $0.output = output; $0.size = (config.width, config.height); $0.starts += 1 }
        frame(after: 0.1)
        return Stream { [self] in state.withLock { $0.output = nil; $0.stops += 1 } }
    }
    /// 每一帧亮度不同，看得出画面在动。
    func frame(after seconds: Double) {
        let (output, size, time) = state.withLock { state in state.time += seconds; return (state.output, state.size, state.time) }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let output, let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, 40 + Int32(time * 50) % 150, CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * CVPixelBufferGetHeightOfPlane(buffer, 0))
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        output.frame(EngineFrame(buffer: buffer, time: CMTime(seconds: time, preferredTimescale: 600), status: .complete, shape: .init(content: CGRect(x: 0, y: 0, width: size.width, height: size.height), scale: 1)))
    }
    private struct Stream: EngineStream { let onStop: @Sendable () -> Void; func stop() async { onStop() } }
}
/// 取景层、黄框与控制条只记在这里，不上屏。
@MainActor private final class UnseenSurface: LiveSurface {
    private(set) var framing: Framing?, bar: NSView?, style = LiveFrameStyle.hidden, isClosed = false, isAside = false, reveals = 0
    func open(_ framing: Framing) { self.framing = framing }
    func setAside(_ isAside: Bool) { self.isAside = isAside }
    func closeFraming() { framing = nil }
    func outline(_ style: LiveFrameStyle, at place: LivePlace, isWindow: Bool) { self.style = style }
    func attach(_ view: NSView, at anchor: LiveAnchor) { bar = view }
    func reveal() { reveals += 1 }
    func confirm(_ size: String) async -> Bool { true }
    func close() { framing = nil; bar = nil; isClosed = true }
}
@MainActor private final class UnseenResult: ResultPresenting {
    private(set) var shows = 0, isClosed = false
    func show() { shows += 1 }
    func close() { isClosed = true }
}
/// 选文件的一律照给好的答，不出面板。
@MainActor private final class QuietDesk: FileDesk {
    let folder: URL
    private(set) var names: [String] = [], revealed: [URL] = []
    init(_ folder: URL) { self.folder = folder }
    func pick(_ request: FilePick) async -> URL? { nil }
    func place(_ suggestedName: String, type: UTType?) async -> URL? { names.append(suggestedName); return folder.appending(path: suggestedName) }
    func open(_ file: URL) async throws {}
    func reveal(_ files: [URL]) { revealed += files }
    func preview(_ file: URL, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void { onClose }
}

/// 一次「打开应用」。登记、路由、开关、数据目录、询问、存文件、实时采集的会话全是正式的那一份；只有画面从哪来、窗口与面板上不上屏是假的。
@MainActor private final class Launch {
    let app: Composition, engine = ScriptedEngine(), desk: QuietDesk
    private(set) var surfaces: [UnseenSurface] = [], asked: [String] = [], counts: [Int] = []
    /// 询问窗的标题到要按的按钮；没给的按 Esc。
    var answers: [String: String] = [:]
    /// 给了就让倒计时停在这里。
    var holdsCount: (() async -> Void)?
    static let display = ScreenTarget.Display(id: 1, uuid: "TEST", pixelWidth: 400, pixelHeight: 300, scale: 2)
    static let region = ScreenTarget.region(CGRect(x: 20, y: 20, width: 160, height: 120), on: display)
    private let shell = RecordingShell(), front = FakeDesk()

    init(_ folder: URL) throws {
        let saved = folder.appending(path: "存到这里"), permissions = NoPermissions(), registrations = Composition.registrations(only: "record", "capture")
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        permissions.granted = [.screenCapture]
        front.windows = { [] }; front.isActive = false
        desk = QuietDesk(saved)
        app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"), permissions: permissions,
                          focus: front.focus, isTargetCurrent: { _ in true }, registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        VideoResult.makeWindow = { _, _ in UnseenResult() }
        GIFResult.makeWindow = { _, _ in UnseenResult() }
        app.dialogs.present = { [unowned self] alert, _ in
            asked.append(alert.messageText)
            guard let wanted = answers[alert.messageText] else { return .cancel }
            return NSApplication.ModalResponse(rawValue: try! #require(alert.buttons.first { $0.title == wanted }, "「\(alert.messageText)」没有「\(wanted)」：\(alert.buttons.map(\.title))").tag)
        }
        let files = SystemFiles(desk: desk)
        app.capabilities.register(.files) { files.service(for: $0) }
        let screen = LiveScreen(display: Self.display, name: "内建显示器", frame: CGRect(x: 0, y: 0, width: 200, height: 150))
        let environment = LiveEnvironment(screens: { [screen] }, windows: { _ in [] }, place: { target in
            if case .region(let rect, _) = target { LivePlace(screen: screen, rect: rect) } else { LivePlace(screen: screen, rect: screen.limit) }
        }, pointer: { .zero }, defaultMicrophone: { nil }, sleep: { [unowned self] in
            if $0 == .seconds(1), case .counting(let left, _) = surfaces.last?.framing?.stage { counts.append(left) }
            if $0 == .seconds(1), let holdsCount { await holdsCount(); return }
            try? await Task.sleep(for: $0 == .seconds(1) ? .milliseconds(5) : $0)
        }, check: .milliseconds(250), announce: { _ in })
        let center = LiveCaptureCenter(engine: engine, environment: environment, surface: { [unowned self] in let new = UnseenSurface(); surfaces.append(new); return new }, events: app.systemEvents, permissions: permissions,
                                       preferences: app.vault.preferences("service.liveCapture", version: 1), microphone: { _ in nil }, prompts: { [dialogs = app.dialogs] in SystemPrompts(owner: $0, show: dialogs.show) })
        app.capabilities.register(.liveCapture) { center.service(for: $0) }
        app.liveOccupancy = { center.occupancy.map { .busy($0.component, $0.invocation) } }
    }
    var video: RecordVideo? { app.runtime.liveInstance(of: "record.video") as? RecordVideo }
    var gif: RecordGIF? { app.runtime.liveInstance(of: "record.gif") as? RecordGIF }
    var framing: Framing? { surfaces.last?.framing }
    var bar: RecordBar? { surfaces.last?.bar as? RecordBar }
    var saved: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: desk.folder.path)) ?? []).sorted() }

    func start(_ action: ActionID) throws -> Task<Result<Content, ActionError>, Never> { try app.center.start(Invocation(action: action, source: .menu, target: Self.region)) }
    /// 发起，点「开始」，等到第一帧写进去。
    func record(_ action: ActionID) async throws -> Task<Result<Content, ActionError>, Never> {
        let task = try start(action)
        #expect(await soon { self.framing != nil })
        framing?.send(.start)
        #expect(await soon { self.bar?.content.phase == .recording })
        return task
    }
    /// 每半秒一帧，给编码留出时间。
    func feed(_ seconds: Double) async { for _ in 0..<Int(seconds * 2) { engine.frame(after: 0.5); try? await Task.sleep(for: .milliseconds(25)) } }
}
extension Result { fileprivate var isSuccess: Bool { if case .success = self { true } else { false } } }
@MainActor private func soon(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<1500 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
    return condition()
}
@MainActor private func press(_ name: String, in view: NSView?) {
    func buttons(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
    let found = view.map(buttons)?.first { ($0.accessibilityLabel() ?? "") == name || $0.title == name }
    #expect(found != nil, "没有「\(name)」")
    found?.performClick(nil)
}
/// 「保存…」又能点了，这一次才算存完；早一刻关窗，正式代码是不理会的。
@MainActor private func canSave(_ view: ResultView?) -> Bool { view?.buttons.contains { ($0 as? NSButton)?.title == "保存…" && ($0 as? NSButton)?.isEnabled == true } == true }
private func length(_ url: URL) async throws -> Double { try await AVURLAsset(url: url).load(.duration).seconds }
extension Launch { fileprivate func file(_ suffix: String) -> URL? { saved.first { $0.hasSuffix(suffix) }.map { desk.folder.appending(path: $0) } } }

/// 用正式装配走一遍整路。不录屏、不要权限、不显示窗口；编码、封装、取帧与写文件都是真的。
@MainActor @Suite(.serialized) final class 录制整路 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func open(_ ids: Set<ComponentID> = ["record.video", "record.gif"]) throws -> Launch {
        let launch = try Launch(folder)
        try launch.app.runtime.enable(ids)
        return launch
    }
    private func recovery(_ folder: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Data/record.video/recovery").path)) ?? [] }

    @Test func 录屏_倒计时_暂停_继续_停止_保存() async throws {
        let launch = try open(), task = try await launch.record(RecordVideo.start), center = launch.app.center
        #expect(launch.counts == [3, 2, 1] && launch.app.liveOccupancy() != nil && launch.surfaces.last?.style == .solid)
        await launch.feed(1)
        press("暂停", in: launch.bar)
        #expect(await soon { launch.bar?.content.phase == .paused && launch.surfaces.last?.style == .dashed })
        await launch.feed(3)   // 暂停中一帧都不收
        #expect(center.sessions.last?.status?.paused == true)
        press("继续", in: launch.bar)
        #expect(await soon { launch.bar?.content.phase == .recording } && launch.engine.state.withLock { $0.starts } == 2)
        await launch.feed(1)
        press("停止", in: launch.bar)
        #expect(await task.value.isSuccess)
        let result = try #require(launch.video?.results.first)
        #expect(launch.app.liveOccupancy() == nil && launch.surfaces.last?.isClosed == true && launch.engine.state.withLock { $0.stops } == 2)
        press("保存…", in: result.view)
        #expect(await soon { result.savedURL != nil && canSave(result.view) } && launch.desk.names.count == 1 && launch.desk.names[0].wholeMatch(of: /录屏 \d\d-\d\d \d\d\.\d\d\.mp4/) != nil)
        let seconds = try await length(try #require(result.savedURL))
        #expect(seconds > 1.9 && seconds < 3)   // 两段接起来，暂停的三秒不在里面
        press("在访达中显示", in: result.view)
        #expect(launch.desk.revealed == [result.savedURL])
        result.requestClose()
        #expect(await soon { launch.video?.results.isEmpty == true && self.recovery(folder).isEmpty })
        #expect(launch.asked.isEmpty && launch.saved.count == 1 && launch.app.ledger.entries().isEmpty)
    }
    @Test func 从准备条换成动图_录好存成动图() async throws {
        let launch = try open(), first = try launch.start(RecordVideo.start)
        #expect(await soon { launch.framing != nil })
        launch.framing?.send(.leave(RecordGIF.start.rawValue))
        #expect(await first.value.isSuccess)
        #expect(await soon { launch.surfaces.count == 2 && launch.framing?.plan.title == "录动图" } && launch.framing?.target == Launch.region)
        launch.framing?.send(.start)
        #expect(await soon { launch.bar?.content.phase == .recording } && launch.bar?.content.limit == .seconds(30))
        await launch.feed(1)
        _ = try await launch.app.center.start(Invocation(action: "record.stop", source: .hotkey)).value.get()
        #expect(await soon { launch.gif?.results.count == 1 })
        let result = try #require(launch.gif?.results.first)
        press("保存…", in: result.view)
        #expect(await soon { result.savedURL != nil && canSave(result.view) })
        let saved = try #require(result.savedURL), image = try #require(CGImageSourceCreateWithURL(saved as CFURL, nil))
        #expect(CGImageSourceGetType(image) as String? == "com.compuserve.gif" && CGImageSourceGetCount(image) > 5)
        result.requestClose()
        #expect(await soon { launch.gif?.results.isEmpty == true } && launch.asked.isEmpty && launch.app.ledger.entries().isEmpty)
    }
    /// 从快捷键停下、一帧都没写成、「重新录」：第二遍的图标、菜单、快捷键都要对。
    @Test(arguments: [RecordVideo.start, RecordGIF.start]) func 没录到再重新录_图标菜单快捷键都跟着(action: ActionID) async throws {
        let launch = try open(), center = launch.app.center, name = action == RecordVideo.start ? "录屏" : "录动图"
        let content = MenuContent(center: center, shortcut: { _ in nil }, runtime: launch.app.runtime), menu = NSMenu()
        func press(_ action: ActionID) async throws { _ = try await center.start(Invocation(action: action, source: .hotkey)).value.get() }
        func rows() -> [String] { content.menuNeedsUpdate(menu); return Array(menu.items.map(\.title).prefix(3)) }
        func mark() -> StatusIcon.Mark { StatusIcon(sessions: center.sessions, needsAttention: false).mark }
        let work = try #require(launch.app.capabilities.service(.workload, for: launch.app.ledger.host)), other = try work.begin("占满额度", .foreground)
        let full = try #require(try other.offer(.videoFrames, bytes: WorkLane.videoFrames.maxBytes))
        launch.answers["没有录到画面"] = "重新录"
        let task = try await launch.record(action)
        #expect(await soon { mark() == .recording })
        try await press("record.stop")
        #expect(await soon { launch.surfaces.count == 2 && launch.framing != nil } && launch.asked == ["没有录到画面"])
        #expect(mark() == .idle && rows() == ["\(name) 正在收尾", "取消\(name)", "-"].map { $0 == "-" ? "" : $0 })
        full.release(); other.finish()

        launch.framing?.send(.start)
        #expect(await soon { launch.bar?.content.phase == .recording && mark() == .recording })
        #expect(rows() == ["\(name) 00:00", "暂停\(name)", "停止\(name)"])
        await launch.feed(1)
        try await press("record.pause")
        #expect(await soon { mark() == .paused } && rows().dropFirst() == ["继续\(name)", "停止\(name)"])
        try await press("record.pause")
        #expect(await soon { mark() == .recording && launch.bar?.content.phase == .recording })
        await launch.feed(1)
        try await press("record.stop"); _ = try? await center.start(Invocation(action: "record.stop", source: .hotkey)).value   // 连按两下
        #expect(await task.value.isSuccess && center.sessions.isEmpty && mark() == .idle)
        #expect((launch.video?.results.count ?? 0) + (launch.gif?.results.count ?? 0) == 1 && launch.asked.count == 1)
    }
    /// 真的截图键、真的席位：提示里的按钮把准备条带回来。
    @Test func 准备条与倒计时中按截图键_提示的按钮回到准备条() async throws {
        let launch = try open(["record.video", "record.gif", "capture.shot"]), center = launch.app.center, (counting, go) = AsyncStream<Void>.makeStream()
        func shoot() async throws { _ = try await center.start(Invocation(action: "capture.shot.region", source: .hotkey)).value.get() }
        launch.answers["正在准备录屏"] = "回到录屏"
        launch.holdsCount = { for await _ in counting { return } }
        let task = try launch.start(RecordVideo.start)
        #expect(await soon { launch.framing != nil })
        let surface = try #require(launch.surfaces.last)
        await #expect(throws: ActionError.self) { try await shoot() }
        #expect(await soon { surface.reveals == 1 } && launch.asked == ["正在准备录屏"])
        launch.framing?.send(.start)
        #expect(await soon { launch.framing?.stage == .counting(left: 3, of: 3) })
        await #expect(throws: ActionError.self) { try await shoot() }
        #expect(await soon { surface.reveals == 2 } && launch.framing?.stage == .counting(left: 3, of: 3) && launch.surfaces.count == 1)
        launch.framing?.send(.cancel)
        #expect(await !task.value.isSuccess && launch.asked == ["正在准备录屏", "正在准备录屏"] && launch.app.liveOccupancy() == nil)
        go.finish()
    }
    /// 长截图停在准备条上也一样。
    @Test func 长截图的准备条上按截图键_提示的按钮回到准备条() async throws {
        let launch = try open(["capture.scroll", "capture.shot"]), center = launch.app.center
        launch.answers["正在准备长截图"] = "回到长截图"
        let task = try launch.start("capture.scroll.start")
        #expect(await soon { launch.framing != nil })
        await #expect(throws: ActionError.self) { _ = try await center.start(Invocation(action: "capture.shot.region", source: .hotkey)).value.get() }
        #expect(await soon { launch.surfaces.last?.reveals == 1 } && launch.asked == ["正在准备长截图"])
        launch.framing?.send(.cancel)
        #expect(await !task.value.isSuccess && launch.app.liveOccupancy() == nil)
    }
    @Test func 视频转成动图_两份各存各的() async throws {
        let launch = try open(), task = try await launch.record(RecordVideo.start)
        await launch.feed(1)
        press("停止", in: launch.bar)
        #expect(await task.value.isSuccess)
        let video = try #require(launch.video?.results.first)
        press("转成动图", in: video.view)
        #expect(await soon { launch.gif?.results.count == 1 })
        let gif = try #require(launch.gif?.results.first)
        launch.answers["保存这段录制？"] = "不保存"
        video.requestClose()
        #expect(await soon { launch.video?.results.isEmpty == true && self.recovery(folder).isEmpty })
        try await gif.saveNow()   // 视频那份没了也照样导
        #expect(launch.saved.count == 1 && launch.file(".gif") != nil)
    }
    @Test func 录制中停用_停下_保存_席位与窗口都放掉() async throws {
        let launch = try open(), task = try await launch.record(RecordVideo.start)
        await launch.feed(1)
        launch.answers["保存「录屏」？"] = "保存…"
        try await launch.app.runtime.disable(["record.video"])
        _ = await task.value
        #expect(launch.asked == ["保存「录屏」？"] && launch.file(".mp4") != nil && recovery(folder).isEmpty)
        #expect(launch.app.liveOccupancy() == nil && launch.surfaces.last?.isClosed == true && launch.video == nil && launch.app.ledger.entries().isEmpty)
    }
    @Test func 录制中退出_取消就接着录_保存了才退() async throws {
        let launch = try open(), task = try await launch.record(RecordVideo.start)
        await launch.feed(1)
        #expect(await launch.app.prepareToQuit() == .cancelled)
        #expect(launch.bar?.content.phase == .recording && launch.app.liveOccupancy() != nil)
        await launch.feed(0.5)
        launch.answers["保存「录屏」？"] = "保存…"
        #expect(await launch.app.prepareToQuit() == nil)
        _ = await task.value
        #expect(launch.file(".mp4") != nil && recovery(folder).isEmpty && launch.app.liveOccupancy() == nil)
    }
    /// 意外退出那一刻的盘上是什么样，就照抄一份给下一次启动用。
    @Test func 意外退出_下次启动询问_恢复后能存() async throws {
        let first = try open(), task = try await first.record(RecordVideo.start)
        await first.feed(6)
        let after = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: after) }
        #expect(await soon { self.recovery(self.folder).count == 1 })
        try FileManager.default.copyItem(at: folder.appending(path: "Data"), to: after.appending(path: "Data"))
        press("停止", in: first.bar)
        _ = await task.value

        let second = try Launch(after)
        second.answers["恢复没录完的视频？"] = "恢复"
        second.app.resumer.start()
        #expect(second.video == nil && second.app.center.sessions.isEmpty)   // 关着就不问：真发起的话，实例与会话当场就有
        try second.app.runtime.enable(["record.video"])
        #expect(await soon { second.video?.results.count == 1 } && second.asked == ["恢复没录完的视频？"])
        let result = try #require(second.video?.results.first)
        #expect(!result.clip.isWhole && result.clip.elapsed > .seconds(1))
        try await result.saveNow()
        let saved = try #require(second.file(".mp4"))
        let seconds = try await length(saved), isFragmented = try await AVURLAsset(url: saved).load(.containsFragments)
        #expect(seconds > 1 && !isFragmented)
        await result.discard()
        #expect(recovery(after).isEmpty)
    }
}
