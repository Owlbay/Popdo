import Foundation
import Words

/// 现成的、能添加成搜索目录的位置。选目录卡、设置里的「添加目录」、没有结果时的「没查」用同一份次序与名称。
/// 不碰磁盘：各处自己去问，把答回来的放进来；没答的先空着。
public struct ReadyPlaces: Sendable, Equatable {
    /// 整个个人文件夹。
    public static let home = URL.homeDirectory.path
    /// 网盘放在这里，一个一个文件夹。只读这一层的名称，不看每一个的属性，更不打开。
    public static let cloudStorage = home + "/Library/CloudStorage"
    /// 有没有 iCloud 云盘。
    public var hasCloud = false
    /// 各个网盘，绝对路径，已经排好。
    public private(set) var cloudDrives: [String] = []
    /// 插着的盘，绝对路径。
    public var volumes: [String] = []
    public init() {}

    /// - Parameter names: `cloudStorage` 这一层的名称。文件夹不存在、读不了是 nil，当作没有网盘。
    public mutating func setCloudDrives(_ names: [String]?) {
        let locale = Words.locale
        cloudDrives = (names ?? []).filter { !$0.hasPrefix(".") }.sorted { Words.compare($0, $1, locale: locale) == .orderedAscending }.map { "\(Self.cloudStorage)/\($0)" }
    }
    /// 整个个人文件夹、iCloud 云盘、网盘、外接盘。
    public var paths: [String] { [Self.home] + (hasCloud ? [FolderNames.cloud] : []) + cloudDrives + volumes }
    /// 列出来请用户挑时写的名称。网盘照磁盘上的名称写。存下的名称用 `FolderNames.savedTitle`。
    public static func title(of path: String) -> String { path == home ? tr("整个个人文件夹") : FolderNames.title(of: path) }
}
