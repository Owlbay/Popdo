import AppKit
import Contracts
import Words

/// 一块屏幕在 AppKit 全局坐标（左下原点）里的位置。
struct ShelfScreen: Equatable {
    var id: CGDirectDisplayID, scale: CGFloat
    var frame: CGRect
    /// 去掉菜单栏与程序坞。
    var visible: CGRect
    /// 刘海占去的顶边；系统菜单栏多高。菜单栏自动隐藏时、在副屏上，`visible` 里看不出这一条。
    var safeTop: CGFloat = 0, menuBar: CGFloat = 0
    /// 菜单栏那一条的下沿。没有菜单栏的屏也让出来，全屏应用里它滑下来时才不会盖住东西。
    var barBottom: CGFloat { frame.maxY - max(frame.maxY - visible.maxY, safeTop, menuBar) }
    /// 指针在不在这块屏最上面 `depth` 点里。指针顶到头时纵坐标正好是 `maxY`。
    func isTopEdge(_ point: CGPoint, depth: CGFloat) -> Bool { point.x >= frame.minX && point.x < frame.maxX && point.y >= frame.maxY - depth && point.y <= frame.maxY }
    func matches(_ display: ScreenTarget.Display) -> Bool {
        id == display.id && Int(frame.width * scale) == display.pixelWidth && Int(frame.height * scale) == display.pixelHeight
    }
}

/// 架子从系统读取的几样东西和它的样子，测试换成假的。
@MainActor struct ShelfEnvironment {
    /// 第一块是主屏（带菜单栏的那块）。
    var screens: () -> [ShelfScreen]
    var pointer: () -> CGPoint
    /// 按着任何一个鼠标键。
    var isPressed: () -> Bool
    /// 指针每动一下叫一次，在本应用、别的应用上都算。只能旁听，拦不住也改不了；凭据结束就撤掉。
    var watchMoves: (@escaping @MainActor () -> Void) -> Subscription
    /// 文件名用的日期。
    var date: () -> Date
    /// 只增不减，用来算过了多久。
    var uptime: () -> Duration
    /// 过这么久执行一次；凭据结束就不执行了。
    var after: (Duration, @escaping @MainActor () -> Void) -> Subscription
    var hands: ShelfHands
    /// 哪种样式用哪个展示者。
    var makePresenter: (ShelfStyle, ShelfComponent) -> any ShelfPresenting

    static var system: Self {
        let start = ContinuousClock.now
        return Self(screens: {
            // 没有哪个接口在菜单栏藏着时一定给出它多高，两个取大的。
            let menuBar = max(NSStatusBar.system.thickness, NSApp.mainMenu?.menuBarHeight ?? 0)
            return NSScreen.screens.compactMap { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {
                    ShelfScreen(id: $0.uint32Value, scale: screen.backingScaleFactor, frame: screen.frame, visible: screen.visibleFrame, safeTop: screen.safeAreaInsets.top, menuBar: menuBar)
                }
            }
        }, pointer: { NSEvent.mouseLocation }, isPressed: { NSEvent.pressedMouseButtons != 0 }, watchMoves: { body in
            // 全局的收不到发给本应用的，所以两个都要。
            nonisolated(unsafe) let others = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { _ in MainActor.assumeIsolated(body) }
            nonisolated(unsafe) let own = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in MainActor.assumeIsolated(body); return event }
            return Subscription { for monitor in [others, own] { if let monitor { NSEvent.removeMonitor(monitor) } } }
        }, date: { .now }, uptime: { start.duration(to: .now) }, after: { delay, body in
            let task = Task { try? await Task.sleep(for: delay); if !Task.isCancelled { body() } }
            return Subscription { task.cancel() }
        }, hands: .system, makePresenter: { style, shelf in
            switch style { case .cards, .tab: ShelfCards(shelf); case .clothesline: ShelfClothesline(shelf) }
        })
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
    /// 正开着的询问窗或保存面板，要排在它后面。没有就到最前。
    var ceiling: Int?
    /// 是指针停在屏幕顶边才展开的，离开就收起。
    var isPeeking = false
}
/// 这一次为什么变，供滚动与动画用；怎么摆只看 `ShelfScene`。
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
    /// 幕布、屏幕、设置，或要不要让出询问窗，变了。
    case layout

    /// 旁白念什么，由组件念，各样式不必管。收起、展开不念。
    var spoken: String? {
        switch self {
        case .arrived, .renewed: tr("已放上拖放架")
        case .removed: tr("已移出拖放架")
        case .evicted(let count): tr("拖放架满了，移出最旧的 \(count) 张")
        case .cleared: tr("已清空拖放架")
        case .expanded, .collapsed, .layout: nil
        }
    }
}

/// 架子的样子。每有变化就收到一份完整的现状，照着摆；自己不记有哪些图、该不该显示。
/// 有图时才有它，换样式时换一个。用户的操作直接调 `ShelfComponent` 的方法，弱引用着它。
@MainActor protocol ShelfPresenting: AnyObject {
    /// 最后一张移出时先收到一次空清单，随即 `close()`。
    func update(_ scene: ShelfScene, _ change: ShelfChange)
    /// 接过键盘。此时已经展开。
    func focus()
    /// 那张图此刻在屏幕上的位置，结果提示摆在它旁边。看不见时为 nil。
    func spot(of item: ShelfItem) -> CGRect?
    /// 撤掉全部窗口与监听，之后不再用它。
    func close()
}
