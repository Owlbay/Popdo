import AppKit
import CoreImage
import CoreText

/// 用 CoreText 把字画成位图，给真的系统识别看。不开窗口、不要权限。
public enum TextPicture {
    public struct Line: Sendable {
        public var text: String, x: CGFloat, y: CGFloat
        /// - Parameter y: 行的上边，像素，自上而下。
        public init(_ text: String, x: CGFloat, y: CGFloat) { self.text = text; self.x = x; self.y = y }
    }
    public static func draw(width: Int, height: Int, _ lines: [Line], font: CTFont, ink: CGColor = .black, paper: CGColor = .white) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(paper)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for line in lines {
            let text = NSAttributedString(string: line.text, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink])
            context.textPosition = CGPoint(x: line.x, y: CGFloat(height) - line.y - CTFontGetAscent(font))
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        return context.makeImage()!
    }
    /// 从上往下一行接一行。
    public static func page(_ texts: [String], size: CGFloat = 26, width: Int = 1200) -> CGImage {
        let step = size * 1.7
        return draw(width: width, height: Int(step * CGFloat(texts.count) + 40), texts.enumerated().map { Line($1, x: 24, y: 20 + CGFloat($0) * step) }, font: mono(size))
    }
    /// 一个二维码，一格一个像素。深色的把黑白反过来。
    public static func code(_ text: String, isDark: Bool = false) -> CGImage? {
        guard var image = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8), "inputCorrectionLevel": "M"])?.outputImage else { return nil }
        if isDark { image = image.applyingFilter("CIColorInvert") }
        return CIContext().createCGImage(image, from: image.extent)
    }
    public static func mono(_ size: CGFloat) -> CTFont { CTFontCreateWithName("Menlo" as CFString, size, nil) }
    public static func system(_ size: CGFloat) -> CTFont { CTFontCreateUIFontForLanguage(.system, size, "zh-Hans" as CFString)! }
}
