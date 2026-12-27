import AppKit
import AppWords
import struct Contracts.SearchNames
@_spi(Appearance) import Look
import SwiftUI

/// 「通用」页最上面的一张卡片：外观、主题，点一下就生效；语言，重新打开才生效。
struct AppearanceRows: View {
    private enum Mark { case appearance, theme, language }
    /// 连英文一起写：看不懂中文的人也认得出。
    private static let languageWords = name("语言 Language")
    let center: AppearanceCenter
    /// 没有给，或只有一种语言时不显示。
    var language: LanguageCenter?

    var body: some View {
        CardGroup {
            SettingsRow(.item, tr("外观")) {
                // 窄窗里译文长时，三段等宽放不下，改成按内容分宽。优先级与行名相同，量的才是这一行真正剩下的宽。
                ViewThatFits(in: .horizontal) {
                    ForEach([NSSegmentedControl.Distribution.fillEqually, .fit], id: \.self) {
                        ModePicker(selection: center.mode, distribution: $0, choose: center.choose).fixedSize()
                    }
                }.layoutPriority(1)
            }.searchMark(Mark.appearance)
            if center.themes.count > 1 {
                SettingsRow(.item, tr("主题"), minHeight: 76) {
                    ThemePicker(themes: center.themes, selection: center.theme.id, choose: center.choose).fixedSize().padding(-ThemePicker.Swatches.rim)
                }.searchMark(Mark.theme)
            }
            if let language, language.canChoose {
                SettingsRow(.item, Self.languageWords.text) {
                    ChoiceMenu(Self.languageWords.text, [ChoiceItem(nil, tr("跟随系统"))] + language.languages.map { ChoiceItem($0, $0.ownName) }, selection: .some(language.selection), choose: language.choose)
                        .controlSize(.large).fixedSize().accessibilityLabel(Self.languageWords.text)   // 控件自己写的名字旁白念不到（实测）
                }.searchMark(Mark.language)
                if language.needsReopen { SettingsRow(.item, tr("重新打开后生效")) { Button(tr("重新打开"), action: language.reopen).controlSize(.large) } }
            }
        }
    }
    static func searchItems(_ center: AppearanceCenter, language: LanguageCenter? = nil) -> [SidebarEntry.Component] {
        let look = name("外观"), modes = synonyms("深色、浅色"), theme = name("主题")
        return [SidebarEntry.Component(title: look.text, aliases: modes.words, searchNames: SearchNames(look, modes), mark: Mark.appearance)]
            + (center.themes.count > 1 ? [SidebarEntry.Component(title: theme.text, searchNames: SearchNames(theme), mark: Mark.theme)] : [])
            + (language?.canChoose == true ? [SidebarEntry.Component(title: languageWords.text, searchNames: SearchNames(languageWords), mark: Mark.language)] : [])
    }
}

/// 用 AppKit 的：SwiftUI 的分段给不出每段的位置；系统自带的在没开「键盘导航」时停不了 Tab，也不理左右键（实测）。
private struct ModePicker: NSViewRepresentable {
    let selection: AppearanceMode, distribution: NSSegmentedControl.Distribution, choose: (AppearanceMode, AppearanceOrigin) -> Void
    func makeNSView(context: Context) -> Segments { Segments() }
    func updateNSView(_ view: Segments, context: Context) {
        view.choose = choose
        view.segmentDistribution = distribution
        view.selectedSegment = AppearanceMode.allCases.firstIndex(of: selection)!
    }

    final class Segments: NSSegmentedControl {
        var choose: (AppearanceMode, AppearanceOrigin) -> Void = { _, _ in }
        private let ring = FocusRing()
        init() {
            super.init(frame: .zero)
            segmentCount = AppearanceMode.allCases.count
            for (index, mode) in AppearanceMode.allCases.enumerated() { setLabel(mode.title, forSegment: index) }
            controlSize = .large
            target = self; action = #selector(pick)
            setAccessibilityLabel(tr("外观")); cell?.setAccessibilityLabel(tr("外观"))   // 旁白读的是 cell
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        @objc private func pick() {
            let width = bounds.width / CGFloat(segmentCount)
            choose(AppearanceMode.allCases[selectedSegment], AppearanceOrigin(view: self, point: CGPoint(x: width * (CGFloat(selectedSegment) + 0.5), y: bounds.midY)))
        }
        override func keyDown(with event: NSEvent) {
            guard let step = event.sideStep else { return super.keyDown(with: event) }
            guard (0..<segmentCount).contains(selectedSegment + step) else { return }
            selectedSegment += step
            pick()
        }
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
        override func becomeFirstResponder() -> Bool { ring.move(to: self); return super.becomeFirstResponder() }
        override func resignFirstResponder() -> Bool { ring.move(to: nil); return super.resignFirstResponder() }
    }
}

/// 每套主题一张小样，整组停一次 Tab。
private struct ThemePicker: NSViewRepresentable {
    let themes: [Theme], selection: Theme.ID, choose: (Theme, AppearanceOrigin) -> Void
    func makeNSView(context: Context) -> Swatches { Swatches(themes) }
    func updateNSView(_ view: Swatches, context: Context) {
        view.choose = choose
        view.show(themes.firstIndex { $0.id == selection } ?? 0, isDark: context.environment.colorScheme == .dark)
    }

    final class Swatches: NSControl {
        /// 四周留给选中框的一圈。
        static let rim: CGFloat = 2
        private static let swatch = CGSize(width: 60, height: 36), gap: CGFloat = 10, nameHeight: CGFloat = 14, nameGap: CGFloat = 4

        var choose: (Theme, AppearanceOrigin) -> Void = { _, _ in }
        private let themes: [Theme], ring = FocusRing()
        private var selection = 0, isDark = false, pressed: Int?
        private lazy var radios = themes.indices.map { Radio(self, $0) }
        init(_ themes: [Theme]) {
            self.themes = themes
            super.init(frame: .zero)
            setAccessibilityElement(true); setAccessibilityRole(.radioGroup); setAccessibilityLabel(tr("主题"))
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        func show(_ selection: Int, isDark: Bool) {
            self.selection = selection; self.isDark = isDark
            needsDisplay = true
        }
        fileprivate func pick(_ index: Int) {
            selection = index
            needsDisplay = true
            let area = area(of: index)
            choose(themes[index], AppearanceOrigin(view: self, point: CGPoint(x: area.midX, y: area.midY)))
            NSAccessibility.post(element: self, notification: .valueChanged)
        }

        // MARK: 摆放与绘制

        override var isFlipped: Bool { true }
        override var intrinsicContentSize: NSSize {
            NSSize(width: CGFloat(themes.count) * (Self.swatch.width + Self.gap) - Self.gap + Self.rim * 2, height: Self.swatch.height + Self.nameGap + Self.nameHeight + Self.rim * 2)
        }
        private func area(of index: Int) -> CGRect {
            CGRect(origin: CGPoint(x: Self.rim + CGFloat(index) * (Self.swatch.width + Self.gap), y: Self.rim), size: Self.swatch)
        }
        /// 连名称在内，点哪里都算。
        fileprivate func column(_ index: Int) -> CGRect {
            var column = area(of: index); column.size.height += Self.nameGap + Self.nameHeight
            return column
        }
        override func draw(_ dirtyRect: NSRect) {
            for (index, theme) in themes.enumerated() {
                let area = area(of: index), palette = isDark ? theme.dark : theme.light
                func fill(_ color: RGB, _ rect: CGRect, radius: CGFloat = 0) {
                    color.nsColor.setFill()
                    NSBezierPath(roundedRect: rect.offsetBy(dx: area.minX, dy: area.minY), xRadius: radius, yRadius: radius).fill()
                }
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: area, xRadius: 6, yRadius: 6).addClip()
                fill(palette.page, CGRect(origin: .zero, size: Self.swatch))
                fill(palette.sidebar, CGRect(x: 0, y: 0, width: 18, height: 36))
                fill(palette.card, CGRect(x: 23, y: 6, width: 32, height: 24), radius: 3)
                fill(palette.control, CGRect(x: 36, y: 19, width: 15, height: 7), radius: 2)
                NSGraphicsContext.restoreGraphicsState()
                func outline(_ color: NSColor, inset: CGFloat, width: CGFloat) {
                    let path = NSBezierPath(roundedRect: area.insetBy(dx: inset, dy: inset), xRadius: 6 - inset, yRadius: 6 - inset)
                    path.lineWidth = width
                    color.setStroke(); path.stroke()
                }
                outline(.separatorColor, inset: 0.5, width: 1)
                if index == selection { outline(.controlAccentColor, inset: -1, width: 2) }
                let name = NSAttributedString(string: theme.name, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: index == selection ? NSColor.labelColor : .quiet])
                let size = name.size()
                name.draw(at: CGPoint(x: area.midX - size.width / 2, y: area.maxY + Self.nameGap + (Self.nameHeight - size.height) / 2))
            }
        }

        // MARK: 鼠标与键盘

        private func index(at event: NSEvent) -> Int? {
            let point = convert(event.locationInWindow, from: nil)
            return themes.indices.first { column($0).contains(point) }
        }
        override func mouseDown(with event: NSEvent) { pressed = index(at: event) }
        override func mouseUp(with event: NSEvent) {
            if let pressed, index(at: event) == pressed { pick(pressed) }
            pressed = nil
        }
        override func keyDown(with event: NSEvent) {
            guard let step = event.sideStep else { return super.keyDown(with: event) }
            if themes.indices.contains(selection + step) { pick(selection + step) }
        }
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
        override func becomeFirstResponder() -> Bool { ring.move(to: self); return super.becomeFirstResponder() }
        override func resignFirstResponder() -> Bool { ring.move(to: nil); return super.resignFirstResponder() }
        override var focusRingMaskBounds: NSRect { bounds }
        override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill() }

        // MARK: 旁白

        override func accessibilityValue() -> Any? { themes[selection].name }
        override func accessibilityChildren() -> [Any]? { radios }
        /// 不重写，窗口在小样上什么也查不到（实测）。
        override func accessibilityHitTest(_ point: NSPoint) -> Any? { radios.first { $0.accessibilityFrame().contains(point) } ?? self }

        private final class Radio: NSAccessibilityElement {
            private unowned let home: Swatches
            private let index: Int
            init(_ home: Swatches, _ index: Int) {
                self.home = home; self.index = index
                super.init()
                setAccessibilityRole(.radioButton); setAccessibilityLabel(home.themes[index].name); setAccessibilityParent(home)
                setAccessibilityEnabled(true)                                                         // 默认是不可用，旁白会念成变暗
            }
            override func accessibilityValue() -> Any? { index == home.selection ? 1 : 0 }
            override func accessibilityFrame() -> NSRect { NSAccessibility.screenRect(fromView: home, rect: home.column(index)) }
            override func accessibilityPerformPress() -> Bool { home.pick(index); return true }
        }
    }
}

extension NSEvent {
    /// 左右键各走一格；按着修饰键的不算。
    fileprivate var sideStep: Int? {
        guard modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return nil }
        return switch specialKey { case .leftArrow: -1; case .rightArrow: 1; default: nil }
    }
}
