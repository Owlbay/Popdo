import Contracts
import Foundation
import SearchCommon

/// 一条别名对应一个应用副本，凭路径与包标识认；应用移走后记录还在，等用户重新关联（APP-04）。
struct AliasRecord: Codable, Hashable {
    var alias, path, name: String
    var bundleID: String?

    /// 原处换成了别的应用也算移走，别名不能跟过去。
    func matches(_ app: InstalledApp) -> Bool { [app.path, app.real].contains(path) && (bundleID == nil || bundleID == app.info.bundleID) }
}

/// 固定的一个应用副本，与别名同样凭路径与包标识认。
struct PinnedApp: Codable, Equatable {
    var path, name: String
    var bundleID: String?
    var pinnedAt = Date.now
    func matches(_ app: InstalledApp) -> Bool { [app.path, app.real].contains(path) && (bundleID == nil || bundleID == app.info.bundleID) }
}

/// `search.apps` 的偏好。写法只有一种：先读最新的，改一个字段，当场存。
struct AppsSettings: OpenCounting {
    static let aliasLimit = 32, pinLimit = 8
    /// 用户添加的应用文件夹，绝对路径；固定的三个不存。
    var folders: [String] = []
    var aliases: [AliasRecord] = []
    /// 从 Popdo 打开过的应用，用 `opens` 读写。后加的字段都得可选：加必填的，旧版存下的会整份读不出来，别名就没了。
    var openCounts: OpenCounts?
    var pinnedApps: LossyList<PinnedApp>?
    /// 固定的应用，照固定的先后。
    var pins: [PinnedApp] { get { pinnedApps?.items ?? [] } set { pinnedApps = newValue.isEmpty ? nil : LossyList(newValue) } }

    @MainActor static func load(_ preferences: (any Preferences)?) -> AppsSettings {
        (try? preferences?.load(AppsSettings.self) { _, _ in throw ActionError.stale }) ?? AppsSettings()
    }
}
