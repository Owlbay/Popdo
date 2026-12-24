import CryptoKit
import ExternalRequests
import Foundation

/// 一个文件加几个文字字段的 `multipart/form-data` 正文。
enum Multipart {
    /// 分界线由内容算出：发送前会重新生成一遍来比对，用随机数就永远对不上。
    static func body(wav: Data, fields: [(name: String, value: String)]) -> RequestBody {
        var hash = SHA256()
        hash.update(data: wav)
        for field in fields { hash.update(data: Data("\(field.name)=\(field.value)\n".utf8)) }
        let boundary = hash.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
        var body = Data(capacity: wav.count + 1024)
        func put(_ text: String) { body.append(contentsOf: text.utf8) }
        // 文件名固定，不带路径、设备名与时间（MIC-04）。
        put("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(wav)
        for field in fields { put("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n\(field.value)") }
        put("\r\n--\(boundary)--\r\n")
        return .data(body, contentType: "multipart/form-data; boundary=\(boundary)")
    }
}
