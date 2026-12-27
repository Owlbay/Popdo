import AppKit
import Look
import OCRCommon

/// 来源。剩下的地方写不出几个字时整个不显示，不留孤零零一个「…」；字还在，悬停与旁白照旧。
final class OriginLabel: NSTextField {
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        textColor = size.width < min(intrinsicContentSize.width.rounded(.down), 36) ? .clear : .quiet
    }
}
/// 顶栏：标题与来源、识别服务、缩小范围、翻译、复制。
final class ReviewTopBar: NSView {
    static let height: CGFloat = 52
    private let model: ReviewModel
    private let engine = NSPopUpButton(), narrow: FloatingBarButton, translate: LabelButton, copy: LabelButton
    private let rule = FloatingBarSeparator(), row = NSStackView()
    private var shown: [String] = []
    /// 全屏时没有红绿灯，左边不留它们的位置。
    var hasLights = true { didSet { inset() } }
    var stops: [NSControl] { row.keyStops }

    init(_ model: ReviewModel) {
        self.model = model
        narrow = FloatingBarButton(Wording.narrow, symbol: "crop") { model.toggleRegion() }
        translate = LabelButton(Wording.translate, symbol: "translate", isPrimary: false) { model.translate() }
        copy = LabelButton(Wording.copy, isPrimary: true) { model.copy() }
        super.init(frame: .zero)
        wantsLayer = true
        let title = NSTextField(labelWithString: Wording.title)
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        let detail = OriginLabel(labelWithString: Wording.origin(model.origin) ?? "")
        detail.font = .systemFont(ofSize: 12)
        detail.lineBreakMode = .byTruncatingMiddle
        detail.toolTip = detail.stringValue
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        engine.controlSize = .large
        engine.font = .systemFont(ofSize: 13)
        engine.autoenablesItems = false
        engine.target = self; engine.action = #selector(chosen)
        engine.cell?.setAccessibilityLabel(Wording.engine)
        // 窗口最窄时按钮和标题都让不出来：先让来源，再让这里的服务名，悬停看得到全名。
        engine.cell?.lineBreakMode = .byTruncatingTail
        engine.setContentCompressionResistancePriority(.init(260), for: .horizontal)
        let room = NSView()
        room.setContentHuggingPriority(.init(1), for: .horizontal)
        for view in [title, detail, room, engine, narrow, rule, translate, copy] { row.addArrangedSubview(view) }
        row.alignment = .centerY
        row.spacing = 8
        row.setCustomSpacing(4, after: narrow); row.setCustomSpacing(4, after: rule)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor)])
        inset()
        update()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    private func inset() { row.edgeInsets = NSEdgeInsets(top: 0, left: hasLights ? 88 : 16, bottom: 0, right: 12) }

    func update() {
        let titles = model.engines.map { $0.info.title + ($0.info.problem ?? "") } + [model.engine.info.title, "\(model.canOpenServices)", "\(model.isEngineMissing)"]
        if titles != shown { shown = titles; fillEngines() }
        for view in [engine, narrow, rule] { view.isHidden = !model.hasPicture }
        for control in [engine, narrow] { control.isEnabled = model.picture != nil }
        let isWhole = model.region == nil, name = isWhole ? Wording.narrow : Wording.whole
        if narrow.isOn != (model.isCropping || !isWhole) { narrow.isOn.toggle() }
        if narrow.toolTip != name { narrow.toolTip = name; narrow.cell?.setAccessibilityLabel(name) }
        let count = model.engine.info.givesLines ? model.chosen.count : 0
        translate.isHidden = model.translation == nil
        translate.say(Wording.button(Wording.translate, count), full: Wording.translateFull(count))
        copy.say(model.isCopied ? Wording.copied : Wording.button(Wording.copy, count), full: model.isCopied ? Wording.copied : Wording.copyFull(count))
        for button in [translate, copy] { button.isEnabled = model.canSend }
    }
    private func fillEngines() {
        engine.list(model, withSettings: model.canOpenServices)
        engine.toolTip = engine.titleOfSelectedItem
    }
    @objc private func chosen() {
        if let id = engine.chosenEngine { model.choose(id) } else {
            model.openServices()
            shown = []   // 选中项停在「服务设置…」上了，换回来
            update()
        }
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.topBar.cgColor }
}

extension NSPopUpButton {
    /// 列出全部识别服务，选中正在用的；用不了的写明原因，不能选。
    func list(_ model: ReviewModel, withSettings: Bool) {
        removeAllItems()
        let current = model.engine.info
        // 正在用的已经不在名单里（刚打开「只用系统自带」）也照样写出来，不冒充别的。
        let listed = model.engines.map(\.info), all = listed.contains { $0.id == current.id } ? listed : [current] + listed
        for info in all {
            let item = NSMenuItem(title: info.title, action: nil, keyEquivalent: "")
            item.representedObject = info.id.rawValue
            item.image = NSImage(systemSymbolName: info.symbol, accessibilityDescription: nil)
            if #available(macOS 27, *) { item.preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
            item.isEnabled = info.problem == nil
            item.badge = info.problem.map { NSMenuItemBadge(string: $0) }
            menu?.addItem(item)
        }
        if withSettings {
            menu?.addItem(.separator())
            menu?.addItem(NSMenuItem(title: Wording.serviceSettings, action: nil, keyEquivalent: ""))
        }
        // 放在最后：往没有选中项的菜单里加一项，系统会自己选上第一个。
        selectItem(at: model.isEngineMissing ? -1 : all.firstIndex { $0.id == current.id } ?? 0)
    }
    /// 选中的那个识别服务。停在「服务设置…」上时为 nil。
    var chosenEngine: OcrEngineID? { (selectedItem?.representedObject as? String).map(OcrEngineID.init) }
}

/// 顶栏以下：左边原图，右边一条状态、全选与分段、识别出的行。窄了就上下摆。
final class ReviewBody: NSView {
    static let listWidth: CGFloat = 432, compactBelow: CGFloat = 720
    private let model: ReviewModel
    let original: OriginalView, table: LineTable
    private let stage = NSScrollView(), list = NSScrollView(), rule = NSBox()
    private let strip: InsetStripView
    private let all = NSButton(checkboxWithTitle: "", target: nil, action: nil), count = NSTextField(labelWithString: "")
    private let style = NSSegmentedControl(labels: OcrPreferences.CopyStyle.allCases.map(Wording.style), trackingMode: .selectOne, target: nil, action: nil)
    private let empty = NSTextField(labelWithString: Wording.empty), again: FloatingBarButton
    private let plain = NSScrollView(), text = NSTextView()
    private var isPlain = false, batch = -1
    var stops: [NSControl] { [strip, all, style, again].flatMap(\.keyStops) }
    /// 键盘平时停在哪里：有行就在行上，纯文本就在文字里。
    var home: NSView? { isPlain && !plain.isHidden ? text : list.isHidden || model.rows.isEmpty ? nil : table }

    init(_ model: ReviewModel) {
        self.model = model
        original = OriginalView(model); table = LineTable(model)
        strip = InsetStripView { model.act($0) }
        again = FloatingBarButton(Wording.recognize, height: 28) { model.recognize() }
        super.init(frame: .zero)
        stage.documentView = original
        stage.hasVerticalScroller = true
        stage.autohidesScrollers = true
        stage.backgroundColor = .stage
        list.documentView = table
        list.drawsBackground = false
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.scrollerStyle = .overlay
        rule.boxType = .separator
        all.allowsMixedState = true
        all.imagePosition = .imageOnly
        all.target = self; all.action = #selector(toggleAll)
        all.cell?.setAccessibilityLabel(Wording.selectAll)
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        count.textColor = .quiet
        style.font = .systemFont(ofSize: 12)
        style.target = self; style.action = #selector(restyle)
        style.cell?.setAccessibilityLabel(Wording.copyStyle)
        empty.textColor = .quiet
        text.isRichText = false
        text.allowsUndo = true
        text.drawsBackground = false
        text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        text.textContainerInset = NSSize(width: 5, height: 5)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.autoresizingMask = [.width]
        text.delegate = self
        text.setAccessibilityLabel(Wording.list)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 26
        text.defaultParagraphStyle = paragraph
        text.typingAttributes = [.font: text.font!, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
        plain.documentView = text
        plain.drawsBackground = false
        plain.hasVerticalScroller = true
        plain.autohidesScrollers = true
        for view in [stage, rule, strip, all, count, style, list, plain, empty, again] { addSubview(view) }
        update()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func update() {
        let hasRows = model.phase == .ready && !model.rows.isEmpty
        isPlain = !model.engine.info.givesLines
        if let new = model.strip { strip.show(new) }
        strip.isHidden = model.strip == nil
        all.isHidden = !hasRows || isPlain; count.isHidden = all.isHidden
        style.isHidden = !hasRows
        list.isHidden = !hasRows || isPlain; plain.isHidden = !hasRows || !isPlain
        empty.isHidden = model.phase != .ready || hasRows
        again.isHidden = model.phase != .stopped || !model.hasPicture
        all.state = model.isAllOn.map { $0 ? .on : .off } ?? .mixed
        count.stringValue = Wording.count(model.chosen.count, of: model.rows.count)
        style.selectedSegment = OcrPreferences.CopyStyle.allCases.firstIndex(of: model.style)!
        stage.isHidden = !model.hasPicture; rule.isHidden = stage.isHidden
        table.update()
        // 换了一份结果就连撤销记录一起换掉，否则 ⌘Z 会把刚被遮住的旧字叫回来，或者按旧位置改新字而越界。
        // 不能只看文字变没变：先全删再改图，前后都是空的。
        if batch != model.batch {
            batch = model.batch
            text.string = isPlain ? model.plainText : ""
            text.breakUndoCoalescing()
            text.undoManager?.removeAllActions()
        }
        if !model.isCropping { original.dropDrag() }
        needsLayout = true
        original.needsDisplay = true
        window?.invalidateCursorRects(for: original)
    }
    /// 撤销与重做只改文字框，不发文字变动的通知；不跟上，复制出去的就不是看到的字。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
            if let undo = window?.undoManager { NotificationCenter.default.addObserver(self, selector: #selector(typed), name: name, object: undo) }
        }
    }
    /// 图刚换、文字框还没跟上时，框里仍是旧字，不能写回去。
    @objc private func typed() { if isPlain, batch == model.batch { model.plainText = text.string } }
    override func layout() {
        super.layout()
        var side = bounds
        if model.hasPicture {
            if bounds.width < Self.compactBelow {
                let height = (bounds.height * 0.42).rounded()
                stage.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
                rule.frame = CGRect(x: 0, y: height, width: bounds.width, height: 1)
                side = CGRect(x: 0, y: height + 1, width: bounds.width, height: bounds.height - height - 1)
            } else {
                let width = bounds.width - Self.listWidth - 1
                stage.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
                rule.frame = CGRect(x: width, y: 0, width: 1, height: bounds.height)
                side = CGRect(x: width + 1, y: 0, width: Self.listWidth, height: bounds.height)
            }
            original.fit(stage.contentSize)
        }
        let inner = side.insetBy(dx: 14, dy: 0)
        var top = side.minY + 4
        if !strip.isHidden {
            strip.frame = CGRect(x: inner.minX, y: side.minY + 10, width: inner.width, height: InsetStripView.height)
            top = strip.frame.maxY + 4
        }
        let middle = top + 22, segments = style.intrinsicContentSize
        all.frame = CGRect(x: inner.minX + 9, y: middle - 9, width: 18, height: 18)
        count.sizeToFit()
        count.setFrameOrigin(CGPoint(x: inner.minX + 35, y: (middle - count.frame.height / 2).rounded()))
        style.frame = CGRect(x: inner.maxX - 10 - segments.width, y: (middle - segments.height / 2).rounded(), width: segments.width, height: segments.height)
        let rest = CGRect(x: inner.minX, y: top + 44 + 4, width: inner.width, height: max(0, side.maxY - top - 48))
        list.frame = rest; plain.frame = rest
        list.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 14, right: 0)
        table.sizeLastColumnToFit()
        text.frame.size.width = plain.contentSize.width
        empty.sizeToFit()
        empty.setFrameOrigin(CGPoint(x: (side.midX - empty.frame.width / 2).rounded(), y: (side.midY - empty.frame.height / 2).rounded()))
        let button = again.intrinsicContentSize
        again.frame = CGRect(x: (side.midX - button.width / 2).rounded(), y: (side.midY - button.height / 2).rounded(), width: button.width, height: button.height)
    }
    @objc private func toggleAll() { model.setAll(model.isAllOn != true) }
    @objc private func restyle() { model.style = OcrPreferences.CopyStyle.allCases[style.selectedSegment] }
}
extension ReviewBody: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) { typed() }
    /// Tab 与逐行编辑时一样去下一个控件，不往文字里插制表符。
    func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(insertTab): table.onLeave(true)
        case #selector(insertBacktab): table.onLeave(false)
        default: return false
        }
        return true
    }
}
