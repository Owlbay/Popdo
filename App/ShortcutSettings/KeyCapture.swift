import AppKit
import Contracts
import SwiftUI

/// 录入期间截住本应用收到的按键。用应用内的事件监听而不是视图的 keyDown：它排在主菜单、界面快捷键和输入法之前，
/// 一次按键因此只有录入这一个去处；按着 ⌘ 松开主键的事件也只有这里收得到。只看得到发给本应用的按键，不需要授权。
struct KeyCapture: NSViewRepresentable {
    let model: ShortcutModel
    func makeNSView(context: Context) -> KeyCaptureView { KeyCaptureView(model: model) }
    func updateNSView(_ view: KeyCaptureView, context: Context) {}
}

/// 本身不可见，只借它的生命周期：离开窗口即撤掉监听并结束录入。
@MainActor final class KeyCaptureView: NSView {
    private let model: ShortcutModel
    private var monitor: Any?
    private var resignation: (any NSObjectProtocol)?
    init(model: ShortcutModel) { self.model = model; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("不从 nib 创建") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard let window else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            MainActor.assumeIsolated { self?.consumes(event) == true } ? nil : event
        }
        // 切到别的应用或窗口后收不到按键了，不能让全部全局键一直停着。
        resignation = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.cancel() }
        }
    }
    private func stop() {
        monitor.map(NSEvent.removeMonitor); monitor = nil
        resignation.map(NotificationCenter.default.removeObserver); resignation = nil
        model.cancel()
    }
    /// 返回 true 即已由录入用掉，不再往下传。
    private func consumes(_ event: NSEvent) -> Bool {
        guard let window, event.windowNumber == window.windowNumber, model.recording != nil else { return false }
        switch event.type {
        case .keyDown:
            if event.isARepeat { return true }
            let combo = KeyCombo(event.keyCode, KeyCombo.Modifiers(event.modifierFlags))
            // 单独的 Tab 照常移动焦点，等于放弃录入。
            if combo.keyCode == 48, combo.modifiers.subtracting(.shift).isEmpty { model.cancel(); return false }
            model.press(combo)
            return true
        case .keyUp:
            guard model.pending?.keyCode == event.keyCode else { return false }   // 比如用空格按下「录入」，它的松开要还给按钮
            model.release()
            return true
        default:
            if let pending = model.pending, !KeyCombo.Modifiers(event.modifierFlags).isSuperset(of: pending.modifiers) { model.release() }
            return false
        }
    }
}

extension KeyCombo.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        let pairs: [(NSEvent.ModifierFlags, Self)] = [(.command, .command), (.option, .option), (.control, .control), (.shift, .shift)]
        self = pairs.reduce(into: []) { if flags.contains($1.0) { $0.insert($1.1) } }
    }
}
