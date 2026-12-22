import AppKit
import Contracts

/// 文字贴图的一页：排好的段落。显示和存成图片共用同一份绘制，尺寸都按 100% 计。
@MainActor struct TextPage {
    struct Row: Equatable { var text: String, translation: String? = nil }
    private struct Block { let text: NSAttributedString, frame: CGRect }

    static let inset: CGFloat = 12, gutter: CGFloat = 16
    /// 一栏最宽多少；并排时一栏最窄多少。
    private static let widest: CGFloat = 340, narrowest: CGFloat = 140
    private static let font = NSFont.systemFont(ofSize: 13)
    /// 双语时原文用的灰。系统的次要文字颜色在浅色下对比度只有 4 左右，不够看清。
    private static let muted = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.72, alpha: 1) : NSColor(white: 0.33, alpha: 1)
    }

    let size: CGSize
    /// 原文与译文左右并排；太窄时改为上下排列。
    let isSideBySide: Bool
    private var blocks: [Block] = [], rules: [CGFloat] = []

    init(_ rows: [Row], width: CGFloat) {
        let isBilingual = rows.contains { $0.translation != nil }, content = max(width - 2 * Self.inset, 1), half = (content - Self.gutter) / 2
        isSideBySide = isBilingual && half >= min(Self.narrowest, Self.needed(rows))
        let column = isSideBySide ? half : content, right = Self.inset + half + Self.gutter
        var y = Self.inset
        for (index, row) in rows.enumerated() {
            if index > 0, isBilingual { rules.append(y + 5); y += 11 }
            let first = Self.block(row.text, isBilingual ? Self.muted : .labelColor, at: CGPoint(x: Self.inset, y: y), width: column)
            blocks.append(first)
            var bottom = first.frame.maxY
            if let translation = row.translation {
                let second = Self.block(translation, .labelColor, at: isSideBySide ? CGPoint(x: right, y: y) : CGPoint(x: Self.inset, y: bottom + 2), width: column)
                blocks.append(second)
                bottom = max(bottom, second.frame.maxY)
            }
            y = bottom
        }
        size = CGSize(width: width, height: y + Self.inset)
    }

    /// 内容需要多宽就给多宽，长文到上限后折行。
    static func naturalWidth(_ rows: [Row]) -> CGFloat {
        let column = max(needed(rows), 40)
        return 2 * inset + (rows.contains { $0.translation != nil } ? 2 * column + gutter : column)
    }
    /// 一栏里最长一行的宽度，不超过上限。只看每段开头一截：再长也必定到上限。
    private static func needed(_ rows: [Row]) -> CGFloat {
        var widest: CGFloat = 0
        for text in rows.lazy.flatMap({ [$0.text, $0.translation].compactMap(\.self) }) where widest < Self.widest {
            widest = max(widest, NSAttributedString(string: String(text.prefix(200)), attributes: [.font: font]).size().width.rounded(.up) + 1)
        }
        return min(widest, Self.widest)
    }
    private static func block(_ text: String, _ color: NSColor, at origin: CGPoint, width: CGFloat) -> Block {
        // 空行也要占一行的高度。
        let string = NSAttributedString(string: text.isEmpty ? " " : text, attributes: [.font: font, .foregroundColor: color])
        let bounds = string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return Block(text: string, frame: CGRect(origin: origin, size: CGSize(width: width, height: bounds.height.rounded(.up))))
    }

    /// 在当前的、左上原点的 `NSGraphicsContext` 里画出 area 涉及的段落。
    func draw(in area: CGRect) {
        NSColor.separatorColor.setFill()
        for y in rules where area.minY <= y + 1 && y <= area.maxY { CGRect(x: Self.inset, y: y, width: size.width - 2 * Self.inset, height: 1).fill() }
        for block in blocks where block.frame.intersects(area) { block.text.draw(with: block.frame, options: [.usesLineFragmentOrigin, .usesFontLeading]) }
    }

    /// 存成图片时用：整页、浅色、2 倍，与窗口的缩放和透明度无关。
    func image(owner: Owner) throws(ActionError) -> ImageRef {
        let scale: CGFloat = 2
        guard size.width * size.height * scale * scale < 200_000_000 else { throw .failed(.image, "文字太长，存不成一张图片，请改用复制") }
        return try ImageRef(width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)), scale: scale, owner: owner) { context in
            context.scaleBy(x: scale, y: scale)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                let page = CGRect(origin: .zero, size: size)
                NSColor.textBackgroundColor.setFill()
                page.insetBy(dx: -1, dy: -1).fill()
                draw(in: page)
            }
        }
    }
}
