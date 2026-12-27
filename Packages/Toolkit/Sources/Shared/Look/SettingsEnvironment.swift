import SwiftUI
import Words

/// 闭包没法比较是否变了，宿主应在设置窗的最外层只给一次。
private struct ShortcutCapKey: EnvironmentKey { static let defaultValue: (@MainActor (String) -> AnyView)? = nil }
extension EnvironmentValues {
    /// 宿主提供某个动作的键帽控件，与快捷键页是同一份，参数是动作编号。
    public var shortcutCap: (@MainActor (_ action: String) -> AnyView)? {
        get { self[ShortcutCapKey.self] }
        set { self[ShortcutCapKey.self] = newValue }
    }
    /// 打开设置时要停在页内哪一处；设置区据此滚动、突出那一行。没有指定时是 nil。
    @Entry public var revealAnchor: String?
}

/// 某个动作的键帽。绑定、录入与冲突文字都归宿主；没有宿主时（预览、测试）是一个空键帽。
public struct ShortcutCap: View {
    private let action: String
    @Environment(\.shortcutCap) private var provide
    public init(action: String) { self.action = action }

    public var body: some View {
        if let provide { provide(action) } else { EmptyKeyCap().accessibilityElement().accessibilityLabel(tr("未设置快捷键")) }
    }
}
