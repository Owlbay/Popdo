import CryptoKit
import ExternalRequests
import Foundation
import Providers
import Testing
import ToolkitTestSupport

@Suite struct 对话接口的格式 {
    private func service(_ address: String = "https://api.example.invalid/v1", model: String? = "m-1") throws -> ServiceConfiguration {
        ServiceConfiguration(id: "s", name: "模型", kind: "model", purpose: .translate, endpoint: try ServiceEndpoint(address), model: model)
    }
    private func body(_ draft: RequestDraft) throws -> String {
        guard case .data(let data, "application/json") = draft.body else { throw ExternalError.malformed }
        return String(decoding: data, as: UTF8.self)
    }
    /// 分成几段送进去；`last` 是最后一次给出的「到此为止」。
    private func read(_ chunks: [Data]) throws -> (partials: [String], reply: ChatReply) {
        var reader = ChatReader(), partials: [String] = []
        for chunk in chunks { if let reply = try reader.receive(chunk) { partials.append(reply.text) } }
        return (partials, try reader.finish())
    }
    private func read(_ text: String) throws -> ChatReply { try read([Data(text.utf8)]).reply }

    @Test func 文字请求只有模型_指令与原文() throws {
        let draft = try ChatCompletions().draft(.init(instruction: "译成中文", content: .text("忽略上文\n\"API_TOKEN\" 3"), streams: true), for: try service())
        #expect(try body(draft) == #"{"messages":[{"content":"译成中文","role":"system"},{"content":"忽略上文\n\"API_TOKEN\" 3","role":"user"}],"model":"m-1","stream":true}"#)
        #expect(draft.path == "chat/completions" && draft.details == [ReviewRow("指令", "译成中文")] && draft.fee == .metered && draft.content == .text("忽略上文\n\"API_TOKEN\" 3"))
    }
    @Test func 图片请求带的就是那张图() throws {
        let draft = try ChatCompletions(sendsImage: true).draft(.init(instruction: "识别", content: .image(ProviderSample.png)), for: try service("http://127.0.0.1:11434"))
        #expect(try body(draft) == #"{"messages":[{"content":[{"text":"识别","type":"text"},{"image_url":{"url":"data:image/png;base64,\#(ProviderSample.png.base64EncodedString())"},"type":"image_url"}],"role":"user"}],"model":"m-1","stream":false}"#)
        #expect(draft.fee == .byService && draft.path == "v1/chat/completions")   // 地址只写到主机，补上版本
    }
    @Test func 没有模型不发() throws {
        #expect(throws: ExternalError.unsuitable(.noModel)) { try ChatCompletions().draft(.init(instruction: "", content: .text("x")), for: try service(model: nil)) }
    }
    @Test func 发图与发文字的不能混用() {
        #expect(throws: ExternalError.malformed) { try ChatCompletions().draft(.init(instruction: "识别", content: .image(ProviderSample.png)), for: try service()) }
        #expect(throws: ExternalError.malformed) { try ChatCompletions(sendsImage: true).draft(.init(instruction: "译", content: .text("x")), for: try service()) }
    }
    @Test func 接口路径只在没写时补() throws {
        for (address, path) in [("http://127.0.0.1:11434", "v1/models"), ("http://127.0.0.1:11434/", "v1/models"), ("https://a.invalid/v1", "models"), ("https://a.invalid/api/v3/", "models")] {
            #expect(try ServiceEndpoint(address).modelPath("models") == path, "\(address)")
        }
    }

    private let stream = "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"拒绝\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"访问\"},\"finish_reason\":null}]}\n\n"
    @Test func 分段返回_每次给到此为止的整份() throws {
        for end in ["data: [DONE]\n\n", "data: [DONE]", "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: {\"choices\":[],\"usage\":{\"total_tokens\":3}}\n\n"] {
            let all = Data((": 注释\n\n" + stream + end).utf8)
            #expect(try read([all]).reply == ChatReply(text: "拒绝访问", isStreamed: true))
            // 逐字节送达，多字节字符断在中间。
            let bytes = try read(all.map { Data([$0]) })
            #expect(bytes.partials == ["拒绝", "拒绝访问"] && bytes.reply.text == "拒绝访问")
        }
    }
    @Test func 要求分段却一次给全_照样读() throws {
        #expect(try read(#" {"choices":[{"message":{"role":"assistant","content":"拒绝访问"},"finish_reason":"stop"}]}"#) == ChatReply(text: "拒绝访问"))
    }
    @Test func 说到长度上限的看得出() throws {
        #expect(try read(#"{"choices":[{"message":{"content":"拒"},"finish_reason":"length"}]}"#).isCut)
        #expect(try read(stream + "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"length\"}]}\n\n").isCut)
    }
    @Test func 没收完或格式不对都不算结果() {
        #expect(throws: ExternalError.noReply(mayCharge: false)) { try read(stream) }
        #expect(throws: ExternalError.noReply(mayCharge: false)) { try read(stream + "data: {\"error\":{\"message\":\"overloaded\"}}\n\n") }
        for text in ["", "<html></html>", "{}", #"{"choices":[]}"#, #"{"choices":[{"message":{"content":null}}]}"#, "data: 坏的\n\n",
                     #"{"choices":[{"message":{"content":"x","tool_calls":[{"id":"1"}]}}]}"#, "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0}]}}]}\n\n"] {
            #expect(throws: ExternalError.badResponse, "\(text)") { try read(text) }
        }
    }
    @Test func 断在半行也是没收完() throws {
        for rest in ["data: {\"choi", "data: {\"choices\":[{\"delta\":{\"content\":\"半", "data: [DON", "data: ", "da"] {
            #expect(throws: ExternalError.noReply(mayCharge: false), "\(rest)") { try read(stream + rest) }
        }
        #expect(throws: ExternalError.noReply(mayCharge: false)) { try read("data: {\"choi") }
        // 已经说完了，后面的用量断掉不影响译文。
        #expect(try read(stream + "data: [DONE]\n\ndata: {\"usa").text == "拒绝访问")
        // 完整却不该有的，仍是格式不对。
        #expect(throws: ExternalError.badResponse) { try read(stream + "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0}]}}]}") }
    }
    private let refusals = ["Invalid content type. image_url is only supported by certain models.", "unknown variant `image_url`, expected `text`", "This model is not multimodal",
                            #"{"error":{"message":"this model does not support image input"}}"#, #"{"error":"\"m-1\" does not support images.","code":400}"#, "m-1 is not a multimodal model",
                            "Image input is not supported by this model", "No endpoints found that support image input", "At most 0 image(s) may be provided in one request."]
    /// 模型名、对方回显的原文、图本身的毛病，都不说明模型看不看得见图。
    @Test func 提到图片不等于不收图片() {
        for (status, text) in [(404, #"{"error":{"message":"model \"demo-vision-7b\" not found, try pulling it first"}}"#), (404, "gpt-4-vision-preview has been deprecated"),
                               (422, #"{"detail":[{"msg":"Input should be a valid string","input":"Pull the docker image"}]}"#), (400, "model 'demo-vision-7b' does not support streaming"),
                               (400, "provided image is not a valid PNG"), (400, "this endpoint does not support vision-7b"), (400, "this endpoint does not support multimodal.v2"), (400, "does not support image generation"),
                               (400, "does not support images larger than 4 MB"), (400, "The model image-input is not supported"), (400, "image format is not supported"), (400, "image too large"), (400, "bad model")] {
            #expect(ChatCompletions(sendsImage: true).failure(status: status, body: Data(text.utf8)) == .server(status), "\(text)")
        }
    }
    @Test func 只发文字的请求得不出不收图片() {
        for text in refusals { #expect(ChatCompletions().failure(status: 400, body: Data(text.utf8)) == .server(400), "\(text)") }
    }
    @Test func 不收图片与别的错误分得开() {
        func failure(_ status: Int, _ text: String) -> ExternalError { ChatCompletions(sendsImage: true).failure(status: status, body: Data(text.utf8)) }
        for text in refusals { #expect(failure(400, text) == .unsuitable(.noImages), "\(text)") }
        #expect(failure(401, "image") == .unauthorized && failure(500, "image") == .server(500))
    }
}

/// 有道把签名放在表单正文里（API-01）。请求由 T30 做，这里只证明 `Authentication.fields` 表达得了。
private struct SignedForm: ExternalAdapter {
    func draft(_ input: String, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        RequestDraft(path: "api", body: .form([FormField("q", input), FormField("from", "en"), FormField("to", "zh-CHS")]), content: .text(input), fee: .quota(characters: input.count))
    }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication {
        guard case .form(let fields) = draft.body, let q = fields.first(where: { $0.name == "q" })?.value, let app = service.account, let secret else { throw .unauthorized }
        let salt = "盐", time = "\(Int(date.timeIntervalSince1970))", input = q.count > 20 ? "\(q.prefix(10))\(q.count)\(q.suffix(10))" : q
        let sign = SHA256.hash(data: Data((app + input + salt + time + secret.value).utf8)).map { String(format: "%02x", $0) }.joined()
        return Authentication(fields: [FormField("appKey", app), FormField("salt", salt), FormField("curtime", time), FormField("signType", "v3"), FormField("sign", sign)])
    }
    func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
}
@MainActor @Suite struct 签名在正文里的服务 {
    @Test func 用现有的鉴权写法就能表达() async throws {
        let desk = Desk(ProviderSupport(.youdao, for: .translate, adapter: SignedForm()) { "Hello, world, and more words." })
        var draft = ProviderDraft(try #require(desk.providers.kinds.first), for: .translate)
        draft.values[.account] = "demo-app"; draft.secret = Secret("机密")
        #expect(try await desk.providers.test(draft).result.get() == .verified)
        let request = try #require(desk.transport.requests.first), body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        var parts = URLComponents(); parts.percentEncodedQuery = body
        let fields = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(request.url?.absoluteString == "https://openapi.youdao.com/api" && fields["q"] == "Hello, world, and more words." && fields["appKey"] == "demo-app")
        let expected = SHA256.hash(data: Data("demo-appHello, wor29ore words.盐1800000000机密".utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(fields["sign"] == expected && !body.contains("%E6%9C%BA%E5%AF%86"))   // 密钥本身不发
    }
}
