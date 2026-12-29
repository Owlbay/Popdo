import CoreGraphics
import CoreVideo
import Foundation

/// 重活的种类，决定谁给谁让路：后台给其余三种让路，其余三种不会被系统暂缓。
public enum WorkKind: Sendable, Equatable {
    /// 初扫、重建、批量缩略图：没有人在等。
    case background
    /// 用户在等结果：查询、识别、转码、导出。
    case foreground
    /// 实时采集与写入，从开始采集到收尾完成，中途暂停也算。
    case longCapture, recording
}

/// 系统为什么让后台工作等着。只有固定这几种，界面文字由 App 映射。
public enum DeferralReason: Sendable, Equatable, CaseIterable { case recording, longCapture, memory, disk, thermal, foreground }

public enum WorkState: Sendable, Equatable {
    case running
    /// 用户按的暂停，只有用户能恢复。压力解除不改变它。
    case paused
    /// 系统暂缓，条件解除后自己接着做。
    case deferred(DeferralReason)
    case stopped
}

/// 一类重活在全应用合计能同时处理多少，两个上限先碰到哪个算哪个（LIT-03）。
public struct WorkLane: Hashable, Sendable {
    public let id: String
    public let maxItems: Int
    /// 按解码后实际字节算，不是文件大小。
    public let maxBytes: Int
    public init(_ id: String, maxItems: Int, maxBytes: Int = .max) { self.id = id; self.maxItems = maxItems; self.maxBytes = maxBytes }

    /// 等待编码的视频帧。
    public static let videoFrames = WorkLane("videoFrames", maxItems: 3, maxBytes: 96 << 20)
    public static let gifExport = WorkLane("gifExport", maxItems: 1)
    public static let longImage = WorkLane("longImage", maxItems: 2, maxBytes: 64 << 20)
    public static let textRecognition = WorkLane("textRecognition", maxItems: 4, maxBytes: 64 << 20)

    /// 单块能否进来。不能就先切小，再不行请用户缩小范围，不得自行降低分辨率。
    public func fits(_ bytes: Int) -> Bool { bytes <= maxBytes }
    /// 把长图按行切成放得下的块，相邻两块重叠 `overlap` 行；尽量切到能同时处理 `maxItems` 块。
    /// nil 表示切了也放不下，请用户缩小范围。
    public func split(rows: Int, bytesPerRow: Int, overlap: Int = 0) -> [Range<Int>]? {
        guard rows > 0, bytesPerRow > 0, overlap >= 0 else { return nil }
        let share = maxBytes / maxItems / bytesPerRow
        // 每块至少要有一半是新的行，否则越切越多。
        let height = share > overlap * 2 ? share : maxBytes / bytesPerRow
        if rows <= height { return [0..<rows] }
        guard height > overlap * 2 else { return nil }
        var blocks = [0..<height]
        while let last = blocks.last, last.upperBound < rows {
            let start = last.upperBound - overlap
            blocks.append(start..<min(start + height, rows))
        }
        return blocks
    }
}
extension CGImage {
    /// 解码后占的字节。只读尺寸，不触发解码。
    public var decodedBytes: Int { bytesPerRow * height }
}
extension CVPixelBuffer {
    public var decodedBytes: Int { CVPixelBufferGetDataSize(self) }
}

/// 后台退让与处理上限。每个组件拿到的是自己那一份，用量因此记在它名下。
@MainActor public protocol Workload: AnyObject, Sendable {
    /// 某件工作的 `state` 可能变了，请重新读取。增减缓存不会发。
    var changes: ChangeSignal { get }
    /// 登记一件重活，做完、放弃、停用时都要 `finish()`；没有登记就开工，后台工作不会给它让路。
    /// - Parameter purpose: 只写类别，不写用户内容或路径；会进入诊断。
    /// - Parameter folder: 后台工作往哪里写。填了才会在那里空间不足时暂缓。
    func begin(_ purpose: String, _ kind: WorkKind, writingTo folder: URL?) throws(ActionError) -> any WorkJob
    /// 登记一份丢了能重建的缓存，紧张时由系统丢弃没人在用的。**只登记能重建的**：
    /// 未保存的画布、导出中的文件、收藏、可恢复片段都不登记，也就不会被清掉（LIT-04）。
    /// - Parameter drop: 真正清掉内容。在后台线程执行，抛错则仍算在账上，下次再试。它可能正在进行，
    ///   所以要在原处（同一个文件、同一个变量）重建时，先等 `use()` 答复 nil，否则新内容会被它一起删掉。
    func cache(_ label: String, in storage: CacheStorage, bytes: Int, drop: @escaping @Sendable () throws -> Void) throws(ActionError) -> any CacheItem
    /// 用户在等的写入动笔前先问一次，录制等持续写入每段问一次。不够时先清同一个卷上的磁盘缓存，仍不够抛 `.failed(.diskFull, …)`：
    /// 停下这次写入、留住已有内容，让用户换位置或重试。
    /// - Parameter bytes: 接下来要写的量，含收尾要用的。
    nonisolated func ensureSpace(_ bytes: Int64, at folder: URL) async throws(ActionError)
}
extension Workload {
    public func begin(_ purpose: String, _ kind: WorkKind) throws(ActionError) -> any WorkJob { try begin(purpose, kind, writingTo: nil) }
}

/// 一件重活。可以在任意线程使用；没人持有时自动结束。
public protocol WorkJob: AnyObject, Sendable {
    var state: WorkState { get }
    /// 用户按了暂停、继续。处理中的那几块照常做完并交还，不再派发新的。
    @MainActor func pause()
    @MainActor func resume()
    /// 每派发一批之前调用。用户暂停或系统暂缓时停在这里，轮到时返回；不轮询。
    /// 已结束或 Task 被取消抛 `.cancelled`，立即抛，不等队列排空。停用后再调用立即抛 `.disabled`；
    /// 停用时已经在等的，由 `shutdown()` 里的 `finish()` 放行，同样抛 `.disabled`。
    func turn() async throws(ActionError)
    /// 等一个处理位，含 `turn()`。处理完、内存真正放掉之后 `release()`。
    /// 单块超过上限抛 `.failed(.image, …)`，可先用 `WorkLane.fits`、`split` 避开。
    func take(_ lane: WorkLane, bytes: Int) async throws(ActionError) -> Hold
    /// 立即答复，供采集回调使用。nil 表示积压已满：丢掉这一帧，后面的时间戳照旧。单帧超过上限同样抛错。
    func offer(_ lane: WorkLane, bytes: Int) throws(ActionError) -> Hold?
    /// 立即结束，可重复调用。等着的 `turn`、`take` 当场抛出；处理中的由各自的 `Hold` 交还。
    func finish()
}

public enum CacheStorage: Sendable {
    case memory
    /// 内容所在的文件夹。哪个卷缺空间就只清哪个卷上的。
    case disk(URL)
}
/// 一份可重建缓存。没人持有时等于 `forget()`。
public protocol CacheItem: AnyObject, Sendable {
    /// 正在显示或读取时持有返回值，期间不会被丢弃。nil 表示已经丢干净了，可以在原处重建并重新登记。
    /// 平时当场答复；正在丢时等它丢完，没丢成就照常给。
    nonisolated(nonsending) func use() async -> Hold?
    /// 不再由系统管理，不清内容。停用时调用。不等正在进行的丢弃，之后要在原处重建仍先问 `use()`。
    func forget()
}

/// 系统此刻紧不紧张。由 ResourcePressure 实现，只有 WorkBudget 使用，不发给组件。
@MainActor public protocol PressureSource: AnyObject, Sendable {
    /// 有订阅者时才准确。
    var tight: Set<Pressure> { get }
    /// `tight` 可能变了，或磁盘空间值得再看一次。有订阅者时才向系统监听，最后一个结束时撤掉。
    func observe(_ body: @escaping @MainActor () -> Void) -> Subscription
    /// 所在卷还能写多少字节，查不到返回 nil。任意线程可调用。
    /// - Parameter purgeable: 算上系统可以腾出来的，只用于用户在等的写入；较慢，不在主线程调用。
    nonisolated func freeSpace(at folder: URL, purgeable: Bool) -> Int64?
    /// 所在的卷，只用来比较是不是同一个，查不到返回 nil。任意线程可调用。
    nonisolated func volume(of folder: URL) -> String?
}
public enum Pressure: Sendable { case memory, thermal }

extension Capability where Service == any Workload { public static var workload: Self { Self("host.workload") } }
