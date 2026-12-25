import Foundation
import SearchCommon

/// 磁盘上的一项，只看属性。
struct DiskItem: Sendable, Equatable {
    enum Kind: Sendable { case file, folder, link }
    var name: String
    var kind: Kind
    var inode: UInt64
    /// 自 1970 年的微秒。
    var modified: Int64
    var size: Int64
    /// 带隐藏标志。点开头的由规则按名称认。
    var isHidden = false
    /// 云端占位：进去列就会触发下载。
    var isPlaceholder = false
    /// 在哪个设备上。挂在里面的别的盘不算在范围内。
    var device: Int32
}
enum DiskLook: Sendable, Equatable { case missing, denied, /* 设备出错，过后可能就好 */ failed, found(DiskItem) }
enum DiskListing: Sendable, Equatable { case missing, denied, failed, items([DiskItem]) }

/// 索引看磁盘的唯一通路。都在后台调用。
protocol FileTree: Sendable {
    /// 不跟随符号链接。
    func look(_ path: String) -> DiskLook
    /// 进不进得去这个目录。不列内容。
    func canEnter(_ path: String) -> Bool
    /// 为什么进不去这个目录；进得去是 nil。
    func obstacle(_ path: String) -> RootStatus.Unreadable.Reason?
    /// 只列一层。
    func list(_ path: String) -> DiskListing
    /// 只给认标志文件用，读法见 `FileHead`。
    func head(_ path: String, _ count: Int) -> Data?
}

struct SystemFileTree: FileTree {
    func head(_ path: String, _ count: Int) -> Data? { FileHead.read(path, count) }
    func look(_ path: String) -> DiskLook {
        var info = stat()
        guard lstat(path, &info) == 0 else { return Self.explain(errno, missing: .missing, denied: .denied, failed: .failed) }
        return .found(Self.item((path as NSString).lastPathComponent, info))
    }
    func canEnter(_ path: String) -> Bool { obstacle(path) == nil }
    func obstacle(_ path: String) -> RootStatus.Unreadable.Reason? {
        // 系统的隐私保护拦下的给 EPERM，文件夹自己的权限与访问控制列表不许的给 EACCES。
        guard let folder = opendir(path) else { return errno == EPERM ? .unauthorized : errno == EACCES ? .forbidden : .failed }
        closedir(folder)
        return nil
    }
    func list(_ path: String) -> DiskListing {
        guard let folder = opendir(path) else { return Self.explain(errno, missing: .missing, denied: .denied, failed: .failed) }
        defer { closedir(folder) }
        var items: [DiskItem] = []
        while true {
            errno = 0
            guard let entry = readdir(folder) else { break }
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) } }
            if name == "." || name == ".." { continue }
            var info = stat()
            // 列到一半被删掉的跳过，随后会有它的事件。
            if fstatat(dirfd(folder), name, &info, AT_SYMLINK_NOFOLLOW) == 0 { items.append(Self.item(name, info)) }
        }
        // 没列完就当没列：缺的那些不能当成删掉了。
        return errno == 0 ? .items(items) : .failed
    }

    private static func explain<T>(_ code: Int32, missing: T, denied: T, failed: T) -> T {
        switch code {
        case ENOENT, ENOTDIR: missing
        case EACCES, EPERM: denied
        default: failed
        }
    }
    private static func item(_ name: String, _ info: stat) -> DiskItem {
        let kind: DiskItem.Kind = switch info.st_mode & S_IFMT { case S_IFDIR: .folder; case S_IFLNK: .link; default: .file }
        return DiskItem(name: name, kind: kind, inode: info.st_ino, modified: Int64(info.st_mtimespec.tv_sec) * 1_000_000 + Int64(info.st_mtimespec.tv_nsec) / 1000,
                        size: Int64(info.st_size), isHidden: info.st_flags & UInt32(UF_HIDDEN) != 0, isPlaceholder: info.st_flags & UInt32(SF_DATALESS) != 0, device: info.st_dev)
    }
}
