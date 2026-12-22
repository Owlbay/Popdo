import AppKit
import Contracts
import Selection

/// 工具栏上的一项。别的组件的动作与自己的复制、保存一视同仁，只按 `placement` 排。
struct Tool: Equatable {
    enum Choice: Equatable {
        case copy, save, cancel
        /// 倒计时后用同一种模式重新截。
        case retake(SelectionOptions.Delay)
        case handoff(ActionID, mayAsk: Bool)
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

/// 贴在选区旁的内容：一排按钮，下面一行进度或失败原因。底板、避让与 Tab 轮转归选区服务。
final class ShotToolbar: NSStackView {
    enum Status: Equatable { case working(String), failed(String) }

    /// 已按顺序排好。
    var tools: [Tool] = [] { didSet { if tools != oldValue { rebuild() } } }
    var status: Status? { didSet { if status != oldValue { statusChanged() } } }
    /// 正在复制、保存或等对方接收，期间只有「取消」有效。不把按钮置灰：那会让键盘焦点跑掉。
    var isBusy = false
    var announce: @MainActor (String) -> Void = ShotToolbar.speak

    private let retakes: [Tool], choose: (Tool.Choice) -> Void
    private let row = ButtonRow(), more = NSMenu()
    private let line = NSStackView(), spinner = NSProgressIndicator(), warning = NSImageView(), text = NSTextField(wrappingLabelWithString: "")
    private var width: CGFloat = 0

    init(retakes: [Tool], choose: @escaping (Tool.Choice) -> Void) {
        self.retakes = retakes; self.choose = choose
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        row.spacing = 2
        line.spacing = 6
        line.alignment = .centerY
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        warning.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        warning.contentTintColor = .systemOrange
        warning.setAccessibilityElement(false)
        text.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small) + 1)
        text.isSelectable = false   // 否则 Tab 会停在这行字上
        line.setViews([spinner, warning, text], in: .leading)
        line.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 2, right: 6)
        line.heightAnchor.constraint(greaterThanOrEqualToConstant: 20).isActive = true   // 进度换成原因时不跳动
        line.isHidden = true
        setViews([row, line], in: .leading)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// 用在句子里，去掉表示「还要选位置」的省略号。
    func title(of choice: Tool.Choice) -> String { tools.first { $0.choice == choice }?.title.replacing("…", with: "") ?? "复制" }

    // 换到另一块屏时能放下的按钮数可能不同。
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { rebuild() } }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { more.cancelTracking() }   // 菜单开着时被停用或锁屏
    }

    override func layout() { super.layout(); keepFocusRing() }

    // MARK: 按钮

    /// 底板边距与离屏幕边的空隙之外还能用多宽。
    private var room: CGFloat { window?.contentView.map { $0.safeAreaRect.width - 40 } ?? .infinity }

    private func rebuild() {
        let focused = (window?.firstResponder as? ToolButton).flatMap { $0.isDescendant(of: self) ? $0.identifier : nil }
        func button(_ tool: Tool, caption: String? = nil, isProminent: Bool = false, help: String? = nil) -> ToolButton {
            ToolButton(tool, caption: caption ?? tool.title, isProminent: isProminent, help: help) { [choose] in choose(tool.choice) }
        }
        var shown = tools.filter { $0.placement.tier == .primary }
            .map { ($0, $0.choice == .copy ? button($0, caption: "复制 ↩", isProminent: true, help: "复制到剪贴板并结束，也可以按回车") : button($0)) }
        let menu = ToolButton(Tool(id: "more", title: "更多", symbol: "ellipsis.circle", placement: .init(.more, 0), choice: .copy), caption: "更多") { [weak self] in self?.openMenu() }
        menu.menu = more
        menu.cell?.setAccessibilityRole(.menuButton)
        let cancel = button(Tool(id: "cancel", title: "取消", symbol: "xmark", placement: .init(.more, 0), choice: .cancel), caption: "取消 esc", help: "放弃这次截图，也可以按 Esc")

        // 放不下时从末尾开始收进「更多」，复制、更多、取消始终在（2.4 节）。
        var collapsed: [Tool] = []
        func total() -> CGFloat {
            let buttons = shown.map(\.1) + [menu, cancel]
            return buttons.reduce(0) { $0 + $1.intrinsicContentSize.width } + CGFloat(buttons.count - 1) * row.spacing
        }
        while total() > room, let last = shown.lastIndex(where: { $0.0.choice != .copy }) { collapsed.insert(shown.remove(at: last).0, at: 0) }
        width = total()
        row.setViews(shown.map(\.1) + [menu, cancel], in: .leading)

        more.removeAllItems()
        for group in [collapsed, tools.filter { $0.placement.tier == .more }, retakes] where !group.isEmpty {
            if more.numberOfItems > 0 { more.addItem(.separator()) }
            for tool in group {
                let item = NSMenuItem(title: tool.title, action: #selector(pick(_:)), keyEquivalent: "")
                item.target = self
                item.identifier = NSUserInterfaceItemIdentifier(tool.id)
                item.representedObject = tool
                item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
                more.addItem(item)
            }
        }
        statusChanged(isNew: false)
        if let focused, let button = row.views.first(where: { $0.identifier == focused }) { window?.makeFirstResponder(button) }
    }
    private func openMenu() {
        guard let button = row.views.first(where: { $0.menu === more }) else { return }
        more.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.maxY + 4), in: button)
    }
    @objc private func pick(_ item: NSMenuItem) { if let tool = item.representedObject as? Tool { choose(tool.choice) } }

    // MARK: 进度与原因

    private func statusChanged(isNew: Bool = true) {
        line.isHidden = status == nil
        guard let status else { return spinner.stopAnimation(nil) }
        let isWorking = if case .working = status { true } else { false }
        switch status { case .working(let words), .failed(let words): text.stringValue = words }
        spinner.isHidden = !isWorking
        warning.isHidden = isWorking
        if isWorking { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        text.preferredMaxLayoutWidth = min(max(width, 300), room) - 40
        if isNew { announce(text.stringValue) }
    }
    /// 让旁白读出来。
    static func speak(_ words: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

private final class ButtonRow: NSStackView {
    override func layout() { super.layout(); keepFocusRing() }
}
extension NSView {
    /// 选区服务替按钮画焦点框，但它量位置时里面几层还没排好。每层排好后重申一次焦点，框才会跟到新位置。
    fileprivate func keepFocusRing() {
        if let window, let focused = window.firstResponder as? ToolButton, focused.isDescendant(of: self) { window.makeFirstResponder(focused) }
    }
}

/// 图标在上、名称在下。名称直接写出来：选区出现时本应用不在前台，系统不显示悬停提示。
final class ToolButton: NSButton {
    private let run: () -> Void, isProminent: Bool
    private var isHovered = false { didSet { needsDisplay = true } }

    init(_ tool: Tool, caption: String, isProminent: Bool = false, help: String? = nil, run: @escaping () -> Void) {
        self.run = run; self.isProminent = isProminent
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(tool.id)
        let color = isProminent ? NSColor.alternateSelectedControlTextColor : .labelColor
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        attributedTitle = NSAttributedString(string: caption, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: color, .paragraphStyle: style])
        image = (NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) ?? NSImage(systemSymbolName: "bolt", accessibilityDescription: nil))?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular).applying(.init(paletteColors: [color])))
        imagePosition = .imageAbove
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = NSApp.isFullKeyboardAccessEnabled ? .default : .none   // 没开「键盘导航」时由选区服务画，免得画两个
        target = self; action = #selector(tapped)
        // 旁白读的是 cell，写在视图上不起作用，会读出图标的英文名（已实测）。
        cell?.setAccessibilityLabel(tool.title)
        cell?.setAccessibilityHelp(help)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(48, ceil(attributedTitle.size().width) + 14), height: 44)
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }   // 否则随图标外形变，各按钮高低不齐
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { shape.fill() }
    private var shape: NSBezierPath { NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6) }
    override func draw(_ dirtyRect: NSRect) {
        if isProminent { NSColor.controlAccentColor.setFill(); shape.fill() }
        if isHighlighted || isHovered { (isHighlighted ? NSColor.secondarySystemFill : .tertiarySystemFill).setFill(); shape.fill() }
        // 各图标外形高矮不一，系统排版会让名称跟着上下错开，所以自己摆。
        if let size = image?.size {
            image?.draw(in: CGRect(x: (bounds.width - size.width) / 2, y: 15 - size.height / 2, width: size.width, height: size.height),
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let title = attributedTitle.size()
        attributedTitle.draw(at: CGPoint(x: (bounds.width - title.width) / 2, y: 27))
    }
    @objc private func tapped() { run() }
}
