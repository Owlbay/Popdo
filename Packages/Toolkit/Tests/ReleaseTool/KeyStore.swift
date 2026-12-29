import CryptoKit
import Foundation
import Security
import Updates

/// 更新签名的私钥放在哪。
protocol KeyStore {
    /// 没有这一条时是 `nil`；读不了（被拒绝、内容坏了）要抛出，不能当成没有。
    func read() throws -> Curve25519.Signing.PrivateKey?
    /// 已经有一条时抛出，不覆盖。
    func add(_ key: Curve25519.Signing.PrivateKey) throws
}

/// 一个钥匙串文件里的通用密码条目，内容是私钥的 Base64。
///
/// 指明文件，不用「默认钥匙串」：那是用户可以改的。带文件的写法只有这几个已标为过时的接口，新接口要有开发者证书才能用。
struct KeychainFile: KeyStore {
    /// 用「钥匙串访问」从备份放回去时照这两项填，见 scripts/release/README.md。
    static let name = "Popdo update signing key", account = "Popdo"
    static let login = URL.homeDirectory.appending(path: "Library/Keychains/login.keychain-db").path
    private let keychain: SecKeychain

    /// - Parameter asks: 要不要让系统弹窗询问。试用临时钥匙串时不弹，读不了就直接失败。
    init(_ path: String, asks: Bool) throws {
        var opened: SecKeychain?
        // 打开不存在的文件也会成功，到读的时候才像「没有这一条」。
        guard FileManager.default.fileExists(atPath: path), SecKeychainOpen(path, &opened) == errSecSuccess, let opened else { throw Stop("打不开钥匙串 \(path)") }
        if !asks { SecKeychainSetUserInteractionAllowed(false) }
        keychain = opened
    }
    private var item: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.name, kSecAttrAccount: Self.account] }

    func read() throws -> Curve25519.Signing.PrivateKey? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item.merging([kSecMatchSearchList: [keychain], kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw Stop("读不了钥匙串里的私钥：\(Self.reason(status))") }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(base64Encoded: text), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
            throw Stop("钥匙串里「\(Self.name)」的内容不是私钥。按 scripts/release/README.md 从备份放回去")
        }
        return key
    }
    func add(_ key: Curve25519.Signing.PrivateKey) throws {
        let data = key.rawRepresentation.base64EncodedData()
        let status = SecItemAdd(item.merging([kSecUseKeychain: keychain, kSecAttrLabel: Self.name, kSecValueData: data]) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else { throw Stop("私钥没有存进钥匙串：\(Self.reason(status))") }
    }
    private static func reason(_ status: OSStatus) -> String { "\(SecCopyErrorMessageString(status, nil) as String? ?? "")（\(status)）" }
}
