import AppKit
import ExternalRequests

extension ProviderSupport {
    /// 模型接口用于翻译。T28 登记。
    public static let chatTranslation = ProviderSupport(.model, for: .translate, adapter: ChatCompletions(), sample: {
        .init(instruction: "译成简体中文，保留代码和数字，只输出译文", content: .text("Hello, world."), streams: true)   // 不译：发给模型的
    }) { reply throws(ExternalError) in
        guard reply.text.contains(where: { !$0.isWhitespace }) else { throw .badResponse }
        return ProviderVerdict(streams: reply.isStreamed)
    }
    /// 模型接口用于 OCR。T25 登记。答得出图里的数字才算看见了图：有的服务会悄悄丢掉图片照样回答。
    public static let chatVision = ProviderSupport(.model, for: .ocr, adapter: ChatCompletions(sendsImage: true), sample: {
        .init(instruction: "识别图中全部文字，只输出文字", content: .image(ProviderSample.png))   // 不译：发给模型的
    }) { reply throws(ExternalError) in
        ProviderVerdict(reply.text.filter { !$0.isWhitespace }.contains(ProviderSample.digits) ? .verified : .incompatible(.sampleUnread))
    }
}
/// 测试 OCR 用的合成图。PaddleOCR 等别的 OCR 适配器也用它。
public enum ProviderSample {
    public static let digits = "2468"
    public static let png: Data = {
        let width = 320, height = 120
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let text = NSAttributedString(string: "TAP \(digits)", attributes: [.font: NSFont.systemFont(ofSize: 52, weight: .semibold), .foregroundColor: NSColor.black])
        context.textPosition = CGPoint(x: 28, y: 42)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    }()
}
