import AppKit
import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 收图片的功能，记下收到了什么。
@MainActor private final class Studio: Component {
    nonisolated static let manifest = ComponentManifest(id: "studio", title: "工作台", enabledByDefault: true, actions: [
        ActionDescriptor(id: "studio.pin", title: "钉住", symbol: "pin", accepts: [.image, .text], entries: [.resultPanel], placement: .init(.primary, 70), failureTitle: "没有钉住"),
        ActionDescriptor(id: "studio.edit", title: "标注图片", symbol: "pencil", accepts: [.image, .file], entries: [.resultPanel], placement: .init(.primary, 5), entryTitles: [.resultPanel: "编辑"]),
        ActionDescriptor(id: "studio.archive", title: "归档", accepts: [.file], entries: [.resultPanel]),   // 没说认不认图片
        ActionDescriptor(id: "studio.intake", title: "交入", accepts: [.image, .file], entries: [.intake]),   // 别的入口
    ])
    private(set) var got: [Content] = []
    var gate: Gate?, error: ActionError?
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        got.append(call.input)
        await gate?.wait()
        if let error { throw error }
        return .empty
    }
    func shutdown() async throws(ActionError) { gate?.open(); got.forEach { $0.release() }; got = [] }
}
/// 收影片的，平时关着。
@MainActor private final class Reel: Component {
    nonisolated static let manifest = ComponentManifest(id: "reel", title: "动图", enabledByDefault: false, actions: [
        ActionDescriptor(id: "reel.convert", title: "转成动图", symbol: "film", accepts: [.video, .file], entries: [.resultPanel]),
    ])
    private(set) var got: [Content] = []
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { got.append(call.input); return .empty }
    func shutdown() async throws(ActionError) {}
}
/// 读图片的替身，不碰磁盘。
@MainActor private final class Album: ImageFiles {
    var loaded: [FileRef] = [], error: ActionError?
    private var owner: Owner?
    func service(for owner: Owner) -> Album { self.owner = owner; return self }
    func pick() async throws(ActionError) -> ImageRef { throw .cancelled }
    func load(_ file: FileRef) async throws(ActionError) -> ImageRef {
        loaded.append(file)
        if let error { throw error }
        return try ImageRef(copying: TestImage.make(), scale: 1, owner: owner!)
    }
    func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef { throw .cancelled }
    func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef { throw .cancelled }
}
/// 只记问了几次。
@MainActor private final class Counting: ActionHandoff {
    let changes = ChangeSignal()
    var asked: [Content.Kind] = []
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] { asked.append(kind); return Studio.manifest.actions.filter { $0.accepts.contains(kind) && $0.entries.contains(entry) } }
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content { .empty }
}

/// 找到以后接着做（规格第 4 节）。
@MainActor @Suite struct 图片与影片接着做 {
    private let bench = FilesBench(with: Studio.self, Reel.self), album = Album()
    private let picture = FilesBench.home + "/门头照片.heic", movie = FilesBench.home + "/门头.mov"
    init() { bench.bench.capabilities.register(.imageFiles) { [album] in album.service(for: $0) } }
    private var studio: Studio? { bench.bench.instance(Studio.self) }
    private func row(_ path: String, kind: FileHit.Kind = .file, _ facts: FileFacts? = nil) async throws -> SearchResult {
        bench.spotlight.set { $0.names = [[file(path, kind: kind)]] }; bench.disk.put(path, .found(facts ?? FileFacts(kind: kind, device: 1, inode: 7)))
        return try #require(try await bench.search("\"\((path as NSString).lastPathComponent)\"").items.first { $0.id == path })
    }
    /// 读出来的图还有没有记在文件搜索名下。
    private var held: [String] { bench.bench.ledger.entries(of: "search.files").map(\.label).filter { $0.hasPrefix("图像") } }
    private func studioIsUp() async throws { _ = try await bench.bench.router.start(Invocation(action: "studio.edit", source: .resultPanel, input: .file(FileRef(URL(filePath: "/先建起来"), grant: .drop)))).value.get() }

    @Test func 图片列在预览后面_名称归各功能_后面另起一组() async throws {
        let actions = try await row(picture).actions
        #expect(actions.prefix(6).map(\.title) == ["打开", "预览", "编辑", "钉住", "打开方式", "在访达中显示"] && actions.prefix(4).suffix(2).map(\.symbol) == ["pencil", "pin"])
        #expect(actions.filter(\.startsGroup).map(\.title) == ["打开方式", "复制文件", "改名…"])
        #expect(actions.prefix(4).suffix(2).allSatisfy { $0.key == nil && !$0.staysOpen && !$0.opensWindow } && Set(actions.map(\.id)).count == actions.count)
        #expect(actions.first { $0.title == "钉住" }?.failureTitle == "没有钉住")
    }
    @Test func 影片只列收影片的_动图开了才有() async throws {
        #expect(try await row(movie).actions.prefix(3).map(\.title) == ["打开", "预览", "打开方式"])
        try bench.bench.runtime.enable(["reel"])
        let item = try await row(movie)
        #expect(item.actions.prefix(4).map(\.title) == ["打开", "预览", "转成动图", "打开方式"])
        try await bench.act("reel.convert", on: item)
        guard case .video(let given)? = bench.bench.instance(Reel.self)?.got.first else { Issue.record("没收到影片"); return }
        #expect(given.url.path == movie && given.grant == .searchResult && album.loaded.isEmpty)
        #expect(try await !row(picture).actions.contains { $0.id == "reel.convert" })
    }
    @Test func 功能关着时那一项不在() async throws {
        try await bench.bench.runtime.disable(["studio"])
        let actions = try await row(picture).actions
        #expect(actions.prefix(3).map(\.title) == ["打开", "预览", "打开方式"] && actions.filter(\.startsGroup).map(\.title) == ["复制文件", "改名…"])
    }
    @Test(arguments: [("门头.heic", FileHit.Kind.file, false, true), ("门头.heic", .file, true, false), ("门头.heic", .folder, false, false), ("门头.heic", .link, false, false), ("图库.photoslibrary", .folder, false, false),
                      ("门头.pdf", .file, false, false), ("说明", .file, false, false), ("片头.mp3", .file, false, false)])
    func 只列文件_不列文件夹_还在云端的_链接与别的种类(_ name: String, _ kind: FileHit.Kind, _ isRemote: Bool, _ isListed: Bool) async throws {
        try bench.bench.runtime.enable(["reel"])
        let files = try await bench.component().files, hit = FileHit(path: FilesBench.home + "/" + name, kind: kind, level: 0, inode: 7, device: 1, isRemote: isRemote)
        let ids = files.list(hit, at: files.site(roots: [])).map(\.id)
        #expect(ids.contains { $0.hasPrefix("studio.") || $0.hasPrefix("reel.") } == isListed, "\(name)")
    }
    @Test func 能收文件的交文件_带着原来的名称() async throws {
        try await bench.act("studio.edit", on: row(picture))
        guard case .file(let given)? = studio?.got.first else { Issue.record("没收到文件"); return }
        #expect(given.url.path == picture && given.grant == .searchResult && album.loaded.isEmpty && studio?.got.count == 1)
    }
    @Test func 只收图片的交图片数据_交完放掉自己那一份() async throws {
        try await bench.act("studio.pin", on: row(picture))
        guard case .image(let image)? = studio?.got.first else { Issue.record("没收到图片"); return }
        #expect(image.width == 200 && image.height == 100 && (try? image.cgImage()) != nil)
        #expect(album.loaded.map(\.url.path) == [picture] && album.loaded.first?.grant == .searchResult && held == [])
    }
    @Test func 图片读不出来_原因交给面板_对方没被叫到() async throws {
        album.error = .failed(.image, "打不开这张图片，文件可能已损坏")
        let item = try await row(picture)
        await #expect(throws: ActionError.failed(.image, "打不开这张图片，文件可能已损坏")) { try await bench.act("studio.pin", on: item) }
        #expect(album.loaded.count == 1 && studio == nil && held == [])
    }
    @Test func 对方没做成或中途取消_图片都放掉() async throws {
        try await studioIsUp()
        let item = try await row(picture), studio = try #require(studio)
        studio.error = .failed(.internalError, "没有钉住")
        await #expect(throws: ActionError.failed(.internalError, "没有钉住")) { try await bench.act("studio.pin", on: item) }
        #expect(held == [])
        let gate = Gate(); studio.error = nil; studio.gate = gate
        let going = Task { try await bench.act("studio.pin", on: item) }
        #expect(await eventually { gate.arrivals == 1 } && held.count == 1)
        going.cancel()
        await #expect(throws: ActionError.cancelled) { try await going.value }
        #expect(held == []); gate.open()
    }
    @Test func 换成了另一个文件_复核就停下_对方没被叫到() async throws {
        let item = try await row(picture)
        bench.disk.put(picture, .found(FileFacts(kind: .file, device: 1, inode: 8)))
        for id in ["studio.edit", "studio.pin"] { await #expect(throws: ActionError.failed(.file, FileRows.gone)) { try await bench.act(id, on: item) } }
        #expect(studio == nil && album.loaded.isEmpty)
    }
    @Test func 读不了图片时只收图片的不列_一批只问一次_没有图片就不问() {
        let handoff = Counting(), context = ComponentContext(owner: Owner(component: "search.files", epoch: 0, ledger: Ledger())) { $0 == Capability.handoff.id ? handoff as any ActionHandoff : nil }
        let files = FileActions(context, DiskLane()), site = files.site(roots: [])
        func list(_ name: String) -> [String] { files.list(FileHit(path: "/" + name, kind: .file, level: 0), at: site).map(\.id) }
        #expect(list("甲.pdf") == ["open", "preview", "reveal", "copyFile", "copyPath", "copyName"] && handoff.asked == [])
        for _ in 0..<3 { #expect(list("甲.png").prefix(4) == ["open", "preview", "studio.edit", "reveal"]); #expect(list("甲.mov").prefix(3) == ["open", "preview", "reveal"]) }
        #expect(handoff.asked == [.image, .video])
    }
}
