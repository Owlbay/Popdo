import AppKit
import AppWords
import Contracts
import ExternalRequests
import RequestReview

/// 服务页用到的提示窗（画板 LangDialogs）。只管文字与按钮，怎么弹由调用方决定。
@MainActor enum ProviderDialogs {
    /// - Parameter window: 贴在哪个窗口上；nil 是设置窗。
    typealias Ask = @MainActor (_ alert: NSAlert, _ window: NSWindow?) async -> NSApplication.ModalResponse

    static func confirmsSystemOnly(running count: Int, _ ask: Ask, on window: NSWindow? = nil) async -> Bool {
        await ask(RequestReviewSheet.systemOnlyAlert(running: count), window) == .alertFirstButtonReturn
    }
    static func confirmsRemoval(of name: String, _ ask: Ask, on window: NSWindow?) async -> Bool {
        let buttons = [Question.Button(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "remove", title: tr("删除"), role: .destructive)]
        let alert = SystemPrompts.alert(for: Question(title: tr("删除「\(name)」？"), detail: tr("密钥和测试结果一起删除。"), buttons: buttons), picked: QuestionChoice(nil))
        return await ask(alert, window).rawValue == 2   // `SystemPrompts` 按次序从 1 标起
    }
    /// - Returns: 用户点了「改密钥…」。
    static func testFailed(_ name: String, _ reason: String, isKeyInvalid: Bool, hasAppSecret: Bool = false, _ ask: Ask) async -> Bool {
        let title = tr("「\(name)」没有通过测试")
        guard isKeyInvalid else { _ = await ask(PluginCenterDialogs.failure(title, reason), nil); return false }
        let alert = PluginCenterDialogs.warning(title, hasAppSecret ? tr(key: .init("secret.app.invalid", defaultValue: "密钥无效", comment: "有道的那一格叫 App Secret")) : tr("密钥无效"))
        alert.addButton(withTitle: hasAppSecret ? tr(key: .init("secret.app.change", defaultValue: "改密钥…", comment: "有道的那一格叫 App Secret")) : tr("改密钥…"))
        alert.addButton(withTitle: tr("关闭")).keyEquivalent = "\u{1B}"
        return await ask(alert, nil) == .alertFirstButtonReturn
    }
    static func failed(_ reason: String, _ ask: Ask) async { _ = await ask(PluginCenterDialogs.failure(tr("没有完成"), reason), nil) }

    /// 服务配置只会抛这两种带原因的。
    static func text(for error: ActionError) -> String {
        switch error { case .needsSetup(let text), .failed(_, let text): text; default: tr("没有完成") }
    }
}
extension ServicePurpose {
    /// 与侧栏里那个功能同名、同图标。
    var title: String { switch self { case .ocr: tr("OCR"); case .translate: tr("翻译"); case .transcribe: tr("语音输入") } }
    var symbol: String { switch self { case .ocr: "text.viewfinder"; case .translate: "translate"; case .transcribe: "mic" } }
}
