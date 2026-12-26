import ExternalRequests
import Foundation
import Security
import Words

/// 专属密钥的存放处。偏好里只有编号；测试换成内存替身，不碰用户的钥匙串。
public protocol SecretStore: Sendable {
    /// 没有这一项抛 `.unauthorized`，有却取不出来抛 `.noSecret`。
    func read(_ id: String) async throws(ExternalError) -> Secret
    /// 编号每次都是新的，不会覆盖。返回有没有存上。
    func write(_ secret: Secret, _ id: String) async -> Bool
    /// 本来就没有也算删掉了。
    func delete(_ id: String) async -> Bool
    /// 存着的全部编号，不取密钥。读不出来为 nil。
    func ids() async -> [String]?
}
extension ExternalError {
    /// 钥匙串不给，请求没有发出。与密钥不对是两回事，不能记成「密钥无效」，也不推翻原来的验证。
    public static let noSecret = ExternalError.rejected(tr("钥匙串没有给出密钥"))
}

/// 登录钥匙串。数据保护钥匙串要 Team ID 签名的权利，ad hoc 构建用不了。
public struct KeychainStore: SecretStore {
    private let service: String
    public init(service: String = "local.popdo.app.providers") { self.service = service }

    private func item(_ id: String, _ more: [CFString: Any] = [:]) -> CFDictionary {
        ([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id] as [CFString: Any]).merging(more) { $1 } as CFDictionary
    }
    // 系统可能弹出解锁或授权询问，等用户期间不能占着主线程。
    @concurrent public func read(_ id: String) async throws(ExternalError) -> Secret {
        var found: CFTypeRef?
        switch SecItemCopyMatching(item(id, [kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]), &found) {
        case errSecSuccess:
            guard let data = found as? Data, let text = String(data: data, encoding: .utf8) else { throw .unauthorized }
            return Secret(text)
        case errSecItemNotFound: throw .unauthorized
        case errSecUserCanceled: throw .cancelled
        default: throw .noSecret
        }
    }
    @concurrent public func write(_ secret: Secret, _ id: String) async -> Bool {
        SecItemAdd(item(id, [kSecValueData: Data(secret.value.utf8), kSecAttrLabel: "Popdo 的服务密钥"]), nil) == errSecSuccess   // 不译：已存进钥匙串的标签
    }
    @concurrent public func delete(_ id: String) async -> Bool {
        let status = SecItemDelete(item(id))
        return status == errSecSuccess || status == errSecItemNotFound
    }
    @concurrent public func ids() async -> [String]? {
        var found: CFTypeRef?
        let query = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll] as [CFString: Any]
        switch SecItemCopyMatching(query as CFDictionary, &found) {
        case errSecSuccess: return (found as? [[String: Any]])?.compactMap { $0[kSecAttrAccount as String] as? String }
        case errSecItemNotFound: return []
        default: return nil
        }
    }
}
