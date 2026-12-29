import AppKit
import Contracts
import ExternalRequests
import Look
import SwiftUI
import Words

/// 把确认框贴在发起的窗口上，没有就单独居中。Task 取消即收起，按「取消」返回。
@MainActor public final class RequestReviewSheet: RequestReviewer {
    private let hold: () -> () -> Void
    /// - Parameter hold: 占用前台，返回结束占用的闭包；收起后焦点交还原应用。
    public init(hold: @escaping () -> () -> Void) { self.hold = hold }

    /// 不能用 1：那是系统的 `.OK`，会被当成「发送」。
    private static let alternative = NSApplication.ModalResponse(rawValue: 2), confirmAndRemember = NSApplication.ModalResponse(rawValue: 3)
    static func response(for choice: ReviewChoice) -> NSApplication.ModalResponse {
        switch choice { case .confirm: .OK; case .confirmAndRemember: confirmAndRemember; case .alternative: alternative; case .cancel: .cancel }
    }
    static func choice(for response: NSApplication.ModalResponse) -> ReviewChoice {
        switch response { case .OK: .confirm; case confirmAndRemember: .confirmAndRemember; case alternative: .alternative; default: .cancel }
    }
    public func ask(_ summary: RequestSummary, on window: NSWindow?) async -> ReviewChoice {
        let end = hold()
        defer { end() }   // 先登记的后执行，此时借用的窗口已关掉
        let owner = window.flatMap { $0.isVisible && $0.attachedSheet == nil ? $0 : nil }
        var close: (NSApplication.ModalResponse) -> Void = { _ in }
        let sheet = Self.makeWindow(summary) { close(Self.response(for: $0)) }
        let parent = owner ?? Self.makeAnchor(sheet.frame.size)
        // AppKit 会一直留着挂过的窗口，内容要自己拆掉，否则图片和录音放不掉。
        defer { sheet.contentViewController = nil; if owner == nil { parent.close() } }
        close = { [weak parent, weak sheet] in
            if let parent, let sheet, sheet.sheetParent === parent { parent.endSheet(sheet, returnCode: $0) }
        }
        let response = await withTaskCancellationHandler {
            if Task.isCancelled { return NSApplication.ModalResponse.cancel }
            NSApp.comeForward()
            return await withCheckedContinuation { done in parent.beginSheet(sheet) { done.resume(returning: $0) } }
        } onCancel: {
            Task { @MainActor [weak parent, weak sheet] in
                if let parent, let sheet, sheet.sheetParent === parent { parent.endSheet(sheet, returnCode: .cancel) }
            }
        }
        return Self.choice(for: response)
    }
    static func makeWindow(_ summary: RequestSummary, answer: @escaping (ReviewChoice) -> Void) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: RequestReviewView(summary: summary, answer: answer)))
        window.styleMask = .titled
        window.title = summary.title
        window.backgroundColor = .page
        window.setContentSize(window.contentView!.fittingSize)   // 否则要到显示时才量出大小
        window.isReleasedWhenClosed = false
        return window
    }
    /// 没有窗口可贴时借一个看不见的。与框一样大，整个框才一定落在屏幕里。
    private static func makeAnchor(_ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.center(); window.orderFrontRegardless()
        return window
    }

    /// 打开「只用系统自带」前的询问（画板 LangDialogs），第一颗按钮是确定。没有正在进行的请求时不必问。
    public static func systemOnlyAlert(running count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = tr("只用系统自带？")
        alert.informativeText = tr("停止正在进行的 \(count) 个外接请求。发出的内容无法撤回。")
        alert.icon = NSApp.applicationIconImage   // macOS 27 起默认的应用图标不显示，要明给
        alert.addButton(withTitle: tr("只用系统自带"))
        alert.addButton(withTitle: tr("取消")).keyEquivalent = "\u{1B}"
        return alert
    }
}
