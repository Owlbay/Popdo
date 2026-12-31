import Contracts
import Darwin
import Foundation
import ImageIO
import OCRCommon
import OCRVision
import SearchIndex
import UniformTypeIdentifiers

/// 只接受索引里已存在且已下载的普通图像。不跟随链接，不自动下载云端占位文件。
private func loadImage(_ path: String, from index: ReadOnlyIndex) throws -> ImageRef {
    let unavailable = ToolFailure("image_unavailable", "Use a downloaded image returned by search_files. Links and unindexed paths are not supported. For a new file, wait for Popdo to index it, then search again.")
    guard path.hasPrefix("/"), !path.utf8.contains(0), !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
          let inode = try index.fileID(at: path) else { throw unavailable }
    let supported: [UTType] = [.png, .jpeg, .heic, .tiff, .bmp, .webP]
    let unsupported = ToolFailure("invalid_image", "Use a valid PNG, JPEG, HEIC, TIFF, BMP or WebP image.")
    guard let suffix = UTType(filenameExtension: URL(fileURLWithPath: path).pathExtension), supported.contains(suffix) else { throw unsupported }
    var info = stat()
    guard lstat(path, &info) == 0, info.st_ino == inode, (info.st_mode & S_IFMT) == S_IFREG, (info.st_flags & UInt32(SF_DATALESS)) == 0 else { throw unavailable }
    let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
    guard fd >= 0 else { throw unavailable }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? handle.close() }
    let device = info.st_dev
    guard fstat(fd, &info) == 0, info.st_ino == inode, info.st_dev == device, (info.st_mode & S_IFMT) == S_IFREG else { throw unavailable }
    let limit = 32 * 1024 * 1024
    let tooLarge = ToolFailure("image_too_large", "Maximum image size is 32 MiB and 24 megapixels.")
    guard info.st_size <= limit else { throw tooLarge }
    guard let data = try handle.read(upToCount: limit + 1), data.count <= limit,
          let src = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(src),
          supported.contains(where: { $0.identifier == type as String }),
          let fields = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let width = fields[kCGImagePropertyPixelWidth] as? Int, let height = fields[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0 else { throw unsupported }
    guard width <= 24_000_000 / height, max(width, height) <= 32768 else { throw tooLarge }
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(width, height)]
    guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { throw unsupported }
    return try ImageRef(copying: image, scale: 1, owner: Ledger().host)
}

@MainActor func imageText(path: String, index: ReadOnlyIndex, paragraphs: Bool) async throws -> Object {
    let image = try loadImage(path, from: index)
    defer { image.release() }
    let reading: Recognition
    do { reading = try await recognizeLocalImage(image) }
    catch { throw ToolFailure("ocr_failed", "Local Vision recognition failed.") }
    let text = TextJoiner.text(reading.lines.filter { !$0.isCode }, paragraphs ? .mergeParagraphs : .keepLines)
    let maxLength = 32_000
    return ["text": String(text.prefix(maxLength)), "truncated": text.count > maxLength,
            "lineCount": reading.lines.count { !$0.isCode }, "onDevice": reading.isOnDevice,
            "engine": reading.engineVersion, "width": image.width, "height": image.height]
}
