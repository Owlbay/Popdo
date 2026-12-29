import Contracts
import CoreGraphics

/// `system`，或外接的 `ext.<配置编号>`。
public struct OcrEngineID: Hashable, Sendable, Codable {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public static let system = Self("system")
}

public struct OcrEngineInfo: Sendable, Equatable {
    public var id: OcrEngineID
    /// 系统引擎叫「系统」，外接用配置名。
    public var title: String, symbol: String
    /// 只有系统引擎为真。回环地址的外接服务也为假：它可能再转发。
    public var isOnDevice: Bool
    /// 真：停在「还没发送」，用户点了才开始。
    public var needsConfirmation: Bool
    /// 假：结果是一整段文字，界面不出勾选、警告和定位框。
    public var givesLines: Bool
    /// 现在不能选它的原因，如「密钥无效」；能用就是 nil。
    public var problem: String?
    public init(id: OcrEngineID, title: String, symbol: String, isOnDevice: Bool, needsConfirmation: Bool, givesLines: Bool, problem: String? = nil) {
        self.id = id; self.title = title; self.symbol = symbol
        self.isOnDevice = isOnDevice; self.needsConfirmation = needsConfirmation; self.givesLines = givesLines; self.problem = problem
    }
}

/// 一张合成图进，识别结果出。评分、位置、顺序有就给，没有就留空，不补假值。
public protocol OcrEngine: Sendable {
    var info: OcrEngineInfo { get }
    /// 在后台调用，必须响应 Task 取消。
    /// - Parameters:
    ///   - region: 图内像素矩形，左上原点；nil 即整张。
    ///   - version: 图、范围、引擎合成的版本。外接请求据此拒绝过期的确认。
    ///   - progress: （已完成块数，总块数），可能来自任意线程。要确认的引擎在用户确认之后、发送之前报一次 (0, 1)，选区据此从让开的地方回来。
    func recognize(_ image: ImageRef, region: CGRect?, following version: ContentVersion,
                   progress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws(OcrFailure) -> Recognition
}

/// 外接引擎的来源。没有登记时界面只有「系统」。
@MainActor public protocol OcrEngineSource: AnyObject {
    /// 「只用系统自带」打开时为空。
    var engines: [any OcrEngine] { get }
    /// 「服务」页里 OCR 的首选；nil 即系统。
    var preferred: OcrEngineID? { get }
    var changes: ChangeSignal { get }
}

public enum OcrFailure: Error, Sendable, Equatable {
    case cancelled
    /// 上限由适配器给；对方退回时没说是多少就是 nil。
    case tooLarge(bytes: Int, limit: Int?)
    /// 这个引擎用不了，附它的名字。
    case unavailable(String)
    /// 图、范围或引擎已经变了。
    case stale
    /// 公共出口分好类的一句话。
    case service(String)
    case failed
}
