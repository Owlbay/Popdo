// 应用图标的图形层：斜的粗 p，撑满画布，颗粒光影存在透明度里。颜色由 AppIcon.icon 按深浅色填。
// 运行：swiftc -O -o /tmp/app_icon docs/design/app_icon.swift && /tmp/app_icon App/Resources/AppIcon.icon/Assets/p.png
import AppKit

let side = 1024
// 坐标：画布中心为原点，半边长为 1，y 向上。字形按碗半径 0.43 写，再放大 1.86 倍；竖右倾 17 度，外缘与碗相切。
let sine = 0.2924, cosine = 0.9563, radius = 0.43, hole = 0.20, stem = 0.22, scale = 1.86, center = (x: 0.335, y: 0.34)
func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
func covers(_ x: Double, _ y: Double) -> (bowl: Bool, stem: Bool) {
    let length = hypot(x, y), u = x * cosine - y * sine
    let foot = x > 0 && y > -radius && u < radius - stem / 2 && y < -radius * 0.75 && length > 0.30
    return ((length < radius && length > hole) || foot, u < radius && u > radius - stem && y > -radius && length > hole)
}
/// 0 是没有颜色，1 是实色。最亮处在碗的外侧和竖的下端，往交界处变暗。
func light(_ x: Double, _ y: Double, stem isStem: Bool) -> Double {
    isStem ? 0.30 + 0.82 * smooth(0.12, 0.92, min(max((y + radius) / (0.70 + radius), 0), 1)) : min(max(0.60 + (-0.8 * x + 0.6 * y) / radius * 0.52, 0), 1)
}
/// 固定的伪随机数：每次生成的颗粒都一样。
func grain(_ i: Int, _ j: Int) -> Double {
    var h = UInt64(truncatingIfNeeded: i &* 73_856_093 ^ j &* 19_349_663) &+ 0x9E37_79B9_7F4A_7C15
    h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9; h = (h ^ (h >> 27)) &* 0x94D0_49BB_1331_11EB
    return Double((h ^ (h >> 31)) >> 11) / Double(1 << 53)
}

let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                             colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32)!
for row in 0..<side {
    for column in 0..<side {
        let g = grain(column, row)
        var sum = 0.0
        for k in 0..<16 {   // 每个像素取 16 点，边缘才平滑；同一像素的颗粒相同
            let px = (Double(column) + (Double(k % 4) + 0.5) / 4) / Double(side) * 2 - 1, py = 1 - (Double(row) + (Double(k / 4) + 0.5) / 4) / Double(side) * 2
            let x = -(px - center.x) / scale, y = -(py - center.y) / scale, part = covers(x, y)
            if part.bowl || part.stem { sum += smooth(g * 0.62, g * 0.62 + 0.38, light(x, y, stem: part.stem)) }
        }
        let alpha = UInt8((sum / 16 * 255).rounded()), at = (row * side + column) * 4
        for c in 0..<3 { image.bitmapData![at + c] = 0 }   // 黑色，预乘后仍是 0
        image.bitmapData![at + 3] = alpha
    }
}
try image.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
