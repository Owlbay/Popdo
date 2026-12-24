import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
@testable import CaptureScroll

/// 一张合成的长页面：上下可以有不动的栏，中间按位移滚动。像素都由这里给出，拼完能逐个比对。
struct Page {
    typealias Rows = [[UInt32]]
    static let width = 360
    var content: Rows, header: Rows = [], footer: Rows = []
    var viewport = 600
    /// 中间滚动的部分有几行，最多能滚到哪里。
    var band: Int { viewport - header.count - footer.count }
    var end: Int { content.count - band }

    func rows(at scroll: Int) -> Rows { header + content[scroll..<scroll + band] + footer }
    /// 从头滚到 `scroll` 应当拼出的样子。
    func whole(to scroll: Int) -> Rows { header + content[0..<scroll + band] + footer }
    func frame(at scroll: Int, time: Double = 0) -> ScrollFrame { Self.frame(rows(at: scroll), time: time) }

    static func frame(_ rows: Rows, time: Double = 0) -> ScrollFrame {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, rows[0].count, rows.count, kCVPixelFormatType_32BGRA, nil, &buffer)
        let frame = ScrollFrame(buffer: buffer!, time: CMTime(seconds: time, preferredTimescale: 600))
        CVPixelBufferLockBaseAddress(frame.buffer, [])
        let base = CVPixelBufferGetBaseAddress(frame.buffer)!, stride = CVPixelBufferGetBytesPerRow(frame.buffer)
        for (index, row) in rows.enumerated() { row.withUnsafeBytes { (base + index * stride).copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
        CVPixelBufferUnlockBaseAddress(frame.buffer, [])
        return frame
    }
    static func print(_ rows: Rows) throws -> FramePrint { try FramePrint(frame(rows), scale: 1) }

    // MARK: 内容

    static func blank(_ count: Int, _ color: UInt32 = 0xFFFF_FFFF) -> Rows { Rows(repeating: [UInt32](repeating: color, count: width), count: count) }
    /// 每行高 `pitch`，左边空 24。字形由字符编码算出来，8 × 14：相邻两行多半只差一个数字，与真的列表一样。
    /// 不用系统字体：许多测试同时向字体服务要字会互相等死。
    static func lines(_ texts: [String], pitch: Int = 24, background: UInt32 = 0xFFFF_FFFF) -> Rows {
        texts.flatMap { text in
            var rows = blank(pitch, background)
            for (index, character) in text.unicodeScalars.enumerated() where character != " " {
                var bits = UInt64(character.value) &* 0x9E37_79B9_7F4A_7C15
                for y in 0..<min(14, pitch - 1) {
                    bits = (bits ^ bits >> 29) &* 0xBF58_476D_1CE4_E5B9
                    for x in 0..<8 where bits >> (x + 40) & 1 == 1 { rows[y + max(0, pitch - 14) / 2][24 + index * 10 + x] = 0xFF22_2222 }
                }
            }
            return rows
        }
    }
    static func numbered(_ count: Int = 200) -> Rows { lines((1...count).map { String(format: "第 %03d 行  核对编号 %d", $0, $0 * 37 % 1000) }) }

    static func image(_ rows: Rows) -> CGImage {
        let context = CGContext(data: nil, width: rows[0].count, height: rows.count, bitsPerComponent: 8, bytesPerRow: rows[0].count * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: PageFormat.bitmap)!
        for (index, row) in rows.enumerated() { row.withUnsafeBytes { (context.data! + index * context.bytesPerRow).copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
        return context.makeImage()!
    }
    /// 读回一张图的像素，与上面同一种排列。
    static func read(_ image: CGImage) -> Rows {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: PageFormat.bitmap)!
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = context.data!.assumingMemoryBound(to: UInt32.self)
        // 不用的那个字节不参与比较。
        return (0..<image.height).map { row in (0..<image.width).map { pixels[row * image.width + $0] | 0xFF00_0000 } }
    }
}
