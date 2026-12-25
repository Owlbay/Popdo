import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport

/// 剪贴板替身。按脚本给计数、类型、内容与访问状态，数得出读了几次类型、几次数据。
final class FakePasteboardFeed: PasteboardFeed {
    struct Board: Sendable {
        var count = 100, header = PasteboardHeader(types: []), content = PasteboardSnapshot()
        var access = PasteboardAccess.allowed
        /// 读一次之后变成什么：系统询问过后用户答了。
        var afterReading: PasteboardAccess?
        /// 读到一半别的应用又复制了这个。
        var interruption: PasteboardSnapshot?
        var headerReads = 0, dataReads = 0, typeReads = 0, openedSettings = 0
        var written: [[PasteboardWrite]] = [], refusesWriting = false
    }
    let board = Mutex(Board())
    var changeCount: Int { board.withLock { $0.count } }
    var access: PasteboardAccess { board.withLock { $0.access } }

    /// 别的应用复制了一次。
    func copy(_ content: PasteboardSnapshot, types: Set<String> = [], source: String? = nil) {
        board.withLock { $0.count += 1; $0.content = content; $0.header = PasteboardHeader(types: types, declaredSource: source) }
    }
    func copy(_ text: String) { copy(PasteboardSnapshot(text: text), types: ["public.utf8-plain-text"]) }
    func snapshot(expecting count: Int, admit: @escaping @Sendable (PasteboardHeader) -> Bool) async -> PasteboardRead {
        let header = board.withLock { board -> PasteboardHeader? in
            guard board.count == count else { return nil }
            board.headerReads += 1
            return board.header
        }
        guard let header else { return .changed }
        guard admit(header) else { return .rejected }
        return board.withLock { board in
            board.dataReads += 1
            if let answer = board.afterReading { board.access = answer; board.afterReading = nil }
            if let next = board.interruption { board.interruption = nil; board.content = next; board.count += 1; return .changed }
            return .content(board.content)
        }
    }
    func types(expecting count: Int) async -> Set<String>? {
        board.withLock { board in
            guard board.count == count else { return nil }
            board.typeReads += 1
            return board.header.types
        }
    }
    func write(_ items: [PasteboardWrite]) async -> Int? {
        board.withLock {
            if $0.refusesWriting { return nil }
            $0.written.append(items); $0.count += 1
            $0.content = PasteboardSnapshot(text: "自己写的")
            return $0.count
        }
    }
    func openPrivacySettings() { board.withLock { $0.openedSettings += 1 } }
}

@MainActor final class FakeFrontApps: FrontApps {
    private let signal = ChangeSignal()
    private(set) var observers = 0
    var current: String? = "com.example.editor"
    var running = [ExcludedApp(bundleID: "com.example.notes", name: "备忘录"), ExcludedApp(bundleID: "com.example.text", name: "文本编辑")]
    func observe(_ body: @escaping @MainActor (String?) -> Void) -> Subscription {
        observers += 1
        let inner = signal.observe { [weak self] in body(self?.current) }
        return Subscription { [weak self] in inner.cancel(); self?.observers -= 1 }
    }
    func switchTo(_ app: String?) { current = app; signal.send() }
    func icon(of bundleID: String) -> NSImage? { nil }
    func app(at url: URL) -> ExcludedApp? { url.pathExtension == "app" ? ExcludedApp(bundleID: "com.example.picked", name: url.deletingPathExtension().lastPathComponent) : nil }
}

/// 磁盘还剩多少由测试说了算，nil 是读不到。
final class FakeDisk: Sendable {
    private let state = Mutex<(free: Int?, reads: Int, onMain: Int, stop: Stop?)>((nil, 0, 0, nil))
    var free: Int? { get { state.withLock { $0.free } } set { state.withLock { $0.free = newValue } } }
    var reads: Int { state.withLock { $0.reads } }
    var readsOnMain: Int { state.withLock { $0.onMain } }
    /// 下一次读停在这里，读到的是停之前的数。
    func block() -> Stop { let stop = Stop(); state.withLock { $0.stop = stop }; return stop }
    func read() -> Int? {
        let isMain = Thread.isMainThread
        let (free, stop) = state.withLock { state in
            defer { state.stop = nil }
            state.reads += 1; if isMain { state.onMain += 1 }
            return (state.free, state.stop)
        }
        stop?.wait()
        return free
    }
}

/// 手动走的时钟与定时器。
final class FakeClock: Sendable {
    private let time = Mutex(Date(timeIntervalSince1970: 1_798_000_000))
    var now: Date { time.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }
    func advance(days: Double) { advance(days * 86400) }
    @MainActor private(set) var timers: [UUID: @MainActor () -> Void] = [:]
    @MainActor func every(_ body: @escaping @MainActor () -> Void) -> Subscription {
        let id = UUID()
        timers[id] = body
        return Subscription { [weak self] in self?.timers[id] = nil }
    }
    @MainActor func tick() { for body in timers.values { body() } }
}

/// 让入库停在提交前。阻塞的是存储自己那条线程，主线程照常走。
final class Stop: Sendable {
    private let semaphore = DispatchSemaphore(value: 0), arrivals = Mutex(0)
    var count: Int { arrivals.withLock { $0 } }
    var hasArrived: Bool { count > 0 }
    func wait() { arrivals.withLock { $0 += 1 }; semaphore.wait() }
    func open() { semaphore.signal() }
}

/// 测试随时拨动的一个开关。
final class Flag: Sendable {
    private let value: Mutex<Bool>
    init(_ isOn: Bool = true) { value = Mutex(isOn) }
    var isOn: Bool { get { value.withLock { $0 } } set { value.withLock { $0 = newValue } } }
}

/// 只记交接了什么的替身。
@MainActor final class FakeHandoff: ActionHandoff {
    let changes = ChangeSignal()
    var offered: [ActionDescriptor] = [], error: ActionError?
    private(set) var performed: [(action: ActionID, entry: EntryID, width: Int?)] = []
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] { entry == .resultPanel && kind == .image ? offered : [] }
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        var width: Int?
        if case .image(let image) = input { width = image.width; _ = try image.cgImage() }
        performed.append((action, entry, width))
        if let error { throw error }
        return .empty
    }
}

/// 不显示的面板。
@MainActor final class FakePanel: HistoryPanelShowing {
    let model: HistoryPanelModel
    var onClose: () -> Void = {}
    private(set) var shows = 0
    private var isClosed = false
    init(_ model: HistoryPanelModel) { self.model = model }
    func show() { shows += 1 }
    func close() { if !isClosed { isClosed = true; onClose() } }
}

/// 一个装好替身的组件：真实的登记、运行时与 SQLite，剪贴板、前台应用、时钟都是假的。
@MainActor final class Rig {
    static let id: ComponentID = "clipboard.history"
    let bench: Bench, fakes: HostFakes, feed = FakePasteboardFeed(), front = FakeFrontApps(), clock = FakeClock(), disk = FakeDisk(), handoff = FakeHandoff()
    let missingFiles = MissingFiles()
    private weak var component: HistoryComponent?
    private(set) var panels: [FakePanel] = []
    final class MissingFiles: Sendable { let paths = Mutex<Set<String>>([]) }

    init(consented: Bool = true, _ edit: (inout HistorySettings) -> Void = { _ in }) throws {
        // 这里没有测试靠它超时。正式的 3 秒在几十个测试抢主线程时也会用完，误报「收尾没有结束」。
        bench = Bench([PluginManifest(id: "clipboard", title: "剪贴板", components: [HistoryComponent.manifest])], types: [HistoryComponent.self], grace: .seconds(30))
        fakes = bench.addHostServices()
        let feed = feed, front = front, clock = clock, disk = disk, missing = missingFiles, handoff = handoff
        bench.capabilities.register(.historyEnvironment) { _ in
            HistoryEnvironment(feed: feed, frontApps: front, fileExists: { url in !missing.paths.withLock { $0.contains(url.path) } },
                               now: { clock.now }, freeSpace: { _ in disk.read() }, every: { _, _, body in clock.every(body) })
        }
        bench.capabilities.register(.handoff) { _ in handoff }
        var settings = HistorySettings()
        if consented { settings.consentedAt = clock.now }
        edit(&settings)
        try preferences.save(settings)
    }
    var preferences: any Preferences { fakes.vault.preferences(Self.id, version: HistoryComponent.manifest.settingsVersion) }
    var saved: HistorySettings { HistoryDesk.load(preferences) }
    var folder: URL { fakes.folders.root.appending(path: "clipboard.history/content") }
    var panel: FakePanel? { panels.last }

    /// 开着，但还没有人叫它做事。
    func make(_ faults: StoreFaults = StoreFaults()) throws -> HistoryComponent {
        try bench.runtime.enable([Self.id])
        let component = try #require(try bench.runtime.activate(Self.id).0 as? HistoryComponent)
        component.faults = faults
        self.component = component
        component.makePanel = { [weak self] in let panel = FakePanel($0); self?.panels.append(panel); return panel }
        return component
    }
    /// 开着，且像启动后那样恢复过。
    func start(_ faults: StoreFaults = StoreFaults()) async throws -> HistoryComponent {
        let component = try make(faults)
        _ = try await component.perform(Invocation(action: "clipboard.history.watch", source: .resume))
        return component
    }
    /// 定时检查走一次，等它触发的入库做完。
    func tick() async {
        clock.tick()
        await settle()
    }
    /// 等后台的活儿都结束：没有在入库、没有面板或设置区发起的，账上只剩「记录剪贴板」。
    @discardableResult func settle() async -> Bool {
        for _ in 0..<3 { await Task.yield() }
        return await eventually { [self] in
            component?.sampler?.working == nil && component?.jobs.isEmpty != false && bench.ledger.entries(of: Self.id).allSatisfy { $0.label == "记录剪贴板" }
        }
    }
    /// 没有别的连接开着这个库：有的话改不了日志方式。下次开库会改回来。
    var isDatabaseClosed: Bool {
        let mode = try? Database(folder.appending(path: "history.sqlite")).query("PRAGMA journal_mode = DELETE") { $0.text(0) }.first
        return mode == "delete"
    }
    func copy(_ text: String) async { feed.copy(text); await tick() }
    func titles(_ component: HistoryComponent) async throws -> [String] { try await component.rows([], nil, onlyFavorites: false).map(\.title) }
    var labels: [String] { bench.ledger.entries(of: Self.id).map(\.label) }

    static func png(_ width: Int = 40, _ height: Int = 20, shade: CGFloat = 0) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(TestImage.make(width: width, height: height), in: CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: shade, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
        return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    }
    static func image(_ width: Int = 40, _ height: Int = 20, shade: CGFloat = 0) -> PasteboardSnapshot {
        PasteboardSnapshot(image: PasteboardImage(type: "public.png", data: png(width, height, shade: shade)))
    }
    /// 一个文件夹里现有的文件名。
    func files(_ name: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: name).path)) ?? []).sorted() }
}
