import AppKit
import Contracts
import Hotkeys
import SwiftUI

/// 首次打开窗口的两种结果。「已欢迎」与绑定都由调用方拿到结果后处理。
enum FirstRunOutcome: Equatable {
    /// 点了「开始」，附上要改的那几项，调用方一次应用；值为 nil 是原来绑着、在窗里关掉或清掉的，要解除。
    case started([ActionID: HotkeyBinding?])
    /// 直接关窗，等于跳过。
    case closed
}

/// 首次打开的独立小窗（规格 7.5）。每次打开都是一份新草稿，关掉即丢。
@MainActor final class FirstRunWindow: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private(set) var model: FirstRunModel?
    private let center: any CommandCenter, hotkeys: HotkeyCenter, focus: FocusKeeper, isEnabled: (ComponentID) -> Bool
    private let finish: (FirstRunOutcome) -> Void
    private var hold: FocusKeeper.Hold?

    init(center: any CommandCenter, hotkeys: HotkeyCenter, focus: FocusKeeper = .shared, isEnabled: @escaping (ComponentID) -> Bool = { _ in true },
         finish: @escaping (FirstRunOutcome) -> Void) {
        self.center = center; self.hotkeys = hotkeys; self.focus = focus; self.isEnabled = isEnabled; self.finish = finish
    }

    /// 已经开着时只带到前面，草稿不动。
    func present() {
        let window = self.window ?? make()
        if hold == nil { hold = focus.hold(window) }
        NSApp.comeForward()
        window.makeKeyAndOrderFront(nil)
    }
    private func make() -> NSWindow {
        let model = FirstRunModel(center: center, hotkeys: hotkeys, isEnabled: isEnabled)
        let content = NSHostingController(rootView: FirstRunView(model: model) { [weak self] in self?.start() })
        content.safeAreaRegions = []
        let window = NSWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = "首次设置"   // 不显示，给旁白和窗口菜单用
        window.backgroundColor = .textBackgroundColor
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isReleasedWhenClosed = false
        window.setContentSize(window.contentView!.fittingSize)
        window.center()
        window.delegate = self
        self.model = model; self.window = window
        return window
    }
    func start() {
        guard let chosen = model?.chosen, let window else { return }
        let hold = focus.hold()   // 有键没设成时调用方接着要提示，中间不来回切换应用
        dismiss()
        window.close()
        finish(.started(chosen))
        hold.end()
    }
    /// 收掉录入与内容。内容留在关掉的窗口里的话，按键监听不会撤。
    private func dismiss() {
        model?.recorder.cancel()
        window?.delegate = nil
        window?.contentViewController = nil
        window = nil; model = nil
        hold?.end(); hold = nil
    }
    func windowWillClose(_ notification: Notification) {
        dismiss()
        finish(.closed)
    }
}
