import CryptoKit
import Foundation

/// v3 签名：`sha256(应用 ID + input + salt + curtime + 应用密钥)`。
enum YoudaoSign {
    /// 官方只写「长度」，没写单位，网页示例用的是 JavaScript 的 `length`，也就是 UTF-16 码元。
    /// 5,000 字符的上限也用它：几种数法里它最大，不会放过超长的。
    static func length(_ text: String) -> Int { text.utf16.count }

    /// 超过 20 就取前 10 + 长度 + 后 10。
    static func input(_ text: String) -> String {
        let units = Array(text.utf16)
        return units.count > 20 ? decode(units.prefix(10)) + "\(units.count)" + decode(units.suffix(10)) : text
    }
    /// 表情占两个码元，可能正好从中间切开。剩下的半个写成「?」，与 Java 把它编码成 UTF-8 的结果相同；对方怎么算没有文档，待真实联调。
    private static func decode(_ units: ArraySlice<UInt16>) -> String {
        var units = Array(units)
        if let last = units.last, UTF16.isLeadSurrogate(last) { units[units.count - 1] = 0x3F }
        if let first = units.first, UTF16.isTrailSurrogate(first) { units[0] = 0x3F }
        return String(decoding: units, as: UTF16.self)
    }
    static func sign(_ text: String, account: String, secret: String, salt: String, time: String) -> String {
        SHA256.hash(data: Data((account + input(text) + salt + time + secret).utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
