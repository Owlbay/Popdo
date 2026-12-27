import AppKit
import Words

/// 一条状态：开头一个标记，一句话，一句次要文字，至多三个按钮。
/// 自带底板，可以整条交给 `FloatingPanel`，也可以排在窗口里。直接改 `content` 就地更新，按钮没变时不重建，焦点不丢。
public final class StatusStrip: FloatingPlate {
    public enum Kind {
        /// 与工具栏同高的一条，高 44。
        case bar
        /// 单独出现的提示，高 48，有次要文字时 60。
        case notice
        /// 单行的提示，高 40：次要文字跟在后面，与正文同一行，放不下先截次要文字。正文只在超过 `limit` 时折成两行，高 56。
        case line
        /// 贴在窗口里的一条，高 48：卡片的底，没有阴影，宽度由窗口给。
        case inset

        var height: CGFloat { switch self { case .bar: 44; case .notice, .inset: 48; case .line: 40 } }
        var radius: CGFloat { switch self { case .bar: 12; case .notice: 14; case .line: 11; case .inset: 10 } }
        /// 左边、右边、没有按钮时的右边、文字上下。
        var insets: (left: CGFloat, right: CGFloat, bare: CGFloat, text: CGFloat) {
            switch self { case .bar: (14, 6, 14, 7); case .notice: (12, 8, 12, 14); case .line: (12, 6, 14, 12); case .inset: (14, 10, 10, 8) }
        }
        /// 标记到文字、文字到按钮。
        var gaps: (lead: CGFloat, text: CGFloat) { switch self { case .bar: (9, 10); case .notice, .line: (10, 10); case .inset: (9, 9) } }
        var mark: CGFloat { self == .notice ? 18 : 17 }
        var button: CGFloat { self == .bar ? 32 : 28 }
        var icon: CGSize { CGSize(width: self == .bar || self == .inset ? 36 : 30, height: 32) }
    }
    public enum Lead: Equatable {
        case busy
        /// 0 到 1。
        case progress(Double)
        /// 进度条占满文字以外的宽度，前面可以带图标，文字靠右。要占满什么由宽度定，所以给 `width` 或排在窗口里。
        case wideProgress(Double, symbol: String? = nil)
        /// 没有标记，文字顶到头。
        case blank
        /// 别的图标，如没有麦克风时的 `mic.slash`。
        case symbol(String, NSColor)
        public static var warning: Lead { .symbol("exclamationmark.triangle", .warning) }
        public static var failure: Lead { .symbol("exclamationmark.triangle", .failure) }
        public static var done: Lead { .symbol("checkmark", .success) }

        fileprivate var progress: Double? { switch self { case .progress(let value), .wideProgress(let value, _): value; default: nil } }
        /// 与原来的是同一种开头，至多进度往前走了。
        fileprivate func isAdvanced(from old: Lead) -> Bool {
            switch (self, old) {
            case (.progress, .progress): true
            case (.wideProgress(_, let symbol), .wideProgress(_, let other)): symbol == other
            default: self == old
            }
        }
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
        /// 次要文字用等宽字，给代码、路径与从画面上取来的字。
        public var isDetailCode = false
        /// 旁白改念这一句；nil 念 `text` 与 `detail`。
        public var spoken: String?
        /// 按钮从左到右，第四个起不显示。
        public init(_ lead: Lead, _ text: String, detail: String? = nil, buttons: [Button] = []) {
            self.lead = lead; self.text = text; self.detail = detail; self.buttons = Array(buttons.prefix(3))
        }
        fileprivate var words: String { spoken ?? detail.map { tr("\(text)，\($0)") } ?? text }
        fileprivate func onlyCounts(from old: Content) -> Bool {
            lead.isAdvanced(from: old.lead) && words.filter { !$0.isNumber } == old.words.filter { !$0.isNumber }
        }
    }

    public var content: Content { didSet { update(from: oldValue) } }
    /// 单行的提示最宽多少，排在窗口里时给。按钮总是完整的。
    public var limit: CGFloat? { didSet { if limit != oldValue { fold(); invalidateIntrinsicContentSize(); needsLayout = true } } }
    private let kind: Kind, width: CGFloat?
    private let text = NSTextField(wrappingLabelWithString: ""), detail = NSTextField(wrappingLabelWithString: "")
    /// `gauge` 是占满宽度的那条进度，只有 `wideProgress` 时有。
    private var mark = NSView(), gauge: NSProgressIndicator?, buttons: [FloatingBarButton] = []
    /// 让旁白读出来。
    var announce: @MainActor (String) -> Void = {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: $0, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// `width` 不给就随内容，最宽 560；文字放不下折成两行，再长截断。
    public init(_ content: Content, kind: Kind = .bar, width: CGFloat? = nil) {
        self.content = content; self.kind = kind; self.width = width
        super.init(radius: kind.radius, elevation: kind == .inset ? .flat : .bar)
        detail.textColor = .quiet
        for label in [text, detail] {
            label.isSelectable = false   // 否则 Tab 会停在这行字上
            label.maximumNumberOfLines = kind == .line ? 1 : 2
            label.cell?.truncatesLastVisibleLine = true
            addSubview(label)
        }
        setAccessibilityElement(true); setAccessibilityRole(.group)
        update(from: nil)
    }
    public override var isFlipped: Bool { true }
    /// 让旁白念一遍。显示时、显示着又换了话时会自己念；只有数字在变（计时、进度）不念，否则每秒打断一次。
    public func speak() { announce(content.words) }

    private func update(from old: Content?) {
        text.stringValue = oneLine(content.text); text.toolTip = content.text
        text.font = isWide ? .monospacedDigitSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 13, weight: [.notice, .line].contains(kind) && content.lead != .blank ? .medium : .regular)
        let size: CGFloat = kind == .line ? 13 : 12
        detail.font = content.isDetailCode ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
        detail.stringValue = oneLine(content.detail ?? ""); detail.toolTip = content.detail; detail.isHidden = content.detail == nil
        setAccessibilityLabel(content.spoken ?? content.text)
        if let old, content.lead.isAdvanced(from: old.lead) { content.lead.progress.map { (gauge ?? mark as? NSProgressIndicator)?.doubleValue = $0 } }
        else {
            mark.removeFromSuperview(); gauge?.removeFromSuperview()
            mark = Self.mark(content.lead); gauge = isWide ? Self.bar(content.lead.progress ?? 0) : nil
            [mark, gauge].compactMap(\.self).forEach(addSubview)
        }
        if old.map({ !$0.buttons.elementsEqual(content.buttons) { $0.looks(like: $1) } }) ?? true {
            buttons.forEach { $0.removeFromSuperview() }
            buttons = content.buttons.indices.map(button)
            buttons.forEach(addSubview)
        }
        fold()
        if let old, window?.isVisible == true, old.words != content.words, !content.onlyCounts(from: old) { speak() }   // 没显示时不念，等 `show()`
        invalidateIntrinsicContentSize()
        needsLayout = true
        (window as? FloatingPanel)?.fit()
    }
    private func button(at index: Int) -> FloatingBarButton {
        let button = content.buttons[index], run = { [weak self] in if let self, self.content.buttons.indices.contains(index) { self.content.buttons[index].run() } }
        return button.symbol.map { FloatingBarButton(button.name, symbol: $0, run: run) }
            ?? FloatingBarButton(button.name, title: button.title, isPrimary: button.isPrimary, height: kind.button, run: run)
    }
    /// 只有一行的地方，换行当空格。
    private func oneLine(_ text: String) -> String { kind == .line ? text.split(whereSeparator: \.isNewline).joined(separator: " ") : text }
    private static func bar(_ value: Double) -> NSProgressIndicator {
        let indicator = NSProgressIndicator()
        indicator.controlSize = .small
        indicator.isIndeterminate = false
        indicator.maxValue = 1; indicator.doubleValue = value
        indicator.setAccessibilityLabel(tr("进度"))
        return indicator
    }
    private static func mark(_ lead: Lead) -> NSView {
        switch lead {
        case .blank, .wideProgress(_, nil): return NSView()
        case .progress(let value): return bar(value)
        case .wideProgress(_, let name?): return mark(.symbol(name, .labelColor))
        case .busy:
            let indicator = NSProgressIndicator()
            indicator.controlSize = .small
            indicator.style = .spinning
            indicator.startAnimation(nil)
            indicator.setAccessibilityElement(false)
            return indicator
        case .symbol(let name, let color):
            let icon = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) ?? NSImage())
            icon.contentTintColor = color
            icon.setAccessibilityElement(false)
            return icon
        }
    }

    // MARK: 排版

    private var isWide: Bool { if case .wideProgress = content.lead { true } else { false } }
    private var markSize: CGSize {
        switch content.lead {
        case .progress: CGSize(width: 90, height: 16)
        case .blank, .wideProgress(_, nil): .zero
        default: CGSize(width: kind.mark, height: kind.mark)   // 换开头时文字不左右跳
        }
    }
    /// 占满宽度的进度条左右各空这么多，再窄也留 90。
    private static let gaugeGap: CGFloat = 12, gaugeWidth: CGFloat = 90
    /// 文字前面占去的宽度，进度条按最窄的算。
    private var leading: CGFloat {
        let mark = markSize.width
        return isWide ? (mark == 0 ? 0 : mark + Self.gaugeGap) + Self.gaugeWidth + Self.gaugeGap : mark == 0 ? 0 : mark + kind.gaps.lead
    }
    private func size(of index: Int) -> CGSize { content.buttons[index].symbol == nil ? buttons[index].intrinsicContentSize : kind.icon }
    /// 按钮左边的空。条里的图标按钮自己带着空白，紧挨着放。
    private func gap(before index: Int) -> CGFloat {
        if index == 0, !(isWide && content.buttons[0].symbol != nil) { return kind.gaps.text }
        return switch kind { case .bar: content.buttons[index].symbol == nil ? 8 : 2; case .notice, .line: 10; case .inset: 9 }
    }
    /// 除文字外占去的宽度。
    private var taken: CGFloat {
        let insets = kind.insets
        return insets.left + leading + buttons.indices.reduce(0) { $0 + gap(before: $1) + size(of: $1).width } + (buttons.isEmpty ? insets.bare : insets.right)
    }
    /// 文字框左右各自带 2 点空，这里一律按去掉它以后的宽度算。
    private func measure(_ label: NSTextField, _ width: CGFloat) -> CGSize {
        if label.isHidden { return .zero }
        let size = label.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: max(20, width) + 4, height: 10000))
        return CGSize(width: ceil(size.width) - 4, height: ceil(size.height))
    }
    /// 自己封顶 560，外面限得更窄就听外面的。
    private var cap: CGFloat { min(width ?? 560, limit ?? .infinity) }
    /// 给了 `limit` 的单行提示放不下时，正文折成两行。
    private func fold() {
        guard kind == .line else { return }
        text.maximumNumberOfLines = 1
        if limit != nil, taken + measure(text, 10000).width > cap { text.maximumNumberOfLines = 2 }
    }
    /// 单行时正文到次要文字。
    private static let detailGap: CGFloat = 10
    /// 单行时次要文字分得的宽度：正文先占。
    private func rest(of room: CGFloat, after first: CGSize) -> CGFloat { detail.isHidden ? 0 : max(0, room - first.width - Self.detailGap) }
    public override var intrinsicContentSize: NSSize {
        let room = cap - taken, first = measure(text, room)
        if kind == .line {
            let more = detail.isHidden ? 0 : Self.detailGap + min(measure(detail, 10000).width, rest(of: room, after: first))
            return NSSize(width: width ?? taken + first.width + more, height: max(kind.height, first.height + kind.insets.text * 2))
        }
        let second = measure(detail, room), words = first.height + second.height + (detail.isHidden ? 0 : 1)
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
        var room = bounds.width - taken, x = insets.left + leading
        let first = measure(text, room)
        if let gauge {
            let start = x - Self.gaugeGap - Self.gaugeWidth, slack = max(0, room - max(first.width, measure(detail, room).width))
            gauge.frame = CGRect(x: start, y: (middle - 8).rounded(), width: Self.gaugeWidth + slack, height: 16)
            x += slack; room -= slack
        }
        if kind == .line {
            let top = (middle - first.height / 2).rounded(), drop = (text.font!.ascender - detail.font!.ascender).rounded()   // 两种字的基线对齐
            text.frame = CGRect(x: x - 2, y: top, width: min(first.width, room) + 4, height: first.height)
            detail.frame = CGRect(x: x + first.width + Self.detailGap - 2, y: top + drop, width: rest(of: room, after: first) + 4, height: measure(detail, 10000).height)
            return
        }
        let second = measure(detail, room)
        let top = (middle - (first.height + second.height + (detail.isHidden ? 0 : 1)) / 2).rounded()
        text.frame = CGRect(x: x - 2, y: top, width: room + 4, height: first.height)
        detail.frame = CGRect(x: x - 2, y: top + first.height + 1, width: room + 4, height: second.height)
    }
}
