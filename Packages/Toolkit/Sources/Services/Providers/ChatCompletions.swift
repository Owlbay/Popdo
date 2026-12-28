import ExternalRequests
import Foundation
import Words

extension ServiceEndpoint {
    /// 模型接口的路径。地址只写到主机时补上 `v1/`，自带路径的照原样接在后面。
    public func modelPath(_ tail: String) -> String { url.path().split(separator: "/").isEmpty ? "v1/" + tail : tail }
}

/// Chat Completions 的请求与返回，OCR 与翻译共用。只发一条指令加一份内容，不带工具、历史或附加参数。
public struct ChatCompletions: ExternalAdapter {
    public struct Input: Sendable, Equatable {
        /// 原样发出，也原样写在确认框的「指令」一行。
        public var instruction: String
        /// 文字，或 PNG 图片。
        public var content: ReviewContent
        /// 要不要分段返回。对方不理会、一次给全时照样读得出来。
        public var streams: Bool
        public init(instruction: String, content: ReviewContent, streams: Bool = false) {
            self.instruction = instruction; self.content = content; self.streams = streams
        }
    }
    /// 发的是不是图片。返回的错误里只有它为真时才可能判成「不收图片」。
    private let sendsImage: Bool
    public init(sendsImage: Bool = false) { self.sendsImage = sendsImage }

    public func draft(_ input: Input, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        guard let model = service.model, !model.isEmpty else { throw .unsuitable(.noModel) }
        let messages: [Message]
        switch input.content {
        // 原文单独一条，指令里的话和原文里的话对方分得开。
        case .text(let text) where !sendsImage: messages = [Message(role: "system", content: .text(input.instruction)), Message(role: "user", content: .text(text))]
        case .image(let png) where sendsImage: messages = [Message(role: "user", content: .parts([.init(text: input.instruction), .init(png: png)]))]
        default: throw .malformed
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let body = try? encoder.encode(Body(model: model, stream: input.streams, messages: messages)) else { throw .malformed }
        return RequestDraft(path: service.endpoint.modelPath("chat/completions"), body: .data(body, contentType: "application/json"),
                            content: input.content, details: [ReviewRow(tr("指令"), input.instruction)],
                            fee: service.endpoint.isLoopback ? .byService : .metered)
    }
    public func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication {
        .bearer(secret)
    }
    public func reader() -> ChatReader { ChatReader() }
    /// 正文里会有模型名和对方回显的原文，所以只认整句说「不支持图片输入」的；其余一律按状态码，宁可认不出。
    public func failure(status: Int, body: Data) -> ExternalError {
        let text = String(decoding: body, as: UTF8.self)
        if sendsImage, [400, 404, 415, 422].contains(status), Self.refusals.contains(where: { text.contains($0) }) {
            return .unsuitable(.noImages)
        }
        return ExternalError(status: status)
    }

    /// 句子要在这里收住：后面还有「size」「generation」或接着 `-7b` 的，说的是别的事。
    private static var refusals: [Regex<Substring>] {
        [/(?i)(?:does not|doesn't|do not|don't) (?:support|accept) (?:images?|vision|multi-?modal)(?: (?:inputs?|content))?(?=\s*(?:$|[.;!"'\\]\W|[.;!"'\\]$))/,
         /(?i)(?:image_url|image inputs?)[`'"\\]* (?:is|are) (?:not|only) supported(?= (?:by|for|with) [^.]{0,40}models?\b|\s*(?:$|[.;!"'\\]))/,
         /(?i)unknown variant \W{0,3}image_url/,
         /(?i)(?:is|are) not (?:a )?multi-?modal(?: models?)?(?=\s*(?:$|[.;!"'\\]\W|[.;!"'\\]$))/,
         /(?i)no endpoints found that support image input/,
         /(?i)at most 0 image/]
    }

    private struct Body: Encodable { var model: String, stream: Bool, messages: [Message] }
    private struct Message: Encodable {
        enum Content: Encodable {
            case text(String), parts([Part])
            func encode(to encoder: any Encoder) throws {
                var box = encoder.singleValueContainer()
                switch self { case .text(let text): try box.encode(text); case .parts(let parts): try box.encode(parts) }
            }
        }
        var role: String, content: Content
    }
    private struct Part: Encodable {
        struct Image: Encodable { var url: String }
        var type: String, text: String?, image_url: Image?
        init(text: String) { type = "text"; self.text = text }
        init(png: Data) { type = "image_url"; image_url = Image(url: "data:image/png;base64," + png.base64EncodedString()) }
    }
}
extension Authentication {
    /// `Authorization: Bearer`。没有密钥就什么都不加。
    public static func bearer(_ secret: Secret?) -> Authentication { Authentication(headers: secret.map { ["Authorization": "Bearer \($0.value)"] } ?? [:]) }
}

public struct ChatReply: Sendable, Equatable {
    /// 到此为止的整份文字。
    public var text = ""
    /// 对方确实是分段返回的。
    public var isStreamed = false
    /// 对方说到长度上限就停了，后面还有没说完的。
    public var isCut = false
    public init(text: String = "", isStreamed: Bool = false, isCut: Bool = false) { self.text = text; self.isStreamed = isStreamed; self.isCut = isCut }
}
/// 分段与一次给全都认得，以收到的第一个字符为准。
public struct ChatReader: ResponseReader {
    private struct Chunk: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { var content: String?, tool_calls: [Anything]? }
            var delta: Message?, message: Message?, finish_reason: String?
        }
        struct Anything: Decodable { init(from decoder: any Decoder) {} }
        var choices: [Choice]?, error: Anything?
    }
    private var events = ServerEvents(), whole = Data(), isStream: Bool?, hasEvent = false, isDone = false, reply = ChatReply()
    public init() {}

    public mutating func receive(_ data: Data) throws(ExternalError) -> ChatReply? {
        if isStream == true { return try take(events.receive(data)) }
        whole += data
        guard isStream == nil, let first = whole.first(where: { !" \t\r\n".utf8.contains($0) }) else { return nil }
        isStream = first != UInt8(ascii: "{")
        guard isStream == true else { return nil }
        defer { whole = Data() }
        return try take(events.receive(whole))
    }
    public mutating func finish() throws(ExternalError) -> ChatReply {
        guard isStream == true else {
            guard let choice = try decode(whole).choices?.first, let text = choice.message?.content else { throw .badResponse }
            return ChatReply(text: text, isCut: choice.finish_reason == "length")
        }
        var rest = events.receive(Data("\n\n".utf8))   // 有的服务最后一条后面不留空行
        // 解不开的是断在半行的，不是格式不对。收没收完只看结束标记。
        if let last = rest.last, last != "[DONE]", (try? JSONDecoder().decode(Chunk.self, from: Data(last.utf8))) == nil { hasEvent = true; rest.removeLast() }
        _ = try take(rest)
        guard hasEvent else { throw .badResponse }
        guard isDone else { throw .noReply(mayCharge: false) }
        return reply
    }
    private mutating func take(_ events: [String]) throws(ExternalError) -> ChatReply? {
        let before = reply.text
        for event in events {
            hasEvent = true; reply.isStreamed = true
            if event == "[DONE]" { isDone = true; continue }
            let chunk = try decode(Data(event.utf8))
            guard let choice = chunk.choices?.first else { continue }   // 只报用量的那一条
            reply.text += choice.delta?.content ?? ""
            if let reason = choice.finish_reason { isDone = true; reply.isCut = reason == "length" }
        }
        return reply.text == before ? nil : reply
    }
    /// 对方中途报错算没收完；要调用工具一律不理会（LLM-01）。
    private func decode(_ data: Data) throws(ExternalError) -> Chunk {
        guard let chunk = try? JSONDecoder().decode(Chunk.self, from: data) else { throw .badResponse }
        if chunk.error != nil { throw .noReply(mayCharge: false) }
        if chunk.choices?.first.map({ $0.delta?.tool_calls?.isEmpty == false || $0.message?.tool_calls?.isEmpty == false }) == true { throw .badResponse }
        return chunk
    }
}
