import AppKit
import ColorSync
import Contracts

@MainActor protocol DisplayProvider {
    func layout() -> DisplayLayout
    /// 指针位置，CG 全局坐标。
    var pointer: CGPoint { get }
}

@MainActor struct SystemDisplays: DisplayProvider {
    func layout() -> DisplayLayout {
        let screens = NSScreen.screens, height = screens.first?.frame.height ?? 0
        return DisplayLayout(displays: screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let raw = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(), let uuid = CFUUIDCreateString(nil, raw) as String? else { return nil }
            return Display(id: id, uuid: uuid, frame: Display.flipped(screen.frame, mainHeight: height), visible: Display.flipped(screen.visibleFrame, mainHeight: height))
        })
    }
    var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }
}

/// 拖动落点与面板悬停时的预览框。一次只有一个；`below` 是正被移动的窗口，框排在它后面。
@MainActor protocol PreviewPresenting {
    func show(_ rect: CGRect, below window: ScreenTarget.Window?)
    func hide()
    /// 不再用了，连窗口一起放掉。
    func close()
}
