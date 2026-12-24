import Contracts

/// 识别与校对，给框选取字用。由 OCRVision 实现。
@MainActor public protocol OcrDesk: AnyObject {
    /// 只用系统设备端引擎，不看外接首选（QCK-06）。图像仍归调用方。
    func recognizeOnDevice(_ image: ImageRef) async throws(ActionError) -> Recognition
    /// 打开校对窗口。图像从这里起归窗口，抛错时也已经放掉；带上已有结果就不重新识别。
    func openReview(_ image: ImageRef, origin: OcrOrigin, result: Recognition?) throws(ActionError)
}
/// 框选取字并复制。没有登记时那个动作不可用、不出现。
@MainActor public protocol QuickCopying: AnyObject {
    func run(_ call: Invocation, desk: any OcrDesk) async throws(ActionError) -> Content
}

/// 图从哪里来，写在校对窗口的标题旁边。
public enum OcrOrigin: Sendable, Equatable { case screenshot, clipboard, file(String), pin, editor, other }
