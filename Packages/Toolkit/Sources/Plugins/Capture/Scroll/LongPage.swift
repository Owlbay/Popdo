import AppKit
import Contracts
import Words

/// 完成窗的正文：滚到哪里才在后台读哪几块，读到之前先垫着缩略图。整张从不进内存。
final class LongPage: NSView {
    private let picture: LongPicture, owner: Owner
    /// 一块几行。只留看得见的与上下各一块。
    private let step: Int
    private var tiles: [Int: CGImage] = [:], broken: Set<Int> = [], loading: Task<Void, Never>?, isClosed = false
    var thumbnail: CGImage? { didSet { needsDisplay = true } }
    /// 看得见的行变了。
    var onScroll: (Range<CGFloat>) -> Void = { _ in }

    init(_ picture: LongPicture, owner: Owner) {
        self.picture = picture; self.owner = owner
        step = max(256, ScrollLimits.chunkRows(width: picture.width) / 2)
        super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel(tr("长截图"))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// 图按实际大小居中，比窗口宽就缩到一样宽。
    private(set) var image = CGRect.zero
    private var scale: CGFloat { image.width / CGFloat(picture.width) }
    func fit(_ width: CGFloat) {
        let wide = min(width, CGFloat(picture.width) / picture.format.scale), tall = (CGFloat(picture.height) * wide / CGFloat(picture.width)).rounded()
        image = CGRect(x: ((width - wide) / 2).rounded(), y: 0, width: wide, height: tall)
        let size = picture.format.horizontal ? CGSize(width: tall, height: width) : CGSize(width: width, height: tall)
        if frame.size != size { setFrameSize(size) }
        needsDisplay = true
        scrolled()
    }
    private var visible: Range<CGFloat> {
        let seen = visibleRect, end = CGFloat(picture.height)
        guard scale > 0, !seen.isEmpty else { return 0..<0 }
        let top = max(0, min((picture.format.horizontal ? seen.minX : seen.minY) / scale, end))
        return top..<max(top, min((picture.format.horizontal ? seen.maxX : seen.maxY) / scale, end))
    }
    func scrolled() { onScroll(visible); load() }
    /// 让 `row` 到可见范围的顶端。
    func scroll(toRow row: CGFloat) { scroll(CGPoint(x: 0, y: row * scale)) }

    /// 系统的滚动视图自己不接按键，只用键盘时全靠这里看完整张。
    override func keyDown(with event: NSEvent) {
        let view = visibleRect, page = max(40, view.height - 40)   // 翻页留一点重叠，好接着看
        let top: CGFloat
        if picture.format.horizontal, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) {
            let amount = max(40, view.width - 40)
            switch event.keyCode {
            case 123: top = view.minX - 40
            case 124: top = view.minX + 40
            case 49: top = view.minX + (event.modifierFlags.contains(.shift) ? -amount : amount)
            case 115: top = 0
            case 119: top = bounds.width
            default: return super.keyDown(with: event)
            }
            return scroll(CGPoint(x: max(0, min(top, bounds.width - view.width)), y: 0))
        }
        switch event.keyCode {
        case _ where !event.modifierFlags.isDisjoint(with: [.command, .option, .control]): return super.keyDown(with: event)
        case 49: top = view.minY + (event.modifierFlags.contains(.shift) ? -page : page)
        case 126: top = view.minY - 40
        case 125: top = view.minY + 40
        case 116: top = view.minY - page
        case 121: top = view.minY + page
        case 115: top = 0
        case 119: top = bounds.height
        default: return super.keyDown(with: event)
        }
        scroll(CGPoint(x: 0, y: max(0, min(top, bounds.height - view.height))))
    }

    private var wanted: [Int] {
        let rows = visible
        guard !rows.isEmpty else { return [] }
        let seen = Int(rows.lowerBound) / step...(Int(rows.upperBound.rounded(.up)) - 1) / step, last = (picture.height - 1) / step
        return Array(seen) + [seen.lowerBound - 1, seen.upperBound + 1].filter { (0...last).contains($0) }
    }
    private func rows(_ tile: Int) -> Range<Int> { tile * step..<min((tile + 1) * step, picture.height) }
    /// 看得见的都读好了。
    var isLoaded: Bool { loading == nil && wanted.allSatisfy { tiles[$0] != nil } }
    private func load() {
        let wanted = wanted
        tiles = tiles.filter { wanted.contains($0.key) }
        guard loading == nil, !isClosed else { return }
        loading = Task { [picture, owner] in
            // 每读完一块重新看一次要哪些：用户可能已经滚到别处了。
            while !isClosed, let next = self.wanted.first(where: { tiles[$0] == nil && !broken.contains($0) }) {
                let rows = rows(next)
                do throws(ActionError) {
                    try await owner.run(tr("读取长截图"), work: { try picture.thumbnail(rows, width: picture.width) }) { image in
                        if self.wanted.contains(next) { tiles[next] = image }
                        setNeedsDisplay(oriented(rect(rows)))
                    }
                } catch { broken.insert(next) }
            }
            loading = nil
        }
    }
    /// 不再读，等正在读的那一块结束。
    func close() async { isClosed = true; await loading?.value; tiles = [:] }

    private func rect(_ rows: Range<Int>) -> CGRect {
        let top = (CGFloat(rows.lowerBound) * scale).rounded(), bottom = (CGFloat(rows.upperBound) * scale).rounded()
        return CGRect(x: image.minX, y: top, width: image.width, height: bottom - top)
    }
    private func oriented(_ rect: CGRect) -> CGRect {
        picture.format.horizontal ? CGRect(x: rect.minY, y: rect.minX, width: rect.height, height: rect.width) : rect
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if picture.format.horizontal { context.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)) }
        NSColor.white.setFill(); image.fill()
        if let thumbnail, !isLoaded { context.interpolationQuality = .low; context.drawTopLeft(thumbnail, in: image) }
        context.interpolationQuality = .high
        for (tile, part) in tiles where rect(rows(tile)).intersects(oriented(dirtyRect)) { context.drawTopLeft(part, in: rect(rows(tile))) }
    }
}
