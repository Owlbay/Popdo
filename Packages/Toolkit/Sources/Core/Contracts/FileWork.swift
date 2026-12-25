import Foundation

/// 磁盘上的一个文件：在哪里、是哪一个。同一位置换成了别的文件，设备号与文件号就对不上。
public struct FileStamp: Sendable, Hashable {
    public var url: URL
    public var device: UInt64, inode: UInt64
    public init(url: URL, device: UInt64, inode: UInt64) { self.url = url; self.device = device; self.inode = inode }
}
/// 移动的结果。原件没能移走时 `original` 非空，两份都在。
public struct FileMove: Sendable, Hashable {
    public var file: FileStamp
    public var original: FileStamp?
    public init(file: FileStamp, original: FileStamp? = nil) { self.file = file; self.original = original }
}

/// 能力 `.fileWork`：对磁盘上已有文件的操作。没有永久删除，任何一个都不覆盖已有文件；文件与戳对不上就不做。
/// `move` 与 `copy` 的 Task 被取消时抛 `.cancelled`，不留半份。
@MainActor public protocol FileWork: AnyObject {
    /// 能打开它的应用，双击会用的那个在第一个。
    func applications(toOpen file: URL) -> [URL]
    func open(_ file: URL, with application: URL) async throws(ActionError)
    /// - Parameter application: nil 用系统「终端」。
    func openTerminal(at folder: URL, with application: URL?) async throws(ActionError)
    /// 访达的「显示简介」。
    func showInfo(_ file: URL) async throws(ActionError)
    /// 系统分享菜单。用户选了或关掉菜单后才返回。
    func share(_ file: URL) async throws(ActionError)
    /// 返回它在废纸篓里的位置，撤销时凭它 `move` 回来。
    func trash(_ file: FileStamp) async throws(ActionError) -> FileStamp
    /// - Parameter destination: 移过去以后的完整位置，含名称；改名也用它。
    func move(_ file: FileStamp, to destination: URL) async throws(ActionError) -> FileMove
    /// - Parameter destination: 副本的完整位置，含名称。
    func copy(_ file: FileStamp, to destination: URL) async throws(ActionError) -> FileStamp
}
extension Capability where Service == any FileWork { public static var fileWork: Self { Self("host.fileWork") } }
