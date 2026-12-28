import Contracts
import ExternalRequests
import Providers
import SwiftUI
import Words

/// 「模型翻译」行尾：开着就在，带去「服务」页添加一份翻译用的模型接口（PLG-02）。
public struct AddServiceAccessory: View {
    private let context: SettingsContext
    @State private var isShown = false
    @State private var watch: Subscription?

    public init(_ context: SettingsContext) {
        self.context = context
        _isShown = State(initialValue: context.isEnabled)
    }

    public var body: some View {
        HStack(spacing: 0) {   // 空着时也要有个容器，否则 `onAppear` 不来
            if isShown { Button(tr("添加服务…")) { context.reveal.reveal(.addService(purpose: ServicePurpose.translate.rawValue, kinds: [ProviderKind.model.id.rawValue])) }.controlSize(.large) }
        }
        .onAppear { watch = context.changes.observe { isShown = context.isEnabled }; isShown = context.isEnabled }
        .onDisappear { watch = nil }
    }
}
