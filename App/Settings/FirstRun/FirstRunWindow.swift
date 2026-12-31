import AppKit
import AppWords
import Contracts
import Hotkeys
import Look
import SwiftUI

/// 首次打开窗口的两种结果。「已欢迎」与绑定都由调用方拿到结果后处理。
enum FirstRunOutcome: Equatable {
    /// 点了「开始」，附上要改的那几项，调用方先改组件开关，再一次应用键；键的值为 nil 是原来绑着、在窗里关掉或清掉的，要解除。
    case started([ActionID: HotkeyBinding?], FirstRunChoice = FirstRunChoice())
    /// 直接关窗或按 Esc，等于跳过。
    case closed
}

/// 首次打开的独立小窗（规格 7.5）。每次打开都是一份新草稿，关掉即丢。
@MainActor final class FirstRunWindow: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private(set) var model: FirstRunModel?
    private let center: any CommandCenter, hotkeys: HotkeyCenter, focus: FocusKeeper, isEnabled: (ComponentID) -> Bool
    private let isFirst: () -> Bool, hasSetKeys: () -> Bool, confirm: (ComponentID) async -> Consent?, isAutomatic: (() -> Bool)?
    private let finish: (FirstRunOutcome) -> Void
    private var hold: FocusKeeper.Hold?

    init(center: any CommandCenter, hotkeys: HotkeyCenter, focus: FocusKeeper, isFirst: @escaping () -> Bool = { true }, hasSetKeys: @escaping () -> Bool = { false },
         isEnabled: @escaping (ComponentID) -> Bool = { _ in true }, isAutomatic: (() -> Bool)? = nil, confirm: @escaping (ComponentID) async -> Consent? = { _ in Consent() }, finish: @escaping (FirstRunOutcome) -> Void) {
        self.center = center; self.hotkeys = hotkeys; self.focus = focus; self.isFirst = isFirst; self.hasSetKeys = hasSetKeys; self.isEnabled = isEnabled; self.isAutomatic = isAutomatic; self.confirm = confirm; self.finish = finish
    }

    /// 已经开着时只带到前面，草稿不动。
    func present() {
        let window = self.window ?? make()
        if hold == nil { hold = focus.hold(window) }
        NSApp.comeForward()
        window.makeKeyAndOrderFront(nil)
    }
    /// 只建好，不显示。
    func make() -> NSWindow {
        let model = FirstRunModel(center: center, hotkeys: hotkeys, isFirst: isFirst(), hasSetKeys: hasSetKeys(), isEnabled: isEnabled, confirm: confirm, isAutomatic: isAutomatic)
        let content = NSHostingController(rootView: FirstRunView(model: model) { [weak self] in self?.start() }.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] in self?.fit($0) })
        content.safeAreaRegions = []
        content.sizingOptions = [.intrinsicContentSize]   // 高度由 `fit` 改，不让系统按内容改窗：它不保证顶边不动
        let window = EscapableWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = tr("首次设置")   // 不显示，给旁白和窗口菜单用
        window.backgroundColor = .page
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isReleasedWhenClosed = false
        window.setContentSize(window.contentView!.fittingSize)
        window.center()
        window.delegate = self
        self.model = model; self.window = window
        return window
    }
    /// 换用途、勾组件时内容高矮会变。顶边不动，底边出了屏幕才整个上移。
    private func fit(_ height: CGFloat) {
        guard let window, height != window.frame.height else { return }
        window.setFrame(Self.frame(window.frame, height: height, in: window.screen?.visibleFrame), display: true)
    }
    static func frame(_ frame: CGRect, height: CGFloat, in screen: CGRect?) -> CGRect {
        var new = CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
        if let screen, new.minY < screen.minY { new.origin.y = min(screen.minY, screen.maxY - height) }
        return new
    }
    func start() {
        guard let model, let window else { return }
        let outcome = FirstRunOutcome.started(model.chosen, model.choice)
        let hold = focus.hold()   // 有键没设成时调用方接着要提示，中间不来回切换应用
        dismiss()
        window.close()
        finish(outcome)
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
