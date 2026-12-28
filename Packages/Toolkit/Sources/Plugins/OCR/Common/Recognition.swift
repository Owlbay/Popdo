import Contracts
import CoreGraphics

public struct OcrLine: Sendable, Hashable, Identifiable {
    /// 本次结果内的序号，从 0 起。
    public let id: Int
    public var text: String
    /// 引擎原值，不换算、不跨引擎比较；没有就是 nil。
    public var confidence: Double?
    /// 原图像素，左上原点；没有就是 nil。
    public var frame: CGRect?
    /// 二维码的内容，不是画面上的字。
    public var isCode: Bool
    public init(id: Int, _ text: String, confidence: Double? = nil, frame: CGRect? = nil, isCode: Bool = false) {
        self.id = id; self.text = text; self.confidence = confidence; self.frame = frame; self.isCode = isCode
    }
    public var textLine: TextLine { TextLine(text, confidence: confidence, frame: frame) }
}

public struct Recognition: Sendable, Equatable {
    public enum Doubt: Sendable { case columns, seam, cut }
    public enum Order: Sendable, Equatable {
        case certain
        /// 多栏，接缝处没拼上，或对方说到长度上限就停了、后面还有字。
        case uncertain(Doubt)
        /// 引擎没给位置，没法判断。
        case unknown
    }
    /// 已按阅读顺序排好。
    public var lines: [OcrLine]
    public var order: Order
    public var engine: OcrEngineID
    /// 如 `vision.revision3`；外接是模型或部署名。
    public var engineVersion: String
    public var isOnDevice: Bool
    /// 识别的是图里哪一块；nil 即整张。
    public var region: CGRect?
    public init(lines: [OcrLine], order: Order, engine: OcrEngineID, engineVersion: String, isOnDevice: Bool, region: CGRect? = nil) {
        self.lines = lines; self.order = order; self.engine = engine; self.engineVersion = engineVersion
        self.isOnDevice = isOnDevice; self.region = region
    }
    public var content: Content { .lines(lines.map(\.textLine)) }
}
