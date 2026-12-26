import Contracts
import CoreGraphics
import Foundation
import zlib
import Words

/// 把长图的一段直接编码进文件，一次只有一条在内存里。系统的编码器会先把整张读进来（已实测：5120 × 16384 要三百多 MiB），所以自己写。
/// 像素逐个照原样，只另写色彩空间与像素密度，与 `ImageRef.pngData()` 一致。
enum LongPNG {
    static func write(_ picture: LongPicture, _ rows: Range<Int>, to url: URL) throws {
        let width = picture.width, format = picture.format
        try Data().write(to: url, options: .withoutOverwriting)
        let file = try Output(url)
        defer { try? file.handle.close() }
        try file.write(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        try file.chunk("IHDR", big(width) + big(rows.count) + Data([8, 2, 0, 0, 0]))   // 每通道 8 位，红绿蓝
        if format.isWideGamut, let profile = format.space.copyICCData() as Data? { try file.chunk("iCCP", Data("Display P3".utf8) + Data([0, 0]) + deflated(profile)) } else { try file.chunk("sRGB", Data([0])) }
        let density = Int((72 * format.scale / 0.0254).rounded())
        try file.chunk("pHYs", big(density) + big(density) + Data([1]))

        // 与分块一样高，每个分块至多读两遍。
        let step = min(rows.count, ScrollLimits.chunkRows(width: width)), line = width * 3
        guard let strip = CGContext(data: nil, width: width, height: step, bitsPerComponent: 8, bytesPerRow: width * 4, space: format.space, bitmapInfo: PageFormat.bitmap), let pixels = strip.data
        else { throw ActionError.failed(.image, tr("内存不足")) }
        strip.translateBy(x: 0, y: CGFloat(step)); strip.scaleBy(x: 1, y: -1)
        strip.interpolationQuality = .none
        let packer = try Packer(file)
        var above = [UInt8](repeating: 0, count: line), row = above, left = [UInt8](repeating: 0, count: line + 1), up = left
        for start in stride(from: rows.lowerBound, to: rows.upperBound, by: step) {
            try Task.checkCancellation()
            let part = start..<min(start + step, rows.upperBound)
            try picture.draw(part, in: strip, area: CGRect(x: 0, y: 0, width: width, height: part.count))
            for index in 0..<part.count {
                let source = pixels.advanced(by: index * strip.bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width { row[x * 3] = source[x * 4 + 2]; row[x * 3 + 1] = source[x * 4 + 1]; row[x * 3 + 2] = source[x * 4] }
                // 每行挑减左边、减上边里数值小的那种，压得小。
                left[0] = 1; up[0] = 2
                var costs = (left: 0, up: 0)
                for at in 0..<line {
                    let a = row[at] &- (at >= 3 ? row[at - 3] : 0), b = row[at] &- above[at]
                    left[at + 1] = a; up[at + 1] = b
                    costs.left += Int(Int8(bitPattern: a).magnitude); costs.up += Int(Int8(bitPattern: b).magnitude)
                }
                if costs.left < costs.up { try packer.add(&left) } else { try packer.add(&up) }
                swap(&above, &row)
            }
        }
        try packer.finish()
        try file.chunk("IEND", Data())
        try file.handle.synchronize()
    }
    private static func big(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
    private static func deflated(_ data: Data) throws -> Data {
        var length = compressBound(uLong(data.count)), out = [UInt8](repeating: 0, count: Int(length))
        guard data.withUnsafeBytes({ compress(&out, &length, $0.bindMemory(to: UInt8.self).baseAddress, uLong(data.count)) }) == Z_OK else { throw ActionError.failed(.image, tr("无法编码 PNG")) }
        return Data(out.prefix(Int(length)))
    }

    private struct Output {
        let handle: FileHandle
        init(_ url: URL) throws { handle = try FileHandle(forWritingTo: url) }
        func write(_ data: Data) throws { try handle.write(contentsOf: data) }
        func chunk(_ name: String, _ body: Data) throws {
            let tagged = Data(name.utf8) + body, sum = tagged.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt(tagged.count)) }
            try write(big(body.count) + tagged + big(Int(sum)))
        }
    }
    /// 边压边写，攒够一截就是一个 `IDAT`。
    private final class Packer {
        private let file: Output, stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        private var out = [UInt8](repeating: 0, count: 256 << 10), used = 0
        init(_ file: Output) throws {
            self.file = file
            stream.initialize(to: z_stream())
            guard deflateInit_(stream, 6, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw ActionError.failed(.image, tr("无法编码 PNG")) }
        }
        deinit { deflateEnd(stream); stream.deallocate() }
        func add(_ line: inout [UInt8]) throws { try line.withUnsafeMutableBufferPointer { try push($0.baseAddress, $0.count, Z_NO_FLUSH) } }
        func finish() throws { try push(nil, 0, Z_FINISH); try flush() }
        private func push(_ bytes: UnsafeMutablePointer<UInt8>?, _ count: Int, _ mode: Int32) throws {
            stream.pointee.next_in = bytes; stream.pointee.avail_in = uInt(count)
            while true {
                let room = out.count - used
                let status = out.withUnsafeMutableBufferPointer { buffer in
                    stream.pointee.next_out = buffer.baseAddress! + used; stream.pointee.avail_out = uInt(room)
                    return deflate(stream, mode)
                }
                guard status != Z_STREAM_ERROR else { throw ActionError.failed(.image, tr("无法编码 PNG")) }
                used = out.count - Int(stream.pointee.avail_out)
                if used == out.count { try flush(); continue }
                if mode == Z_FINISH ? status == Z_STREAM_END : stream.pointee.avail_in == 0 { return }
            }
        }
        private func flush() throws { if used > 0 { try file.chunk("IDAT", Data(out.prefix(used))); used = 0 } }
    }
}
