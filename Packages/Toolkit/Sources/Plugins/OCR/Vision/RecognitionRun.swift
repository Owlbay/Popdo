import Contracts
import CoreGraphics
import OCRCommon

/// 每次识别都从这里走：记账、过期检查和长图的进度只写一遍。
@MainActor final class OcrRuns {
    /// 三块以上才算长图，值得报进度。
    static let long = 3
    private let owner: Owner
    /// `activities` 变了。
    var onChange: () -> Void = {}
    private var parts: [Int: (done: Int, total: Int)] = [:], works: [Int: Task<Result<Recognition, OcrFailure>, Never>] = [:]
    private var count = 0

    init(owner: Owner) { self.owner = owner }

    /// - Parameter progress: 在主线程，结束之后不再调用。
    func recognize(_ image: ImageRef, region: CGRect? = nil, with engine: any OcrEngine, following version: ContentVersion,
                   progress: @escaping (_ done: Int, _ total: Int) -> Void = { _, _ in }) async -> Result<Recognition, OcrFailure> {
        count += 1
        let id = count
        parts[id] = (0, 0)
        defer { works[id] = nil; if parts.removeValue(forKey: id)!.total >= Self.long { onChange() } }
        let report: @MainActor @Sendable (Int, Int) -> Void = { [weak self] done, total in
            // 各块从不同线程报来，次序可能颠倒。
            guard let self, let old = parts[id], done >= old.done, (done, total) != old else { return }
            parts[id] = (done, total)
            progress(done, total)
            if total >= Self.long { onChange() }
        }
        // 单独放进一个任务，「正在运行」页才停得了它；调用方自己取消照样传进来。
        let work = Task { [owner] () -> Result<Recognition, OcrFailure> in
            do throws(ActionError) {
                return try await owner.run(Wording.title, following: version, work: {
                    do throws(OcrFailure) {
                        return Result<Recognition, OcrFailure>.success(try await engine.recognize(image, region: region, following: version) { done, total in Task { @MainActor in report(done, total) } })
                    } catch { return .failure(error) }
                }, commit: { $0 })
            } catch { return .failure(error == .stale ? .stale : .cancelled) }
        }
        works[id] = work
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
    private var long: [Int: (done: Int, total: Int)] { parts.filter { $0.value.total >= Self.long } }
    /// 停掉「正在运行」页上列着的那些。各自的调用方当作用户取消，不提示。
    func cancelLong() { for id in long.keys { works[id]?.cancel() } }

    /// 同时认几张长图时并成一行：行上只有一个「取消」，按下去停的就是这一行说的全部。
    var activities: [Activity] {
        let done = long.values.reduce(0) { $0 + $1.done }, total = long.values.reduce(0) { $0 + $1.total }
        guard total > 0 else { return [] }
        return [Activity(id: "recognize", title: Wording.title, symbol: "text.viewfinder", detail: Wording.parts(done, total),
                         fraction: Double(done) / Double(total), state: .running, control: OcrID.stop)]
    }
}
