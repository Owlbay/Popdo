import Contracts
import ExternalRequests
import Providers
import SwiftUI
import TranslateCommon
import Words

/// 「翻译接口」行尾：开着却还没有一份配置时，带去「服务」页添加（PLG-02）。
public struct AddServiceAccessory: View {
    private let context: SettingsContext, providers: (any ProviderDirectory)?, vendors: [any TranslationVendor]
    @State private var isNeeded = false
    @State private var watches: [Subscription] = []

    public init(_ context: SettingsContext) {
        self.context = context
        providers = try? context.service(.providers)
        vendors = (try? context.service(.translationVendors)) ?? []
        _isNeeded = State(initialValue: check())
    }
    private func check() -> Bool { context.isEnabled && providers?.entries(for: vendors).isEmpty == true }

    public var body: some View {
        HStack(spacing: 0) {   // 空着时也要有个容器，否则 `onAppear` 不来
            if isNeeded { Button(tr("添加服务…")) { context.reveal.reveal(.services(purpose: ServicePurpose.translate.rawValue)) }.controlSize(.large) }
        }
        .onAppear { watches = [context.changes, providers?.changes].compactMap { $0?.observe { isNeeded = check() } }; isNeeded = check() }
        .onDisappear { watches = [] }
    }
}
