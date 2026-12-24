import Contracts
import Selection

/// 截图识字的前半段：框选，松手即确认，取图，收起选区。
@MainActor enum RegionFlow {
    /// 返回的图归调用方。抛错时屏幕上不留选区。
    static func pick(from selection: any SelectionService) async throws(ActionError) -> ImageRef {
        let session = try await selection.begin(SelectionOptions(mode: .region, confirmsOnRelease: true))
        defer { session.close() }
        while true {
            _ = try await session.confirmed()
            do {
                let image = try await session.image()
                if Task.isCancelled { image.release(); throw ActionError.cancelled }
                return image
            } catch ActionError.stale {
                // 选中的东西刚刚没了，选区回到选择；要是断屏、锁屏，下一次等待会抛出来。
            } catch { throw error as? ActionError ?? .failed(.internalError, Wording.failed) }
        }
    }
}
