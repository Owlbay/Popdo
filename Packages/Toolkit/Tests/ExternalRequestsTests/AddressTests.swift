import Contracts
@testable import ExternalRequests
import Foundation
import Testing

@Suite struct 服务地址 {
    private func error(_ text: String) -> ExternalError? { do { _ = try ServiceEndpoint(text); return nil } catch { return error } }

    @Test func 远端只能用HTTPS_本机可以用HTTP() throws {
        let remote = try ServiceEndpoint(" https://API.Example.invalid:443/v1/ ")
        #expect(remote.host == "api.example.invalid" && !remote.isLoopback && remote.origin == "https://api.example.invalid")
        #expect(try ServiceEndpoint("https://a.invalid:8443").host == "a.invalid:8443")
        for text in ["http://127.0.0.1:11434", "http://localhost:8080/v1", "http://[::1]:8080", "http://127.8.9.1"] { #expect(try ServiceEndpoint(text).isLoopback, "\(text)") }
        for text in ["http://api.example.invalid", "http://192.168.1.2:8080", "http://0.0.0.0:8080"] { #expect(error(text) == .insecureAddress, "\(text)") }
    }
    @Test func 冒充本机的写法一律当远端() {
        for text in ["http://127.0.0.1.evil.invalid", "http://localhost.evil.invalid", "http://127.1", "http://2130706433", "http://0x7f000001", "http://localhost."] {
            #expect(error(text) != nil, "\(text)")
        }
    }
    @Test func 带账号_查询_片段或别的协议都不收() {
        for text in ["https://user:pw@a.invalid", "https://127.0.0.1@a.invalid", "http://127.0.0.1@evil.invalid", "https://a.invalid?x=1", "https://a.invalid#x",
                     "file:///etc/hosts", "ftp://a.invalid", "a.invalid", "https://", ""] { #expect(error(text) == .badAddress, "\(text)") }
    }
    @Test func 形近的国际化域名显示成编码后的样子() throws {
        #expect(try ServiceEndpoint("https://аpi.deepl.com").host.hasPrefix("xn--"))   // 第一个字母是西里尔文
    }
    @Test func 路径接在地址后面_出不了这个主机() throws {
        let base = try ServiceEndpoint("https://a.invalid/v1/")
        #expect(try base.url(path: "chat/completions", query: []).absoluteString == "https://a.invalid/v1/chat/completions")
        #expect(try base.url(path: "", query: []).absoluteString == "https://a.invalid/v1/")
        #expect(try base.url(path: "//evil.invalid/x", query: []).absoluteString == "https://a.invalid/v1/evil.invalid/x")
        #expect(try base.url(path: "a?b#c", query: [URLQueryItem(name: "q", value: "1+1&x")]).absoluteString == "https://a.invalid/v1/a%3Fb%23c?q=1%2B1%26x")
        #expect(throws: ExternalError.malformed) { try base.url(path: "../admin", query: []) }
    }
    @Test func 密钥打印和转储都看不到() {
        let secret = Secret("sk-机密")
        var dumped = ""
        dump(secret, to: &dumped)
        for text in ["\(secret)", String(reflecting: secret), dumped, "\([secret])"] { #expect(!text.contains("sk-"), "\(text)") }
    }
}

@Suite struct 事件流 {
    @Test func 断在任意字节都能拼回来() {
        let bytes = Data("data: 权限\r\n\r\n: 注释\n\ndata:不足\ndata: 二\n\n".utf8)
        for size in 1...bytes.count {
            var events = ServerEvents(), found: [String] = [], rest = bytes
            while !rest.isEmpty { found += events.receive(Data(rest.prefix(size))); rest = Data(rest.dropFirst(size)) }
            #expect(found == ["权限", "不足\n二"], "每段 \(size) 字节")
        }
    }
}

@Suite struct 失败文字 {
    @Test func 照画板的说法() {
        func text(_ error: ExternalError, _ name: String = "DeepL") -> String { error.text(service: name, purpose: .translate) }
        #expect(text(.unauthorized) == "DeepL 不接受这个密钥" && text(.rateLimited) == "DeepL 请求太频繁" && text(.quotaExceeded) == "DeepL 额度用完了")
        #expect(text(.insufficientBalance, "本机模型") == "本机模型余额不足" && ExternalError(status: 402) == .insufficientBalance && ExternalError(status: 429) == .rateLimited)
        #expect(text(.server(503)) == "DeepL 出错（503）" && text(.offline) == "没有网络" && text(.unreachable, "本机模型") == "本机模型连不上")
        #expect(text(.forbidden) == "账户没开通文本翻译" && text(.systemOnly) == "已设为只用系统自带" && text(.insecureAddress) == "不是本机地址，要用 https")
        #expect(text(.noReply(mayCharge: true)) == "没收到结果，可能已计费" && text(.noReply(mayCharge: false)) == "没收到完整结果，服务可能已处理过")
    }
    @Test func 有道的那一格英文叫AppSecret_报错也这么叫() async {
        #expect(ExternalError.unauthorized.text(service: "有道", purpose: .translate, hasAppSecret: true) == "有道不接受这个密钥")
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            #expect(ExternalError.unauthorized.text(service: "Youdao", purpose: .translate, hasAppSecret: true) == "Youdao didn’t accept this app secret")
            #expect(ExternalError.unauthorized.text(service: "DeepL", purpose: .translate) == "DeepL didn’t accept this API key")
        }
    }
    @Test func 分两行写的由错误自己给_合起来就是那一句() {
        let twoLines = [ExternalError.noReply(mayCharge: true), .noReply(mayCharge: false)].map { $0.lines(service: "DeepL", purpose: .transcribe) }
        #expect(twoLines.map(\.title) == ["没收到结果", "没收到完整结果"] && twoLines.map(\.detail) == ["可能已计费", "服务可能已处理过"])
        for error in [ExternalError.noReply(mayCharge: true), .noReply(mayCharge: false), .unauthorized, .redirected, .server(503), .forbidden, .rejected("甲，乙"), .unsuitable(.noModel)] {
            let lines = error.lines(service: "DeepL", purpose: .transcribe)
            #expect([lines.title, lines.detail].compactMap(\.self).joined(separator: "，") == error.text(service: "DeepL", purpose: .transcribe))
            if case .noReply = error {} else { #expect(lines.detail == nil, "句子里有逗号的也不拆") }
        }
    }
    @Test func 做不了的原因存代号_旧版存的句子认得_认不出的原样() throws {
        func read(_ stored: String) throws -> UnsuitableReason { try JSONDecoder().decode([UnsuitableReason].self, from: try JSONEncoder().encode([stored]))[0] }
        for (reason, code, text) in [(UnsuitableReason.noImages, "noImages", "不收图片"), (.sampleUnread, "sampleUnread", "认不出样图"), (.noModel, "noModel", "没有选模型"), (.other("图太大"), "图太大", "图太大")] {
            #expect(try String(decoding: JSONEncoder().encode([reason]), as: UTF8.self) == "[\"\(code)\"]")
            #expect(try read(code) == reason && read(text) == reason && reason.text == text)
            #expect(ExternalError.unsuitable(reason).text(service: "DeepL", purpose: .ocr) == text)
        }
    }
    @Test func 系统网络错误只留类别() {
        let url = URL(string: "https://a.invalid/secret")!
        func map(_ code: URLError.Code) -> ExternalError { ExternalError(URLError(code, userInfo: [NSURLErrorFailingURLErrorKey: url]), mayCharge: true) }
        #expect(map(.notConnectedToInternet) == .offline && map(.cannotConnectToHost) == .unreachable && map(.serverCertificateUntrusted) == .unreachable)
        #expect(map(.timedOut) == .noReply(mayCharge: true) && map(.networkConnectionLost) == .noReply(mayCharge: true) && map(.cancelled) == .cancelled)
        #expect(ExternalError(ExternalError.noReply(mayCharge: false), mayCharge: true) == .noReply(mayCharge: true))
    }
}
