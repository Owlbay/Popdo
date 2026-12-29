import CoreGraphics
import Foundation

/// 把截图变成模型要的样子：白底黑字、去掉多余的边、拉成 384 见方。
enum FormulaPicture {
    static let side = 384
    /// 0…255 的灰度，从上到下逐行。整块一个颜色时没有东西可认，返回 nil。
    static func pixels(of image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        guard var gray = paint(width, height, { $0.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) }) else { return nil }
        // 按四边的多数定底色：左上角那一点可能正好压着字。
        let edge = (0..<width).flatMap { [gray[$0], gray[(height - 1) * width + $0]] } + (0..<height).flatMap { [gray[$0 * width], gray[$0 * width + width - 1]] }
        if edge.sorted()[edge.count / 2] < 128 { for i in gray.indices { gray[i] = 255 - gray[i] } }
        guard let low = gray.min().map(Int.init), let high = gray.max().map(Int.init), high - low >= 24 else { return nil }
        for i in gray.indices { gray[i] = UInt8((Int(gray[i]) - low) * 255 / (high - low)) }
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height { for x in 0..<width where gray[y * width + x] < 180 { left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y) } }
        guard right >= left else { return nil }
        // 留一圈白边。裁得太紧，短的公式拉大以后会被看成粗体；216 张里试过几种，这个最准。
        let margin = CGFloat(max(16, (bottom - top + 1) / 3)), inner = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1).insetBy(dx: -margin, dy: -margin)
        guard let provider = CGDataProvider(data: Data(gray) as CFData),
              let clean = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let sx = CGFloat(side) / inner.width, sy = CGFloat(side) / inner.height
        return paint(side, side) {
            $0.interpolationQuality = .high
            $0.draw(clean, in: CGRect(x: -inner.minX * sx, y: CGFloat(side) - (CGFloat(height) - inner.minY) * sy, width: CGFloat(width) * sx, height: CGFloat(height) * sy))
        }
    }
    private static func paint(_ width: Int, _ height: Int, _ body: (CGContext) -> Void) -> [UInt8]? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        body(context)
        context.flush()
        return Array(UnsafeRawBufferPointer(start: data, count: width * height))
    }
}
