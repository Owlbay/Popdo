/// 两个门槛。系统引擎的评分只有 0.3、0.5、1.0 三档，中英混排的行最高 0.5。
public enum OcrTuning {
    /// 取字免校对的门槛（QCK-06）。
    public static let quickTrust = 0.9
    /// 校对界面里低于它才标「可能认错」。
    public static let reviewMark = 0.5
}
/// 可以不经校对直接复制：有字、顺序确定、每行都有够高的评分，而且是在本机识别的。
public func isTrusted(_ result: Recognition) -> Bool {
    result.isOnDevice && result.order == .certain && !result.lines.isEmpty && result.lines.allSatisfy { ($0.confidence ?? 0) >= OcrTuning.quickTrust }
}
