import AppKit
import Contracts

/// 一块屏幕在 AppKit 全局坐标（左下原点）里的位置。
struct ShelfScreen: Equatable {
    var id: CGDirectDisplayID, scale: CGFloat
    var frame: CGRect
    /// 去掉菜单栏与程序坞。
    var visible: CGRect
    func matches(_ display: ScreenTarget.Display) -> Bool {
        id == display.id && Int(frame.width * scale) == display.pixelWidth && Int(frame.height * scale) == display.pixelHeight
    }
}

/// 架子从系统读取的几样东西和它的样子，测试换成假的。
@MainActor struct ShelfEnvironment {
    /// 第一块是主屏（带菜单栏的那块）。
    var screens: () -> [ShelfScreen]
    var pointer: () -> CGPoint
    /// 文件名用的日期。
    var date: () -> Date
    /// 只增不减，用来算过了多久。
    var uptime: () -> Duration
    /// 过这么久执行一次；凭据结束就不执行了。
    var after: (Duration, @escaping @MainActor () -> Void) -> Subscription
    /// 哪种样式用哪个展示者。
    var makePresenter: (ShelfStyle, ShelfComponent) -> any ShelfPresenting

    static var system: Self {
        let start = ContinuousClock.now
        return Self(screens: {
            NSScreen.screens.compactMap { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {
                    ShelfScreen(id: $0.uint32Value, scale: screen.backingScaleFactor, frame: screen.frame, visible: screen.visibleFrame)
                }
            }
        }, pointer: { NSEvent.mouseLocation }, date: { .now }, uptime: { start.duration(to: .now) }, after: { delay, body in
            let task = Task { try? await Task.sleep(for: delay); if !Task.isCancelled { body() } }
            return Subscription { task.cancel() }
        }, makePresenter: { _, _ in BlankShelf() })
    }
}

/// 架子此刻的全部现状。
@MainActor struct ShelfScene {
    /// 最新的在前。
    var items: [ShelfItem]
    var isExpanded: Bool
    /// 为假时整个藏起，包括把手：正在截图。
    var isVisible: Bool
    var screen: ShelfScreen
    var settings: ShelfSettings
}
/// 这一次为什么变，供滚动、动画与旁白用；怎么摆只看 `ShelfScene`。
@MainActor enum ShelfChange {
    /// 来了新图。展开着的要滚到它。
    case arrived(ShelfItem, isAutomatic: Bool)
    /// 同一张又来了一次，已移到最新。
    case renewed(ShelfItem)
    /// 移出来的图已经放掉，只剩尺寸与时间可读。
    case removed(ShelfItem)
    /// 超过上限，挤掉了几张最旧的。
    case evicted(Int)
    case cleared
    /// 为假时保留上次的滚动位置。
    case expanded(toNewest: Bool)
    case collapsed
    /// 幕布、屏幕或设置变了。
    case layout
}

/// 架子的样子。每有变化就收到一份完整的现状，照着摆；自己不记有哪些图、该不该显示。
/// 有图时才有它，换样式时换一个。用户的操作直接调 `ShelfComponent` 的方法，弱引用着它。
@MainActor protocol ShelfPresenting: AnyObject {
    /// 最后一张移出时先收到一次空清单，随即 `close()`。
    func update(_ scene: ShelfScene, _ change: ShelfChange)
    /// 接过键盘。此时已经展开。
    func focus()
    /// 撤掉全部窗口与监听，之后不再用它。
    func close()
}
/// 什么都不画。
final class BlankShelf: ShelfPresenting {
    func update(_ scene: ShelfScene, _ change: ShelfChange) {}
    func focus() {}
    func close() {}
}
