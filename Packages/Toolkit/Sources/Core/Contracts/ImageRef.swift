import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers
import Words

/// 一位持有者手里的**一份**合成图。
///
/// 唯一的产生方式是「在一张全新位图上画一遍」，所以它结构上不可能携带图层、撤销记录、
/// 裁剪前的父图、识别文字或来源文件元数据（XFR-01、EDT-05）。
/// 它不能证明编辑器确实画了遮挡，那一点由 T16 的像素测试负责。
/// `cgImage()` 只供当场绘制或编码，不得另存：存下来账本就看不见了。
public final class ImageRef: Sendable {
    public let width: Int
    public let height: Int
    /// 每点像素数，决定复制和贴图的显示尺寸。
    public let scale: CGFloat
    private let hold: Hold
    private let pixels: Mutex<CGImage?>

    /// 共享同一份图像的多个引用，这个值相同。
    public var resource: UUID { hold.resource }
    public var pointSize: CGSize { CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale) }

    /// draw 的坐标系为像素、左上角为原点。可在后台线程调用。
    /// - Parameter cleanup: 随图一起清理的临时资源（长图分块），最后一位持有者释放后执行一次。
    public convenience init(width: Int, height: Int, scale: CGFloat, wideGamut: Bool = false, owner: Owner,
                            cleanup: @escaping @Sendable () throws -> Void = {},
                            draw: (CGContext) throws -> Void) throws(ActionError) {
        try owner.checkActive()
        guard width > 0, height > 0, scale > 0,
              let space = CGColorSpace(name: wideGamut ? CGColorSpace.displayP3 : CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw .failed(.image, tr("图像尺寸无效或内存不足")) }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        do { try draw(context) } catch let error as ActionError { throw error } catch { throw .failed(.image, tr("图像合成失败")) }
        guard let image = context.makeImage() else { throw .failed(.image, tr("图像合成失败")) }
        let hold = owner.ledger.hold(label: tr("图像 \(String(width))×\(String(height))"), bytes: image.bytesPerRow * height,
                                     for: owner, cleanup: cleanup)
        self.init(image: image, scale: scale, hold: hold)
    }

    /// 常用特例：把一张图（可只取一块像素区域，左上原点）重画成独立副本。
    public convenience init(copying source: CGImage, crop: CGRect? = nil, scale: CGFloat, owner: Owner) throws(ActionError) {
        let full = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        let area = (crop ?? full).integral.intersection(full)
        guard !area.isEmpty else { throw .failed(.image, tr("裁剪范围为空")) }
        try self.init(width: Int(area.width), height: Int(area.height), scale: scale,
                      wideGamut: source.colorSpace?.isWideGamutRGB ?? false, owner: owner) { context in
            context.interpolationQuality = .none
            context.drawTopLeft(source, in: full.offsetBy(dx: -area.minX, dy: -area.minY))
        }
    }
    private init(image: CGImage, scale: CGFloat, hold: Hold) {
        width = image.width; height = image.height; self.scale = scale
        self.hold = hold; pixels = Mutex(image)
    }

    /// 已释放时抛 `.stale`。
    public func cgImage() throws(ActionError) -> CGImage {
        guard let image = pixels.withLock({ $0 }) else { throw .stale }
        return image
    }
    /// 给接收方另开一份，不复制像素。通常由路由在交接时代劳。
    public func transferred(to owner: Owner) throws(ActionError) -> ImageRef {
        ImageRef(image: try cgImage(), scale: scale, hold: try hold.shared(with: owner))
    }
    /// 可重复调用。组件在 `shutdown()` 里必须显式调用，不能只清数组等 ARC：
    /// 视图或闭包里残留的强引用会让它一直占着。
    public func release() {
        pixels.withLock { $0 = nil }
        hold.release()
    }

    /// 复制与保存共用的唯一编码出口，除像素密度外不写任何属性。大图请放进 `Owner.run` 的 work。
    public func pngData() throws(ActionError) -> Data {
        let image = try cgImage(), data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw .failed(.image, tr("无法编码 PNG")) }
        let dpi = 72 * scale
        CGImageDestinationAddImage(out, image,
            [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw .failed(.image, tr("无法编码 PNG")) }
        return data as Data
    }
}

extension CGContext {
    /// 在左上角原点的坐标系里正向绘制图片。
    public func drawTopLeft(_ image: CGImage, in rect: CGRect) {
        saveGState()
        translateBy(x: rect.minX, y: rect.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(origin: .zero, size: rect.size))
        restoreGState()
    }
}
