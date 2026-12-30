import AppKit
import Contracts

/// 唯一的绘制函数。画布预览与导出都走这里，区别只是底图用哪一级缩小图、画到哪个上下文。
/// 上下文的坐标须是图像像素、左上原点；裁剪由上下文的范围决定。
struct Painter {
    /// 原图尺寸。
    let size: CGSize
    /// 原图，或等比缩小后的副本。
    let image: CGImage
    var interpolation = CGInterpolationQuality.none
    /// 按格子大小取小图，以及它实际的格子大小。预览时可能还没算好，先给出最接近的一张。
    let pixelated: (Int) -> (image: CGImage, block: CGFloat)?

    func draw(_ document: Document, omitting: Mark.ID? = nil, in context: CGContext) {
        let clip = context.boundingBoxOfClipPath
        context.saveGState()
        context.interpolationQuality = interpolation
        context.drawTopLeft(image, in: CGRect(origin: .zero, size: size))
        for patch in document.patches where patch.rect.intersects(clip) {
            if let pixels = try? patch.image.cgImage() {
                context.saveGState()
                context.setBlendMode(.copy)
                context.drawTopLeft(pixels, in: patch.rect)
                context.restoreGState()
            }
        }
        let spots = document.marks.filter { $0.tool == .spotlight && $0.id != omitting }
        if !spots.isEmpty {
            context.saveGState()
            context.addRect(CGRect(origin: .zero, size: size))
            for spot in spots { context.addRect(spot.frame) }
            context.setFillColor(gray: 0, alpha: 0.5)
            context.fillPath(using: .evenOdd)
            context.restoreGState()
        }
        for layer in Mark.Layer.allCases {
            // 遮挡必须最后画，水印也不能压在它上面。
            if layer == .redaction, let watermark = document.watermark { draw(watermark, over: document.crop ?? CGRect(origin: .zero, size: size), in: context) }
            for mark in document.marks where mark.layer == layer && mark.id != omitting && mark.bounds.intersects(clip) {
                context.saveGState()
                draw(mark, in: context)
                context.restoreGState()
            }
        }
        context.restoreGState()
    }

    func draw(_ mark: Mark, in context: CGContext) {
        context.setStrokeColor(mark.ink.cgColor)
        context.setFillColor(mark.ink.cgColor)
        context.setLineWidth(mark.size)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch mark.shape {
        case .pen(let points):
            context.addPath(Mark.smooth(points)); context.strokePath()
        case .highlight(let points):
            // 整笔合成一条路径只描一次，来回涂也不会越来越深。
            context.setAlpha(0.4)
            context.addPath(Mark.smooth(points)); context.strokePath()
        case .spotlight: break
        case .measure(let a, let b, let scale):
            context.move(to: a); context.addLine(to: b); context.strokePath()
            let delta = b - a, length = delta.length
            let angle = atan2(-delta.dy, delta.dx) * 180 / .pi
            let value = String(format: "%.1f px · %.1f pt · %.1f°", length, length / scale, angle)
            let text = TextLayout(TextBlock(origin: .zero, string: value, wrap: 120 * mark.size), size: 4 * mark.size, ink: .white)
            let mid = a.middle(to: b), box = text.used
            let origin = CGPoint(x: max(0, min(mid.x - box.width / 2, size.width - box.width)), y: max(0, min(mid.y - box.height / 2, size.height - box.height)))
            context.setFillColor(gray: 0, alpha: 0.85)
            context.fill(CGRect(origin: origin, size: box).insetBy(dx: -mark.size, dy: -mark.size))
            text.draw(at: origin, in: context)
        case .line(let a, let b):
            context.addPath(Mark.smooth([a, b])); context.strokePath()
        case .arrow(let a, let b):
            Self.arrow(from: a, to: b, size: mark.size, in: context)
        case .rectangle(let rect):
            context.setLineJoin(.miter); context.stroke(rect)
        case .ellipse(let rect):
            context.strokeEllipse(in: rect)
        case .text(let block):
            TextLayout(block, size: mark.size, ink: mark.ink).draw(at: block.origin, in: context)
        case .number(let number, let center):
            context.fillEllipse(in: mark.frame)
            let digits = TextBlock(origin: .zero, string: "\(number)", wrap: mark.size * 4)
            let layout = TextLayout(digits, size: mark.size * (number < 10 ? 0.54 : number < 100 ? 0.5 : 0.38), ink: mark.ink.isLight ? .black : .white), box = layout.used
            layout.draw(at: CGPoint(x: center.x - box.width / 2, y: center.y - box.height / 2), in: context)
        case .mosaicBox(let rect, let block):
            context.clip(to: rect.integral)
            mosaic(block, in: context)
        case .mosaicBrush(let points, let block):
            context.addPath(Mark.smooth(points))
            context.replacePathWithStrokedPath()
            context.clip()
            mosaic(block, in: context)
        case .redaction(let rect):
            // 边缘取整并关掉抗锯齿：任何一个被碰到的像素都完全盖住，不留半透明的边。
            context.setShouldAntialias(false)
            context.fill(rect.integral)
        }
    }
    /// 每条的位置只由 `area` 决定，与这次重画哪一块无关，分块重画才拼得起来。
    /// - Parameter area: 裁剪后的范围。正在重新裁剪时画面比它大，外面也接着铺。
    private func draw(_ watermark: Watermark, over area: CGRect, in context: CGContext) {
        let clip = context.boundingBoxOfClipPath.intersection(CGRect(origin: .zero, size: size))
        guard !clip.isEmpty else { return }
        func layout(_ ink: Ink) -> TextLayout {
            let layout = TextLayout(TextBlock(origin: .zero, string: watermark.text, wrap: 1e6), size: watermark.size, ink: ink)
            _ = layout.used
            // 收到正好一行宽：从右往左写的文字靠右排，不收就落在很远的地方。
            layout.container.size.width = ceil(layout.manager.usedRect(for: layout.container).width) + 1
            return layout
        }
        var layers = [layout(watermark.ink)]
        if watermark.isOutlined {
            // 描边跨在笔画边上，先画它再盖上字，只露出外面那一半。
            let outline = layout(watermark.ink.isLight ? .black : .white)
            outline.storage.addAttribute(.strokeWidth, value: 14, range: NSRange(location: 0, length: outline.storage.length))
            layers.insert(outline, at: 0)
        }
        let box = layers[0].used, reach = watermark.size / 2   // 描边和个别字形会伸出排版框
        func draw(_ origin: CGPoint, _ turn: CGAffineTransform) {
            let bounds = CGRect(origin: origin, size: box).insetBy(dx: -reach, dy: -reach)
            guard bounds.applying(turn).intersects(clip) else { return }
            context.beginTransparencyLayer(in: bounds, auxiliaryInfo: nil)   // 描边和字合在一起变淡，不互相透出来
            layers.forEach { $0.draw(at: origin, in: context) }
            context.endTransparencyLayer()
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(watermark.opacity)
        context.setLineJoin(.round)
        switch watermark.arrangement {
        case .single:
            let turn = CGAffineTransform(translationX: area.midX, y: area.midY).rotated(by: Watermark.angle)
            context.concatenate(turn)
            draw(CGPoint(x: -box.width / 2, y: -box.height / 2), turn)
        case .tiled:
            // 第一条的左下角转过去会伸到左边外面，往右让出这一截，它就完整地贴着左上角。
            let turn = CGAffineTransform(translationX: area.minX + box.height * sin(Watermark.angle), y: area.minY).rotated(by: Watermark.angle)
            context.concatenate(turn)
            let step = CGSize(width: box.width + watermark.gap, height: box.height + watermark.gap)
            let reached = clip.applying(turn.inverted()).insetBy(dx: -reach, dy: -reach)
            for row in Int(floor((reached.minY - box.height) / step.height))...Int(ceil(reached.maxY / step.height)) {
                let shift = row.isMultiple(of: 2) ? 0 : step.width / 2
                for column in Int(floor((reached.minX - box.width - shift) / step.width))...Int(ceil((reached.maxX - shift) / step.width)) {
                    draw(CGPoint(x: CGFloat(column) * step.width + shift, y: CGFloat(row) * step.height), turn)
                }
            }
        }
    }
    private func mosaic(_ block: Int, in context: CGContext) {
        // 小图没算好时先用灰色盖住，不露出下面的内容。
        guard let (image, block) = pixelated(block) else {
            context.setFillColor(CGColor(gray: 0.6, alpha: 1))
            context.fill(context.boundingBoxOfClipPath)
            return
        }
        context.interpolationQuality = .none
        context.setShouldAntialias(false)
        context.drawTopLeft(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width) * block, height: CGFloat(image.height) * block))
    }
    private static func arrow(from a: CGPoint, to b: CGPoint, size: CGFloat, in context: CGContext) {
        guard let head = Mark.arrowHead(from: a, to: b, size: size) else { return }
        context.setLineWidth(head.shaft)
        context.move(to: a); context.addLine(to: head.neck); context.strokePath()
        context.setLineWidth(head.outline)
        context.addPath(head.path); context.drawPath(using: .fillStroke)
    }
}

/// 复制、保存、交接共用的唯一出口：把画面画进一张全新的位图。底图、对象、裁掉的部分都不会跟出去。
enum Composer {
    /// 在后台调用。
    static func make(_ document: Document, base: ImageRef, owner: Owner) throws(ActionError) -> ImageRef {
        let image = try base.cgImage(), size = CGSize(width: base.width, height: base.height), area = document.crop ?? CGRect(origin: .zero, size: size)
        var pixelations: [Int: ImageRef] = [:]
        defer { pixelations.values.forEach { $0.release() } }
        // 导出不借用预览的小图：它可能还停在上一次修改。
        for wanted in Pixelation.needed(for: document, size: size) { pixelations[wanted.block] = try wanted.render(base, owner: owner) }
        return try ImageRef(width: Int(area.width), height: Int(area.height), scale: base.scale, wideGamut: image.colorSpace?.isWideGamutRGB ?? false, owner: owner) { context in
            context.translateBy(x: -area.minX, y: -area.minY)
            try Task.checkCancellation()
            Painter(size: size, image: image) { block in (try? pixelations[block]?.cgImage()).map { ($0, CGFloat(block)) } }.draw(document, in: context)
        }
    }
}

/// 底图与它逐级减半的副本。8K 图缩在窗口里显示时，每次重画都从接近显示大小的那一级取，不必读几千万个像素。
/// 副本也记在账本上，关闭画布时一并释放。
struct Backdrop: Sendable {
    let base: ImageRef
    /// 第 n 项是缩小到 1/2ⁿ⁺¹ 的副本。
    private let reduced: [ImageRef]
    var size: CGSize { CGSize(width: base.width, height: base.height) }

    /// 在后台调用。
    init(_ base: ImageRef, owner: Owner) throws(ActionError) {
        self.base = base
        var levels: [ImageRef] = [], width = base.width, height = base.height
        while max(width, height) > 2048, min(width, height) > 1 {
            if Task.isCancelled { throw .cancelled }
            width = (width + 1) / 2; height = (height + 1) / 2
            let image = try (levels.last ?? base).cgImage()
            levels.append(try ImageRef(width: width, height: height, scale: 1, wideGamut: image.colorSpace?.isWideGamutRGB ?? false, owner: owner) { context in
                context.interpolationQuality = .high
                context.drawTopLeft(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            })
        }
        reduced = levels
    }
    /// - Parameter scale: 一个图像像素占多少屏幕像素。
    func level(for scale: CGFloat) throws(ActionError) -> CGImage {
        let steps = scale < 1 ? Int(log2(1 / max(scale, 1e-6))) : 0
        return try (steps == 0 ? base : reduced.isEmpty ? base : reduced[min(steps, reduced.count) - 1]).cgImage()
    }
    func release() { base.release(); reduced.forEach { $0.release() } }
}
