import ActivityLedger
import AppKit
import CaptureEditor
import CapturePin
import CommandRouting
import Contracts
import Hotkeys
import Look
import OCRVision
import PluginRuntime
@testable import Popdo
import RecordGIF
@testable import SearchApps
import SearchCommon
import SearchFiles
@testable import SearchIndex
import SwiftUI
import Synchronization
import Testing
import WorkBudget

// 搜索插件照正式登记接进应用：真的路由、运行时、数据目录、应用读取与目录索引，只在自己的临时目录里。
// 系统搜索、打开应用、剪贴板、访达与提示窗换成记账的替身。

/// 只看得见 `root` 里面的应用，系统固定的三个一律是空的；记下列过哪些目录。
private final class OwnFolders: AppFolders {
    private let root: String, disk = SystemAppFolders(), asked = Mutex<[String]>([])
    init(_ root: String) { self.root = root }
    var listed: Int { asked.withLock { $0.count } }
    func list(_ path: String) -> [FoundApp] { asked.withLock { $0.append(path) }; return path.hasPrefix(root) ? disk.list(path) : [] }
    func read(_ path: String) -> AppInfo? { path.hasPrefix(root) ? disk.read(path) : nil }
    func real(_ path: String) -> String { path.hasPrefix(root) ? disk.real(path) : path }
    func title(of folder: String) -> String { (folder as NSString).lastPathComponent }
    func contents(_ path: String) -> String? { path.hasPrefix(root) ? disk.contents(path) : nil }
}
/// 只看 `root` 里面；个人目录换成 `root` 里的「家」，不碰用户的。
private final class OwnDisk: FileDisk {
    private let root: String, disk = SystemFileDisk(), home = URL.homeDirectory.path
    init(_ root: String) { self.root = root }
    /// 问过几次某条路径。
    private let count = Mutex(0)
    var asked: Int { count.withLock { $0 } }
    private func own(_ path: String) -> String? { path == home || path.hasPrefix(home + "/") ? root + "/家" + path.dropFirst(home.count) : path.hasPrefix(root) ? path : nil }
    func look(_ path: String) -> FileLook { count.withLock { $0 += 1 }; return own(path).map(disk.look) ?? .missing }
    func head(_ path: String, _ count: Int) -> Data? { own(path).flatMap { disk.head($0, count) } }
    func names(in folder: String) -> [String]? { own(folder).flatMap(disk.names) }
    func volumes() -> [String] { [] }
    func leadsToFolder(_ path: String) -> Bool { own(path).map(disk.leadsToFolder) ?? false }
    func spot(of path: String) -> VolumeSpot? { count.withLock { $0 += 1 }; return own(path).flatMap(disk.spot) }
    func path(of spot: VolumeSpot) -> String? { count.withLock { $0 += 1 }; return disk.path(of: spot) }
    func list(_ folder: String, limit: Int) -> FolderLook {
        guard let own = own(folder) else { return .missing }
        guard case .found(let contents) = disk.list(own, limit: limit), contents.path.hasPrefix(root + "/家") else { return disk.list(own, limit: limit) }
        return .found(FolderContents(path: home + contents.path.dropFirst(root.count + 2), items: contents.items, isCut: contents.isCut))
    }
}
private final class Held: Spotlight {
    private struct State { var probes = 0, asked = 0, ended = 0, holds = false, isOff = false, held: [AsyncThrowingStream<[SpotlightFile], any Error>.Continuation] = [] }
    private let state = Mutex(State())
    var probes: Int { state.withLock { $0.probes } }
    var asked: Int { state.withLock { $0.asked } }
    var ended: Int { state.withLock { $0.ended } }
    func hold() { state.withLock { $0.holds = true } }
    func turnOff() { state.withLock { $0.isOff = true } }
    func turnOn() { state.withLock { $0.isOff = false } }
    func isIndexed(_ folder: String) -> Bool { state.withLock { $0.probes += 1; return !$0.isOff } }
    func find(_ search: SpotlightSearch) -> AsyncThrowingStream<[SpotlightFile], any Error> {
        AsyncThrowingStream { continuation in
            continuation.onTermination = { [weak self] _ in self?.state.withLock { $0.ended += 1 } }
            if !state.withLock({ $0.asked += 1; $0.held.append(continuation); return $0.holds }) { continuation.finish() }
        }
    }
    func release(_ index: Int, _ paths: [String] = [], kind: FileHit.Kind = .file) {
        let one = state.withLock { $0.held[index] }
        one.yield(paths.map { SpotlightFile(path: $0, kind: kind) }); one.finish()
    }
}
@MainActor private final class Launches: Workspace {
    var opened: [String] = [], live: Set<String> = [], log: [String] = []
    /// 收到退出请求后先不走（在问要不要保存）。
    var isAsking = false
    func running(_ bundleID: String) -> [String] { [] }
    func runningApps() -> Set<String> { live }
    func hide(_ path: String) -> Bool { log.append("隐藏 \((path as NSString).lastPathComponent)"); return true }
    func quit(_ path: String, force: Bool) -> Bool {
        log.append("\(force ? "强制退出" : "退出") \((path as NSString).lastPathComponent)")
        if force || !isAsking { live.remove(path) }
        return true
    }
    func open(_ app: URL, newInstance: Bool) async throws(ActionError) { opened.append(app.path) }
}
@MainActor private final class Board: Clipboard {
    var written: [String] = [], files: [String] = []
    func write(_ content: Content) async throws(ActionError) { switch content { case .text(let text): written.append(text); case .file(let file): files.append(file.url.path); default: break } }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { throw .notAccepted }
}
@MainActor private final class Finder: FileAccess {
    var opened: [String] = [], revealed: [String] = []
    /// 选哪一个；nil 是取消。
    var choice: String?
    func pick(_ request: FilePick) async throws(ActionError) -> FileRef { if let choice { FileRef(URL(filePath: choice), grant: .openPanel) } else { throw .cancelled } }
    func save(suggestedName: String, type: String, onChosen: @escaping @MainActor () -> Void, write: @escaping @Sendable (URL) async throws -> Void) async throws(ActionError) -> FileRef { throw .cancelled }
    func open(_ file: URL) async throws(ActionError) { opened.append(file.path) }
    func reveal(_ files: [URL]) { revealed += files.map(\.path) }
    func preview(_ file: URL) {}
}
/// 正式的那份会碰访达与用户的废纸篓。这里只在测试自己的临时目录里挪，「废纸篓」也是其中一个文件夹。
@MainActor private final class Hands: FileWork {
    private let trash: String
    var applications: [URL] = [], log: [String] = []
    init(_ root: String) { trash = root + "/废纸篓" }
    func applications(toOpen file: URL) -> [URL] { applications }
    func open(_ file: URL, with application: URL) async throws(ActionError) { log.append("\(application.lastPathComponent) \(file.lastPathComponent)") }
    func openTerminal(at folder: URL, with application: URL?) async throws(ActionError) { log.append("终端 \(folder.lastPathComponent)") }
    func showInfo(_ file: URL) async throws(ActionError) {}
    func share(_ file: URL) async throws(ActionError) {}
    func trash(_ file: FileStamp) async throws(ActionError) -> FileStamp {
        try? FileManager.default.createDirectory(atPath: trash, withIntermediateDirectories: true)
        return try await move(file, to: URL(filePath: trash + "/" + file.url.lastPathComponent)).file
    }
    func move(_ file: FileStamp, to destination: URL) async throws(ActionError) -> FileMove {
        do { try FileManager.default.moveItem(at: file.url, to: destination) } catch { throw .failed(.file, "没有做成") }
        return FileMove(file: FileStamp(url: destination, device: file.device, inode: file.inode))
    }
    func copy(_ file: FileStamp, to destination: URL) async throws(ActionError) -> FileStamp {
        var info = stat()
        do { try FileManager.default.copyItem(at: file.url, to: destination) } catch { throw .failed(.file, "没有做成") }
        guard lstat(destination.path, &info) == 0 else { throw .failed(.file, "没有做成") }
        return FileStamp(url: destination, device: file.device, inode: info.st_ino)
    }
}
/// 这台电脑此刻不忙，免得真的内存紧张、发热时测试跟着等。
@MainActor private final class Calm: PressureSource {
    let tight: Set<Pressure> = []
    func observe(_ body: @escaping @MainActor () -> Void) -> Contracts.Subscription { Contracts.Subscription() }
    nonisolated func freeSpace(at folder: URL, purgeable: Bool) -> Int64? { .max }
    nonisolated func volume(of folder: URL) -> String? { "一块盘" }
}
/// 编辑、OCR、钉住、动图：清单用正式的，做事的换成只记账的，不开窗口。
@MainActor private class Stand: Component {
    nonisolated class var manifest: ComponentManifest { fatalError() }
    private(set) var got: [Content] = []
    required init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { got.append(call.input); return .empty }
    func shutdown() async throws(ActionError) { got.forEach { $0.release() }; got = [] }
}
private final class EditorStand: Stand { override nonisolated class var manifest: ComponentManifest { EditorComponent.manifest } }
private final class PinStand: Stand { override nonisolated class var manifest: ComponentManifest { PinComponent.manifest } }
private final class OcrStand: Stand { override nonisolated class var manifest: ComponentManifest { OcrComponent.manifest } }
private final class GIFStand: Stand { override nonisolated class var manifest: ComponentManifest { RecordGIF.manifest } }
/// 不向系统占任何键。
@MainActor private final class NoKeys: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {}
    func unregister(_ combo: KeyCombo) {}
}

@MainActor private final class SearchApp {
    let folder = temporaryFolder(), root: String, shell = RecordingShell(), desk = FakeDesk()
    let folders: OwnFolders, disk: OwnDisk, spotlight = Held(), launches = Launches(), board = Board(), finder = Finder(), hands: Hands
    var alerts: [(title: String, text: String)] = [], answer = NSApplication.ModalResponse.cancel
    private(set) var app: Composition!
    private var following: Contracts.Subscription?

    /// - Parameter hasTools: 同时装着收图片、影片的几个功能。
    init(roots: [String] = [], hasTools: Bool = false) throws {
        root = SystemVolumes().locate(folder.path).map { $0.volume.path(of: $0.relative) }!
        folders = OwnFolders(root); disk = OwnDisk(root); hands = Hands(root)
        desk.windows = { [] }; desk.isActive = false
        app = try launch(roots: roots, hasTools: hasTools)
    }
    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(roots: [String], hasTools: Bool) throws -> Composition {
        let doubles = Registration(services: { [folders, disk, spotlight, launches, board, finder, hands] app in
            let center = WorkCenter(pressure: Calm())
            app.capabilities.register(.workload) { center.service(for: $0) }
            app.capabilities.register(.appFolders) { _ in folders }
            app.capabilities.register(.spotlight) { _ in spotlight }
            app.capabilities.register(.fileDisk) { _ in disk }
            app.capabilities.register(.appWorkspace) { _ in launches }
            app.capabilities.register(.clipboard) { _ in board }
            app.capabilities.register(.files) { _ in finder }
            app.capabilities.register(.fileWork) { _ in hands }
        })
        // 与正式的同一份登记，替身排在最后盖掉。
        let tools = hasTools ? [Registration(plugin: "capture", components: [EditorStand.self, PinStand.self]), Registration(plugin: "ocr", components: [OcrStand.self]), Registration(plugin: "record", components: [GIFStand.self])] : []
        let own = Composition.registrations.filter { $0.plugin == "search" } + tools, registrations = [Registration.hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts] + own + [doubles]
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                              permissions: NoPermissions(), focus: desk.focus, registrar: NoKeys(), registrations: registrations,
                              plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        app.dialogs.present = { [unowned self] alert, _ in alerts.append((alert.messageText, alert.informativeText)); return answer }
        try app.vault.preferences("search.apps", version: 1).save(AppsSettings(folders: [root + "/应用"]))
        for name in roots {
            try FileManager.default.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: true)
            let (volume, relative) = SystemVolumes().locate(root + "/" + name)!
            try FilesSettings.edit(app.vault.preferences("search.files", version: 1)) { $0.roots.append(RootRecord(title: name, path: root + "/" + name, volume: volume.key, relative: relative)) }
        }
        return app
    }

    @discardableResult func file(_ path: String) throws -> String {
        let url = URL(filePath: root + "/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("内容".utf8).write(to: url)
        return url.path
    }
    /// 真的图片。
    @discardableResult func picture(_ path: String) throws -> String {
        let place = try file(path), context = CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.56, green: 0.7, blue: 0.81, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        try #require(NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])).write(to: URL(filePath: place))
        return place
    }
    /// 几个功能各收到了什么；没建过实例的是空的。
    func got(_ id: ComponentID) -> [Content] { (app.runtime.liveInstance(of: id) as? Stand)?.got ?? [] }
    @discardableResult func bundle(_ name: String) throws -> String {
        let info = URL(filePath: root + "/应用/\(name).app/Contents/Info.plist")
        try FileManager.default.createDirectory(at: info.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "test.\(name)", "CFBundlePackageType": "APPL"], format: .binary, options: 0).write(to: info)
        return root + "/应用/\(name).app"
    }
    var settings: FilesSettings { .load(app.vault.preferences("search.files", version: 1)) }
    var index: DirectoryIndex? { (app.runtime.liveInstance(of: "search.files") as? FilesComponent)?.fileIndex as? DirectoryIndex }
    var library: String { folder.appending(path: "Data/search.files/cache/index.sqlite").path }
    /// 库文件的编号：删掉重建就换了一个，`nil` 是没有。
    var libraryID: Int? { try? FileManager.default.attributesOfItem(atPath: library)[.systemFileNumber] as? Int }
    var held: [String] { ["search.apps", "search.files"].flatMap { app.ledger.entries(of: $0).map(\.label) } }
    func scanned(_ count: Int = 1) async -> Bool { await soon { index?.isIdle == true && index?.roots.count == count && index?.roots.allSatisfy { $0.display == .current } == true } }

    func isIndexed(_ path: String) async -> Bool? {
        let query = FileQuery(SearchRequest(session: UUID(), text: ((path as NSString).lastPathComponent as NSString).deletingPathExtension))
        return try? await index?.query(query, limit: 200).hits.contains { $0.path == path }
    }
    /// 等选中的这一行能做 `title`。等不到就说停在哪里。
    func ready(_ title: String, _ path: String, in model: SearchModel) async throws {
        if await soon({ model.selected?.unavailable == nil && model.selected?.item.actions.contains { $0.title == title } == true && !model.isWorking }) { return }
        let row = model.selected, isIndexed = await isIndexed(path)
        try #require(Bool(false), "等不到「\(title)」：选中 \(row?.id.item ?? "没有")，unavailable \(row?.unavailable ?? "nil")，动作 \(row?.item.actions.map(\.title) ?? [])，isLoading \(model.isLoading)，isWorking \(model.isWorking)，底栏 \(model.status ?? "nil")，磁盘上\(FileManager.default.fileExists(atPath: path) ? "有" : "没有")，索引里\(isIndexed.map { $0 ? "有" : "没有" } ?? "问不出来")")
    }

    /// 正式的面板，造出来但不显示。
    func panel(_ modes: SearchModes = .everything) -> SearchPanel {
        let panel = SearchPanel(center: app.center, sources: app.makeSearchSources(), modes: modes, images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }, ask: app.dialogs.show)
        panel.layoutIfNeeded(); panel.makeFirstResponder(panel.field)
        panel.model.open()
        following = app.center.changes.observe { [weak panel] in panel?.model.refresh() }   // 显示出来时由 `present()` 订阅
        return panel
    }
}
@MainActor private func soon(_ condition: @MainActor () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(15)
    while !condition() { if ContinuousClock.now > end { return false }; try? await Task.sleep(for: .milliseconds(5)) }
    return true
}
@MainActor private func type(_ text: String, in panel: SearchPanel) async -> Bool {
    panel.model.type(text)
    return await soon { !panel.model.isLoading }
}
/// 给「固定」一组里的文件夹改名，再撤销、再改，它里面固定的那个仍打得开。
@MainActor private func renamePinned(_ modes: SearchModes) async throws {
    let bench = try SearchApp(roots: ["工作"]), path = try bench.file("工作/客户/报价.md"), folder = (path as NSString).deletingLastPathComponent
    try FilesSettings.edit(bench.app.vault.preferences("search.files", version: 1)) { settings in
        settings.pins = [(folder, true), (path, false)].map { path, isFolder in
            let (disk, relative) = SystemVolumes().locate(path)!
            return PinnedFile(place: SavedPlace(VolumeSpot(volume: disk.key, relative: relative), path: path), isFolder: isFolder)
        }
    }
    let panel = bench.panel(modes), model = panel.model; model.close(); panel.begin(); defer { panel.dismiss() }
    let ids = model.rows.prefix(2).map(\.id); #expect(model.rows.prefix(2).map(\.item.title) == ["客户", "报价.md"] && model.selection == ids[0])
    func rename() async throws {
        model.toggleActions(); model.selectAction("rename"); panel.perform(try #require(model.pending)); #expect(await soon { model.page?.title.hasPrefix("改名") == true })
        let editor = try #require(panel.layerField.currentEditor() as? NSTextView)
        editor.insertText("客户二", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        _ = panel.control(panel.layerField, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(await soon { model.status == "已改名" && !model.isWorking })
    }
    try await rename()
    #expect(model.rows.prefix(2).map(\.id) == ids && model.rows[0].isDone && model.rows[1].unavailable == nil && model.rows.count { $0.id.source == "files" } == 2)
    model.undo(); #expect(await soon { !model.isWorking && !model.isLoading && FileManager.default.fileExists(atPath: path) } && model.rows.prefix(2).map(\.id) == ids && !model.rows[0].isDone)
    try await rename()
    model.select(ids[1]); panel.perform(try #require(model.pending))
    #expect(await soon { bench.finder.opened == [bench.root + "/工作/客户二/报价.md"] } && !panel.isOpen && bench.alerts.isEmpty, "\(model.selected?.unavailable ?? "")")
}
extension SearchModel {
    fileprivate func titles(_ source: String) -> [String] { rows.filter { $0.id.source == source }.map(\.item.title) }
    /// 「没有结果」下面画出来的按钮：来源给的不一定都画。
    fileprivate var drawnActions: [SearchResult.Action] { stops.compactMap { if case .action(let action)? = button(at: $0) { action } else { nil } } }
}

@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) final class 搜索接进应用 {

    // MARK: 面板（第 1、2 项）

    @Test func 三类分组_命令在前文件在后_组内先级别_空输入只有命令() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        let same = try bench.bundle("设置"), helper = try bench.bundle("设置助手"), old = try bench.bundle("旧设置")
        let file = try bench.file("工作/设置.txt"), draft = try bench.file("工作/设置草稿.txt"), last = try bench.file("工作/旧设置.txt")
        #expect(model.placeholder == "搜索")
        // 空输入：不列目录、不问系统。两个来源都只看了偏好，索引没开。
        #expect(await type("  ", in: panel) && !model.rows.isEmpty && model.rows.allSatisfy { $0.id.source == "commands" })
        #expect(bench.folders.listed == 0 && bench.spotlight.probes == 0 && bench.libraryID == nil)
        bench.app.launch(); #expect(await bench.scanned())
        #expect(await type("设置", in: panel))
        let ids = model.rows.map(\.id.item)
        #expect(ids.first == "host.settings" && model.blocks.compactMap(\.title) == [.commands, .apps, .files], "\(ids)")
        // 组内完全同名的在前，只是包含的在后。
        #expect(ids.suffix(6) == [same, helper, old, file, draft, last], "\(ids)")
        #expect(model.selection == model.rows.first?.id)
    }
    @Test func 应用超过20个_组末写确切条数() async throws {
        let bench = try SearchApp(), panel = bench.panel(), model = panel.model
        for index in 0..<21 { try bench.bundle("设置\(index)") }
        #expect(await type("设置", in: panel))
        let total = try #require(model.rows.first { $0.total != nil && $0.category == .apps }?.total)
        #expect(total == SearchCount(value: 21, isExact: true), "\(total)")
    }
    @Test func 应用类别_空输入列全部_运行中的能从动作层隐藏退出_没有结果时能添加文件夹() async throws {
        let bench = try SearchApp(), panel = bench.panel(), model = panel.model
        var paths: [String] = []
        for index in 1...22 { paths.append(try bench.bundle("工具\(index)")) }
        bench.launches.live = [paths[1], paths[2]]
        panel.begin(); defer { panel.dismiss() }
        model.choose(.apps); #expect(await soon { !model.isLoading && model.rows.count >= 22 })
        let own = model.rows.filter { $0.item.id.hasPrefix(bench.root) }
        #expect(own.map(\.item.title) == (1...22).map { "工具\($0)" })   // 按名称排，数字照访达的次序
        let id = SearchModel.RowID(source: "apps", item: paths[1])
        model.select(id)
        #expect(model.selected?.spokenDetail.contains("正在运行") == true && model.selected?.item.dragFile?.path == paths[1])
        func choose(_ title: String) async throws {
            if !panel.isOpen { panel.begin(); model.choose(.apps); #expect(await soon { !model.isLoading }) }
            model.select(id); model.toggleActions()
            let action = try #require(model.actions.first { $0.title == title }, "\(model.actions.map(\.title))")
            model.selectAction(action.id); panel.perform(action)
        }
        model.toggleActions()
        #expect(model.actions.map(\.title) == ["打开", "在访达中显示", "固定", "复制路径", "复制名称", "显示包内容", "设置别名…", "隐藏", "退出", "强制退出…"])
        #expect(model.action(for: KeyCombo(12, [.command, .shift])) == nil)
        model.toggleActions()
        try await choose("显示包内容"); #expect(await soon { bench.finder.revealed == [paths[1] + "/Contents"] })
        try await choose("隐藏"); #expect(await soon { bench.launches.log == ["隐藏 工具2.app"] })
        // 强制退出先在层里问一句，不点确认就不做。
        try await choose("强制退出…"); #expect(await soon { model.page?.title == "强制退出" } && bench.launches.log.count == 1)
        model.closeActions()
        model.closeActions()
        // 退出的应用还赖着时接着去操作下一个：它后来退了，这边打开的确认页不能跟着没了（不然回车就成了「打开」）。
        bench.launches.isAsking = true
        try await choose("退出"); #expect(await soon { bench.launches.log.last == "退出 工具2.app" && !model.isActionsOpen })
        model.select(SearchModel.RowID(source: "apps", item: paths[2])); model.toggleActions()
        let force = try #require(model.actions.first { $0.title == "强制退出…" })
        model.selectAction(force.id); panel.perform(force)
        #expect(await soon { model.page?.title == "强制退出" })
        bench.launches.live.remove(paths[1])
        #expect(await soon { model.rows.first { $0.id == id }?.spokenDetail.contains("正在运行") == false })
        #expect(model.page?.title == "强制退出")
        panel.keyDown(with: key(36, "\r", []))
        #expect(await soon { bench.launches.log.last == "强制退出 工具3.app" && !model.isActionsOpen })
        #expect(bench.launches.opened.isEmpty && panel.isOpen && bench.alerts.isEmpty)
        model.type("没有这个应用"); #expect(await soon { !model.isLoading && model.rows.isEmpty })
        #expect(model.emptyActions.map(\.title) == ["添加应用文件夹…"])
        try FileManager.default.createDirectory(atPath: bench.root + "/更多/没有这个应用.app/Contents", withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "test.more", "CFBundlePackageType": "APPL"], format: .binary, options: 0)
            .write(to: URL(filePath: bench.root + "/更多/没有这个应用.app/Contents/Info.plist"))
        bench.finder.choice = bench.root + "/更多"
        // 选文件夹的窗口关掉后键盘回到面板。面板没上屏，替系统答「还在这里」。
        panel.isHere = { true }; panel.regain = {}; panel.watchFront = { _ in Contracts.Subscription {} }
        panel.run(try #require(model.emptyActions.first))
        #expect(await soon { model.rows.map(\.item.title) == ["没有这个应用"] })
        #expect(AppsSettings.load(bench.app.vault.preferences("search.apps", version: 1)).folders.last == bench.root + "/更多")
    }
    @Test func 边查边出_旧词的结果晚到也不进来_选中的不被抢() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        let old = try bench.file("工作/报价单.txt"), new = try bench.file("工作/合同书.txt"), note = try bench.file("工作/合同.txt")
        bench.app.launch(); #expect(await bench.scanned())
        bench.spotlight.hold()
        model.type("报价"); #expect(await soon { model.rows.map(\.id.item) == [old] && bench.spotlight.asked == 1 })
        #expect(await soon { model.status == "正在查文件" })   // 索引的先到，系统搜索还没答完
        model.type("合同"); #expect(await soon { model.rows.map(\.id.item) == [note, new] && bench.spotlight.asked == 2 })
        #expect(await soon { bench.spotlight.ended == 1 })
        model.move(1); let chosen = model.selection
        bench.spotlight.release(0, [old]); bench.spotlight.release(1, [note])
        #expect(await soon { !model.isLoading } && model.rows.map(\.id.item) == [note, new] && model.selection == chosen)
        model.type("合同书"); #expect(await soon { bench.spotlight.asked == 3 })
        model.close()   // 收起：在查的停下，什么都不留
        #expect(await soon { bench.spotlight.ended == 3 } && model.rows.isEmpty)
    }
    /// 每个来源只给前 200 行，晚到的更靠前时，选中的那行会排到 200 名以外。文件还在，回车照样打开它（APP-03）。
    @Test func 选中的文件被晚到的挤出前200行_不算失效_回车打开的还是它() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        let old = try bench.file("工作/旧报价单.txt"), editor = try #require(panel.field.currentEditor() as? NSTextView)
        bench.app.launch(); #expect(await bench.scanned())
        bench.spotlight.hold()
        model.type("报价单"); #expect(await soon { model.selected?.id.item == old && bench.spotlight.asked == 1 })
        bench.spotlight.release(0, (0..<210).map { "\(bench.root)/工作/报价单\($0).txt" })
        #expect(await soon { !model.isLoading } && model.rows.count > 200)
        #expect(model.selected?.id.item == old && model.selected?.unavailable == nil && model.status == nil, "\(model.selected?.unavailable ?? "")")
        for step in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:))] { #expect(panel.control(panel.field, textView: editor, doCommandBy: step)) }
        #expect(model.selected?.id.item == old)   // 移开再回来，还是它
        _ = try #require(model.pending)   // 没有时真按回车会响提示音
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(await soon { bench.finder.opened == [old] })
    }
    @Test func 选着命令或应用时写出标签_这一类答不了就换到列文件的模式_文件夹里全都列() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        let image = try bench.file("工作/设置.png"), inside = try bench.file("工作/设置助手.app/Contents/Info.plist"), app = String(inside.dropLast("/Contents/Info.plist".count))
        bench.spotlight.turnOff(); bench.app.launch(); #expect(await bench.scanned())
        #expect(await type("设置", in: panel) && model.modes == [.all, .apps, .folders, .files, .commands])
        for category in [SearchMode.commands, .apps] {
            model.choose(category); #expect(await soon { !model.isLoading } && model.mode == category)
            #expect(await type("设置 种类:图片 ", in: panel) && model.tokens.count == 1)
            #expect(model.mode == .folders && model.modes == [.all, .folders, .files] && model.rows.isEmpty, "\(category)")
            model.choose(.files); #expect(await soon { !model.isLoading } && model.rows.map(\.id.item) == [image], "\(category)")
            model.clear(); model.choose(.all); #expect(await type("设置", in: panel))
        }
        #expect(await type("\(bench.root)/工作/设置", in: panel) && !model.showsModes)
        #expect(await soon { !model.isLoading } && Set(model.rows.map(\.id.item)).isSuperset(of: [app, image]), "\(model.rows.map(\.id.item))")
    }
    /// 索引不收应用：系统搜索开着时靠它，关着时当场往下找。
    @Test(arguments: [true, false]) func 停在文件模式进了文件夹_更深处的应用也列(isSystemOn: Bool) async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(bench.app.searchModes), model = panel.model; defer { model.close() }
        if !isSystemOn { bench.spotlight.turnOff() }
        let image = try bench.file("工作/设置.png"), inside = try bench.file("工作/工具/设置助手.app/Contents/Info.plist"), app = String(inside.dropLast("/Contents/Info.plist".count))
        bench.app.launch(); #expect(await bench.scanned())
        #expect(model.step(1) && model.mode == .files); if isSystemOn { bench.spotlight.hold() }
        let asked = bench.spotlight.asked; model.type("\(bench.root)/工作/设置")
        if isSystemOn { #expect(await soon { bench.spotlight.asked > asked }); bench.spotlight.release(asked, [app], kind: .folder) }
        #expect(await soon { !model.isLoading && Set(model.rows.map(\.id.item)) == [app, image] } && model.mode == .files, "\(model.rows.map(\.id.item))")
    }
    @Test func 动作层里写着进入的键_按下去只进一层() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model; defer { panel.dismiss() }
        // 里面那一层的第一项也是文件夹：进了两层就看得出来。
        let folder = (try bench.file("工作/报价夹/里层/别的.txt") as NSString).deletingLastPathComponent as NSString, outer = folder.deletingLastPathComponent
        bench.app.launch(); #expect(await bench.scanned()); panel.begin(); panel.beep = { Issue.record("不该响提示音") }
        let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .function, .numericPad], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125)!
        for opens in [true, false] {
            model.clear(); #expect(await type("报价夹", in: panel) && model.selected?.id.item == outer)
            if opens { model.toggleActions(); #expect(model.actions.first { $0.id == "enter" }?.key?.displayText == "⌘↓" && model.isActionsOpen) }
            #expect(panel.performKeyEquivalent(with: down) && !model.isActionsOpen)
            #expect(await soon { !model.isLoading && model.rows.map(\.item.title) == ["里层"] } && model.place?.title == "报价夹", "\(opens) \(model.place?.title ?? "没进去")")
        }
    }
    @Test func 目录提成标签_只剩那个目录里的文件_应用不掺进来_去掉又回来() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        let inside = try bench.file("工作/合同/报价.txt"), outside = try bench.file("工作/发票/报价.txt"), app = try bench.bundle("报价助手")
        bench.app.launch(); #expect(await bench.scanned())
        #expect(await type("合同/报价", in: panel) && model.tokens.map(\.title) == ["合同"] && model.query == "报价" && panel.field.stringValue == "报价")
        #expect(model.rows.map(\.id.item) == [inside] && bench.folders.listed == 0)
        #expect(await type("报价 ext:txt ", in: panel) && model.tokens.count == 2 && model.rows.map(\.id.item) == [inside])
        for token in model.tokens { model.remove(token) }
        #expect(await soon { !model.isLoading } && Set(model.rows.map(\.id.item)) == [inside, outside, app] && model.tokens.isEmpty)
    }
    /// 逐字打与整段粘贴，落到同一个位置、剩下同样的字（FIL-05）。
    @Test(arguments: [("~/Desktop/报价", "Desktop"), ("~/文稿/报价", "Documents")]) func 逐字打路径与整段粘贴_到同一处(_ text: String, _ folder: String) async throws {
        let bench = try SearchApp(), home = URL.homeDirectory.path; bench.spotlight.turnOff()
        try bench.file("家/Desktop/报价单.txt"); try bench.file("家/Documents/报价单.txt"); try bench.file("家/Desktop/别的.txt")
        var results: [(place: SearchToken?, query: String, rows: [String])] = []
        for isTyped in [true, false] {
            let panel = bench.panel(), model = panel.model
            if isTyped { for letter in text { #expect(await type(model.query + String(letter), in: panel)) } } else { #expect(await type(text, in: panel)) }
            results.append((model.place, model.query, model.rows.filter { $0.id.source == "files" }.map(\.id.item)))
            model.close()
        }
        let expected = FileToken.place(.init(root: nil, path: "\(home)/\(folder)")).token
        #expect(results.allSatisfy { $0.query == "报价" && $0.rows == ["\(home)/\(folder)/报价单.txt"] && $0.place?.isSamePlace(as: expected) == true && $0.place?.title == expected.title && $0.place?.trail?.map(\.title) == expected.trail?.map(\.title) }, "\(results)")
    }
    @Test func 读受保护的文件夹时_系统的询问里写着用途() {
        for folder in ["Desktop", "Documents", "Downloads"].map({ $0 + "Folder" }) + ["RemovableVolumes", "NetworkVolumes", "FileProviderDomain"] {
            #expect(Bundle.main.object(forInfoDictionaryKey: "NS\(folder)UsageDescription") as? String == "列出你打开的文件夹里有什么，不上传。", "\(folder)")
        }
    }
    @Test func 执行时已经没了_应用撤下_文件变灰_各说一次() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        let app = try bench.bundle("报价助手"), file = try bench.file("工作/报价.txt"), kept = try bench.file("工作/报价二.txt")
        bench.app.launch(); #expect(await bench.scanned())
        #expect(await type("报价", in: panel) && model.rows.map(\.id.item) == [app, file, kept], "\(model.rows.map(\.id.item))")
        try FileManager.default.removeItem(atPath: app); try FileManager.default.removeItem(atPath: file)
        // 另有一份同名的，也不许顶上去。
        try bench.file("工作/别处/报价.txt")
        model.select(.init(source: "files", item: file)); panel.perform(try #require(model.pending))
        #expect(await soon { model.selected?.unavailable == "文件不在原处了" } && bench.alerts.isEmpty)   // 执行前就看出来了，不弹窗
        #expect(model.pending == nil && model.rows.contains { $0.id.item == file } && bench.finder.opened.isEmpty)
        model.select(.init(source: "apps", item: app)); panel.perform(try #require(model.pending))
        #expect(await soon { model.selected?.unavailable == "应用不在原处了" } && bench.alerts.isEmpty)
        model.select(.init(source: "files", item: kept))
        #expect(bench.launches.opened.isEmpty)
    }
    @Test func 动作照画板分组_面板的键与登记的固定按键一致() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        let app = try bench.bundle("报价助手"), file = try bench.file("工作/报价.txt"), folder = (try bench.file("工作/报价夹/别的.txt") as NSString).deletingLastPathComponent
        bench.app.launch(); #expect(await bench.scanned())
        #expect(await type("报价", in: panel))
        func actions(_ id: String) throws -> [SearchResult.Action] { try #require(model.rows.first { $0.id.item == id }).item.actions }
        #expect(try actions(app).map(\.title) == ["打开", "在访达中显示", "固定", "复制路径", "复制名称", "显示包内容", "设置别名…"] && actions(app).allSatisfy { !$0.startsGroup })
        let titles = ["打开", "预览", "打开方式", "在访达中显示", "看所在的文件夹", "固定", "在终端打开", "复制文件", "复制路径", "复制名称", "改名…", "移动到…", "复制到…", "移到废纸篓"]
        #expect(try actions(file).map(\.title) == titles && actions(folder).map(\.title) == ["打开", "进入"] + titles[1...5] + ["设置别名…"] + titles[6...])
        #expect(try [file, folder].allSatisfy { try actions($0).filter(\.startsGroup).map(\.title) == ["复制文件", "改名…"] })
        // 每个带键的动作都登记过同名同键，反过来登记的每个键面板都认。
        let fixed = HostComponent.manifest.actions.filter { $0.scope == .searchPanel }
        var keys: [String: KeyCombo] = [:]
        for action in fixed { keys["\(action.title) \(action.suggestedKey!.displayText)"] = action.suggestedKey }
        for action in try actions(app) + actions(file) + actions(folder) { if let key = action.key { #expect(keys["\(action.title) \(key.displayText)"] == key, "\(action.title)") } }
        for title in ["在访达中显示", "复制路径"] {
            let key = try #require(fixed.first { $0.title == title }?.suggestedKey)
            for id in [app, file, folder] { model.select(.init(source: id == app ? "apps" : "files", item: id)); #expect(model.action(for: key)?.title == title) }
        }
        // 真的按下去。
        for (count, id) in [app, file].enumerated() {
            model.select(.init(source: id == app ? "apps" : "files", item: id))
            // 执行前要复核，前一个没完时再按不算。
            #expect(panel.performKeyEquivalent(with: key(36, "\r", .command))); #expect(await soon { bench.finder.revealed.count == count + 1 })
            #expect(panel.performKeyEquivalent(with: key(8, "c", [.option, .command]))); #expect(await soon { bench.board.written.count == count + 1 })
        }
        #expect(bench.finder.revealed == [app, file] && bench.board.written == [app, file])
        #expect(panel.performKeyEquivalent(with: key(16, "y", .command))); #expect(await soon { model.quickLook?.path == file } && model.back())
    }
    /// 每一项都从面板里走：直接按键、⌘K 的层、右键与旁白的那份清单。
    @Test func 文件的动作从面板里走得通_按键_动作层_撤销() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model, archive = bench.root + "/归档"
        let file = try bench.file("工作/报价.txt"); try FileManager.default.createDirectory(atPath: archive, withIntermediateDirectories: true)
        // 选文件夹的窗口关掉后，当作还在本应用里：不看用户此刻真正在哪个应用。
        panel.isHere = { true }; panel.regain = {}; panel.watchFront = { _ in Contracts.Subscription {} }
        panel.begin(); defer { panel.dismiss() }
        bench.app.launch(); #expect(await bench.scanned()); #expect(await type("报价", in: panel) && model.selected?.id.item == file)
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
        // 撤销以后面板要重查，等那一行答回来再接着做。
        func choose(_ title: String) async throws { try await bench.ready(title, file, in: model); if !model.isActionsOpen { model.toggleActions() }; model.selectAction(try #require(model.actions.first { $0.title == title }).id); enter() }
        func enter() { let field = model.isActionsOpen ? panel.layerField : panel.field; if let editor = field.currentEditor() as? NSTextView { _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) } }
        func undo(_ status: String) async throws { #expect(await soon { model.status == status && model.statusButton == .undo }, "\(model.status ?? "没有")"); model.undo(); #expect(await soon { !model.isWorking && exists(file) && model.selected?.isDone == false && !model.isLoading }) }

        #expect(panel.performKeyEquivalent(with: key(8, "c", .command))); #expect(await soon { bench.board.files == [file] })
        if !panel.isOpen { panel.begin(); #expect(await type("报价", in: panel)) }
        // 层没打开时 ⌘⌫ 是删字，不碰文件。
        #expect(model.action(for: KeyCombo(51, .command)) == nil); model.toggleActions()
        #expect(panel.performKeyEquivalent(with: key(51, "\u{7f}", .command))); #expect(await soon { !exists(file) }); try await undo("已移到废纸篓")
        // 改名：层里的输入框，先选中后缀前。
        try await choose("改名…"); #expect(await soon { model.page?.title.hasPrefix("改名") == true })
        try #require(panel.layerField.currentEditor() as? NSTextView).insertText("合同", replacementRange: NSRange(location: NSNotFound, length: 0)); enter()
        #expect(await soon { exists(bench.root + "/工作/合同.txt") }); try await undo("已改名")
        // 取消选文件夹：什么也不说。
        try await choose("移动到…"); #expect(await soon { !model.isWorking && !model.isActionsOpen } && exists(file) && model.statusButton == nil && model.selected?.unavailable == nil && bench.alerts.isEmpty)
        bench.finder.choice = archive
        try await choose("移动到…"); #expect(await soon { exists(archive + "/报价.txt") }); try await undo("已移动到「归档」")
        try await choose("复制到…"); #expect(await soon { model.status == "已复制到「归档」" } && exists(file) && exists(archive + "/报价.txt") && model.selected?.isDone == false)
        model.undo(); #expect(await soon { !exists(archive + "/报价.txt") && !model.isWorking })
        // 打开方式：⌘O 直接到那一层，默认的在前。
        bench.hands.applications = [URL(filePath: "/应用/阅卷.app"), URL(filePath: "/应用/纸上谈.app")]
        #expect(panel.performKeyEquivalent(with: key(31, "o", .command))); #expect(await soon { model.page?.title == "打开方式" && model.actions.map(\.title) == ["阅卷", "纸上谈", "选其他应用…"] })
        model.move(1); enter(); #expect(await soon { bench.hands.log == ["纸上谈.app 报价.txt"] })
        if !panel.isOpen { panel.begin(); #expect(await type("报价", in: panel)) }
        #expect(panel.performKeyEquivalent(with: key(17, "t", [.option, .command]))); #expect(await soon { bench.hands.log.last == "终端 工作" } && bench.alerts.isEmpty)
    }
    /// 用户看一眼「已移到废纸篓」再按撤销，索引早就记下它不在了；放回来的要再过一会儿才知道。
    @Test func 撤销时索引还当它不在_那一行照样能接着用() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        let file = try bench.file("工作/报价.txt"); panel.begin(); defer { panel.dismiss() }
        bench.app.launch(); #expect(await bench.scanned()); #expect(await type("报价", in: panel) && model.selected?.id.item == file)
        panel.perform(try #require(model.selected?.item.actions.first { $0.id == "trash" })); #expect(await soon { model.statusButton == .undo })
        // 不等系统的通知，直接让索引重看一遍。
        let index = try #require(bench.index); index.refresh(try #require(index.roots.first?.id)); #expect(await bench.scanned())
        #expect(await bench.isIndexed(file) == false)
        model.undo(); #expect(await soon { !model.isWorking && model.selected?.isDone == false && !model.isLoading } && FileManager.default.fileExists(atPath: file))
        try await bench.ready("移动到…", file, in: model)
    }
    @Test func 位置被同名的另一个占了_面板里不动它() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        let file = try bench.file("工作/报价.txt"); panel.begin(); defer { panel.dismiss() }
        bench.app.launch(); #expect(await bench.scanned()); #expect(await type("报价", in: panel) && model.selected?.id.item == file)
        let trash = try #require(model.selected?.item.actions.first { $0.id == "trash" })
        try FileManager.default.moveItem(atPath: file, toPath: bench.root + "/搬走.txt"); try bench.file("工作/报价.txt")
        panel.perform(trash)
        #expect(await soon { model.selected?.unavailable == "文件不在原处了" } && FileManager.default.fileExists(atPath: file) && model.statusButton == nil)
    }
    private func key(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    // MARK: 图片与影片接着做

    /// 打开面板、照全名找到它，从动作层里选一项。
    private func choose(_ title: String, _ file: String, in panel: SearchPanel) async throws {
        let model = panel.model
        if !panel.isOpen { panel.begin() }
        #expect(await type("门头", in: panel)); model.select(.init(source: "files", item: file)); model.toggleActions()
        let action = try #require(model.actions.first { $0.title == title }, "\(model.actions.map(\.title))")
        model.selectAction(action.id); panel.perform(action)
    }
    @Test func 找到的图片能编辑_识字_钉住_影片能转成动图_先收面板再做() async throws {
        let bench = try SearchApp(roots: ["工作"], hasTools: true), panel = bench.panel(), model = panel.model, app = bench.app!
        let picture = try bench.picture("工作/门头照片.png"), movie = try bench.file("工作/门头.mov")
        app.launch(); #expect(await bench.scanned()); app.pluginCenter.start(); defer { app.pluginCenter.stop(); panel.dismiss() }
        func actions(_ id: String) async throws -> [SearchResult.Action] { if !panel.isOpen { panel.begin() }; model.clear(); #expect(await type("门头", in: panel)); return try #require(model.rows.first { $0.id.item == id }).item.actions }
        // 名称、次序都来自各功能的正式清单；「动图」默认没开启。
        let listed = try await actions(picture)
        #expect(listed.prefix(6).map(\.title) == ["打开", "预览", "编辑", "OCR", "钉住", "打开方式"] && listed.filter(\.startsGroup).map(\.title) == ["打开方式", "复制文件", "改名…"])
        #expect(try await actions(movie).prefix(3).map(\.title) == ["打开", "预览", "打开方式"])
        await app.pluginCenter.setComponent("record.gif", on: true)
        #expect(try await actions(movie).prefix(4).map(\.title) == ["打开", "预览", "转成动图", "打开方式"])
        for (title, id) in [("编辑", "capture.editor"), ("OCR", "ocr.text")] as [(String, ComponentID)] {
            try await choose(title, picture, in: panel); #expect(await soon { bench.got(id).count == 1 } && !panel.isOpen, "\(title)")
            guard case .file(let file)? = bench.got(id).first else { Issue.record("\(title)没收到文件"); continue }
            #expect(file.url.path == picture && file.grant == .searchResult)
        }
        try await choose("转成动图", movie, in: panel); #expect(await soon { bench.got("record.gif").count == 1 } && !panel.isOpen)
        guard case .video(let film)? = bench.got("record.gif").first else { Issue.record("没收到影片"); return }
        #expect(film.url.path == movie && film.grant == .searchResult)
        // 只收图片的，读出来再交；交完文件搜索不留着它。
        try await choose("钉住", picture, in: panel); #expect(await soon { bench.got("capture.pin").count == 1 } && !panel.isOpen)
        guard case .image(let image)? = bench.got("capture.pin").first else { Issue.record("没收到图片"); return }
        #expect(image.width == 60 && image.height == 40)
        #expect(await soon { !bench.held.contains { $0.hasPrefix("图像") } } && bench.alerts.isEmpty)
        // 「编辑」「贴图」关了各少一项，「OCR」不受影响。
        await app.pluginCenter.setComponent("capture.editor", on: false); #expect(try await actions(picture).prefix(5).map(\.title) == ["打开", "预览", "OCR", "钉住", "打开方式"])
        await app.pluginCenter.setComponent("capture.pin", on: false); #expect(try await actions(picture).prefix(4).map(\.title) == ["打开", "预览", "OCR", "打开方式"])
    }
    @Test func 图片被换掉了_面板停下不交_读不出来由提示窗写原因() async throws {
        let bench = try SearchApp(roots: ["工作"], hasTools: true), panel = bench.panel(), model = panel.model
        let picture = try bench.picture("工作/门头照片.png"), broken = try bench.file("工作/门头.png")
        bench.app.launch(); #expect(await bench.scanned()); defer { panel.dismiss() }
        try await choose("钉住", broken, in: panel)
        #expect(await soon { bench.alerts.count == 1 } && !panel.isOpen)
        #expect(bench.alerts.first?.title == "没有完成" && bench.alerts.first?.text.hasPrefix("打不开这张图片，文件可能已损坏") == true, "\(bench.alerts)")
        panel.begin(); #expect(await type("门头", in: panel)); model.select(.init(source: "files", item: picture))
        let actions = try #require(model.selected?.item.actions)
        try FileManager.default.moveItem(atPath: picture, toPath: bench.root + "/搬走.png"); try bench.picture("工作/门头照片.png")
        panel.perform(try #require(actions.first { $0.title == "编辑" }))
        #expect(await soon { model.selected?.unavailable == "文件不在原处了" } && panel.isOpen)
        #expect(["capture.editor", "capture.pin", "ocr.text"].allSatisfy { bench.app.runtime.liveInstance(of: $0) == nil } && bench.alerts.count == 1)
    }

    // MARK: 后台与开关（第 3 项）

    @Test func 启动后只给有目录的接着监听_没有查询就不读不问() async throws {
        let none = try SearchApp(); none.app.launch()
        #expect(none.app.runtime.liveInstance(of: "search.files") == nil && none.app.runtime.liveInstance(of: "search.apps") == nil)
        let bench = try SearchApp(roots: ["工作"]); try bench.file("工作/甲方.txt")
        bench.app.launch(); #expect(await bench.scanned() && bench.index?.roots.first?.isWatched == true)
        try bench.file("工作/新来的.txt"); #expect(await soon { bench.index?.roots.first?.count == 2 })
        #expect(bench.folders.listed == 0 && bench.spotlight.probes == 0 && bench.app.runtime.liveInstance(of: "search.apps") == nil)
    }
    @Test(arguments: [true, false], [true, false]) func 任意开关组合_面板_菜单_设置_快捷键页都对(apps: Bool, files: Bool) async throws {
        let bench = try SearchApp(roots: ["工作"]); try bench.bundle("报价助手"); try bench.file("工作/报价.txt")
        let app = bench.app!; app.launch(); #expect(await bench.scanned())
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let panel = bench.panel(), model = panel.model
        #expect(await type("报价", in: panel))
        // 面板开着时关掉。
        if !apps { await app.pluginCenter.setComponent("search.apps", on: false) }
        if !files { await app.pluginCenter.setComponent("search.files", on: false) }
        let sources = (apps ? ["apps"] : []) + (files ? ["files"] : []), titles = ["全部"] + (apps ? ["应用"] : []) + (files ? ["文件夹", "文件"] : []) + ["命令"]
        #expect(model.sources.map(\.id) == ["commands", "features"] + sources + ["web"] && model.modes.map(\.title) == titles && panel.field.placeholderAttributedString?.string == model.placeholder)
        // 选中的那行留在原处变灰，别的跟着撤掉。
        model.clear(); #expect(await type("报价", in: panel))
        #expect(model.titles("apps") == (apps ? ["报价助手"] : []) && model.titles("files") == (files ? ["报价.txt"] : []))
        for (text, id, isOn) in [("刷新应用列表", "search.apps.refresh", apps), ("管理应用别名", "search.apps.aliases", apps), ("添加搜索目录", "search.files.addFolder", files), ("暂停目录索引", "search.files.pauseIndex", files)] {
            #expect(await type(text, in: panel) && model.rows.contains { $0.id == .init(source: "commands", item: id) } == isOn, "\(text)")
        }
        // 菜单里只有「搜索」，不随它们变。
        let menu = NSMenu(), content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault)
        content.menuNeedsUpdate(menu)
        #expect(menu.items.filter { $0.title == "搜索" }.count == 1 && !menu.items.contains { $0.title.contains("应用") || $0.title.contains("目录") })
        // 设置里两行都在，开关对得上；快捷键页没有它们的行，面板的固定按键照列。
        let row = try #require(app.pluginCenter.plugins.first { $0.id == "search" })
        #expect(row.components.map(\.title) == ["应用", "文件"] && row.components.map(\.isOn) == [apps, files] && row.isOn == (apps || files))
        #expect(!app.shortcuts.groups.flatMap(\.rows).contains { $0.id.rawValue.hasPrefix("search.") } && app.shortcuts.fixed.flatMap(\.rows).contains { $0.title == "更多动作" })
        // 关掉的放干净，索引与目录清单留着。
        for (id, isOn) in [("search.apps", apps), ("search.files", files)] as [(ComponentID, Bool)] where !isOn {
            #expect(app.runtime.liveInstance(of: id) == nil && app.ledger.entries(of: id).isEmpty)
        }
        #expect(bench.libraryID != nil && bench.settings.roots.count == 1 && bench.spotlight.ended == bench.spotlight.asked)
        // 再开回来，不用重新添加。
        await app.pluginCenter.open(["search.apps", "search.files"]); #expect(await bench.scanned())
        model.clear(); #expect(await type("报价", in: panel) && model.titles("apps") == ["报价助手"] && model.titles("files") == ["报价.txt"])
    }

    // MARK: 清除目录索引（第 4 项）

    @Test func 开着时走组件自己的确认框_取消不动_清完照清单重扫_开关与目录都在() async throws {
        let bench = try SearchApp(roots: ["工作"]); try bench.file("工作/报价.txt")
        let app = bench.app!; app.launch(); #expect(await bench.scanned())
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        let old = try #require(bench.libraryID)
        bench.answer = .cancel; await app.pluginCenter.eraseData("search.files")
        #expect(bench.alerts.map(\.title) == ["清除目录索引？"] && bench.alerts[0].text.hasSuffix("下次搜索要重新扫描 1 个目录，文件不受影响。") && bench.libraryID == old)
        bench.answer = .init(rawValue: 2); bench.alerts = []; await app.pluginCenter.eraseData("search.files")   // 第二个按钮「清除」
        #expect(await bench.scanned() && bench.alerts.count == 1 && bench.libraryID != nil && bench.libraryID != old)
        #expect(app.runtime.isOn("search.files") && bench.settings.roots.count == 1)
    }
    @Test func 开着时索引删不掉_提示没有清除_旧的还在() async throws {
        let bench = try SearchApp(roots: ["工作"]); try bench.file("工作/报价.txt")
        let app = bench.app!; app.launch(); #expect(await bench.scanned())
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        let old = try #require(bench.libraryID), library = bench.library
        // 不能靠把目录改成只读：每次取目录都会把权限收回 0700。
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: library)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: library) }
        bench.answer = .init(rawValue: 2); await app.pluginCenter.eraseData("search.files")
        #expect(bench.alerts.map(\.title) == ["清除目录索引？", "没有清除「文件」的数据"] && bench.alerts.last?.text == "目录索引删不掉" && bench.libraryID == old, "\(bench.alerts)")
    }
    /// 关着时宿主有两条：功能页右键的「清除数据…」先问，占用空间组的「清除」不问。
    @Test(arguments: [true, false]) func 关着时走宿主的流程_整个目录删掉_目录清单还在_再开重扫(asks: Bool) async throws {
        let bench = try SearchApp(roots: ["工作"]); try bench.file("工作/报价.txt")
        let app = bench.app!; app.launch(); #expect(await bench.scanned())
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        await app.pluginCenter.setComponent("search.files", on: false); #expect(bench.libraryID != nil)
        bench.answer = .alertFirstButtonReturn
        if asks { await app.pluginCenter.eraseData("search.files") } else { await app.pluginCenter.clearCache("search.files") }
        #expect(bench.alerts.map(\.title) == (asks ? ["清除「文件」的数据？"] : []) && bench.alerts.allSatisfy { $0.text.hasPrefix("目录索引（只有文件名与位置，没有正文），共 ") }, "\(bench.alerts)")
        #expect(bench.libraryID == nil && !app.runtime.isOn("search.files") && bench.settings.roots.count == 1)
        await app.pluginCenter.open(["search.files"])
        #expect(await bench.scanned() && bench.index?.roots.first?.count == 1)
    }

    @Test func 占用空间组_开着由组件自己问_关着不问直接清_开关都不动() async throws {
        let bench = try SearchApp(roots: ["工作"]); try bench.file("工作/报价.txt")
        let app = bench.app!; app.launch(); #expect(await bench.scanned())
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        let page = StorageModel(features: app.pluginCenter, center: app.center); page.start(); defer { page.stop() }
        func row() -> StorageRow? { page.rows.first { $0.id.component == "search.files" } }
        #expect(await soon { row() != nil })
        let old = try #require(bench.libraryID), open = try #require(row())
        #expect(open.title == "目录索引" && open.label == "清除…")
        bench.answer = .init(rawValue: 2); await page.press(open)
        #expect(await bench.scanned() && bench.alerts.map(\.title) == ["清除目录索引？"] && bench.libraryID != nil && bench.libraryID != old && app.runtime.isOn("search.files"))
        await app.pluginCenter.setComponent("search.files", on: false); bench.alerts = []
        #expect(await soon { row()?.label == "清除" })
        await page.press(try #require(row()))
        #expect(bench.alerts.isEmpty && bench.libraryID == nil && !app.runtime.isOn("search.files") && bench.settings.roots.count == 1)
    }

    // MARK: 设置（第 5 项）

    @Test func 面板里的四个入口都到对的那一处() async throws {
        let bench = try SearchApp(), app = bench.app!, panel = bench.panel(), model = panel.model, bundle = try bench.bundle("报价助手")
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        bench.spotlight.turnOff()
        func landing() -> SettingsLanding? { let place = app.pluginCenter.landing; app.pluginCenter.landing = nil; return place }
        func run(_ action: SearchResult.Action) async { let count = bench.shell.calls.count; panel.run(action); #expect(await soon { bench.shell.calls.count == count + 1 }) }
        #expect(await type("报价", in: panel))
        await run(try #require(model.rows.first { $0.id.item == bundle }?.item.actions.first { $0.title == "设置别名…" }))
        #expect(landing() == SettingsLanding(page: "search", anchor: "apps", argument: "aliases:\(bundle)"))
        // 没有系统索引、也没添加目录：提示条上的「添加目录…」。
        model.clear(); #expect(await type("没有这个", in: panel))
        func buttons() -> [SearchResult.Action] { model.strips.compactMap { if case .action(let action)? = $0.button { action } else { nil } } }
        #expect(model.strips.map(\.text) == ["选几个文件夹，就能按名称找文件\n只记文件名，不记正文。开发缓存会自动略过。会收录 Spotlight 里排除的位置。"] && buttons().map(\.title) == ["开始"])
        // 没有结果：个人文件夹没查时给「添加目录…」，查过了才是「看不查找的规则」。
        panel.run(model.strips[0].moreButtons[0]); #expect(await soon { model.isEmptyResult && !model.isLoading } && bench.settings.hasDeclinedFolders)
        #expect(model.drawnActions.map(\.title) == ["添加目录…", "搜网页"])
        bench.spotlight.turnOn(); panel.model.open(); model.clear(); #expect(await type("没有这个", in: panel))
        #expect(model.drawnActions.map(\.title) == ["换个目录…", "搜网页"])
        // 「全部」里第二个位置归了「搜网页」，规则在「文件」里。
        model.choose(.files); #expect(await soon { model.isEmptyResult && !model.isLoading })
        await run(try #require(model.drawnActions.first { $0.title == "看不查找的规则" }))
        #expect(landing() == SettingsLanding(page: "search", anchor: "excludes"))
        model.choose(.all)
        // 目录不见了：「搜索范围…」。
        try FilesSettings.edit(app.vault.preferences("search.files", version: 1)) { $0.roots = [RootRecord(title: "归档", path: bench.root + "/归档", volume: SystemVolumes().locate(bench.root)!.volume.key, relative: "没有这个目录/归档")] }
        _ = try await app.center.start(Invocation(action: "search.files.sync", source: .settings)).value.get()
        #expect(await soon { bench.index?.roots.first?.display == .missing })
        model.clear(); #expect(await type("没有这个", in: panel) && model.strips.contains { $0.text == "归档不见了" })
        await run(try #require(buttons().first { $0.title == "搜索范围…" }))
        #expect(landing() == SettingsLanding(page: "search", anchor: "folders"))
        // 关着的组件：提示窗上的「去开启」。
        await app.pluginCenter.setComponent("search.files", on: false)
        bench.answer = .init(rawValue: 2); bench.alerts = []
        app.center.onFailure("search.files.addFolder", .disabled("search.files"))
        #expect(await soon { bench.shell.calls.count == 4 } && bench.alerts.map(\.text) == ["「文件」未开启"])
        #expect(landing() == SettingsLanding(page: "search", component: "search.files") && Set(bench.shell.calls) == ["settings:search"])
    }
    /// 用户的系统搜索是关着的，这是第一次用时看到的样子。
    @Test func 系统搜索关着_刚打开有卡_回车是命令_开了系统搜索就没有_加上目录当场能搜() async throws {
        let bench = try SearchApp(); bench.spotlight.turnOff(); let panel = bench.panel(), model = panel.model
        panel.isHere = { true }; panel.regain = {}; panel.watchFront = { _ in Contracts.Subscription {} }; panel.watchSwitches = { _ in Contracts.Subscription {} }
        #expect(await soon { model.strips.first?.options.map(\.title) == ["整个个人文件夹"] } && model.blocks.first?.isLead == true)
        #expect(model.selection == model.rows.first?.id && model.rows.allSatisfy { $0.id.source == "commands" } && bench.libraryID == nil && bench.settings.roots.isEmpty)
        // 系统设置里打开了系统搜索，再打开面板：先照上次的画，问到以后撤下，下次就不画了。
        model.close(); bench.spotlight.turnOn(); model.open(); #expect(await soon { model.strips.isEmpty }); model.close(); model.open(); #expect(model.strips.isEmpty && !model.rows.isEmpty)
        model.close(); bench.spotlight.turnOff(); model.open(); #expect(await soon { model.strips.count == 1 })
        try bench.file("工作/报价单.txt"); bench.finder.choice = bench.root + "/工作"
        panel.run(try #require(model.strips.first?.moreButtons.first { $0.title == "不用" })); #expect(await soon { bench.settings.hasDeclinedFolders && model.strips.isEmpty })
        #expect(await type("报价单", in: panel) && model.isEmptyResult)
        #expect(model.drawnActions.map(\.title) == ["添加目录…", "搜网页"] && model.focus == model.stops.first)
        panel.run(try #require(model.drawnActions.first))
        #expect(await soon { model.titles("files") == ["报价单.txt"] } && model.query == "报价单" && bench.settings.roots.map(\.title) == ["工作"] && bench.shell.calls.isEmpty)
    }
    @Test func 固定的刚打开就列_不看盘也不取它的图标_取消了当场没有() async throws {
        let bench = try SearchApp(roots: ["工作"]), app = try bench.bundle("流水账"), path = try bench.file("工作/付款方式.md"), panel = bench.panel(), model = panel.model
        bench.app.launch(); #expect(await bench.scanned())
        func pin(_ text: String, _ source: String, _ id: String) async throws {
            #expect(await type(text, in: panel)); model.select(.init(source: source, item: id))
            panel.perform(try #require(model.selected?.item.actions.first { $0.id == "pin" })); #expect(await soon { model.selected?.item.pinnedAt != nil })
        }
        try await pin("付款方式", "files", path); try await pin("流水账", "apps", app)
        #expect(await type("付款方式", in: panel) && model.selected?.item.accessories.contains(.symbol("pin.fill", name: "已固定")) == true)
        let listed = bench.folders.listed, looked = bench.disk.asked; model.close(); panel.begin(); defer { panel.dismiss() }
        #expect(!model.isLoading && model.rows.prefix(2).map(\.item.title) == ["付款方式.md", "流水账"] && model.selection == model.rows.first?.id && model.blocks.first?.heading == "固定")
        #expect(bench.folders.listed == listed && bench.disk.asked == looked && model.rows[0].item.icon == .symbol("doc") && model.rows[1].item.icon == .file(URL(filePath: app)))
        // 与真用时一样先收起再做。
        panel.perform(try #require(model.selected?.item.actions.first)); #expect(await soon { bench.finder.opened == [path] } && !panel.isOpen && bench.alerts.isEmpty)
        panel.begin(); model.select(.init(source: "apps", item: app)); panel.perform(try #require(model.selected?.item.actions.first)); #expect(await soon { bench.launches.opened == [app] } && !panel.isOpen && bench.alerts.isEmpty)
        panel.begin(); model.toggleActions(); model.selectAction("unpin"); panel.perform(try #require(model.pending))
        #expect(await soon { model.rows.first?.item.title == "流水账" && model.selection == model.rows.first?.id } && bench.settings.pins.isEmpty)
        await bench.app.pluginCenter.setComponent("search.apps", on: false); model.close(); model.open()
        #expect(model.rows.allSatisfy { $0.id.source == "commands" } && model.blocks.allSatisfy { $0.heading == nil })
        await bench.app.pluginCenter.setComponent("search.apps", on: true); model.close(); model.open(); #expect(model.rows.first?.item.title == "流水账")   // 关掉来源，记录留着
    }
    @Test func 在固定一组里给文件夹改名_它里面固定的接着打得开_撤销也回去() async throws { try await renamePinned(.everything) }
    @Test func 文件夹的别名就地设_当场找得到_清空就没了() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model, folder = (try bench.file("工作/合同/甲.md") as NSString).deletingLastPathComponent
        panel.begin(); defer { panel.dismiss() }
        bench.app.launch(); #expect(await bench.scanned()); #expect(await type("合同", in: panel) && model.selected?.id.item == folder)
        func write(_ text: String) async throws {
            model.toggleActions(); model.selectAction("alias"); panel.perform(try #require(model.pending)); #expect(await soon { if case .edit(let edit, _)? = model.page?.content { model.page?.title == "设置别名" && edit.button == "完成" } else { false } })
            let editor = try #require(panel.layerField.currentEditor() as? NSTextView)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            _ = panel.control(panel.layerField, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        }
        try await write("a/b"); #expect(await soon { model.page?.problem == "别名里不能有 /" }); _ = model.back(); _ = model.back()
        try await write(" kk "); #expect(await soon { model.status == "已设置别名" } && model.selected?.isDone == false)
        #expect(await type("kk", in: panel) && model.selected?.id.item == folder && model.rows.count == 1 && model.selected?.item.accessories.contains(.tag("kk")) == true)
        try await write(""); #expect(await soon { model.status == "已清除别名" }); #expect(await type("kk ", in: panel) && model.rows.isEmpty)
    }
    /// 与一个也没固定时比。取最快的一次，免得机器忙时量到的是排队。
    @Test func 固定十六个时第一帧不慢过16毫秒() async throws {
        let bench = try SearchApp(roots: ["工作"]), panel = bench.panel(), model = panel.model
        func first() -> Duration {
            (0..<12).map { _ in
                model.close(); panel.layoutIfNeeded()
                return ContinuousClock().measure { model.open(); panel.layoutIfNeeded(); panel.contentView.map { view in view.bitmapImageRepForCachingDisplay(in: view.bounds).map { view.cacheDisplay(in: view.bounds, to: $0) } } }
            }.min()!
        }
        let bare = first()
        let (disk, relative) = try #require(SystemVolumes().locate(bench.root))
        try FilesSettings.edit(bench.app.vault.preferences("search.files", version: 1)) { settings in
            settings.pins = (0..<8).map { PinnedFile(place: SavedPlace(VolumeSpot(volume: disk.key, relative: "\(relative)/工作/\($0).pdf"), path: "\(bench.root)/工作/\($0).pdf"), isFolder: $0 % 2 == 0) }
        }
        let preferences = bench.app.vault.preferences("search.apps", version: 1)
        var apps = AppsSettings.load(preferences); apps.pins = (0..<8).map { PinnedApp(path: "\(bench.root)/应用/\($0).app", name: "应用\($0)") }; try preferences.save(apps)
        for id: ComponentID in ["search.apps", "search.files"] { await bench.app.pluginCenter.setComponent(id, on: false); await bench.app.pluginCenter.setComponent(id, on: true) }
        let full = first(); #expect(model.rows.first { $0.total != nil }?.total?.value == 16 && full - bare < .milliseconds(16), "\(bare) \(full)")
    }
    @Test func 设置页各区的次序_跳过来滚到那一组() async throws {
        let bench = try SearchApp(roots: ["工作"]), app = bench.app!
        let slots = app.registered.filter { $0.plugin == "search" }.flatMap(\.settings).map { section in
            switch section.slot { case .below: "\(section.component) 下方"; case .page(let order): "\(section.component) 页尾 \(order)"; default: "别处" }
        }
        #expect(slots == ["search.apps 下方", "search.files 下方", "search.files 页尾 20", "search.files 页尾 10"])
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let view = NSHostingView(rootView: FeaturePage(model: app.pluginCenter, shortcuts: app.shortcuts, id: "search").frame(width: 636, height: 250).shortcutControls(app.shortcuts))
        view.frame = CGRect(x: 0, y: 0, width: 636, height: 250)
        let window = UnseenWindow(view, size: view.frame.size); defer { window.contentView = nil }
        func scroll(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(scroll).first }
        view.layoutSubtreeIfNeeded()
        let clip = try #require(scroll(view)).contentView
        try await Task.sleep(for: .milliseconds(100)); #expect(clip.bounds.minY == 0)
        app.pluginCenter.landing = SettingsLanding(page: "search", anchor: "folders")
        #expect(await soon { view.layoutSubtreeIfNeeded(); return clip.bounds.minY > 60 }, "\(clip.bounds)")
        app.pluginCenter.landing = SettingsLanding(page: "search", anchor: "apps")
        #expect(await soon { view.layoutSubtreeIfNeeded(); return clip.bounds.minY < 40 }, "\(clip.bounds)")
        app.pluginCenter.landing = SettingsLanding(page: "search", anchor: "excludes")
        #expect(await soon { view.layoutSubtreeIfNeeded(); return clip.bounds.minY > 60 }, "\(clip.bounds)")
        #expect(app.runtime.liveInstance(of: "search.files") == nil && bench.folders.listed == 0)   // 只看设置不建实例，也不扫
    }
}

/// 真的面板：键盘、焦点与收起后的去处，只有真窗口才说得准。
/// 首个模式要对同一个来源问两次。替身答得都规矩，这里用真的两个来源核对。
extension 搜索模式 {
    @Test func 两个组件都关着_设置里这一组还在_来源关着的行写未开启_查得到() async throws {
        let bench = try SearchApp(), app = bench.app!
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        await app.pluginCenter.setComponent("search.apps", on: false); await app.pluginCenter.setComponent("search.files", on: false)
        let page = Offstage(FeaturePage(model: app.pluginCenter, shortcuts: app.shortcuts, id: "search").shortcutControls(app.shortcuts), width: 636, height: 1400)
        defer { page.window.contentView = nil }
        #expect(await soon { page.texts.contains("搜索模式") })
        #expect(page.texts.filter { $0 == "未开启" }.count == 3, "应用、文件、文件夹三行：\(page.texts)")
        #expect(app.searchModes.choice.listed == [.apps, .files])
        let sidebar = SidebarModel { app.pluginCenter.entries(shortcuts: app.shortcuts) {} }
        for query in ["搜索模式", "模式", "类别", "Tab", "search mode"] {
            sidebar.query = query
            #expect(sidebar.rows.contains { $0.title == "搜索模式" }, "\(query)")
        }
    }
    @Test func 来源关掉后不列它_正停在上面就换到首个_一个也用不了退到全部_开回来还在() async throws {
        let bench = try SearchApp(); try bench.bundle("设置助手")
        let panel = bench.panel(bench.app.searchModes), model = panel.model; defer { model.close() }
        let center = bench.app.pluginCenter; center.start(); defer { center.stop() }
        #expect(model.modes == [.apps, .files] && model.mode == .apps)
        await center.setComponent("search.apps", on: false); #expect(model.modes == [.files] && model.mode == .files && !model.showsModes && panel.field.placeholderAttributedString?.string == "搜索文件")
        await center.setComponent("search.files", on: false); #expect(model.modes == [.all] && model.mode == .all && !model.showsModes)
        #expect(await type("设置", in: panel) && model.rows.first?.id.source == CommandSource.id)
        #expect(bench.app.searchModes.choice.listed == [.apps, .files])   // 偏好留着
        await center.setComponent("search.apps", on: true); await center.setComponent("search.files", on: true); #expect(model.modes == [.apps, .files] && model.mode == .apps)
        #expect(await soon { !model.isLoading && model.titles("apps") == ["设置助手"] })
    }
    @Test func 首个是应用_固定的在前_全部应用在后_固定与取消都当场挪() async throws {
        let bench = try SearchApp(), apps = try ["甲", "乙", "丙"].map(bench.bundle), panel = bench.panel(bench.app.searchModes), model = panel.model
        func own() -> [String] { model.rows.map(\.id.item).filter { $0.hasPrefix(bench.root) } }
        #expect(await soon { !model.isLoading && own().count == 3 } && model.mode == .apps && model.blocks.allSatisfy { $0.heading == nil } && model.selection?.item == own()[0])
        func act(_ id: String) throws { model.toggleActions(); model.selectAction(id); panel.perform(try #require(model.pending)) }
        model.select(.init(source: "apps", item: apps[1])); try act("pin")
        #expect(await soon { model.rows.first?.id.item == apps[1] && model.blocks.first?.heading == "固定" && own().count == 3 }, "\(own())")
        #expect(model.selection?.item == apps[1] && model.selected?.unavailable == nil && model.blocks.compactMap(\.heading) == ["固定", "应用"])
        // 收起再打开：先画固定的，选中它；应用清单随后补上。
        model.close(); model.open(); #expect(model.selection?.item == apps[1] && model.blocks.first?.heading == "固定")
        #expect(await soon { own().count == 3 } && model.selection?.item == apps[1])
        try act("unpin"); #expect(await soon { model.blocks.allSatisfy { $0.heading == nil } } && own().count == 3 && model.selection?.item == apps[1] && model.selected?.unavailable == nil)
        model.close()
    }
    @Test func 首个是文件_固定的与打开过的合在一起_同一个只列一次() async throws {
        let bench = try SearchApp(roots: ["工作"]), first = try bench.file("工作/合同.txt"), second = try bench.file("工作/报价.txt")
        bench.app.launch(); #expect(await bench.scanned())
        let panel = bench.panel(.of(["files", "apps"])), model = panel.model; defer { model.close() }
        func act(_ id: String) throws { model.toggleActions(); model.selectAction(id); panel.perform(try #require(model.pending)) }
        for (name, path) in [("合同", first), ("报价", second)] {
            #expect(await type(name, in: panel) && model.selection?.item == path)
            panel.perform(try #require(model.pending)); #expect(await soon { bench.finder.opened.last == path }); model.open()
        }
        func titles() -> [String] { model.rows.filter { $0.id.source == "files" }.map(\.item.title) }
        #expect(await soon { titles() == ["报价.txt", "合同.txt"] } && model.mode == .files, "\(titles())")
        model.select(.init(source: "files", item: first)); try act("pin")
        // 行号从路径换成了固定项的号，仍选着它。
        #expect(await soon { titles() == ["合同.txt", "报价.txt"] && model.blocks.first?.heading == "固定" }, "\(titles())")
        #expect(model.selected?.item.title == "合同.txt" && model.selected?.unavailable == nil && model.blocks.compactMap(\.heading) == ["固定", "文件"])
        try act("unpin"); #expect(await soon { !model.blocks.contains { $0.heading == "固定" } } && bench.settings.pins.isEmpty, "\(titles())")
        #expect(await soon { titles() == ["报价.txt", "合同.txt"] } && model.selected?.item.title == "合同.txt" && model.selected?.unavailable == nil, "\(titles())")
    }
    @Test func 首个是文件_给固定的文件夹改名_它里面固定的接着打得开() async throws { try await renamePinned(.of(["files"])) }
    @Test func 首个是文件_没选过目录时给选目录卡_点了不用也还给_只有一张() async throws {
        let bench = try SearchApp(); bench.spotlight.turnOff()
        let panel = bench.panel(.of(["files"])), model = panel.model; defer { model.close() }
        #expect(await soon { model.strips.count == 1 && !model.phases.values.contains(.loading) }, "\(model.strips.map(\.id))")
        let strip = try #require(model.strips.first); #expect(strip.isCard && model.blocks.first?.isLead == true)
        let no = try #require(strip.moreButtons.last { $0.title == "不用" }); panel.run(no)
        #expect(await soon { bench.settings.hasDeclinedFolders && !model.phases.values.contains(.loading) && model.strips.count == 1 }, "\(model.strips.map(\.id))")
    }
}

@MainActor @Suite(.serialized, .ownsScreen) final class 搜索面板的真窗口 {
    @Test func 打开就能打字_回车打开选中的应用_收起后前台没换过() async throws {
        let bench = try SearchApp(), panel = bench.panel(), app = try bench.bundle("报价助手")
        panel.model.close(); panel.present(); defer { panel.dismiss() }
        #expect(await soon { panel.isKeyWindow } && panel.field.currentEditor() != nil && !isInFront)
        for (code, letter) in [(11, "b"), (17, "t"), (4, "h")] as [(UInt16, String)] { press(code, letter, in: panel) }   // 报价助手的首字母里没有它，先看没有结果
        #expect(await soon { panel.model.query == "bth" && !panel.model.isLoading })
        press(51, "\u{7F}", in: panel); press(51, "\u{7F}", in: panel); press(38, "j", in: panel); #expect(await soon { panel.model.selected?.item.id == app })
        press(125, "\u{F701}", in: panel); press(126, "\u{F700}", in: panel)
        press(36, "\r", in: panel)
        #expect(await soon { bench.launches.opened == [app] && !panel.isVisible })
        #expect(!isInFront)
    }
    @Test func Esc一层一层退_动作层先收() async throws {
        let bench = try SearchApp(), panel = bench.panel(); try bench.bundle("报价助手")
        panel.model.close(); panel.present(); defer { panel.dismiss() }
        #expect(await soon { panel.isKeyWindow }); panel.field.stringValue = "报价"; panel.model.type("报价")
        #expect(await soon { panel.model.selected?.id.source == "apps" })
        press(40, "k", .command, in: panel); #expect(panel.model.isActionsOpen)
        press(53, "\u{1B}", in: panel); #expect(!panel.model.isActionsOpen && panel.isVisible)
        press(53, "\u{1B}", in: panel); #expect(await soon { !panel.isVisible })
    }
    /// 只有一行的替身面板，真的上屏。
    private func panel(_ row: SearchResult) -> (SearchPanel, ManualSource) {
        let source = ManualSource("a"), panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil })
        panel.present(); panel.field.stringValue = "报价"; panel.model.type("报价"); source.update.last!(.finished([row]))
        return (panel, source)
    }
    @Test func 执行前已经失效_面板不收_行变灰_词还在() async throws {
        var ran = 0, row = item("1") { ran += 1 }; row.verify = { "文件不在原处了" }
        let (panel, _) = panel(row); defer { panel.dismiss() }
        #expect(await soon { panel.isKeyWindow }); press(36, "\r", in: panel)
        #expect(await soon { panel.model.selected?.unavailable == "文件不在原处了" } && panel.isVisible && panel.isKeyWindow && panel.field.stringValue == "报价" && panel.model.query == "报价" && ran == 0)
        press(17, "t", in: panel); #expect(await soon { panel.model.query == "报价t" })   // 接着打字，光标还在末尾
    }
    /// 次序与 `Prompt.show` 一样：先占用前台，窗口关掉再结束占用。
    @Test func 选文件夹的窗口取消后_键盘回到面板_选好后点别处就收起() async throws {
        let focus = FocusKeeper(), other = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false); other.isReleasedWhenClosed = false
        var row = item("1"), isChosen: Bool?, isDone = false
        row.actions = [.init(id: "copy", title: "复制到…", symbol: "doc", opensWindow: true, effect: .change { () throws(ActionError) in
            let hold = focus.hold(); NSApp.comeForward(); other.makeKeyAndOrderFront(nil)
            while isChosen == nil { try? await Task.sleep(for: .milliseconds(5)) }
            other.close(); hold.end()
            if isChosen == false { throw .cancelled }
            while !isDone { try? await Task.sleep(for: .milliseconds(5)) }
            return SearchOutcome(text: "已复制", keepsRow: true)
        }, progressTitle: "正在复制")]
        let (panel, source) = panel(row); defer { isDone = true; panel.dismiss(); other.close() }
        #expect(await soon { panel.isKeyWindow }); press(36, "\r", in: panel)
        #expect(await soon { other.isKeyWindow && isInFront } && panel.isVisible && !panel.isKeyWindow); isChosen = false
        #expect(await soon { panel.isKeyWindow && !panel.model.isWorking } && panel.isVisible); press(17, "t", in: panel); #expect(await soon { panel.model.query == "报价t" })
        isChosen = nil; source.update.last!(.finished([row])); press(36, "\r", in: panel)
        #expect(await soon { other.isKeyWindow } && panel.isVisible); isChosen = true
        #expect(await soon { panel.isKeyWindow } && panel.model.isWorking && panel.model.status == "正在复制")   // 还在复制，键盘已经回来
        other.makeKeyAndOrderFront(nil); #expect(await soon { !panel.isVisible && !panel.isOpen })
    }
}

/// 面板里的字来自这两个来源的几种样子：真的组件，替身的磁盘与系统搜索。文件名是测试造的，两种语言里一样。
extension 各语言出图 {
    @Test(.enabled(if: Gallery.current != nil, "用 shots.sh 出图时才跑")) func 搜索插件() async throws {
        let stage = 各主题出图()
        func shoot(_ name: String, _ panel: SearchPanel) async {
            await stage.check("搜索插件-\(name)") {
                panel.setFrame(CGRect(x: 0, y: 0, width: SearchLayout.width, height: SearchLayout.height(of: panel.model)), display: false)
                return panel
            }
        }
        /// 修改日期固定，图才比得出来。
        func file(_ bench: SearchApp, _ path: String, _ year: Int = 2025) throws {
            try FileManager.default.setAttributes([.modificationDate: DateComponents(calendar: .current, year: year, month: 12, day: 20, hour: 12).date!], ofItemAtPath: bench.file(path))
        }

        // 系统搜索关着，也没加过目录。
        let bare = try SearchApp(), first = bare.panel()
        bare.spotlight.turnOff(); first.model.close(); first.model.open()
        #expect(await soon { !first.model.strips.isEmpty })
        await shoot("选目录", first)
        #expect(await type("Q4", in: first) && first.model.strips.count == 1)
        first.model.choose(.files); #expect(await soon { !first.model.isLoading })
        await shoot("选目录-文件", first)
        #expect(await type("\(URL.homeDirectory.path)/", in: first) == true)
        first.model.close()

        // 浏览、动作、筛选。
        let bench = try SearchApp(roots: ["Contracts"]), panel = bench.panel(), model = panel.model
        for name in ["Q4 Report.pdf", "Budget.xlsx", "notes.txt"] { try file(bench, "家/Documents/\(name)") }
        try file(bench, "家/Documents/Contracts/Q4.md"); try file(bench, "家/Desktop/a.txt"); try file(bench, "Contracts/Q4 Report.pdf"); try file(bench, "Contracts/Archive/Q4.md"); try file(bench, "Contracts/node_modules/x/y.js"); try file(bench, "Contracts/package.json")
        try FileManager.default.createDirectory(atPath: bench.root + "/家/Documents/Empty", withIntermediateDirectories: true)
        try bench.bundle("Ledger"); try bench.bundle("Meter")
        bench.spotlight.turnOff(); bench.app.launch(); #expect(await bench.scanned())
        func goTo(_ path: String) async { model.clear(); #expect(await type(path, in: panel)) }
        await goTo("~/")
        await shoot("个人", panel)
        await goTo("~/Documents/")
        await shoot("文件夹", panel)
        for (name, file) in [("动作-文件", "Q4 Report.pdf"), ("动作-文件夹", "Contracts")] {
            model.select(try #require(model.rows.first { $0.item.title == file }?.id)); model.toggleActions()
            await shoot(name, panel)
            model.toggleActions()
        }
        await goTo("~/Documents/Empty/")
        await shoot("空文件夹", panel)
        await goTo("~/Documents/Nothing/")
        await shoot("不在了", panel)
        await goTo("~/Documents/zzz")
        await shoot("文件夹里没有", panel)
        await goTo("node_modules")
        await shoot("略过", panel)
        await goTo("zzzz kind:image ")
        await shoot("没有结果", panel)
        await goTo("Q4 kind:document dm:7d size:>1mb Contracts/")
        await shoot("条件", panel)
        model.clear(); #expect(await type("Q4", in: panel)); model.choose(.files); #expect(await soon { !model.isLoading })
        await shoot("文件", panel)
        #expect(model.toggleMenu("filter"))
        await shoot("筛选", panel)
        model.closeActions(); try FilesSettings.edit(bench.app.vault.preferences("search.files", version: 1)) { $0.roots[0].isPaused = true }
        _ = try await bench.app.center.start(Invocation(action: "search.files.sync", source: .settings)).value.get()
        model.clear(); #expect(await type("Q4", in: panel))
        await shoot("暂停", panel)
        model.clear(); model.choose(.folders); #expect(await type("", in: panel))
        await shoot("去处", panel)
        model.clear(); model.choose(.apps); #expect(await type("", in: panel))
        await shoot("应用", panel)
        bench.launches.live = [bench.root + "/应用/Ledger.app"]
        #expect(await type("led", in: panel)); model.toggleActions()
        await shoot("动作-应用", panel)
        model.toggleActions(); #expect(await type("zzzz", in: panel))
        await shoot("应用-没有", panel)
        model.close()
    }
}
