import Contracts
import CoreGraphics
import Words

/// 结果提示。成功不提示；没做成的都在这里说清楚，宿主不再弹窗。
struct LayoutNotice: Equatable {
    enum Remedy {
        case exclude, restore, retry
        var title: String { switch self { case .exclude: tr("排除"); case .restore: tr("还原"); case .retry: tr("重试") } }
    }
    var title: String, isWarning = true, remedy: Remedy?
    /// 窗口已经改了，只是没完全照做：调用仍算成功。
    var isFailure = true

    /// 平时用询问窗问；宿主没给询问能力时退成提示。
    static var displayGone: String { tr("原来的屏幕已断开") }
    static var displayGoneTitle: String { tr(key: .init("display.gone", defaultValue: "原来的屏幕已断开", comment: "询问窗的标题，英文每个实词大写")) }
    static let noWindow = Self(title: tr("没有可移动的窗口"), isWarning: false)

    /// - Parameter canRestore: 有没有还原记录。
    init?(_ ending: LayoutReport.Ending, app: AppIdentity?, canRestore: Bool) {
        switch ending {
        case .done, .unchanged: return nil
        case .limited: self.init(title: tr("已达到窗口尺寸限制"), remedy: canRestore ? .restore : nil, isFailure: false)
        case .partlyRestored(let positionIsBack): self.init(title: positionIsBack ? tr("只还原了位置") : tr("没有完全还原"), remedy: .retry, isFailure: false)
        case .nothingToRestore: self.init(title: tr("没有可还原的布局"), isWarning: false)
        case .displayGone: self.init(title: Self.displayGone)
        case .sizeFixed: self.init(title: app.map { tr("「\($0.name)」窗口大小固定") } ?? tr("窗口大小固定"))
        case .immovable: self.init(title: app.map { tr("「\($0.name)」的窗口不能移动") } ?? tr("这个应用的窗口不能移动"), remedy: app?.bundleID == nil ? nil : .exclude)
        case .noWindow: self = .noWindow
        }
    }
    private init(title: String, isWarning: Bool = true, remedy: Remedy? = nil, isFailure: Bool = true) {
        self.title = title; self.isWarning = isWarning; self.remedy = remedy; self.isFailure = isFailure
    }

    /// 同一时刻只留最近一条。
    static let key = "windows.result"
    func notice(near frame: CGRect?) -> Notice {
        Notice(title: title, tone: isWarning ? .warning : .plain, place: frame.map(Notice.Place.near) ?? .pointer, button: remedy?.title, key: Self.key)
    }
}
