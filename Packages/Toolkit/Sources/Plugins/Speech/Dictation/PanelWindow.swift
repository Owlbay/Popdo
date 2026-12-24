import AppKit
import Look
import SwiftUI

/// 把 `PanelState` 投到屏幕上：一条浮条、一扇结果面板。
final class PanelWindows: PanelSurface {
    var send: (PanelCommand) -> Void = { _ in }
    private let model = PanelModel()
    private var strip: FloatingPanel?, notice: StatusStrip?, review: ReviewPanel?
    private enum Kind { case live, notice }
    private var kind: Kind?, spoken = ""

    init() { model.send = { [weak self] in self?.send($0) } }

    func show(_ state: PanelState) {
        model.state = state
        showReview(state.review)
        showStrip(state.strip)
    }
    func bringForward() { review?.show(); review?.focusText(); strip?.show() }

    private func showReview(_ state: PanelState.Review?) {
        guard let state else { review?.close(); review = nil; return }
        if state.isHidden { review?.orderOut(nil); return }
        if let review { if !review.isVisible { review.show() }; return }
        let panel = ReviewPanel(content: PanelHost(rootView: ReviewView(model: model)), style: .init(takesKeyboard: true))
        panel.title = "听写结果"
        panel.send = { [weak self] in self?.send($0) }
        panel.place { Self.spot($0, above: nil) }
        panel.show()
        panel.focusText()
        review = panel
    }
    private func showStrip(_ state: PanelState.Strip) {
        let wanted: Kind? = switch state { case .none: nil; case .notice: .notice; default: .live }
        if wanted != kind { strip?.close(); strip = nil; notice = nil; kind = wanted }
        switch state {
        case .none: spoken = ""
        case .notice(let tip, let hasButton):
            let content = Self.content(tip, hasButton) { [weak self] in self?.send($0) }
            if let notice { notice.content = content } else { let made = StatusStrip(content, kind: .notice, width: 340); notice = made; open(made) }
        case .listening: if strip == nil { open(PanelHost(rootView: StripView(model: model))) }; speak("正在听")
        case .transcribing: if strip == nil { open(PanelHost(rootView: StripView(model: model))) }; speak("正在转写")
        }
    }
    private func open(_ content: NSView) {
        let panel = FloatingPanel(content: content)
        panel.title = Wording.title
        panel.place { [weak self] in Self.spot($0, above: self?.review) }
        panel.show()
        strip = panel
    }
    private func speak(_ text: String) {
        if spoken == text { return }
        spoken = text
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
    static func content(_ tip: Tip, _ hasButton: Bool, _ send: @escaping (PanelCommand) -> Void) -> StatusStrip.Content {
        let lead: StatusStrip.Lead = switch tip.mark {
        case .microphoneOff: .symbol("mic.slash", .warning)
        case .microphone: .symbol("mic", .labelColor)
        case .warning: .warning
        case .failure: .failure
        }
        let act = hasButton ? tip.button.map { StatusStrip.Button($0) { send(.act) } } : nil
        return .init(lead, tip.text, detail: tip.detail, buttons: [act, StatusStrip.Button("关闭", symbol: "xmark") { send(.dismiss) }].compactMap(\.self))
    }
    /// 有键盘焦点的那块屏里水平居中，底边离可见区域底部 140；结果面板还开着时让到它上面。
    private static func spot(_ size: CGSize, above panel: NSWindow?) -> CGRect {
        let screen = panel?.isVisible == true ? panel?.screen : .main
        return place(size, in: (screen ?? NSScreen.main)?.visibleFrame ?? .zero, above: panel?.isVisible == true ? panel?.frame : nil)
    }
    static func place(_ size: CGSize, in area: CGRect, above frame: CGRect?) -> CGRect {
        let x = (frame?.midX ?? area.midX) - size.width / 2
        var y = area.minY + 140
        if let frame { y = frame.maxY + 12 + size.height <= area.maxY ? frame.maxY + 12 : frame.minY - 12 - size.height }
        return CGRect(x: min(max(x, area.minX), max(area.minX, area.maxX - size.width)).rounded(), y: max(area.minY, min(y, area.maxY - size.height)).rounded(), width: size.width, height: size.height)
    }
}

/// 结果面板的窗口：回车交付，Esc 放弃，Tab 在文字与按钮间轮转。
final class ReviewPanel: FloatingPanel {
    var send: (PanelCommand) -> Void = { _ in }
    private let ring = FocusRing()

    private var text: ReviewTextView? {
        func find(_ view: NSView) -> ReviewTextView? { view as? ReviewTextView ?? view.subviews.lazy.compactMap(find).first }
        return contentView.flatMap(find)
    }
    func focusText() { contentView?.layoutSubtreeIfNeeded(); focus(text) }
    /// 照看到的次序：文字、×、警告条里的、底栏从左到右。
    var stops: [NSView] {
        func place(_ view: NSView) -> CGPoint { let frame = view.convert(view.bounds, to: nil); return CGPoint(x: frame.midX, y: -frame.midY) }
        let buttons = (contentView?.keyStops ?? []).filter { !($0 is NSScroller) }
            .sorted { let a = place($0), b = place($1); return abs(a.y - b.y) > 8 ? a.y < b.y : a.x < b.x }
        return [text].compactMap(\.self) + buttons
    }
    private func focus(_ view: NSView?) {
        guard let view else { return }
        makeFirstResponder(view)
        ring.move(to: view as? NSControl)
    }
    private func step(_ by: Int) {
        let stops = stops
        guard !stops.isEmpty else { return }
        let now = stops.firstIndex { $0 === firstResponder } ?? 0
        focus(stops[(now + by + stops.count) % stops.count])
    }
    override func selectNextKeyView(_ sender: Any?) { step(1) }
    override func selectPreviousKeyView(_ sender: Any?) { step(-1) }
    /// 焦点在按钮上时，回车与 Esc 传到这里；在文字上时由文字框处理。
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: send(.deliver)
        case 53: cancelOperation(nil)
        case 48: step(event.modifierFlags.contains(.shift) ? -1 : 1)
        default: super.keyDown(with: event)
        }
    }
    /// 组词时输入法没用掉的 Esc 也会传到这里，那一下不是要放弃这段文字。
    override func cancelOperation(_ sender: Any?) { if (firstResponder as? NSTextView)?.hasMarkedText() != true { send(.discard) } }
    override func becomeKey() { super.becomeKey(); send(.focusChanged) }
    override func resignKey() { super.resignKey(); send(.focusChanged) }
}
