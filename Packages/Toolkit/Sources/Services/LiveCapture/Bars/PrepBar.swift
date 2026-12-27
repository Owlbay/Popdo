import AppKit
import Look
import Words

extension LivePlan {
    /// 只能框区域、没有别的可选时是长截图的式样：条短，靠范围的右下，牌子在左下，只写尺寸。
    var trails: Bool { modes == [.region] }
}

/// 准备条。按 `Framing` 重排；只有真的变了才重建，拖动范围时按钮与焦点都不动。
final class PrepBar: FloatingBar {
    /// 条上看得见的一切。
    private struct Shown: Equatable {
        var mode: LiveMode, countdown: LiveCountdown, isReady: Bool, refusal: String?
        /// nil 即没有这一路的按钮，空即关着。
        var system: String?, microphone: String?
    }
    private let framing: Framing, content: NSStackView
    private var shown: Shown?
    init(_ framing: Framing) {
        self.framing = framing
        content = Self.row()
        super.init(content)
        setAccessibilityElement(true); setAccessibilityRole(.toolbar); setAccessibilityLabel(tr("录制"))
        update()
    }

    func update() {
        let audio = framing.audio, offered = framing.plan.audio
        let new = Shown(mode: framing.mode, countdown: framing.countdown, isReady: framing.isReady, refusal: framing.refusal,
                        system: offered.contains(.system) ? audio.system ?? "" : nil, microphone: framing.devices != nil ? audio.microphone ?? "" : nil)
        guard new != shown else { return }
        shown = new
        let focused = (window?.firstResponder as? NSView).flatMap { $0.isDescendant(of: self) ? $0.identifier : nil }
        content.views.forEach { $0.removeFromSuperview() }
        views(new).forEach(content.addArrangedSubview)
        // 「开始」前面、两路声音之间比别处宽。
        let shownViews = content.arrangedSubviews
        content.setCustomSpacing(6, after: shownViews[shownViews.count - 2])
        if let system = shownViews.first(where: { $0.identifier?.rawValue == "system" }), new.microphone != nil { content.setCustomSpacing(6, after: system) }
        if let focused, let back = keyStops.first(where: { $0.identifier == focused }) { window?.makeFirstResponder(back) }
        superview?.needsLayout = true
    }
    /// 应用与麦克风的名称可以很长：整条超过 `width` 时从长的那个截起，「开始」不能被挤出屏幕。
    func fit(_ width: CGFloat) {
        let names = content.arrangedSubviews.compactMap { $0 as? PrepButton }.filter { $0.isNamed }.sorted { $0.wordsWidth < $1.wordsWidth }
        let bare = fittingSize.width - names.map { min($0.wordsWidth, $0.limit) }.reduce(0, +)
        var left = width - bare
        let fits = names.map(\.wordsWidth).reduce(0, +) <= left
        for (index, name) in names.enumerated() {
            // 短的用不完的让给长的。再挤也留一个省略号的地方。
            name.limit = fits ? .infinity : max(16, (left / CGFloat(names.count - index)).rounded(.down))
            left -= min(name.wordsWidth, name.limit)
        }
    }
    /// 分段｜取景方式｜声音｜倒计时｜使用者的按钮、取消、开始。空的一组连同竖线一起不出现。
    private func views(_ shown: Shown) -> [NSView] {
        let framing = framing, plan = framing.plan
        var groups: [[NSView]] = [[], [], [], [], []]
        for item in plan.items {
            switch item {
            case .segment(let label, let options, let selected): groups[0].append(PrepSegments(label: label, options, selected: selected) { framing.send(.leave($0)) })
            case .button(let id, let title, let symbol): groups[4].append(PrepButton(.plain, name: title, words: title, symbol: symbol, id: id) { _ in framing.send(.leave(id)) })
            }
        }
        if plan.modes.count > 1 {
            groups[1] = plan.modes.map { mode in
                let (name, symbol) = switch mode { case .display: (tr("全屏"), "display"); case .window: (tr(key: .init("window.one", defaultValue: "窗口", comment: "单独一扇窗")), "macwindow"); case .region: (tr("区域"), "rectangle.dashed") }
                return PrepButton(.icon(isPicked: mode == shown.mode), name: name, symbol: symbol, id: "mode.\(mode.rawValue)") { _ in framing.choose(mode) }
            }
        }
        if let range = shown.system {
            groups[2].append(range.isEmpty
                ? PrepButton(.icon(isPicked: false), name: tr("系统声音：关"), symbol: "speaker.slash", id: "system") { _ in framing.system = true }
                : PrepButton(.pop(isFilled: true), name: tr("系统声音：\(range)"), words: range, symbol: "speaker.wave.2", id: "system") { Self.open(Self.systemMenu(framing), from: $0) })
        }
        if let device = shown.microphone {
            groups[2].append(device.isEmpty
                ? PrepButton(.icon(isPicked: false), name: tr("麦克风：关"), symbol: "mic.slash", id: "microphone") { _ in framing.send(.defaultMicrophone) }
                : PrepButton(.pop(isFilled: true), name: tr("麦克风：\(device)"), words: device, symbol: "mic", id: "microphone") { Self.open(Self.microphoneMenu(framing), from: $0) })
        }
        if plan.countsDown {
            groups[3] = [PrepButton(.pop(isFilled: false), name: tr("倒计时：\(shown.countdown.title)"), words: shown.countdown.title, symbol: "timer", id: "countdown") { Self.open(Self.countdownMenu(framing), from: $0) }]
        }
        if let refusal = shown.refusal { groups[4].append(Caution(refusal)) }
        let hasTail = !groups[4].isEmpty
        let cancel = FloatingBarButton(tr("取消"), symbol: "xmark", key: "Esc") { framing.send(.cancel) }
        cancel.identifier = .init("cancel")
        let start = PrepButton(.start, name: plan.startTitle, words: plan.trails ? plan.startTitle + " ⏎" : plan.startTitle, id: "start") { _ in framing.send(.start) }
        start.isEnabled = shown.isReady
        var views: [NSView] = []
        for group in groups where !group.isEmpty { views += (views.isEmpty ? [] : [FloatingBarSeparator()]) + group }
        // 使用者没放按钮时，取消紧跟在倒计时后面，中间没有竖线。
        return views + (hasTail || plan.countsDown || views.isEmpty ? [] : [FloatingBarSeparator()]) + [cancel, start]
    }

    // MARK: 菜单

    private static func open(_ menu: NSMenu, from button: NSView) { menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.height + 6), in: button) }
    static func systemMenu(_ framing: Framing) -> NSMenu {
        menu([LiveMenuItem(framing.systemRange, isOn: true) {}, .separator(), LiveMenuItem(tr("不录系统声音")) { framing.system = false }])
    }
    static func microphoneMenu(_ framing: Framing) -> NSMenu {
        menu((framing.devices?() ?? []).map { device in LiveMenuItem(device.name, isOn: device.id == framing.microphone?.id) { framing.send(.microphone(device.id)) } }
            + [.separator(), LiveMenuItem(tr("不录麦克风")) { framing.send(.microphone(nil)) }])
    }
    static func countdownMenu(_ framing: Framing) -> NSMenu {
        menu(LiveCountdown.allCases.map { time in LiveMenuItem(time.title, isOn: time == framing.countdown) { framing.choose(time) } })
    }
    static func menu(_ items: [NSMenuItem]) -> NSMenu { let menu = NSMenu(); menu.items = items; return menu }
}

/// 条里的一句提醒。
private final class Caution: NSView {
    private let text: NSAttributedString
    init(_ words: String) {
        text = NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
        super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.staticText); setAccessibilityValue(words)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: ceil(text.size().width) + 42, height: 32) }
    override func draw(_ dirtyRect: NSRect) {
        PrepButton.mark("exclamationmark.triangle", .warning, in: CGRect(x: 8, y: 0, width: 17, height: bounds.height))
        text.draw(at: CGPoint(x: 34, y: ((bounds.height - text.size().height) / 2).rounded()))
    }
}

/// 尺寸、名称与提醒的小牌子。
final class LiveBadge: FloatingPlate {
    struct Words: Equatable {
        var main: String, detail = "", isCaution = false
        /// 点了能换屏幕。
        var isMenu = false
        var spoken: String { detail.isEmpty ? main : tr("\(main)，\(detail)") }
    }
    private let height: CGFloat, font: NSFont
    var run: ((LiveBadge) -> Void)?
    init(height: CGFloat = 26, points: CGFloat = 12) {
        self.height = height; font = .monospacedDigitSystemFont(ofSize: points, weight: .regular)
        super.init(radius: 7, elevation: .label)
        setAccessibilityElement(true)
    }
    var words = Words(main: "") {
        didSet {
            guard words != oldValue else { return }
            setAccessibilityRole(words.isMenu ? .popUpButton : .staticText)
            if words.isMenu { setAccessibilityLabel(tr("屏幕：\(words.main)")) } else { setAccessibilityValue(words.spoken) }
            needsDisplay = true; superview?.needsLayout = true
        }
    }
    private func text(_ words: String, _ color: NSColor) -> NSAttributedString { NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: color]) }
    /// 名称可以很长，只画前 240 点；提醒是自己写的，要写全。
    private var mainWidth: CGFloat { min(words.isCaution ? .infinity : 240, ceil(text(words.main, .labelColor).size().width)) }
    override var fittingSize: NSSize {
        let parts = [words.isCaution ? 14 : nil, mainWidth, words.isMenu ? 14 : nil, words.detail.isEmpty ? nil : ceil(text(words.detail, .labelColor).size().width)].compactMap(\.self)
        return NSSize(width: 20 + parts.reduce(0, +) + 8 * CGFloat(parts.count - 1), height: height)
    }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        updateLayer()
        var x: CGFloat = 10
        func write(_ string: NSAttributedString, _ width: CGFloat) {
            let tall = ceil(string.size().height)
            string.draw(with: CGRect(x: x, y: ((height - tall) / 2).rounded(), width: width, height: tall), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            x += width + 8
        }
        if words.isCaution { PrepButton.mark("exclamationmark.triangle", .warning, points: 11, in: CGRect(x: x, y: 0, width: 14, height: height)); x += 22 }
        write(text(words.main, .labelColor), mainWidth)
        if words.isMenu { PrepButton.mark("chevron.up.chevron.down", .labelColor, points: 9, in: CGRect(x: x, y: 0, width: 14, height: height)); x += 22 }
        if !words.detail.isEmpty { let detail = text(words.detail, .quiet); write(detail, ceil(detail.size().width)) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { words.isMenu ? super.hitTest(point) : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { run?(self) }
    override func accessibilityPerformPress() -> Bool { guard words.isMenu else { return false }; run?(self); return true }
}
