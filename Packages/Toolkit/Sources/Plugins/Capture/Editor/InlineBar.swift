import AppKit
import Look
import SwiftUI
import Words

/// 贴图旁的工具条。从贴图往外依次是工具、样式、结果提示，各占自己那一块，其余地方是透明的。
final class InlineBar: NSView {
    /// 裁剪会改变大小，下面的贴图会露出来，所以不提供。
    static let offered = Tool.bar.filter { $0 != .crop && !Tool.extra.contains($0) }

    private let canvas: Canvas
    private let main: FloatingPlate, style = StylePlate(), styleBar: NSHostingView<StyleBar>
    private var buttons: [Tool: FloatingBarButton] = [:]
    private let undo: FloatingBarButton, redo: FloatingBarButton
    private var notice: (value: Canvas.Notice, bar: NoticeBar)?
    weak var editor: InlineEditor?

    init(_ canvas: Canvas) {
        self.canvas = canvas
        var act: (_ body: (InlineEditor) -> Void) -> Void = { _ in }
        undo = FloatingBarButton(tr("撤销"), symbol: "arrow.uturn.backward", key: "⌘Z") { act { $0.undo() } }
        redo = FloatingBarButton(tr("重做"), symbol: "arrow.uturn.forward", key: "⇧⌘Z") { act { $0.redo() } }
        let done = FloatingBarButton(tr("完成"), key: "Esc") { act { $0.done() } }
        let tools = Self.offered.map { ($0, $0.button(for: canvas)) }
        buttons = Dictionary(uniqueKeysWithValues: tools)
        let row = FloatingBar.row(tools.map(\.1) + [FloatingBarSeparator(), undo, redo, FloatingBarSeparator(), done])
        row.setCustomSpacing(6, after: row.views[row.views.count - 2])
        main = MainPlate(row)
        styleBar = NSHostingView(rootView: StyleBar(canvas: canvas))
        super.init(frame: .zero)
        act = { [weak self] body in if let editor = self?.editor { body(editor) } }
        autoresizesSubviews = false   // 各块由 `arrange` 摆
        styleBar.safeAreaRegions = []
        style.addSubview(styleBar)
        [main, style].forEach(addSubview)
        main.setAccessibilityElement(true); main.setAccessibilityRole(.toolbar); main.setAccessibilityLabel(tr("标注工具栏"))
        style.setAccessibilityElement(true); style.setAccessibilityRole(.group); style.setAccessibilityLabel(tr("样式"))
        follow(self) { $0.refresh() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// 可用键盘停留的控件，按看到的次序。
    var stops: [NSControl] { [main, style].flatMap(\.rowStops) }

    private func refresh() {
        for (tool, button) in buttons where button.isOn != (canvas.tool == tool) { button.isOn = canvas.tool == tool }
        undo.isEnabled = canvas.canUndo
        redo.isEnabled = canvas.canRedo
        style.isHidden = canvas.styledTool == .select
        _ = (canvas.style.isBrush, canvas.tiers.count)   // 换了内容，条的宽度跟着变
        styleBar.layoutSubtreeIfNeeded()
        editor?.takeBackKeys()
        if notice?.value != canvas.notice {
            notice?.bar.removeFromSuperview()
            notice = canvas.notice.map { ($0, NoticeBar($0)) }
            if let bar = notice?.bar {
                bar.isShadowless = true
                bar.room = 480
                addSubview(bar)
            }
        }
        editor?.placeBar()
    }
    /// 摆好各块，返回这扇窗该在屏幕上的范围。
    func arrange(beside image: CGRect, in area: CGRect) -> CGRect {
        if !style.isHidden { tighten(to: area.width) }
        let plates = [main, style.isHidden ? nil : style, notice?.bar].compactMap(\.self)
        let sizes = plates.map { $0 === style ? CGSize(width: styleBar.fittingSize.width, height: StyleBar.height) : $0.fittingSize }
        // 样式行时有时无，摆放一律按有它来算，工具那一行才不会跟着跳。
        let rows = InlineLayout.rows(sizes, reserving: main.fittingSize.height + InlineLayout.gap + StyleBar.height, beside: image, in: area)
        let box = rows.dropFirst().reduce(rows[0]) { $0.union($1) }
        for (plate, row) in zip(plates, rows) { plate.frame = row.offsetBy(dx: -box.minX, dy: -box.minY) }
        styleBar.frame = style.bounds
        return box
    }

    /// 样式条放不下时与编辑窗口同一办法：先收紧间距，再缩文字。另量一条，不拿正用着的来回试。
    private func tighten(to room: CGFloat) {
        let now = styleBar.rootView
        guard now.isCompact || styleBar.fittingSize.width > room else { return }
        for (isCompact, isTight) in [(false, false), (true, false), (true, true)] {
            let next = StyleBar(canvas: canvas, isCompact: isCompact, isTight: isTight)
            guard isTight || NSHostingView(rootView: next).fittingSize.width <= room else { continue }
            if (now.isCompact, now.isTight) != (isCompact, isTight) { styleBar.rootView = next; styleBar.layoutSubtreeIfNeeded() }
            return
        }
    }

    /// 窗口与各块一样大，阴影交给系统。
    private final class MainPlate: FloatingBar {
        override func updateLayer() { super.updateLayer(); layer?.shadowOpacity = 0 }
    }
    private final class StylePlate: FloatingPlate {
        override func updateLayer() { super.updateLayer(); layer?.shadowOpacity = 0 }
    }
}

enum InlineLayout {
    /// 各行之间。
    static let gap: CGFloat = 6
    /// 与贴图自己的工具条同一规则：贴图下方左对齐，隔 8 点；下面放不下改到上方，再放不下就收进屏内。
    /// - Parameters:
    ///   - sizes: 从贴图往外的各行。
    ///   - height: 至少按这么高来找地方。
    static func rows(_ sizes: [CGSize], reserving height: CGFloat, beside image: CGRect, in area: CGRect) -> [CGRect] {
        let total = max(height, sizes.reduce(-gap) { $0 + $1.height + gap })
        let below = image.minY - 8 - total, above = image.maxY + 8, isAbove = below < area.minY && above + total <= area.maxY
        // 贴着贴图的那条边。
        let near = isAbove ? above : min(max(below, area.minY), area.maxY - total) + total
        var offset: CGFloat = 0
        return sizes.map { size in
            defer { offset += size.height + gap }
            return CGRect(x: max(area.minX, min(image.minX, area.maxX - size.width)).rounded(), y: (isAbove ? near + offset : near - offset - size.height).rounded(), width: size.width, height: size.height)
        }
    }
}
