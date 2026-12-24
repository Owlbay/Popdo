import Contracts
import Look
import SwiftUI

/// 功能页上「权限」那一组：可选权限的三态。只显示和指路，从不发起请求。
public struct MapPermissionSection: View {
    @State private var model: PermissionModel
    public init(_ context: SettingsContext) { _model = State(initialValue: PermissionModel(context)) }

    public var body: some View {
        CardGroup("权限") {
            SettingsRow(.item, "辅助功能", symbol: "macwindow", minHeight: 42) {
                switch model.access {
                case .allowed:
                    HStack(spacing: 4) { Image(systemName: "checkmark").accessibilityHidden(true); Text("已允许") }.font(.system(size: 12, weight: .medium)).foregroundStyle(.success)
                case .denied: Button("去允许") { model.openSettings() }.controlSize(.large).accessibilityLabel("去允许「辅助功能」")
                case .whenUsed: Text("用到时询问").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            } detail: { Text(MapComponent.purpose) }
        }
        .onAppear { model.watch() }.onDisappear { model.leave() }
    }
}

@MainActor @Observable final class PermissionModel {
    enum Access { case allowed, denied, whenUsed }
    private(set) var access: Access
    private let context: SettingsContext
    @ObservationIgnored private var subscription: Subscription?

    init(_ context: SettingsContext) { self.context = context; access = Self.read(context) }
    func watch() {
        subscription = context.permissions.changes.observe { [weak self] in self?.refresh() }
        refresh()
    }
    func leave() { subscription = nil }
    private func refresh() { access = Self.read(context) }
    private static func read(_ context: SettingsContext) -> Access {
        context.permissions.isGranted(.accessibility) ? .allowed : context.permissions.wasAsked(.accessibility) ? .denied : .whenUsed
    }
    func openSettings() { context.reveal.reveal(.permission(.accessibility)) }
}
