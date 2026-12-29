import AppKit
import Contracts
import Look
import Words

/// 一张贴图的浮窗。显示时不抢键盘；用户点它、或用「用键盘操作贴图」后才接收按键，原应用始终是前台。
package final class PinPanel: NSPanel {
    package private(set) var zoom: CGFloat = 1
    /// 内容自己的尺寸。
    let natural: CGSize
    /// 100% 时的窗口尺寸，以及刚钉上时的值。图片恒为自己的尺寸；文字随拖角变化，「原尺寸」回到刚钉上时。
    private var base: CGSize, first: CGSize
    private var limits: ClosedRange<CGFloat>
    private let board: PinBoard, actions = NSMenu()
    private let toast = PinToast(), marks = PinMarks()
    /// 鼠标穿透：点击、滚动都落到后面的窗口，键盘不受影响。
    package private(set) var isThrough = false
    /// 指针在全局坐标里的位置。
    let pointer: () -> CGPoint
    var areas: () -> [CGRect] = { [] }
    /// 贴图不能盖住的那扇窗口的编号。
    var ceiling: () -> Int? = { nil }
    /// 每次打开菜单或按下快捷键时重新列出，编辑器停用后「再次编辑」因此自然消失（PIN-03）。
    var fill: () -> [NSMenuItem] = { [] }
    var onClose: () -> Void = {}, onFocus: () -> Void = {}, onBlur: () -> Void = {}, onCycle: (_ forward: Bool) -> Void = { _ in }
    /// 双击。没有别的可做就返回假，照常当作拖动。
    var onOpen: () -> Bool = { false }
    /// 指针移入或离开；位置或大小变了；菜单开着或收起；点了「取消穿透」。
    var onHover: (Bool) -> Void = { _ in }, onMove: () -> Void = {}, onResize: () -> Void = {}, onMenu: (_ isOpen: Bool) -> Void = { _ in }, onExitThrough: () -> Void = {}

    init(body: PinBoard.Body, title: String, pointer: @escaping () -> CGPoint) {
        self.pointer = pointer
        switch body {
        case .image(let view):
            natural = view.natural
            let long = max(natural.width, natural.height)
            limits = min(1, max(0.1, 40 / long))...8
        case .text(let view): natural = view.page.size; limits = 0.5...4
        }
        base = natural; first = natural
        board = PinBoard(body: body, label: title, menu: actions)
        super.init(contentRect: CGRect(origin: .zero, size: natural), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.title = title
        contentView = board
        initialFirstResponder = board
        level = .floating
        // 换桌面、进全屏后参考图仍在眼前。
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false
        isOpaque = false; backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        setAccessibilitySubrole(.floatingWindow)
        actions.delegate = self
        actions.autoenablesItems = false
        delegate = self
    }
    override package var canBecomeKey: Bool { Self.yields == 0 && !isEditing }
    private static var yields = 0
    /// 收起正拿着键盘的窗口时，系统会把键盘交给下一张贴图；这一刻都不接，键盘才回到原应用。
    static func yielding(_ body: () -> Void) { yields += 1; body(); yields -= 1 }
    /// 同上，一直管到这一轮做完：收窗的那边接下来还会再收一次、再关一次，每一次系统都会重新挑人。
    private static func yieldingThisTurn(_ body: () -> Void) { yields += 1; body(); Task { yields -= 1 } }
    override package var canBecomeMain: Bool { false }
    /// 系统默认会把窗口推离菜单栏，长图因此看不到顶。
    override package func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    // MARK: 尺寸与位置

    /// 所在屏幕的可见区域。
    var area: CGRect { PinLayout.home(of: frame, in: areas()) ?? frame }
    var page: TextPage? { if case .text(let view) = board.body { view.page } else { nil } }
    private var isImage: Bool { if case .image = board.body { true } else { false } }
    /// 刚钉上时摆到某处。图片按宽度换算缩放，文字按新宽度重新折行。
    func place(_ frame: CGRect) {
        if isImage { adopt(frame.width / natural.width) } else { base = frame.size; first = base }
        apply(frame)
    }
    /// 为放进屏幕而缩小。很长的图会低于平时的下限，下限跟着降，否则再点「缩小」反而变大。
    private func adopt(_ zoom: CGFloat) {
        self.zoom = zoom
        limits = min(limits.lowerBound, zoom)...limits.upperBound
    }
    private func apply(_ frame: CGRect) {
        // 窗口只有整点尺寸：左边与顶边不动，宽高向上取整。
        let top = frame.maxY.rounded(), size = Self.whole(frame.size)
        setFrame(CGRect(x: frame.minX.rounded(), y: top - size.height, width: size.width, height: size.height), display: true)
        board.needsLayout = true
        invalidateShadow()
        updateMarks()
        onResize()
    }
    private static func whole(_ size: CGSize) -> CGSize {
        CGSize(width: (size.width - 0.001).rounded(.up), height: (size.height - 0.001).rounded(.up))
    }
    package func setZoom(_ wanted: CGFloat, around anchor: CGPoint? = nil) {
        resize(to: abs(wanted - 1) < 0.02 ? 1 : wanted, around: anchor)   // 缩放一圈能回到原尺寸
    }
    /// 捏合与滚轮，每次只变一点。只在朝 100% 靠近时吸住：离开时也吸，慢慢捏就永远停在 100%。
    func zoom(by factor: CGFloat, around anchor: CGPoint) {
        let new = zoom * factor, isCrossing = (zoom - 1) * (new - 1) < 0
        resize(to: isCrossing || abs(new - 1) < min(0.02, abs(zoom - 1)) ? 1 : new, around: anchor)
    }
    var isOriginal: Bool { zoom == 1 && base == first }
    func restoreSize() { base = first; resize(to: 1) }

    private func resize(to wanted: CGFloat, around anchor: CGPoint? = nil) {
        let new = max(limits.lowerBound, min(limits.upperBound, wanted)), size = base.scaled(new)
        guard new != zoom || Self.whole(size) != frame.size else { return }
        zoom = new
        let anchor = anchor.flatMap { frame.insetBy(dx: -2, dy: -2).contains($0) ? $0 : nil } ?? CGPoint(x: frame.midX, y: frame.midY)
        // 够不着时只移动不缩小：窗口要与倍数一致，否则图片只露出一角。
        apply(PinLayout.rescued(PinLayout.scaled(frame, to: size, around: anchor), in: areas(), shrinking: false))
    }
    /// 拖角。图片等比缩放，文字改变折行宽度。
    func stretch(to size: CGSize, around anchor: CGPoint) {
        if isImage { return setZoom(max(size.width / natural.width, size.height / natural.height), around: anchor) }
        let size = CGSize(width: max(size.width, 80), height: max(size.height, 40))
        base = size.scaled(1 / zoom)
        apply(PinLayout.scaled(frame, to: size, around: anchor))
    }
    func isReachable(share: CGFloat) -> Bool { PinLayout.rescued(frame, in: areas(), share: share) == frame }
    /// 够不着时收回来，见 `PinLayout.rescued`。
    func rescue(share: CGFloat = 0) {
        let safe = PinLayout.rescued(frame, in: areas(), share: share)
        guard safe != frame else { return }
        // 按比例换算而不从窗口宽度倒推：窗口取过整，倒推会让原尺寸变成 101%。
        let ratio = safe.width / frame.width
        if isImage { adopt(zoom * ratio) } else { base = base.scaled(ratio) }
        apply(safe)
    }
    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        let next = frame.offsetBy(dx: dx, dy: dy), areas = areas(), seen = PinLayout.seen(frame, in: areas)
        if seen == 0 { return rescue() }
        // 推到只剩一点边就停住，不弹回屏幕中间。鼠标能放得更靠外，那时只拦住越推越少的方向。
        if PinLayout.isReachable(next, in: areas) || PinLayout.seen(next, in: areas) >= seen { setFrameOrigin(next.origin) }
    }

    // MARK: 显示

    /// 有询问或保存面板时排在它后面，否则到最前。只降层级不够：同一层里后显示的仍会压在上面。
    func show() { if let ceiling = ceiling() { order(.below, relativeTo: ceiling) } else { orderFrontRegardless() } }
    func hide() {
        board.isHovered = false   // 藏起来的窗口收不到指针移出
        Self.yielding { orderOut(nil) }
    }
    /// 用键盘选中，画出选中框。
    package func focus() { isKeyboardDriven = true; takeKey() }
    /// 只接过键盘，选中框照旧。正在编辑时键盘归画布。
    func takeKey() {
        if isEditing { show(); cover?.makeKey() } else { makeKeyAndOrderFront(nil); show() }
    }
    /// 正在用键盘操作。选中框只在这时出现：它是另一扇窗，鼠标拖动时跟不紧贴图。
    private var isKeyboardDriven = false { didSet { if isKeyboardDriven != oldValue { updateMarks() } } }
    override package func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { isKeyboardDriven = false }   // 赶在系统接管拖动之前收起
        super.sendEvent(event)
    }
    /// 把键盘还给原应用。系统没有「放弃键盘」的调用，收起再显示即可，子窗口会跟着收起、跟着回来。
    private func yieldKey() {
        Self.yielding { orderOut(nil) }
        show()
    }
    /// 不改透明度；正拿着键盘就交还。
    func setThrough(_ isOn: Bool) {
        isThrough = isOn; ignoresMouseEvents = isOn
        if isOn {
            board.isHovered = false   // 收不到鼠标的窗口也收不到指针移出
            if isKeyWindow { yieldKey() }
        }
        updateMarks()
    }
    /// 选中框与穿透的标记跟到现在的位置。
    func updateMarks() { marks.update(on: self, isFocused: isKeyWindow && isKeyboardDriven && !isEditing, isThrough: isThrough && !isEditing, in: area) }

    // MARK: 直接编辑

    /// 编辑那边正在上面盖着画布。贴图自己的操作都停用，也不接键盘。
    private(set) var isEditing = false
    /// 盖着的画布。只当普通窗口用，不认得它的类型；贴图藏起时系统可能不留着父子关系，所以另记一份。
    private(set) weak var cover: NSWindow?
    private var opacity: CGFloat = 1
    /// 编辑中按 100% 显示，做完恢复。
    func beginEditing() {
        isEditing = true
        board.isHovered = false
        opacity = alphaValue; alphaValue = 1
        updateMarks()
    }
    /// 画布盖着时指针进出不一定收得到，期间工具条也可能去过别的贴图，所以记着的进出不算数，按现在指没指着重报一遍。
    func endEditing(isPointed: Bool) {
        isEditing = false; cover = nil
        alphaValue = opacity
        updateMarks()
        board.isHovered = false; board.isHovered = isPointed
    }
    func show(_ image: ImageRef) { if case .image(let view) = board.body { view.show(image) } }
    private func isOwn(_ child: NSWindow) -> Bool { child is PinSidePanel || child === toast.panel }
    override package func addChildWindow(_ child: NSWindow, ordered place: NSWindow.OrderingMode) {
        super.addChildWindow(child, ordered: place)
        if isEditing, !isOwn(child) { cover = child }
    }
    /// 画布摘下来就是要收了。它正拿着键盘时在这里先藏好，键盘才回到原应用，不落到别的贴图上。
    override package func removeChildWindow(_ child: NSWindow) {
        super.removeChildWindow(child)
        if !isOwn(child), child.isKeyWindow { Self.yieldingThisTurn { child.orderOut(nil) } }
    }
    func dismiss() {
        fill = { [] }; onClose = {}; onFocus = {}; onBlur = {}; onCycle = { _ in }; areas = { [] }; ceiling = { nil }
        onOpen = { false }; onHover = { _ in }; onMove = {}; onResize = {}; onMenu = { _ in }; onExitThrough = {}
        toast.dismiss()
        board.clear()
        close()
        isEditing = false; cover = nil   // 还在等画布完成的不用再等
        marks.remove()   // 放在最后：关闭时交出键盘还会更新一次标记
    }
    /// 贴图没有自己的工具栏，操作结果在旁边短暂显示，并读给旁白。
    func notify(_ text: String, isError: Bool = false) {
        if isVisible { toast.show(text, over: frame, in: screen?.visibleFrame ?? frame, on: self, isError: isError) }
    }
    package var notice: String? { toast.text }

    override package func becomeKey() { super.becomeKey(); updateMarks(); onFocus() }
    override package func resignKey() { super.resignKey(); updateMarks(); onBlur() }

    // MARK: 按键

    override package func performClose(_ sender: Any?) { onClose() }
    /// 菜单里的快捷键就是贴图的快捷键，只写一处。
    override package func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        if isEditing { return false }
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers == "k" {
            openMenu(at: menuPoint, in: board)
            return true
        }
        menuNeedsUpdate(actions)
        return actions.performKeyEquivalent(with: event)
    }
    override package func keyDown(with event: NSEvent) {
        if isEditing { return }
        isKeyboardDriven = true
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 123: nudge(-step, 0)
        case 124: nudge(step, 0)
        case 125: nudge(0, -step)
        case 126: nudge(0, step)
        case 48: onCycle(!event.modifierFlags.contains(.shift))
        case 53: yieldKey()
        case 36, 76: openMenu(at: menuPoint, in: board)
        case 116, 121, 115, 119:
            guard case .text(let text) = board.body else { return super.keyDown(with: event) }
            switch event.keyCode {
            case 116: text.pageUp(nil)
            case 121: text.pageDown(nil)
            case 115: text.documentView?.scroll(.zero)
            default: text.documentView?.scroll(CGPoint(x: 0, y: text.documentView?.frame.height ?? 0))
            }
        default: super.keyDown(with: event)
        }
    }
    private var menuPoint: CGPoint { CGPoint(x: 8, y: board.bounds.height - 8) }
    /// 右键、键盘、工具条「更多」打开的都是这一份。
    func openMenu(at point: CGPoint, in view: NSView) { actions.popUp(positioning: nil, at: point, in: view) }
}

extension PinPanel: NSMenuDelegate, NSWindowDelegate {
    package func menuNeedsUpdate(_ menu: NSMenu) { menu.items = fill() }
    package func menuWillOpen(_ menu: NSMenu) { onMenu(true) }
    package func menuDidClose(_ menu: NSMenu) { onMenu(false) }
    package func windowDidMove(_ notification: Notification) { onMove() }
}

/// 带闭包的菜单项。
final class PinMenuItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, symbol: String? = nil, key: String = "", isOn: Bool = false, isEnabled: Bool = true, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: key)
        target = self
        self.isEnabled = isEnabled
        state = isOn ? .on : .off
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        if #available(macOS 27, *) { preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func choose() { run() }
}

/// 贴图下沿的一行提示，几秒后自己消失。作为子窗口跟着贴图移动和隐藏；再小的贴图也放得下。
/// 贴图已经关掉时单独显示在原处。
@MainActor final class PinToast {
    private(set) var panel: NSPanel?
    private var timer: Task<Void, Never>?
    private(set) var text: String?

    func show(_ text: String, over place: CGRect, in area: CGRect, on pin: NSPanel? = nil, isError: Bool) {
        dismiss()
        self.text = text
        let back = Self.plate(text, isError: isError), size = back.fittingSize
        let frame = PinLayout.clamp(CGRect(x: place.midX - size.width / 2, y: place.minY + 8, width: size.width, height: size.height), in: area)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.canHide = false
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.contentView = back
        self.panel = panel   // 先记下：贴图靠它分清是自己的提示还是画布
        if let pin { pin.addChildWindow(panel, ordered: .above) } else { panel.level = .floating; panel.orderFrontRegardless() }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 6 : 1.5))
            if !Task.isCancelled { self?.dismiss() }
        }
    }
    func dismiss() {
        timer?.cancel(); timer = nil; text = nil
        if let panel { panel.parent?.removeChildWindow(panel); panel.close() }
        panel = nil
    }
    /// 不放上屏幕也能画，测试用它。
    static func plate(_ text: String, isError: Bool) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12); label.isSelectable = false
        label.preferredMaxLayoutWidth = 260
        let icon = NSImageView(image: NSImage(systemSymbolName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", accessibilityDescription: isError ? tr("失败") : tr("完成")) ?? NSImage())
        icon.contentTintColor = isError ? .failure : .success
        let row = NSStackView(views: [icon, label])
        row.spacing = 6; row.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        let back = Plate(radius: 8)
        row.translatesAutoresizingMaskIntoConstraints = false
        back.addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: back.leadingAnchor), row.trailingAnchor.constraint(equalTo: back.trailingAnchor),
                                     row.topAnchor.constraint(equalTo: back.topAnchor), row.bottomAnchor.constraint(equalTo: back.bottomAnchor)])
        // 上下的 `edgeInsets` 撑不高它，折行的字会贴着边。一行的高度照画板，不动。
        if label.intrinsicContentSize.height > label.font!.pointSize * 2 {
            NSLayoutConstraint.activate([label.topAnchor.constraint(greaterThanOrEqualTo: back.topAnchor, constant: 6), label.bottomAnchor.constraint(lessThanOrEqualTo: back.bottomAnchor, constant: -6)])
        }
        return back
    }
    /// 窗口与底板一样大，阴影交给系统，理由同贴图控制条的底板。
    private final class Plate: FloatingPlate {
        override func updateLayer() { super.updateLayer(); layer?.shadowOpacity = 0 }
    }
}
