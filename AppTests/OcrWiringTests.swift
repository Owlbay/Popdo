import AppKit
import Contracts
import CoreText
import ExternalRequests
import Hotkeys
@testable import OCRCommon
@testable import OCRVision
import PluginRuntime
@testable import Popdo
import Providers
import Selection
import SwiftUI
import Synchronization
import Testing
import Updates

/// 不显示的校对窗口。
@MainActor private final class Unshown: ReviewPresenting {
    let model: ReviewModel, onClose: () -> Void
    /// 给了就跟着它算开着、关了；它也从不上屏。
    let window: UnseenWindow?
    private(set) var shows = 0
    init(_ model: ReviewModel, _ onClose: @escaping () -> Void, window: UnseenWindow? = nil) { self.model = model; self.onClose = onClose; self.window = window }
    func show() { shows += 1; window?.isShown = true }
    func close() {}
}
/// 提示停在「开着」，由测试按按钮。登记、顶替、收起都是正式的那一份。
@MainActor private final class Stage: NoticePresenting {
    private(set) var open: [Notice] = [], history: [String] = [], onButton: (() -> Void)?
    func present(_ notice: Notice, onButton: @escaping @MainActor () -> Void, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        open.append(notice); history.append(notice.title); self.onButton = onButton
        return { self.open.removeAll { $0.title == notice.title } }
    }
}
/// 内存里的剪贴板。
@MainActor private final class Board: Clipboard {
    let ledger: Ledger
    var image: CGImage?
    private(set) var texts: [String] = []
    init(_ ledger: Ledger) { self.ledger = ledger }
    func write(_ content: Content) async throws(ActionError) { if case .text(let text) = content { texts.append(text) } }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content {
        guard let image else { throw .failed(.clipboard, "剪贴板里没有可用内容") }
        return .image(try ImageRef(copying: image, scale: 1, owner: ledger.host))
    }
}
/// 选文件总是选中这一张「收据.png」。
@MainActor private final class Album: ImageFiles {
    let owner: Owner, picture: CGImage
    init(_ owner: Owner, _ picture: CGImage) { self.owner = owner; self.picture = picture }
    func pick() async throws(ActionError) -> ImageRef { try ImageRef(copying: picture, scale: 1, owner: owner) }
    func pickNamed() async throws(ActionError) -> PickedImage { PickedImage(image: try await pick(), name: "收据.png") }
    func load(_ file: FileRef) async throws(ActionError) -> ImageRef { try await pick() }
    func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef { throw .cancelled }
    func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef { throw .cancelled }
}
/// 一松手就选中整张给定的图，不出选区层。
@MainActor private final class Framer: SelectionService, SelectionSession {
    var picture: CGImage
    let changes = ChangeSignal(), ledger: Ledger
    private(set) var begun = 0, isOpen = false
    private var isTaken = false, wake: CheckedContinuation<Void, Never>?, source = ContentSource()
    init(_ picture: CGImage, _ ledger: Ledger) { self.picture = picture; self.ledger = ledger }
    var target: ScreenTarget? {
        isOpen ? .region(CGRect(x: 0, y: 0, width: picture.width, height: picture.height), on: .init(id: 1, uuid: "TEST", pixelWidth: 2400, pixelHeight: 1400, scale: 2)) : nil
    }
    var version: ContentVersion { source.current }
    var accessory: ActionID? { nil }
    var isAside: Bool { false }
    func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession { begun += 1; isOpen = true; isTaken = false; return self }
    func attach(_ toolbar: NSView) {}
    func dismissAccessory() {}
    func confirmed() async throws(ActionError) -> ScreenTarget {
        if let target, !isTaken { isTaken = true; return target }
        await withTaskCancellationHandler { await withCheckedContinuation { if Task.isCancelled || !isOpen { $0.resume() } else { wake = $0 } } } onCancel: { Task { @MainActor in self.stopWaiting() } }
        throw .cancelled
    }
    private func stopWaiting() { wake?.resume(); wake = nil }
    func confirm() {}
    func image() async throws(ActionError) -> ImageRef { try ImageRef(copying: picture, scale: 2, owner: ledger.host) }
    func stepAside() -> @MainActor () -> Void { {} }
    func notify(_ text: String) -> Bool { false }
    func close() { isOpen = false; stopWaiting() }
}
/// 识别登记不上，用来造出「识别失败」；好了以后照常。
@MainActor private final class Broken: Workload {
    let real: any Workload
    var isBroken = true
    init(_ real: any Workload) { self.real = real }
    var changes: ChangeSignal { real.changes }
    func begin(_ purpose: String, _ kind: WorkKind, writingTo folder: URL?) throws(ActionError) -> any WorkJob {
        if isBroken { throw .failed(.internalError, "测试") }
        return try real.begin(purpose, kind, writingTo: folder)
    }
    func cache(_ label: String, in storage: CacheStorage, bytes: Int, drop: @escaping @Sendable () throws -> Void) throws(ActionError) -> any CacheItem { try real.cache(label, in: storage, bytes: bytes, drop: drop) }
    nonisolated func ensureSpace(_ bytes: Int64, at folder: URL) async throws(ActionError) {}
}
/// 下载的出口：记下要过哪些地址，要么没有网络，要么停住不给。
private final class Depot: UpdateTransport {
    private let state = Mutex((asked: [URL](), hangs: false))
    var asked: [URL] { state.withLock { $0.asked } }
    func hang() { state.withLock { $0.hangs = true } }
    func get(_ url: URL, limit: Int, waitsForNetwork: Bool, receive: @escaping @Sendable (Data) throws -> Void) async throws {
        if state.withLock({ $0.asked.append(url); return $0.hangs }) { try await Task.sleep(for: .seconds(600)) }
        throw URLError(.notConnectedToInternet)
    }
}
@MainActor private final class Keys: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {}
    func unregister(_ combo: KeyCombo) {}
}
/// 收识别行的翻译，合入之前由它站位。
@MainActor private final class Translator: Component {
    nonisolated static let manifest = ComponentManifest(id: "test.translate", title: "翻译", enabledByDefault: true, actions: [
        ActionDescriptor(id: "translate.text", title: "翻译", accepts: [.lines], followsSource: true, entries: [.resultPanel]),
    ])
    static var received: [(lines: [TextLine], version: ContentVersion?)] = []
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard case .lines(let lines) = call.input else { throw .notAccepted }
        Self.received.append((lines, call.version))
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}

/// 白底黑字，一行接一行。
private func page(_ texts: [String], width: Int = 900, height: Int? = nil) -> CGImage {
    let height = height ?? 80 * texts.count + 60, font = CTFontCreateWithName("Menlo" as CFString, 32, nil)
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for (index, text) in texts.enumerated() {
        context.textPosition = CGPoint(x: 40, y: CGFloat(height) - 80 - CGFloat(index) * 80)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), context)
    }
    return context.makeImage()!
}

/// 用正式的登记表走一遍各处接线，识别也是真的系统识别。不显示任何窗口；选区、剪贴板、文件、提示的显示、网络、确认框与钥匙串是替身。
@MainActor @Suite(.serialized) final class 识字装配 {
    private let folder = temporaryFolder(), shell = RecordingShell(), desk = FakeDesk(), permissions = NoPermissions()
    private let stage = Stage(), wire = ProviderBench.Wire(), reviewer = ProviderBench.Reviewer()
    private var board: Board!, framer: Framer!, broken: Broken?
    private let two = page(["Login failed", "Permission denied"])
    /// 两份应用同时第一次用系统识别时，两边都会直接报错，再认就好。先认到出字为止，免得记在第一条用例头上。
    static let warm = Task { @MainActor in
        let ledger = Ledger()
        for _ in 0..<10 {
            guard let image = try? ImageRef(copying: page(["Login failed"]), scale: 1, owner: ledger.host) else { return }
            defer { image.release() }
            if let found = try? await VisionEngine(workload: nil).recognize(image, region: nil, following: ContentSource().current, progress: { _, _ in }), !found.lines.isEmpty { return }
        }
    }
    init() async {
        desk.windows = { [] }; desk.isActive = false; permissions.granted = [.screenCapture]; Translator.received = []
        await Self.warm.value
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(_ registrations: [Registration] = Composition.registrations, plugins: [PluginManifest]? = nil, breaking: Bool = false, downloads: any UpdateTransport = NoDownloads()) throws -> Composition {
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)), dataFolder: folder.appending(path: "Data"),
                              permissions: permissions, focus: desk.focus, registrar: Keys(), secrets: ProviderBench.Drawer(), downloads: downloads,
                              registrations: registrations, plugins: plugins ?? Composition.plugins(from: Composition.pluginHeaders, registrations))
        let notices = SystemNotices(presenter: stage, focus: desk.focus) { _ in try await Task.sleep(for: .seconds(600)) }, center = ExternalCenter(directory: app.serviceRelay, transport: wire, reviewer: reviewer)
        board = Board(app.ledger); framer = Framer(two, app.ledger)
        app.providers.connect(center, as: app.ledger.host)
        app.capabilities.register(.external) { center.client(for: $0) }
        app.capabilities.register(.notices) { notices.service(for: $0) }
        app.capabilities.register(.clipboard) { [board = board!] _ in board }
        app.capabilities.register(.selection) { [framer = framer!] _ in framer }
        app.capabilities.register(.imageFiles) { [two] in Album($0, two) }
        if breaking, let real = app.capabilities.service(.workload, for: app.ledger.host) {
            let broken = Broken(real)
            self.broken = broken
            app.capabilities.register(.workload) { _ in broken }
        }
        app.center.onFailure = { Issue.record("不该弹窗：\($0) \($1)") }   // 正式的会真的弹出来
        return app
    }
    /// 先把组件建好、换掉窗口，再让它做事：不然会真的开一扇窗。停用再开启后要重来一次。
    @discardableResult private func wake(_ app: Composition) throws -> OcrComponent {
        let ocr = try #require(try app.runtime.activate("ocr.text").0 as? OcrComponent)
        ocr.present = { model, _, onClose in Unshown(model, onClose) }
        return ocr
    }
    private func run(_ app: Composition, _ action: ActionID, from entry: EntryID = .menu, _ input: Content = .empty, version: ContentVersion? = nil) async throws {
        _ = try await app.center.start(Invocation(action: action, source: entry, input: input, version: version)).value.get()
    }
    private func give(_ app: Composition, _ picture: CGImage, from entry: EntryID = .pinMenu, version: ContentVersion? = nil) async throws {
        let image = try ImageRef(copying: picture, scale: 1, owner: app.ledger.host)
        defer { image.release() }
        try await run(app, OcrID.recognize, from: entry, .image(image), version: version)
    }
    /// 系统识别第一次要准备十几秒。
    private func settled(_ done: () -> Bool) async -> Bool {
        for _ in 0..<40 where await !eventually(done) {}
        return done()
    }
    private func ready(_ model: ReviewModel) async -> Bool { await settled { model.phase == .ready } }
    private func close(_ app: Composition) async throws {
        try await app.runtime.disable(["ocr.text"])
        #expect(app.ledger.entries().isEmpty, "\(app.ledger.entries().map(\.label))")
    }

    // MARK: 提示

    @Test(.timeLimit(.minutes(3))) func 已复制与没有文字_提示真的出现_重新选走得完() async throws {
        let app = try launch(), ocr = try wake(app)
        try await run(app, OcrID.quickCopy, from: .hotkey)
        #expect(board.texts == ["Login failed\nPermission denied"] && stage.open.map(\.title) == ["已复制"])
        let copied = try #require(stage.open.first)
        #expect(copied.detail == "2 行" && copied.tone == .done && copied.button == nil && copied.isOneLine && copied.spoken == "已复制 2 行")

        framer.picture = page([""])
        try await run(app, OcrID.quickCopy, from: .hotkey)
        #expect(stage.open.map(\.title) == ["没有文字"] && stage.open.first?.button == "重新选" && board.texts.count == 1)
        framer.picture = page(["Second try"])
        stage.onButton?()
        #expect(stage.open.isEmpty)                                                      // 按下就收起，不挡选区
        #expect(await settled { board.texts.count == 2 } && board.texts[1] == "Second try" && framer.begun == 3)
        #expect(await eventually { stage.open.map(\.title) == ["已复制"] } && stage.open.first?.detail == "Second try" && ocr.windows.isEmpty)
        try await close(app)
        #expect(stage.open.isEmpty)
    }
    @Test(.timeLimit(.minutes(3))) func 识别失败_提示真的出现_重试走得完_不动剪贴板() async throws {
        let app = try launch(breaking: true)
        try wake(app)
        try await run(app, OcrID.quickCopy)
        #expect(stage.open.map(\.title) == ["识别失败"] && stage.open.first?.tone == .warning && stage.open.first?.button == "重试" && board.texts.isEmpty)
        broken?.isBroken = false
        stage.onButton?()
        #expect(await settled { board.texts == ["Login failed\nPermission denied"] })
        #expect(await eventually { stage.history == ["识别失败", "已复制"] })
        try await close(app)
    }
    @Test(.timeLimit(.minutes(3))) func 剪贴板里没有图片_选文件后照常识别() async throws {
        let app = try launch(), ocr = try wake(app)
        try await run(app, OcrID.clipboard)
        #expect(stage.open.map(\.title) == ["剪贴板里没有图片"] && stage.open.first?.button == "选文件…" && ocr.windows.isEmpty)
        stage.onButton?()
        #expect(await eventually { ocr.windows.count == 1 } && stage.open.isEmpty)
        #expect(await ready(ocr.windows[0].model) && ocr.windows[0].model.rows.map(\.text) == ["Login failed", "Permission denied"])
        #expect(ocr.windows[0].model.origin == .file("收据.png"))
        try await close(app)
    }
    /// 提示的按钮点下去时原来的动作早已结束，前台要由这次工作占着，窗口关了才交还。
    @Test(.timeLimit(.minutes(3)), arguments: [OcrID.quickCopy, OcrID.clipboard]) func 点提示后开的校对窗口_关掉时回到原来的应用(_ action: ActionID) async throws {
        let app = try launch(), ocr = try wake(app), window = UnseenWindow()
        desk.windows = { [window] }
        ocr.present = { [desk] model, _, onClose in desk.isActive = true; return Unshown(model, onClose, window: window) }   // 开窗时应用到前面来
        framer.picture = page([""])
        try await run(app, action)
        try #require(stage.open.first?.button != nil)
        let given = desk.given.count
        #expect(!desk.focus.isListening)                                                 // 提示光显示着不占
        // 两栏，次序不明，要去校对。
        framer.picture = page((0..<6).map { _ in "Same words here" + String(repeating: " ", count: 26) + "Same words here" }, width: 1400)
        stage.onButton?()
        #expect(desk.focus.isListening)
        try #require(await settled { ocr.windows.count == 1 && window.isShown })
        #expect(await ready(ocr.windows[0].model))
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.focus.isListening && desk.given.count == given && stage.open.isEmpty)
        window.close()
        #expect(desk.given.count == given + 1 && desk.given.last == desk.a && !desk.focus.isListening)
        try await close(app)
    }

    // MARK: 交接

    @Test(.timeLimit(.minutes(3))) func 选区_编辑_贴图_历史_拖入都列出识字_交来就开窗() async throws {
        let app = try launch(), ocr = try wake(app)
        // 四处问的都是这一个门面、各报各的入口，对方不用改。
        let doors: [EntryID] = [.selectionToolbar, .editorToolbar, .pinMenu, .resultPanel], handoff = app.center.handoff(for: app.ledger.host)
        for (index, entry) in doors.enumerated() {
            #expect(handoff.actions(at: entry, for: .image, target: nil).contains { $0.id == OcrID.recognize && $0.title == "OCR" }, "\(entry)")
            let image = try ImageRef(copying: two, scale: 1, owner: app.ledger.host), source = ContentSource()
            try await handoff.perform(OcrID.recognize, at: entry, input: .image(image), version: source.current, target: nil).release()
            image.release()
            #expect(ocr.windows.count == index + 1)
        }
        #expect(ocr.windows.map(\.model.origin) == [.screenshot, .editor, .pin, .other])
        for kind in [Content.Kind.image, .file] { #expect(app.center.actions(for: kind, target: nil, from: .intake).contains { $0.id == OcrID.recognize }) }
        try await run(app, OcrID.recognize, from: .intake, .file(FileRef(URL(filePath: "/dev/null/报错.png"), grant: .drop)))
        #expect(ocr.windows.last?.model.origin == .file("报错.png"))
        try await app.runtime.disable(["ocr.text"])
        for entry in doors { #expect(!handoff.actions(at: entry, for: .image, target: nil).contains { $0.id == OcrID.recognize }) }
        #expect(!app.center.actions(for: .image, target: nil, from: .intake).contains { $0.id == OcrID.recognize } && app.ledger.entries().isEmpty)
    }
    @Test(.timeLimit(.minutes(3))) func 翻译装上才有按钮_交出改过的行与图的版本_图改了这边当场清空() async throws {
        let extra = [Registration(plugin: "test", components: [Translator.self])]
        // 收下文字的换成替身，正式的翻译不登记。
        let app = try launch(Composition.registrations.filter { $0.plugin != "translate" } + extra,
                             plugins: Composition.plugins.filter { $0.id != "translate" } + [PluginManifest(id: "test", title: "测试", components: [Translator.manifest])])
        let ocr = try wake(app), source = ContentSource()
        try await app.runtime.disable(["test.translate"])
        try await give(app, two, from: .editorToolbar, version: source.current)
        let model = ocr.windows[0].model
        #expect(await ready(model) && model.translation == nil)
        try app.runtime.enable(["test.translate"])
        #expect(await eventually { model.translation?.title == "翻译" })
        model.toggle(1); model.setText("改过的", of: 1)
        model.translate()
        #expect(await eventually { Translator.received.count == 1 })
        #expect(Translator.received[0].lines.map(\.text) == ["改过的"] && Translator.received[0].version == source.current && model.strip == nil)
        source.advance()
        #expect(model.phase == .changed && model.picture == nil && model.rows.isEmpty && Translator.received[0].version?.isOutdated == true)
        #expect(!app.ledger.entries(of: "ocr.text").contains { ($0.bytes ?? 0) > 0 })
        try await close(app)
    }

    // MARK: 正在运行

    @Test(.timeLimit(.minutes(3))) func 长图在正在运行页有进度_取消后不留工作_关窗后账上为零() async throws {
        let app = try launch(), ocr = try wake(app)
        app.pluginCenter.start()
        let running = RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter)
        running.start()
        defer { running.stop(); app.pluginCenter.stop() }
        try await give(app, page((0..<220).map { "Line number \($0) of a long picture" }, width: 1500, height: 18000))
        #expect(await eventually { !running.rows.isEmpty })
        let row = try #require(running.rows.first), model = ocr.windows[0].model
        #expect(running.rows.count == 1 && row.title == "OCR" && row.symbol == "text.viewfinder" && row.mark == .spinner && row.group == .running)
        #expect(row.detail?.hasSuffix(" 段") == true && row.detail?.contains(" / ") == true && row.buttons.map(\.title) == ["取消"], "\(row)")
        await running.press(try #require(row.buttons.first).button, in: row)
        #expect(await settled { model.phase == .stopped && running.rows.isEmpty })
        #expect(await eventually { !app.ledger.entries().contains { $0.bytes == 0 } } && stage.history.isEmpty && model.picture != nil)
        ocr.windows.forEach { ($0.view as? Unshown)?.onClose() }
        #expect(await eventually { app.ledger.entries().isEmpty })
    }

    // MARK: 公式模型

    @Test(.timeLimit(.minutes(3))) func 公式模型_同意了才联网_再试不占前台_在正在运行页取消() async throws {
        let depot = Depot(), app = try launch(downloads: depot)
        var asked: [String] = [], answer = 1   // 从左往右第几个按钮
        app.dialogs.present = { alert, _ in asked.append(alert.messageText); return .init(rawValue: answer) }
        try wake(app)
        app.pluginCenter.start()
        let running = RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter)
        running.start()
        defer { running.stop(); app.pluginCenter.stop() }
        try await run(app, OcrID.quickCopy)
        await #expect(throws: ActionError.cancelled) { try await run(app, OcrID.formula) }
        #expect(asked == ["下载公式模型？"] && depot.asked.isEmpty && framer.begun == 1)

        answer = 2
        try await run(app, OcrID.formula)
        #expect(await eventually { stage.open.last?.title == "公式模型没有下载" } && stage.open.last?.detail == "没有网络", "\(stage.open)")
        #expect(depot.asked.map(\.absoluteString) == ["https://github.com/Owlbay/Popdo/releases/download/model-formula-1/formula-encoder.bin"])

        depot.hang()
        stage.onButton?()
        #expect(await eventually { depot.asked.count == 2 && !desk.focus.isListening } && asked.count == 2)
        #expect(await eventually { running.rows.map(\.title) == ["下载公式模型"] })
        let row = try #require(running.rows.first), cancel = try #require(row.buttons.first)
        #expect(row.detail == "0%" && row.mark == .spinner && row.buttons.map(\.title) == ["取消"])
        await running.press(cancel.button, in: row)
        #expect(await eventually { running.rows.isEmpty && stage.open.map(\.title) == ["已复制"] }, "\(stage.open)")
        #expect(await app.data.usage(of: OcrID.component)[.cache] == nil)
        try await close(app)
    }
    @Test func 权限与数据列出公式模型_清除后回到没有() async throws {
        let app = try launch()
        var asked: [String] = []
        app.dialogs.present = { alert, _ in asked.append(alert.messageText); return .init(rawValue: 1) }
        let home = try app.data.directory(for: OcrID.component, kind: .cache).appending(path: "formula-model/model-formula-1")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data(count: 1000).write(to: home.appending(path: "vocabulary.json"))
        try wake(app)
        app.pluginCenter.start()
        let storage = StorageModel(features: app.pluginCenter, center: app.center)
        storage.start()
        defer { storage.stop(); app.pluginCenter.stop() }
        #expect(await eventually { storage.rows.contains { $0.title == "公式模型" } })
        let row = try #require(storage.rows.first { $0.title == "公式模型" })
        #expect(row.bytes == 1000 && row.label == "清除" && row.button == .clearCache(OcrID.component))
        await storage.press(row)
        #expect(await eventually { !storage.rows.contains { $0.title == "公式模型" } })
        #expect(!FileManager.default.fileExists(atPath: home.path) && asked.isEmpty && app.runtime.isOn(OcrID.component))
        await #expect(throws: ActionError.cancelled) { try await run(app, OcrID.formula) }
        #expect(asked == ["下载公式模型？"] && framer.begun == 0)
        try await close(app)
    }

    // MARK: 菜单、搜索、设置

    @Test func 搜索找得到四个动作_交接与取消不混进来() throws {
        let app = try launch(), commands = try #require(app.makeSearchSources().first as? CommandSource)
        func found(_ text: String) -> [String] { commands.rows(text).map(\.id) }
        for (text, id) in [("截图 OCR", OcrID.region), ("提取文字", OcrID.region), ("取字", OcrID.quickCopy), ("快速取字", OcrID.quickCopy), ("公式识别", OcrID.formula), ("LaTeX", OcrID.formula), ("识别剪贴板图片", OcrID.clipboard), ("剪贴板 OCR", OcrID.clipboard), ("识字", OcrID.region), ("剪贴板识字", OcrID.clipboard)] {
            #expect(found(text).first == id.rawValue, "\(text)：\(found(text))")
        }
        #expect(Set(found("OCR") + found("取消 OCR") + found("校对")).filter { $0.hasPrefix("ocr.") }.isSubset(of: [OcrID.region, OcrID.quickCopy, OcrID.formula, OcrID.clipboard].map(\.rawValue)))
    }
    /// 三份登记各自可有可无，再加上功能页的开关：别处出现的东西始终跟着走。
    @Test(arguments: 0..<8) func 三份登记任意组合_菜单_搜索_设置_交接都跟着(_ mask: Int) async throws {
        let hasVision = mask & 1 != 0, hasQuick = mask & 2 != 0, hasExternal = mask & 4 != 0
        let host: [Registration] = [.hostAppearance, .hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .hostServices, .hostRunning, .selection, .external, .providers, .workload, .pin]
        let mine: [Registration] = (hasVision ? [.ocrVision] : []) + (hasQuick ? [.ocrQuickCopy] : []) + (hasExternal ? [.ocrExternal] : [])
        let app = try launch(host + mine), content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime), commands = try #require(app.makeSearchSources().first as? CommandSource)
        func check(isOn: Bool) {
            let menu = NSMenu(), expected = isOn ? ["截图 OCR"] + (hasQuick ? ["框选取字并复制"] : []) + ["识别剪贴板图片"] : [], titles = ["截图 OCR", "框选取字并复制", "识别剪贴板图片"]
            content.menuNeedsUpdate(menu)
            #expect(menu.tools?.titles.filter(titles.contains) == expected && menu.titles.contains("截图 OCR") == isOn)
            #expect(app.center.actions(for: .empty, target: nil, from: .search).map(\.title).filter(titles.contains) == expected)
            for title in expected { #expect(commands.rows(title).contains { $0.title == title }) }
            for entry in [EntryID.selectionToolbar, .editorToolbar, .pinMenu, .resultPanel, .intake] {
                #expect(app.center.actions(for: .image, target: nil, from: entry).contains { $0.id == OcrID.recognize } == isOn, "\(entry)")
            }
            #expect(app.center.actions(for: .image, target: nil, from: .pipeline).contains { $0.id == OcrID.lines } == isOn)
        }
        check(isOn: hasVision)
        try await settings(app) { model, window in
            #expect(model.entries.contains { $0.id == "ocr" } == hasVision && model.entries.contains { $0.id == "services" } == hasExternal)
            guard hasVision else { return }
            model.open("ocr")
            #expect(await eventually { self.node("ocr.copyStyle", window) != nil } && (node("ocr.services", window) != nil) == hasExternal)
        }
        guard hasVision else { return }
        try await app.runtime.disable(["ocr.text"])
        check(isOn: false)
        try app.runtime.enable(["ocr.text"])
        check(isOn: true)
    }

    /// 真的设置窗内容，放在从不显示的窗口里。
    private func settings(_ app: Composition, _ body: (SidebarModel, NSWindow) async throws -> Void) async throws {
        let model = app.makeSettings(autosaveName: "").model
        app.pluginCenter.start(); app.shortcuts.start()
        let window = UnseenWindow(NSHostingView(rootView: PopdoSettingsView(model: model) { _ in }.shortcutControls(app.shortcuts)), size: CGSize(width: 820, height: 560))
        NSApp.accessibilitySetValue(true, forAttribute: Self.enhanced)      // 像旁白那样声明一声，SwiftUI 才建无障碍树
        defer {
            NSApp.accessibilitySetValue(false, forAttribute: Self.enhanced)
            model.close(); window.contentView = nil; app.pluginCenter.stop(); app.shortcuts.stop()
        }
        try await body(model, window)
    }
    private static let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    private func read(_ element: NSObject, _ name: String, _ old: NSAccessibility.Attribute) -> Any? {
        if element.responds(to: Selector(name)) { return element.perform(Selector(name))?.takeUnretainedValue() }
        let legacy = NSSelectorFromString("accessibilityAttributeValue:")
        return element.responds(to: legacy) ? element.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
    }
    private func nodes(_ element: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 40 else { return [] }
        return [element] + (read(element, "accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { nodes($0, depth: depth + 1) }
    }
    private func names(_ node: NSObject) -> [String] {
        [read(node, "accessibilityLabel", .description), read(node, "accessibilityTitle", .title), read(node, "accessibilityValue", .value)].compactMap { $0 as? String }.filter { !$0.isEmpty }
    }
    private func node(_ identifier: String, _ window: NSWindow) -> NSObject? {
        window.contentView?.layoutSubtreeIfNeeded()
        return nodes(window).first { read($0, "accessibilityIdentifier", .identifier) as? String == identifier }
    }
    /// 这个名字的元素离窗口顶多远；没有为 nil。
    private func top(_ name: String, _ window: NSWindow) -> CGFloat? {
        window.contentView?.layoutSubtreeIfNeeded()
        return nodes(window).last { names($0).contains(name) }.flatMap { ($0.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue }.map { window.frame.maxY - $0.maxY }
    }

    @Test func 功能页的行与次序照画板_没配置服务时也去得了服务页() async throws {
        let app = try launch()
        try await settings(app) { model, window in
            model.open("ocr")
            #expect(await eventually { self.top("复制时", window) != nil })
            // 画板 LangSetOcr。
            let order = ["截图 OCR", "框选取字并复制", "识别剪贴板图片", "复制时", "服务、系统"].map { top($0, window) ?? -1 }
            #expect(order == order.sorted() && order[0] > 0 && Set(order).count == 5, "\(order) \(nodes(window).flatMap(names))")
            #expect(app.providers.entries.isEmpty)
            let services = try #require(node("ocr.services", window)), press = Selector(("accessibilityPerformPress"))
            _ = unsafeBitCast(services.method(for: press), to: (@convention(c) (NSObject, Selector) -> Bool).self)(services, press)
            #expect(shell.calls == ["settings:services"] && app.pluginCenter.landing == SettingsLanding(page: "services", anchor: "ocr"))
            model.open("services")
            #expect(await eventually { app.pluginCenter.landing == nil && self.top("只用系统自带", window) != nil } && model.current?.title == "服务")
        }
        #expect(app.runtime.liveInstance(of: "ocr.text") == nil && wire.requests.isEmpty)      // 看设置不拉起组件
    }

    // MARK: 离线与隐私

    @Test(.timeLimit(.minutes(3))) func 默认配置下_五条路都不发请求也不问() async throws {
        let app = try launch(), ocr = try wake(app)
        let picking = Task { try await run(app, OcrID.region) }                              // 结果留在选区里，回车复制
        #expect(await settled { ocr.region?.flow?.model.hasText == true && ocr.region?.flow?.card.primary != nil })
        ocr.region?.flow?.press()
        try await picking.value
        try await run(app, OcrID.quickCopy)
        board.image = two
        try await run(app, OcrID.clipboard)
        try await give(app, two)
        let image = try ImageRef(copying: two, scale: 1, owner: app.ledger.host)
        try await run(app, OcrID.lines, from: .pipeline, .image(image))
        image.release()
        #expect(ocr.windows.count == 2)
        for window in ocr.windows { #expect(await ready(window.model) && window.model.rows.count == 2 && window.model.engine.info.isOnDevice) }
        #expect(wire.requests.isEmpty && reviewer.asked.isEmpty && board.texts == Array(repeating: "Login failed\nPermission denied", count: 2))
        try await close(app)
    }
    /// 存一个测过的模型接口并设成首选。返回之后的请求与确认都是 OCR 的。
    private func prefer(_ app: Composition) async throws -> (sent: Int, asked: Int) {
        var draft = ProviderDraft(.model, for: .ocr)
        draft.values = [.name: "视觉模型", .address: "https://vision.example.invalid/v1", .model: "demo"]
        wire.reply.text = #"{"choices":[{"message":{"content":"TAP 2468"},"finish_reason":"stop"}]}"#
        draft.test = await app.providers.test(draft)
        try app.providers.setPreferred(try await app.providers.save(draft), for: .ocr)
        wire.reply.text = #"{"choices":[{"message":{"content":"Login failed"},"finish_reason":"stop"}]}"#
        return (wire.requests.count, reviewer.asked.count)
    }
    @Test func 外接识字每次都确认_同一张再发也再问_取字从不外发() async throws {
        let app = try launch(), start = try await prefer(app), ocr = try wake(app)
        for _ in 0..<2 { try await give(app, two) }
        let model = ocr.windows[0].model
        #expect(ocr.windows.allSatisfy { $0.model.phase == .unsent } && wire.requests.count == start.sent && reviewer.asked.count == start.asked)   // 打开不等于发送
        for time in 1...2 {
            model.recognize()
            #expect(await eventually { model.phase == .ready } && reviewer.asked.count == start.asked + time && wire.requests.count == start.sent + time)
        }
        ocr.windows[1].model.recognize()
        #expect(await eventually { ocr.windows[1].model.phase == .ready } && reviewer.asked.count == start.asked + 3 && wire.requests.count == start.sent + 3)
        #expect(reviewer.asked.last?.title == "发送图片给视觉模型？")
        try await run(app, OcrID.quickCopy)
        #expect(await settled { stage.history == ["已复制"] } && wire.requests.count == start.sent + 3 && reviewer.asked.count == start.asked + 3)
        try await close(app)
    }
    @Test func 关掉确认窗_零请求_回到还没发送() async throws {
        let app = try launch(), start = try await prefer(app), ocr = try wake(app)
        reviewer.choice = .cancel
        try await give(app, two)
        let model = ocr.windows[0].model
        model.recognize()
        #expect(await eventually { reviewer.asked.count == start.asked + 1 && model.phase == .unsent })
        #expect(wire.requests.count == start.sent && model.rows.isEmpty && board.texts.isEmpty)
        try await close(app)
    }
}
