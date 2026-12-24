import AppKit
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
            PageHeader("权限与数据")
            ScrollView {
                VStack(spacing: cardGroupSpacing) {
                    if !model.permissionRows.isEmpty {
                        CardGroup("权限") { ForEach(model.permissionRows) { permission($0) } }
                    }
                    if !model.storageRows.isEmpty {
                        CardGroup("占用空间") { ForEach(model.storageRows) { storage($0) } }
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
            }
        }
        .onAppear { model.readPermissions(); model.start(); land() }
        .onChange(of: model.center.landing) { land() }
        .onDisappear { model.stop() }
        // 用户去系统设置改完授权再回来。
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.readPermissions() }
        // 页面消失时这个任务随之取消，不再读占用。
        .task(id: Measured(rows: model.storageRows, erasures: model.erasures)) { await model.measure() }
    }
    private func land() {
        if let landing = model.center.takeLanding(on: "permissions") { revealed = landing.anchor.flatMap(Permission.init(rawValue:)) }
    }
    private struct Measured: Equatable {
        let rows: [PermissionsDataModel.StorageRow], erasures: Int
    }

    private func permission(_ row: PermissionsDataModel.PermissionRow) -> some View {
        SettingsRow(.item, row.title, symbol: row.symbol, minHeight: 42) {
            switch row.access {
            case .allowed:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                    Text("已允许")
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(.success)
            case .denied:
                Button("去允许") { model.openSettings(row.id) }.controlSize(.large).accessibilityLabel("去允许「\(row.title)」")
            case .whenUsed:
                Text("用到时询问").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        } detail: { Text(row.users) }
        .help(row.purpose)
        .overlay { if revealed == row.id { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false) } }
    }
    private func storage(_ row: PermissionsDataModel.StorageRow) -> some View {
        let bytes = model.bytes[row.id]
        let isDisabled = row.isBusy || model.erasing.contains(row.id) || (bytes ?? 0) == 0
        return SettingsRow(.item, row.title, symbol: row.symbol) {
            if let bytes {
                Text(bytes.formatted(.byteCount(style: .file))).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
            Button { Task { await model.erase(row.id) } } label: {
                // 红字停用时系统不会自己变淡。
                Text("清除…").foregroundStyle(.failure).opacity(isDisabled ? 0.4 : 1)
            }
            .controlSize(.large)
            .disabled(isDisabled)
            .accessibilityLabel("清除「\(row.title)」的数据…")
        }
    }
}
