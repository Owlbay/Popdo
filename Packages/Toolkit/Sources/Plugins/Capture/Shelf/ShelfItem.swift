import Contracts
import CoreGraphics
import Foundation
import Words

/// 架子上的一张图。刚到时拿着像素，编码完只留 PNG 字节和一张小图。
@MainActor final class ShelfItem: Identifiable {
    nonisolated let id = UUID()
    /// 同一份图又来一次时凭它认。
    let resource: UUID
    let width: Int, height: Int, scale: CGFloat
    let arrivedAt: Date
    /// 不带扩展名，与别的图不重名。保存面板的默认名也用它。
    let fileName: String
    /// 移出后为 nil。
    private(set) var thumbnail: ShelfThumbnail?

    /// 越大越新。
    var order: Int
    private(set) var image: ImageRef?
    private(set) var png: Data?
    /// 上一次没编成。像素留着，要用时再试。
    var failure: ActionError?
    private var holds: [Hold]

    init(_ image: ImageRef, _ thumbnail: ShelfThumbnail, order: Int, arrivedAt: Date, fileName: String, owner: Owner) {
        resource = image.resource; width = image.width; height = image.height; scale = image.scale
        self.image = image; self.thumbnail = thumbnail; self.order = order; self.arrivedAt = arrivedAt; self.fileName = fileName
        holds = [owner.ledger.hold(label: tr("拖放架的缩略图"), bytes: thumbnail.picture.bytesPerRow * thumbnail.picture.height, for: owner)]
    }
    /// 换成字节，放掉像素。
    func keep(_ data: Data, for owner: Owner) {
        png = data
        holds.append(owner.ledger.hold(label: tr("拖放架的图片"), bytes: data.count, for: owner))
        image?.release(); image = nil
    }
    func release() {
        image?.release(); image = nil
        png = nil; thumbnail = nil
        holds.forEach { $0.release() }; holds = []
    }
}

/// 另存的一份小图，两倍精度，不占着原图。
struct ShelfThumbnail: Sendable {
    static let limit = CGSize(width: 168, height: 112)
    let picture: CGImage
    /// 显示多大，单位是点。
    let size: CGSize
    /// 只取了顶部一段，底边要画渐隐。
    let isLong: Bool

    init(_ image: ImageRef) throws(ActionError) {
        var source = try image.cgImage()
        // 高超过宽的三倍时，整张放进去只剩一条细线，改取顶上与外框同比例的一段。
        isLong = source.height > source.width * 3
        if isLong {
            let top = CGRect(x: 0, y: 0, width: source.width, height: max(1, Int(CGFloat(source.width) * Self.limit.height / Self.limit.width)))
            source = source.cropping(to: top) ?? source
        }
        let natural = CGSize(width: CGFloat(source.width) / image.scale, height: CGFloat(source.height) / image.scale)
        let factor = min(1, Self.limit.width / natural.width, Self.limit.height / natural.height)
        size = CGSize(width: natural.width * factor, height: natural.height * factor)
        let width = max(1, min(source.width, Int((size.width * 2).rounded()))), height = max(1, min(source.height, Int((size.height * 2).rounded())))
        guard let space = CGColorSpace(name: source.colorSpace?.isWideGamutRGB == true ? CGColorSpace.displayP3 : CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw .failed(.image, tr("图片读不出来")) }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let picture = context.makeImage() else { throw .failed(.image, tr("图片读不出来")) }
        self.picture = picture
    }
}
