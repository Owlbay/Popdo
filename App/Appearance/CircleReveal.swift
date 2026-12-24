import AppKit

/// 能不能铺开要看的几样。测试传自己的：测试里的窗口从不显示。
@MainActor struct RevealConditions {
    var isShown: (NSWindow) -> Bool = { $0.isVisible && !$0.isMiniaturized && !$0.inLiveResize }
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// 内容有多少像素。
    var pixels: (NSView) -> CGFloat = { view in
        let scale = view.window?.backingScaleFactor ?? 1
        return view.bounds.width * scale * view.bounds.height * scale
    }
    var picture: (NSView) -> CGImage? = { view in
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: image)
        return image.cgImage
    }
    /// 只用来量拍图用了多久。
    var now: () -> TimeInterval = CACurrentMediaTime
    /// 从开始铺算起，最晚这时移走旧画面。
    var limit: TimeInterval = 0.6
}

/// 设置窗的内容容器：下面是界面，换外观的那一会儿上面盖着换之前的画面，中间一个越来越大的圆洞露出新的。
/// 盖着的那张不能放进 SwiftUI 的宿主视图：换外观重排后会被压到下面（实测）。
final class RevealContainer: NSView {
    var conditions = RevealConditions()
    private(set) var cover: RevealCover?

    init(_ content: NSView) {
        super.init(frame: content.frame)
        wantsLayer = true
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    static func around(_ view: NSView) -> RevealContainer? {
        sequence(first: view, next: \.superview).lazy.compactMap { $0 as? RevealContainer }.first
    }

    /// 拍下现在的画面盖住整个内容，之后再换外观。条件不合适就不盖，返回空；还没铺完的那张这时也移走。
    func hold() -> RevealCover? {
        guard let window, conditions.isShown(window), !conditions.reducesMotion(), case let pixels = conditions.pixels(self), pixels > 0, pixels <= 4_000_000 else { finish(); return nil }
        cover?.freeze()
        let start = conditions.now(), image = conditions.picture(self)
        guard let image, conditions.now() - start <= 0.25 else { finish(); return nil }   // 只丢这一次；按用时估下次的话，机器忙过一次就再也没有动效
        finish()
        let cover = RevealCover(image, frame: bounds)
        addSubview(cover)
        self.cover = cover
        return cover
    }
    /// 新外观已经换好：排好、画好，再从这一格的中心挖开。
    func open(_ cover: RevealCover, from origin: AppearanceOrigin) {
        guard cover === self.cover else { return }
        layoutSubtreeIfNeeded()
        window?.displayIfNeeded()
        cover.open(at: cover.convert(origin.point, from: origin.view)) { [weak self, weak cover] in self?.finish(cover) }
        DispatchQueue.main.asyncAfter(deadline: .now() + conditions.limit) { [weak self, weak cover] in self?.finish(cover) }   // 系统的回调不保证来
    }
    /// 移走旧画面，可以重复调用。
    func finish() {
        cover?.removeFromSuperview()
        cover = nil
    }
    /// 只移走这一张：迟到的回调不能拿掉后来盖上的。
    private func finish(_ cover: RevealCover?) { if let cover, cover === self.cover { finish() } }

    // MARK: 窗口变了就不再盖着

    override func setFrameSize(_ size: NSSize) {
        if size != frame.size { finish() }
        super.setFrameSize(size)
    }
    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        finish()
        let center = NotificationCenter.default
        for name in [NSWindow.willStartLiveResizeNotification, NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification, NSWindow.willEnterFullScreenNotification,
                     NSWindow.willExitFullScreenNotification, NSWindow.willMiniaturizeNotification, NSWindow.willCloseNotification] {
            if let old = self.window { center.removeObserver(self, name: name, object: old) }
            if let window { center.addObserver(self, selector: #selector(windowChanged), name: name, object: window) }
        }
    }
    @objc private func windowChanged() { finish() }
}

/// 盖在上面的旧画面。只是一张图：点击穿过去，不接焦点，旁白里没有它。
final class RevealCover: NSView {
    let hole = CAShapeLayer()
    private let image: CGImage

    init(_ image: CGImage, frame: CGRect) {
        self.image = image
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        hole.fillRule = .evenOdd
        hole.frame = bounds
        hole.path = path(.zero, 0)
        layer?.mask = hole
        setAccessibilityElement(false)
        setAccessibilityHidden(true)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }
    /// 图放在这里：换外观时每个视图都被标成要重画，写在别处会被清掉。
    override func updateLayer() { layer?.contents = image }

    /// 除了这个圆，其余都盖着。
    private func path(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        return path
    }
    /// - Parameter center: 自己的坐标，左上角为原点。
    func open(at center: CGPoint, done: @escaping () -> Void) {
        let corners = [bounds.minX, bounds.maxX].flatMap { x in [bounds.minY, bounds.maxY].map { hypot(x - center.x, $0 - center.y) } }
        let grow = CABasicAnimation(keyPath: "path"), end = path(center, corners.max()! + 2)
        grow.fromValue = path(center, 0); grow.toValue = end
        grow.duration = 0.37
        grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0.3, 0.4, 1)
        still {
            CATransaction.setCompletionBlock(done)
            hole.path = end
            hole.add(grow, forKey: "reveal")
        }
    }
    /// 停在屏幕上现在的大小，马上提交：接下来主线程要忙着拍图，屏幕上的圆还在自己变大。
    func freeze() {
        let now = hole.presentation()?.path ?? path(.zero, 0)   // 空：还没在屏幕上出现过。这时 hole.path 已是终点，不能拿来用
        still {
            hole.path = now
            hole.removeAllAnimations()
        }
        CATransaction.flush()
    }
    private func still(_ body: () -> Void) {
        CATransaction.begin(); defer { CATransaction.commit() }
        CATransaction.setDisableActions(true)
        body()
    }
}
