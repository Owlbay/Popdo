import AppKit
import Contracts

/// 系统「服务」菜单的处理者。做哪个动作只由菜单项对应的方法定，选中的文字与 `userData` 都不参与（CTL-08）。
/// 传来的是系统专为这一次备好的粘贴板，通用剪贴板既不读也不写。
@MainActor final class SelectedTextService: NSObject {
    private weak var center: (any CommandCenter)?
    private let notice: (ActionID, ActionError) -> Void

    /// - Parameter notice: 提示为什么没做成。`NSApp` 会一直留着处理者，所以这里和闭包里都不要强引用装配。
    init(center: any CommandCenter, notice: @escaping (ActionID, ActionError) -> Void) { self.center = center; self.notice = notice }

    @objc func translateSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        handle("translate.text") { pboard.string(forType: .string) }
    }
    @objc func pinSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        handle("capture.pin.pin") { pboard.string(forType: .string) }
    }
    /// - Parameter read: 只在动作可用时才调用，至多一次。菜单项不能随开关隐藏，关着时因此连选中的文字都不看。
    func handle(_ action: ActionID, read: () -> String?) {
        guard let center else { return }
        if let error = center.availability(of: action, kind: .text, from: .service) { return notice(action, error) }
        guard let text = read(), text.contains(where: { !$0.isWhitespace }) else { return }
        _ = try? center.start(Invocation(action: action, source: .service, input: .text(text)))   // 失败由 onFailure 统一提示
    }
}
