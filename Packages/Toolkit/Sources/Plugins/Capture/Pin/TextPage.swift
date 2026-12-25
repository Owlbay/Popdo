import AppKit
import Contracts
import Words

/// 文字贴图的一页：排好的段落。显示和存成图片共用同一份绘制，尺寸都按 100% 计。
@MainActor struct TextPage {
    struct Row: Equatable { var text: String, translation: String? = nil }
    private struct Block { let text: NSAttributedString, frame: CGRect }

    static let inset = CGSize(width: 20, height: 18)
    /// 文字最宽多少。
    private static let widest: CGFloat = 340
    private static let font = NSFont.systemFont(ofSize: 15), line: CGFloat = 24
    /// 行高固定。多出来的高度系统全放在字的上方，往上提一半才居中。
    private static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = line; style.maximumLineHeight = line
        return style
    }()
    private static let lift = (line - ceil(font.ascender - font.descender)) / 2
    /// 译文用的灰。系统的次要文字颜色在浅色下对比度只有 4 左右，不够看清。
    private static let muted = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.72, alpha: 1) : NSColor(white: 0.33, alpha: 1)
    }

    let size: CGSize
    private var blocks: [Block] = [], rules: [CGFloat] = []

    init(_ rows: [Row], width: CGFloat) {
        let isBilingual = rows.contains { $0.translation != nil }, column = max(width - 2 * Self.inset.width, 1)
        var y = Self.inset.height
        for (index, row) in rows.enumerated() {
            if index > 0, isBilingual { rules.append(y + 5); y += 11 }
            for (text, color, gap) in [(row.text, NSColor.labelColor, 0), (row.translation, Self.muted, 6)] as [(String?, NSColor, CGFloat)] {
                guard let text else { continue }
                let block = Self.block(text, color, at: CGPoint(x: Self.inset.width, y: y + gap), width: column)
                blocks.append(block)
                y = block.frame.maxY
            }
        }
        size = CGSize(width: width, height: y + Self.inset.height)
    }

    /// 内容需要多宽就给多宽，长文到上限后折行。
    static func naturalWidth(_ rows: [Row]) -> CGFloat { 2 * inset.width + max(needed(rows), 40) }
    /// 最长一行的宽度，不超过上限。只看每段开头一截：再长也必定到上限。
    private static func needed(_ rows: [Row]) -> CGFloat {
        var widest: CGFloat = 0
        for text in rows.lazy.flatMap({ [$0.text, $0.translation].compactMap(\.self) }) where widest < Self.widest {
            widest = max(widest, NSAttributedString(string: String(text.prefix(200)), attributes: [.font: font]).size().width.rounded(.up) + 1)
        }
        return min(widest, Self.widest)
    }
    private static func block(_ text: String, _ color: NSColor, at origin: CGPoint, width: CGFloat) -> Block {
        // 空行也要占一行的高度。
        let string = NSAttributedString(string: text.isEmpty ? " " : text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph, .baselineOffset: lift])
        let bounds = string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
        return Block(text: string, frame: CGRect(origin: origin, size: CGSize(width: width, height: bounds.height.rounded(.up))))
    }

    /// 在当前的、左上原点的 `NSGraphicsContext` 里画出 area 涉及的段落。
    func draw(in area: CGRect) {
        NSColor.separatorColor.setFill()
        for y in rules where area.minY <= y + 1 && y <= area.maxY { CGRect(x: Self.inset.width, y: y, width: size.width - 2 * Self.inset.width, height: 1).fill() }
        for block in blocks where block.frame.intersects(area) { block.text.draw(with: block.frame, options: .usesLineFragmentOrigin) }
    }

    /// 存成图片时用：整页、浅色、2 倍，与窗口的缩放和透明度无关。
    func image(owner: Owner) throws(ActionError) -> ImageRef {
        let scale: CGFloat = 2
        guard size.width * size.height * scale * scale < 200_000_000 else { throw .failed(.image, tr("文字太长，存不成一张图片，请改用复制")) }
        return try ImageRef(width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)), scale: scale, owner: owner) { context in
            context.scaleBy(x: scale, y: scale)
            paint(CGRect(origin: .zero, size: size), in: context)
        }
    }
    /// 开头一截的小图，与存成的图片一个样子。
    func thumbnail(within limit: CGSize) -> CGImage? {
        let scale = limit.width / size.width, height = min(size.height, limit.height / scale)
        guard let context = CGContext.thumbnail(CGSize(width: limit.width, height: height * scale)) else { return nil }
        context.concatenate(CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: CGFloat(context.height)))   // 改成左上原点
        paint(CGRect(x: 0, y: 0, width: size.width, height: height), in: context)
        return context.makeImage()
    }
    private func paint(_ area: CGRect, in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            NSColor.textBackgroundColor.setFill()
            area.insetBy(dx: -1, dy: -1).fill()
            draw(in: area)
        }
    }
}

extension CGContext {
    /// 尺寸按像素，至少一像素。
    static func thumbnail(_ size: CGSize) -> CGContext? {
        CGContext(data: nil, width: max(1, Int(size.width.rounded())), height: max(1, Int(size.height.rounded())), bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
