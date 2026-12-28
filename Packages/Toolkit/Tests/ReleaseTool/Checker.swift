import CryptoKit
import Foundation
import Updates

/// 发布前核对。公钥取自压缩包里的应用，与装上它以后用的是同一把。
enum Checker {
    /// 应用下载清单与签名时的上限，超过就读不到。
    private static let limit = 64 * 1024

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
        do { try run("/usr/bin/ditto", ["-x", "-k", archive.path, opened.path]) } catch { throw Stop("\(name) 解不开") }
        let inside = try FileManager.default.contentsOfDirectory(atPath: opened.path)
        guard inside == ["Popdo.app"] else { throw Stop("压缩包里应当只有 Popdo.app，现在是 \(inside.sorted().joined(separator: "、"))") }
        let app = try AppBundle(opened.appending(path: "Popdo.app"))

        guard let key = UpdateKey(app.updateKey) else { throw Stop(app.updateKey.isEmpty ? "应用里没有公钥，装上它的人收不到以后的更新" : "应用里的公钥写坏了：\(app.updateKey)") }
        let manifest: UpdateManifest
        do { manifest = try UpdateManifest(bytes, signature: signature, key: key) } catch {
            throw Stop(error == .badSignature ? "验签没过：清单或签名被改过，或不是应用里那把公钥对应的私钥签的" : "清单不对：\(error)")
        }
        // Base64 末尾有几个比特不参与解码，改了它们照样验得过，所以再比一次写法。
        guard Data(base64Encoded: signature)?.base64EncodedData() == signature else { throw Stop("\(UpdateManifest.signatureName) 的内容被改过") }
        guard manifest.archive == name else { throw Stop("清单写的压缩包是 \(manifest.archive)，目录里是 \(name)") }
        guard manifest.size == packed.count, manifest.sha256 == Data(SHA256.hash(data: packed)) else { throw Stop("\(name) 的大小或 SHA-256 与清单不符") }

        guard app.identifier == "local.popdo.app" else { throw Stop("应用的标识是 \(app.identifier)，应当是 local.popdo.app") }
        guard app.version == manifest.version, app.build == manifest.build, app.minimumSystem == manifest.minimumSystem else { throw Stop("应用包里的版本号、构建号或最低系统与清单不符") }
        do { try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.url.path]) } catch { throw Stop("应用的代码签名不完整，原因见上") }
        guard Bundle(url: app.url)?.executableArchitectures?.contains(NSNumber(value: NSBundleExecutableArchitectureARM64)) == true else { throw Stop("应用里没有 arm64") }
        return manifest
    }
}
