import Contracts

extension DeferralReason {
    /// 后台工作为什么停着，各页共用这一句。
    var text: String {
        switch self {
        case .recording: "录屏结束后继续"
        case .longCapture: "长截图结束后继续"
        case .memory: "内存紧张，稍后继续"
        case .disk: "磁盘空间不足，稍后继续"
        case .thermal: "电脑发热，稍后继续"
        case .foreground: "正在处理别的，稍后继续"
        }
    }
}
