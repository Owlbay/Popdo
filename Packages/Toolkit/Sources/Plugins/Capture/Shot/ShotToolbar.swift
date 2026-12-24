import AppKit
import Contracts
import Look
import Selection

/// 工具栏上的一项。别的组件的动作与自己的复制、保存一视同仁，只按 `placement` 分组、排序。
struct Tool: Equatable {
    enum Choice: Equatable {
        case copy, save, cancel
        /// 用同一种模式重拍；不延时就是重新选。
        case retake(SelectionOptions.Delay)
        case handoff(ActionID, mayAsk: Bool)
        /// 结果以附属卡留在选区里，不收场。`asks`：要先授权。
        case stay(ActionID, asks: Bool)
        /// 只交屏幕位置。
        case live(ActionID)
    }
    let id: String, title: String, symbol: String
    let placement: ActionDescriptor.Placement
    let choice: Choice
}
extension Tool {
    init(_ action: ActionDescriptor, _ choice: Choice) {
        self.init(id: action.id.rawValue, title: action.title, symbol: action.symbol, placement: action.placement, choice: choice)
    }
}

/// 贴在选区旁的内容：一条工具栏，下面一条状态浮条。避让、焦点框与 Tab 轮转归选区服务。
final class ShotToolbar: NSStackView {
    enum Status: Equatable {
        case working(String)
        /// 原因，以及主按钮要再做的事。
        case failed(String, again: Tool.Choice)
        /// 不是失败，只是告诉一声。
        case notice(String)
    }

    /// 自己的「复制」「取消」以外的，已按顺序排好。
    var tools: [Tool] = [] { didSet { if tools != oldValue { rebuild() } } }
    /// 附属卡挂着，它是哪一项给的：那个按钮点亮，回车与强调色让给卡的主按钮。
    var lit: String? { didSet { if lit != oldValue { rebuild() } } }
    var status: Status? { didSet { if status != oldValue { statusChanged(); announceStatus() } } }
    /// 正在复制、保存或等对方接收，期间只有「取消」有效。不把按钮置灰：那会让键盘焦点跑掉。
    var isBusy = false
    var announce: @MainActor (String) -> Void = ShotToolbar.speak

    private let retakes: [Tool], choose: (Tool.Choice) -> Void
    private let row = ButtonRow(), line = ButtonRow(), more = NSMenu(), plate = NamePlate()
    private let toolBar: FloatingBar, statusBar: FloatingBar
    /// 两条宽窄不同，各自定死，免得窄的被撑开。
    private lazy var rowWidth = row.widthAnchor.constraint(equalToConstant: 0)
    /// 挂着附属卡时改由外层定宽，与卡对齐。
    private lazy var rowStretch = toolBar.trailingAnchor.constraint(equalTo: trailingAnchor)
    private lazy var lineWidth = line.widthAnchor.constraint(equalToConstant: 0)
    /// 键盘停过的按钮。它被换掉或暂时藏起时记着，同名的回来了再把焦点还给它。
    private var stop: NSUserInterfaceItemIdentifier?
    private weak var focused: ToolButton?

    init(retakes: [Tool], choose: @escaping (Tool.Choice) -> Void) {
        self.retakes = retakes; self.choose = choose
        toolBar = FloatingBar(row); statusBar = FloatingBar(line)
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 10
        statusBar.isHidden = true
        setViews([toolBar, statusBar], in: .leading)
        addSubview(plate)
        NSLayoutConstraint.activate([rowWidth, lineWidth])
        for row in [row, line] { row.onLayout = { [weak self] in self?.placeName() } }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    // 换到另一块屏时能放下的按钮数可能不同。
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { rebuild() } }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { more.cancelTracking() }   // 菜单开着时被关闭或锁屏
    }
    override func layout() { super.layout(); keepFocusRing(); placeName() }

    /// ⌘S 在菜单没打开时也有效。没选定或正在拖动时，选区层不会问到这里。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers?.lowercased() == "s" else {
            return super.performKeyEquivalent(with: event)
        }
        if !event.isARepeat, tools.contains(where: { $0.choice == .save }) { choose(.save) }
        return true
    }

    // MARK: 按钮

    /// 离屏幕边的空隙与底板留白之外还能用多宽。
    private var room: CGFloat { window?.contentView.map { $0.safeAreaRect.width - 2 * (10 + FloatingBar.inset) } ?? .infinity }

    private func cancel() -> ToolButton { dress(ToolButton("取消", symbol: "xmark", key: "Esc") { [choose] in choose(.cancel) }, "cancel", "放弃这次截图，也可以按 Esc") }
    private func dress(_ button: ToolButton, _ id: String, _ help: String? = nil) -> ToolButton {
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.focusRingType = NSApp.isFullKeyboardAccessEnabled ? .default : .none   // 没开「键盘导航」时由选区服务画，免得画两个
        button.cell?.setAccessibilityHelp(help)
        button.focusChanged = { [weak self] in self?.focusMoved($0, isIn: $1) }
        return button
    }

    private func rebuild() {
        func button(_ tool: Tool) -> ToolButton {
            let button = dress(ToolButton(tool.title, symbol: tool.symbol) { [choose] in choose(tool.choice) }, tool.id)
            if tool.id == lit { button.isOn = true }
            return button
        }
        let menu = dress(ToolButton("更多", symbol: "ellipsis") { [weak self] in self?.openMenu() }, "more")
        menu.menu = more
        menu.cell?.setAccessibilityRole(.menuButton)
        let cancel = cancel()
        let copy = lit == nil ? dress(ToolButton("复制", title: "复制 ⏎", key: "⏎") { [choose] in choose(.copy) }, "copy", "复制到剪贴板并结束，也可以按回车")
            : dress(ToolButton("复制图片", isPrimary: false) { [choose] in choose(.copy) }, "copy", "复制到剪贴板并结束")

        let primary = tools.filter { $0.placement.tier == .primary }
        var shown = [ActionDescriptor.Placement.Group.markup, .other].flatMap { group in primary.filter { $0.placement.group == group } }.map { ($0, button($0)) }
        func views() -> (tools: [NSView], end: [NSView]) {
            let markup = shown.filter { $0.0.placement.group == .markup }.map(\.1), other = shown.filter { $0.0.placement.group == .other }.map(\.1)
            return (markup + (markup.isEmpty ? [] : [FloatingBarSeparator()]) + other + [menu], [FloatingBarSeparator(), cancel, copy])
        }
        /// 主按钮前多留一点。
        let gap: CGFloat = 6
        func total() -> CGFloat { (views().tools + views().end).reduce(gap - row.spacing) { $0 + $1.intrinsicContentSize.width + row.spacing } - row.spacing }
        // 放不下时从末尾开始收进「更多」，复制、更多、取消始终在（2.4 节）。
        var collapsed: [Tool] = []
        while total() > room, let last = shown.popLast() { collapsed.insert(last.0, at: 0) }
        rowWidth.constant = total()
        (lit == nil ? rowStretch : rowWidth).isActive = false
        (lit == nil ? rowWidth : rowStretch).isActive = true
        keepingFocus {
            // 与卡一起放宽时，空在两组之间。
            row.setViews(lit == nil ? views().tools + views().end : views().tools, in: .leading)
            row.setViews(lit == nil ? [] : views().end, in: .trailing)
            row.setCustomSpacing(gap, after: cancel)
        }
        fillMenu(collapsed)
        statusChanged()   // 能放多宽可能变了
    }

    // MARK: 更多

    private func fillMenu(_ collapsed: [Tool]) {
        let rest = tools.filter { $0.placement.tier == .more }, marks = rest.filter { $0.placement.group == .markup }
        let others = rest.filter { $0.placement.group == .other }, isSave = { (tool: Tool) in tool.choice == .save }
        let palette = NSMenuItem(title: "标注", action: nil, keyEquivalent: "")
        palette.submenu = NSMenu(title: "标注")
        palette.submenu?.presentationStyle = .palette
        palette.submenu?.items = marks.map(item)

        more.removeAllItems()
        for section in [collapsed.map(item), marks.isEmpty ? [] : [palette], others.filter(isSave).map(item), others.filter { !isSave($0) }.map(item), retakes.map(item)] where !section.isEmpty {
            if more.numberOfItems > 0 { more.addItem(.separator()) }
            section.forEach(more.addItem)
        }
    }
    private func item(_ tool: Tool) -> NSMenuItem {
        let item = NSMenuItem(title: tool.title, action: #selector(pick(_:)), keyEquivalent: tool.choice == .save ? "s" : "")
        item.target = self
        item.identifier = NSUserInterfaceItemIdentifier(tool.id)
        item.representedObject = tool
        item.state = tool.id == lit ? .on : .off
        item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
        if tool.placement.group == .markup { item.toolTip = tool.title }   // 图标排里看不见名称
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
        return item
    }
    private func openMenu() {
        guard let button = row.views.first(where: { $0.menu === more }) as? ToolButton else { return }
        more.items.first { $0.submenu != nil }?.submenu?.items.forEach { $0.state = .off }   // 图标排会记住上次点的那个，这里不是在选当前工具
        button.highlight(true)
        more.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.maxY + FloatingBar.inset + 6 + 5), in: button)   // 菜单第一项上面自带 5 点
        button.highlight(false)
    }
    @objc private func pick(_ item: NSMenuItem) { if let tool = item.representedObject as? Tool { choose(tool.choice) } }

    // MARK: 状态浮条

    /// 进行中时替换工具栏；失败与提醒排在它下面，工具栏照常能用。
    private func statusChanged() {
        keepingFocus {
            var isWorking = false, icon: NSView?, buttons: [ToolButton] = [], words = ""
            switch status {
            case nil: break
            case .working(let text)?:
                isWorking = true; words = text
                let spinner = NSProgressIndicator()
                spinner.style = .spinning
                spinner.controlSize = .small
                spinner.startAnimation(nil)
                icon = spinner
                buttons = [cancel()]
            case .failed(let text, let again)?:
                words = text
                let triangle = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))!)
                triangle.contentTintColor = .failure
                triangle.setAccessibilityElement(false)
                icon = triangle
                buttons = [dress(ToolButton(again == .retake(.none) ? "重新选" : "重试", height: 28) { [choose] in choose(again) }, "again"), dismiss()]
            case .notice(let text)?: words = text; buttons = [dismiss()]
            }
            let text = NSTextField(wrappingLabelWithString: words)
            text.font = .systemFont(ofSize: 13)
            text.isSelectable = false   // 否则 Tab 会停在这行字上
            line.edgeInsets.left = icon == nil ? 6 : 8   // 文字框左右各自带 2 点空
            line.setViews([icon, text].compactMap(\.self), in: .leading)
            line.setViews(buttons, in: .trailing)
            if let icon { line.setCustomSpacing(7, after: icon) }
            line.setCustomSpacing(8, after: text)
            let taken = buttons.reduce(8 + (icon == nil ? 0 : 24) + 8) { $0 + $1.intrinsicContentSize.width + line.spacing }
            text.preferredMaxLayoutWidth = min(max(rowWidth.constant, 560), room) - taken   // 原因再长才折行
            lineWidth.constant = isWorking ? rowWidth.constant : max(min(306, room), taken + ceil(text.intrinsicContentSize.width))
            toolBar.isHidden = isWorking
            statusBar.isHidden = status == nil
        }
    }
    private func dismiss() -> ToolButton { dress(ToolButton("收起", symbol: "xmark") { [weak self] in self?.status = nil }, "dismiss") }
    private func announceStatus() {
        switch status { case .working(let words)?, .failed(let words, _)?, .notice(let words)?: announce(words); case nil: break }
    }
    /// 让旁白读出来。
    static func speak(_ words: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // MARK: 键盘焦点

    private func keepingFocus(_ change: () -> Void) {
        guard let window else { return change() }
        let held = (window.firstResponder as? ToolButton).flatMap { $0.isDescendant(of: self) ? $0 : nil }
        // 焦点落在窗口上，说明上次撤走按钮之后用户还没按过键。
        if let held { stop = held.identifier } else if window.firstResponder !== window { stop = nil }
        change()
        let next = stop.flatMap { stop in [row, line].lazy.filter { $0.superview?.isHidden == false }.flatMap(\.views).first { $0.identifier == stop } }
        if let next { window.makeFirstResponder(next) } else if held != nil { window.makeFirstResponder(nil) }
    }
    private func focusMoved(_ button: ToolButton, isIn: Bool) {
        if isIn { focused = button } else if focused === button { focused = nil }
        placeName()
    }
    /// 悬停提示只有鼠标看得到，键盘停在图标上时把名称写在旁边。
    private func placeName() {
        guard let focused, focused.imagePosition == .imageOnly, let screen = window?.contentView, !focused.isHiddenOrHasHiddenAncestor else { return plate.isHidden = true }
        let bar = focused.isDescendant(of: statusBar) ? statusBar : toolBar
        plate.name = focused.toolTip ?? ""
        let button = convert(focused.bounds, from: focused), size = plate.frame.size, bounds = convert(screen.bounds, from: screen).insetBy(dx: 6, dy: 6)
        var place = CGRect(origin: CGPoint(x: min(max((button.midX - size.width / 2).rounded(), bounds.minX), bounds.maxX - size.width), y: bar.frame.maxY + 6), size: size)
        // 下面是附属卡、状态浮条或屏幕边时换到上面；上面也不够就贴着屏幕边，总要看得见。
        if place.maxY > bounds.maxY || lit != nil || bar === toolBar && !statusBar.isHidden { place.origin.y = max(bar.frame.minY - 6 - size.height, bounds.minY) }
        plate.frame = place
        plate.isHidden = false
    }
}

private final class ButtonRow: NSStackView {
    init() {
        super.init(frame: .zero)
        spacing = 2
        alignment = .centerY
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    var onLayout: () -> Void = {}
    override func layout() { super.layout(); keepFocusRing(); onLayout() }
}
extension NSView {
    /// 选区服务替按钮画焦点框，但它量位置时里面几层还没排好。每层排好后重申一次焦点，框才会跟到新位置。
    fileprivate func keepFocusRing() {
        if let window, let focused = window.firstResponder as? ToolButton, focused.isDescendant(of: self) { window.makeFirstResponder(focused) }
    }
}

/// 条内的按钮，键盘停上来或离开时说一声。
final class ToolButton: FloatingBarButton {
    fileprivate var focusChanged: (ToolButton, Bool) -> Void = { _, _ in }
    override func becomeFirstResponder() -> Bool {
        let isAccepted = super.becomeFirstResponder()
        if isAccepted { focusChanged(self, true) }
        return isAccepted
    }
    override func resignFirstResponder() -> Bool {
        let isAccepted = super.resignFirstResponder()
        if isAccepted { focusChanged(self, false) }
        return isAccepted
    }
}

private final class NamePlate: FloatingPlate {
    private let text = NSTextField(labelWithString: "")
    init() {
        super.init(radius: 7, elevation: .label)
        text.font = .systemFont(ofSize: 12)
        text.setAccessibilityElement(false)   // 按钮自己会念
        addSubview(text)
        isHidden = true
    }
    var name = "" {
        didSet {
            guard name != oldValue else { return }
            text.stringValue = name
            text.sizeToFit()
            setFrameSize(NSSize(width: ceil(text.frame.width) + 16, height: 26))
            text.setFrameOrigin(CGPoint(x: 8, y: ((26 - text.frame.height) / 2).rounded()))
        }
    }
}
