import AppKit
import Look
import SwiftUI
import Words

/// 布局面板的窗口。不激活本应用，目标应用一直在前台，收起后键盘自然回到它那里。
final class LayoutPanel: FloatingPanel, PanelSurface {
    private let model: PanelModel

    init(_ model: PanelModel) {
        self.model = model
        super.init(content: NSHostingView(rootView: PanelView(model: model)), style: .init(takesKeyboard: true, closesOnEscape: true, closesOnResign: true))
        title = tr("窗口布局")
        onClose = { [weak model] in model?.close() }
    }
    var closesOnResign: Bool { get { style.closesOnResign } set { style.closesOnResign = newValue } }

    func announce(_ text: String) { AccessibilityNotification.Announcement(text).post() }
    func place(in area: CGRect) {
        let area = Display.flipped(area, mainHeight: NSScreen.screens.first?.frame.height ?? 0)
        place { Self.corner($0, in: area) }
    }
    /// 右上角，离边 8 点。左下为原点。
    nonisolated static func corner(_ size: CGSize, in area: CGRect) -> CGRect {
        CGRect(x: area.maxX - 8 - size.width, y: area.maxY - 8 - size.height, width: size.width, height: size.height)
    }
    /// 在分发之前接：没开「键盘导航」时按钮收不到焦点，按键会没人理。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .option, .control]), model.handle(event.keyCode) { return }
        super.sendEvent(event)
    }
}
