import DiskArbitration
import Foundation

/// 应用现在所在的位置能不能替换（规格第 5 节）。不能时「更新」改成「打开下载页」。有没有公钥由 `UpdateModel` 自己判断。
struct UpdatePlace: Sendable {
    /// 所在的磁盘卷。
    struct Volume: Equatable, Sendable {
        var isReadOnly = false, isDiskImage = false
        /// 能不能一步对调。不能的不替换：先删再拷，中途停下就没有应用了。
        var canSwap = true
    }
    /// 现有的压缩包都解到这个名字，别的名字多半是用户自己改的，不去动它。
    static let name = "Popdo.app"
    let app: URL
    /// 下载更新用的目录。从那里面打开的是换下来的旧包，不是装好的。
    let downloads: URL
    var volume: @Sendable (URL) -> Volume? = Volume.init(at:)

    var canReplace: Bool {
        // 应用的上一级和它自己都要能写：对调要写上一级，换下来的旧包以后还要删得掉。
        guard app.lastPathComponent == Self.name, !isStray, !app.pathComponents.contains("AppTranslocation"),
              (try? FileManager.default.attributesOfItem(atPath: app.path))?[.type] as? FileAttributeType == .typeDirectory,   // 链接不算，对调换走的会是链接
              access(app.deletingLastPathComponent().path, W_OK) == 0, access(app.path, W_OK) == 0, let volume = volume(app) else { return false }
        return !volume.isReadOnly && !volume.isDiskImage && volume.canSwap
    }
    /// 这一份是更新时放在临时位置的。它自己在用的时候不能清那些位置。
    var isStray: Bool {
        app.pathComponents.contains { $0.hasPrefix(UpdateDisk.copyPrefix) } || app.resolvingSymlinksInPath().path.hasPrefix(downloads.resolvingSymlinksInPath().path + "/")
    }
}

extension UpdatePlace.Volume {
    init?(at url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.volumeURLKey, .volumeIsReadOnlyKey, .volumeSupportsSwapRenamingKey]), let root = values.volume,
              let session = DASessionCreate(nil) else { return nil }
        // 网络卷没有这份描述，那也不是磁盘映像。
        let facts = DADiskCreateFromVolumePath(nil, session, root as CFURL).flatMap(DADiskCopyDescription) as? [CFString: Any]
        self.init(isReadOnly: values.volumeIsReadOnly ?? true, isDiskImage: facts?[kDADiskDescriptionDeviceModelKey] as? String == "Disk Image",
                  canSwap: values.volumeSupportsSwapRenaming ?? false)
    }
}
