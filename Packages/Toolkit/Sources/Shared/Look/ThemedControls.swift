import AppKit
import SwiftUI

// 系统的输入框、查找框、没有焦点的选中底不认主题，深色的暖色、冷色下尤其不搭。默认主题照旧用系统的，其余主题用色板。
// 输入框仍是系统的那一个，只盖掉它的底：点按、光标、焦点环、输入法都不变，换主题时正在输入的也不会断。

extension LookState {
    /// 是不是默认主题。
    var isPlain: Bool { theme.id == Theme.all[0].id }
}

extension ShapeStyle where Self == Color {
    /// 侧栏里没有焦点的选中行，上面只放正文色的字。
    public static var idleSelection: Color { LookStore.shared.observed.isPlain ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : .controlStrong }
}

extension View {
    /// 输入框，代替 `.textFieldStyle(.roundedBorder)`，配 `.controlSize(.large)`。
    public func themedField() -> some View { textFieldStyle(.roundedBorder).modifier(ThemedField()) }
    /// 查找框，用在装着 `NSSearchField` 的那一层。
    public func themedSearchField() -> some View { modifier(ThemedSearchField()) }
}
private struct ThemedField: ViewModifier {
    func body(content: Content) -> some View { content.background { FieldSkin(isPlain: LookStore.shared.observed.isPlain).accessibilityHidden(true) } }
}
private struct ThemedSearchField: ViewModifier {
    @FocusState private var isFocused: Bool
    @Environment(\.appearsActive) private var isActive
    func body(content: Content) -> some View {
        content.focused($isFocused).modifier(ThemedField()).background {
            // 与系统的一样大：细边在框外 1 点。格子画不到框外，所以画在这里。
            if !LookStore.shared.observed.isPlain { Capsule().fill(.control).background { Capsule().fill(Color(nsColor: .fieldEdge)).padding(-1) }.allowsHitTesting(false).accessibilityHidden(true) }
        }.overlay {
            // 自己画底的查找框，系统的焦点环靠不住：照它的粗细与颜色补一个。
            if isFocused, isActive, !LookStore.shared.observed.isPlain {
                Capsule().strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).padding(-3).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

/// 垫在输入框后面，找到叠在自己上面的那一个，给它换底。
private struct FieldSkin: NSViewRepresentable {
    let isPlain: Bool
    func makeNSView(context: Context) -> FieldSkinView { FieldSkinView() }
    func updateNSView(_ view: FieldSkinView, context: Context) { view.isPlain = isPlain; view.dress() }
}
private final class FieldSkinView: NSView {
    var isPlain = true
    override func layout() { super.layout(); dress() }   // 刚建好时输入框还没有摆上来
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func dress() {
        guard let field else { return }
        if let search = field as? NSSearchField { return search.setBare(!isPlain) }
        let plate = field.subviews.first { $0 is FieldPlate }
        if isPlain { plate?.removeFromSuperview() } else if plate == nil { FieldPlate.add(to: field) }
    }
    private var field: NSTextField? {
        func inside(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField { return field.convert(field.bounds, to: self).intersects(bounds) ? field : nil }
            return view.subviews.lazy.compactMap(inside).first
        }
        return sequence(first: self as NSView, next: \.superview).lazy.compactMap(inside).first
    }
}

/// 盖住系统的底与细边、垫在字下面的一层，形状与系统的相同：细边在框外 1 点。焦点环是整扇窗口最上面单独的一层，盖不到。
private final class FieldPlate: NSView {
    static func add(to field: NSTextField) {
        field.layoutSubtreeIfNeeded()   // 里面的子视图排版时才建
        // 系统的底是铺满的一个子视图；早先的系统画在输入框自己身上，那时放到最底下。字单独在一个小些的子视图里，没有的话会被盖住，就不加。
        let base = field.subviews.last { $0.frame.contains(field.bounds) }
        guard field.subviews.contains(where: { !$0.frame.contains(field.bounds) }) else { return }
        let plate = FieldPlate(frame: field.bounds.insetBy(dx: -1, dy: -1))
        plate.autoresizingMask = [.width, .height]; plate.wantsLayer = true
        plate.layer?.cornerRadius = 8; plate.layer?.cornerCurve = .continuous; plate.layer?.borderWidth = 1
        field.addSubview(plate, positioned: base == nil ? .below : .above, relativeTo: base)
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.control.cgColor; layer?.borderColor = NSColor.fieldEdge.cgColor }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension NSSearchField {
    /// 查找框的图标与底在同一个子视图里，盖不住，所以换掉画它的格子。正在输入的接着输入。
    fileprivate func setBare(_ isBare: Bool) {
        guard let old = cell as? NSSearchFieldCell, isBare != (old is BareSearchCell) else { return }
        let new = isBare ? BareSearchCell(textCell: stringValue) : NSSearchFieldCell(textCell: stringValue), selection = currentEditor()?.selectedRange
        new.isEditable = old.isEditable; new.isSelectable = old.isSelectable; new.isEnabled = old.isEnabled; new.isScrollable = old.isScrollable; new.usesSingleLineMode = old.usesSingleLineMode
        new.isBezeled = old.isBezeled; new.bezelStyle = old.bezelStyle; new.controlSize = old.controlSize; new.font = old.font; new.lineBreakMode = old.lineBreakMode
        new.placeholderAttributedString = old.placeholderAttributedString; new.setAccessibilityLabel(old.accessibilityLabel())
        if selection != nil { window?.makeFirstResponder(nil) }
        cell = new; focusRingType = isBare ? .none : .default; needsDisplay = true
        if let selection { window?.makeFirstResponder(self); currentEditor()?.selectedRange = selection }
    }
}
/// 不画底和边，图标、字、清除按钮照系统的。
private final class BareSearchCell: NSSearchFieldCell {
    override func draw(withFrame frame: NSRect, in view: NSView) { drawInterior(withFrame: frame, in: view) }
}
extension NSColor {
    fileprivate static var fieldEdge: NSColor { LookState.current.increasesContrast ? .strongOutline : .controlStrong }
}
