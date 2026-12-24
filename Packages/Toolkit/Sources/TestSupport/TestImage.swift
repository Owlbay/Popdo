import CoreGraphics

/// 测试位图：左半红、右半蓝，左上角 10×10 为绿，便于检查裁剪、上下颠倒与残留。
public enum TestImage {
    public static func make(width: Int = 200, height: Int = 100) -> CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ rect: CGRect) {
            c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1)); c.fill(rect)
        }
        fill(1, 0, 0, CGRect(x: 0, y: 0, width: width / 2, height: height))
        fill(0, 0, 1, CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        fill(0, 1, 0, CGRect(x: 0, y: height - 10, width: 10, height: 10))
        return c.makeImage()!
    }
    /// 返回 RGBA，(0,0) 为左上角。
    public static func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 4)
        out.withUnsafeMutableBytes { raw in
            let c = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
        }
        return out
    }
    /// 一块地方里出现过的颜色，各是 RGB。以左上角为原点，单位是像素。
    public static func colors(_ image: CGImage, in area: CGRect) -> Set<[UInt8]> {
        guard let part = image.cropping(to: area) else { return [] }
        var bytes = [UInt8](repeating: 0, count: part.width * part.height * 4)
        bytes.withUnsafeMutableBytes { raw in
            let c = CGContext(data: raw.baseAddress, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: part.width * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        }
        return Set(stride(from: 0, to: bytes.count, by: 4).map { Array(bytes[$0..<$0 + 3]) })
    }
}
