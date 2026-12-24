import Contracts
import Foundation

/// `search.files` 的偏好。写法只有一种：`edit` 里先读最新的，改一个字段，当场存，谁也不拿旧值整份覆盖。
public struct FilesSettings: Codable, Equatable, Sendable {
    /// 同时查正文。面板输入行的「正文」改的也是它。
    public var searchesContent = false
    public var excludes = ExcludeRule.defaults
    public var roots: [RootRecord] = []
    public init() {}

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
}
