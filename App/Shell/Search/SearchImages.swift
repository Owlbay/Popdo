import AppKit
import Observation
import QuickLookThumbnailing

/// 面板里的图标与缩略图。可见行要一个才取一个，缩略图只留选中的那一张；面板收起即全部丢掉。
@MainActor @Observable final class SearchImages {
    typealias Load = @MainActor (URL) async -> NSImage?
    private(set) var icons: [URL: NSImage] = [:]
    private(set) var thumbnail: (file: URL, image: NSImage)?
    @ObservationIgnored private var loading: [URL: Task<Void, Never>] = [:]
    @ObservationIgnored private var thumbnailing: Task<Void, Never>?
    private let icon: Load, preview: Load
    /// 全部取完、取消完时为真。
    var isIdle: Bool { loading.isEmpty && thumbnailing == nil }

    init(icon: @escaping Load = SearchImages.icon, preview: @escaping Load = SearchImages.thumbnail) { self.icon = icon; self.preview = preview }

    func needIcon(_ file: URL) {
        guard icons[file] == nil, loading[file] == nil else { return }
        loading[file] = Task { [icon] in
            let image = await icon(file)
            guard !Task.isCancelled else { return }
            loading[file] = nil; icons[file] = image
        }
    }
    /// 换成这个文件的缩略图；nil 即不要了。
    func needThumbnail(_ file: URL?) {
        thumbnailing?.cancel(); thumbnailing = nil
        if thumbnail?.file != file { thumbnail = nil }
        guard let file, thumbnail == nil else { return }
        thumbnailing = Task { [preview] in
            let image = await preview(file)
            guard !Task.isCancelled else { return }
            thumbnailing = nil; thumbnail = image.map { (file, $0) }
        }
    }
    func clear() {
        loading.values.forEach { $0.cancel() }
        loading = [:]; icons = [:]
        needThumbnail(nil)
    }

    /// 预览栏里放得下的大小，照画板 SearchFile 的一页纸。
    static let thumbnailSize = CGSize(width: 210, height: 164)
    private static func icon(_ file: URL) async -> NSImage? {
        // 断开的网络卷会让取图标卡住，所以不在主线程取；当场画成一张小图，不留着整套尺寸。
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            var frame = CGRect(x: 0, y: 0, width: 52, height: 52)
            return NSWorkspace.shared.icon(forFile: file.path).cgImage(forProposedRect: &frame, context: nil, hints: nil)
        }.value
        return image.map { NSImage(cgImage: $0, size: CGSize(width: 26, height: 26)) }
    }
    private static func thumbnail(_ file: URL) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(fileAt: file, size: thumbnailSize, scale: 2, representationTypes: .all)
        return await withTaskCancellationHandler {
            try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        } onCancel: { QLThumbnailGenerator.shared.cancel(request) }
    }
}
