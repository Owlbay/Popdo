import CryptoKit
import Foundation
import Updates

/// 发布前核对。公钥取自压缩包里的应用，与装上它以后用的是同一把。
/// 验签、解开、查应用包都用应用更新时的那一份代码：这里通过的，应用不会嫌它不对。
enum Checker {
    /// 应用下载清单与签名时的上限，超过就读不到。
    private static let limit = 64 * 1024
    /// 安装体积上限，见功能需求 9.2 节。
    private static let appLimit = 35 * 1024 * 1024

    static func check(_ folder: URL) throws -> UpdateManifest {
        let archives = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("Popdo-") && $0.hasSuffix(".zip") }
        guard let name = archives.first, archives.count == 1 else { throw Stop("\(folder.path) 里要正好有一个 Popdo-<版本>-arm64.zip，现在有 \(archives.count) 个") }
        func small(_ name: String) throws -> Data {
            guard let data = try? Data(contentsOf: folder.appending(path: name)) else { throw Stop("缺 \(name)") }
            guard data.count <= limit else { throw Stop("\(name) 超过 64 KB，应用不会读它") }
            return data
        }
        let bytes = try small(UpdateManifest.fileName), signature = try small(UpdateManifest.signatureName)
        let archive = folder.appending(path: name), packed = try Data(contentsOf: archive)

        let opened = FileManager.default.temporaryDirectory.appending(path: "popdo-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: opened, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: opened) }
        let app: AppBundle
        do { app = try AppBundle(UpdateArchive.unpack(archive, into: opened)) } catch let stop as Stop { throw stop } catch {
            throw Stop("\(name) 解不开：内容被改过，里面不只一个 Popdo.app，或有链接指到外面")
        }

        guard let key = UpdateKey(app.updateKey) else { throw Stop(app.updateKey.isEmpty ? "应用里没有公钥，装上它的人收不到以后的更新" : "应用里的公钥写坏了：\(app.updateKey)") }
        let manifest: UpdateManifest
        do { manifest = try UpdateManifest(bytes, signature: signature, key: key) } catch {
            throw Stop(error == .badSignature ? "验签没过：清单或签名被改过，或不是应用里那把公钥对应的私钥签的" : "清单不对：\(error)")
        }
        // Base64 末尾有几个比特不参与解码，改了它们照样验得过，所以再比一次写法。
        guard Data(base64Encoded: signature)?.base64EncodedData() == signature else { throw Stop("\(UpdateManifest.signatureName) 的内容被改过") }
        guard manifest.archive == name else { throw Stop("清单写的压缩包是 \(manifest.archive)，目录里是 \(name)") }
        guard manifest.size == packed.count, manifest.sha256 == Data(SHA256.hash(data: packed)) else { throw Stop("\(name) 的大小或 SHA-256 与清单不符") }

        do { try manifest.inspectPackage(at: app.url) } catch {
            throw Stop(error == .brokenCode ? "应用的代码签名不完整。解开压缩包，用 codesign --verify --deep --strict -vv 看是哪个文件"
                : "应用包的标识、版本或构建号不对，或不含 arm64：包里是 \(app.identifier) \(app.version)（\(app.build)），清单是 local.popdo.app \(manifest.version)（\(manifest.build)）")
        }
        guard app.minimumSystem == manifest.minimumSystem else { throw Stop("应用包的最低系统是 \(app.minimumSystem)，清单写的是 \(manifest.minimumSystem)") }
        let size = try bytesInside(app.url)
        guard size <= appLimit else {
            throw Stop("Popdo.app 内的文件合计 \(String(format: "%.2f", Double(size) / 1_048_576)) MiB（\(size) 字节），超过 \(appLimit / 1_048_576) MiB 的上限")
        }
        return manifest
    }
    /// 应用包里各个文件的字节合计。链接指向的内容不重复算。
    private static func bytesInside(_ app: URL) throws -> Int {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: keys) else { throw Stop("读不了 \(app.lastPathComponent) 里的文件") }
        return try files.reduce(0) { total, item in
            guard let file = item as? URL else { return total }
            let values = try file.resourceValues(forKeys: Set(keys))
            return values.isRegularFile == true ? total + (values.fileSize ?? 0) : total
        }
    }
}
