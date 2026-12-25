import CryptoKit
import Foundation

/// 权限字符串 `authStr`：密钥与全部参数按参数名排好，拼成 `k=v&k=v`，取 MD5。值用原文，不是编码后的。
enum NiuSign {
    /// 空的不参加；`authStr` 自己也不参加，调用时还没有它。
    static func plain(_ form: [(name: String, value: String)], secret: String) -> String {
        (form + [("apikey", secret)]).filter { !$0.value.isEmpty }.sorted { $0.name < $1.name }.map { "\($0.name)=\($0.value)" }.joined(separator: "&")
    }
    static func sign(_ form: [(name: String, value: String)], secret: String) -> String {
        Insecure.MD5.hash(data: Data(plain(form, secret: secret).utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
