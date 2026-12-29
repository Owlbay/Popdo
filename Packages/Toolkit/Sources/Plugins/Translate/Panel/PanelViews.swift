import AppKit
import Contracts
import Look
import TranslateCommon
import Words

/// 面板的全部内容：顶栏、语言选择、原文与译文。位置都按当前尺寸现算。
final class PanelView: NSView {
    private let model: PanelModel
    let bar: PanelBar, languages: LanguageRow, source: SourcePane, target: TargetPane
    private var arrangement: PanelLayout.Arrangement { PanelLayout.arrangement(width: bounds.width) }
    private let menus: PanelMenuOpener

    init(_ model: PanelModel) {
        self.model = model; menus = PanelMenuOpener(model)
        bar = PanelBar(model); languages = LanguageRow(model); source = SourcePane(model); target = TargetPane(model)
        super.init(frame: .zero)
        [source, target, bar, languages].forEach(addSubview)
        bar.pickRoute = { [menus] in menus.routes(from: $0) }
        target.pickRoute = bar.pickRoute
        languages.pick = { [menus] in menus.languages(isSource: $0, from: $1) }
        target.pickLanguage = languages.pick
        model.focusSource = { [weak self] in self?.focusSource() }
        model.eraseSource = { [weak self] in self?.source.erase() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        // 宽窗里语言选择也可能放不进顶栏：名字长的语言、长的服务名。这时照窄窗那样自成一行。
        let width = bounds.width, isWide = arrangement == .columns
        bar.frame = CGRect(x: 0, y: 0, width: width, height: PanelBar.height)
        let spot = bar.room(for: isWide ? languages.fittingWidth : nil), top = PanelBar.height + (spot == nil ? LanguageRow.height : 0)
        languages.isInBar = spot != nil
        languages.frame = spot ?? CGRect(x: 0, y: PanelBar.height, width: width, height: LanguageRow.height)
        source.size = isWide ? .wide : .narrow; target.size = source.size
        let body = CGRect(x: 0, y: top, width: width, height: max(bounds.height - top, 0))
        if isWide {
            let half = ((width - 1) / 2).rounded()
            source.frame = CGRect(x: 0, y: body.minY, width: half, height: body.height)
            target.frame = CGRect(x: half + 1, y: body.minY, width: width - half - 1, height: body.height)
        } else {
            let half = ((body.height - 1) / 2).rounded()
            source.frame = CGRect(x: 0, y: body.minY, width: width, height: half)
            target.frame = CGRect(x: 0, y: body.minY + half + 1, width: width, height: body.height - half - 1)
        }
    }
    /// 两块之间露出来的一条就是分隔线。
    override func draw(_ dirtyRect: NSRect) {
        NSColor.page.setFill(); bounds.fill()
        NSColor.separatorColor.setFill(); bounds.fill(using: .sourceOver)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { menus.close() }   // 菜单开着时被关掉
    }

    // MARK: 键盘
    func focusSource() { window?.makeFirstResponder(source.text) }
    /// Tab 依次停留的地方，按看到的次序。
    var stops: [NSView] {
        let head = (bar.keyStops + languages.keyStops).sorted { a, b in
            let a = a.convert(CGPoint.zero, to: self), b = b.convert(CGPoint.zero, to: self)
            return abs(a.y - b.y) > 24 ? a.y < b.y : a.x < b.x
        }
        return source.stops + target.stops + head
    }
}

// MARK: 顶栏

/// 与红绿灯同一行。
final class PanelBar: NSView {
    static let height: CGFloat = 52
    private static let gap: CGFloat = 8, margin: CGFloat = 12
    /// 服务的名字为语言选择让位时，最短到这里。
    private static let shortest: CGFloat = 160
    /// 中间留给语言选择的宽度，它不在这一行时是 0。
    private var middle: CGFloat = 0
    private let model: PanelModel
    var pickRoute: (NSView) -> Void = { _ in }
    private let mark = symbolView("text.viewfinder", 13, .quiet), count = NSTextField(labelWithString: "")
    /// 原文是认出来的，才有行数。
    private var isRecognized = false
    private var route: PanelButton!, pin: FloatingBarButton!, main: PanelButton!
    /// 全屏时红绿灯不在这一行，空位收掉。
    var hasLights = true { didSet { needsLayout = true } }

    init(_ model: PanelModel) {
        self.model = model
        super.init(frame: .zero)
        route = PanelButton(.init(title: "", style: .popup), name: tr("这次用的翻译服务")) { [unowned self] in pickRoute($0) }
        pin = FloatingBarButton(tr("钉住译文"), symbol: "pin") { [unowned model] in model.pin() }
        main = PanelButton(.init(title: ""), height: 32) { [unowned model] _ in model.pressMain() }
        count.font = .systemFont(ofSize: 12); count.textColor = .quiet; count.lineBreakMode = .byTruncatingTail
        [mark, count, route, pin, main].forEach(addSubview)
        setAccessibilityElement(true); setAccessibilityRole(.toolbar); setAccessibilityLabel(tr("工具"))
        follow(self) { $0.refresh() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func refresh() {
        count.stringValue = model.recognized.map { tr("\($0) 行") } ?? ""
        isRecognized = model.recognized != nil
        route.face = .init(title: model.route.title, symbol: model.route.symbol, style: .popup)
        let isDone = if case .done = model.phase { true } else { false }
        pin.isHidden = !(isDone && model.canPin)
        main.face = switch model.main {
        case .translate: .init(title: tr("翻译"), style: model.canUseMain ? .primary : .plain)
        case .stop: .init(title: tr("停止"), symbol: "stop.fill")
        case .copy: .init(title: model.hasCopied ? tr("已复制") : tr("复制"), style: model.canUseMain ? .primary : .plain)
        }
        main.isEnabled = model.canUseMain
        needsLayout = true
        superview?.needsLayout = true   // 语言选择居中，跟着两边变
    }
    private var leftEnd: CGFloat { count.isHidden ? start : count.frame.maxX - 4 }
    private var start: CGFloat {
        guard hasLights else { return 16 }
        return (window?.standardWindowButton(.zoomButton)).map { convert($0.bounds, from: $0).maxX + 20 } ?? 88
    }
    override func layout() { super.layout(); place() }
    private func place() {
        func put(_ view: NSView, x: CGFloat, _ size: NSSize) { view.frame = CGRect(x: x, y: ((bounds.height - 1 - size.height) / 2).rounded(), width: size.width, height: size.height) }
        put(mark, x: start, NSSize(width: 15, height: 15))
        var x = bounds.width - Self.margin
        for view in [main, pin] as [NSControl] where !view.isHidden { x -= view.intrinsicContentSize.width; put(view, x: x, view.intrinsicContentSize); x -= Self.gap }
        // 标签自报的大小不算左右各 2 的留白，照它给会切掉最后一笔。
        var text = count.intrinsicContentSize
        text.width = ceil(text.width) + 4
        put(count, x: start + 20, text)
        // 行数是次要的：服务名写不全就先不显示它。
        let fits = route.leastWidth <= x - (count.frame.maxX - 4) - Self.gap
        for view in [mark, count] as [NSView] { view.isHidden = !isRecognized || !fits }
        // 服务的名字可以很长，放不下时收短。
        let size = route.intrinsicContentSize, width = min(size.width, max(x - leftEnd - Self.gap - middle, 60))
        put(route, x: x - width, NSSize(width: width, height: size.height))
    }
    /// 语言选择在两边之间居中。服务的名字先收短一些让它；还是放不下就是 nil。窄窗里它不来，传 nil，把上次留的地方收回。
    func room(for width: CGFloat?) -> CGRect? {
        middle = 0
        place()
        guard let width else { return nil }
        // 「钉住」要译好了才有，先给它留着，免得译好的一刻语言选择换地方。
        let pinned = pin.isHidden ? pin.intrinsicContentSize.width + Self.gap : 0, rest = route.frame.maxX - leftEnd - width - 2 * Self.gap
        if rest - pinned < min(route.intrinsicContentSize.width, Self.shortest) { return nil }
        middle = width + Self.gap
        place()
        let low = leftEnd + Self.gap, high = route.frame.minX - Self.gap
        return CGRect(x: max(low + (high - low - width) / 2, low).rounded(), y: 0, width: width, height: Self.height - 1)
    }

    // 它盖在真正的标题栏上，拖动与双击要自己接。
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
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
        NSColor.separatorColor.setFill(); CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
    }
}

/// 源语言、对调、目标语言。宽窗里叠在顶栏中间，窄窗里自成一行。
final class LanguageRow: NSView {
    static let height: CGFloat = 49
    private let model: PanelModel
    var pick: (_ isSource: Bool, _ from: NSView) -> Void = { _, _ in }
    var isInBar = true { didSet { if isInBar != oldValue { needsDisplay = true; needsLayout = true } } }
    private var from: PanelButton!, swap: SwapButton!, to: PanelButton!

    init(_ model: PanelModel) {
        self.model = model
        super.init(frame: .zero)
        from = PanelButton(.init(title: "", style: .popup), name: tr("源语言")) { [unowned self] in pick(true, $0) }
        swap = SwapButton(tr("对调"), symbol: "arrow.left.arrow.right") { [unowned model] in model.swap() }
        to = PanelButton(.init(title: "", style: .popup), name: tr("目标语言")) { [unowned self] in pick(false, $0) }
        [from, swap, to].forEach(addSubview)
        follow(self) { $0.refresh() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    private func refresh() {
        from.face.title = PanelCopy.source(model.from, detected: model.detected)
        to.face.title = Languages.name(model.to)
        swap.isEnabled = model.canSwap
        needsLayout = true
        superview?.needsLayout = true
    }
    var fittingWidth: CGFloat { [from, swap, to].reduce(8) { $0 + $1.intrinsicContentSize.width } }
    override func layout() {
        super.layout()
        let height = bounds.height - (isInBar ? 0 : 1), views = [from, swap, to] as [NSControl]
        // 自成一行时左右至少各留 12。放不下先收「对调」两边的空，还不够再把两个名字一起收短。
        let edge: CGFloat = isInBar ? 0 : 12, isTight = fittingWidth > bounds.width - 2 * edge, gap: CGFloat = isTight ? 2 : 4, middle: CGFloat = isTight ? 24 : 30
        let total = views.reduce(2 * gap) { $0 + ($1 === swap ? middle : $1.intrinsicContentSize.width) }, over = max(total - bounds.width + 2 * edge, 0) / 2
        var x = max((bounds.width - total) / 2, edge).rounded()
        for view in views {
            let size = view.intrinsicContentSize, width = view === swap ? middle : max(size.width - over, 40)
            view.frame = CGRect(x: x, y: ((height - size.height) / 2).rounded(), width: width, height: size.height)
            x += width + gap
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        if isInBar { return }
        NSColor.page.setFill(); bounds.fill()
        NSColor.separatorColor.setFill(); CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
    }
    /// 空白处算顶栏的，仍能拖动窗口。
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point).flatMap { $0 === self ? nil : $0 } }
}

// MARK: 原文与译文

/// 字号、行高与四周留白。
struct PaneSize: Equatable {
    var font: CGFloat, line: CGFloat, inset: CGSize
    static let wide = PaneSize(font: 17, line: 29.75, inset: CGSize(width: 24, height: 20)), narrow = PaneSize(font: 16, line: 27.2, inset: CGSize(width: 20, height: 18))
    /// 中文字体比西文高，按它定一行的下限，中西文混排时每行才一样高。
    private var natural: CGFloat { ceil(font * 1.4) }
    /// 多出来的行距一半在字上面。
    var lift: CGFloat { (line - natural) / 2 }
    func attributes(_ color: NSColor = .labelColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = natural; paragraph.maximumLineHeight = natural; paragraph.lineSpacing = line - natural
        return [.font: NSFont.systemFont(ofSize: font), .foregroundColor: color, .paragraphStyle: paragraph]
    }
}
@MainActor private func makeText<T: NSTextView>(_ type: T.Type) -> T {
    let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
    storage.addLayoutManager(layout); layout.addTextContainer(container)
    container.widthTracksTextView = true
    container.lineFragmentPadding = 0
    let view = T(frame: CGRect(x: 0, y: 0, width: 100, height: 100), textContainer: container)
    view.isRichText = false
    view.importsGraphics = false
    view.drawsBackground = false
    view.isVerticallyResizable = true
    view.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    return view
}
@MainActor private func makeScroll(_ background: NSColor) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.automaticallyAdjustsContentInsets = false
    scroll.backgroundColor = background
    return scroll
}

final class SourceTextView: NSTextView {
    /// Esc 默认弹出单词补全，在这里没有用。
    override func cancelOperation(_ sender: Any?) {}
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText() else { return }
        var attributes = typingAttributes
        attributes[.foregroundColor] = NSColor.quiet
        NSAttributedString(string: tr("输入文字"), attributes: attributes).draw(at: textContainerOrigin)
    }
    override func didChangeText() { super.didChangeText(); needsDisplay = true }   // 占位字的去留
}
final class SourcePane: NSView, NSTextViewDelegate {
    private let model: PanelModel, scroll = makeScroll(.page)
    let text = makeText(SourceTextView.self)
    /// 没带上选中的文字时，底下那一行。
    private var hint: NoticeView?
    var size = PaneSize.wide { didSet { if size != oldValue { restyle() } } }

    init(_ model: PanelModel) {
        self.model = model
        super.init(frame: .zero)
        scroll.documentView = text
        addSubview(scroll)
        text.allowsUndo = true
        // 原文是什么就送什么，不许输入时被改写。
        text.isAutomaticQuoteSubstitutionEnabled = false; text.isAutomaticDashSubstitutionEnabled = false; text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false; text.isAutomaticLinkDetectionEnabled = false; text.isAutomaticDataDetectionEnabled = false
        text.string = model.text
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.delegate = self
        text.setAccessibilityLabel(tr("原文"))
        restyle()
        follow(self) { $0.refresh() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        var room = bounds.height
        if let hint {
            let width = bounds.width - 2 * size.inset.width, height = hint.height(width: width)
            hint.frame = CGRect(x: size.inset.width, y: size.inset.height, width: width, height: height)
            room = max(room - height - size.inset.height, 0)
        }
        scroll.frame = CGRect(x: 0, y: bounds.height - room, width: bounds.width, height: room)
        text.minSize = CGSize(width: 0, height: room)
        if text.frame.width != bounds.width { text.frame.size.width = bounds.width }
        text.sizeToFit()
    }
    private func restyle() {
        let attributes = size.attributes()
        text.textContainerInset = CGSize(width: size.inset.width, height: size.inset.height + size.lift)
        text.typingAttributes = attributes
        text.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: (text.string as NSString).length))
        needsLayout = true
    }
    override func draw(_ dirtyRect: NSRect) { NSColor.page.setFill(); bounds.fill() }   // 那一行的底
    var stops: [NSView] { [text] + (hint?.keyStops ?? []) }
    /// 权限名跟系统走，不写死。
    private func showHint() {
        guard model.lacksAccess != (hint != nil) else { return }
        hint?.removeFromSuperview()
        hint = nil
        if model.lacksAccess {
            let words = PanelNotice(lead: .none, text: tr("要带上选中的文字，需要「\(Permission.accessibility.shortName)」权限"), buttons: [])
            let view = NoticeView(words, .row, buttons: [
                PanelButton(.init(title: tr("开启…"))) { [unowned model] _ in model.requestAccess() },
                PanelButton(.init(title: tr("不再提示"))) { [unowned model] _ in model.hideAccessHint() },
            ])
            view.leastText = 100
            addSubview(view)
            view.announce()
            hint = view
        }
        needsLayout = true
    }
    /// 对调后译文成了原文。走输入的路子写进去，⌘Z 能撤回来。
    private func refresh() {
        showHint()
        let new = model.text
        guard text.string != new, !text.hasMarkedText() else { return }
        let all = NSRange(location: 0, length: (text.string as NSString).length)
        guard text.shouldChangeText(in: all, replacementString: new) else { return }
        text.textStorage?.replaceCharacters(in: all, with: NSAttributedString(string: new, attributes: size.attributes()))
        text.didChangeText()
    }
    /// 连同撤销记录和输入法里没上屏的字：图上已经遮住的，不能再按 ⌘Z 找回来。
    func erase() {
        text.inputContext?.discardMarkedText()
        text.unmarkText()
        text.string = ""
        text.undoManager?.removeAllActions()
        text.typingAttributes = size.attributes()
        text.needsDisplay = true
        needsLayout = true
    }
    // 输入法还没上屏的字不算原文。
    func textDidChange(_ notification: Notification) { if !text.hasMarkedText() { model.edit(text.string) } }
    func textViewDidChangeSelection(_ notification: Notification) {
        let range = text.selectedRange()
        let picked = range.length == 0 || text.hasMarkedText() ? nil : (text.string as NSString).substring(with: range)
        if model.selection != picked { model.selection = picked }
    }
}

final class ResultTextView: NSTextView {
    /// 还在接着来：末尾画一小块。
    var isReceiving = false { didSet { if isReceiving != oldValue { needsDisplay = true } } }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isReceiving, let layoutManager, let textContainer else { return }
        let count = layoutManager.numberOfGlyphs
        var end = layoutManager.extraLineFragmentRect
        if end.height == 0, count > 0 {
            end = layoutManager.boundingRect(forGlyphRange: NSRange(location: count - 1, length: 1), in: textContainer)
            end.origin.x = end.maxX
        }
        NSColor.quiet.setFill()
        CGRect(x: textContainerOrigin.x + end.minX + 3, y: textContainerOrigin.y + end.minY + 5, width: 8, height: 18).fill()
    }
}
final class TargetPane: NSView {
    private final class Page: NSView { override var isFlipped: Bool { true } }
    private let model: PanelModel, scroll = makeScroll(.card), page = Page()
    let text = makeText(ResultTextView.self)
    var pickRoute: (NSView) -> Void = { _ in }, pickLanguage: (_ isSource: Bool, _ from: NSView) -> Void = { _, _ in }
    private var notice: NoticeView?, trouble: NoticeView?
    private let credit: CreditButton
    /// 上一次画的字与样子，没变就不重排。
    private var drawn: (text: String?, isStale: Bool) = (nil, false)
    var size = PaneSize.wide { didSet { if size != oldValue { drawn.text = nil; refresh() } } }

    init(_ model: PanelModel) {
        self.model = model
        credit = CreditButton { [unowned model] in model.openCredit() }
        super.init(frame: .zero)
        scroll.documentView = page
        addSubview(scroll)
        addSubview(credit)
        page.addSubview(text)
        text.isEditable = false
        text.setAccessibilityLabel(tr("译文"))
        follow(self) { $0.refresh() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func refresh() {
        credit.credit = model.credit
        let shown = model.shown, isStale = if case .stale = model.phase { true } else { false }
        text.isHidden = shown == nil
        text.isReceiving = if case .running = model.phase { shown != nil } else { false }
        if let shown, drawn.text != shown || drawn.isStale != isStale {
            var attributes = size.attributes(isStale ? .quiet : .labelColor)
            if isStale { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            text.textStorage?.setAttributedString(NSAttributedString(string: shown, attributes: attributes))
        }
        if shown == nil, drawn.text != nil { text.string = "" }
        drawn = (shown, isStale)
        show(model.notice, isRow: shown != nil, in: &notice)
        show(model.trouble.map { PanelNotice(lead: .failure, text: $0, buttons: [], isAlarming: true) }, isRow: true, in: &trouble)
        needsLayout = true
    }
    private func show(_ value: PanelNotice?, isRow: Bool, in slot: inout NoticeView?) {
        let style: NoticeView.Style = isRow ? .row : .page
        if slot?.notice == value, slot?.style == style || value == nil { return }
        slot?.removeFromSuperview()
        slot = value.map { value in
            let view = NoticeView(value, style) { [unowned self] in press($0, $1) }
            page.addSubview(view)
            view.announce()
            return view
        }
    }
    private func press(_ button: PanelNotice.Button, _ view: NSView) {
        switch button {
        case .changeService: pickRoute(view)
        case .pickSource: pickLanguage(true, view)
        case .pickTarget: pickLanguage(false, view)
        default: model.press(button)
        }
    }
    override func layout() {
        super.layout()
        let width = bounds.width - 2 * size.inset.width, rows = [notice, trouble].compactMap(\.self), line = CreditButton.height
        var y = size.inset.height
        if !text.isHidden, let manager = text.layoutManager, let container = text.textContainer {
            text.frame = CGRect(x: size.inset.width, y: y, width: width, height: text.frame.height)
            text.textContainerInset = CGSize(width: 0, height: size.lift)
            manager.ensureLayout(for: container)
            let height = ceil(manager.usedRect(for: container).height + 2 * size.lift)
            text.frame.size.height = height
            y += height + 10
        }
        // 出处紧跟译文；放不下时停在底边，译文在它上面滚。
        let all = rows.reduce(y + (credit.isHidden ? 0 : line + 10)) { $0 + $1.height(width: width) + 10 } - 10 + size.inset.height
        let isStuck = !credit.isHidden && all > bounds.height, room = bounds.height - (isStuck ? 10 + line + size.inset.height : 0)
        scroll.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(room, 0))
        scroll.verticalScrollElasticity = credit.isHidden || isStuck ? .automatic : .none   // 出处不在滚动的那一页里，不能让译文自己弹开
        if !credit.isHidden {
            credit.frame = CGRect(x: size.inset.width, y: isStuck ? room + 10 : y, width: min(credit.intrinsicContentSize.width, width), height: line)
            if !isStuck { y += line + 10 }
        }
        for view in rows {
            view.frame = CGRect(x: size.inset.width, y: y, width: width, height: view.height(width: width))
            y += view.frame.height + 10
        }
        page.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(y - 10 + (isStuck ? 0 : size.inset.height), room))
    }
    override func draw(_ dirtyRect: NSRect) { NSColor.card.setFill(); bounds.fill() }
    var stops: [NSView] { credit.keyStops + page.keyStops }
}

/// 译文下面的一行出处。有图用原图，不改颜色与比例；读不到时写字。
final class CreditButton: NSButton {
    static let height: CGFloat = 16
    var credit: VendorCredit? { didSet { if credit != oldValue { refresh() } } }
    private var picture: NSImage?
    private let open: @MainActor () -> Void

    init(open: @escaping @MainActor () -> Void) {
        self.open = open
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        target = self; action = #selector(tapped)
        refresh()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    private func refresh() {
        isHidden = credit == nil
        isEnabled = credit?.link != nil
        picture = credit?.image.flatMap(NSImage.init(named:)).flatMap { $0.size.height > 0 ? $0 : nil }
        title = credit?.text ?? ""
        toolTip = picture == nil ? nil : title
        cell?.setAccessibilityRole(isEnabled ? .link : .staticText)
        cell?.setAccessibilityLabel(title); cell?.setAccessibilityValue(isEnabled ? nil : title)
        invalidateIntrinsicContentSize()
        superview?.needsLayout = true
        needsLayout = true
        needsDisplay = true
    }
    /// 写成图的、收短了的，悬停时给全文。
    override func layout() {
        super.layout()
        toolTip = picture != nil || bounds.width < intrinsicContentSize.width ? title : nil
    }
    private var text: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.quiet, .paragraphStyle: paragraph])
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: picture.map { $0.size.width * Self.height / $0.size.height } ?? ceil(text.size().width), height: Self.height)
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { bounds.fill() }
    override func draw(_ dirtyRect: NSRect) {
        if let picture { return picture.draw(in: CGRect(origin: .zero, size: intrinsicContentSize), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue]) }
        let text = text, height = text.size().height
        text.draw(with: CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
    @objc private func tapped() { open() }
}

/// 一句话和它的按钮。
final class NoticeView: NSView {
    enum Style {
        /// 没有译文时，文字在上按钮在下。
        case page
        /// 跟在译文后面，排成一行。
        case row
        /// 选区里的卡没有译文时，也是一行，字是正文的样子。
        case card
    }
    let notice: PanelNotice, style: Style
    private let lead: NSView?, label: NSTextField, buttons: [PanelButton]

    convenience init(_ notice: PanelNotice, _ style: Style, press: @escaping (PanelNotice.Button, NSView) -> Void) {
        // 一句话只突出最后那个按钮。
        let last = notice.buttons.last
        self.init(notice, style, buttons: notice.buttons.map { button in
            PanelButton(.init(title: button.title, style: button.isPopup ? .popup : button.isPrimary && button == last ? .primary : .plain)) { press(button, $0) }
        })
    }
    /// 按钮不是译文那几种时自己给。
    init(_ notice: PanelNotice, _ style: Style, buttons: [PanelButton]) {
        self.notice = notice; self.style = style; self.buttons = buttons
        lead = switch notice.lead {
        case .none: nil
        case .busy: Self.spinner()
        case .failure: symbolView("exclamationmark.triangle", 14, .failure)
        case .symbol(let name): symbolView(name, 14, .labelColor)
        }
        label = NSTextField(wrappingLabelWithString: notice.text)
        label.isSelectable = false
        label.font = .systemFont(ofSize: style == .page ? 14 : style == .row ? 12 : 13, weight: notice.isAlarming ? .medium : .regular)
        label.textColor = notice.isAlarming ? .failure : style == .row ? .quiet : .labelColor
        super.init(frame: .zero)
        ([lead, label] as [NSView?]).compactMap(\.self).forEach(addSubview)
        buttons.forEach(addSubview)
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(notice.text)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    /// 变化不在键盘焦点上，旁白用户看不到，主动念一遍。
    func announce() {
        guard let window else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: notice.text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
    /// 强调色的那个，回车也是它。
    var main: PanelButton? { buttons.last { $0.face.style == .primary } }
    private static func spinner() -> NSView {
        let view = NSProgressIndicator()
        view.style = .spinning; view.controlSize = .small
        view.startAnimation(nil)
        view.setAccessibilityLabel(tr("进行中"))
        return view
    }
    private var textX: CGFloat { lead == nil ? 0 : 26 }
    private var buttonsWidth: CGFloat { buttons.reduce(-8) { $0 + $1.intrinsicContentSize.width + 8 } }
    private func textRoom(_ width: CGFloat) -> CGFloat { width - textX - (buttons.isEmpty ? 0 : buttonsWidth + 12) }
    /// 排成一行时至少给字留多宽。
    var leastText: CGFloat = 60
    /// 按钮占得太多，留给字的不够了，就照没有译文时那样放到下面。
    private func isRow(_ width: CGFloat) -> Bool { style != .page && textRoom(width) >= leastText }
    private func textSize(_ width: CGFloat) -> CGSize {
        let room = isRow(width) ? textRoom(width) : width - textX
        let size = label.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: room, height: .greatestFiniteMagnitude))
        return CGSize(width: min(ceil(size.width), room), height: ceil(size.height))
    }
    /// 排成一行、字不折行时有多宽。
    var fittingWidth: CGFloat { textX + ceil(label.cell!.cellSize.width) + (buttons.isEmpty ? 0 : buttonsWidth + 12) }
    func height(width: CGFloat) -> CGFloat {
        let text = max(textSize(width).height, 20)
        return buttons.isEmpty ? text : isRow(width) ? max(text, 28) : text + 12 + 28
    }
    override func layout() {
        super.layout()
        // 文字框自己左边留了 2 点，往回挪才与上面的译文对齐。
        let isRow = isRow(bounds.width), text = textSize(bounds.width), line = isRow && !buttons.isEmpty ? bounds.height : max(text.height, 20)
        lead?.frame = CGRect(x: 0, y: ((line - 18) / 2).rounded(), width: 18, height: 18)
        label.frame = CGRect(x: textX - 2, y: ((line - text.height) / 2).rounded(), width: text.width, height: text.height)
        var x = isRow ? bounds.width - buttonsWidth : 0
        for button in buttons {
            let size = button.intrinsicContentSize
            button.frame = CGRect(x: x, y: isRow ? ((line - 28) / 2).rounded() : line + 12, width: size.width, height: size.height)
            x += size.width + 8
        }
    }
}
