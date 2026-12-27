import Words

extension DeferralReason {
    /// 后台工作为什么停着，宿主各页与组件共用这一句。
    public var text: String {
        switch self {
        case .recording: tr("录屏结束后继续")
        case .longCapture: tr("长截图结束后继续")
        case .memory: tr("内存紧张，稍后继续")
        case .disk: tr("磁盘空间不足，稍后继续")
        case .thermal: tr("电脑发热，稍后继续")
        case .foreground: tr("正在处理别的，稍后继续")
        }
    }
}
