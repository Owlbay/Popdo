import AppKit
import AppWords
import Contracts
import Look
import SwiftUI

/// 设置里的「权限与数据」页（规格 7.4）。
struct PermissionsDataPage: View {
    let model: PermissionsDataModel
    /// 从别处定位来的那一行。
    @State private var revealed: Permission?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(tr("权限与数据"))
            ScrollView {
                VStack(spacing: cardGroupSpacing) {
                    if !model.permissionRows.isEmpty {
                        CardGroup(tr("权限")) { ForEach(model.permissionRows) { permission($0) } }
                    }
                    StorageSection(model: model.storage)
                }
                .padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
            }
        }
        .onAppear { model.readPermissions(); model.storage.start(); land() }
        .onChange(of: model.center.landing) { land() }
        .onDisappear { model.storage.stop() }
        // 用户去系统设置改完授权再回来。
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.readPermissions() }
    }
    private func land() {
        if let landing = model.center.takeLanding(on: "permissions") { revealed = landing.anchor.flatMap(Permission.init(rawValue:)) }
    }

    private func permission(_ row: PermissionsDataModel.PermissionRow) -> some View {
        SettingsRow(.item, row.title, symbol: row.symbol, minHeight: 42) {
            switch row.access {
            case .allowed:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                    Text(tr("已允许"))
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(.success)
            case .denied:
                Button(tr("去允许")) { model.openSettings(row.id) }.controlSize(.large).accessibilityLabel(tr("去允许「\(row.title)」"))
            case .whenUsed:
                Text(tr("用到时询问")).font(.system(size: 12)).foregroundStyle(.quiet)
            }
        } detail: { Text(row.users) }
        .help(row.purpose)
        .overlay { if revealed == row.id { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false) } }
    }
}
