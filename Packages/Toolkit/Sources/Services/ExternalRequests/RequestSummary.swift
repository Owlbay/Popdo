import AppKit
import ImageIO

/// 将要发送的内容，确认框照原样显示。
public enum ReviewContent: Sendable, Equatable {
    case text(String)
    /// 编码后的图片，与请求里的是同一份数据。
    case image(Data)
    case audio(ReviewAudio)
}
public struct ReviewAudio: Sendable, Equatable {
    /// 请求里的那份录音，系统能直接播放的格式。
    public var data: Data
    public var seconds: Double
    /// 波形，0 到 1。
    public var levels: [Double]
    public init(data: Data, seconds: Double, levels: [Double]) { self.data = data; self.seconds = seconds; self.levels = levels }
}
public struct ReviewRow: Sendable, Equatable {
    public var title: String, value: String
    public init(_ title: String, _ value: String) { self.title = title; self.value = value }
}
public struct ServiceFee: Sendable, Equatable {
    public var text: String
    /// 没收到结果时要不要提醒可能已计费。
    public var mayCharge: Bool
    public init(_ text: String, mayCharge: Bool) { self.text = text; self.mayCharge = mayCharge }
    public static let metered = ServiceFee("按用量计费", mayCharge: true)
    public static let byService = ServiceFee("由服务决定", mayCharge: false)
    public static func quota(characters: Int) -> ServiceFee { ServiceFee("\(characters.formatted()) 字符，计入免费额度", mayCharge: true) }
}

/// 确认框的全部文字与内容。只由发送边界从最终请求生成，组件不能自己拼一份。
public struct RequestSummary: Sendable, Equatable {
    public let isTest: Bool
    public let title: String
    /// 有模型的是立方体，专用接口是服务器。
    public let hasModel: Bool
    public let content: ReviewContent
    public let rows: [ReviewRow]
    public let alternative: String?
    public var confirm: String { isTest ? "测试" : "发送" }

    init(_ draft: RequestDraft, service: ServiceConfiguration, isTest: Bool, alternative: String?) {
        self.isTest = isTest; self.alternative = alternative
        content = draft.content
        hasModel = service.model != nil
        let what = switch draft.content { case .text: ""; case .image: "图片"; case .audio: "录音" }
        let name = (service.name.first?.isASCII == true ? " " : "") + service.name
        title = isTest ? "测试\(name)？" : "发送\(what)给\(name)？"

        var rows = [ReviewRow("地址", service.endpoint.host + (service.endpoint.isLoopback ? "，可能再转发到别处" : ""))]
        if let model = service.model { rows.append(ReviewRow("模型", model)) }
        // 尺寸与大小从数据本身量出来；这份数据确实在请求里，弹框之前已经核对过。
        if case .image(let data) = draft.content { rows.append(ReviewRow("图片", (Self.pixels(data).map { "\($0)，" } ?? "") + Self.size(data))) }
        rows += draft.details
        if case .audio(let audio) = draft.content { rows.append(ReviewRow("大小", Self.size(audio.data))) }
        rows.append(ReviewRow("费用", draft.fee.text))
        self.rows = rows
    }
    /// 系统写成「kB」，画板是「KB」。
    private static func size(_ data: Data) -> String { data.count.formatted(.byteCount(style: .file)).replacingOccurrences(of: "kB", with: "KB") }
    /// 解不开的图返回 nil。
    static func pixels(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(width) × \(height)"
    }
}

public enum ReviewChoice: Sendable { case confirm, cancel, alternative }
/// 显示确认框并等用户。Task 取消时收起并返回 `.cancel`。
@MainActor public protocol RequestReviewer: AnyObject {
    /// - Parameter window: 贴在它上面；nil 就单独居中。
    func ask(_ summary: RequestSummary, on window: NSWindow?) async -> ReviewChoice
}
