import Contracts

/// 识别与校对，给框选取字用。由 OCRVision 实现。
@MainActor public protocol OcrDesk: AnyObject {
    /// 只用系统设备端引擎，不看外接首选（QCK-06）。图像仍归调用方。
    /// - Parameter progress: （已完成块数，总块数）。在主线程，返回之后不再调用。
    func recognizeOnDevice(_ image: ImageRef, progress: @escaping (_ done: Int, _ total: Int) -> Void) async throws(ActionError) -> Recognition
    /// 打开校对窗口。图像从这里起归窗口，抛错时也已经放掉；带上已有结果就不重新识别。
    func openReview(_ image: ImageRef, origin: OcrOrigin, result: Recognition?) throws(ActionError)
}
/// 框选取字并复制。没有登记时那个动作不可用、不出现。
@MainActor public protocol QuickCopying: AnyObject {
    func run(_ call: Invocation, desk: any OcrDesk) async throws(ActionError) -> Content
    /// 正在框选时又触发了一次：把选区带回最前。
    func reveal()
    /// 停用时调用：结束从提示上重来的那一次，等它收好。`run` 由路由取消，不归这里管。
    func stop() async
}

/// 图从哪里来，写在校对窗口的标题旁边。
public enum OcrOrigin: Sendable, Equatable { case screenshot, clipboard, file(String), pin, editor, other }
