import AppKit

/// 一条状态：开头一个标记，一句话，一句次要文字，至多三个按钮。
/// 自带底板，可以整条交给 `FloatingPanel`，也可以排在窗口里。直接改 `content` 就地更新，按钮没变时不重建，焦点不丢。
public final class StatusStrip: FloatingPlate {
    public enum Kind {
        /// 与工具栏同高的一条，高 44。
        case bar
        /// 单独出现的提示，高 48，有次要文字时 60。
        case notice

        var height: CGFloat { self == .bar ? 44 : 48 }
        var radius: CGFloat { self == .bar ? 12 : 14 }
        /// 左边、右边、没有按钮时的右边、文字上下。
        var insets: (left: CGFloat, right: CGFloat, bare: CGFloat, text: CGFloat) { self == .bar ? (14, 6, 14, 7) : (12, 8, 12, 14) }
        /// 标记到文字、文字到按钮。
        var gaps: (lead: CGFloat, text: CGFloat) { self == .bar ? (9, 10) : (10, 10) }
        var mark: CGFloat { self == .bar ? 17 : 18 }
        var button: CGFloat { self == .bar ? 32 : 28 }
        var icon: CGSize { CGSize(width: self == .bar ? 36 : 30, height: 32) }
    }
    public enum Lead: Equatable {
        case busy
        /// 0 到 1。
        case progress(Double)
        /// 别的图标，如没有麦克风时的 `mic.slash`。
        case symbol(String, NSColor)
        public static var warning: Lead { .symbol("exclamationmark.triangle", .warning) }
        public static var failure: Lead { .symbol("exclamationmark.triangle", .failure) }
        public static var done: Lead { .symbol("checkmark", .success) }
    }
    public struct Button {
        let name: String, title: String?, symbol: String?, isPrimary: Bool, run: () -> Void
        /// 写字的按钮。旁白要念得更全时给 `name`，如「重新发送给云端转写」。
        public init(_ title: String, name: String? = nil, isPrimary: Bool = true, run: @escaping () -> Void) {
            self.name = name ?? title; self.title = title; symbol = nil; self.isPrimary = isPrimary; self.run = run
        }
        /// 只有图标的按钮，`name` 写在旁白与悬停提示里。
        public init(_ name: String, symbol: String, run: @escaping () -> Void) {
            self.name = name; title = nil; self.symbol = symbol; isPrimary = false; self.run = run
        }
        fileprivate func looks(like other: Button) -> Bool { name == other.name && title == other.title && symbol == other.symbol && isPrimary == other.isPrimary }
    }
    public struct Content {
        public var lead: Lead, text: String, detail: String?, buttons: [Button]
        /// 按钮从左到右，第四个起不显示。
        public init(_ lead: Lead, _ text: String, detail: String? = nil, buttons: [Button] = []) {
            self.lead = lead; self.text = text; self.detail = detail; self.buttons = Array(buttons.prefix(3))
        }
        fileprivate var spoken: String { [text, detail].compactMap(\.self).joined(separator: "，") }
        fileprivate func onlyCounts(from old: Content) -> Bool {
            let sameLead = if case (.progress, .progress) = (lead, old.lead) { true } else { lead == old.lead }
            return sameLead && spoken.filter { !$0.isNumber } == old.spoken.filter { !$0.isNumber }
        }
    }

    public var content: Content { didSet { update(from: oldValue) } }
    private let kind: Kind, width: CGFloat?
    private let text = NSTextField(wrappingLabelWithString: ""), detail = NSTextField(wrappingLabelWithString: "")
    private var mark = NSView(), buttons: [FloatingBarButton] = []
    /// 让旁白读出来。
    var announce: @MainActor (String) -> Void = {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: $0, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// `width` 不给就随内容，最宽 560；文字放不下折成两行，再长截断。
    public init(_ content: Content, kind: Kind = .bar, width: CGFloat? = nil) {
        self.content = content; self.kind = kind; self.width = width
        super.init(radius: kind.radius)
        text.font = .systemFont(ofSize: 13, weight: kind == .bar ? .regular : .medium)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        for label in [text, detail] {
            label.isSelectable = false   // 否则 Tab 会停在这行字上
            label.maximumNumberOfLines = 2
            label.cell?.truncatesLastVisibleLine = true
            addSubview(label)
        }
        setAccessibilityElement(true); setAccessibilityRole(.group)
        update(from: nil)
    }
    public override var isFlipped: Bool { true }
    /// 让旁白念一遍。显示时、显示着又换了话时会自己念；只有数字在变（计时、进度）不念，否则每秒打断一次。
    public func speak() { announce(content.spoken) }

    private func update(from old: Content?) {
        text.stringValue = content.text; text.toolTip = content.text
        detail.stringValue = content.detail ?? ""; detail.toolTip = content.detail; detail.isHidden = content.detail == nil
        setAccessibilityLabel(content.text)
        if case .progress(let value) = content.lead, let bar = mark as? NSProgressIndicator, !bar.isIndeterminate { bar.doubleValue = value }
        else if content.lead != old?.lead { mark.removeFromSuperview(); mark = Self.mark(content.lead); addSubview(mark) }
        if old.map({ !$0.buttons.elementsEqual(content.buttons) { $0.looks(like: $1) } }) ?? true {
            buttons.forEach { $0.removeFromSuperview() }
            buttons = content.buttons.indices.map(button)
            buttons.forEach(addSubview)
        }
        if let old, window?.isVisible == true, old.spoken != content.spoken, !content.onlyCounts(from: old) { speak() }   // 没显示时不念，等 `show()`
        invalidateIntrinsicContentSize()
        needsLayout = true
        (window as? FloatingPanel)?.fit()
    }
    private func button(at index: Int) -> FloatingBarButton {
        let button = content.buttons[index], run = { [weak self] in if let self, self.content.buttons.indices.contains(index) { self.content.buttons[index].run() } }
        return button.symbol.map { FloatingBarButton(button.name, symbol: $0, run: run) }
            ?? FloatingBarButton(button.name, title: button.title, isPrimary: button.isPrimary, height: kind.button, run: run)
    }
    private static func mark(_ lead: Lead) -> NSView {
        switch lead {
        case .busy, .progress:
            let indicator = NSProgressIndicator()
            indicator.controlSize = .small
            if case .progress(let value) = lead {
                indicator.isIndeterminate = false
                indicator.maxValue = 1; indicator.doubleValue = value
                indicator.setAccessibilityLabel("进度")
            } else {
                indicator.style = .spinning
                indicator.startAnimation(nil)
                indicator.setAccessibilityElement(false)
            }
            return indicator
        case .symbol(let name, let color):
            let icon = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) ?? NSImage())
            icon.contentTintColor = color
            icon.setAccessibilityElement(false)
            return icon
        }
    }

    // MARK: 排版

    private var markSize: CGSize {
        if case .progress = content.lead { CGSize(width: 90, height: 16) } else { CGSize(width: kind.mark, height: kind.mark) }   // 换开头时文字不左右跳
    }
    private func size(of index: Int) -> CGSize { content.buttons[index].symbol == nil ? buttons[index].intrinsicContentSize : kind.icon }
    /// 按钮左边的空。条里的图标按钮自己带着空白，紧挨着放。
    private func gap(before index: Int) -> CGFloat { index == 0 ? kind.gaps.text : kind == .notice ? 10 : content.buttons[index].symbol == nil ? 8 : 2 }
    /// 除文字外占去的宽度。
    private var taken: CGFloat {
        let insets = kind.insets
        return insets.left + markSize.width + kind.gaps.lead + buttons.indices.reduce(0) { $0 + gap(before: $1) + size(of: $1).width } + (buttons.isEmpty ? insets.bare : insets.right)
    }
    /// 文字框左右各自带 2 点空，这里一律按去掉它以后的宽度算。
    private func measure(_ label: NSTextField, _ width: CGFloat) -> CGSize {
        if label.isHidden { return .zero }
        let size = label.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: max(20, width) + 4, height: 10000))
        return CGSize(width: ceil(size.width) - 4, height: ceil(size.height))
    }
    public override var intrinsicContentSize: NSSize {
        let room = (width ?? 560) - taken, first = measure(text, room), second = measure(detail, room), words = first.height + second.height + (detail.isHidden ? 0 : 1)
        return NSSize(width: width ?? taken + max(first.width, second.width), height: max(kind.height, words + kind.insets.text * 2))
    }
    public override func layout() {
        super.layout()
        let insets = kind.insets, middle = bounds.midY, markSize = markSize
        mark.frame = CGRect(x: insets.left, y: (middle - markSize.height / 2).rounded(), width: markSize.width, height: markSize.height)
        var right = bounds.width - insets.right
        for index in buttons.indices.reversed() {
            let size = size(of: index)
            buttons[index].frame = CGRect(x: right - size.width, y: (middle - size.height / 2).rounded(), width: size.width, height: size.height)
            right -= size.width + gap(before: index)
        }
        let x = insets.left + markSize.width + kind.gaps.lead, room = bounds.width - taken, first = measure(text, room), second = measure(detail, room)
        let top = (middle - (first.height + second.height + (detail.isHidden ? 0 : 1)) / 2).rounded()
        text.frame = CGRect(x: x - 2, y: top, width: room + 4, height: first.height)
        detail.frame = CGRect(x: x - 2, y: top + first.height + 1, width: room + 4, height: second.height)
    }
}
