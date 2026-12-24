import Foundation

/// 边收帧边写出的动图编码器。系统的 `CGImageDestination` 把全部帧攒到最后一起编，每帧约占 5.5 MiB，其间没有进度也停不下来，所以不用它。
/// 这里只留两帧的内存：上一帧的像素与现在显示着的编号。只在一个线程上用。
final class GIFWriter {
    private let width: Int, height: Int, delay: Int
    /// 写出去多少字节。
    private(set) var bytes = 0
    private let emit: (Data) throws -> Void
    private var palette: GIFPalette, packer = Packer(), isFirst = true
    private let last: UnsafeMutablePointer<UInt32>
    /// 现在画布上每个像素是哪一格；这一帧要写的，没变的写透明。
    private let shown: UnsafeMutablePointer<UInt8>, next: UnsafeMutablePointer<UInt8>

    /// - Parameters:
    ///   - delay: 每帧停多久，百分之一秒。
    ///   - loops: 一直循环；否则放一次停在最后一帧。
    ///   - emit: 依次收到要落盘的字节。
    init(width: Int, height: Int, palette: GIFPalette, delay: Int, loops: Bool, emit: @escaping (Data) throws -> Void) throws {
        self.width = width; self.height = height; self.palette = palette; self.delay = delay; self.emit = emit
        let count = width * height
        last = .allocate(capacity: count); shown = .allocate(capacity: count); next = .allocate(capacity: count)
        shown.initialize(repeating: GIFPalette.transparent, count: count)
        var head = Data("GIF89a".utf8)
        head.append(short: width); head.append(short: height)
        head.append(contentsOf: [0xF7, 0, 0])   // 全局调色板，256 格
        for index in 0..<256 {
            let color = index < palette.colors.count ? palette.colors[index] : 0
            head.append(contentsOf: [UInt8(color >> 16 & 0xFF), UInt8(color >> 8 & 0xFF), UInt8(color & 0xFF)])
        }
        // 循环 0 次即一直循环；只放一次就不写这一段。
        if loops { head.append(contentsOf: [0x21, 0xFF, 0x0B]); head.append(contentsOf: "NETSCAPE2.0".utf8); head.append(contentsOf: [3, 1, 0, 0, 0]) }
        try write(head)
    }
    deinit { last.deallocate(); shown.deallocate(); next.deallocate() }

    func add(_ frame: Pixels) throws {
        var (left, top, right, bottom) = change(to: frame)
        // 一点没变也要占一帧，否则时长就短了：写一个透明的像素。
        if right < left { (left, top, right, bottom) = (0, 0, 0, 0); next[0] = GIFPalette.transparent }
        var part = Data([0x21, 0xF9, 4, 1 << 2 | 1])   // 留着上一帧，透明处不动
        part.append(short: delay)
        part.append(contentsOf: [GIFPalette.transparent, 0, 0x2C])
        for value in [left, top, right - left + 1, bottom - top + 1] { part.append(short: value) }
        part.append(contentsOf: [0, 8])   // 用全局调色板，码长从 8 位起
        packer.pack(next + top * width + left, width: right - left + 1, height: bottom - top + 1, stride: width, into: &part)
        try write(part)
    }
    func finish() throws { try write(Data([0x3B])) }
    private func write(_ data: Data) throws { try emit(data); bytes += data.count }

    /// 与上一帧比，写好 `next`，返回变了的外接矩形；没变时右边小于左边。
    private func change(to frame: Pixels) -> (Int, Int, Int, Int) {
        let width = width, height = height, last = last, shown = shown, next = next, row = width * 4, isFirst = isFirst
        memset(next, Int32(GIFPalette.transparent), width * height)
        var left = width, top = height, right = -1, bottom = -1
        palette.withLookup { index in
            for y in 0..<height {
                let start = y * width
                if !isFirst, memcmp(frame + start, last + start, row) == 0 { continue }
                var x = 0
                while x < width {
                    let at = start + x
                    if isFirst || frame[at] != last[at] {
                        let color = index(frame[at])
                        if color != shown[at] {
                            shown[at] = color; next[at] = color
                            if x < left { left = x }
                            if x > right { right = x }
                            if y < top { top = y }
                            bottom = y
                        }
                    }
                    x += 1
                }
            }
        }
        memcpy(last, frame, row * height)
        self.isFirst = false
        return (left, top, right, bottom)
    }

    /// 码长可变的 LZW。查找表跨帧重复使用。
    private struct Packer {
        private static let clear = 256, end = 257, limit = 4096, slots = 1 << 13
        private var keys = [Int32](repeating: -1, count: slots), codes = [UInt16](repeating: 0, count: slots)

        mutating func pack(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int, into out: inout Data) {
            var packed: [UInt8] = []
            packed.reserveCapacity(width * height / 4 + 16)
            var bits: UInt32 = 0, filled: UInt32 = 0, size: UInt32 = 9, free = Self.end + 1
            func put(_ code: Int) {
                bits |= UInt32(code) << filled; filled += size
                while filled >= 8 { packed.append(UInt8(truncatingIfNeeded: bits)); bits >>= 8; filled -= 8 }
            }
            keys.withUnsafeMutableBufferPointer { keyBuffer in
                codes.withUnsafeMutableBufferPointer { codeBuffer in
                    let keys = keyBuffer.baseAddress!, codes = codeBuffer.baseAddress!
                    func reset() { memset(keys, 0xFF, Self.slots * 4); size = 9; free = Self.end + 1 }
                    reset()
                    put(Self.clear)
                    var prefix = Int(pixels[0]), x = 1, y = 0
                    while y < height {
                        let row = pixels + y * stride
                        while x < width {
                            let pixel = Int(row[x]), key = Int32(prefix << 8 | pixel)
                            x += 1
                            var slot = Int((UInt32(bitPattern: key) &* 0x9E37_79B1) >> 19)
                            while keys[slot] != key, keys[slot] >= 0 { slot = (slot + 1) & (Self.slots - 1) }
                            if keys[slot] == key { prefix = Int(codes[slot]); continue }
                            put(prefix)
                            if free < Self.limit {
                                if free == 1 << size { size += 1 }
                                keys[slot] = key; codes[slot] = UInt16(free); free += 1
                            } else { put(Self.clear); reset() }
                            prefix = pixel
                        }
                        x = 0; y += 1
                    }
                    put(prefix)
                    if free < Self.limit, free == 1 << size { size += 1 }   // 解码的一方读完上一个码也会加长
                    put(Self.end)
                }
            }
            if filled > 0 { packed.append(UInt8(truncatingIfNeeded: bits)) }
            // 每段至多 255 字节，零长的一段收尾。
            var start = 0
            while start < packed.count {
                let stop = min(start + 255, packed.count)
                out.append(UInt8(stop - start)); out.append(contentsOf: packed[start..<stop])
                start = stop
            }
            out.append(0)
        }
    }
}
extension Data { fileprivate mutating func append(short value: Int) { append(UInt8(value & 0xFF)); append(UInt8(value >> 8 & 0xFF)) } }
