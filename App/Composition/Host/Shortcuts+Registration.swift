import Contracts
import StillCapture

extension Registration {
    /// 能力 `.shortcuts`，以及全局键按下那一刻的前台窗口。
    static let hostShortcuts = Registration(services: { app in
        app.hotkeys.target = ScreenTargets.frontWindow
        app.capabilities.register(.shortcuts) { [unowned hotkeys = app.hotkeys] in SystemShortcuts(hotkeys: hotkeys, component: $0.component, owner: $0) }
    })
}
