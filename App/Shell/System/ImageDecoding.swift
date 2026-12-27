import AppWords
import Contracts
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 把外来图片重画成合成图，来源的元数据到此为止。
enum ImageDecoding {
    /// 系统能解码的图片格式。SVG 等 ImageIO 不认识的不列出，免得选中后才报错。
    static let types: [UTType] = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        .compactMap { UTType($0) }.filter { $0.conforms(to: .image) }

    /// 可在后台调用。
    static func decode(_ data: Data, owner: Owner) throws(ActionError) -> ImageRef {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let image = upright(source, info) else { throw .failed(.image, tr("打不开这张图片，文件可能已损坏")) }
        return try ImageRef(copying: image, scale: scale(info), owner: owner)
    }
    /// 相机照片常靠方向标记摆正。只有带标记时才走缩略图接口，其余原样解码，保证像素不变。
    private static func upright(_ source: CGImageSource, _ info: [CFString: Any]) -> CGImage? {
        guard let orientation = info[kCGImagePropertyOrientation] as? Int, orientation != 1,
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int
        else { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ] as CFDictionary)
    }
    /// 截图按 72 的整数倍写密度；照片的 300 之类与屏幕倍率无关，按 1 处理。
    private static func scale(_ info: [CFString: Any]) -> CGFloat {
        guard let dpi = info[kCGImagePropertyDPIWidth] as? Double else { return 1 }
        let scale = (dpi / 72).rounded()
        return (1...3).contains(scale) && abs(dpi / 72 - scale) < 0.02 ? scale : 1
    }
}
