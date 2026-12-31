import AppKit
import Contracts
import Selection
import StillCapture

extension Registration {
    /// 选区与静态采集。全应用一个中心，按 Owner 各发一份门面。
    /// 不登记 `status`：可用性判断在 `onRepeat` 之前，报了占用，再按一次截图键就回不到已有选区。
    static let selection = Registration(services: { app in
        let capture = SystemStillCapture { [weak app] in
            guard let window = app?.settingsWindow?.window, window.isVisible, !window.isMiniaturized,
                  window.attachedSheet == nil, let number = UInt32(exactly: window.windowNumber), number > 0 else { return nil }
            return (number, [CGRect(x: 0, y: 0, width: SidebarView.width, height: window.frame.height)])
        }
        let center = SelectionCenter(capture: capture, curtain: app.curtain, events: app.systemEvents,
                                     reserveEscape: app.hotkeys.reserveSelectionEscape, liveSession: { [weak app] in app?.liveOccupancy() })
        app.capabilities.register(.selection) { center.service(for: $0) }
        app.capabilities.register(.selectionAccessory) { center.accessories(for: $0) }
    })
}
