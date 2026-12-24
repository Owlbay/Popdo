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
    private var parts: [Int: (done: Int, total: Int)] = [:]
    private var count = 0

    init(owner: Owner) { self.owner = owner }

    /// - Parameter progress: 在主线程，结束之后不再调用。
    func recognize(_ image: ImageRef, region: CGRect? = nil, with engine: any OcrEngine, following version: ContentVersion,
                   progress: @escaping (_ done: Int, _ total: Int) -> Void = { _, _ in }) async -> Result<Recognition, OcrFailure> {
        count += 1
        let id = count
        parts[id] = (0, 0)
        defer { if parts.removeValue(forKey: id)!.total >= Self.long { onChange() } }
        let report: @MainActor @Sendable (Int, Int) -> Void = { [weak self] done, total in
            // 各块从不同线程报来，次序可能颠倒。
            guard let self, let old = parts[id], done >= old.done, (done, total) != old else { return }
            parts[id] = (done, total)
            progress(done, total)
            if total >= Self.long { onChange() }
        }
        do throws(ActionError) {
            return try await owner.run("识字", following: version, work: {
                do throws(OcrFailure) {
                    return Result<Recognition, OcrFailure>.success(try await engine.recognize(image, region: region, following: version) { done, total in Task { @MainActor in report(done, total) } })
                } catch { return .failure(error) }
            }, commit: { $0 })
        } catch { return .failure(error == .stale ? .stale : .cancelled) }
    }

    var activities: [Activity] {
        parts.filter { $0.value.total >= Self.long }.sorted { $0.key < $1.key }.map { id, part in
            Activity(id: "recognize.\(id)", title: Wording.title, symbol: "text.viewfinder", detail: Wording.parts(part.done, part.total),
                     fraction: Double(part.done) / Double(part.total), state: .running)
        }
    }
}
