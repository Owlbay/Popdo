import AppKit
import Contracts
import Look
import TranslateCommon
import Words

/// 贴在选区下方的译文（画板 LangRegionTrans）：译文在上、原文在下，底部是语向、服务和下一步。
/// 还没有译文时，上面换成一句话和它的按钮（画板 LangStatesTrans）。
final class RegionCard: FloatingPlate {
    enum Act { case notice(PanelNotice.Button), copy, pin, open, review, settings, credit }
    /// 英文的语言名与按钮都长，照中文的宽度底部每样都要收短。
    static let width: CGFloat = isWide ? 640 : 470
    private static let isWide = Words.language == .en || Words.isLong
    /// 再高就在里面滚动，约五行。
    private static let tallest: CGFloat = 244
    private static let gap: CGFloat = 6, left: CGFloat = 18, right: CGFloat = 10, space: CGFloat = 14
    private let model: PanelModel, act: @MainActor (Act) -> Void
    let menus: PanelMenuOpener
    private let words = RegionText(), scroll = NSScrollView(), credit: CreditButton
    private var direction: PanelButton!, route: PanelButton!, review: PanelButton!, pin: CardButton!, open: CardButton!, copy: PanelButton!, stop: PanelButton!
    private var notice: NoticeView?, trouble: NoticeView?
    /// 语向与服务单独占一行，按钮在它们下面。
    private var isStacked = false

    init(_ model: PanelModel, act: @escaping @MainActor (Act) -> Void) {
        self.model = model; self.act = act; menus = PanelMenuOpener(model)
        credit = CreditButton { act(.credit) }
        super.init()
        menus.openServices = { act(.settings) }
        scroll.documentView = words
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        direction = PanelButton(.init(title: "", style: .popup), name: tr("翻译方向")) { [menus] in menus.direction(from: $0) }
        route = PanelButton(.init(title: "", style: .popup), name: tr("这次用的翻译服务")) { [menus] in menus.routes(from: $0) }
        review = PanelButton(.init(title: tr("校对")), height: 32) { _ in act(.review) }
        pin = CardButton(tr("钉住译文"), symbol: "pin") { act(.pin) }
        open = CardButton(tr("在窗口中打开"), symbol: "arrow.up.right.square") { act(.open) }
        copy = PanelButton(.init(title: tr("复制译文"), style: .primary), height: 32) { _ in act(.copy) }
        stop = PanelButton(.init(title: tr("停止"), symbol: "stop.fill"), height: 32) { _ in act(.notice(.cancel)) }
        for view in [scroll, credit, direction, route, review, pin, open, stop, copy] as [NSView] { addSubview(view) }
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(tr(key: .init("translate.card", defaultValue: "翻译", comment: "旁白念的：贴在选区下方、写着译文的这张卡")))
        update()
    }
    override var isFlipped: Bool { true }

    // MARK: 内容

    /// 照模型重画。
    func update() {
        let pairs = model.pairs, isDone = !pairs.isEmpty
        let isReceiving = if case .running(_, partial: _?) = model.phase { true } else { false }
        words.show(isDone ? pairs.map { ($0.translation ?? "", $0.text) } : model.shown.map { [($0, nil)] } ?? [], width: Self.width - Self.left - Self.right)
        scroll.isHidden = words.isEmpty
        credit.credit = model.credit
        show(Self.notice(of: model), scroll.isHidden ? .card : .row, in: &notice)
        show(model.trouble.map { PanelNotice(lead: .failure, text: $0, buttons: [], isAlarming: true) }, .row, in: &trouble)
        direction.face.title = PanelCopy.direction(model.from, detected: model.detected, to: model.to)
        review.isHidden = !model.needsReview
        pin.isHidden = !(isDone && model.canPin)
        copy.isHidden = !isDone
        stop.isHidden = !isReceiving
        // 放不下时先省掉服务的图标，再收短文字。英文的语言名收短了分不出简繁，改成两行。
        let bare = PanelButton.Face(title: model.route.title, style: .popup), full = PanelButton.Face(title: model.route.title, symbol: model.route.symbol, style: .popup)
        func fit() { route.face = full; if over > 0 { route.face = bare } }
        isStacked = false
        fit()
        if over > 0, Self.isWide { isStacked = true; fit() }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }
    /// 窗口里停着不动时由顶栏的「翻译」接着走，卡上没有顶栏，补一个。
    private static func notice(of model: PanelModel) -> PanelNotice? {
        model.phase == .idle ? PanelNotice(lead: .none, text: "", buttons: [.translate]) : model.notice
    }
    private func show(_ value: PanelNotice?, _ style: NoticeView.Style, in slot: inout NoticeView?) {
        if slot?.notice == value, slot?.style == style || value == nil { return }
        slot?.removeFromSuperview()
        slot = value.map { value in
            let view = NoticeView(value, style) { [unowned self] in press($0, $1) }
            addSubview(view, positioned: .below, relativeTo: direction)   // Tab 照子视图的次序走，它摆在底栏上面
            return view
        }
    }
    private func press(_ button: PanelNotice.Button, _ view: NSView) {
        switch button {
        case .changeService: menus.routes(from: view)
        case .pickSource: menus.languages(isSource: true, from: view)
        case .pickTarget: menus.languages(isSource: false, from: view)
        default: act(.notice(button))
        }
    }
    /// 强调色的那个按钮，回车也是它；没有时回车不起作用。
    var main: PanelButton? { copy.isHidden ? notice?.main : copy }
    /// 旁白念的：译文，或此刻的一句话。
    var spoken: String? {
        let translation = model.pairs.compactMap(\.translation).joined(separator: "\n")
        let said: [String] = [trouble?.notice.text ?? "", notice?.notice.text ?? "", translation]
        return said.first { !$0.isEmpty }
    }

    // MARK: 排版

    private var foot: [NSControl] { [review, pin, open, stop, copy].filter { !$0.isHidden } }
    /// 语向与服务那一行比卡宽多出多少。
    private var over: CGFloat {
        let widths = ([direction, route] + (isStacked ? [] : foot)).map(\.intrinsicContentSize.width)
        return widths.reduce(-Self.gap) { $0 + $1 + Self.gap } - (Self.width - 2 * Self.right)
    }
    private var rows: [NoticeView] { [notice, trouble].compactMap(\.self) }
    private var inner: CGFloat { Self.width - Self.left - Self.right }
    private var body: CGFloat { min(words.frame.height, Self.tallest) }
    override var intrinsicContentSize: NSSize {
        let text = scroll.isHidden ? 0 : 16 + body + (credit.isHidden ? 0 : Self.space + CreditButton.height)
        return NSSize(width: Self.width, height: rows.reduce(text) { $0 + 10 + $1.height(width: inner) } + Self.space + (isStacked ? 32 + Self.gap : 0) + 32 + 10)
    }
    override func layout() {
        super.layout()
        scroll.frame = CGRect(x: Self.left, y: 16, width: inner, height: body)
        var y = scroll.isHidden ? 0 : scroll.frame.maxY
        if !credit.isHidden {
            credit.frame = CGRect(x: Self.left, y: y + Self.space, width: min(credit.intrinsicContentSize.width, inner), height: CreditButton.height)
            y = credit.frame.maxY
        }
        for row in rows {
            row.frame = CGRect(x: Self.left, y: y + 10, width: inner, height: row.height(width: inner))
            y = row.frame.maxY
        }
        var line = bounds.height - 10 - 32
        func put(_ view: NSControl, x: CGFloat, _ width: CGFloat) {
            let height = view.intrinsicContentSize.height
            view.frame = CGRect(x: x, y: line + (32 - height) / 2, width: width, height: height)
        }
        var x = bounds.width - Self.right
        for view in foot.reversed() { let width = view.intrinsicContentSize.width; x -= width; put(view, x: x, width); x -= Self.gap }
        if isStacked { line -= 32 + Self.gap; x = bounds.width - Self.right }
        // 放不下时先收服务的名字，再收语向。
        let room = x - Self.right - Self.gap, wanted = (direction.intrinsicContentSize.width, route.intrinsicContentSize.width)
        let second = min(wanted.1, max(room - wanted.0, 100)), first = min(wanted.0, max(room - second, 60))
        put(direction, x: Self.right, first)
        put(route, x: Self.right + first + Self.gap, second)
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { menus.close() }   // 菜单开着时选区收了
    }
}
/// 卡底部的图标按钮比工具栏里的窄一点。
private final class CardButton: FloatingBarButton {
    override var intrinsicContentSize: NSSize { NSSize(width: 32, height: 32) }
}

/// 自己开的选区里，还没有译文卡时的一条：在 OCR、没有文字、框挪过了。
final class RegionBar: FloatingPlate {
    let notice: NoticeView
    init(_ notice: PanelNotice, press: @escaping @MainActor (PanelNotice.Button) -> Void) {
        self.notice = NoticeView(notice, .card) { button, _ in press(button) }
        super.init()
        addSubview(self.notice)
    }
    override var intrinsicContentSize: NSSize { NSSize(width: max(318, 14 + notice.fittingWidth + 8), height: FloatingBar.height) }
    override func layout() {
        super.layout()
        notice.frame = CGRect(x: 14, y: 8, width: bounds.width - 14 - 8, height: 28)
    }
}

/// 只看不改的几段，译文大、原文小。太长的行折下去。
private final class RegionText: NSView {
    private static let main = style(15, 22.5, after: 1, .labelColor), sub = style(12, 18, after: 9, .quiet), alone = style(15, 22.5, after: 9, .labelColor)
    private static func style(_ size: CGFloat, _ line: CGFloat, after gap: CGFloat, _ color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line; paragraph.maximumLineHeight = line; paragraph.paragraphSpacing = gap
        // 行高多出来的都加在字上面，抬一点才在正中。
        return [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: paragraph, .baselineOffset: (line - size * 1.2) / 2]
    }
    private var words = NSAttributedString()
    var isEmpty: Bool { words.length == 0 }
    override var isFlipped: Bool { true }
    func show(_ pairs: [(main: String, sub: String?)], width: CGFloat) {
        let text = NSMutableAttributedString()
        // 一段里自己带的换行不算新的一段，不留段距。
        func add(_ string: String, _ style: [NSAttributedString.Key: Any]) {
            text.append(NSAttributedString(string: (text.length == 0 ? "" : "\n") + string.replacing(#/\R/#, with: "\u{2028}"), attributes: style))
        }
        for pair in pairs {
            add(pair.main, pair.sub == nil ? Self.alone : Self.main)
            if let sub = pair.sub { add(sub, Self.sub) }
        }
        if text == words, frame.width == width { return }
        words = text
        frame = CGRect(x: 0, y: 0, width: width, height: ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height))
        needsDisplay = true
        setAccessibilityElement(true); setAccessibilityRole(.staticText); setAccessibilityLabel(tr("译文")); setAccessibilityValue(text.string)
    }
    override func draw(_ dirtyRect: NSRect) { words.draw(with: bounds, options: [.usesLineFragmentOrigin]) }
}
