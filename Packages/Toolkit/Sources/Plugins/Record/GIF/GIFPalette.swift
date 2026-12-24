/// 一帧像素，每个 `UInt32` 是一个 0xAARRGGBB，逐行紧挨着放。
typealias Pixels = UnsafePointer<UInt32>

/// 整张动图共用的调色板，至多 255 色，另留一个编号给「和上一帧一样」。逐帧各用一份的话，同一块颜色会在帧间闪。
struct GIFPalette {
    static let transparent: UInt8 = 255
    /// 0x00RRGGBB。
    private(set) var colors: [UInt32] = []
    /// 15 位颜色到编号，没见过的先记 `transparent`，用到再找最近的。
    private var table = [UInt8](repeating: transparent, count: 1 << 15)

    @inline(__always) static func bucket(_ pixel: UInt32) -> Int { Int(pixel >> 9 & 0x7C00 | pixel >> 6 & 0x3E0 | pixel >> 3 & 0x1F) }

    /// 各种颜色用了多少，看过的帧越多越准。
    struct Census {
        fileprivate struct Tally { var count = 0.0, red = 0.0, green = 0.0, blue = 0.0 }
        fileprivate var tallies = [Tally](repeating: Tally(), count: 1 << 15)
        mutating func add(_ pixels: Pixels, count: Int) {
            tallies.withUnsafeMutableBufferPointer { buffer in
                let tallies = buffer.baseAddress!
                var index = 0
                while index < count {
                    // 屏幕内容多是一长段同色，合起来加一次。
                    let pixel = pixels[index], start = index
                    repeat { index += 1 } while index < count && pixels[index] == pixel
                    let run = Double(index - start), tally = tallies + bucket(pixel)
                    tally.pointee.count += run
                    tally.pointee.red += run * Double(pixel >> 16 & 0xFF); tally.pointee.green += run * Double(pixel >> 8 & 0xFF); tally.pointee.blue += run * Double(pixel & 0xFF)
                }
            }
        }
    }

    private struct Shade { let bucket: Int, count: Double, value: SIMD3<Double> }
    /// 一组相近的颜色。`error` 是都用平均色代替时，差得最多的那个分量一共差多少。
    private struct Box {
        let shades: [Shade], mean: SIMD3<Double>, axis: Int, error: Double
        init(_ shades: [Shade]) {
            self.shades = shades
            var count = 0.0, sum = SIMD3<Double>(), spread = SIMD3<Double>()
            for shade in shades { count += shade.count; sum += shade.value * shade.count }
            let mean = sum / count
            for shade in shades { let gap = shade.value - mean; spread += gap * gap * shade.count }
            self.mean = mean
            axis = spread.x >= spread.y ? (spread.x >= spread.z ? 0 : 2) : (spread.y >= spread.z ? 1 : 2)
            error = shades.count > 1 ? spread[axis] : 0
        }
    }

    /// 每次把差得最多的一组从平均处切开，直到 255 组。一块不大但很不一样的颜色（一行红字）因此也有自己的一格。
    init(_ census: Census) {
        let shades = census.tallies.enumerated().compactMap { bucket, tally in
            tally.count > 0 ? Shade(bucket: bucket, count: tally.count, value: SIMD3(tally.red, tally.green, tally.blue) / tally.count) : nil
        }
        guard !shades.isEmpty else { colors = [0]; return }
        var boxes = [Box(shades)]
        while boxes.count < Int(Self.transparent), let worst = boxes.indices.max(by: { boxes[$0].error < boxes[$1].error }), boxes[worst].error > 0 {
            let box = boxes[worst], low = box.shades.filter { $0.value[box.axis] < box.mean[box.axis] }, high = box.shades.filter { $0.value[box.axis] >= box.mean[box.axis] }
            guard !low.isEmpty, !high.isEmpty else { break }
            boxes[worst] = Box(low); boxes.append(Box(high))
        }
        colors = boxes.map { box in
            let value = box.mean.rounded(.toNearestOrAwayFromZero)
            return UInt32(value.x) << 16 | UInt32(value.y) << 8 | UInt32(value.z)
        }
        for (index, box) in boxes.enumerated() { for shade in box.shades { table[shade.bucket] = UInt8(index) } }
    }

    /// 抽样时没见过的颜色取最近的一格。
    fileprivate static func nearest(to bucket: Int, in colors: [UInt32]) -> UInt8 {
        let red = (bucket >> 10) * 8 + 4, green = (bucket >> 5 & 31) * 8 + 4, blue = (bucket & 31) * 8 + 4   // 每一档的正中
        var best = 0, least = Int.max
        for (index, color) in colors.enumerated() {
            let gaps = (red - Int(color >> 16 & 0xFF), green - Int(color >> 8 & 0xFF), blue - Int(color & 0xFF)), distance = gaps.0 * gaps.0 + gaps.1 * gaps.1 + gaps.2 * gaps.2
            if distance < least { least = distance; best = index }
        }
        return UInt8(best)
    }
    /// 逐像素用，所以给的是查表的指针。
    mutating func withLookup<Result>(_ body: ((UInt32) -> UInt8) -> Result) -> Result {
        let colors = colors
        return table.withUnsafeMutableBufferPointer { buffer in
            let table = buffer.baseAddress!
            return body { pixel in
                let bucket = Self.bucket(pixel), known = table[bucket]
                if known != Self.transparent { return known }
                let found = Self.nearest(to: bucket, in: colors)
                table[bucket] = found
                return found
            }
        }
    }
}
