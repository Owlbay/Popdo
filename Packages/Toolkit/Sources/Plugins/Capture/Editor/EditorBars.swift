import AppKit
import Contracts
import Look
import SwiftUI
import Words

/// 顶栏与浮条能发起的操作，由窗口控制器实现。
@MainActor protocol EditorCommands: AnyObject {
    func undo()
    func redo()
    func copyImage()
    func copyAndClose()
    func save()
    func handOff(_ action: ActionDescriptor)
    func startLive(_ action: ActionDescriptor)
    func pickImage()
    func openClipboard()
    func fit()
    func zoom(to zoom: CGFloat)
    func zoomIn()
    func zoomOut()
    /// 这条提示要给出的下一步。
    func remedy(for notice: Canvas.Notice) -> Remedy?
}
/// 失败提示上的下一步。
enum Remedy { case saveAgain, pickImage, pickAnother }

/// 读到的可观察状态一变就再跑一遍，直到 `target` 没了。
@MainActor func follow<Target: AnyObject & Sendable>(_ target: Target, _ update: @escaping @MainActor (Target) -> Void) {
    withObservationTracking { update(target) } onChange: { [weak target] in
        Task { @MainActor in if let target { follow(target, update) } }
    }
}
private func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight))
}
@MainActor private func menuItem(_ title: String, symbol: String? = nil, key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, isOn: Bool = false, isEnabled: Bool = true,
                                 run: @escaping @MainActor () -> Void) -> NSMenuItem {
    let item = ClosureItem(title, key, run)
    item.keyEquivalentModifierMask = modifiers
    item.state = isOn ? .on : .off
    item.isEnabled = isEnabled
    if let symbol {
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
    }
    return item
}
private final class ClosureItem: NSMenuItem {
    private let run: @MainActor () -> Void
    init(_ title: String, _ key: String, _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: key)
        target = self
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @MainActor @objc private func choose() { run() }
}

// MARK: 顶栏

/// 与红绿灯同一行的工具栏。变窄时依次收进「更多」：保存、交接、撤销重做、工具（从末尾往前）；正在用的工具、更多、复制始终在。
final class TopBar: NSView {
    static let height: CGFloat = 52
    private static let gap: CGFloat = 2, margin: CGFloat = 12, beforeCopy: CGFloat = 8, spacer: CGFloat = 14
    private let canvas: Canvas
    private unowned let commands: any EditorCommands
    private var tools: [Tool: FloatingBarButton] = [:]
    private let undo: FloatingBarButton, redo: FloatingBarButton, separator = FloatingBarSeparator(), copy: FloatingBarButton
    private let save: FloatingBarButton, more: FloatingBarButton
    private var offers: [(action: ActionDescriptor, button: FloatingBarButton)] = []
    private weak var openMenu: NSMenu?
    /// 这个宽度下收进「更多」的。
    private var folded: (tools: [Tool], hasHistory: Bool, offers: [ActionDescriptor], hasSave: Bool) = ([], false, [], false)
    /// 全屏时红绿灯不在这一行，空位收掉。
    var hasLights = true { didSet { needsLayout = true } }

    init(canvas: Canvas, commands: any EditorCommands) {
        self.canvas = canvas; self.commands = commands
        undo = FloatingBarButton(tr("撤销"), symbol: "arrow.uturn.backward", key: "⌘Z") { [unowned commands] in commands.undo() }
        redo = FloatingBarButton(tr("重做"), symbol: "arrow.uturn.forward", key: "⇧⌘Z") { [unowned commands] in commands.redo() }
        copy = CopyButton(tr("复制"), key: "⌘C") { [unowned commands] in commands.copyImage() }
        save = FloatingBarButton(tr("保存"), symbol: "square.and.arrow.down", key: "⌘S") { [unowned commands] in commands.save() }
        var open: () -> Void = {}
        more = FloatingBarButton(tr("更多"), symbol: "ellipsis") { open() }
        super.init(frame: .zero)
        open = { [weak self] in self?.showMenu() }
        more.cell?.setAccessibilityRole(.menuButton)
        for tool in Tool.bar {
            let button = tool.button(for: canvas)
            tools[tool] = button
            addSubview(button)
        }
        [undo, redo, separator, save, more, copy].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(tr("标注工具栏"))
        follow(self) { $0.refresh() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        for (tool, button) in tools where button.isOn != (canvas.tool == tool) { button.isOn = canvas.tool == tool }
        undo.isEnabled = canvas.canUndo
        redo.isEnabled = canvas.canRedo
        copy.isEnabled = !canvas.isCropping
        save.isEnabled = !canvas.isCropping
        // 按钮不跟着变宽，免得每复制一次整排都挪一下。
        let caption = canvas.isCopying ? CopyButton.busy : tr("复制")
        if copy.title != caption { copy.attributedTitle = NSAttributedString(string: caption, attributes: copy.attributedTitle.attributes(at: 0, effectiveRange: nil)) }
        if canvas.offers.map(\.id) != offers.map(\.action.id) {
            offers.forEach { $0.button.removeFromSuperview() }
            offers = canvas.offers.map { action in (action, FloatingBarButton(action.title, symbol: action.symbol) { [unowned commands] in commands.handOff(action) }) }
            offers.forEach { addSubview($0.button) }
        }
        for (action, button) in offers {
            button.isEnabled = canHandOff
            button.toolTip = canvas.delivering ?? action.title   // 灰着的时候说明在等什么
        }
        needsLayout = true
    }
    private var canHandOff: Bool { !canvas.isCropping && canvas.delivering == nil }

    /// 工具从哪里开始排。
    private var left: CGFloat {
        let lights = hasLights ? window?.standardWindowButton(.zoomButton) : nil
        return lights.map { convert($0.bounds, from: $0).maxX + 18 } ?? Self.margin
    }
    /// 「复制」左边的，从左到右。
    private func trailing(_ hasHistory: Bool, _ handoffs: [NSView], _ hasSave: Bool) -> [NSView] {
        let outputs = handoffs + (hasSave ? [save] : [])
        return (hasHistory ? [undo, redo] : []) + (hasHistory && !outputs.isEmpty ? [separator] : []) + outputs + [more]
    }
    private func needed(_ views: [NSView]) -> CGFloat {
        views.reduce(left + Self.beforeCopy + copy.intrinsicContentSize.width + Self.margin) { $0 + $1.intrinsicContentSize.width + Self.gap }
    }
    /// 全部按钮都摆在外面要多宽，工具与右侧之间留一段空。
    var fullWidth: CGFloat { (needed(Tool.bar.map { tools[$0]! } + trailing(true, offers.map(\.button), true)) + Self.spacer).rounded(.up) }

    override func layout() {
        super.layout()
        var shown = Tool.bar, handoffs = offers, hasHistory = true, hasSave = true
        func right() -> [NSView] { trailing(hasHistory, handoffs.map(\.button), hasSave) }
        while needed(shown.map { tools[$0]! } + right()) > bounds.width {
            if hasSave { hasSave = false }
            // 结果还跟着原图的先收，交出去就独立的（钉住）留到最后。
            else if !handoffs.isEmpty { handoffs.remove(at: handoffs.lastIndex { $0.action.followsSource } ?? handoffs.count - 1) }
            else if hasHistory { hasHistory = false }
            else if let last = shown.lastIndex(where: { $0 != canvas.tool }) { shown.remove(at: last) }
            else { break }
        }
        folded = (Tool.bar.filter { !shown.contains($0) }, !hasHistory, offers.map(\.action).filter { action in !handoffs.contains { $0.action.id == action.id } }, !hasSave)

        func place(_ view: NSView, _ x: CGFloat) {
            let size = view.intrinsicContentSize
            view.frame = CGRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        }
        var x = left
        let rest = right()
        for tool in shown { place(tools[tool]!, x); x += tools[tool]!.frame.width + Self.gap }
        x = bounds.width - Self.margin - copy.intrinsicContentSize.width
        place(copy, x)
        x -= Self.beforeCopy
        for view in rest.reversed() { x -= view.intrinsicContentSize.width; place(view, x); x -= Self.gap }
        let visible = shown.map { tools[$0]! } + rest + [copy]
        for view in subviews where view.isHidden != !visible.contains(view) { view.isHidden.toggle() }
    }

    // MARK: 更多
    func menu() -> NSMenu {
        let menu = NSMenu(), canExport = !canvas.isCropping
        menu.autoenablesItems = false
        func add(_ items: [NSMenuItem]) {
            if menu.numberOfItems > 0, !items.isEmpty { menu.addItem(.separator()) }
            items.forEach(menu.addItem)
        }
        func offer(_ action: ActionDescriptor) -> NSMenuItem { menuItem(action.title, symbol: action.symbol, isEnabled: canHandOff) { [commands] in commands.handOff(action) } }
        add(folded.tools.map { tool in
            menuItem(tool.title, symbol: tool.symbol, key: tool.key.name.lowercased(), [], isOn: canvas.tool == tool) { [canvas] in canvas.select(tool) }
        })
        if folded.hasHistory {
            add([menuItem(tr("撤销"), symbol: "arrow.uturn.backward", key: "z", isEnabled: canvas.canUndo) { [commands] in commands.undo() },
                 menuItem(tr("重做"), symbol: "arrow.uturn.forward", key: "z", [.command, .shift], isEnabled: canvas.canRedo) { [commands] in commands.redo() }])
        }
        add(folded.offers.map(offer)
            + (folded.hasSave ? [menuItem(tr("保存…"), symbol: "square.and.arrow.down", key: "s", isEnabled: canExport) { [commands] in commands.save() }] : [])
            + [menuItem(tr("复制并关闭"), symbol: "doc.on.doc", key: "\r", isEnabled: canExport) { [commands] in commands.copyAndClose() }])
        add([menuItem(tr("选图片…"), symbol: "folder", key: "o") { [commands] in commands.pickImage() },
             menuItem(tr("打开剪贴板图片"), symbol: "list.clipboard") { [commands] in commands.openClipboard() }])
        if !canvas.liveOffers.isEmpty {
            // 只交出屏幕位置，图上的标注带不过去（XFR-03）。
            add([.sectionHeader(title: tr("录制画面不含刚才的标注和遮挡"))] + canvas.liveOffers.map { action in
                menuItem(action.title, symbol: action.symbol, isEnabled: canHandOff) { [commands] in commands.startLive(action) }
            })
        }
        return menu
    }
    private func showMenu() {
        let menu = menu()
        openMenu = menu
        more.highlight(true)
        menu.popUp(positioning: nil, at: CGPoint(x: more.bounds.width + 8 - menu.size.width, y: more.bounds.maxY + 6 + 5), in: more)   // 菜单第一项上面自带 5 点
        more.highlight(false)
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { openMenu?.cancelTracking() }   // 菜单开着时被关闭
    }

    /// 按看到的次序。交接按钮是后加的，子视图的次序不对。
    var stops: [NSControl] { rowStops }

    // MARK: 当标题栏用
    // 它盖在真正的标题栏上，拖动与双击要自己接。
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // 不在前台的窗口也能直接拖走
    override func mouseDown(with event: NSEvent) {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        guard event.clickCount == 2 else { return window.performDrag(with: event) }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {   // 「系统设置 › 桌面与程序坞」里的选择
        case "Minimize": window.performMiniaturize(nil)
        case "None": break
        default: window.performZoom(nil)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.topBar.setFill(); bounds.fill()
        NSColor.separatorColor.setFill(); CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}
/// 「复制中」写得下就与平时一样宽；英文的长，一开始就留够，免得字贴着边。
private final class CopyButton: FloatingBarButton {
    static let busy = tr("复制中")
    private static let least = ceil(NSAttributedString(string: busy, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).size().width) + 10
    override var intrinsicContentSize: NSSize { NSSize(width: max(super.intrinsicContentSize.width, Self.least), height: super.intrinsicContentSize.height) }
}
extension NSView {
    /// 一排控件里可用键盘停留的，从左到右。
    var rowStops: [NSControl] { keyStops.sorted { $0.convert(CGPoint.zero, to: self).x < $1.convert(CGPoint.zero, to: self).x } }
}
extension Tool {
    /// 图标说不清的用法，旁白会念。
    fileprivate var hint: String? {
        switch self {
        case .select: tr("点一下对象即可选中：拖动移动，拖把手调整大小，双击文字修改，⌫ 删除")
        case .redact: tr("遮挡始终盖在最上层，复制和保存后无法还原")
        case .crop: tr("拖出范围或拖动边框")
        default: nil
        }
    }
    @MainActor func button(for canvas: Canvas) -> FloatingBarButton {
        let button = FloatingBarButton(title, symbol: symbol, key: key.name) { [unowned canvas] in canvas.select(self) }
        button.cell?.setAccessibilityHelp(hint)
        return button
    }
}

// MARK: 画布与浮条

/// 整块画布，上面浮着样式条、缩放条与结果提示。浮条各占自己那一小块，其余地方都点得到画布。
final class Stage: NSView {
    private static let inset: CGFloat = 14
    private let canvas: Canvas, scroll: CanvasScrollView
    private weak var commands: (any EditorCommands)?   // 窗口收起之后还可能刷新一次
    private let shade = Shade(), style = FloatingPlate(elevation: .canvas), styleBar: NSHostingView<StyleBar>, zoom: ZoomBar
    private var notice: (value: Canvas.Notice, bar: NoticeBar)?

    init(_ scroll: CanvasScrollView, canvas: Canvas, commands: any EditorCommands) {
        self.canvas = canvas; self.commands = commands; self.scroll = scroll
        styleBar = NSHostingView(rootView: StyleBar(canvas: canvas)); zoom = ZoomBar(commands)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true   // 放大后图像的阴影不画到顶栏上
        styleBar.safeAreaRegions = []
        style.addSubview(styleBar)
        [shade, scroll, style, zoom].forEach(addSubview)
        style.setAccessibilityElement(true); style.setAccessibilityRole(.group); style.setAccessibilityLabel(tr("样式"))
        for (name, view) in [(NSView.boundsDidChangeNotification, scroll.contentView), (NSView.frameDidChangeNotification, scroll.canvasView)] {
            NotificationCenter.default.addObserver(self, selector: #selector(imageMoved), name: name, object: view)
        }
        follow(self) { $0.refresh() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.stage.cgColor }

    /// 浮条上可用键盘停留的控件：样式、结果提示、缩放。
    var stops: [NSControl] { ([style, notice?.bar, zoom] as [NSView?]).compactMap(\.self).flatMap(\.rowStops) }
    /// 是不是裁剪条上的按钮。
    func isCropping(_ control: NSControl) -> Bool { canvas.isCropping && control.isDescendant(of: style) }

    private func refresh() {
        let isStyling = canvas.isCropping || canvas.styledTool != .select
        if style.isHidden == isStyling { giveBackFocus(from: style); style.isHidden = !isStyling }
        _ = (canvas.cropping, canvas.style.isBrush, canvas.tiers.count)   // 换了内容，条的宽度跟着变
        // 样式条换内容时，SwiftUI 会撤掉正聚焦的按钮，焦点落到窗口上。先让它换完再看。
        styleBar.layoutSubtreeIfNeeded()
        if let window, window.firstResponder === window { window.makeFirstResponder(scroll.canvasView) }
        zoom.percent = Int((canvas.zoom * 100).rounded())
        if notice?.value != canvas.notice {
            if let bar = notice?.bar { giveBackFocus(from: bar); bar.removeFromSuperview() }
            notice = nil
            if let value = canvas.notice, let commands {
                let bar = NoticeBar(value, remedy: commands.remedy(for: value), commands) { [unowned canvas] in canvas.notice = nil }
                notice = (value, bar)
                addSubview(bar)
            }
        }
        needsLayout = true
    }
    /// 键盘焦点所在的浮条撤走时还给画布，否则按键没人接。
    private func giveBackFocus(from bar: NSView) {
        if let focused = window?.firstResponder as? NSView, focused.isDescendant(of: bar) { window?.makeFirstResponder(scroll.canvasView) }
    }
    override func layout() {
        super.layout()
        // 三条都按内容现算大小：靠约束的话，内容在布局途中变了要晚一拍才跟上。
        // 放不下时先收紧间距，再把字收成图标。已经收过的另量一条没收的，才知道能不能放回去。
        let available = bounds.width - 2 * Self.inset, isReduced = styleBar.rootView.isCompact || styleBar.rootView.isTight
        let isCompact = bounds.width < 700 || (isReduced ? NSHostingView(rootView: StyleBar(canvas: canvas)) : styleBar).fittingSize.width > available
        if styleBar.rootView.isCompact != isCompact { styleBar.rootView.isCompact = isCompact }
        let full = styleBar.fittingSize.width + (styleBar.rootView.isTight ? StyleBar.saving : 0)
        if styleBar.rootView.isTight != (full > available) { styleBar.rootView.isTight.toggle() }
        func centered(_ size: CGSize, _ y: CGFloat) -> CGRect { CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: y, width: size.width, height: size.height) }
        style.frame = centered(CGSize(width: styleBar.fittingSize.width, height: StyleBar.height), bounds.height - Self.inset - StyleBar.height)
        styleBar.frame = style.bounds
        let size = zoom.fittingSize
        zoom.frame = CGRect(x: bounds.width - Self.inset - size.width, y: Self.inset, width: size.width, height: size.height)
        if let bar = notice?.bar {
            // 居中的提示左右各让出一条缩放条的位置。两行还写不下（英文长、按钮多）就不再居中，往左借。
            let side = Self.inset + size.width + 10, room = bounds.width - 2 * side, isWide = bar.isCut(in: room)
            bar.room = isWide ? bounds.width - side - Self.inset : room
            bar.frame = centered(bar.fittingSize, Self.inset)
            if isWide { bar.frame.origin.x = min(bar.frame.minX, bounds.width - side - bar.frame.width) }
        }
        scroll.frame = bounds
        scroll.layoutSubtreeIfNeeded()
        imageMoved()
    }
    /// 垫在图像底下。不放进滚动视图：那里的一切都跟着放大，阴影会越放越粗。
    @objc private func imageMoved() {
        let image = convert(scroll.canvasView.bounds, from: scroll.canvasView)
        if shade.frame != image { shade.frame = image }
    }
}
private final class Shade: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.stage.cgColor   // 图像透明处露出的仍是画布的颜色
        layer?.shadowColor = .black
        layer?.shadowOpacity = 0.2
        layer?.shadowRadius = 7
        layer?.shadowOffset = CGSize(width: 0, height: -2)
    }
    override func layout() { super.layout(); layer?.shadowPath = CGPath(rect: bounds, transform: nil) }
}

/// 当前工具或选中对象的样式；裁剪时是尺寸与确认按钮。
struct StyleBar: View {
    @Bindable var canvas: Canvas
    /// 窗口窄、或照平时的间距放不下（英文长）时收紧间距，最长的马赛克条才放得下。
    var isCompact = false
    /// 收紧了还放不下（英文长）：「可能被还原」只留图标，说明在悬停提示和旁白里。
    var isTight = false
    static let height: CGFloat = 42
    private static let warning = tr("可能被还原"), icon: CGFloat = 16
    /// 收成图标省下多宽。
    static let saving = ceil(NSAttributedString(string: warning, attributes: [.font: NSFont.systemFont(ofSize: 12)]).size().width) - icon

    var body: some View {
        HStack(spacing: isCompact ? 7 : 18) {
            if let rect = canvas.cropping {
                let size = "\(Int(rect.integral.width)) × \(Int(rect.integral.height))"
                Text(verbatim: size).font(.system(size: 13)).monospacedDigit().accessibilityLabel(tr("\(size) 像素"))
                Rule()
                HStack(spacing: 6) {
                    PlateButton(name: tr("取消"), isPrimary: false, key: "Esc") { [unowned canvas] in canvas.cancelCrop() }
                    PlateButton(name: tr("裁剪"), title: tr("裁剪 ⏎"), key: "⏎") { [unowned canvas] in canvas.applyCrop() }
                }.padding(.trailing, -8)
            } else if canvas.styledTool == .mosaic { mosaic } else {
                HStack(spacing: 9) { ForEach(Ink.allCases, id: \.self, content: swatch) }
                    .accessibilityElement(children: .contain).accessibilityLabel(tr("颜色"))
                if !canvas.tiers.isEmpty { Rule(); tiers }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Self.height)
        .fixedSize()
    }
    @ViewBuilder private var mosaic: some View {
        if canvas.tool == .mosaic {
            Picker(tr("方式"), selection: $canvas.style.isBrush) { Text(tr("框选")).tag(false); Text(tr("涂抹")).tag(true) }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            Rule()
        }
        HStack(spacing: isCompact ? 5 : 10) {
            Image(systemName: Tool.mosaic.symbol).font(.system(size: 10)).accessibilityHidden(true)
            BlockSlider(canvas: canvas, value: canvas.style.block).frame(width: 110)
            Image(systemName: Tool.mosaic.symbol).font(.system(size: 15)).accessibilityHidden(true)
        }
        Rule()
        if !canvas.tiers.isEmpty { tiers; Rule() }
        HStack(spacing: isCompact ? 5 : 10) {
            if isTight {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.quiet).frame(width: Self.icon).help(Self.warning).accessibilityLabel(Self.warning)
            } else {
                Text(Self.warning).font(.system(size: 12)).foregroundStyle(.quiet)
            }
            PlateButton(name: tr("改用遮挡"), isPrimary: false) { [unowned canvas] in canvas.switchToRedaction() }
        }.padding(.trailing, -6)
    }
    private func swatch(_ ink: Ink) -> some View {
        let isOn = canvas.style.ink == ink
        return Circle().fill(Color(cgColor: ink.cgColor))
            .overlay { Circle().strokeBorder(.quiet, lineWidth: 1) }
            .frame(width: 22, height: 22)
            .overlay { if isOn { Circle().inset(by: -4).strokeBorder(Color.accentColor, lineWidth: 2) } }
            .overlay { ClearButton(name: ink.title, isOn: isOn, corner: 15) { [unowned canvas] in canvas.style.ink = ink }.padding(-4) }   // 与选中的那一圈一样大，焦点框才不压着它
    }
    private var tiers: some View {
        HStack(spacing: 2) {
            ForEach(Array(canvas.tiers.enumerated()), id: \.offset) { index, tier in
                glyph(index).accessibilityHidden(true)
                    .frame(width: 30, height: 28)
                    .background(.primary.opacity(canvas.tier == index ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 7))
                    .overlay { ClearButton(name: tier.title, isOn: canvas.tier == index, corner: 7) { [unowned canvas] in canvas.tier = index } }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(tr("大小"))
    }
    @ViewBuilder private func glyph(_ index: Int) -> some View {
        switch canvas.styledTool {
        case .text: Text(verbatim: "A").font(.system(size: [11, 15, 20][index], weight: .semibold))
        case .number, .mosaic: Circle().frame(width: [7, 11, 16][index], height: [7, 11, 16][index])
        default: RoundedRectangle(cornerRadius: 3).frame(width: 16, height: [2, 4, 7][index])
        }
    }
}
private struct Rule: View {
    var body: some View { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1, height: 20) }
}
/// 样式条上的样子由 SwiftUI 画，点击、键盘与旁白由盖在上面的它接：系统没开「键盘导航」时，SwiftUI 的按钮和滑块拿不到焦点（已实测）。
private struct ClearButton: NSViewRepresentable {
    let name: String, isOn: Bool, corner: CGFloat
    let run: () -> Void
    final class Button: FloatingBarButton {
        private let radius: CGFloat
        init(corner: CGFloat, run: @escaping () -> Void) { radius = corner; super.init("", symbol: "", run: run) }
        override var corner: CGFloat { radius }
        override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
        override func draw(_ dirtyRect: NSRect) {
            if isHighlighted { NSColor.secondarySystemFill.setFill(); NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill() }
        }
    }
    func makeNSView(context: Context) -> Button { Button(corner: corner, run: run) }
    func updateNSView(_ view: Button, context: Context) {
        view.cell?.setAccessibilityLabel(name)   // 换了工具，同一档的叫法会变
        view.toolTip = name
        if view.isOn != isOn { view.isOn = isOn }
    }
}
private struct BlockSlider: NSViewRepresentable {
    let canvas: Canvas, value: CGFloat
    final class Slider: NSSlider {
        fileprivate unowned let canvas: Canvas
        init(_ canvas: Canvas) {
            self.canvas = canvas
            super.init(frame: .zero)
            minValue = Style.blocks.lowerBound; maxValue = Style.blocks.upperBound
            target = self; action = #selector(moved)
            toolTip = tr("块大小")
            cell?.setAccessibilityLabel(tr("块大小"))
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        @objc private func moved() { canvas.style.block = doubleValue }
        /// 拖动从按下到松开只算一次撤销。
        override func mouseDown(with event: NSEvent) {
            canvas.beginGroup()
            super.mouseDown(with: event)
            if canvas.typing == nil { canvas.endGroup() }
        }
    }
    func makeNSView(context: Context) -> Slider { Slider(canvas) }
    func updateNSView(_ view: Slider, context: Context) { if view.doubleValue != value { view.doubleValue = value } }
}
/// 与结果提示上的同一种按钮。
private struct PlateButton: NSViewRepresentable {
    let name: String
    var title: String?, isPrimary = true, key: String?
    let run: () -> Void
    func makeNSView(context: Context) -> FloatingBarButton { FloatingBarButton(name, title: title, isPrimary: isPrimary, height: 28, key: key, run: run) }
    func updateNSView(_ view: FloatingBarButton, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FloatingBarButton, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}

/// 右下角：缩小、百分比、放大。
final class ZoomBar: FloatingPlate {
    private final class Button: FloatingBarButton {
        private let width: CGFloat
        init(_ name: String, symbol: String = "", key: String? = nil, width: CGFloat = 30, run: @escaping () -> Void) {
            self.width = width
            super.init(name, symbol: symbol, key: key, run: run)
            image = image?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        }
        override var intrinsicContentSize: NSSize { NSSize(width: width, height: 32) }
    }
    private unowned let commands: any EditorCommands
    private let level: Button
    private weak var openMenu: NSMenu?
    var percent = 0 { didSet { if percent != oldValue { showPercent() } } }

    init(_ commands: any EditorCommands) {
        self.commands = commands
        var open: () -> Void = {}
        level = Button(tr("缩放"), width: 40) { open() }
        super.init(radius: 9, elevation: .canvas)
        open = { [weak self] in self?.showMenu() }
        level.imagePosition = .noImage
        level.cell?.setAccessibilityRole(.menuButton)
        showPercent()
        let row = NSStackView(views: [Button(tr(key: .init("view.zoomOut", defaultValue: "缩小", comment: "看图时缩小")), symbol: "minus", key: "⌘-") { [unowned commands] in commands.zoomOut() }, level,
                                      Button(tr(key: .init("view.zoomIn", defaultValue: "放大", comment: "看图时放大")), symbol: "plus", key: "⌘+") { [unowned commands] in commands.zoomIn() }])
        row.spacing = 0
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor), row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor)])
    }
    private func showPercent() {
        level.attributedTitle = NSAttributedString(string: "\(percent)%", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.labelColor])
        level.cell?.setAccessibilityLabel(tr("缩放 \(String(percent))%"))
    }
    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.items = [menuItem(tr("适合窗口"), key: "9") { [commands] in commands.fit() }, menuItem(tr("实际大小"), key: "0") { [commands] in commands.zoom(to: 1) }, .separator()]
            + [25, 50, 200, 400].map { percent in menuItem("\(percent)%") { [commands] in commands.zoom(to: CGFloat(percent) / 100) } }
        return menu
    }
    private func showMenu() {
        let menu = menu()
        openMenu = menu
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: -menu.size.height - 6), in: level)
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { openMenu?.cancelTracking() }
    }
}

/// 画布底部居中的结果提示。长原因最多折两行，悬停看全文。
final class NoticeBar: FloatingPlate {
    private let text: NSTextField, row = NSStackView()
    private var fixed: CGFloat = 0
    /// 单独一扇窗时由系统画阴影，自己就不画。
    var isShadowless = false { didSet { needsDisplay = true } }
    override func updateLayer() { super.updateLayer(); if isShadowless { layer?.shadowOpacity = 0 } }
    /// 整条最多多宽。
    var room: CGFloat = 0 { didSet { if room != oldValue { text.preferredMaxLayoutWidth = max(80, room - fixed) } } }

    /// 整条这么宽时，两行写不写得下。
    func isCut(in room: CGFloat) -> Bool {
        let width = max(80, room - fixed) - 4, font: [NSAttributedString.Key: Any] = [.font: text.font!]   // 文字两边各有 2 点系统留的空
        func height(_ string: String) -> CGFloat { (string as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: font).height }
        return height(text.stringValue) > height("A\nA") + 1
    }

    init(_ notice: Canvas.Notice, remedy: Remedy? = nil, _ commands: (any EditorCommands)? = nil, dismiss: @escaping () -> Void = {}) {
        text = NSTextField(wrappingLabelWithString: notice.text)
        let isPicking = remedy == .pickImage || remedy == .pickAnother
        super.init(radius: isPicking ? 12 : notice.isFailure ? 10 : 7, elevation: .canvas)
        text.font = .systemFont(ofSize: 13)
        text.isSelectable = false   // 否则 Tab 会停在这行字上
        text.maximumNumberOfLines = 2
        text.cell?.truncatesLastVisibleLine = true
        text.toolTip = notice.text
        let icon = NSImageView(image: (notice.isFailure ? symbol("exclamationmark.triangle", 14, .medium) : symbol("checkmark", 12, .semibold)) ?? NSImage())
        icon.contentTintColor = !notice.isFailure ? .success : remedy == .pickImage ? .warning : .failure
        icon.setAccessibilityElement(false)
        var buttons: [NSView] = switch remedy {
        case .saveAgain: [FloatingBarButton(tr("换个位置…"), isPrimary: false, height: 28) { [weak commands] in commands?.save() }, FloatingBarButton(tr("重试"), isPrimary: false, height: 28) { [weak commands] in commands?.save() }]
        case .pickImage: [FloatingBarButton(tr("选图片…"), height: 28) { [weak commands] in commands?.pickImage() }]
        case .pickAnother: [FloatingBarButton(tr("换一张…"), height: 28) { [weak commands] in commands?.pickImage() }]
        case nil: []
        }
        if isPicking { buttons.append(FloatingBarButton(tr("收起"), symbol: "xmark", run: dismiss)) }
        let gap: CGFloat = isPicking ? 2 : 10, beforeText: CGFloat = notice.isFailure ? 10 : 6, side: (CGFloat, CGFloat) = isPicking ? (14, 6) : (notice.isFailure ? 12 : 10, buttons.isEmpty ? 10 : 6)
        row.setViews([icon, text] + buttons, in: .leading)
        row.spacing = gap
        row.setCustomSpacing(beforeText, after: icon)
        if isPicking { row.setCustomSpacing(12, after: text) }
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 5, left: side.0, bottom: 5, right: side.1)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        fixed = side.0 + side.1 + icon.fittingSize.width + beforeText + buttons.reduce(0) { $0 + $1.intrinsicContentSize.width + gap } + (isPicking ? 10 : 0)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor), row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: isPicking ? FloatingBar.height : notice.isFailure ? 40 : 32),
        ])
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(notice.text)
    }
}
