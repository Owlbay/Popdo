import ApplicationServices

/// 这扇窗能不能动（WIN-04）。
enum Targeting {
    enum Verdict: Equatable, Sendable {
        case movable
        /// 能挪，但大小固定。
        case sizeFixed
        case immovable
        /// 不该动的：最小化、全屏、模态对话框、悬浮工具。当作没有窗口。
        case notAWindow
    }
    private static let floating: Set<String> = [kAXSystemDialogSubrole, kAXFloatingWindowSubrole, kAXSystemFloatingWindowSubrole]

    static func inspect(_ traits: WindowTraits, displays: DisplayLayout) -> Verdict {
        // 非模态的对话框与子角色不明的放行：很多应用的设置窗、跨平台框架的主窗是这两种。
        guard traits.role == kAXWindowRole, !floating.contains(traits.subrole ?? ""), !traits.isModal, !traits.isMinimized else { return .notAWindow }
        // 读不到全屏状态时，与整块屏一样大（连菜单栏那一条也盖住）就当是全屏。
        if traits.isFullScreen ?? displays.displays.contains(where: { $0.frame == traits.frame && $0.visible != $0.frame }) { return .notAWindow }
        return !traits.canMove ? .immovable : traits.canResize ? .movable : .sizeFixed
    }
}
