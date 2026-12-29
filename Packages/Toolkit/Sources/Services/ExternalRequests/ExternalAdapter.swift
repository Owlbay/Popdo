import Contracts
import Foundation

/// 厂商适配器：把业务输入变成请求，把响应变成结果，仅此而已。
/// 它是纯数据，拿不到网络、钥匙串和日志；去哪里、发不发、发几次都由发送边界决定（CTL-07）。
public protocol ExternalAdapter: Sendable {
    associatedtype Input: Sendable
    associatedtype Reader: ResponseReader
    /// 确认框里看到的和最终发出的都来自这一份。同样的输入与配置必须得到同样的结果，发送前会重新生成一次来比对：
    /// JSON 用 `.sortedKeys`，multipart 的分界线由内容算出，时间与随机数留给 `authentication`。
    /// 超过厂商上限时在这里抛 `.unsuitable`，确认框不会出现。
    func draft(_ input: Input, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft
    /// 确认之后、发出之前调用一次。只能添加，不能覆盖 `draft` 里已有的项；时间戳、随机数、签名都在这里算。
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication
    /// 每次发送新建一个。
    func reader() -> Reader
    /// 非 2xx 的响应。`body` 至多 64 KB。
    func failure(status: Int, body: Data) -> ExternalError
}
extension ExternalAdapter {
    public func failure(status: Int, body: Data) -> ExternalError { ExternalError(status: status) }
}

public struct RequestDraft: Sendable, Equatable {
    public enum Method: String, Sendable { case get = "GET", post = "POST" }
    public var method: Method
    /// 接在配置的地址后面；空就是地址本身。
    public var path: String
    public var query: [URLQueryItem]
    /// 不含凭据，也不含 `Content-Type`。
    public var headers: [String: String]
    public var body: RequestBody
    /// 给用户看的实际内容。不填，或图片、录音不在 `body` 里，都不会弹确认框；列表请求不必填。
    /// 文字在请求里的写法各家不同，边界核对不了，适配器的测试要用 `URLRequest.carries` 核对。
    public var content: ReviewContent
    /// 确认框里地址、模型之后，费用之前的行，如「语言」「指令」。会影响结果的参数都要列出。
    public var details: [ReviewRow]
    public var fee: ServiceFee
    /// 这么久没有新数据就算没收到。
    public var timeout: Duration
    public init(_ method: Method = .post, path: String = "", query: [URLQueryItem] = [], headers: [String: String] = [:], body: RequestBody = .none,
                content: ReviewContent = .text(""), details: [ReviewRow] = [], fee: ServiceFee = .byService, timeout: Duration = .seconds(60)) {
        self.method = method; self.path = path; self.query = query; self.headers = headers; self.body = body
        self.content = content; self.details = details; self.fee = fee; self.timeout = timeout
    }
    /// 用户能看清要发的是什么。看不到，或看到的不是要发的那份，都等于盲签。
    var isReviewable: Bool {
        switch content {
        case .text(let text): text.contains { !$0.isWhitespace }
        case .image(let data): RequestSummary.pixels(data) != nil && body.carries(data)
        case .audio(let audio): body.carries(audio.data)
        }
    }
}
public enum RequestBody: Sendable, Equatable {
    case none
    case data(Data, contentType: String)
    /// `application/x-www-form-urlencoded`。只有这一种能在 `Authentication.fields` 里追加签名字段。
    case form([FormField])

    /// 带着这份数据：原始字节，或标准 base64（JSON 里的斜杠可以带转义）。
    func carries(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        let encoded = data.base64EncodedString()
        switch self {
        case .none: return false
        case .data(let body, _):
            return [data, Data(encoded.utf8), Data(encoded.replacing("/", with: "\\/").utf8)].contains { Self.find($0, in: body) }
        case .form(let fields): return fields.contains { Self.find(Data(encoded.utf8), in: Data($0.value.utf8)) }
        }
    }
    /// 图片有几十兆，`Data.range(of:)` 遇到重复内容会很慢。
    private static func find(_ part: Data, in whole: Data) -> Bool {
        whole.withUnsafeBytes { whole in part.withUnsafeBytes { memmem(whole.baseAddress!, whole.count, $0.baseAddress!, $0.count) != nil } }
    }
}
public struct FormField: Sendable, Equatable {
    public var name: String, value: String
    public init(_ name: String, _ value: String) { self.name = name; self.value = value }
}
public struct Authentication: Sendable {
    public var headers: [String: String]
    public var fields: [FormField]
    public init(headers: [String: String] = [:], fields: [FormField] = []) { self.headers = headers; self.fields = fields }
}

/// 边收边解。值类型，在后台使用。
public protocol ResponseReader: Sendable {
    associatedtype Output: Sendable
    /// 收到一段。能给出到此为止的结果就返回（整份，不是增量），不支持流式就返回 nil。
    mutating func receive(_ data: Data) throws(ExternalError) -> Output?
    /// 连接正常结束。流没有收到结束标记时抛 `.noReply`，不要当成完整结果。
    mutating func finish() throws(ExternalError) -> Output
}
/// 收全了再解。
public struct WholeResponse<Output: Sendable>: ResponseReader {
    private var data = Data()
    private let decode: @Sendable (Data) throws -> Output
    /// - Parameter decode: 抛 `ExternalError` 原样交出，抛别的错误一律算 `.badResponse`。
    public init(_ decode: @escaping @Sendable (Data) throws -> Output) { self.decode = decode }
    public mutating func receive(_ data: Data) throws(ExternalError) -> Output? { self.data += data; return nil }
    public mutating func finish() throws(ExternalError) -> Output {
        do { return try decode(data) } catch let error as ExternalError { throw error } catch { throw .badResponse }
    }
}
/// 把 `text/event-stream` 拆成一条条 `data`。多字节字符可能断在两段之间，所以按字节切行。
public struct ServerEvents: Sendable {
    private var pending = Data(), lines: [String] = []
    public init() {}
    public mutating func receive(_ data: Data) -> [String] {
        pending += data
        var events: [String] = []
        while let end = pending.firstIndex(of: 0x0A) {
            var line = String(decoding: pending[pending.startIndex..<end], as: UTF8.self)
            pending.removeSubrange(pending.startIndex...end)
            if line.hasSuffix("\r") { line.removeLast() }
            if line.hasPrefix("data:") {
                lines.append(String(line.dropFirst(line.hasPrefix("data: ") ? 6 : 5)))
            } else if line.isEmpty, !lines.isEmpty {
                events.append(lines.joined(separator: "\n"))
                lines = []
            }
        }
        return events
    }
}

/// 一次外接调用。值类型：发送时原样再给一次，任何一处与确认时不同都会被拒绝。
public struct ExternalCall<Adapter: ExternalAdapter>: Sendable {
    public enum Kind: Sendable { case business, test }
    public var adapter: Adapter
    public var input: Adapter.Input
    public var service: ServiceID
    /// 「仅本次切换」的模型；nil 用配置里的。
    public var model: String?
    /// 输入来自可继续修改的内容时传它的版本。改字、换语向都要 `advance()`，旧确认和在途结果随之作废。
    public var version: ContentVersion?
    /// 合成样本的测试（SVC-04）。与业务各自确认，互不通用。
    public var kind: Kind
    /// 确认框左下角的另一条路，如「重录」。
    public var alternative: String?
    /// 除服务配置外，还有什么变了就要重新询问，如模型翻译的指令。只存摘要，用来比对勾「不再询问」时的那一份；不要放随每次内容变化的东西。
    public var reviewKey: String
    public init(_ adapter: Adapter, input: Adapter.Input, service: ServiceID, model: String? = nil, following version: ContentVersion? = nil,
                kind: Kind = .business, alternative: String? = nil, reviewKey: String = "") {
        self.adapter = adapter; self.input = input; self.service = service; self.model = model
        self.version = version; self.kind = kind; self.alternative = alternative; self.reviewKey = reviewKey
    }
}
