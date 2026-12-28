import Foundation
import Security

/// 替换时对磁盘做的几件事。都会等磁盘，不在主线程上调用。
enum UpdateDisk {
    /// 应用旁边的临时目录，点开头在访达里看不见。后面接一个 UUID。
    static let copyPrefix = ".popdo-update-"

    /// 两个位置上的应用对调，一步完成：要么都换了，要么都没动。
    static func swap(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else { throw failure() }
    }
    static func isSameVolume(_ a: URL, _ b: URL) -> Bool {
        var one = stat(), other = stat()
        return lstat(a.path, &one) == 0 && lstat(b.path, &other) == 0 && one.st_dev == other.st_dev
    }
    /// 拷到 `app` 旁边，返回拷出来的那一份。没拷成就不留下什么。
    static func copy(_ package: URL, beside app: URL) throws -> URL {
        let folder = app.deletingLastPathComponent().appending(path: copyPrefix + UUID().uuidString), copy = folder.appending(path: UpdatePlace.name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try FileManager.default.copyItem(at: package, to: copy)
            return copy
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
    /// 把整个包写实。不写实就对调，这时断电，换上的可能是一份内容还没落盘的应用。
    static func flush(_ package: URL) throws {
        for path in try [package.path] + FileManager.default.subpathsOfDirectory(atPath: package.path).map({ package.path + "/" + $0 }) {
            let file = open(path, O_RDONLY | O_SYMLINK | O_CLOEXEC)
            guard file >= 0 else { throw failure() }
            defer { close(file) }
            guard fsync(file) == 0 else { throw failure() }
        }
        let file = open(package.path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { throw failure() }
        defer { close(file) }
        // `fsync` 只送到硬盘，这一下才让硬盘把缓存写完。有的卷不支持，那就到此为止。
        _ = fcntl(file, F_FULLFSYNC)
    }
    /// 整个包的代码哈希，管着里面的每个文件；缺了、改了、多了文件都得到空。
    static func codeHash(of package: URL) -> Data? {
        var code: SecStaticCode?, facts: CFDictionary?
        guard SecStaticCodeCreateWithPath(package as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, [], &facts) == errSecSuccess else { return nil }
        return (facts as? [CFString: Any])?[kSecCodeInfoUnique] as? Data
    }
    /// 拷出来的那一份不要了。不是拷的（`package` 就在下载目录里）不动。
    static func discardCopy(_ package: URL) {
        let folder = package.deletingLastPathComponent()
        if isCopy(folder) { try? FileManager.default.removeItem(at: folder) }
    }
    /// 更新留下的包：`app` 旁边拷过来的，给了 `downloads` 时连下载目录里的也算。
    static func leftovers(beside app: URL, downloads: URL?) -> [URL] {
        func content(_ folder: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
        return content(app.deletingLastPathComponent()).filter(isCopy) + (downloads.map(content) ?? [])
    }
    /// 删不掉就留到下次。
    static func remove(_ places: [URL]) { for place in places { try? FileManager.default.removeItem(at: place) } }
    private static func isCopy(_ folder: URL) -> Bool {
        let name = folder.lastPathComponent
        return name.hasPrefix(copyPrefix) && UUID(uuidString: String(name.dropFirst(copyPrefix.count))) != nil
    }
    private static func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
