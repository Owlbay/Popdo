import CryptoKit
import Foundation

/// 内置的更新公钥。应用自己的签名是 ad hoc，证明不了是谁做的，所以能不能装只看它。
public struct UpdateKey: Sendable {
    private let key: Curve25519.Signing.PublicKey
    /// - Parameter text: 32 字节的 Base64。没写或写坏了都是 `nil`：当作没有公钥，只比版本号、不下载，不会因此少核对一步。
    public init?(_ text: String) {
        guard let raw = Data(base64Encoded: text), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return nil }
        self.key = key
    }
    /// 写进构建配置的那一串。
    public static func text(for key: Curve25519.Signing.PublicKey) -> String { key.rawRepresentation.base64EncodedString() }

    /// - Parameter signature: `update.json.sig` 的内容。
    func accepts(_ signature: Data, for bytes: Data) -> Bool {
        // 用命令行写出的文件常多一个换行。
        guard let raw = Data(base64Encoded: String(decoding: signature, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return key.isValidSignature(raw, for: bytes)
    }
}
