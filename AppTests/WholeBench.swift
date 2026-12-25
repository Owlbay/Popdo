import AppKit
@testable import CaptureScroll
import Contracts
import CoreMedia
import Hotkeys
@testable import LiveCapture
@testable import MacToolkit
import MicrophoneAccess
@testable import RecordCommon
@testable import RecordGIF
@testable import RecordVideo
import SearchApps
import SearchFiles
import Selection
import SpeechCommon
@testable import SpeechDictation
import Synchronization
import WorkBudget

// 几个功能照正式登记装在一起时用的外界替身：画面、麦克风、识别、系统搜索、磁盘与内存都由测试说了算，不碰屏幕、不显示窗口。

/// 不碰屏幕的引擎：开流即送首帧，之后由测试送。要 BGRA 的是长截图，给长页面；别的给深浅不同的灰。
final class Camera: LiveEngine {
    private struct State { var output: (any EngineOutput)?, config: EngineConfig?, time = CMClockGetTime(CMClockGetHostTimeClock()).seconds, starts = 0, stops = 0 }
    private let state = Mutex(State())
    var config: EngineConfig? { state.withLock { $0.config } }
    var starts: Int { state.withLock { $0.starts } }
    /// 正开着的流。
    var live: Int { state.withLock { $0.starts - $0.stops } }
    func start(_ target: ScreenTarget, _ config: EngineConfig, output: any EngineOutput) async throws(EngineFailure) -> any EngineStream {
        state.withLock { $0.output = output; $0.config = config; $0.starts += 1 }
        await MainActor.run { config.pixelFormat == .bgra ? page(at: 0, still: false) : frame() }
        return Stream { [self] in state.withLock { $0.output = nil; $0.stops += 1 } }
    }
    private func send(_ buffer: CVPixelBuffer?, after seconds: Double) {
        let (output, config, time) = state.withLock { state in state.time += seconds; return (state.output, state.config, state.time) }
        guard let output, let config else { return }
        output.frame(EngineFrame(buffer: buffer, time: CMTime(seconds: time, preferredTimescale: 600), status: buffer == nil ? .idle : .complete,
                                 shape: .init(content: CGRect(x: 0, y: 0, width: config.width, height: config.height), scale: 1)))
    }
    func frame(after seconds: Double = 0.1) {
        guard let config else { return }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, config.width, config.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return }
        let shade = Int32(state.withLock { $0.time } * 50) % 150
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, 40 + shade, CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * CVPixelBufferGetHeightOfPlane(buffer, 0))
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        send(buffer, after: seconds)
    }
    /// 滚到第几行，停稳。
    @MainActor func page(at row: Int, still: Bool = true) { send(Paper.frame(at: row), after: 0.1); if still { send(nil, after: 0.1) } }
    private struct Stream: EngineStream { let onStop: @Sendable () -> Void; func stop() async { onStop() } }
}
/// 紧不紧张、还剩多少空间由测试定；有几处在听也数得出来。
@MainActor final class Strain: PressureSource {
    private let signal = ChangeSignal(), free = Mutex<Int64>(.max)
    private(set) var tight: Set<Pressure> = [], listeners = 0
    func observe(_ body: @escaping @MainActor () -> Void) -> Subscription {
        let inner = signal.observe(body)
        listeners += 1
        return Subscription { [weak self] in inner.cancel(); self?.listeners -= 1 }
    }
    func set(_ tight: Set<Pressure> = [], free bytes: Int64 = .max) { free.withLock { $0 = bytes }; self.tight = tight; signal.send() }
    nonisolated func freeSpace(at folder: URL, purgeable: Bool) -> Int64? { free.withLock { $0 } }
    nonisolated func volume(of folder: URL) -> String? { "一块盘" }
}
/// 选好了就按回车的选区。开着的时候占着一份，没关掉账上看得出来。
@MainActor final class Snap: SelectionService, SelectionSession {
    private let owner: Owner, source = ContentSource()
    private var isConfirmed = false, hold: Hold?
    let target: ScreenTarget? = Paper.target, changes = ChangeSignal(), accessory: ActionID? = nil, isAside = false
    init(_ owner: Owner) { self.owner = owner }
    var version: ContentVersion { source.current }
    func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession { isConfirmed = false; hold = owner.ledger.hold(label: "选区", for: owner); return self }
    func attach(_ toolbar: NSView) {}
    func dismissAccessory() {}
    /// 只按这一次回车；交付期间还在听有没有 Esc，一直没有。
    func confirmed() async throws(ActionError) -> ScreenTarget {
        if !isConfirmed { isConfirmed = true; return Paper.target }
        try? await Task.sleep(for: .seconds(60))
        throw .cancelled
    }
    func confirm() {}
    func image() async throws(ActionError) -> ImageRef { do { return try sampleImage(owner) } catch { throw .stale } }
    func stepAside() -> @MainActor () -> Void { {} }
    func notify(_ text: String) -> Bool { false }
    func close() { hold?.release(); hold = nil }
}
/// 电脑上一个应用也没有，系统搜索什么也找不到。
@MainActor private final class Bare: Workspace {
    struct Disk: AppFolders, Spotlight {
        func list(_ root: String) -> [FoundApp] { [] }
        func read(_ path: String) -> AppInfo? { nil }
        func real(_ path: String) -> String { path }
        func title(of folder: String) -> String { "" }
        func contents(_ path: String) -> String? { nil }
        func isIndexed(_ folder: String) -> Bool { true }
        func find(_ search: SpotlightSearch) -> AsyncThrowingStream<[SpotlightFile], any Error> { AsyncThrowingStream { $0.finish() } }
    }
    func running(_ bundleID: String) -> [String] { [] }
    func runningApps() -> Set<String> { [] }
    func hide(_ path: String) -> Bool { false }
    func quit(_ path: String, force: Bool) -> Bool { false }
    func open(_ app: URL, newInstance: Bool) async throws(ActionError) {}
}
@MainActor private final class Keyless: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {}
    func unregister(_ combo: KeyCombo) {}
}
/// 听写那一边的外界：收音与识别由测试喂，浮条只记下来。
@MainActor final class Talker: SpeechEngine, PanelSurface {
    final class Mic: AudioCapture {
        private(set) var samples: (@Sendable ([Int16]) -> Void)?
        func start(device: String?, samples: @escaping @Sendable ([Int16]) -> Void, lost: @escaping @Sendable () -> Void) async throws(CaptureFailure) { self.samples = samples }
        func stop() async { samples = nil }
    }
    final class Work: SpeechTask { func append(_ samples: [Int16]) {}; func finish() {}; func cancel() {} }
    private(set) var mics: [Mic] = [], state = PanelState(), update: @MainActor (SpeechUpdate) -> Void = { _ in }
    let languages = ["zh-CN"]
    var send: (PanelCommand) -> Void = { _ in }
    /// 正收着音。
    var isListening: Bool { mics.last?.samples != nil }
    var tip: String? { if case .notice(let tip, _) = state.strip { tip.text } else { nil } }
    func support(_ language: String) -> SpeechSupport { .ready }
    func begin(_ language: String, update: @escaping @MainActor (SpeechUpdate) -> Void) throws(ActionError) -> any SpeechTask { self.update = update; return Work() }
    func show(_ state: PanelState) { self.state = state }
    func bringForward() {}
    func keyReleased() async -> Bool { true }
    var environment: DictationEnvironment {
        DictationEnvironment(capture: { [unowned self] in mics.append(Mic()); return mics.last! }, engine: self, ticks: { AsyncStream { _ in } }, wait: { try? await Task.sleep(for: $0) },
                             preferredLanguages: { ["zh-Hans-CN"] }, frontChanges: { _ in Subscription() }, surface: { [unowned self] in self })
    }
}

/// 一次「打开应用」，只装给出的几个插件。登记、路由、开关、数据目录、询问、席位、后台退让与存文件都是正式的那一份。
@MainActor final class WholeApp {
    let app: Composition, camera = Camera(), strain = Strain(), works: WorkCenter, talker = Talker(), desk: QuietDesk, folder: URL
    let board = NSPasteboard(name: .init("MacToolkitTests-\(UUID().uuidString)"))
    private(set) var surfaces: [UnseenSurface] = [], asked: [String] = []
    /// 询问窗的标题到要按的按钮；没给的按 Esc。
    var answers: [String: String] = [:]
    private let shell = RecordingShell(), front = FakeDesk()

    init(_ folder: URL, _ plugins: PluginID...) throws {
        self.folder = folder
        let saved = folder.appending(path: "存到这里"), permissions = NoPermissions(), works = WorkCenter(pressure: strain), board = board
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        permissions.granted = [.screenCapture, .microphone, .speechRecognition]
        front.windows = { [] }; front.isActive = false
        let desk = QuietDesk(saved), files = SystemFiles(desk: desk)
        self.works = works; self.desk = desk
        // 排在正式的后面，盖掉碰得到外界的那几个。
        let doubles = Registration(services: { app in
            app.capabilities.register(.workload) { works.service(for: $0) }
            app.capabilities.register(.files) { files.service(for: $0) }
            app.capabilities.register(.clipboard) { SystemClipboard(owner: $0, pasteboard: board) }
            app.capabilities.register(.selection) { Snap($0) }
            app.capabilities.register(.appFolders) { _ in Bare.Disk() }
            app.capabilities.register(.spotlight) { _ in Bare.Disk() }
            app.capabilities.register(.appWorkspace) { _ in Bare() }
            let microphone = MicrophoneCenter(reveal: { [weak commands = app.center] in commands?.control(.reveal, session: $0) }, devices: { [MicrophoneDevice(id: "mic", name: "内建麦克风")] })
            app.capabilities.register(.microphone) { microphone.service(for: $0) }
        })
        let registrations = Composition.registrations.filter { $0.plugin.map(plugins.contains) ?? true } + [doubles]
        app = Composition(shell: shell, defaults: UserDefaults(suiteName: folder.appending(path: "defaults").path)!, dataFolder: folder.appending(path: "Data"), permissions: permissions,
                          focus: front.focus, registrar: Keyless(), secrets: ProviderBench.Drawer(), isTargetCurrent: { _ in true },
                          registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        // 与各自套件里换上的是同一种，谁先谁后都一样。
        VideoResult.makeWindow = { _, _ in UnseenResult() }
        GIFResult.makeWindow = { _, _ in UnseenResult() }
        ScrollRun.makeHints = { Quiet($1) }
        LongResult.makeWindow = { _, _ in Quiet() }
        app.dialogs.present = { [unowned self] alert, _ in
            asked.append(alert.messageText)
            guard let wanted = answers[alert.messageText], let button = alert.buttons.first(where: { $0.title == wanted }) else { return .cancel }
            return NSApplication.ModalResponse(rawValue: button.tag)
        }
        let screen = LiveScreen(display: Paper.target.display, name: "内建显示器", frame: CGRect(x: 0, y: 0, width: 800, height: 800))
        let environment = LiveEnvironment(screens: { [screen] }, windows: { _ in [] }, place: { target in
            if case .region(let rect, _) = target { LivePlace(screen: screen, rect: rect) } else { LivePlace(screen: screen, rect: screen.limit) }
        }, pointer: { .zero }, defaultMicrophone: { "mic" }, sleep: { try? await Task.sleep(for: $0 == .seconds(1) ? .milliseconds(5) : $0) }, check: .milliseconds(250), announce: { _ in })
        // 接线用正式的，只换画面从哪来。
        Registration.serve(app) { [camera, app] microphone, prompts in
            LiveCaptureCenter(engine: camera, environment: environment, surface: { [unowned self] in let new = UnseenSurface(); surfaces.append(new); return new }, events: app.systemEvents, permissions: permissions,
                              preferences: app.vault.preferences("service.liveCapture", version: 1), microphone: microphone, prompts: prompts)
        }
    }
    isolated deinit { board.releaseGlobally() }

    var framing: Framing? { surfaces.last?.framing }
    var bar: RecordBar? { surfaces.last?.bar as? RecordBar }
    var video: RecordVideo? { app.runtime.liveInstance(of: "record.video") as? RecordVideo }
    var gif: RecordGIF? { app.runtime.liveInstance(of: "record.gif") as? RecordGIF }
    var scroll: ScrollComponent? { app.runtime.liveInstance(of: "capture.scroll") as? ScrollComponent }
    /// 取走存出去的文件，返回各自的扩展名。名字只到分钟，留着的话下一轮会盖掉它。
    func collect() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: desk.folder, includingPropertiesForKeys: nil)) ?? []
        files.forEach { try? FileManager.default.removeItem(at: $0) }
        return files.map(\.pathExtension).sorted()
    }
    /// 数据目录里现有的全部文件。
    var stored: [String] {
        let root = folder.appending(path: "Data"), all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        return (all?.allObjects as? [URL] ?? []).filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }.map { String($0.path(percentEncoded: false).split(separator: "/Data/", maxSplits: 1).last!) }.sorted()
    }
    /// 还剩着什么；做完一轮应当什么都没有。
    var leftovers: [String] {
        app.ledger.entries().map { "账上：\($0.label)" } + works.jobs.map { "后台：\($0.purpose)" } + app.center.sessions.map { "会话：\($0.action.id)" } + stored.map { "文件：\($0)" }
            + (app.liveOccupancy() == nil ? [] : ["席位"]) + (camera.live == 0 ? [] : ["画面流"]) + (strain.listeners == 0 ? [] : ["压力监听"])
            + (video?.results.isEmpty ?? true ? [] : ["录屏结果窗"]) + (gif?.results.isEmpty ?? true ? [] : ["动图结果窗"]) + (scroll?.results.isEmpty ?? true ? [] : ["长图窗"])
    }

    func start(_ action: ActionID, target: ScreenTarget? = Paper.target) throws -> Task<Result<Content, ActionError>, Never> { try app.center.start(Invocation(action: action, source: .menu, target: target)) }
    /// 发起，停在准备条上。
    func prepare(_ action: ActionID) async throws -> Task<Result<Content, ActionError>, Never> {
        let count = surfaces.count, task = try start(action)
        guard await soon({ self.surfaces.count > count && self.framing != nil }) else { throw ActionError.stale }
        return task
    }
    /// 从准备条开始，等到真的录上。
    func begin() async -> Bool { framing?.send(.start); return await soon { self.bar?.content.phase == .recording } }
    /// 每 0.1 秒一帧，给编码留出时间。
    func feed(_ seconds: Double) async { for _ in 0..<Int(seconds * 10) { camera.frame(); try? await Task.sleep(for: .milliseconds(5)) } }
    func press(_ action: ActionID) async throws { _ = try await app.center.start(Invocation(action: action, source: .hotkey)).value.get() }
    /// 宿主自己领的那一份，用来占额度、要空间。
    var work: any Workload { app.capabilities.service(.workload, for: app.ledger.host)! }
    /// 磁盘一点不剩时要写东西：能让的都让出来。
    func squeeze() async {
        strain.set(free: 0)
        try? await work.ensureSpace(1 << 20, at: folder)
        strain.set()
    }
    func soon(_ condition: @MainActor () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(15)
        while !condition() { if ContinuousClock.now > end { return false }; try? await Task.sleep(for: .milliseconds(5)) }
        return true
    }
}
extension ScreenTarget {
    fileprivate var display: Display { switch self { case .display(let display), .region(_, let display): display; case .window: fatalError("替身里没有窗口") } }
}
