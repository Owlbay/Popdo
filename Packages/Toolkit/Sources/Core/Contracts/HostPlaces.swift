import Foundation

/// 组件数据的三类，「权限与数据」页按它分别显示与清除。
public enum DataClass: String, Sendable, CaseIterable, Codable {
    /// 用户留下的内容。清除要确认。
    case content
    /// 能再生成（索引、分块、缩略图）。
    case cache
    /// 没录完的片段。任何「清除」都不碰它。
    case recovery
}
public struct DataDeclaration: Sendable, Equatable {
    public var kind: DataClass, title: String
    /// 组件开着时，「清除…」改为以 `.settings` 入口发起它（确认框、保留什么由组件定）。
    public var clear: ActionID?
    /// 只用于 `.recovery`：「恢复…」发起它。
    public var recover: ActionID?
    public init(kind: DataClass, title: String, clear: ActionID? = nil, recover: ActionID? = nil) {
        self.kind = kind; self.title = title; self.clear = clear; self.recover = recover
    }
}
/// 能力 `.dataFolder`。
@MainActor public protocol DataFolder: AnyObject {
    /// `Data/<组件编号>/<类>/`，按需创建，权限 0700。组件停用后抛 `.disabled`。
    func url(_ kind: DataClass) throws(ActionError) -> URL
}

public struct FilePick: Sendable {
    public enum Kind: Sendable {
        /// 参数是类型标识（UTI）。
        case file([String])
        case folder, application
    }
    public var kind: Kind, message: String?
    public init(kind: Kind, message: String? = nil) { self.kind = kind; self.message = message }
}
/// 能力 `.files`。图片仍用 `ImageFiles`。
@MainActor public protocol FileAccess: AnyObject {
    /// 用户取消抛 `.cancelled`；面板开着时 Task 被取消，收起并抛 `.cancelled`。
    func pick(_ request: FilePick) async throws(ActionError) -> FileRef
    /// 用户选好位置后，`write` 写到同卷的临时文件，成功再替换；取消或失败不留半成品、不破坏已有文件。
    /// - Parameter type: 类型标识（UTI）。
    /// - Parameter onChosen: 含义同 `ImageFiles.save`：用户选定位置、开始写之前通知一次。
    func save(suggestedName: String, type: String, onChosen: @escaping @MainActor () -> Void,
              write: @escaping @Sendable (URL) async throws -> Void) async throws(ActionError) -> FileRef
    /// 用默认应用打开。
    func open(_ file: URL) async throws(ActionError)
    /// 在访达中显示。
    func reveal(_ files: [URL])
    /// Quick Look。
    func preview(_ file: URL)
}

/// 设置里的一个去处。
public enum RevealTarget: Sendable, Equatable {
    /// 功能页；`anchor` 是页内的一块，`argument` 交给那一块的设置区（`SettingsContext.takeArgument()`）。
    case feature(PluginID, anchor: String? = nil, argument: String? = nil)
    /// 所属功能页里的这个组件行（「去开启」）。只定位，开启由用户自己点。
    case component(ComponentID)
    /// 「快捷键」页；或其中这个动作那一行。
    case shortcuts, shortcut(ActionID)
    /// 这个组件全部建议键的批量预检面板。
    case keyPreset(ComponentID)
    /// 没问过：走说明窗再请求；问过没给：打开系统设置对应面板。
    case permission(Permission)
    /// 「服务」页；`purpose` 用 `ServicePurpose` 的原始值。
    case services(purpose: String? = nil)
    /// 「服务」页，并直接开始添加一份给 `purpose` 用的服务。`kinds` 是可选的服务类型编号，空表示这个用途的全部类型。
    case addService(purpose: String, kinds: [String] = [])
    case running, general
}
/// 能力 `.reveal`。
@MainActor public protocol Revealing: AnyObject { func reveal(_ target: RevealTarget) }

extension Capability where Service == any DataFolder { public static var dataFolder: Self { Self("host.dataFolder") } }
extension Capability where Service == any FileAccess { public static var files: Self { Self("host.files") } }
extension Capability where Service == any Revealing { public static var reveal: Self { Self("host.reveal") } }
