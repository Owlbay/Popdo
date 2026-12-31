import AppKit
import CapabilityAccess
@testable import CaptureEditor
@testable import CapturePin
import CommandRouting
import Contracts
import ImageIO
@testable import Popdo
import SearchCommon
import SearchFiles
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers

// MARK: 替身

/// 收到什么都记下来。几个套件同时在跑，所以每个 `Bench` 各有一份，经能力表交给组件。
@MainActor private final class Received { var calls: [Invocation] = [], isUp = 0; nonisolated init() {} }
private let received = Capability<Received>("test.received")
private protocol Taker: Component { var log: Received { get } }
extension Taker {
    func perform(_ call: Invocation) async throws(ActionError) -> Content { log.calls.append(call); return .empty }
    func shutdown() async throws(ActionError) {}
}
private final class Edits: Taker {
    nonisolated static let manifest = ComponentManifest(id: "test.edits", title: "编辑", enabledByDefault: true, actions: [
        ActionDescriptor(id: "edits.open", title: "编辑", symbol: "pencil", accepts: [.image, .file], entries: [.intake], placement: .init(.primary, 5))], optional: ["test.received"])
    let log: Received
    init(context: ComponentContext) throws(ActionError) { log = try context.service(received); log.isUp += 1 }
}
/// 只收解好的图，也收文字。
private final class Pins: Taker {
    nonisolated static let manifest = ComponentManifest(id: "test.pins", title: "钉住", enabledByDefault: true, actions: [
        ActionDescriptor(id: "pins.pin", title: "钉住", symbol: "pin", accepts: [.image, .text], entries: [.intake], placement: .init(.primary, 70))], optional: ["test.received"])
    let log: Received
    init(context: ComponentContext) throws(ActionError) { log = try context.service(received); log.isUp += 1 }
}
private final class Loops: Taker {
    nonisolated static let manifest = ComponentManifest(id: "test.loops", title: "动图", enabledByDefault: true, actions: [
        ActionDescriptor(id: "loops.convert", title: "转成动图", symbol: "play.square.stack", accepts: [.video, .file], entries: [.intake])], optional: ["test.received"])
    let log: Received
    init(context: ComponentContext) throws(ActionError) { log = try context.service(received); log.isUp += 1 }
}
/// 名字故意与查询词相同；另有一个会外发的，外部入口碰不到它。
private final class Words: Taker {
    nonisolated static let manifest = ComponentManifest(id: "test.words", title: "翻译", enabledByDefault: true, actions: [
        ActionDescriptor(id: "words.translate", title: "文字翻译", symbol: "translate", accepts: [.empty, .text], entries: [.search, .intake], entryTitles: [.intake: "作为原文翻译"]),
        ActionDescriptor(id: "words.send", title: "发出去", symbol: "paperplane", accepts: [.text, .image], entries: [.intake], effects: [.sendsNetwork])], optional: ["test.received"])
    let log: Received
    init(context: ComponentContext) throws(ActionError) { log = try context.service(received); log.isUp += 1 }
}
@MainActor private final class Finder: FileDesk {
    var choice: URL?, isHeld = false
    private(set) var log: [String] = [], types: [String] = []
    func pick(_ request: FilePick) async -> URL? {
        if case .file(let list) = request.kind { types = list }
        log.append("选")
        while isHeld, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
        return Task.isCancelled ? nil : choice
    }
    func place(_ suggestedName: String, type: UTType?) async -> URL? { nil }
    func open(_ file: URL) async throws { log.append("打开 \(file.lastPathComponent)") }
    func reveal(_ files: [URL]) { log.append("显示 \(files[0].lastPathComponent)") }
    func preview(_ file: URL, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void { log.append("预览 \(file.lastPathComponent)"); return onClose }
}

/// 一块具名剪贴板、一个临时文件夹、几样只记账的服务。绝不碰用户的剪贴板与文件。
@MainActor private final class Bench {
    let board = NSPasteboard(name: .init("intake.\(UUID().uuidString)")), folder = temporaryFolder(), ledger = Ledger(), desk = Finder(), log = Received()
    let host: StubRuntime, center: CommandRouter, model: IntakeModel
    var isDenied = false, isRecovering = false, enabled: [ComponentID] = [], finished = 0, failures: [ActionError] = []
    init(_ types: any Component.Type..., look: @escaping @Sendable (IntakeParcel) async -> Result<IntakeItem, IntakeFailure> = IntakeProbe.look) {
        let capabilities = CapabilityRegistry(), log = log
        capabilities.register(received) { _ in log }
        let host = StubRuntime(types, capabilities: capabilities, ledger: ledger)
        self.host = host
        center = CommandRouter(catalog: Catalog(host: HostComponent.manifest, plugins: [PluginManifest(id: "test", title: "测试", components: types.map { $0.manifest })]),
                               capabilities: capabilities, host: host, permissions: NoPermissions(), isTargetCurrent: { _ in false })
        let files = SystemFiles(desk: desk).service(for: ledger.host), images = SystemImageFiles(owner: ledger.host) { _ in nil }
        var bench: () -> Bench? = { nil }
        model = IntakeModel(center: center, owner: ledger.host, focus: FakeDesk().focus, access: .init(
            files: { files }, images: { images }, board: { [board] in board }, isDenied: { bench()?.isDenied ?? false }, isRecovering: { bench()?.isRecovering ?? false },
            enable: { bench()?.enabled.append($0); host.off.remove($0) }, look: look))
        bench = { [weak self] in self }
        model.onFinish = { [weak self] in self?.finished += 1; self?.model.close() }
        center.onFailure = { [weak self] in self?.failures.append($1) }
    }
    isolated deinit { board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }

    @discardableResult func file(_ name: String, _ data: Data = Data("内容".utf8)) throws -> URL {
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }
    /// 一张真的图片文件。`orientation` 大于 4 是躺着存的。
    @discardableResult func picture(_ name: String, _ width: Int = 1320, _ height: Int = 480, type: UTType = .png, orientation: Int = 1) throws -> URL {
        try file(name, Self.data(width, height, type: type, orientation: orientation))
    }
    static func data(_ width: Int, _ height: Int, type: UTType = .png, orientation: Int = 1) throws -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData(), out = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        try #require(CGImageDestinationFinalize(out))
        return data as Data
    }
    func put(_ urls: URL...) { board.clearContents(); board.writeObjects(urls.map { $0 as NSURL }) }
    func put(_ data: Data, _ type: NSPasteboard.PasteboardType = .png, text: String? = nil) {
        board.clearContents(); board.setData(data, forType: type)
        if let text { board.setString(text, forType: .string) }
    }
    func put(text: String) { board.clearContents(); board.setString(text, forType: .string) }
    func drop(_ urls: URL...) async throws -> IntakeItem? {
        board.clearContents(); board.writeObjects(urls.map { $0 as NSURL })
        model.take(try #require(IntakeDrop.accept(pasteboard: board)))
        return await settled()
    }
    func settled() async -> IntakeItem? {
        #expect(await eventually { if case .reading = model.stage { false } else { true } })
        return if case .item(let item) = model.stage { item } else { nil }
    }
    var titles: [String] { model.rows.map(\.title) }
    var failure: IntakeFailure? { if case .failed(let failure) = model.stage { failure } else { nil } }
    /// 按回车，等它做完。
    func enter() async { #expect(model.execute()); #expect(await eventually { !model.isRunning }) }
}

// MARK: 认

@MainActor @Suite(.serialized) struct 交入的内容怎么认 {
    @Test func 图片文件_名称尺寸与小图_躺着存的按摆正算() async throws {
        let bench = Bench(Edits.self)
        try bench.file("旁边的.txt")
        let item = try #require(try await bench.drop(bench.picture("登录报错.png")))
        #expect(item.kind == .image && item.name == "登录报错.png" && item.detail == "1320 × 480")
        let thumbnail = try #require(item.thumbnail)
        #expect(thumbnail.width >= 168 && thumbnail.height >= 96 && thumbnail.width < 400)   // 填得满格子，又不是整张
        #expect(try await bench.drop(bench.picture("照片.jpg", 400, 300, type: .jpeg, orientation: 6))?.detail == "300 × 400")
        #expect(try await bench.drop(bench.picture("小.png", 8, 6))?.detail == "8 × 6")
        #expect(bench.ledger.entries(of: .host).isEmpty && bench.log.isUp == 0)                // 没解整张，也没建任何组件
    }
    @Test func 视频_其他文件_文件夹() async throws {
        let bench = Bench()
        let video = try #require(try await bench.drop(bench.file("操作演示.mp4")))
        #expect(video.kind == .video && video.detail == nil && video.symbol == "play.rectangle")    // 系统没索引过，不写时长
        #expect(IntakeProbe.clock(18.6) == "00:18" && IntakeProbe.clock(754) == "12:34" && IntakeProbe.clock(3_723) == "1:02:03")
        let other = try #require(try await bench.drop(bench.file("报价单-定稿.pdf", Data(count: 1_200_000))))
        #expect(other.kind == .other && other.detail == "1.2 MB")
        let folder = bench.folder.appending(path: "合同"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 99).write(to: folder.appending(path: "里面的.txt"))
        let item = try #require(try await bench.drop(folder)); #expect(item.kind == .folder && item.name == "合同" && item.detail == nil && item.symbol == "folder")
    }
    /// 与服务菜单收的（`public.folder`）是同一批：应用、工程、照片图库看起来是一个文件，不算文件夹。
    @Test func 名称里带点的仍是文件夹_应用与工程不是() async throws {
        let bench = Bench()
        for (name, kind) in [("v1.2", IntakeItem.Kind.folder), ("报价.pdf 旧", .folder), ("空格 结尾 ", .folder), ("报价助手.app", .other), ("草稿.rtfd", .other)] {
            let url = bench.folder.appending(path: name); try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            #expect(try await bench.drop(url)?.kind == kind, "\(name)")
        }
    }
    @Test func 读不出头的图片与PSD_按其他文件() async throws {
        let bench = Bench(Edits.self)
        #expect(try await bench.drop(bench.file("坏的.png"))?.kind == .other)
        #expect(try await bench.drop(bench.file("矢量.svg", Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8)))?.kind == .other)
        #expect(try await bench.drop(bench.picture("海报.psd", type: UTType("com.adobe.photoshop-image")!))?.kind == .other && bench.titles == ["打开", "预览"])
        #expect(!IntakeProbe.imageTypes.contains { $0.identifier == "com.adobe.photoshop-image" } && IntakeProbe.imageTypes.contains(.png))
    }
    @Test func 多项_读不了_只有许诺() async throws {
        let bench = Bench(), one = try bench.picture("一.png"), two = try bench.picture("二.png")
        #expect(try await bench.drop(one, two) == nil && bench.failure == .many && bench.failure?.text == "一次只能放一个" && bench.model.rows.isEmpty)
        #expect(try await bench.drop(bench.folder.appending(path: "没有了.png")) == nil && bench.failure?.text == "读不了「没有了.png」")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: one.path)
        #expect(try await bench.drop(one) == nil && bench.failure == .unreadable("一.png"))
        bench.board.clearContents(); bench.board.setString("不是地址", forType: .fileURL)   // 连文件名都不知道
        bench.model.take(try #require(IntakeDrop.accept(pasteboard: bench.board)))
        #expect(bench.failure == .unreadable(nil) && bench.failure?.text == "读不了「文件」")
        bench.board.clearContents(); bench.board.setData(Data(), forType: .init(NSFilePromiseReceiver.readableDraggedTypes[0]))
        bench.model.take(try #require(IntakeDrop.accept(pasteboard: bench.board)))
        #expect(bench.failure == .promise && bench.failure?.text == "这里收不了，先存成文件" && bench.failure?.offersPick == false && !bench.model.execute())
    }
    @Test func 网页里的图没有文件() async throws {
        let bench = Bench(Edits.self)
        bench.put(try Bench.data(40, 20), text: "https://example.com/a.png")   // 拖来的图带着网址，认的是图
        bench.model.take(try #require(IntakeDrop.accept(pasteboard: bench.board)))
        let item = try #require(await bench.settled()); #expect(item.name == "图片" && item.detail == "40 × 20" && item.file == nil)
        await bench.enter()
        #expect(await eventually { !bench.log.calls.isEmpty })
        guard case .image(let image)? = bench.log.calls.first?.input else { Issue.record("没有交出图片"); return }
        #expect(image.width == 40 && bench.finished == 1)
        image.release(); #expect(bench.ledger.entries(of: .host).isEmpty)       // 面板自己那份已经放掉
    }
    /// 写成文字的路径、地址都只是文字，不去读它（CTL-08、A38）。
    @Test func 路径文字只是文字() throws {
        let bench = Bench(), url = try bench.picture("秘密.png")
        for text in [url.path, url.absoluteString, "capture.editor.open"] {
            bench.put(text: text)
            guard case .text(text)? = IntakeDrop.accept(pasteboard: bench.board) else { Issue.record("\(text)"); continue }
            #expect(IntakeDrop.paste(from: bench.board) == nil)
        }
        bench.put(text: "  \n"); #expect(IntakeDrop.accept(pasteboard: bench.board) == nil)
        bench.board.clearContents(); #expect(IntakeDrop.accept(pasteboard: bench.board) == nil)
    }
    @Test func 粘贴_文件附带文字也算文件_图片附带文字的算文字() throws {
        let bench = Bench(), url = try bench.picture("一.png")
        bench.board.clearContents()
        let item = NSPasteboardItem(); item.setString(url.absoluteString, forType: .fileURL); item.setString("一.png", forType: .string)
        bench.board.writeObjects([item])
        guard case .file(let file)? = IntakeDrop.paste(from: bench.board) else { Issue.record("没认出文件"); return }
        #expect(file.url.lastPathComponent == "一.png" && file.grant == .drop)
        bench.put(try Bench.data(4, 4), .png, text: "表格里的字"); #expect(IntakeDrop.paste(from: bench.board) == nil)
        bench.put(try Bench.data(4, 4), .tiff)
        guard case .image(_, "剪贴板图片")? = IntakeDrop.paste(from: bench.board) else { Issue.record("没认出图片"); return }
    }
    /// 有的应用给的是按编号写的地址。
    @Test func 按编号写的文件地址也有名字() throws {
        let bench = Bench(), url = try bench.picture("报 错.png")
        let reference = try #require((url as NSURL).fileReferenceURL())
        bench.board.clearContents(); bench.board.setString((reference as NSURL).absoluteString!, forType: .fileURL)
        guard case .file(let file)? = IntakeDrop.accept(pasteboard: bench.board) else { Issue.record("没认出文件"); return }
        #expect(file.url.lastPathComponent == "报 错.png")
    }
}

// MARK: 选与做

@MainActor @Suite(.serialized) struct 交入后能做什么 {
    @Test func 图片_列能用的_等用户选_能给文件就给文件() async throws {
        let bench = Bench(Pins.self, Edits.self, Words.self), url = try bench.picture("登录报错.png")
        _ = try await bench.drop(url)
        #expect(bench.titles == ["编辑", "钉住"] && bench.model.selected?.title == "编辑" && bench.model.gap == nil)   // 会外发的不列
        try await Task.sleep(for: .milliseconds(20)); #expect(bench.log.calls.isEmpty)                                // 不自己动手
        #expect(bench.model.execute() && bench.model.execute())                                                    // 连按两下只算一次
        #expect(await eventually { bench.finished == 1 && bench.log.calls.count == 1 })
        guard case .file(let file)? = bench.log.calls.first?.input else { Issue.record("没有交出文件"); return }
        #expect(file.url.lastPathComponent == "登录报错.png" && file.grant == .drop && bench.log.calls[0].source == .intake && bench.model.stage == nil && bench.ledger.entries(of: .host).isEmpty)

        _ = try await bench.drop(url); bench.model.move(1); await bench.enter()
        #expect(await eventually { bench.log.calls.count == 2 })
        guard case .image(let image)? = bench.log.calls.last?.input else { Issue.record("没有交出图片"); return }
        #expect(image.width == 1320 && image.height == 480)
    }
    @Test func 只有一个能用的也等用户选() async throws {
        let bench = Bench(Edits.self); _ = try await bench.drop(bench.picture("一.png"))
        try await Task.sleep(for: .milliseconds(20)); #expect(bench.titles == ["编辑"] && bench.log.isUp == 0 && bench.finished == 0)
    }
    @Test func 视频_其他文件的宿主行() async throws {
        let bench = Bench(Loops.self, Edits.self), video = try bench.file("操作演示.mp4")
        _ = try await bench.drop(video); #expect(bench.titles == ["转成动图", "在访达中显示"])
        bench.model.move(1); await bench.enter(); #expect(bench.desk.log == ["显示 操作演示.mp4"] && bench.finished == 1)
        _ = try await bench.drop(video); await bench.enter(); #expect(await eventually { !bench.log.calls.isEmpty })
        guard case .video(let file)? = bench.log.calls.first?.input else { Issue.record("没有交出视频"); return }
        #expect(file.url.lastPathComponent == "操作演示.mp4")
        // 收文件的动作并不都认得别的文件，只给打开与预览。
        let pdf = try bench.file("报价单.pdf")
        _ = try await bench.drop(pdf); #expect(bench.titles == ["打开", "预览"]); await bench.enter()
        _ = try await bench.drop(pdf); bench.model.move(1); await bench.enter()
        #expect(bench.desk.log == ["显示 操作演示.mp4", "打开 报价单.pdf", "预览 报价单.pdf"] && bench.finished == 4)
        // 列出来以后才被移走：原因写在面板里。
        _ = try await bench.drop(pdf); try FileManager.default.removeItem(at: pdf); await bench.enter()
        #expect(bench.model.problem == .init(text: "文件不在原处了", component: nil) && bench.finished == 4 && bench.model.isShowing)
    }
    @Test func 文件夹_多一项在这里搜索_标签由文件来源写_关着时没有这一项() async throws {
        let bench = Bench(FilesComponent.self), url = bench.folder.appending(path: "工作/合同"); try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var places: [SearchToken] = []; bench.model.onSearch = { places.append($0) }
        let item = try await bench.drop(url), changes = bench.center.changes.observe { bench.model.refresh() }; defer { changes.cancel() }
        #expect(item?.detail == "工作" && bench.titles == ["打开", "在这里搜索", "预览"] && bench.model.rows.map(\.symbol) == ["folder", "magnifyingglass", "eye"] && bench.model.selected?.title == "打开")
        bench.host.off = ["search.files"]; #expect(bench.titles == ["打开", "预览"] && bench.model.gap == nil)
        bench.host.off = []; bench.model.move(1); #expect(bench.model.selected?.title == "在这里搜索")
        #expect(bench.model.execute() && bench.model.stage == nil && bench.finished == 0)        // 回到搜索，不收起
        let place = try #require(places.first), typed = try #require(bench.center.liftSearch("files", url.path + "/", at: nil)?.tokens.first)
        #expect(places.count == 1 && place.isSamePlace(as: typed) && place.title == "合同" && place.trail?.last?.title == "工作" && bench.log.isUp == 0)
        // 选着它的时候来源关了：不落到别的上面。
        _ = try await bench.drop(url); bench.model.move(1); bench.host.off = ["search.files"]; #expect(bench.model.selected == nil && !bench.model.execute() && places.count == 1)
    }
    @Test func 文件夹名称里有特别的字_照样换得成标签_引号不成对的不给() throws {
        let bench = Bench(FilesComponent.self)
        for path in ["/", "/Volumes/备份", "/a b/ 空格 ", "/a/ext:pdf ", "/a/-草稿", "/a/“甲/乙”/丙", "/a/24\" 屏幕", "/a/~", "\(URL.homeDirectory.path)/Desktop"] {
            #expect(try FileToken(ExternalEntry.place(of: URL(filePath: path, directoryHint: .isDirectory), in: bench.center)) == .place(.init(root: nil, path: path)), "\(path)")
        }
        #expect(throws: ActionError.failed(.file, "路径里有不成对的引号，先改名")) { try ExternalEntry.place(of: URL(filePath: "/a/“报价"), in: bench.center) }
        #expect(throws: ActionError.notAccepted) { try ExternalEntry.place(of: URL(filePath: "/a"), in: Bench(Edits.self).center) }
    }
    @Test func 功能关着_去开启后列表自己变_恢复模式不劝开() async throws {
        let bench = Bench(Loops.self); bench.host.off = ["test.loops"]
        let video = try bench.file("操作演示.mp4"), changes = bench.center.changes.observe { bench.model.refresh() }; defer { changes.cancel() }
        _ = try await bench.drop(video)
        #expect(bench.model.rows.isEmpty && bench.model.gap == .init(text: "动图未开启", component: "test.loops") && bench.log.isUp == 0)
        await bench.enter()                                                           // 回车就是那个按钮
        #expect(bench.enabled == ["test.loops"] && bench.titles == ["转成动图", "在访达中显示"] && bench.model.selected?.title == "转成动图" && bench.model.gap == nil && bench.finished == 0)
        bench.host.off = ["test.loops"]; #expect(bench.model.gap != nil && bench.model.selected == nil)
        bench.isRecovering = true; bench.model.refresh(); #expect(bench.titles == ["打开", "预览"] && bench.model.gap == nil)
    }
    @Test func 哪个都接不住() async throws {
        let bench = Bench()
        _ = try await bench.drop(bench.picture("一.png")); #expect(bench.titles == ["打开", "预览"])
        bench.put(try Bench.data(4, 4)); bench.model.useClipboard(); _ = await bench.settled()
        #expect(bench.model.gap == .init(text: "没有能用的功能", component: nil) && !bench.model.execute())
    }
    /// 选中的动作没了，回车不能落到顶上来的另一个（HST-04）。
    @Test func 选中的功能中途关掉() async throws {
        let bench = Bench(Edits.self, Pins.self); _ = try await bench.drop(bench.picture("一.png"))
        bench.host.off = ["test.edits"]; bench.model.refresh()
        #expect(bench.titles == ["钉住"] && bench.model.selected == nil && !bench.model.execute())
        bench.model.move(1); #expect(bench.model.selected?.title == "钉住")
    }
    @Test func 打不开的图_原因写在面板里_不弹窗() async throws {
        let bench = Bench(Pins.self), url = try bench.picture("一.png")
        _ = try await bench.drop(url); try Data("坏了".utf8).write(to: url); await bench.enter()
        #expect(bench.model.problem?.text == "打不开这张图片，文件可能已损坏" && bench.failures.isEmpty && bench.finished == 0 && bench.log.calls.isEmpty)
        bench.model.clear(); #expect(bench.model.problem == nil && bench.model.stage == nil)
    }
    @Test func 取消与换一个_迟到的不算() async throws {
        let gate = Gate(), bench = Bench(Edits.self) { parcel in await gate.wait(parcel.name); return await IntakeProbe.look(parcel) }
        let slow = FileRef(try bench.picture("慢.png"), grant: .drop), quick = FileRef(try bench.picture("快.png"), grant: .drop)
        bench.model.take(.file(slow)); bench.model.take(.file(quick))
        gate.open("快.png"); #expect(await bench.settled()?.name == "快.png")
        gate.open("慢.png"); for _ in 0..<50 { await Task.yield() }
        #expect(await bench.settled()?.name == "快.png")
        bench.model.take(.file(slow)); bench.model.close(); for _ in 0..<50 { await Task.yield() }
        #expect(bench.model.stage == nil && bench.model.rows.isEmpty && bench.ledger.entries(of: .host).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: bench.folder.path).sorted() == ["快.png", "慢.png"].sorted())   // 没留临时文件
    }

    /// 拖来的在另一块板上，剪贴板从头到尾没有人写（A29）。
    @Test(arguments: ["多个文件", "认不出的图", "列出来以后坏掉的图", "读到一半取消", "列出来以后取消"]) func 没收成的_剪贴板的计数与内容都不变(_ way: String) async throws {
        let gate = Gate(), bench = Bench(Edits.self, Pins.self) { parcel in if way == "读到一半取消" { await gate.wait(parcel.name) }; return await IntakeProbe.look(parcel) }
        let drag = NSPasteboard(name: .init("intake.drag.\(UUID().uuidString)")); defer { drag.releaseGlobally() }
        func drop(_ urls: URL...) throws { drag.clearContents(); drag.writeObjects(urls.map { $0 as NSURL }); bench.model.take(try #require(IntakeDrop.accept(pasteboard: drag))) }
        bench.put(text: "旧内容")
        let count = bench.board.changeCount
        switch way {
        case "多个文件": try drop(bench.picture("一.png"), bench.picture("二.png")); #expect(bench.failure == .many)
        case "认不出的图": try drop(bench.file("坏的.png")); #expect(await bench.settled()?.kind == .other)
        case "列出来以后坏掉的图":
            let url = try bench.picture("一.png")
            try drop(url); _ = await bench.settled()
            try Data("坏了".utf8).write(to: url); bench.model.move(1); await bench.enter()   // 第二项「钉住」要先解图
            #expect(bench.model.problem?.text == "打不开这张图片，文件可能已损坏")
        case "读到一半取消":
            try drop(bench.picture("一.png")); for _ in 0..<50 { await Task.yield() }
            guard case .reading = bench.model.stage else { Issue.record("没停在读取"); return }
            bench.model.clear(); gate.open("一.png"); for _ in 0..<50 { await Task.yield() }
            #expect(bench.model.stage == nil)
        default: try drop(bench.picture("一.png")); #expect(await bench.settled() != nil); bench.model.close(); #expect(bench.model.stage == nil)
        }
        #expect(bench.log.calls.isEmpty && bench.board.changeCount == count && bench.board.string(forType: .string) == "旧内容" && bench.board.pasteboardItems?.first?.types == [.string])
    }

    // MARK: 键盘入口

    private func rows(_ bench: Bench, _ query: String) -> [SearchResult] {
        var items: [SearchResult] = []
        _ = IntakeSource(bench.model).search(SearchRequest(session: UUID(), text: query), target: nil) { items = $0.items }
        return items
    }
    @Test func 打开图片_选完进同一个样子_取消回到搜索() async throws {
        let bench = Bench(Edits.self); var asides: [Bool] = []
        bench.model.stepAside = { asides.append($0) }
        #expect(rows(bench, "").map(\.title) == ["打开图片…", "使用剪贴板图片"] && rows(bench, "剪贴板").map(\.title) == ["使用剪贴板图片"] && rows(bench, "没有这个").isEmpty)
        let open = try #require(rows(bench, "").first?.actions.first); #expect(open.staysOpen)
        try await open.perform(); #expect(asides == [true, false] && bench.model.stage == nil && !bench.model.keepsPanel)
        #expect(bench.desk.types.contains("public.png") && !bench.desk.types.contains("com.adobe.photoshop-image"))
        bench.desk.choice = try bench.picture("收据.png")
        try await open.perform(); #expect(await bench.settled()?.name == "收据.png" && bench.titles == ["编辑"])
        await bench.enter(); #expect(await eventually { !bench.log.calls.isEmpty })
        guard case .file(let file)? = bench.log.calls.first?.input else { Issue.record("没有交出文件"); return }
        #expect(file.grant == .openPanel)
        // 面板收起了，文件面板跟着收，选的也不算。
        bench.desk.isHeld = true
        let picking = Task { await bench.model.pick() }
        #expect(await eventually { bench.model.isPicking && bench.desk.log.count == 3 } && bench.model.keepsPanel)
        bench.model.close(); await picking.value; #expect(bench.model.stage == nil && !bench.model.isPicking)
    }
    @Test func 剪贴板图片_没有就说没有_不拿别的补() async throws {
        let bench = Bench(Edits.self)
        func use() async -> IntakeFailure? { bench.model.useClipboard(); _ = await bench.settled(); return bench.failure }
        bench.board.clearContents(); #expect(await use() == .noImage && bench.failure?.text == "剪贴板里没有图片")
        bench.put(text: "一段话"); #expect(await use() == .noImage)
        bench.put(try bench.file("报价单.pdf")); #expect(await use() == .noImage)
        bench.put(try bench.picture("一.png"), try bench.picture("二.png")); #expect(await use() == .many)
        bench.put(try bench.picture("一.png")); #expect(await use() == nil && bench.titles == ["编辑"])
        bench.put(try Bench.data(40, 20)); #expect(await use() == nil); #expect(await bench.settled()?.name == "剪贴板图片")
        bench.isDenied = true; #expect(await use() == .denied && bench.failure?.text == "系统不让读剪贴板")
        // 错误态回车就是「选图片…」。
        bench.desk.choice = try bench.picture("三.png")
        #expect(bench.model.execute()); #expect(await eventually { if case .item(let item) = bench.model.stage { item.name == "三.png" } else { false } })
    }
    @Test func 交入的文字_一字不差才列_改过就不是了() {
        let bench = Bench(Words.self, Pins.self)
        #expect(rows(bench, "incorrect password").isEmpty)                               // 手敲的
        bench.model.handed = "incorrect password"
        let items = rows(bench, "incorrect password")
        #expect(items.map(\.title) == ["钉住", "作为原文翻译"] || items.map(\.title) == ["作为原文翻译", "钉住"])
        #expect(items.allSatisfy { $0.level == 5 && $0.origin == "测试" })
        #expect(rows(bench, "incorrect passwor").isEmpty && rows(bench, "incorrect password").isEmpty)
    }

    // MARK: 给系统选词共用的那一件

    @Test func 外部入口_能用的_关着的_没有的() {
        let bench = Bench(Edits.self, Pins.self)
        func answer(_ kind: Content.Kind, _ entry: EntryID = .intake) -> String {
            switch ExternalEntry.answer(for: kind, from: entry, in: bench.center) { case .ready(let actions): actions.map(\.title).joined(separator: "、"); case .closed(let id): "关 \(id)"; case .none: "无" }
        }
        #expect(answer(.image) == "编辑、钉住" && answer(.text) == "钉住" && answer(.video) == "无" && answer(.text, .service) == "无")
        bench.host.off = ["test.edits", "test.pins"]; #expect(answer(.image) == "关 test.edits" && answer(.text) == "关 test.pins" && bench.log.isUp == 0)
    }
}
/// 按名字放行。
private final class Gate: @unchecked Sendable {
    private let lock = NSLock(); private var names: Set<String> = []
    func open(_ name: String) { lock.withLock { _ = names.insert(name) } }
    func wait(_ name: String) async { while !lock.withLock({ names.contains(name) }) { try? await Task.sleep(for: .milliseconds(1)); if Task.isCancelled { return } } }
}

// MARK: 在面板里

/// 面板造出来、打开，但不上屏。
@MainActor @Suite(.serialized) final class 面板里交入 {
    private let bench = Bench(Edits.self, Words.self), commands = ManualSource("命令"), panel: SearchPanel
    private var model: IntakeModel { bench.model }
    init() {
        panel = SearchPanel(center: bench.center, sources: [commands, IntakeSource(bench.model)], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), mouse: FakeMouse(), target: { nil }, ask: { _ in .cancel })
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field)
        commands.update.last?(.finished([]))
    }
    isolated deinit { panel.dismiss() }   // 见 `isReleasedOnMain`
    private func key(_ code: UInt16, repeats: Bool = false) {
        panel.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: repeats, keyCode: code)!)
    }
    private var editor: NSTextView? { panel.field.currentEditor() as? NSTextView }

    @Test func 拖入一张图_回车就做() async throws {
        let drag = FakeDrag(bench.board); bench.put(try bench.picture("登录报错.png"))
        #expect(panel.draggingEntered(drag) == .copy && panel.performDragOperation(drag)); panel.draggingEnded(drag)
        #expect(panel.firstResponder === panel && panel.frame.height == IntakeLayout.header)          // 读着的时候就占好头部
        _ = await bench.settled(); #expect(panel.frame.height == CGFloat(136))
        key(36, repeats: true); #expect(!model.isRunning)                                            // 按着不放的不算
        key(36); key(36)
        #expect(await eventually { !bench.log.calls.isEmpty })
        #expect(bench.log.calls.count == 1)
    }
    @Test func Esc回到搜索_查的词还在_面板不收() async throws {
        let editor = try #require(editor); editor.insertText("报价", replacementRange: NSRange(location: NSNotFound, length: 0))
        bench.put(try bench.picture("一.png")); editor.paste(nil)
        _ = await bench.settled(); #expect(model.isShowing && panel.field.stringValue == "报价" && self.editor == nil)
        key(125); key(126); key(53)
        #expect(!model.isShowing && panel.isOpen && panel.model.query == "报价" && self.editor?.selectedRange == NSRange(location: 2, length: 0))
        #expect(bench.ledger.entries(of: .host).isEmpty)
    }
    /// 交入时会一直退到退不动：退出文件夹是单独的一步，不能跟着被退掉。
    @Test func 浏览中粘贴图片再Esc_还在那个文件夹里() async throws {
        let place = SearchToken(id: "1", source: "命令", title: "合同", symbol: "folder", value: "at:/合同", trail: [])
        panel.model.rewrite("报价", [place]); bench.put(try bench.picture("一.png")); try #require(editor).paste(nil)
        _ = await bench.settled(); #expect(model.isShowing && panel.model.place == place)
        key(53); #expect(!model.isShowing && panel.isOpen && panel.model.place == place && panel.field.stringValue == "报价")
        #expect(panel.control(panel.field, textView: try #require(editor), doCommandBy: #selector(NSResponder.cancelOperation(_:))) && panel.isOpen && panel.model.place == nil && panel.model.query == "")
    }
    /// 不上屏：拿键盘那一步换掉了。
    private func filesPanel(_ bench: Bench) -> SearchPanel {
        let panel = SearchPanel(center: bench.center, sources: [ManualSource("命令"), IntakeSource(bench.model)], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), mouse: FakeMouse(), target: { nil }, ask: { _ in .cancel })
        panel.regain = {}; panel.layoutIfNeeded()
        return panel
    }
    @Test func 拖入文件夹_选在这里搜索_面板停在里面_Esc回到原来的词() async throws {
        let bench = Bench(FilesComponent.self), panel = filesPanel(bench), drag = FakeDrag(bench.board), folder = bench.folder.appending(path: "合同"); defer { panel.dismiss() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        panel.begin(); panel.makeFirstResponder(panel.field)
        let editor = try #require(panel.field.currentEditor() as? NSTextView); editor.insertText("报价", replacementRange: NSRange(location: NSNotFound, length: 0))
        bench.put(folder); #expect(panel.performDragOperation(drag)); panel.draggingEnded(drag); _ = await bench.settled()
        #expect(panel.frame.height == CGFloat(76 + 44 * 3 + 16))
        for code in [125, 36] as [UInt16] { panel.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!) }
        #expect(!bench.model.isShowing && panel.isOpen && panel.model.place?.title == "合同" && panel.model.query == "" && panel.field.stringValue == "" && panel.field.currentEditor() != nil)
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))) && panel.isOpen && panel.model.place == nil && panel.model.query == "报价")
    }
    /// 服务菜单来的：面板可能关着，开着，正看着交入的内容，或正在选图。
    @Test(arguments: ["关着", "开着", "看着内容", "正在选图", "开着动作层"]) func 带着文件夹打开(_ way: String) async throws {
        let bench = Bench(FilesComponent.self, Edits.self), panel = filesPanel(bench); defer { panel.dismiss() }
        let place = try ExternalEntry.place(of: URL(filePath: "/没有这个/合同"), in: bench.center)
        var isGiven = 0; panel.regain = { isGiven += 1 }
        if way != "关着" { panel.begin(); panel.model.type("报价") }
        switch way {
        case "看着内容": bench.put(try bench.picture("一.png")); panel.paste(nil); _ = await bench.settled(); #expect(bench.model.isShowing)
        case "正在选图": bench.desk.isHeld = true; Task { await bench.model.pick() }; #expect(await eventually { !bench.desk.log.isEmpty && bench.model.isPicking })
        case "开着动作层": panel.model.rewrite("", [try ExternalEntry.place(of: URL(filePath: "/别处"), in: bench.center)]); panel.model.toggleActions()
        default: break
        }
        panel.present(in: place)
        #expect(panel.isOpen && isGiven == 1 && panel.model.place == place && panel.model.query == "" && !bench.model.isShowing && !panel.model.isActionsOpen && panel.field.currentEditor() != nil)
        #expect(await eventually { !bench.model.isPicking } && isGiven == 1 && panel.model.place == place)
        #expect(panel.model.leave() && panel.model.place == nil && panel.model.query == (way == "关着" ? "" : "报价") && panel.isOpen)
        panel.present(in: place); panel.present(); #expect(panel.isOpen && panel.model.place == place)   // 没上屏时再按热键是叫回来，位置还在
    }
    /// 「用 Popdo 处理…」来的，同样可能赶上这几种。
    @Test(arguments: ["关着", "开着", "看着内容", "正在选图"]) func 带着文件打开(_ way: String) async throws {
        let bench = Bench(FilesComponent.self, Edits.self), panel = filesPanel(bench); defer { panel.dismiss() }
        let file = try #require(ExternalEntry.token(for: URL(filePath: "/没有这个/登录报错.png"), in: bench.center))
        var isGiven = 0; panel.regain = { isGiven += 1 }
        if way != "关着" { panel.begin(); panel.model.type("报价") }
        switch way {
        case "看着内容": bench.put(try bench.picture("一.png")); panel.paste(nil); _ = await bench.settled(); #expect(bench.model.isShowing)
        case "正在选图": bench.desk.isHeld = true; Task { await bench.model.pick() }; #expect(await eventually { !bench.desk.log.isEmpty && bench.model.isPicking })
        default: break
        }
        panel.present(on: file)
        #expect(panel.isOpen && isGiven == 1 && panel.model.tokens == [file] && panel.model.query == "" && !bench.model.isShowing && panel.field.currentEditor() != nil)
        // 读不到：留着这一行写原因，没有动作可展开。
        #expect(await eventually { !panel.model.isLoading && !bench.model.isPicking } && panel.model.rows.map(\.item.title) == ["登录报错.png"] && panel.model.selected?.unavailable != nil && !panel.model.isActionsOpen && isGiven == 1)
        let editor = try #require(panel.field.currentEditor() as? NSTextView)
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(way == "关着" ? !panel.isOpen : panel.isOpen && panel.model.query == "报价" && panel.model.tokens.isEmpty)
    }
    /// 文件来源关着时的退路：拖入用的那一层自己认，不靠搜索。
    @Test(arguments: ["关着", "开着", "看着内容", "正在选图"]) func 文件来源关着_照拖入的样子看它_仍能编辑(_ way: String) async throws {
        let bench = Bench(FilesComponent.self, Edits.self), panel = filesPanel(bench); defer { panel.dismiss() }
        bench.host.off = ["search.files"]
        let url = try bench.picture("登录报错.png"); #expect(ExternalEntry.token(for: url, in: bench.center) == nil)
        if way != "关着" { panel.begin(); panel.model.type("报价") }
        switch way {
        case "看着内容": bench.put(try bench.picture("一.png")); panel.paste(nil); _ = await bench.settled(); #expect(bench.model.isShowing)
        case "正在选图": bench.desk.isHeld = true; Task { await bench.model.pick() }; #expect(await eventually { !bench.desk.log.isEmpty && bench.model.isPicking })
        default: break
        }
        panel.present(taking: FileRef(url, grant: .service))
        #expect(panel.isOpen && bench.model.isShowing && panel.field.currentEditor() == nil)
        #expect(await bench.settled()?.name == "登录报错.png" && bench.titles == ["编辑"] && !bench.model.isPicking && panel.model.tokens.isEmpty)
        panel.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 36)!)
        #expect(await eventually { !bench.log.calls.isEmpty })
        guard case .file(let file)? = bench.log.calls.first?.input else { Issue.record("没有交出文件"); return }
        #expect(file.url == url && file.grant == .service)
    }
    /// 没下载的文件造不出来，只换掉取属性这一步。没读出尺寸，可见没有看过图片头；拖入的不归这条管，照旧。
    @Test func 服务交来的还没下载_不看内容_只给打开与预览() async throws {
        let bench = Bench(Edits.self) { await IntakeProbe.look($0) { path in ServiceFile.facts(path).map { var info = $0; info.st_flags |= UInt32(SF_DATALESS); return info } } }
        let url = try bench.picture("登录报错.png")
        bench.model.take(.file(FileRef(url, grant: .service)))
        let item = try #require(await bench.settled())
        #expect(item.kind == .other && item.thumbnail == nil && item.detail?.contains("×") == false && bench.titles == ["打开", "预览"])
        bench.model.take(.file(FileRef(url, grant: .drop)))
        #expect(await bench.settled()?.kind == .image && bench.titles == ["编辑"])
    }
    @Test func 粘贴文字照常进输入框_末尾多出一行() throws {
        let editor = try #require(editor)
        bench.put(text: "incorrect password"); editor.paste(nil)
        #expect(panel.field.stringValue == "incorrect password" && !model.isShowing)
        commands.update.last?(.finished([item("1", level: 3)]))
        #expect(panel.model.rows.map(\.item.title) == ["标题1", "作为原文翻译"] && panel.model.selected?.item.title == "标题1")
        editor.insertText("s", replacementRange: NSRange(location: NSNotFound, length: 0)); #expect(!panel.model.rows.contains { $0.item.title == "作为原文翻译" })
        editor.deleteBackward(nil); #expect(!panel.model.rows.contains { $0.item.title == "作为原文翻译" })
        // 粘在别的字中间，也不是「交来的那段」。
        editor.setSelectedRange(NSRange(location: 0, length: 0)); editor.paste(nil)
        #expect(panel.field.stringValue == "incorrect passwordincorrect password" && !panel.model.rows.contains { $0.item.title == "作为原文翻译" })
    }
    /// 照真的按键那条路：先由主菜单的「粘贴」判断能不能用，再送过来。只有图片时它曾经是灰的，⌘V 没有反应。
    private func pressPaste(to target: AnyObject) throws -> Bool {
        let menu = try #require(MainMenu.make().items.compactMap(\.submenu).first { $0.title == "编辑" }), item = try #require(menu.items.first { $0.title == "粘贴" })
        menu.items.filter { $0 !== item }.forEach(menu.removeItem)
        item.target = target; menu.update()
        _ = menu.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9)!)
        return item.isEnabled
    }
    @Test func 经主菜单粘贴_只有图片也交得进来() async throws {
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            bench.put(try Bench.data(40, 20, type: type == .png ? .png : .tiff), type)
            #expect(try pressPaste(to: #require(editor)) && model.isShowing)
            #expect(await bench.settled()?.name == "剪贴板图片")
            model.clear()
        }
        bench.put(try bench.picture("一.png")); #expect(try pressPaste(to: #require(editor)) && model.isShowing)
        // 看着内容时送到面板自己。
        bench.put(try Bench.data(8, 6)); #expect(try pressPaste(to: panel)); #expect(await bench.settled()?.detail == "8 × 6")
        model.clear()
        bench.put(text: "一段话"); #expect(try pressPaste(to: #require(editor)) && panel.field.stringValue == "一段话")
        bench.board.clearContents(); #expect(try !pressPaste(to: #require(editor)) && panel.field.stringValue == "一段话")
    }
    /// 不替用户选垫底的行，但他按 ↓ 或 ↑ 就是自己选了，不用等别的查完。
    @Test func 别的还在查_上下键选得中垫底的行_回车就做() async throws {
        for step in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:))] {
            let editor = try #require(editor), old = bench.log.calls.count
            bench.put(text: "incorrect password"); editor.selectAll(nil); editor.paste(nil)
            #expect(panel.model.isLoading && panel.model.rows.map(\.item.title) == ["作为原文翻译"] && panel.model.pending == nil)
            #expect(panel.control(panel.field, textView: editor, doCommandBy: step) && panel.model.selected?.item.title == "作为原文翻译")
            commands.update.last?(SearchBatch(items: [item("1", level: 3)], isFinal: false))                  // 晚到的排在前面，不抢
            #expect(panel.model.rows.count == 2 && panel.model.selected?.item.title == "作为原文翻译")
            #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            #expect(await eventually { bench.log.calls.count == old + 1 })
            guard case .text("incorrect password")? = bench.log.calls.last?.input else { Issue.record("交出的不是那段字"); return }
            panel.begin(); panel.makeFirstResponder(panel.field)
        }
    }
    @Test func 看着内容时粘贴图片附带文字的_当文字回到搜索() async throws {
        bench.put(try bench.picture("一.png")); editor?.paste(nil); _ = await bench.settled()
        bench.put(try Bench.data(4, 4), text: " \n"); panel.paste(nil); #expect(model.isShowing)
        bench.put(try Bench.data(4, 4), text: "表格里的字"); panel.paste(nil)
        #expect(!model.isShowing && panel.field.stringValue == "表格里的字" && panel.model.query == "表格里的字")
    }
    @Test func 拖入文字只当查询词_不执行() async throws {
        let drag = FakeDrag(bench.board)
        for text in ["words.translate", bench.folder.path] {
            bench.put(text: text); #expect(panel.draggingEntered(drag) == .copy && panel.performDragOperation(drag)); panel.draggingEnded(drag)
            #expect(panel.field.stringValue == text && panel.model.query == text && !model.isShowing && editor != nil)
        }
        try await Task.sleep(for: .milliseconds(20)); #expect(bench.log.calls.isEmpty && bench.log.isUp == 0)
        // 选了才做，交出去的就是那段字。
        panel.run(try #require(panel.model.rows.last { $0.item.title == "作为原文翻译" }?.item.actions.first))
        #expect(await eventually { !bench.log.calls.isEmpty })
        guard case .text(bench.folder.path)? = bench.log.calls.first?.input else { Issue.record("交出的不是那段字"); return }
    }
    /// 输入框自己不能接走拖来的文件，否则会变成一段路径文字。
    @Test func 输入框不收拖入() throws { #expect(try #require(editor).acceptableDragTypes.isEmpty && panel.responds(to: #selector(NSDraggingDestination.performDragOperation(_:)))) }
    @Test func 看着内容时搜索的按键不起作用_收起后什么都不留() async throws {
        bench.put(try bench.picture("一.png")); editor?.paste(nil); _ = await bench.settled()
        let k = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40)!
        _ = panel.performKeyEquivalent(with: k); #expect(!panel.model.isActionsOpen)
        bench.put(text: "换成一段话"); panel.paste(nil)                                              // 看着图时粘贴文字：回到搜索
        #expect(!model.isShowing && panel.field.stringValue == "换成一段话")
        panel.dismiss(); #expect(model.stage == nil && model.handed == nil && bench.ledger.entries(of: .host).isEmpty)
    }
    /// 去了别的应用，面板没有键盘，Esc 送不到。
    @Test func 看着内容时再按一次热键就收起() async throws {
        bench.put(try bench.picture("一.png")); editor?.paste(nil); _ = await bench.settled()
        panel.resignKey(); #expect(panel.isOpen)
        panel.present(); #expect(!panel.isOpen && model.stage == nil)
    }
    /// 底下的搜索只是藏起来，没有移出：旁白不能还走得到它。
    @Test(arguments: ["看着内容", "拖在上面"]) func 盖住时旁白不念底下的搜索(_ way: String) async throws {
        commands.update.last?(.finished([item("1")]))
        func below() -> [String] {
            panel.layoutIfNeeded()
            let elements = Offstage(panel).elements
            return ["搜索结果", "标题1"].filter { name in elements.contains { $0.label == name } } + (elements.contains { $0.role == "AXTextField" } ? ["输入框"] : [])
        }
        #expect(below() == ["搜索结果", "标题1", "输入框"])
        if way == "看着内容" { bench.put(try bench.picture("一.png")); panel.paste(nil); _ = await bench.settled() } else { model.isHovering = true }
        #expect(below().isEmpty && Offstage(panel).texts.contains(way == "看着内容" ? "能做的事" : "松手放入"))
        if way == "看着内容" { model.clear() } else { model.isHovering = false }
        #expect(below() == ["搜索结果", "标题1", "输入框"])
    }
    @Test func 各状态的高度() async throws {
        bench.put(try bench.picture("一.png"), try bench.picture("二.png")); editor?.paste(nil)
        #expect(bench.failure == .many && panel.frame.height == 76)
        bench.host.off = ["test.edits"]; bench.put(try bench.picture("一.png")); panel.paste(nil); _ = await bench.settled()
        #expect(model.gap?.text == "编辑未开启" && panel.frame.height == 76 + 56)
        key(36); #expect(await eventually { !model.isRunning } && bench.enabled == ["test.edits"] && panel.frame.height == 76 + 44 + 16)
    }
}

// MARK: 接进应用

@MainActor @Suite(.serialized) final class 交入接进应用 {
    private let folder = temporaryFolder(), permissions = NoPermissions(), desk = FakeDesk()
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// A29、A05：只开编辑。到回车之前一步不少，回车会真的开编辑窗口，那一步在要屏幕的套件里。
    @Test func 只开编辑_拖入旧图第一项就是编辑_不要权限_不建识字() async throws {
        let app = Composition(shell: RecordingShell(), defaults: UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)!, dataFolder: folder, permissions: permissions, focus: desk.focus)
        app.dialogs.present = { _, _ in .cancel }
        for component in app.center.catalog.components where !component.isShared && component.id != "capture.editor" { try? await app.runtime.disable([component.id]) }
        try app.runtime.enable(["capture.editor"])
        let intake = try #require(app.makeSearchSources().lazy.compactMap { $0 as? IntakeSource }.first)
        let url = folder.appending(path: "旧图.png"); try Bench.data(64, 48).write(to: url)
        intake.model.take(.file(FileRef(url, grant: .drop)))
        #expect(await eventually { !intake.model.rows.isEmpty } && intake.model.rows.map(\.title) == ["编辑"] && intake.model.selected?.id == "capture.editor.open")
        #expect(app.center.availability(of: "capture.editor.open", kind: .file, from: .intake) == nil)
        #expect(permissions.asked == 0 && app.center.catalog.components.allSatisfy { app.runtime.liveInstance(of: $0.id) == nil || $0.id == .host })
        #expect(app.ledger.entries(of: .host).isEmpty)
    }
    @Test func 正式清单里各种内容能做的() async throws {
        let app = Composition(shell: RecordingShell(), defaults: UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)!, dataFolder: folder, permissions: permissions, focus: desk.focus)
        app.dialogs.present = { _, _ in .cancel }
        let intake = try #require(app.makeSearchSources().lazy.compactMap { $0 as? IntakeSource }.first).model
        let url = folder.appending(path: "图.png"), movie = folder.appending(path: "操作演示.mp4")
        try Bench.data(64, 48).write(to: url); try Data("x".utf8).write(to: movie)
        intake.take(.file(FileRef(url, grant: .drop)))
        #expect(await eventually { !intake.rows.isEmpty } && intake.rows.map(\.title) == ["编辑", "OCR", "钉住"])
        intake.take(.file(FileRef(movie, grant: .drop)))
        #expect(await eventually { intake.gap != nil } && intake.gap == .init(text: "动图未开启", component: "record.gif"))
        intake.close()
    }
}

/// 系统搜索关着：什么都没收，也不答。
private final class NoSpotlight: Spotlight {
    func isIndexed(_ folder: String) -> Bool { false }
    func find(_ search: SpotlightSearch) -> AsyncThrowingStream<[SpotlightFile], any Error> { AsyncThrowingStream { $0.finish() } }
}
/// 从服务菜单的方法一路走到面板里的结果。面板不上屏，只读自己的临时目录。
@MainActor @Suite(.serialized) final class 访达交来的文件夹 {
    private let folder = temporaryFolder(), handed = NSPasteboard(name: .init("intake.\(UUID().uuidString)"))
    isolated deinit { handed.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }

    @Test func 没添加过_系统搜索也关着_进去当场列出_写了字连下级一起找() async throws {
        let place = folder.appending(path: "工作/合同"), registrations: [Registration] = [.hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .searchFiles,
                                                                                       Registration(services: { $0.capabilities.register(.spotlight) { _ in NoSpotlight() } })]
        try FileManager.default.createDirectory(at: place.appending(path: "2026/一季度"), withIntermediateDirectories: true)
        for name in ["说明.txt", "2026/一季度/报价单.txt"] { try Data("x".utf8).write(to: place.appending(path: name)) }
        let shell = RecordingShell(), permissions = NoPermissions()
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"), permissions: permissions, focus: FakeDesk().focus,
                              registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        let panel = SearchPanel(center: app.center, sources: app.makeSearchSources(), images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), mouse: FakeMouse(), target: { nil }, ask: { _ in .cancel }), model = panel.model
        panel.regain = {}; panel.layoutIfNeeded(); defer { panel.dismiss() }
        let service = SelectedTextService(center: app.center, search: { place, _ in panel.present(in: place) }) { Issue.record("\($0) \($1)") }
        handed.clearContents(); handed.writeObjects([place as NSURL])
        var error: NSString = ""; service.searchFolder(handed, userData: nil, error: &error)
        #expect(await eventually { !model.isLoading } && model.place?.title == "合同" && model.rows.map(\.item.title) == ["2026", "说明.txt"], "\(model.rows.map(\.item.title))")
        model.type("报价"); #expect(await eventually { !model.isLoading } && model.rows.map(\.item.title) == ["报价单.txt"], "\(model.rows.map(\.item.title))")
        #expect(permissions.asked == 0 && FilesSettings.load(app.vault.preferences("search.files", version: 1)).roots.isEmpty)   // 只是进去看，不替他添加
    }
}

// MARK: 访达交来的文件

/// 四个动作的编号与收什么照正式的，只记账，不开窗。
private final class Receivers: Taker {
    nonisolated static let manifest = ComponentManifest(id: "test.receivers", title: "图片工具", enabledByDefault: true, actions: [
        ActionDescriptor(id: "capture.editor.open", title: "编辑", symbol: "pencil", accepts: [.image, .file], entries: [.service]),
        ActionDescriptor(id: "ocr.text.recognize", title: "识字", symbol: "text.viewfinder", accepts: [.image, .file], entries: [.service]),
        ActionDescriptor(id: "capture.pin.pin", title: "钉住", symbol: "pin", accepts: [.image, .text], entries: [.service]),
        ActionDescriptor(id: "record.gif.convert", title: "转成动图", symbol: "play.square.stack", accepts: [.video, .file], entries: [.service])], optional: ["test.received"])
    let log: Received
    init(context: ComponentContext) throws(ActionError) { log = try context.service(received); log.isUp += 1 }
}
/// 真的读文件，读之前可以拦住，读了几次记下来。
@MainActor private final class Reader: ImageFiles {
    private let real: SystemImageFiles
    private(set) var loads: [String] = [], finished = 0
    var isHeld = false
    init(_ owner: Owner) { real = SystemImageFiles(owner: owner) { _ in nil } }
    func pick() async throws(ActionError) -> ImageRef { throw .cancelled }
    func load(_ file: FileRef) async throws(ActionError) -> ImageRef {
        loads.append(file.url.lastPathComponent)
        while isHeld { try? await Task.sleep(for: .milliseconds(1)) }
        defer { finished += 1 }
        return try await real.load(file)
    }
    func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef { throw .cancelled }
    func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef { throw .cancelled }
}
/// 看文件的次数，看之前也可以拦住。
private final class Glances: Sendable {
    private let state = Mutex((names: [String](), isHeld: false))
    var names: [String] { state.withLock { $0.names } }
    var isHeld: Bool { get { state.withLock { $0.isHeld } } set { state.withLock { $0.isHeld = newValue } } }
    func look(_ url: URL, _ type: UTType) async -> ActionError? {
        state.withLock { $0.names.append(url.lastPathComponent) }
        while isHeld { try? await Task.sleep(for: .milliseconds(1)) }
        return await ServiceFile.look(url, type)
    }
}
/// 具名的私有粘贴板，地址等人来取才给，因此看得出取没取过。
@MainActor private final class LateAddress: NSObject {
    let board = NSPasteboard(name: .init("intake.\(UUID().uuidString)"))
    private let url: URL
    private(set) var reads = 0
    init(_ url: URL) { self.url = url; super.init(); board.declareTypes([.fileURL], owner: self) }
    @objc func pasteboard(_ sender: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) { reads += 1; sender.setString(url.absoluteString, forType: type) }
}
/// 菜单项的方法名、它固定做的动作、能用的样本。
private struct Direct: Sendable, CustomTestStringConvertible {
    let message: String, action: ActionID, sample: String, call: @MainActor @Sendable (SelectedTextService, NSPasteboard) -> Void
    var testDescription: String { message }
    static let edit = Direct(message: "editImage", action: "capture.editor.open", sample: "登录报错.png") { var error: NSString = ""; $0.editImage($1, userData: "host.quit", error: &error) }
    static let read = Direct(message: "readImageText", action: "ocr.text.recognize", sample: "登录报错.png") { var error: NSString = ""; $0.readImageText($1, userData: "host.quit", error: &error) }
    static let pin = Direct(message: "pinImage", action: "capture.pin.pin", sample: "登录报错.png") { var error: NSString = ""; $0.pinImage($1, userData: "host.quit", error: &error) }
    static let convert = Direct(message: "convertVideo", action: "record.gif.convert", sample: "操作演示.mp4") { var error: NSString = ""; $0.convertVideo($1, userData: "host.quit", error: &error) }
    static let all = [edit, read, pin, convert]
}

/// 直达的四项（右键菜单规格第 4 节）：从服务菜单的方法一路走到动作收到什么。不开窗，只用具名粘贴板与临时目录。
@MainActor @Suite(.serialized) final class 访达交来的文件 {
    private let bench = Bench(Receivers.self), glances = Glances(), reader: Reader
    private var isQuitting = false, told: [String] = []
    private lazy var service = SelectedTextService(center: bench.center, files: .init(look: { [glances] in await glances.look($0, $1) }, images: { [reader] in reader }, isQuitting: { [unowned self] in isQuitting })) { [center = bench.center] in center.onFailure($0, $1) }
    private var calls: [Invocation] { bench.log.calls }

    init() {
        reader = Reader(bench.ledger.host)
        bench.center.onFailure = { [unowned self] in told.append(FailureNotice.text(for: $1, in: bench.center.catalog)) }
    }

    private func sample(_ entry: Direct) throws -> URL { entry.message == "convertVideo" ? try bench.file(entry.sample) : try bench.picture(entry.sample, 64, 48) }
    private func hand(_ entry: Direct, _ urls: URL...) { bench.board.clearContents(); bench.board.writeObjects(urls.map { $0 as NSURL }); entry.call(service, bench.board) }
    /// 等在途的都落定，再多等一会儿：晚到的也算数。
    private func settle() async { for _ in 0..<30 { try? await Task.sleep(for: .milliseconds(1)) } }

    @Test(arguments: Direct.all) private func 交给菜单项写明的动作_能收文件的交文件_钉住先读出来(_ entry: Direct) async throws {
        hand(entry, try sample(entry))
        bench.board.clearContents()   // 方法一返回，粘贴板就不作数了
        #expect(await eventually { !calls.isEmpty })
        let call = try #require(calls.first)
        #expect(calls.count == 1 && call.action == entry.action && call.source == .service && call.target == nil && told.isEmpty && glances.names == [entry.sample])
        switch (entry.message, call.input) {
        case ("editImage", .file(let file)), ("readImageText", .file(let file)), ("convertVideo", .video(let file)):
            #expect(file.grant == .service && file.url.lastPathComponent == entry.sample && reader.loads.isEmpty)
        case ("pinImage", .image(let image)):
            #expect(image.width == 64 && image.height == 48 && reader.loads == [entry.sample])
            await settle(); image.release()   // 接收方自己那份放掉以后，一份都不剩
        default: Issue.record("交出去的不对：\(call.input.kind)")
        }
        #expect(bench.ledger.entries(of: .host).isEmpty)
    }

    @Test(arguments: Direct.all) private func 选了不止一个_不做_关着时也先说这个(_ entry: Direct) async throws {
        let one = try sample(entry), other = try bench.file("合同.pdf")
        hand(entry, one, other); bench.host.off = ["test.receivers"]; hand(entry, one, other)
        await settle()
        #expect(told == ["一次只能处理一个", "一次只能处理一个"] && glances.names.isEmpty && reader.loads.isEmpty && calls.isEmpty)
    }

    @Test(arguments: Direct.all) private func 功能关着_提示去开启_文件一眼也不看(_ entry: Direct) async throws {
        bench.host.off = ["test.receivers"]
        let late = LateAddress(try sample(entry)); defer { late.board.releaseGlobally() }
        var errors: [(ActionID, ActionError)] = []; bench.center.onFailure = { errors.append(($0, $1)) }
        entry.call(service, late.board)
        await settle()
        #expect(errors.map(\.0) == [entry.action] && errors.first?.1 == .disabled("test.receivers"))
        #expect(late.reads == 0 && glances.names.isEmpty && reader.loads.isEmpty && calls.isEmpty && bench.log.isUp == 0)
        // 同一块板，开着就取得到：上面的 0 不是因为它给不出来。
        bench.host.off = []; entry.call(service, late.board); #expect(await eventually { !calls.isEmpty } && late.reads == 1)
    }

    @Test(arguments: Direct.all, ["不见了", "没有权限", "不是这一类"]) private func 读不了的_说出文件名_不做(_ entry: Direct, _ way: String) async throws {
        var url = try sample(entry)
        switch way {
        case "不见了": try FileManager.default.removeItem(at: url)
        case "没有权限": try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        default: url = try bench.file("合同.pdf")
        }
        hand(entry, url)
        #expect(await eventually { !told.isEmpty })
        await settle()
        #expect(told == ["读不了「\(url.lastPathComponent)」"] && reader.loads.isEmpty && calls.isEmpty)
    }
    @Test(arguments: [Direct.edit, .read, .pin]) private func 图片格式读不了的_不交出去(_ entry: Direct) async throws {
        for url in [try bench.file("坏的.png"), try bench.file("矢量.svg", Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8))] {
            told = []; hand(entry, url)
            #expect(await eventually { !told.isEmpty }); await settle()
            #expect(told == ["读不了「\(url.lastPathComponent)」"] && reader.loads.isEmpty && calls.isEmpty)
        }
        // 拖入时按其他文件给的 PSD，系统解得开，这里照收。
        hand(entry, try bench.picture("海报.psd", 8, 6, type: UTType("com.adobe.photoshop-image")!)); #expect(await eventually { calls.count == 1 })
    }
    /// 按编号写的地址，文件还在就换得成路径，不在就连名字也没有。
    @Test func 按编号写的地址() async throws {
        let url = try bench.picture("报 错.png", 8, 6), address = try #require((url as NSURL).fileReferenceURL() as NSURL?).absoluteString!
        func hand() { bench.board.clearContents(); bench.board.setString(address, forType: .fileURL); Direct.edit.call(service, bench.board) }
        hand(); #expect(await eventually { !calls.isEmpty })
        guard case .file(let file)? = calls.first?.input else { Issue.record("没有交出文件"); return }
        #expect(file.url.lastPathComponent == "报 错.png" && !file.url.path.contains("/.file/"))
        try FileManager.default.removeItem(at: url); hand()
        #expect(told == ["读不了「文件」"] && calls.count == 1)
    }

    /// 没下载的文件造不出来，只换掉取属性这一步。连读都读不了的文件也先说没下载，可见没有再往下看。
    @Test func 还没下载的_不做_不往下看() async throws {
        let url = try bench.picture("登录报错.png", 8, 6)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        let remote: @Sendable (String) -> stat? = { var info = stat(); guard stat($0, &info) == 0 else { return nil }; info.st_flags |= UInt32(SF_DATALESS); return info }
        let service = SelectedTextService(center: bench.center, files: .init(look: { await ServiceFile.look($0, $1, facts: remote) }, images: { [reader] in reader })) { [center = bench.center] in center.onFailure($0, $1) }
        for entry in Direct.all { bench.board.clearContents(); bench.board.writeObjects([url as NSURL]); entry.call(service, bench.board) }
        #expect(await eventually { told.count == 4 }); await settle()
        #expect(told == Array(repeating: "「登录报错.png」还没下载", count: 4) && reader.loads.isEmpty && calls.isEmpty)
    }

    @Test func 看文件或读图期间功能关掉_按关掉说_图片放掉() async throws {
        let url = try bench.picture("登录报错.png", 64, 48)
        glances.isHeld = true; hand(.pin, url)
        #expect(await eventually { glances.names.count == 1 })
        bench.host.off = ["test.receivers"]; glances.isHeld = false
        #expect(await eventually { !told.isEmpty }); await settle()
        #expect(told == ["「图片工具」未开启"] && reader.loads.isEmpty)   // 已经关了就不再读

        for isBroken in [false, true] {
            told = []; bench.host.off = []; reader.isHeld = true
            let before = reader.finished; hand(.pin, url)
            #expect(await eventually { reader.loads.count == before + 1 })
            bench.host.off = ["test.receivers"]
            if isBroken { try Data("坏了".utf8).write(to: url) }
            reader.isHeld = false
            #expect(await eventually { !told.isEmpty }); await settle()
            #expect(told == ["「图片工具」未开启"] && reader.finished == before + 1, "\(told)")
        }
        #expect(calls.isEmpty && bench.log.isUp == 0 && bench.ledger.entries(of: .host).isEmpty)
    }
    @Test func 读图时才坏掉的_照读不了说() async throws {
        let url = try bench.picture("登录报错.png", 64, 48)
        reader.isHeld = true; hand(.pin, url); #expect(await eventually { reader.loads.count == 1 })
        try Data("坏了".utf8).write(to: url); reader.isHeld = false
        #expect(await eventually { !told.isEmpty }); await settle()
        #expect(told == ["读不了「登录报错.png」"] && calls.isEmpty && bench.ledger.entries(of: .host).isEmpty)
    }
    @Test func 读图期间再点一次_两次各做各的() async throws {
        let one = try bench.picture("一.png", 10, 10), two = try bench.picture("二.png", 20, 10)
        reader.isHeld = true; hand(.pin, one); hand(.pin, two); hand(.edit, one)
        #expect(await eventually { calls.count == 1 && reader.loads.count == 2 })   // 编辑不必等钉住的读完
        reader.isHeld = false
        #expect(await eventually { calls.count == 3 }); await settle()
        let widths = calls.compactMap { if case .image(let image) = $0.input { image.width } else { nil } }
        #expect(widths.sorted() == [10, 20] && calls.first?.action == "capture.editor.open" && told.isEmpty)
    }
    @Test func 应用退出时没做完的_不交也不提示() async throws {
        let url = try bench.picture("登录报错.png", 64, 48)
        reader.isHeld = true; hand(.pin, url); #expect(await eventually { reader.loads.count == 1 })
        glances.isHeld = true; hand(.pin, url); #expect(await eventually { glances.names.count == 2 })
        isQuitting = true; bench.host.off = ["test.receivers"]; reader.isHeld = false; glances.isHeld = false
        #expect(await eventually { reader.finished == 1 }); await settle()
        #expect(calls.isEmpty && told.isEmpty && reader.loads.count == 1 && bench.log.isUp == 0 && bench.ledger.entries(of: .host).isEmpty)
    }
    /// 只认系统交来的文件地址，文字里写的一律不算（CTL-08）。
    @Test func 粘贴板里的文字不参与() async throws {
        let url = try bench.picture("秘密.png", 8, 6)
        for text in [url.path, url.absoluteString, "capture.pin.pin"] {
            bench.put(text: text)
            for entry in Direct.all { entry.call(service, bench.board) }
        }
        bench.board.clearContents(); Direct.edit.call(service, bench.board)
        await settle(); #expect(told.isEmpty && glances.names.isEmpty && calls.isEmpty)
        // 地址与文字一起来的，只看地址。
        let item = NSPasteboardItem(); item.setString(url.absoluteString, forType: .fileURL); item.setString("/etc/hosts", forType: .string)
        bench.board.clearContents(); bench.board.writeObjects([item]); Direct.edit.call(service, bench.board)
        #expect(await eventually { calls.count == 1 })
        guard case .file(let file)? = calls.first?.input else { Issue.record("没有交出文件"); return }
        #expect(file.url.lastPathComponent == "秘密.png")
    }

    /// 从「用 Popdo 处理…」的方法一路走到面板：真的文件来源读真的文件，默认的两个模式，停在「应用」。
    @Test(arguments: ["登录报错.png", "说明.txt", "助手.app"]) func 处理_面板只有这一行_动作列表展开着(_ name: String) async throws {
        let url = bench.folder.appending(path: name)
        switch name {
        case "登录报错.png": try bench.picture(name, 64, 48)
        case "助手.app": try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        default: try bench.file(name)
        }
        try bench.file("旁边的.txt")
        let registrations: [Registration] = [.hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .searchFiles, Registration(services: { $0.capabilities.register(.spotlight) { _ in NoSpotlight() } })], permissions = NoPermissions()
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: bench.folder.appending(path: "defaults").path)), dataFolder: bench.folder.appending(path: "Data"), permissions: permissions, focus: FakeDesk().focus,
                              registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        let panel = SearchPanel(center: app.center, sources: app.makeSearchSources(), modes: SearchModes(preferences: ProviderBench.Store()), images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }), model = panel.model
        panel.regain = {}; panel.say = { _ in }; panel.layoutIfNeeded(); defer { panel.dismiss() }
        let service = SelectedTextService(center: app.center, open: { file, token in if let token { panel.present(on: token) } else { Issue.record("没有标签：\(file.url)") } }) { Issue.record("\($0) \($1)") }
        bench.board.clearContents(); bench.board.writeObjects([url as NSURL])
        var error: NSString = ""; service.handleFile(bench.board, userData: nil, error: &error)
        #expect(await eventually { model.isActionsOpen } && model.rows.map(\.item.title) == [name] && model.rows.first?.total == nil && model.allActions.contains { $0.key == KeyCombo(8, [.option, .command]) }, "\(model.allActions.map(\.title))")
        #expect(panel.firstResponder === panel.layerField.currentEditor() && model.summary == name && permissions.asked == 0)
        #expect(panel.control(panel.layerField, textView: try #require(panel.layerField.currentEditor() as? NSTextView), doCommandBy: #selector(NSResponder.cancelOperation(_:))) && !panel.isOpen)
        #expect(FilesSettings.load(app.vault.preferences("search.files", version: 1)).roots.isEmpty)   // 不替他添加
    }

    /// 正式登记交给系统的那个处理者，配正式的贴图与动图。全程拉着幕布，贴图不上屏幕；提示只记不弹。
    @Test func 正式登记_钉住一张_动图默认关着_退出时读到一半的不交() async throws {
        let shell = RecordingShell(), registrations: [Registration] = [.hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .hostServices, .translatePanel, .pin, .recordCommon, .recordGIF]
        var service: SelectedTextService?, asked: [(text: String, buttons: [String])] = []
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: bench.folder.appending(path: "defaults").path)), dataFolder: bench.folder.appending(path: "Data"), permissions: NoPermissions(), focus: FakeDesk().focus,
                              registrar: DeskKeys(), secrets: DeskSecrets(), pasteboard: Composition.deskBoard, transport: NoNetwork(), downloads: NoDownloads(), serviceMenu: { service = $0 as? SelectedTextService }, openWeb: { _ in false }, registrations: registrations, plugins: Composition.plugins(from: Composition.pluginHeaders, registrations))
        app.dialogs.present = { alert, _ in asked.append((alert.informativeText, alert.buttons.map(\.title))); return .cancel }
        let lift = app.curtain.draw(); defer { lift() }
        app.launch(); let handler = try #require(service)
        func hand(_ entry: Direct, _ url: URL) { bench.board.clearContents(); bench.board.writeObjects([url as NSURL]); entry.call(handler, bench.board) }

        hand(.pin, try bench.picture("登录报错.png", 64, 48))
        func pins() -> [PinComponent.Pin] { (app.runtime.liveInstance(of: "capture.pin") as? PinComponent)?.pins ?? [] }
        #expect(await eventually { pins().count == 1 })
        guard case .image(let image)? = pins().first?.content else { Issue.record("没有钉成图片"); return }
        #expect(image.width == 64 && pins().first?.panel.isVisible == false && asked.isEmpty)
        #expect(await eventually { app.ledger.entries(of: .host).isEmpty })   // 宿主自己那份已经放掉
        let component = try #require(app.runtime.liveInstance(of: "capture.pin") as? PinComponent); component.pins.forEach(component.close)   // 开着的贴图退出时会问要不要留

        let late = LateAddress(try bench.file("操作演示.mp4")); defer { late.board.releaseGlobally() }
        Direct.convert.call(handler, late.board)
        #expect(await eventually { !asked.isEmpty } && asked.map(\.text) == ["「动图」未开启"] && asked.first?.buttons == ["去开启", "取消"] && late.reads == 0)

        let reader = Reader(app.ledger.host); app.capabilities.register(.imageFiles) { _ in reader }
        reader.isHeld = true; hand(.pin, try bench.picture("二.png", 20, 10)); #expect(await eventually { reader.loads.count == 1 })
        #expect(await app.prepareToQuit() == nil)
        reader.isHeld = false; #expect(await eventually { reader.finished == 1 }); await settle()
        #expect(asked.count == 1 && app.runtime.liveInstance(of: "capture.pin") == nil && app.ledger.entries(of: .host).isEmpty)
    }
}

// MARK: 上屏

/// 真的面板、真的键盘与编辑窗口。剪贴板仍是具名的那块，拖动仍是替身，不碰鼠标。
@MainActor @Suite(.serialized, .ownsScreen) final class 交入上屏 {
    private let folder = temporaryFolder(), board = NSPasteboard(name: .init("intake.\(UUID().uuidString)")), permissions = NoPermissions(), desk = FakeDesk(), finder = Finder()
    private let app: Composition, model: IntakeModel, panel: SearchPanel
    init() {
        app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: folder.appending(path: "Data"), permissions: permissions, focus: desk.focus,
                          registrations: [.editor], plugins: Composition.plugins(from: Composition.pluginHeaders, [.editor]))
        let files = SystemFiles(desk: finder).service(for: app.ledger.host), images = SystemImageFiles(owner: app.ledger.host) { _ in nil }, board = board
        model = IntakeModel(center: app.center, owner: app.ledger.host, focus: desk.focus, access: .init(files: { files }, images: { images }, board: { board }, isDenied: { false }, enable: { _ in }))
        panel = SearchPanel(center: app.center, sources: [CommandSource(center: app.center, shortcut: { _ in nil }), IntakeSource(model)], mouse: FakeMouse(), target: { nil }, ask: { _ in .cancel })
        NSApp.mainMenu = MainMenu.make()
    }
    isolated deinit { board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
    private func picture() throws -> URL { let url = folder.appending(path: "旧图.png"); try Bench.data(640, 480).write(to: url); return url }
    private var hasItem: Bool { if case .item = model.stage { !model.rows.isEmpty } else { false } }

    @Test func 拖入旧图_回车进编辑_两步() async throws {
        panel.present(); defer { panel.dismiss() }
        let drag = FakeDrag(board); board.clearContents(); board.writeObjects([try picture() as NSURL])
        #expect(panel.draggingEntered(drag) == .copy && panel.performDragOperation(drag)); panel.draggingEnded(drag)
        #expect(await eventually { hasItem && panel.isKeyWindow })
        press(36, "\r", in: panel)
        #expect(await eventually { !panel.isVisible && (app.runtime.liveInstance(of: "capture.editor") as? EditorComponent)?.editors.first?.window.isKeyWindow == true })
        for editor in (app.runtime.liveInstance(of: "capture.editor") as? EditorComponent)?.editors ?? [] { editor.close(); await editor.finishWork() }
        #expect(permissions.asked == 0)
    }
    @Test func CmdV交入_Esc回到输入框还能接着打() async throws {
        panel.present(); defer { panel.dismiss() }
        #expect(await eventually { panel.isKeyWindow && panel.field.currentEditor() != nil })
        board.clearContents(); board.writeObjects([try picture() as NSURL])
        press(9, "v", .command, in: panel); #expect(await eventually { hasItem })
        press(53, "\u{1B}", in: panel); #expect(!model.isShowing && panel.isVisible)
        board.clearContents(); board.setData(try Bench.data(40, 20), forType: .png)          // 截图后最常见：只有图片
        press(9, "v", .command, in: panel); #expect(await eventually { hasItem })
        press(53, "\u{1B}", in: panel); #expect(!model.isShowing && panel.isVisible)
        press(0, "a", in: panel); #expect(panel.field.stringValue == "a")
        board.clearContents(); board.setString("bc", forType: .string); press(9, "v", .command, in: panel); #expect(panel.field.stringValue == "abc")
    }
    /// 指针不动，把一个小窗口放到它下面。
    @Test func 认得出指针压着自己的窗口() async throws {
        let pointer = NSEvent.mouseLocation, window = NSPanel(contentRect: CGRect(x: pointer.x - 30, y: pointer.y - 30, width: 60, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.level = .screenSaver; window.backgroundColor = .gray
        window.orderFrontRegardless(); defer { window.close() }
        #expect(await eventually { SystemMouse().isOverOwnWindow })
        window.orderOut(nil); #expect(await eventually { !SystemMouse().isOverOwnWindow })
    }
    @Test func 选图时面板让开_选完回来握着键盘() async throws {
        panel.present(); defer { panel.dismiss() }
        finder.choice = try picture(); finder.isHeld = true
        let picking = Task { await model.pick() }
        #expect(await eventually { !panel.isVisible } && panel.isOpen)
        finder.isHeld = false; await picking.value
        #expect(await eventually { hasItem && panel.isKeyWindow } && panel.firstResponder === panel)
    }
}
