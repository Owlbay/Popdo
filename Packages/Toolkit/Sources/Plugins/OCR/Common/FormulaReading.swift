import Contracts

/// 认公式的引擎，加上它要另外下载的模型。只下载、核对、存放，不弹窗也不提示。
@MainActor public protocol FormulaReading: AnyObject {
    /// `model` 变了以后可能换成新的一个，每次用时现取。
    var engine: any OcrEngine { get }
    var model: FormulaModelState { get }
    /// `model` 变了。
    var changes: ChangeSignal { get }
    /// 要下载多少字节。
    var downloadSize: Int { get }
    /// 核对磁盘上的那份。返回能不能用；不能用的已经删掉。正在下载时返回否，不影响下载。
    func check() async -> Bool
    /// 下载、核对、放好、加载一次。Task 取消即停，抛错或取消都不留文件。已在下载时抛 `.busy`。
    func download() async throws(FormulaModelFailure)
}

public enum FormulaModelState: Equatable, Sendable {
    case missing
    /// 到 100 以后还要核对、加载，做完才是 `ready`。
    case downloading(percent: Int)
    case ready
}

public enum FormulaModelFailure: Error, Equatable, Sendable {
    /// 没有网络，或中途断了。
    case offline
    /// 磁盘不够，附给人看的一句话。
    case noSpace(String)
    /// 大小或 SHA-256 不对。
    case rejected
    /// 其余：连不上 GitHub、附件不在、写不进去。
    case unavailable
    case busy, cancelled
}
