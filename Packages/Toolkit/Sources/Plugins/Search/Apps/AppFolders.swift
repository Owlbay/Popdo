import Contracts
import Foundation
import Words

/// 目录里看到的一个应用包，还没读它的信息。
public struct FoundApp: Sendable, Hashable {
    /// 列出来的路径，打开与显示用它。
    var path: String
    /// 去掉符号链接后的真实路径，两处指向同一份时凭它认出来。
    var real: String
    var modified: Date?
}
public struct AppInfo: Sendable, Equatable {
    var bundleID: String?
    var version: String?
    /// 界面上显示的名称，跟随系统语言。
    var name: String
    /// 其他叫法：文件名、包里写的英文名。
    var others: [String] = []
}

/// 读应用文件夹。只在后台调用；没有查询时谁也不调它（A34）。
public protocol AppFolders: Sendable {
    /// 这个目录下的应用包；`root` 本身就是应用包时只有它自己。不存在、读不了都是空。
    func list(_ root: String) -> [FoundApp]
    /// 现读，不经缓存。不在了或不是应用包返回 nil。
    func read(_ path: String) -> AppInfo?
    /// 去掉符号链接后的真实路径；不在了就原样返回。只看这一条路径，不列目录。
    func real(_ path: String) -> String
    /// 访达里显示的目录名，如「实用工具」。
    func title(of folder: String) -> String
    /// 包里实际在的一项，访达定位到它，窗口就停在包内。不是每种包都有 `Contents`；什么也没有返回 nil。
    func contents(_ path: String) -> String?
}
extension Capability where Service == any AppFolders { public static var appFolders: Self { Self("search.appFolders") } }

/// 一个应用文件夹。固定的三个不能移除。
struct AppFolder: Sendable, Identifiable, Equatable {
    /// 普通子文件夹最多往下几层。
    static let depth = 2
    var id: String
    var title: String
    var roots: [String]
    var isFixed = true

    static func all(adding folders: [String], disk: any AppFolders) -> [AppFolder] {
        [AppFolder(id: "system", title: tr("系统"), roots: ["/System/Applications", "/System/Library/CoreServices/Applications", "/System/Library/CoreServices/Finder.app"]),
         AppFolder(id: "shared", title: tr("应用程序"), roots: ["/Applications"]),
         AppFolder(id: "personal", title: tr("个人 / 应用程序"), roots: [URL.homeDirectory.appending(path: "Applications").path])]
            + folders.map { AppFolder(id: $0, title: title($0, disk), roots: [$0], isFixed: false) }
    }
    /// 上级 / 目录名。直接在磁盘根上的只写目录名。
    private static func title(_ path: String, _ disk: any AppFolders) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return ["/", "/Volumes", ""].contains(parent) ? disk.title(of: path) : "\(disk.title(of: parent)) / \(disk.title(of: path))"
    }
    /// `path` 处的应用在这个文件夹里显示成哪里；不归它管返回 nil。子文件夹里的写到子文件夹，同名的几份才分得开（APP-02）。
    func place(of path: String, disk: any AppFolders) -> String? {
        for root in roots {
            if path == root { return title }
            let parent = (path as NSString).deletingLastPathComponent
            if parent == root { return title }
            guard parent.hasPrefix(root + "/") else { continue }
            let folders = parent.dropFirst(root.count + 1).split(separator: "/")
            guard folders.count <= Self.depth else { continue }
            var current = root
            return ([title] + folders.map { current += "/\($0)"; return disk.title(of: current) }).joined(separator: " / ")
        }
        return nil
    }
}

public struct SystemAppFolders: AppFolders {
    private static let keys: Set<URLResourceKey> = [.isApplicationKey, .isSymbolicLinkKey, .isHiddenKey, .isPackageKey, .isDirectoryKey, .contentModificationDateKey]
    public init() {}

    public func list(_ root: String) -> [FoundApp] {
        let url = URL(filePath: root)
        if let app = app(at: url) { return [app] }
        // 列目录不跟随本身是链接的根，所以列它指向的那一处，再换回原来的写法。里面的目录链接照旧跳过，免得绕圈。
        let real = Self.real(root)
        return list(URL(filePath: real), depth: 0).map { found in
            var found = found
            found.path = (root as NSString).appendingPathComponent(String(found.path.dropFirst(real.count)))
            return found
        }
    }
    private func list(_ folder: URL, depth: Int) -> [FoundApp] {
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(Self.keys))) ?? []
        var found: [FoundApp] = []
        for child in children.sorted(by: { $0.path < $1.path }) {
            if Task.isCancelled { return [] }
            if child.lastPathComponent.hasPrefix(".") { continue }
            if let app = app(at: child) { found.append(app); continue }
            guard depth < AppFolder.depth, let values = try? child.resourceValues(forKeys: Self.keys),
                  values.isDirectory == true, values.isPackage != true, values.isHidden != true, values.isSymbolicLink != true else { continue }
            found += list(child, depth: depth + 1)
        }
        return found
    }
    /// `/Applications/Safari.app` 是带隐藏标志的符号链接，本体在系统卷里。所以链接看它指向的那一份，不看链接自己的标志。
    private func app(at url: URL) -> FoundApp? {
        guard let own = try? url.resourceValues(forKeys: Self.keys) else { return nil }
        guard own.isSymbolicLink == true else {
            return own.isApplication == true && own.isHidden != true ? FoundApp(path: url.path, real: Self.real(url.path), modified: own.contentModificationDate) : nil
        }
        guard url.pathExtension.lowercased() == "app" else { return nil }
        let real = Self.real(url.path)
        guard let target = try? URL(filePath: real).resourceValues(forKeys: Self.keys), target.isApplication == true, target.isSymbolicLink != true else { return nil }
        return FoundApp(path: url.path, real: real, modified: target.contentModificationDate)
    }

    public func read(_ path: String) -> AppInfo? {
        guard let app = app(at: URL(filePath: path)) else { return nil }
        // `Bundle` 按路径缓存，原处换了一份也看不出来，所以自己读。后两个位置是能在 Mac 上用的 iPhone 应用。
        let contents = ["Contents/Info.plist", "WrappedBundle/Info.plist", "Info.plist"].lazy.compactMap {
            FileManager.default.contents(atPath: "\(app.real)/\($0)")
        }.first
        guard let contents, let info = try? PropertyListSerialization.propertyList(from: contents, format: nil) as? [String: Any] else { return nil }
        let file = Self.bare((path as NSString).lastPathComponent)
        let name = (try? URL(filePath: app.real).resourceValues(forKeys: [.localizedNameKey]))?.localizedName.map(Self.bare) ?? file
        let version = info["CFBundleShortVersionString"] as? String
        return AppInfo(bundleID: info["CFBundleIdentifier"] as? String, version: version?.isEmpty == true ? nil : version, name: name,
                       others: [file] + ["CFBundleDisplayName", "CFBundleName"].compactMap { info[$0] as? String })
    }
    public func real(_ path: String) -> String { Self.real(path) }
    public func title(of folder: String) -> String { FileManager.default.displayName(atPath: folder) }
    public func contents(_ path: String) -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.real(path))) ?? []
        return (["Contents", "WrappedBundle"].first(where: names.contains) ?? names.filter { !$0.hasPrefix(".") }.min()).map { "\(path)/\($0)" }
    }

    /// 访达里开着「显示所有文件扩展名」时，系统给的名称带着 .app。
    private static func bare(_ name: String) -> String { name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name }
    /// 不用 `resolvingSymlinksInPath`：它会改写 /private 开头的路径。
    static func real(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }
}
