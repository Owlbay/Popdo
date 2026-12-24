import Contracts
import SwiftUI

/// 「窗口」页组件卡以下的全部内容。页头的开关与权限警告条由宿主画。
public struct LayoutSettingsView: View {
    enum Tab: String, CaseIterable { case layout = "布局", snap = "拖动吸附", excluded = "排除的应用" }
    @State private var model: LayoutSettingsModel
    @State private var tab: Tab

    public init(context: SettingsContext) { self.init(context: context, environment: .system) }
    init(context: SettingsContext, environment: LayoutEnvironment, tab: Tab = .layout) {
        _model = State(initialValue: LayoutSettingsModel(context: context, environment: environment)); _tab = State(initialValue: tab)
    }

    public var body: some View {
        VStack(spacing: 18) {
            Picker("窗口设置", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).labelsHidden().controlSize(.large).fixedSize().accessibilityIdentifier("windows.tabs")
            switch tab {
            case .layout: LayoutTab(model: model)
            case .snap: SnapTab(model: model)
            case .excluded: ExcludedTab(model: model)
            }
        }
    }
}
