import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 图片原件与缩略图文件。先写进 `tmp`，入库时改名就位。
struct Blobs {
    /// 预览栏 264 点的两倍。
    static let thumbnail = 528
    let folder: URL
    private let originals: URL, thumbs: URL, temporary: URL

    init(_ folder: URL) {
        self.folder = folder
        originals = folder.appending(path: "blobs"); thumbs = folder.appending(path: "thumbs"); temporary = folder.appending(path: "tmp")
    }
    /// 备好目录，清掉上次写到一半的文件。
    func prepare() throws(StoreError) {
        try Self.explain {
            try? FileManager.default.removeItem(at: temporary)
            for place in [folder, originals, thumbs, temporary] {
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            // 删除和到期应当意味着没了，备份里不另留一份。
            var folder = folder, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
    }
    /// 放图片的两个目录。
    var places: [URL] { [originals, thumbs] }
    /// 目录所在磁盘还能用多少字节，含系统可腾出的。读不到是 nil。
    var freeSpace: Int? {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // 外置盘不支持前一项，报 0，不能当成满了。
        return values?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? Int($0) : nil } ?? values?.volumeAvailableCapacity
    }

    // MARK: 写入

    /// 准备好、还没就位的一张图。
    struct Staged { let original: URL, thumb: URL, ext: String, width: Int, height: Int, bytes: Int }

    /// 解不开返回 nil：不是图片，跳过。
    func stage(_ image: PasteboardImage) throws(StoreError) -> Staged? {
        guard let source = CGImageSourceCreateWithData(image.data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0,
              let thumb = Self.thumbnail(of: source)
        else { return nil }
        let isTurned = (info[kCGImagePropertyOrientation] as? Int ?? 1) > 4   // 5 至 8 是横竖对调的
        var original = image.data, ext = ["public.png": "png", "public.jpeg": "jpg", "public.heic": "heic"][image.type]
        if ext == nil {
            // TIFF 不压缩，同一张图大两百倍。
            guard let png = Self.png(source) else { return nil }
            original = png; ext = "png"
        }
        let name = UUID().uuidString
        let staged = Staged(original: temporary.appending(path: name), thumb: temporary.appending(path: name + "-thumb"), ext: ext!,
                            width: isTurned ? height : width, height: isTurned ? width : height, bytes: original.count + thumb.count)
        do throws(StoreError) {
            try Self.explain {
                for (data, place) in [(original, staged.original), (thumb, staged.thumb)] {
                    try data.write(to: place)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: place.path)
                }
            }
        } catch { discard(staged); throw error }
        return staged
    }
    func discard(_ staged: Staged) { for file in [staged.original, staged.thumb] { try? FileManager.default.removeItem(at: file) } }
    func place(_ staged: Staged, as id: Int64) throws(StoreError) {
        remove(id)
        try Self.explain {
            try FileManager.default.moveItem(at: staged.original, to: originals.appending(path: "\(id).\(staged.ext)"))
            try FileManager.default.moveItem(at: staged.thumb, to: thumbs.appending(path: "\(id).jpg"))
        }
    }
    func remove(_ id: Int64) {
        for ext in ["png", "jpg", "heic"] { try? FileManager.default.removeItem(at: originals.appending(path: "\(id).\(ext)")) }
        try? FileManager.default.removeItem(at: thumbs.appending(path: "\(id).jpg"))
    }

    // MARK: 读取

    func original(_ id: Int64, _ ext: String) -> URL? {
        let file = originals.appending(path: "\(id).\(ext)")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
    func thumbnail(_ id: Int64, fitting pixels: Int) -> CGImage? {
        CGImageSourceCreateWithURL(thumbs.appending(path: "\(id).jpg") as CFURL, nil).flatMap { Self.scaled($0, to: pixels) }
    }

    private static func scaled(_ source: CGImageSource, to pixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }
    /// JPEG 没有透明，先铺白。
    private static func thumbnail(of source: CGImageSource) -> Data? {
        guard let image = scaled(source, to: thumbnail),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(area)
        context.draw(image, in: area)
        return context.makeImage().flatMap { encode($0, .jpeg, [kCGImageDestinationLossyCompressionQuality: 0.8]) }
    }
    private static func png(_ source: CGImageSource) -> Data? {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        // 只带上密度与方向，别的元数据不留。
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        return encode(image, .png, info.filter { [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight, kCGImagePropertyOrientation].contains($0.key) })
    }
    private static func encode(_ image: CGImage, _ type: UTType, _ options: [CFString: Any]) -> Data? {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, options as CFDictionary)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }
    private static func explain(_ work: () throws -> Void) throws(StoreError) {
        do { try work() } catch { throw (error as? CocoaError)?.code == .fileWriteOutOfSpace ? .full : .failed }
    }
}
