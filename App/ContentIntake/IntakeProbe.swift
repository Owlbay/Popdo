import AppWords
import Contracts
import CoreServices
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 看清交来的一项是什么：只读文件属性、图片头与一张小缩略图。不枚举文件夹，不看旁边的文件。
enum IntakeProbe {
    /// 能当图片用的格式。Photoshop 文件解得开，但按其他文件给打开与预览（任务卡另注）。
    static let imageTypes = ImageDecoding.types.filter { !$0.conforms(to: photoshop) }
    private static let photoshop = UTType("com.adobe.photoshop-image")!
    /// 画板 BaseDrop：84×48 点，按两倍取。
    private static let box = CGSize(width: 168, height: 96)

    static func look(_ parcel: IntakeParcel) async -> Result<IntakeItem, IntakeFailure> { await look(parcel, facts: ServiceFile.facts) }
    /// - Parameter facts: 取文件属性，取不到是 nil。没下载的文件造不出来，测试换掉这一步。
    @concurrent static func look(_ parcel: IntakeParcel, facts: @Sendable (String) -> stat?) async -> Result<IntakeItem, IntakeFailure> {
        switch parcel {
        case .failure(let failure): return .failure(failure)
        case .text: return .failure(.noImage)
        case .image(let data, let name):
            guard let picture = CGImageSourceCreateWithData(data as CFData, nil).flatMap(picture) else { return .failure(.unreadable(name)) }
            return .success(IntakeItem(kind: .image, name: name, detail: picture.size, origin: .data(data), thumbnail: picture.thumbnail))
        case .file(let file): return look(file, facts)
        }
    }
    private static func look(_ file: FileRef, _ facts: (String) -> stat?) -> Result<IntakeItem, IntakeFailure> {
        let name = file.url.lastPathComponent
        guard FileManager.default.isReadableFile(atPath: file.url.path),
              let values = try? file.url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey, .isDirectoryKey]) else { return .failure(.unreadable(name)) }
        func item(_ kind: IntakeItem.Kind, _ detail: String?, _ thumbnail: CGImage? = nil) -> Result<IntakeItem, IntakeFailure> {
            .success(IntakeItem(kind: kind, name: name, detail: detail, origin: .file(file), thumbnail: thumbnail))
        }
        if values.isDirectory == true { return item(values.contentType?.conforms(to: .folder) == true ? .folder : .other, nil) }   // 算大小要走遍里面，不算
        // 服务菜单交来的还在云端：看一眼图片头就会触发下载。照搜索的规则，只给打开与预览。
        if file.grant == .service, let info = facts(file.url.path), ServiceFile.isRemote(info) { return item(.other, values.fileSize.map { Words.size($0) }) }
        let type = values.contentType
        if type?.conforms(to: .movie) == true { return item(.video, duration(of: file.url)) }
        if type?.conforms(to: .image) == true, type?.conforms(to: photoshop) != true,
           let picture = CGImageSourceCreateWithURL(file.url as CFURL, nil).flatMap(picture) { return item(.image, picture.size, picture.thumbnail) }
        return item(.other, values.fileSize.map { Words.size($0) })
    }

    private static func picture(_ source: CGImageSource) -> (size: String, thumbnail: CGImage?)? {
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = info[kCGImagePropertyPixelWidth] as? Int, var height = info[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
        if let orientation = info[kCGImagePropertyOrientation] as? Int, orientation > 4 { swap(&width, &height) }   // 5 至 8 是躺着存的
        let size = "\(width) × \(height)"
        guard !Task.isCancelled else { return (size, nil) }
        // 要填满格子，短的那边也得够；长图因此按长边要得多一些，封个顶。
        let longest = CGFloat(max(width, height)) * min(1, max(box.width / CGFloat(width), box.height / CGFloat(height)))
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longest.rounded(.up), 4096),
        ] as CFDictionary)
        return (size, thumbnail)
    }
    /// 问系统的索引。没索引过的问不到，那就不写：不为一行副文字加载整套媒体框架。
    private static func duration(of file: URL) -> String? {
        guard let seconds = MDItemCreateWithURL(nil, file as CFURL).flatMap({ MDItemCopyAttribute($0, kMDItemDurationSeconds) }) as? Double, seconds.isFinite, seconds >= 0 else { return nil }
        return clock(seconds)
    }
    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds), (hours, rest) = (total / 3600, String(format: "%02d:%02d", total / 60 % 60, total % 60))
        return hours > 0 ? "\(hours):\(rest)" : rest
    }
}
