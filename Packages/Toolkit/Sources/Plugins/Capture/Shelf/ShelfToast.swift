import AppKit
import Contracts
import Look

/// 一张图旁边的一句结果，几秒后自己消失。架子没有自己的工具栏，复制好了、没存成都靠它说。
@MainActor final class ShelfToast {
    private var panel: FloatingPanel?, timer: Subscription?
    private(set) var text: String?

    func show(_ text: String, isError: Bool, over spot: CGRect, in area: CGRect, below dialog: Int?, _ environment: ShelfEnvironment) {
        dismiss()
        self.text = text
        let strip = StatusStrip(.init(isError ? .failure : .done, text), kind: .line)
        strip.limit = 320
        let panel = FloatingPanel(content: strip, style: .init(radius: 11))
        panel.ignoresMouseEvents = true
        panel.place { ShelfLayout.toast($0, over: spot, in: area) }
        if dialog != nil { panel.level = .normal }
        environment.hands.show(panel, dialog)
        environment.hands.say(text)
        self.panel = panel
        timer = environment.after(.seconds(isError ? 6 : 1.5)) { [weak self] in self?.dismiss() }
    }
    func dismiss() {
        timer = nil; text = nil
        panel?.close(); panel = nil
    }
}
