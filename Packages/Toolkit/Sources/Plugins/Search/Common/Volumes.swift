import AppKit
import Contracts
import Darwin

/// 一个在线的卷。
public struct Volume: Sendable, Equatable {
    /// 卷 UUID；没有的网络卷用挂载来源。同名的另一块盘因此认得出来（FIL-06）。
    public var key: String
    /// 挂在哪里。启动盘写 `/`：数据卷上的目录平时都是从那里看到的。
    public var path: String
    public var device: Int32
    public var isLocal: Bool
    /// 文件号改名、移动后不变，也不会给别的文件用。
    public var hasStableIDs: Bool
    public init(key: String, path: String, device: Int32, isLocal: Bool, hasStableIDs: Bool) {
        self.key = key; self.path = path; self.device = device; self.isLocal = isLocal; self.hasStableIDs = hasStableIDs
    }
    public func path(of relative: String) -> String { relative.isEmpty ? path : (path == "/" ? "" : path) + "/" + relative }
}

/// 在线的卷。查询可能碰到不答复的网络盘，都在后台调用。
public protocol Volumes: Sendable {
    func find(_ key: String) -> Volume?
    /// 某条路径在哪个卷的什么位置。符号链接换成实际位置。
    func locate(_ path: String) -> (volume: Volume, relative: String)?
    /// 有盘接上或断开。
    @MainActor func observe(_ body: @escaping @MainActor () -> Void) -> Subscription
}

public struct SystemVolumes: Volumes {
    public init() {}
    /// 启动盘分成只读的系统卷与数据卷，用户的东西都在后一个上。
    private static let data = "/System/Volumes/Data"

    public func find(_ key: String) -> Volume? {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard count > 0, let list else { return nil }
        defer { free(list) }
        for index in 0..<Int(count) {
            let mount = Self.text(&list[index].f_mntonname)
            // 系统自己的几个隐藏卷不会有用户的目录。
            if mount == "/" || mount == "/dev" || mount.hasPrefix("/System/Volumes/") && mount != Self.data { continue }
            if let volume = Self.volume(list[index]), volume.key == key { return volume }
        }
        return nil
    }
    public func locate(_ path: String) -> (volume: Volume, relative: String)? {
        // 不用 `resolvingSymlinksInPath`：它把 /private/tmp 写成 /tmp，与系统事件给的对不上。
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        let real = String(cString: resolved)
        var info = statfs()
        guard statfs(real == "/" ? Self.data : real, &info) == 0 || statfs(real, &info) == 0, let volume = Self.volume(info) else { return nil }
        let mount = volume.path == "/" ? Self.data : volume.path
        let relative = real == mount ? "" : real.hasPrefix(mount + "/") ? String(real.dropFirst(mount.count + 1)) : String(real.dropFirst())
        return (volume, relative)
    }
    @MainActor public func observe(_ body: @escaping @MainActor () -> Void) -> Subscription {
        let center = NSWorkspace.shared.notificationCenter
        let tokens = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { center.addObserver(forName: $0, object: nil, queue: .main) { _ in MainActor.assumeIsolated(body) } }
        let held = Tokens(tokens)
        return Subscription { held.list.forEach(center.removeObserver) }
    }
    private final class Tokens: @unchecked Sendable { let list: [any NSObjectProtocol]; init(_ list: [any NSObjectProtocol]) { self.list = list } }

    private static func volume(_ info: statfs) -> Volume? {
        var info = info
        let mount = text(&info.f_mntonname), isLocal = info.f_flags & UInt32(MNT_LOCAL) != 0
        let facts = try? URL(filePath: mount).resourceValues(forKeys: [.volumeUUIDStringKey, .volumeSupportsPersistentIDsKey])
        var root = stat()
        guard stat(mount, &root) == 0 else { return nil }
        return Volume(key: facts?.volumeUUIDString ?? text(&info.f_mntfromname), path: mount == data ? "/" : mount, device: root.st_dev, isLocal: isLocal,
                      hasStableIDs: isLocal && facts?.volumeSupportsPersistentIDs == true)
    }
    private static func text<T>(_ field: inout T) -> String {
        withUnsafePointer(to: &field) { $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) } }
    }
}

extension RootRecord {
    /// 把一个文件夹认成目录记录，编号是新的。读不了是 nil。
    @concurrent public static func locate(_ path: String, _ volumes: any Volumes) async -> RootRecord? {
        guard let (volume, relative) = volumes.locate(path) else { return nil }
        let real = volume.path(of: relative)
        let title = relative.isEmpty ? (try? URL(filePath: real).resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? volume.path : (real as NSString).lastPathComponent
        return RootRecord(title: title, path: real, volume: volume.key, relative: relative)
    }
    /// 是不是同一个目录。
    /// - Parameter place: 它现在在哪里：添加后只改过大小写的，记录里还是旧写法。
    public func isSame(as other: RootRecord, at place: String?) -> Bool { volume == other.volume && (relative == other.relative || place == other.path) }
}
