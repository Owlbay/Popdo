import Contracts
import Foundation

/// `search.files` 的偏好。写法只有一种：`edit` 里先读最新的，改一个字段，当场存，谁也不拿旧值整份覆盖。
public struct FilesSettings: OpenCounting, Sendable {
    /// 同时查正文。面板输入行的「正文」改的也是它。
    public var searchesContent = false
    public var excludes = ExcludeRule.defaults
    public var roots: [RootRecord] = []
    /// 后加的字段都得可选：加必填的，旧版存下的会整份读不出来，用户的目录清单就成了空的。
    /// 存编号，不直接存 `Group`：以后表里少了一组，也不能让整份读不出来。
    private var cacheGroupsOff: [String]?
    /// 浏览时改过排法的文件夹，值为真的按时间。没改过的不在里面。
    private var sortedByTime: [String: Bool]?
    private var onlyThisLevel: Bool?
    private var declinesFolders: Bool?
    private var terminalPath: String?
    /// 从 Popdo 打开过的文件与文件夹，用 `opens` 读写。
    public var openCounts: OpenCounts?
    private var pinnedFiles: LossyList<PinnedFile>?
    public init() {}

    /// 固定的文件与文件夹，照固定的先后。
    public static let pinLimit = 8
    public var pins: [PinnedFile] { get { pinnedFiles?.items ?? [] } set { pinnedFiles = newValue.isEmpty ? nil : LossyList(newValue) } }
    /// 在 Popdo 里改名、移动了：存着的位置跟着改，它里面的也一起。
    /// - Parameter path: 新的完整路径。
    /// - Returns: 改了的那几条固定，新编号对原来的编号。
    @discardableResult public mutating func follow(from old: VolumeSpot, to new: VolumeSpot, path: String) -> [String: String] {
        let moved = pins.map { $0.place.followed(from: old, to: new, path: path) }, taken = Set(moved.compactMap { $0?.id })
        if taken.isEmpty { return [:] }
        let renamed = Dictionary(zip(pins, moved).compactMap { pin, place in place.map { ($0.id, pin.id) } }, uniquingKeysWith: { first, _ in first })
        pins = zip(pins, moved).compactMap { pin, place in
            guard let place else { return taken.contains(pin.id) ? nil : pin }   // 新位置上原来记着的那个早就不在了
            var pin = pin
            pin.place = place
            return pin
        }
        return renamed
    }

    /// 浏览这个文件夹时按不按时间排。「下载」默认按，其他默认按名称。
    public func sortsByTime(_ folder: String) -> Bool { sortedByTime?[folder] ?? Self.isDownloads(folder) }
    public mutating func sort(_ folder: String, byTime isOn: Bool) {
        var all = sortedByTime ?? [:]
        all[folder] = isOn == Self.isDownloads(folder) ? nil : isOn
        sortedByTime = all.isEmpty ? nil : all
    }
    private static func isDownloads(_ folder: String) -> Bool { folder == URL.homeDirectory.path + "/Downloads" }
    /// 在文件夹里找时不列更深的。
    public var staysOnLevel: Bool { get { onlyThisLevel ?? false } set { onlyThisLevel = newValue ? true : nil } }
    /// 首次选目录时点了「不用」。
    public var hasDeclinedFolders: Bool { get { declinesFolders ?? false } set { declinesFolders = newValue ? true : nil } }

    /// 「在终端打开」用哪个应用；nil 是系统「终端」。
    public var terminal: URL? { get { terminalPath.map { URL(filePath: $0) } } set { terminalPath = newValue?.path } }

    /// 关掉的内置规则组。
    public var offCacheGroups: Set<CacheRule.Group> {
        get { Set((cacheGroupsOff ?? []).compactMap(CacheRule.Group.init)) }
        set {
            let ids = (cacheGroupsOff ?? []).filter { CacheRule.Group(rawValue: $0) == nil } + newValue.map(\.rawValue)
            cacheGroupsOff = ids.isEmpty ? nil : ids.sorted()
        }
    }

    /// 没存过、读不出来都是默认值。
    @MainActor public static func load(_ preferences: (any Preferences)?) -> FilesSettings {
        (try? preferences?.load(FilesSettings.self) { _, _ in throw ActionError.stale }) ?? FilesSettings()
    }
    /// 返回改后的。没有变化就不写。
    @MainActor @discardableResult public static func edit(_ preferences: any Preferences, _ change: (inout FilesSettings) -> Void) throws(ActionError) -> FilesSettings {
        let old = load(preferences)
        var new = old
        change(&new)
        if new != old { try preferences.save(new) }
        return new
    }
}
/// 一串后加的记录。其中一条读不出来只丢那一条，不连累同一份偏好里的别的。
public struct LossyList<Item: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var items: [Item]
    public init(_ items: [Item]) { self.items = items }
    private struct One: Decodable { let item: Item?; init(from decoder: any Decoder) throws { item = try? Item(from: decoder) } }
    public init(from decoder: any Decoder) throws { items = ((try? decoder.singleValueContainer().decode([One].self)) ?? []).compactMap(\.item) }
    public func encode(to encoder: any Encoder) throws { var box = encoder.singleValueContainer(); try box.encode(items) }
}
/// 在哪个卷的什么位置。写法同 `RootRecord` 的 `volume`、`relative`。
public struct VolumeSpot: Hashable, Sendable {
    public var volume: String, relative: String
    public init(volume: String, relative: String) { self.volume = volume; self.relative = relative }
}
/// 用户指定过的一个文件或文件夹。认位置，不认文件号：很多应用存盘时会换掉原文件。
public struct SavedPlace: Codable, Hashable, Identifiable, Sendable {
    public var volume: String, relative: String
    /// 上次的完整路径，换了挂载点就不对了：只用于显示，执行前先找现在的。
    public var path: String
    public var name: String
    public var id: String { "\(volume)/\(relative)" }
    public var spot: VolumeSpot { VolumeSpot(volume: volume, relative: relative) }
    public init(_ spot: VolumeSpot, path: String, name: String? = nil) {
        volume = spot.volume; relative = spot.relative; self.path = path; self.name = name ?? FolderNames.steps(path).last?.title ?? path
    }
    /// `old` 移到了 `new`：它自己或它里面的跟着改，不相干的是 nil。
    func followed(from old: VolumeSpot, to new: VolumeSpot, path: String) -> SavedPlace? {
        guard volume == old.volume, relative == old.relative || relative.hasPrefix(old.relative + "/") else { return nil }
        let rest = String(relative.dropFirst(old.relative.count))
        return SavedPlace(VolumeSpot(volume: new.volume, relative: new.relative + rest), path: path + rest, name: rest.isEmpty ? nil : name)
    }
}
public struct PinnedFile: Codable, Equatable, Identifiable, Sendable {
    public var place: SavedPlace
    /// 看起来是一个文件的文件夹不算，指向文件夹的链接算。
    public var isFolder: Bool
    public var pinnedAt: Date
    public var id: String { place.id }
    public init(place: SavedPlace, isFolder: Bool, pinnedAt: Date = .now) { self.place = place; self.isFolder = isFolder; self.pinnedAt = pinnedAt }
}
/// 用户添加的一个目录。位置认「卷加相对路径」，换了挂载点也找得到，同名的另一块盘不会顶替（FIL-06）。
public struct RootRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// 显示名，添加时取目录名。
    public var title: String
    /// 添加时的绝对路径，只用于显示和「重新选择…」。
    public var path: String
    /// 卷 UUID；没有的网络卷用挂载来源。
    public var volume: String
    /// 相对卷根，不带开头的斜杠。
    public var relative: String
    public var isPaused: Bool
    public init(id: UUID = UUID(), title: String, path: String, volume: String, relative: String, isPaused: Bool = false) {
        self.id = id; self.title = title; self.path = path; self.volume = volume; self.relative = relative; self.isPaused = isPaused
    }
}

/// 面板与命令跳到设置里「目录」一组时用的去处。
public enum FilesReveal {
    public static let anchor = "folders", add = "add"
    public static let folders = RevealTarget.feature("search", anchor: anchor)
    /// 到了直接弹「添加目录」。
    public static let addFolder = RevealTarget.feature("search", anchor: anchor, argument: add)
    /// 「不查找」一组。
    public static let rulesAnchor = "excludes"
    public static let rules = RevealTarget.feature("search", anchor: rulesAnchor)
}
