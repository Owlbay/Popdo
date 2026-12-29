import AppKit
import ImageIO
import Words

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
    public static let metered = ServiceFee(tr("按用量计费"), mayCharge: true)
    public static let byService = ServiceFee(tr("由服务决定"), mayCharge: false)
    public static func quota(characters: Int) -> ServiceFee { ServiceFee(tr("\(characters) 字符，计入免费额度"), mayCharge: true) }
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
    /// 勾选框「以后发给〈服务名〉不再询问」；nil 就没有这个框。
    public let remember: String?
    public var confirm: String { isTest ? tr("测试") : tr("发送") }

    init(_ draft: RequestDraft, service: ServiceConfiguration, isTest: Bool, alternative: String?, canRemember: Bool) {
        self.isTest = isTest; self.alternative = alternative
        content = draft.content
        hasModel = service.model != nil
        // 中文与西文之间空一格，别的语言由句子自己空。
        let name = (Words.language == .zhHans && service.name.first?.isASCII == true ? " " : "") + service.name
        title = if isTest { tr("测试\(name)？") } else {
            switch draft.content { case .text: tr("发送给\(name)？"); case .image: tr("发送图片给\(name)？"); case .audio: tr("发送录音给\(name)？") }
        }

        remember = canRemember ? tr("以后发给\(service.name.spacedInside)不再询问") : nil

        let host = service.endpoint.host
        var rows = [ReviewRow(tr("地址"), service.endpoint.isLoopback ? tr("\(host)，可能再转发到别处") : host)]
        if let model = service.model { rows.append(ReviewRow(tr("模型"), model)) }
        // 尺寸与大小从数据本身量出来；这份数据确实在请求里，弹框之前已经核对过。
        if case .image(let data) = draft.content {
            let size = Words.size(data.count)
            rows.append(ReviewRow(tr(key: .init("image.one", defaultValue: "图片", comment: "这一张图片，单数")), Self.pixels(data).map { tr("\($0)，\(size)") } ?? size))
        }
        rows += draft.details
        if case .audio(let audio) = draft.content { rows.append(ReviewRow(tr("大小"), Words.size(audio.data.count))) }
        rows.append(ReviewRow(tr("费用"), draft.fee.text))
        self.rows = rows
    }
    /// 解不开的图返回 nil。
    static func pixels(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(width) × \(height)"
    }
}

public enum ReviewChoice: Sendable {
    case confirm, cancel, alternative
    /// 勾着「以后…不再询问」点了发送。
    case confirmAndRemember
}
/// 显示确认框并等用户。Task 取消时收起并返回 `.cancel`。
@MainActor public protocol RequestReviewer: AnyObject {
    /// - Parameter window: 贴在它上面；nil 就单独居中。
    func ask(_ summary: RequestSummary, on window: NSWindow?) async -> ReviewChoice
}
