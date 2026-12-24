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
    /// 有低于门槛或没有评分的行，或顺序不明：该看一眼原图。
    var needsReview: Bool { order != .certain || rows.contains { $0.isDoubtful || $0.confidence == nil } }
}

/// 上面是认出的字，或一句话说明现在怎样；下面左边选服务，右边是下一步。
private final class ResultSheet: FloatingPlate {
    private static let tallest = 8
    private let model: ReviewModel, act: (ReviewStrip.Act) -> Void, copy: () -> Void, review: () -> Void
    private let note: InsetStripView, line: ReviewStripView, words = ResultText(), scroll = NSScrollView(), foot = NSStackView(), engine = EnginePop()
    private var batch = -1, shown: [String] = []

    init(_ model: ReviewModel, act: @escaping (ReviewStrip.Act) -> Void, copy: @escaping () -> Void, review: @escaping () -> Void) {
        self.model = model; self.act = act; self.copy = copy; self.review = review
        note = InsetStripView(isQuiet: true, run: act); line = ReviewStripView(.bar, run: act)
        super.init()
        scroll.documentView = words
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
    }

    /// 照模型重画。返回主按钮要做的事。
    func update() -> (() -> Void)? {
        let hasText = model.hasText, state = model.strip
        note.isHidden = !hasText || state == nil
        line.isHidden = hasText; scroll.isHidden = !hasText
        if hasText { if let state { note.show(state) } } else if var state { state.acts = []; line.show(state) }
        if batch != model.batch {
            batch = model.batch
            words.show(model.rows.map(\.text), width: RegionCard.width - 28)
        }
        let acts = hasText ? [] : state?.acts.filter { !$0.isCross } ?? []
        fillFoot(acts)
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
            views += [open, LabelButton(Wording.copyText, isPrimary: true) { [copy] in copy() }]
        } else {
            views += acts.map { one in LabelButton(one.title, isPrimary: one == acts.last) { [act] in act(one) } }
        }
        foot.setViews(views, in: .leading)
        if model.needsReview || !model.hasText, views.count > 2 { foot.setCustomSpacing(8, after: views[views.count - 2]) }
    }
    @objc private func chosen() { if let id = engine.chosenEngine { model.choose(id) } }
}

/// 认出的字，一行一段。只看不改，太长的行折下去。
private final class ResultText: NSView {
    private static let line: CGFloat = 21, gap: CGFloat = 9, font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    static func height(of lines: Int) -> CGFloat { CGFloat(lines) * (line + gap) - gap }
    private var words = NSAttributedString()
    override var isFlipped: Bool { true }
    func show(_ lines: [String], width: CGFloat) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = Self.line; paragraph.maximumLineHeight = Self.line
        paragraph.paragraphSpacing = Self.gap
        words = NSAttributedString(string: lines.joined(separator: "\n"), attributes: [.font: Self.font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph,
                                                                                      .baselineOffset: 3])   // 行高比字高，字放在正中
        let height = words.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
        frame = CGRect(x: 0, y: 0, width: width, height: ceil(height))
        needsDisplay = true
        setAccessibilityElement(true); setAccessibilityRole(.staticText); setAccessibilityLabel(Wording.list); setAccessibilityValue(words.string)
    }
    override func draw(_ dirtyRect: NSRect) { words.draw(with: bounds, options: [.usesLineFragmentOrigin]) }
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
