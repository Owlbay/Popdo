import AppWords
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
    static let words = name("登录时启动")
    static let title = words.text
    let model: LoginItemModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 窄窗里译文长时一行放不下：没获准的说明换到下一行，不截字。
            ViewThatFits(in: .horizontal) {
                row(marked: true)
                VStack(alignment: .leading, spacing: 0) {
                    row(marked: false)
                    if model.isDenied { deniedMark.padding(EdgeInsets(top: 0, leading: 14, bottom: 10, trailing: 14)) }
                }
            }
            if case .failed? = model.error { FieldFailure(model.error!.text).padding(EdgeInsets(top: 0, leading: 14, bottom: 10, trailing: 14)) }
        }
    }
    private var deniedMark: some View { StatusMark(.warning, LoginItemError.denied.text) }
    private func row(marked: Bool) -> some View {
        SettingsRow(.item, Self.title) {
            if model.isDenied {
                if marked { deniedMark }
                Button(tr("打开系统设置"), action: model.openSettings).buttonStyle(.borderedProminent).controlSize(.large)
            }
            HeaderSwitch(name: Self.title, isOn: model.isOn, isEnabled: model.canToggle, toggle: model.toggle)
        }
    }
}
