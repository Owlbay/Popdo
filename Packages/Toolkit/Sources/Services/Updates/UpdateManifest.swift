import CryptoKit
import Foundation

/// 随每个版本发布的清单 `update.json`。应用与发版脚本共用这一份。
public struct UpdateManifest: Equatable, Sendable {
    public static let fileName = "update.json", signatureName = "update.json.sig"
    static let format = 1

    public let version: AppVersion, build: Int, minimumSystem: SystemVersion
    /// 压缩包的字节数与 SHA-256（32 字节）。
    public let size: Int, sha256: Data
    public var archive: String { Self.archiveName(for: version) }
    public static func archiveName(for version: AppVersion) -> String { "Popdo-\(version)-arm64.zip" }

    public init(version: AppVersion, build: Int, minimumSystem: SystemVersion, size: Int, sha256: SHA256.Digest) {
        self.version = version; self.build = build; self.minimumSystem = minimumSystem; self.size = size; self.sha256 = Data(sha256)
    }

    // MARK: 生成

    /// 要发布的 `update.json`。签名对的是这些字节，写进文件后不能再改。
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Wire(format: Self.format, version: version.description, build: build, minimumSystem: minimumSystem.description,
                                       archive: archive, size: size, sha256: sha256.map { String(format: "%02x", $0) }.joined()))
    }
    /// 要发布的 `update.json.sig`。
    public static func signature(for bytes: Data, with key: Curve25519.Signing.PrivateKey) throws -> Data {
        Data(try key.signature(for: bytes).base64EncodedString().utf8)
    }

    // MARK: 核对

    /// 读清单只有这一个入口：先验签再解析，没验过的内容一个字也不读。
    public init(_ bytes: Data, signature: Data, key: UpdateKey) throws(UpdateError) {
        guard key.accepts(signature, for: bytes) else { throw .badSignature }
        // 先只看格式号：以后的格式别的字段可能都不一样，要说得出是「不认得」。
        guard let head = try? JSONDecoder().decode(Head.self, from: bytes) else { throw .unreadableManifest }
        guard head.format == Self.format else { throw .unknownFormat(head.format) }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: bytes), let version = AppVersion(wire.version), let system = SystemVersion(wire.minimumSystem),
              let sha256 = Self.digest(wire.sha256), wire.build > 0, wire.size > 0 else { throw .unreadableManifest }
        guard wire.archive == Self.archiveName(for: version) else { throw .wrongRelease }
        self.version = version; build = wire.build; minimumSystem = system; size = wire.size; self.sha256 = sha256
    }
    /// 能不能装到这台电脑上。
    /// - Parameters:
    ///   - release: 清单所在那次发布的版本，取自标签。
    ///   - current: 正在运行的版本，`build` 是它的构建号。
    public func check(for release: AppVersion, current: AppVersion, build currentBuild: Int, system: SystemVersion) throws(UpdateError) {
        guard version == release else { throw .wrongRelease }
        guard version > current, build > currentBuild else { throw .notNewer }
        guard minimumSystem <= system else { throw .systemTooOld(needs: minimumSystem) }
    }

    private struct Head: Decodable { var format: Int }
    private struct Wire: Codable { var format: Int, version: String, build: Int, minimumSystem: String, archive: String, size: Int, sha256: String }
    private static func digest(_ hex: String) -> Data? {
        let digits = hex.compactMap(\.hexDigitValue)
        guard hex.count == 64, digits.count == 64 else { return nil }
        return Data(stride(from: 0, to: 64, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) })
    }
}
