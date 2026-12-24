import Contracts
import Look
import LoginItem
import Observation
import SwiftUI

/// 登录时启动。状态只在系统那里，这里存的只是上次读到的（QCK-02）。
@MainActor @Observable final class LoginItemModel {
    private(set) var isSupported: Bool
    private(set) var status = LoginItemStatus.off
    private(set) var error: LoginItemError?
    private let item: any LoginItem
    init(_ item: any LoginItem) { self.item = item; isSupported = item.isSupported }

    /// 等用户批准时也算开着：已经登记了，拨回去才撤得掉。
    var isOn: Bool { status != .off }
    var isDenied: Bool { status == .needsApproval || error == .denied }
    /// 被拒绝、也没登记上：再拨只会又申请一次，等用户从系统设置回来（`read()`）才能再试（QCK-02）。
    var canToggle: Bool { !(status == .off && error == .denied) }

    /// 系统没有变化通知：页面出现、页面开着时应用变活跃，各读一次。
    func read() { error = nil; reload() }
    private func reload() { isSupported = item.isSupported; status = item.status }
    /// 换一边。不论成败都以系统现在的状态为准。
    func toggle() {
        guard canToggle else { return }
        error = nil
        do throws(LoginItemError) { try item.setEnabled(item.status == .off) } catch { self.error = error }
        reload()
    }
    func openSettings() { item.openSystemSettings() }
}

struct LoginRow: View {
    static let title = "登录时启动"
    let model: LoginItemModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(.item, Self.title) {
                if model.isDenied {
                    StatusMark(.warning, LoginItemError.denied.text)
                    Button("打开系统设置", action: model.openSettings).buttonStyle(.borderedProminent).controlSize(.large)
                }
                HeaderSwitch(name: Self.title, isOn: model.isOn, isEnabled: model.canToggle, toggle: model.toggle)
            }
            if case .failed? = model.error { FieldFailure(model.error!.text).padding(EdgeInsets(top: 0, leading: 14, bottom: 10, trailing: 14)) }
        }
    }
}
