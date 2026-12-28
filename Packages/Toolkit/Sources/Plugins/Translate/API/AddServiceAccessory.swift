import Contracts
import ExternalRequests
import SwiftUI
import TranslateCommon
import Words

/// 「翻译接口」行尾：开着就在，带去「服务」页添加一家翻译接口（PLG-02）。
public struct AddServiceAccessory: View {
    private let context: SettingsContext
    /// 装着的厂商编号。模型接口归「模型翻译」，不在其中。
    private let kinds: [String]
    @State private var isShown = false
    @State private var watch: Subscription?

    public init(_ context: SettingsContext) {
        self.context = context
        kinds = ((try? context.service(.translationVendors)) ?? []).map(\.kind)
        _isShown = State(initialValue: check())
    }
    /// 编号空着的意思是「全部类型」，一家都没装时不能那样带过去。
    private func check() -> Bool { context.isEnabled && !kinds.isEmpty }

    public var body: some View {
        HStack(spacing: 0) {   // 空着时也要有个容器，否则 `onAppear` 不来
            if isShown { Button(tr("添加服务…")) { context.reveal.reveal(.addService(purpose: ServicePurpose.translate.rawValue, kinds: kinds)) }.controlSize(.large) }
        }
        .onAppear { watch = context.changes.observe { isShown = check() }; isShown = check() }
        .onDisappear { watch = nil }
    }
}
