import AppKit
import Contracts
import Look
import TranslateCommon
import Words

/// 读到的可观察状态一变就再跑一遍，直到 `target` 没了。
@MainActor func follow<Target: AnyObject & Sendable>(_ target: Target, _ update: @escaping @MainActor (Target) -> Void) {
    withObservationTracking { update(target) } onChange: { [weak target] in
        Task { @MainActor in if let target { follow(target, update) } }
    }
}
/// 单色图标。不用调色板着色：那样「显示器」这类分层图标会被填实。
private func plainSymbol(_ name: String, _ size: CGFloat) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular).applying(.preferringMonochrome()))
}
/// 上好色的图标，给现画现用的按钮与菜单。图片按外观缓存颜色，换主题不会重画，长期留着的用 `symbolView`。
private func symbolImage(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImage? {
    guard let symbol = plainSymbol(name, size) else { return nil }
    return NSImage(size: symbol.size, flipped: false) { rect in
        symbol.draw(in: rect)
        color.setFill()
        rect.fill(using: .sourceAtop)
        return true
    }
}
/// 只是装饰，旁边的字说得清：旁白跳过，不然会念系统给这张图写的英文。
@MainActor func symbolView(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImageView {
    let view = NSImageView()
    view.image = plainSymbol(name, size)
    view.contentTintColor = color
    view.cell?.setAccessibilityElement(false)
    return view
}

/// 面板里写字的按钮。字、图标、主次会跟着状态变，Look 的 `FloatingBarButton` 造好就定了，所以另写。
final class PanelButton: NSButton {
    enum Style { case primary, plain, popup }
    struct Face: Equatable { var title: String, symbol: String? = nil, style = Style.plain }
    var face: Face { didSet { if face != oldValue { refresh() } } }
    private let height: CGFloat, name: String?, run: (PanelButton) -> Void
    /// 给的地方不够宽，字要收短。图标先让出来，全文在悬停说明里。
    private var isCut: Bool { bounds.width < intrinsicContentSize.width }
    private var symbol: String? { isCut ? nil : face.symbol }
    private var isHovered = false { didSet { needsDisplay = true } }

    /// - Parameter name: 旁白念的名称；不给就念按钮上的字。
    init(_ face: Face, name: String? = nil, height: CGFloat = 28, run: @escaping (PanelButton) -> Void) {
        self.face = face; self.name = name; self.height = height; self.run = run
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        target = self; action = #selector(tapped)
        if face.style == .popup { cell?.setAccessibilityRole(.popUpButton) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        refresh()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    private func refresh() {
        title = face.title
        // 旁白读的是 cell，写在视图上不起作用。
        cell?.setAccessibilityLabel(name ?? face.title)
        if name != nil { cell?.setAccessibilityValue(face.title) }
        invalidateIntrinsicContentSize()
        superview?.needsLayout = true
        needsDisplay = true
        explain()
    }
    private func explain() { toolTip = isCut ? face.title : name }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); explain() }

    private var text: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: face.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: face.style == .popup ? .regular : .medium), .foregroundColor: ink, .paragraphStyle: paragraph,
        ])
    }
    private var ink: NSColor { face.style == .primary ? .alternateSelectedControlTextColor : .labelColor }
    /// 左右留白、图标占位、上下箭头占位。
    private func metrics(_ symbol: String?) -> (left: CGFloat, icon: CGFloat, chevron: CGFloat, right: CGFloat) {
        let isPopup = face.style == .popup
        return (isPopup ? (symbol == nil ? 11 : 8) : 12, symbol == nil ? 0 : 21, isPopup ? 21 : 0, isPopup ? 6 : 12)
    }
    private func width(_ symbol: String?) -> CGFloat {
        let metrics = metrics(symbol)
        return ceil(text.size().width) + metrics.left + metrics.icon + metrics.chevron + metrics.right
    }
    override var intrinsicContentSize: NSSize { NSSize(width: width(face.symbol), height: height) }
    /// 图标让出来以后，字还完整的最小宽度。
    var leastWidth: CGFloat { width(nil) }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    private var shape: NSBezierPath { NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { shape.fill() }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setAlpha(isEnabled ? 1 : 0.45)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }
        (face.style == .primary ? NSColor.controlAccentColor : .control).setFill(); shape.fill()
        if isEnabled, isHighlighted || isHovered { (isHighlighted ? NSColor.secondarySystemFill : .tertiarySystemFill).setFill(); shape.fill() }
        let symbol = symbol, metrics = metrics(symbol), text = text, size = text.size()
        func icon(_ name: String, _ color: NSColor, _ points: CGFloat, in box: CGRect) {
            guard let image = symbolImage(name, points, color) else { return }
            image.draw(in: CGRect(x: box.midX - image.size.width / 2, y: box.midY - image.size.height / 2, width: image.size.width, height: image.size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if let symbol { icon(symbol, ink, symbol == "stop.fill" ? 9 : 12, in: CGRect(x: metrics.left, y: 0, width: 15, height: bounds.height)) }
        let x = metrics.left + metrics.icon
        text.draw(with: CGRect(x: x, y: (bounds.height - size.height) / 2, width: max(bounds.width - x - metrics.chevron - metrics.right, 0), height: size.height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if metrics.chevron > 0 { icon("chevron.up.chevron.down", .quiet, 9, in: CGRect(x: bounds.width - metrics.right - 15, y: 0, width: 15, height: bounds.height)) }
    }
    @objc private func tapped() { run(self) }
    /// 键盘按下。
    func press() { sendAction(action, to: target) }
}
/// 对调比别的图标按钮窄一点。
final class SwapButton: FloatingBarButton {
    override var intrinsicContentSize: NSSize { NSSize(width: 30, height: 32) }
}

// MARK: 菜单

enum PanelMenus {
    /// - Parameters:
    ///   - selected: 打勾的一项；自动检测是 nil。
    ///   - hasAuto: 源语言才有「自动检测」。
    @MainActor static func languages(_ options: [LanguageOption], selected: LanguageID?, hasAuto: Bool, choose: @escaping @MainActor (LanguageID?) -> Void) -> NSMenu {
        let menu = NSMenu(), known = Dictionary(options.map { ($0.id, $0) }) { first, _ in first }
        menu.autoenablesItems = false
        if hasAuto {
            menu.addItem(MenuItem(tr("自动检测"), isOn: selected == nil) { choose(nil) })
            menu.addItem(.separator())
        }
        let font = menu.font ?? .menuFont(ofSize: 0)
        let edge = known.keys.map { NSAttributedString(string: Languages.name($0), attributes: [.font: font]).size().width }.max() ?? 0
        for id in Languages.sorted(known.keys) {
            let item = MenuItem(Languages.name(id), isOn: selected == id) { choose(id) }
            if known[id]?.needsDownload == true {
                let icon = NSTextAttachment()
                icon.image = symbolImage("arrow.down.to.line", 11, .quiet)
                item.trail(NSAttributedString(attachment: icon), width: 14, after: edge, font)
                item.setAccessibilityLabel(tr("\(Languages.name(id))，需要下载语言包"))
            }
            menu.addItem(item)
        }
        return menu
    }
    /// 选区里的卡把两边的语言并成一个按钮。
    @MainActor static func direction(from: NSMenu, to: NSMenu) -> NSMenu {
        let menu = NSMenu()
        for (title, languages) in [(tr("源语言"), from), (tr("目标语言"), to)] { menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = languages }
        return menu
    }
    /// 「仅这次」的几条路线。
    @MainActor static func routes(_ model: PanelModel, settings: (@MainActor () -> Void)? = nil) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if !model.routes.isEmpty { menu.addItem(.sectionHeader(title: tr("仅这次"))) }
        let font = menu.font ?? .menuFont(ofSize: 0)
        let edge = model.routes.map { NSAttributedString(string: $0.title, attributes: [.font: font]).size().width }.max() ?? 0
        for route in model.routes {
            let item = MenuItem(route.title, symbol: route.symbol, isOn: route.id == model.route.id) { [weak model] in model?.setRoute(route) }
            item.isEnabled = route.state == .ready
            if case .issue(let reason) = route.state {
                let text = NSAttributedString(string: reason, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.failure])
                item.trail(text, width: ceil(text.size().width), after: edge, font, .disabledControlTextColor)
                item.setAccessibilityLabel(tr("\(route.title)，\(reason)"))
            }
            menu.addItem(item)
        }
        if model.canReveal {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            menu.addItem(MenuItem(tr("服务设置…"), run: settings ?? { [weak model] in model?.openServices() }))
        }
        return menu
    }
}
/// 从按钮下面弹菜单，窗口与选区里的卡共用。
@MainActor final class PanelMenuOpener {
    private let model: PanelModel
    /// 「服务设置…」要先做别的时给。
    var openServices: (@MainActor () -> Void)?
    /// 真的弹出来。测试换成只记录的。
    var pop: @MainActor (NSMenu, NSView) -> Void = { $1.drop($0) }
    /// 已经要弹一张、还没弹出来，连按不再要一张。
    private var shown: NSMenu?, isPending = false
    init(_ model: PanelModel) { self.model = model }

    func routes(from button: NSView) {
        if isPending { return }
        isPending = true
        show(from: button) { [model, openServices] in PanelMenus.routes(model, settings: openServices) }
    }
    func languages(isSource: Bool, from button: NSView) { load(from: button) { isSource ? $0 : $1 } }
    func direction(from button: NSView) { load(from: button) { PanelMenus.direction(from: $0, to: $1) } }
    /// 语言清单要问引擎，问到了才弹。
    private func load(from button: NSView, _ make: @escaping @MainActor (_ from: NSMenu, _ to: NSMenu) -> NSMenu) {
        if isPending { return }
        isPending = true
        Task { [weak self, weak button, model] in
            let lists = await model.languages()
            guard let self else { return }
            guard let button else { return isPending = false }
            show(from: button) {
                make(PanelMenus.languages(lists.from, selected: model.from, hasAuto: true) { model.setSource($0) },
                     PanelMenus.languages(lists.to, selected: model.to, hasAuto: false) { if let id = $0 { model.setTarget(id) } })
            }
        }
    }
    /// 不在任务里弹：菜单开着时会占住主线程上的任务。「截图翻译」的回车就是从任务里来的。
    private func show(from button: NSView, _ make: @escaping @MainActor () -> NSMenu) {
        RunLoop.main.perform { [weak self, weak button] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPending = false
                guard let button, button.window != nil else { return }   // 等的时候收了
                let menu = make()
                self.shown = menu
                self.pop(menu, button)
                self.shown = nil
            }
        }
    }
    func close() { shown?.cancelTracking() }
}
final class MenuItem: NSMenuItem {
    private let run: @MainActor () -> Void
    init(_ title: String, symbol: String? = nil, isOn: Bool = false, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
        state = isOn ? .on : .off
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if #available(macOS 27, *) { preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
        }
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @MainActor @objc private func choose() { run() }
    /// 右边对齐的一小段。菜单项自带的角标只能写字，不能上色、不能放图标。
    @MainActor func trail(_ tail: NSAttributedString, width: CGFloat, after edge: CGFloat, _ font: NSFont, _ color: NSColor? = nil) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: ceil(edge) + 28 + width)]
        let text = NSMutableAttributedString(string: title + "\t", attributes: color.map { [.font: font, .foregroundColor: $0] } ?? [.font: font])
        text.append(tail)
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        attributedTitle = text
    }
}
extension NSView {
    /// 在控件下面弹出，左边对齐。
    func drop(_ menu: NSMenu) {
        guard window != nil else { return }
        menu.minimumWidth = bounds.width
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: isFlipped ? bounds.maxY + 4 : -4), in: self)
    }
}
