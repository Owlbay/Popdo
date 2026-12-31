import Contracts
import Look
import SwiftUI
import Words

/// 「窗口」页组件卡以下的全部内容。页头的开关与权限警告条由宿主画。
public struct LayoutSettingsView: View {
    enum Tab: CaseIterable {
        case layout, snap, excluded
        var title: String { switch self { case .layout: tr("布局"); case .snap: tr("拖动吸附"); case .excluded: tr("排除的应用") } }
    }
    @State private var model: LayoutSettingsModel
    @State private var tab: Tab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.revealAnchor) private var anchor

    public init(context: SettingsContext) { self.init(context: context, environment: (try? context.service(.layoutEnvironment)) ?? .system) }
    init(context: SettingsContext, environment: LayoutEnvironment, tab: Tab = .layout) {
        _model = State(initialValue: LayoutSettingsModel(context: context, environment: environment)); _tab = State(initialValue: tab)
    }

    public var body: some View {
        VStack(spacing: 18) {
            Picker(tr("窗口设置"), selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.title) } }
                .pickerStyle(.segmented).labelsHidden().controlSize(.large).fixedSize().accessibilityIdentifier("windows.tabs")
            switch tab {
            case .layout: LayoutTab(model: model, reduceMotion: reduceMotion)
            case .snap: SnapTab(model: model)
            case .excluded: ExcludedTab(model: model)
            }
        }
        // 查找或「设置快捷键」要停到某个动作：先换到摆着它的那一页。
        .onChange(of: anchor, initial: true) {
            guard let anchor else { return }
            tab = anchor == LayoutComponent.snapToggle.rawValue ? .snap : .layout
        }
    }
}
extension View {
    /// 动作在设置页里的位置：定位停在这里，并框出来。
    func placed(_ action: ActionID, _ anchor: String?) -> some View {
        overlay { if anchor == action.rawValue { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2) } }.id(action.rawValue)
    }
}
