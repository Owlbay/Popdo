import Contracts
import Foundation

/// 文件操作的替身。改名、移动、复制、废纸篓与正式实现一样真的动手：凭文件戳认、不覆盖，所以只拿测试自己建的临时文件来用。
/// 「废纸篓」是本对象独有的临时目录，释放时删掉。交给别的应用的几样只记录。
@MainActor public final class FakeFileWork {
    public enum Event: Sendable, Hashable {
        case open(URL, with: URL), terminal(URL, with: URL?), info(URL), share(URL)
        case trash(URL), move(URL, to: URL), copy(URL, to: URL)
    }
    /// 做成了的，按先后。
    public private(set) var events: [Event] = []
    /// 能打开它的应用，双击会用的那个放在第一个。
    public var applications: (URL) -> [URL] = { _ in [] }
    /// 设了就每一样都失败，磁盘不动。
    public var error: ActionError?
    /// 设了就停在「分享菜单开着」；Task 取消或组件停用时收起并抛 `.cancelled`。
    public var menu: Gate?
    /// 设了就停在「正在移动、正在复制」；此时取消不留半份。放行之前停用，也按取消算。
    public var working: Gate?
    /// 移动按跨磁盘、原件没能移走来做：两份都在。
    public var keepsOriginal = false
    public let trashFolder = FileManager.default.temporaryDirectory.appending(path: "ToolkitTrash-\(UUID().uuidString)")
    public init() {}
    deinit { try? FileManager.default.removeItem(at: trashFolder) }

    /// 现在磁盘上是哪一个，与正式实现同一算法；看不到就是 nil。
    public static func stamp(_ file: URL) -> FileStamp? {
        var info = stat()
        return lstat(file.path, &info) == 0 ? FileStamp(url: file, device: UInt64(UInt32(bitPattern: info.st_dev)), inode: info.st_ino) : nil
    }

    public func service(for owner: Owner) -> any FileWork { Door(fake: self, owner: owner) }
    private func start(_ owner: Owner) throws(ActionError) {
        try owner.checkActive()
        if let error { throw error }
    }
    private func check(_ file: FileStamp) throws(ActionError) {
        guard let now = Self.stamp(file.url) else { throw .failed(.file, "文件不在原处了") }
        guard now == file else { throw .failed(.file, "「\(file.url.lastPathComponent)」已经不是原来那个了") }
    }
    private static func folder(of url: URL) -> String? {
        guard let real = realpath((url.path as NSString).deletingLastPathComponent, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
    /// 正式实现动手前就停下的两种去处。去处的文件夹不在时，动手那一步自会失败。
    private func check(_ file: FileStamp, to destination: URL, isMove: Bool) throws(ActionError) {
        guard let folder = Self.folder(of: destination) else { return }
        var here = folder
        while let now = Self.stamp(URL(filePath: here)) {
            if now.device == file.device, now.inode == file.inode { throw .failed(.file, "不能放进它自己里面") }
            if here == "/" { break }
            here = (here as NSString).deletingLastPathComponent
        }
        if isMove, Self.folder(of: file.url) == folder, file.url.lastPathComponent == destination.lastPathComponent { throw .failed(.file, "「\(destination.lastPathComponent)」已经在这里了") }
    }
    private func place(_ from: URL, _ to: URL) throws(ActionError) -> FileStamp {
        guard renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0, let new = Self.stamp(to) else {
            throw .failed(.file, errno == EEXIST ? "「\(to.deletingLastPathComponent().lastPathComponent)」里已有同名文件" : "没有做成")
        }
        return new
    }
    private func duplicate(_ from: URL, _ to: URL) throws(ActionError) -> FileStamp {
        let part = to.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: part) }
        do { try FileManager.default.copyItem(at: from, to: part) } catch { throw .failed(.file, "没有做成") }
        return try place(part, to)
    }
    private func trash(_ file: FileStamp, _ owner: Owner) throws(ActionError) -> FileStamp {
        try start(owner); try check(file)
        if Task.isCancelled { throw .cancelled }
        let folder = trashFolder.appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = try place(file.url, folder.appending(path: file.url.lastPathComponent))
        events.append(.trash(file.url))
        return new
    }
    private func move(_ file: FileStamp, _ destination: URL, _ owner: Owner) async throws(ActionError) -> FileMove {
        try start(owner)
        guard await working.stayOpen(for: owner) else { throw .cancelled }
        try check(file); try check(file, to: destination, isMove: true)
        let new = try keepsOriginal ? duplicate(file.url, destination) : place(file.url, destination)
        events.append(.move(file.url, to: destination))
        return FileMove(file: new, original: keepsOriginal ? file : nil)
    }
    private func copy(_ file: FileStamp, _ destination: URL, _ owner: Owner) async throws(ActionError) -> FileStamp {
        try start(owner)
        guard await working.stayOpen(for: owner) else { throw .cancelled }
        try check(file); try check(file, to: destination, isMove: false)
        let new = try duplicate(file.url, destination)
        events.append(.copy(file.url, to: destination))
        return new
    }
    private func share(_ file: URL, _ owner: Owner) async throws(ActionError) {
        try start(owner)
        guard await menu.stayOpen(for: owner) else { throw .cancelled }
        events.append(.share(file))
    }
    private func note(_ event: Event, _ owner: Owner) throws(ActionError) { try start(owner); events.append(event) }

    private final class Door: FileWork {
        let fake: FakeFileWork, owner: Owner
        init(fake: FakeFileWork, owner: Owner) { self.fake = fake; self.owner = owner }
        func applications(toOpen file: URL) -> [URL] { owner.isActive ? fake.applications(file) : [] }
        func open(_ file: URL, with application: URL) async throws(ActionError) { try fake.note(.open(file, with: application), owner) }
        func openTerminal(at folder: URL, with application: URL?) async throws(ActionError) { try fake.note(.terminal(folder, with: application), owner) }
        func showInfo(_ file: URL) async throws(ActionError) { try fake.note(.info(file), owner) }
        func share(_ file: URL) async throws(ActionError) { try await fake.share(file, owner) }
        func trash(_ file: FileStamp) async throws(ActionError) -> FileStamp { try fake.trash(file, owner) }
        func move(_ file: FileStamp, to destination: URL) async throws(ActionError) -> FileMove { try await fake.move(file, destination, owner) }
        func copy(_ file: FileStamp, to destination: URL) async throws(ActionError) -> FileStamp { try await fake.copy(file, destination, owner) }
    }
}
