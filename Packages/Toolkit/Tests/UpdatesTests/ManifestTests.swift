import CryptoKit
import Foundation
import Testing
@testable import Updates

@Suite struct 更新清单 {
    /// 每次现场生成，不入库。
    private let secret = Curve25519.Signing.PrivateKey(), archive = Data("压缩包".utf8)
    private var key: UpdateKey { get throws { try #require(UpdateKey(UpdateKey.text(for: secret.publicKey))) } }

    private func version(_ text: String) throws -> AppVersion { try #require(AppVersion(text)) }
    private func manifest(_ text: String = "0.3.0", build: Int = 3, system: String = "15.0") throws -> UpdateManifest {
        UpdateManifest(version: try version(text), build: build, minimumSystem: try #require(SystemVersion(system)), size: archive.count, sha256: SHA256.hash(data: archive))
    }
    /// 签好再读。
    private func read(_ bytes: Data) throws -> UpdateManifest { try UpdateManifest(bytes, signature: UpdateManifest.signature(for: bytes, with: secret), key: key) }
    /// 规格里那份例子，换掉其中一项。
    private func json(_ changes: [String: Any] = [:]) throws -> Data {
        let hash = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        let whole: [String: Any] = ["format": 1, "version": "0.3.0", "build": 3, "minimumSystem": "15.0", "archive": "Popdo-0.3.0-arm64.zip", "size": 9_574_976, "sha256": hash]
        return try JSONSerialization.data(withJSONObject: whole.merging(changes) { $1 }.filter { !($0.value is NSNull) })
    }

    @Test func 生成的读得回来_字段与规格一致() throws {
        let made = try manifest(), bytes = try made.encoded()
        #expect(try read(bytes) == made)
        let fields = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(Set(fields.keys) == ["format", "version", "build", "minimumSystem", "archive", "size", "sha256"])
        #expect(fields["format"] as? Int == 1 && fields["version"] as? String == "0.3.0" && fields["minimumSystem"] as? String == "15.0" && fields["archive"] as? String == "Popdo-0.3.0-arm64.zip")
        let read = try read(json())
        #expect(read.size == 9_574_976 && read.build == 3 && read.sha256 == Data(SHA256.hash(data: archive)))
    }

    @Test func 清单改任何一个字节都不认() throws {
        let bytes = try manifest().encoded(), signature = try UpdateManifest.signature(for: bytes, with: secret), key = try key
        #expect(throws: Never.self) { try UpdateManifest(bytes, signature: signature, key: key) }
        for index in bytes.indices {
            var changed = bytes
            changed[index] ^= 1
            #expect(throws: UpdateError.badSignature, "第 \(index) 字节") { try UpdateManifest(changed, signature: signature, key: key) }
        }
        for changed in [bytes + Data("\n".utf8), bytes.dropLast(), Data()] { #expect(throws: UpdateError.badSignature) { try UpdateManifest(changed, signature: signature, key: key) } }
    }
    @Test func 签名错或公钥错都不认() throws {
        let bytes = try manifest().encoded(), signature = try UpdateManifest.signature(for: bytes, with: secret), key = try key
        let other = Curve25519.Signing.PrivateKey(), stranger = try #require(UpdateKey(UpdateKey.text(for: other.publicKey)))
        #expect(throws: UpdateError.badSignature) { try UpdateManifest(bytes, signature: signature, key: stranger) }
        #expect(throws: UpdateError.badSignature) { try UpdateManifest(bytes, signature: UpdateManifest.signature(for: bytes, with: other), key: key) }
        var raw = try #require(Data(base64Encoded: signature))
        raw[0] ^= 1
        for bad in [Data(), Data("不是 Base64".utf8), Data("AAAA".utf8), raw.base64EncodedData(), try #require(Data(base64Encoded: signature))] {
            #expect(throws: UpdateError.badSignature) { try UpdateManifest(bytes, signature: bad, key: key) }
        }
        #expect(throws: Never.self) { try UpdateManifest(bytes, signature: signature + Data("\n".utf8), key: key) }
    }
    @Test func 先验签后解析() throws {
        let broken = Data("{ 坏的".utf8), signature = try UpdateManifest.signature(for: manifest().encoded(), with: secret), key = try key
        #expect(throws: UpdateError.badSignature) { try UpdateManifest(broken, signature: signature, key: key) }
        #expect(throws: UpdateError.unreadableManifest) { try read(broken) }
    }
    @Test func 格式不认得时说得出() throws {
        #expect(throws: UpdateError.unknownFormat(2)) { try read(Data(#"{"format": 2, "versions": []}"#.utf8)) }
        #expect(throws: UpdateError.unknownFormat(0)) { try read(json(["format": 0])) }
    }
    @Test func 缺项与写坏的都读不出() throws {
        for (name, value) in [("format", NSNull()), ("version", NSNull()), ("sha256", NSNull()), ("version", "0.3"), ("version", 3), ("build", 0), ("build", "3"), ("minimumSystem", "新系统"),
                              ("size", 0), ("size", -1), ("sha256", "abcd"), ("sha256", String(repeating: "z", count: 64))] as [(String, Any)] {
            #expect(throws: UpdateError.unreadableManifest, "\(name) \(value)") { try read(json([name: value])) }
        }
    }
    @Test func 压缩包名对不上版本() throws {
        for name in ["Popdo-0.3.1-arm64.zip", "../Popdo-0.3.0-arm64.zip", "", "别的.zip"] { #expect(throws: UpdateError.wrongRelease, "\(name)") { try read(json(["archive": name])) } }
    }

    @Test func 能装的与不能装的() throws {
        let old = try version("0.2.0"), new = try version("0.3.0"), system = try #require(SystemVersion("15.0"))
        #expect(throws: Never.self) { try manifest().check(for: new, current: old, build: 2, system: system) }
        #expect(throws: UpdateError.wrongRelease) { try manifest().check(for: version("0.4.0"), current: old, build: 2, system: system) }
        // 把旧版的清单原样挂到新标签下，或反过来。
        #expect(throws: UpdateError.wrongRelease) { try manifest("0.1.0", build: 1).check(for: new, current: old, build: 2, system: system) }
        #expect(throws: UpdateError.notNewer) { try manifest().check(for: new, current: new, build: 2, system: system) }
        #expect(throws: UpdateError.notNewer) { try manifest().check(for: new, current: version("0.10.0"), build: 2, system: system) }
        for build in [3, 4] { #expect(throws: UpdateError.notNewer) { try manifest().check(for: new, current: old, build: build, system: system) } }
        let needs = try #require(SystemVersion("27.0"))
        #expect(throws: UpdateError.systemTooOld(needs: needs)) { try manifest(system: "27.0").check(for: new, current: old, build: 2, system: system) }
        #expect(throws: Never.self) { try manifest(system: "27.0").check(for: new, current: old, build: 2, system: needs) }
    }

    @Test func 公钥没写或写坏了都当作没有() {
        for text in ["", " ", "$(UPDATE_PUBLIC_KEY)", "AAAA", Data(count: 31).base64EncodedString(), Data(count: 33).base64EncodedString()] { #expect(UpdateKey(text) == nil, "\(text)") }
    }
}
