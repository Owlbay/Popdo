import AppKit

/// 文字排版。输入框与导出用同一套排版对象、同一个字号（像素），结束输入时字不会跳动。
/// 每次新建、只在当前线程用，因此可以在后台合成时调用。
struct TextLayout {
    let storage: NSTextStorage, manager = NSLayoutManager(), container: NSTextContainer

    init(_ block: TextBlock, size: CGFloat, ink: Ink) {
        storage = NSTextStorage(string: block.string, attributes: Self.attributes(size: size, ink: ink))
        container = NSTextContainer(size: CGSize(width: max(1, block.wrap), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
    }
    static func attributes(size: CGFloat, ink: Ink) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: max(1, size), weight: .semibold), .foregroundColor: NSColor(cgColor: ink.cgColor) ?? .red]
    }
    /// 实际占用的大小；没有字时是一个光标的高度。
    var used: CGSize {
        manager.ensureLayout(for: container)
        let box = manager.usedRect(for: container).union(manager.extraLineFragmentUsedRect)
        return CGSize(width: ceil(box.maxX), height: ceil(box.maxY))
    }
    /// 上下文须是左上原点。
    func draw(at origin: CGPoint, in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: container), at: origin)
        NSGraphicsContext.restoreGraphicsState()
    }
}
