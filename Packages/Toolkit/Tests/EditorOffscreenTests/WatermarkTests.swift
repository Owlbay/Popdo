import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 水印的绘制 {
    private let ledger = Ledger()
    private func paper(_ width: Int, _ height: Int) -> CGImage {
        let context = CGContext.rgba(width, height)
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
    private func export(_ document: Document, _ image: CGImage) throws -> CGImage {
        let base = try ImageRef(copying: image, scale: 1, owner: ledger.host)
        defer { base.release() }
        let made = try Composer.make(document, base: base, owner: ledger.host)
        defer { made.release() }
        return try made.cgImage()
    }
    /// 白纸上被画过的像素。
    private func inked(_ image: CGImage) -> [CGPoint] {
        let pixels = image.rgba
        return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0..<$0 + 3] != [255, 255, 255] }.map { CGPoint(x: $0 / 4 % image.width, y: $0 / 4 / image.width) }
    }
    private func box(_ points: [CGPoint]) -> CGRect {
        let x = points.map(\.x), y = points.map(\.y)
        return points.isEmpty ? .null : CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()! + 1, height: y.max()! - y.min()! + 1)
    }

    /// 遮挡下面换什么都一样：水印盖不住它，也不从它上面透出来。
    @Test(arguments: [Watermark.Arrangement.tiled, .single], [false, true]) func 压在标注上_与遮挡重叠处仍是纯遮挡色(_ arrangement: Watermark.Arrangement, _ isOutlined: Bool) throws {
        let block = CGRect(x: 100, y: 60, width: 120, height: 80), hidden = CGRect(x: 160.4, y: 80.2, width: 90, height: 50)
        // 次序故意打乱：层次与添加先后无关。
        let marks = [Mark(shape: .redaction(hidden), ink: .black), Mark(shape: .pen([CGPoint(x: block.minX, y: block.midY), CGPoint(x: block.maxX, y: block.midY)]), ink: .blue, size: block.height)]
        let watermark = Watermark(text: "仅供内部", size: 30, arrangement: arrangement, isOutlined: isOutlined, spacing: .dense, opacity: 1)
        let plain = try export(Document(marks: marks), paper(320, 200)), stamped = try export(Document(marks: marks, watermark: watermark), paper(320, 200))
        #expect(stamped.width == 320 && stamped.height == 200)
        let covered = hidden.integral
        #expect(TestImage.colors(stamped, in: covered) == [[0, 0, 0]])
        let left = CGRect(x: block.minX, y: block.minY, width: covered.minX - block.minX, height: block.height)
        #expect(TestImage.colors(plain, in: left).count == 1 && TestImage.colors(stamped, in: left).contains([0xE5, 0x35, 0x2B]))
        #expect(TestImage.colors(stamped, in: left).contains([255, 255, 255]) == isOutlined)   // 红字外面一圈白
    }
    /// 一次画完的预览与导出一样。按脏区一块一块地画时，块与块之间也接得上；描边在块的边上只差系统取整的 1 级。
    /// `density` 是一个图像像素画成几个屏幕像素：1 是普通屏上的 100%，2 是高分屏上的。由测试定，不跟着运行的机器走。
    @Test(arguments: [(Watermark.Arrangement.tiled, 1), (.tiled, 2), (.single, 1), (.single, 2)] as [(Watermark.Arrangement, CGFloat)], [nil, CGRect(x: 30, y: 20, width: 301, height: 201)])
    func 预览与导出逐像素相同_尺寸不变(_ look: (arrangement: Watermark.Arrangement, density: CGFloat), _ crop: CGRect?) async throws {
        let desk = try Desk(.select)
        desk.canvas.change {
            $0.marks = [Mark(shape: .rectangle(CGRect(x: 60, y: 50, width: 240, height: 150)), ink: .green, size: 12), Mark(shape: .redaction(CGRect(x: 150, y: 90, width: 60, height: 40)), ink: .black)]
            $0.crop = crop
            $0.watermark = Watermark(text: "Draft 草稿 🐱", size: 24, arrangement: look.arrangement, ink: .yellow, isOutlined: true)
        }
        desk.editor.scroll.magnification = look.density / desk.window.backingScaleFactor   // 裁剪会重新适合窗口，所以放在后面
        let area = desk.canvas.area, made = try Composer.make(desk.canvas.document, base: desk.canvas.backdrop.base, owner: ledger.host)
        defer { made.release() }
        #expect(area == crop ?? CGRect(x: 0, y: 0, width: 400, height: 300) && CGFloat(made.width) == area.width && CGFloat(made.height) == area.height)
        for tile in [area.size, CGSize(width: 64, height: 37)] {
            let context = CGContext.rgba(made.width, made.height)
            context.translateBy(x: 0, y: area.height); context.scaleBy(x: 1, y: -1)
            context.translateBy(x: -area.minX, y: -area.minY)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            for y in stride(from: area.minY, to: area.maxY, by: tile.height) {
                for x in stride(from: area.minX, to: area.maxX, by: tile.width) {
                    let dirty = CGRect(origin: CGPoint(x: x, y: y), size: tile)
                    context.saveGState(); context.clip(to: dirty)
                    desk.editor.view.draw(dirty)
                    context.restoreGState()
                }
            }
            let off = try zip(context.makeImage()!.rgba, made.cgImage().rgba).map { abs(Int($0) - Int($1)) }.max()!
            #expect(off <= (tile == area.size ? 0 : 1), "每块 \(tile)")
        }
        await desk.close()
    }
    /// 裁剪后与直接在裁好的图上加水印完全一样，就是从新的左上角排起、在新的范围里居中。
    @Test(arguments: [Watermark.Arrangement.tiled, .single]) func 裁剪后平铺从新的左上角排起_单条仍居中(_ arrangement: Watermark.Arrangement) throws {
        let crop = CGRect(x: 57, y: 33, width: 240, height: 180), watermark = Watermark(text: "HHH", size: 24, arrangement: arrangement, spacing: .sparse, opacity: 1)
        let cropped = try export(Document(crop: crop, watermark: watermark), paper(400, 300))
        #expect(try cropped.rgba == export(Document(watermark: watermark), paper(240, 180)).rgba)
        #expect(try cropped.rgba != export(Document(watermark: watermark), paper(400, 300)).cropping(to: crop)!.rgba)
        let points = inked(cropped)
        if arrangement == .single {
            let box = box(points)
            #expect(abs(box.midX - 120) < 3 && abs(box.midY - 90) < 3)
        } else {
            // 第一条完整地贴着左上角：左边、上边都空出一点，没有被切掉。
            let first = box(points.filter { $0.x < 70 && $0.y < 55 })
            #expect(first.minX > 0 && first.minY > 0 && first.minX < 20 && first.minY < 20)
        }
    }
    @Test func 往右下倾斜30度_疏密只管平铺_越不透明越深() throws {
        let points = inked(try export(Document(watermark: Watermark(text: "————————", size: 20, arrangement: .single, opacity: 1)), paper(300, 300)))
        let ends = (points.min { $0.x < $1.x }!, points.max { $0.x < $1.x }!)
        #expect(abs(atan2(ends.1.y - ends.0.y, ends.1.x - ends.0.x) - .pi / 6) < 0.06)
        func ink(_ arrangement: Watermark.Arrangement, _ spacing: Watermark.Spacing) throws -> Int {
            inked(try export(Document(watermark: Watermark(text: "内部", size: 16, arrangement: arrangement, spacing: spacing)), paper(400, 300))).count
        }
        #expect(try ink(.tiled, .dense) > ink(.tiled, .medium) && ink(.tiled, .medium) > ink(.tiled, .sparse) && ink(.tiled, .sparse) > ink(.single, .sparse))
        #expect(try ink(.single, .dense) == ink(.single, .sparse))
        let depths = try [0.1, 0.3, 1].map { opacity in
            try export(Document(watermark: Watermark(text: "■", size: 60, arrangement: .single, ink: .black, opacity: opacity)), paper(100, 100)).rgba.min()!
        }
        #expect(abs(Int(depths[0]) - 230) <= 1 && abs(Int(depths[1]) - 179) <= 1 && depths[2] == 0)
    }
    /// 从右往左写的文字靠右排，算错宽度就会画到图外去。
    @Test(arguments: [Watermark.Arrangement.tiled, .single]) func 从右往左写的文字也画得出来(_ arrangement: Watermark.Arrangement) throws {
        let points = inked(try export(Document(watermark: Watermark(text: "سري للغاية", size: 24, arrangement: arrangement, opacity: 1)), paper(300, 200))), box = box(points)
        #expect(points.count > 100 && (arrangement == .tiled || abs(box.midX - 150) < 12 && abs(box.midY - 100) < 12))
    }
    @Test(arguments: ["", "  ", "\u{3000}"]) func 文字为空_导出与没有时相同_也不算未保存(_ text: String) async throws {
        let blank = Watermark(text: text, size: 24, isOutlined: true)
        #expect(Document(watermark: blank) == Document())
        #expect(try export(Document(watermark: blank), TestImage.make()).rgba == export(Document(), TestImage.make()).rgba)
        let desk = try Desk()
        desk.canvas.change { $0.watermark = blank }
        #expect(desk.canvas.document.watermark == nil && !desk.canvas.isDirty && !desk.canvas.canUndo && desk.editor.unsaved == nil)
        await desk.close()
    }
}

@MainActor @Suite(.serialized) struct 水印的撤销 {
    private let watermark = Watermark(text: "仅供内部", size: 24)

    @Test func 打开_关掉各算一步_整幅重画_版本跟着变() async throws {
        let desk = try Desk(), canvas = desk.canvas
        var redrawn: [CGRect] = []
        canvas.redraw = { redrawn.append($0) }
        var version = canvas.source.current
        func step(_ expected: Watermark?, _ body: () -> Void) {
            redrawn = []; body()
            #expect(canvas.document.watermark == expected && redrawn.contains(canvas.full) && !version.isCurrent)
            version = canvas.source.current
        }
        step(watermark) { canvas.change { $0.watermark = watermark } }
        #expect(canvas.isDirty && desk.editor.unsaved != nil)
        step(nil) { canvas.change { $0.watermark = nil } }
        #expect(!canvas.isDirty)
        step(watermark) { canvas.undo() }
        step(nil) { canvas.undo() }
        #expect(!canvas.canUndo && !canvas.isDirty)
        step(watermark) { canvas.redo() }
        step(nil) { canvas.redo() }
        #expect(!canvas.canRedo)
        await desk.close()
    }
    @Test func 拖一次滑杆只算一步() async throws {
        let desk = try Desk(), canvas = desk.canvas
        canvas.change { $0.watermark = watermark }
        canvas.beginGroup()
        for opacity in [0.4, 0.5, 0.8] { canvas.change { $0.watermark?.opacity = opacity } }
        canvas.endGroup()
        #expect(canvas.document.watermark?.opacity == 0.8)
        canvas.undo(); #expect(canvas.document.watermark == watermark)
        canvas.undo(); #expect(canvas.document.watermark == nil && !canvas.canUndo)
        await desk.close()
    }
}

private extension CGContext {
    static func rgba(_ width: Int, _ height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
}
private extension CGImage {
    /// 全部像素，RGBA，逐行从上到下。
    var rgba: [UInt8] {
        let context = CGContext.rgba(width, height)
        context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Array(UnsafeRawBufferPointer(start: context.data!, count: width * height * 4))
    }
}
