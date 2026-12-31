import AppKit
import Look
import OCRCommon

/// 贴在选区下方的结果：认的时候、没有字、失败时是一条，有字、要确认时是一张卡（画板 LangRegionOcr、LangStatesOcr）。
/// 自己不带底色，里面那一块是 `FloatingPlate`，选区服务因此不再垫。内容变了就地换，不用重新挂。
final class RegionCard: NSView {
    static let width: CGFloat = 470, barWidth: CGFloat = 318
    private let model: ReviewModel, act: (ReviewStrip.Act) -> Void, copy: () -> Void, review: () -> Void
    private let bar = FloatingPlate(), strip: ReviewStripView, sheet: ResultSheet
    private lazy var barWidth = bar.widthAnchor.constraint(equalToConstant: Self.barWidth)
    /// 挪了框，正在取新的一块。
    var isWaiting = false { didSet { if isWaiting != oldValue { update() } } }
    /// 强调色的那个按钮，回车也是它。
    private(set) var primary: (() -> Void)?

    init(_ model: ReviewModel, act: @escaping (ReviewStrip.Act) -> Void, copy: @escaping () -> Void, review: @escaping () -> Void) {
        self.model = model; self.act = act; self.copy = copy; self.review = review
        strip = ReviewStripView(.bar, run: act)
        sheet = ResultSheet(model, act: act, copy: copy, review: review)
        super.init(frame: .zero)
        Self.fill(bar, with: strip)
        bar.heightAnchor.constraint(equalToConstant: FloatingBar.height).isActive = true
        update()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private var line: ReviewStrip? {
        if isWaiting { return .init(lead: .busy, text: Wording.recognizing, acts: [.cancel]) }
        switch model.phase {
        case .recognizing: return model.strip
        case .ready: return model.rows.isEmpty ? .init(lead: .none, text: Wording.empty, acts: [.again, .dismiss]) : nil
        // 用键盘挪过框，或在「正在运行」页里停掉了：图还没认，等用户说。
        case .stopped, .changed: return .init(lead: .none, text: "", acts: [.recognize, .dismiss])
        case .failed: return model.engine.info.isOnDevice && !model.isEngineMissing ? model.strip : nil   // 外接的要能换服务，放在卡里
        case .unsent: return nil
        }
    }
    func update() {
        if let line {
            strip.show(line)
            barWidth.isActive = !line.text.isEmpty
            let main = line.acts.last { !$0.isCross && $0 != .stop }
            primary = main.map { main in { [act] in act(main) } }
            show(bar)
        } else {
            primary = sheet.update()
            show(sheet)
        }
    }
    /// 什么都不显示，等用户重新框。
    func clear() { primary = nil; subviews.forEach { $0.removeFromSuperview() } }
    private func show(_ plate: FloatingPlate) {
        guard plate.superview !== self else { return }
        subviews.forEach { $0.removeFromSuperview() }
        Self.fill(self, with: plate)
    }
    private static func fill(_ outer: NSView, with inner: NSView) {
        inner.translatesAutoresizingMaskIntoConstraints = false
        outer.addSubview(inner)
        NSLayoutConstraint.activate([inner.leadingAnchor.constraint(equalTo: outer.leadingAnchor), inner.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
                                     inner.topAnchor.constraint(equalTo: outer.topAnchor), inner.bottomAnchor.constraint(equalTo: outer.bottomAnchor)])
    }
}
extension ReviewModel {
    var hasText: Bool { phase == .ready && !rows.isEmpty }
    /// 有低于门槛或没有评分的行，或顺序不明：该看一眼原图。用户自己打的行不算。
    var needsReview: Bool { order != .certain || rows.contains { $0.isDoubtful || $0.confidence == nil && !$0.isAdded } }
}

/// 上面是认出的字，或一句话说明现在怎样；下面左边选服务，右边是下一步。
private final class ResultSheet: FloatingPlate {
    private static let tallest = 8
    private let model: ReviewModel, act: (ReviewStrip.Act) -> Void, copy: () -> Void, review: () -> Void
    private let note: InsetStripView, line: ReviewStripView, words = ResultText(width: RegionCard.width - 28), scroll = NSScrollView(), foot = NSStackView(), engine = EnginePop()
    private var batch = -1, shown: [String] = []
    private weak var copyAll: NSButton?

    init(_ model: ReviewModel, act: @escaping (ReviewStrip.Act) -> Void, copy: @escaping () -> Void, review: @escaping () -> Void) {
        self.model = model; self.act = act; self.copy = copy; self.review = review
        note = InsetStripView(isQuiet: true, run: act); line = ReviewStripView(.bar, run: act)
        super.init()
        scroll.documentView = words
        // 结果刚换、文字框还没跟上时，框里仍是旧字，不能写回去。
        words.onEdit = { [weak self] in if self?.batch == model.batch, !model.isClosed { model.plainText = $0 } }
        words.onCopy = { if let part = $0 { model.copy(only: part) } else { copy() } }
        words.onResize = { [weak self] in self?.invalidateIntrinsicContentSize(); self?.needsLayout = true }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        engine.target = self; engine.action = #selector(chosen)
        foot.spacing = 4
        foot.alignment = .centerY
        for view in [note, line, scroll, foot] { addSubview(view) }
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(Wording.title)
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: RegionCard.width, height: top + body + 14 + 32 + 10) }
    /// 正文从哪里开始、有多高。
    private var top: CGFloat { scroll.isHidden ? 6 : note.isHidden ? 16 : 10 + InsetStripView.height + 12 }
    private var body: CGFloat { scroll.isHidden ? FloatingBar.height - 14 : min(words.frame.height, ResultText.height(of: Self.tallest)) }
    override func layout() {
        super.layout()
        note.frame = CGRect(x: 10, y: 10, width: bounds.width - 20, height: InsetStripView.height)
        line.frame = CGRect(x: 4, y: top, width: bounds.width - 8, height: FloatingBar.height)
        scroll.frame = CGRect(x: 18, y: top, width: bounds.width - 28, height: body)
        foot.frame = CGRect(x: 10, y: bounds.height - 42, width: bounds.width - 20, height: 32)
        words.reveal()
    }

    /// 照模型重画。返回主按钮要做的事。
    func update() -> (() -> Void)? {
        let hasText = model.hasText, state = model.strip
        note.isHidden = !hasText || state == nil
        line.isHidden = hasText; scroll.isHidden = !hasText
        if hasText { if let state { note.show(state) } } else if var state { state.acts = []; line.show(state) }
        if batch != model.batch {
            batch = model.batch
            words.show(model.plainText)
        }
        let acts = hasText ? [] : state?.acts.filter { !$0.isCross } ?? []
        fillFoot(acts)
        copyAll?.isEnabled = model.canSend
        invalidateIntrinsicContentSize()
        needsLayout = true
        if hasText { return copy }
        return acts.last.map { main in { [act] in act(main) } }
    }
    /// 换了才重建，否则键盘焦点会丢。
    private func fillFoot(_ acts: [ReviewStrip.Act]) {
        let choices = model.engines.map { $0.info.title + ($0.info.problem ?? "") } + [model.engine.info.id.rawValue, "\(model.isEngineMissing)"]
        let new = choices + acts.map(\.title) + ["\(model.hasText) \(model.needsReview)"]
        guard new != shown else { return }
        shown = new
        engine.list(model, withSettings: false)
        let room = NSView()
        room.setContentHuggingPriority(.init(1), for: .horizontal)
        // 只有「系统」时没有可选的。
        var views: [NSView] = model.engines.count > 1 || model.isEngineMissing || !model.engine.info.isOnDevice ? [engine, room] : [room]
        if model.hasText {
            let open = model.needsReview ? LabelButton(Wording.review, isPrimary: false) { [review] in review() } : FloatingBarButton(Wording.reviewInWindow, symbol: "arrow.up.right.square") { [review] in review() }
            let all = LabelButton(Wording.copyText, isPrimary: true) { [copy] in copy() }
            copyAll = all
            views += [open, all]
        } else {
            views += acts.map { one in LabelButton(one.title, isPrimary: one == acts.last) { [act] in act(one) } }
        }
        foot.setViews(views, in: .leading)
        if model.needsReview || !model.hasText, views.count > 2 { foot.setCustomSpacing(8, after: views[views.count - 2]) }
    }
    @objc private func chosen() { if let id = engine.chosenEngine { model.choose(id) } }
}

/// 认出的字，一行一段，太长的行折下去。点进来就能选、改、复制；这时按键归它，Esc 交还选区，⌘⏎ 复制全部。
private final class ResultText: NSTextView {
    private static let line: CGFloat = 21, gap: CGFloat = 9
    static func height(of lines: Int) -> CGFloat { CGFloat(lines) * (line + gap) - gap }
    private static var look: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line; paragraph.maximumLineHeight = line
        paragraph.paragraphSpacing = gap
        return [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph, .baselineOffset: 3]   // 行高比字高，字放在正中
    }
    var onEdit: (String) -> Void = { _ in }, onResize: () -> Void = {}
    /// 选中的一段；nil 即全部。
    var onCopy: (String?) -> Void = { _ in }
    /// 选区里别处也有撤销，各记各的。
    private let history = UndoManager()
    /// 刚改过字，排好之后让光标露出来。
    private var isMoved = false

    convenience init(width: CGFloat) {
        self.init(frame: CGRect(x: 0, y: 0, width: width, height: Self.line))
        _ = layoutManager   // 用旧的排版：高度当场量得准
        textContainer?.lineFragmentPadding = 0
        textContainerInset = .zero
        isVerticallyResizable = false
        isRichText = false
        importsGraphics = false
        drawsBackground = false
        allowsUndo = true
        // 认出什么就是什么，不许输入时被改写。
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false; isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false; isAutomaticLinkDetectionEnabled = false; isAutomaticDataDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        inlinePredictionType = .no
        setAccessibilityLabel(Wording.list)
    }
    override var undoManager: UndoManager? { history }

    /// 换了一份结果。撤销记录一起换掉，否则 ⌘Z 会把旧字叫回来。
    func show(_ text: String) {
        textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Self.look))
        typingAttributes = Self.look
        setSelectedRange(NSRange(location: 0, length: 0))
        history.removeAllActions()
        fit()
    }
    private func fit() {
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        setFrameSize(CGSize(width: frame.width, height: max(Self.line, ceil(layoutManager.usedRect(for: textContainer).height))))
    }
    override func didChangeText() { super.didChangeText(); changed() }
    private func changed() {
        fit()
        isMoved = true
        onResize()
        if !hasMarkedText() { onEdit(string) }   // 组字中的拼音不算内容
    }
    func reveal() {
        guard isMoved else { return }
        isMoved = false
        scrollRangeToVisible(selectedRange())
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        onEdit(string)   // 组到一半的字按原样留下
        setSelectedRange(NSRange(location: selectedRange().upperBound, length: 0))
        return true
    }

    // MARK: 复制与撤销。走应用自己的剪贴板，写不进去时卡上会说明

    override func copy(_ sender: Any?) {
        let range = selectedRange()
        onCopy(range.length > 0 ? (string as NSString).substring(with: range) : nil)
    }
    override func cut(_ sender: Any?) {
        guard selectedRange().length > 0 else { return }
        copy(sender)
        delete(sender)
    }
    /// 撤销与重做不走 `didChangeText`；不跟上，复制出去的就不是看到的字。
    private func undo(isRedo: Bool) {
        guard isRedo ? history.canRedo : history.canUndo else { return }
        if isRedo { history.redo() } else { history.undo() }
        changed()
    }

    // MARK: 按键

    override func keyDown(with event: NSEvent) {
        guard !hasMarkedText(), event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 53: window?.makeFirstResponder(nil)   // 窗口会把后面的键交还给选区
        case 48: nextResponder?.keyDown(with: event)   // 由选区轮转到下一个控件
        default: super.keyDown(with: event)
        }
    }
    /// 选区出现时本应用不在前台，主菜单收不到按键，编辑文字的几个自己认。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift]), key = event.charactersIgnoringModifiers?.lowercased()
        guard !isHiddenOrHasHiddenAncestor, !hasMarkedText(), modifiers == .command || modifiers == [.command, .shift] && key == "z" else { return super.performKeyEquivalent(with: event) }
        let isEditing = window?.firstResponder === self
        switch key {
        case _ where event.keyCode == 36 || event.keyCode == 76: onCopy(nil)
        case "c": copy(nil)
        case "x" where isEditing: cut(nil)
        case "v" where isEditing: pasteAsPlainText(nil)
        case "a" where isEditing: selectAll(nil)
        case "z" where isEditing: undo(isRedo: modifiers.contains(.shift))
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
    /// 右键菜单只留剪切、复制、粘贴：查询、服务那些另开的窗口会被选区盖住。
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        window?.makeFirstResponder(self)
        menu.allowsContextMenuPlugIns = false
        menu.items = menu.items.filter { [#selector(cut(_:)), #selector(copy(_:)), #selector(paste(_:))].contains($0.action) }
        return menu
    }
}

/// 选识别服务：高 28，左边图标，右边上下箭头。菜单与键盘都是系统的。
private final class EnginePop: NSPopUpButton {
    private static let words: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
    init() {
        super.init(frame: .zero, pullsDown: false)
        isBordered = false
        autoenablesItems = false
        cell?.setAccessibilityLabel(Wording.engine)
        toolTip = Wording.engine
        setContentHuggingPriority(.required, for: .horizontal)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    private var name: String { selectedItem?.title ?? Wording.engine }
    private var icon: NSImage? { selectedItem?.image }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var intrinsicContentSize: NSSize {
        NSSize(width: (icon == nil ? 11 : 29) + min(200, ceil((name as NSString).size(withAttributes: Self.words).width)) + 27, height: 28)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.control.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        func symbol(_ image: NSImage?, _ size: CGFloat, _ color: NSColor, midX: CGFloat) {
            guard let image = image?.withSymbolConfiguration(.init(pointSize: size, weight: .regular).applying(.preferringMonochrome())) else { return }
            // 用调色板上色会把屏幕那一层也填实，所以整张染色。
            let tinted = NSImage(size: image.size, flipped: false) { image.draw(in: $0); color.setFill(); $0.fill(using: .sourceAtop); return true }
            tinted.draw(in: CGRect(x: midX - image.size.width / 2, y: bounds.midY - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        symbol(icon, 12, .labelColor, midX: 15.5)
        symbol(NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil), 10, .quiet, midX: bounds.maxX - 13.5)
        let left: CGFloat = icon == nil ? 11 : 29, size = (name as NSString).size(withAttributes: Self.words)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (name as NSString).draw(with: CGRect(x: left, y: (bounds.midY - size.height / 2).rounded(), width: bounds.width - left - 27, height: size.height),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: Self.words.merging([.paragraphStyle: paragraph]) { $1 })
    }
}
