import Foundation

/// 解开更新的压缩包。自己照目录逐项写，不用系统工具：查过的每一项就是写下的每一项，两边不会对目录有不同的读法。
/// 发版脚本核对时也用这一份，所以公开。
public enum UpdateArchive {
    static let appName = "Popdo.app"

    private struct Entry {
        enum Kind { case folder, file, link }
        var path: String, kind: Kind, isExecutable: Bool, isDeflated: Bool, size: Int, body: Range<Int>
    }

    /// 解到 `folder` 里，返回其中的 `Popdo.app`。可以取消；抛错时可能已经写了一部分，由调用方整个删掉。
    public static func unpack(_ archive: URL, into folder: URL) throws -> URL {
        let bytes = try Data(contentsOf: archive, options: .mappedIfSafe), entries = try entries(in: bytes), mark = quarantine(of: archive)
        let app = folder.appending(path: appName), files = FileManager.default
        try files.createDirectory(at: app, withIntermediateDirectories: true)
        // 链接留到最后建，写文件时就不可能顺着它写到外面去。
        for kind in [Entry.Kind.folder, .file, .link] {
            for entry in entries where entry.kind == kind {
                try Task.checkCancellation()
                let place = folder.appending(path: entry.path)
                switch kind {
                case .folder: try files.createDirectory(at: place, withIntermediateDirectories: true)
                case .file:
                    try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try content(of: entry, in: bytes).write(to: place, options: .withoutOverwriting)   // 重名的、只差大小写的都在这里拦下
                    try files.setAttributes([.posixPermissions: entry.isExecutable ? 0o755 : 0o644], ofItemAtPath: place.path)
                case .link:
                    let target = String(decoding: try content(of: entry, in: bytes), as: UTF8.self)
                    guard !target.isEmpty, !target.hasPrefix("/") else { throw UpdateError.badArchive }
                    try files.createSymbolicLink(atPath: place.path, withDestinationPath: target)
                }
            }
        }
        // 链接可以经过别的链接，只看写法算不准，所以全部建好后看它真的指到哪。
        guard let root = realPath(app) else { throw UpdateError.badArchive }
        for entry in entries where entry.kind == .link {
            guard let end = realPath(folder.appending(path: entry.path)), end == root || end.hasPrefix(root + "/") else { throw UpdateError.badArchive }
        }
        // 下载的文件带着隔离标记时，解出来的也要带：放不放行由系统决定。
        if let mark {
            for path in try [app.path] + files.subpathsOfDirectory(atPath: app.path).map({ app.path + "/" + $0 }) {
                _ = mark.withUnsafeBytes { setxattr(path, quarantineName, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
            }
        }
        return app
    }

    static let quarantineName = "com.apple.quarantine"
    static func quarantine(of file: URL) -> Data? {
        let count = getxattr(file.path, quarantineName, nil, 0, 0, XATTR_NOFOLLOW)
        guard count > 0 else { return nil }
        var mark = Data(count: count)
        return mark.withUnsafeMutableBytes { getxattr(file.path, quarantineName, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) } == count ? mark : nil
    }
    private static func realPath(_ url: URL) -> String? {
        guard let path = realpath(url.path, nil) else { return nil }
        defer { free(path) }
        return String(cString: path)
    }

    // MARK: 读目录

    /// 目录在压缩包末尾。只认普通的 zip：不分卷、不加密、不到 4 GB。
    private static func entries(in bytes: Data) throws -> [Entry] {
        func number(_ start: Int, _ size: Int) throws -> Int {
            guard start >= 0, start + size <= bytes.count else { throw UpdateError.badArchive }
            return (0..<size).reduce(0) { $0 | Int(bytes[bytes.startIndex + start + $1]) << (8 * $1) }
        }
        // 末尾那条后面还可以有一段说明，最长 65535。
        guard bytes.count >= 22, let end = try stride(from: bytes.count - 22, through: max(0, bytes.count - 22 - 0xFFFF), by: -1)
            .first(where: { try number($0, 4) == 0x0605_4B50 && $0 + 22 + number($0 + 20, 2) == bytes.count }) else { throw UpdateError.badArchive }
        let count = try number(end + 10, 2)
        var cursor = try number(end + 16, 4), entries: [Entry] = []
        guard try count > 0 && number(end + 4, 2) == 0 && number(end + 8, 2) == count else { throw UpdateError.badArchive }
        for _ in 0..<count {
            guard try number(cursor, 4) == 0x0201_4B50 else { throw UpdateError.badArchive }
            let flags = try number(cursor + 8, 2), method = try number(cursor + 10, 2), packed = try number(cursor + 20, 4), size = try number(cursor + 24, 4)
            let nameLength = try number(cursor + 28, 2), mode = try number(cursor + 40, 2), local = try number(cursor + 42, 4)
            // 文件自己的那段前面还有一份头，它的附加段可能与目录里的长度不同。
            let start = try local + 30 + number(local + 26, 2) + number(local + 28, 2)
            guard flags & 1 == 0, method == 0 || method == 8, try number(local, 4) == 0x0403_4B50, start + packed <= bytes.count, cursor + 46 + nameLength <= bytes.count,
                  let name = String(bytes: bytes[(bytes.startIndex + cursor + 46)...].prefix(nameLength), encoding: .utf8) else { throw UpdateError.badArchive }
            let kind: Entry.Kind = switch mode & 0o170000 {
            case 0o040000: .folder
            case 0o100000: .file
            case 0o120000: .link
            case 0 where name.hasSuffix("/"): .folder
            case 0: .file
            default: throw UpdateError.badArchive   // 设备、管道
            }
            let path = kind == .folder && name.hasSuffix("/") ? String(name.dropLast()) : name, steps = path.split(separator: "/", omittingEmptySubsequences: false)
            guard steps.first.map(String.init) == appName, steps.count > 1 || kind == .folder, !path.contains("\0"), steps.allSatisfy({ !["", ".", ".."].contains($0) }) else { throw UpdateError.badArchive }
            entries.append(Entry(path: path, kind: kind, isExecutable: mode & 0o111 != 0, isDeflated: method == 8, size: size, body: start..<(start + packed)))
            cursor += try 46 + nameLength + number(cursor + 30, 2) + number(cursor + 32, 2)
        }
        // `ditto` 把扩展属性另写成 `._名字`。它们不是应用的一部分，留着会让签名对不上；没有对应文件的照样算文件。
        let paths = Set(entries.map(\.path))
        return entries.filter { entry in
            let place = entry.path.split(separator: "/"), name = place.last ?? ""
            return !(entry.kind == .file && name.hasPrefix("._") && paths.contains((place.dropLast() + [name.dropFirst(2)]).joined(separator: "/")))
        }
    }
    private static func content(of entry: Entry, in bytes: Data) throws -> Data {
        let body = bytes.subdata(in: bytes.startIndex + entry.body.lowerBound..<bytes.startIndex + entry.body.upperBound)
        guard entry.size > 0 else { return Data() }
        let whole = entry.isDeflated ? try (body as NSData).decompressed(using: .zlib) as Data : body
        guard whole.count == entry.size else { throw UpdateError.badArchive }
        return whole
    }
}
