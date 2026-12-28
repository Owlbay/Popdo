import Foundation

/// 全部稳定标识共用一个泛型。Tag 只用于区分类型，不参与编码。
/// 改名、本地化、换登记顺序都不改变它；不得从字符串前缀推断归属。
public struct Identifier<Tag>: RawRepresentable, Hashable, Comparable, Codable, Sendable,
    ExpressibleByStringLiteral, CodingKeyRepresentable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public var description: String { rawValue }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public enum CapabilityTag {}
public enum EntryTag {}
public enum ScopeTag {}
public typealias PluginID = Identifier<PluginManifest>
public typealias ComponentID = Identifier<ComponentManifest>
public typealias ActionID = Identifier<ActionDescriptor>
public typealias CapabilityID = Identifier<CapabilityTag>
/// 入口。开放集合：以后接快捷指令只加一个常量和一个适配器。
public typealias EntryID = Identifier<EntryTag>
/// 作用域。`.global` 之外的动作是界面内固定键，只供设置页展示。
public typealias ScopeID = Identifier<ScopeTag>

extension Identifier where Tag == ComponentManifest {
    /// 宿主自己（搜索、设置、退出）。没有开关，插件不得使用这个 ID。
    public static var host: Self { "host" }
}
extension Identifier where Tag == EntryTag {
    public static var menu: Self { "menu" }
    public static var search: Self { "search" }
    public static var hotkey: Self { "hotkey" }
    public static var selectionToolbar: Self { "selectionToolbar" }
    public static var editorToolbar: Self { "editorToolbar" }
    public static var pinMenu: Self { "pinMenu" }
    /// 贴图工具条上的铅笔：在贴图原处编辑，做完把图交还。
    public static var pinInline: Self { "pinInline" }
    /// 系统选词服务（外部入口）。
    public static var service: Self { "service" }
    /// 主动拖入或粘贴（外部入口）。
    public static var intake: Self { "intake" }
    /// 组件自己的结果窗或面板：OCR 校对窗、翻译面板、听写结果、录制结果窗、长截图完成窗、历史面板。
    public static var resultPanel: Self { "resultPanel" }
    /// 组件之间不带界面的调用（截图翻译先取识别行）。
    public static var pipeline: Self { "pipeline" }
    /// 设置区发起。只有宿主能用。
    public static var settings: Self { "settings" }
    /// 启动后、开启后的后台恢复。只有宿主能用。
    public static var resume: Self { "resume" }
    /// 截图收场：复制或保存成功之后，问谁要这张图。没有界面问它，动作因此不出现在工具栏和菜单里。
    public static var captured: Self { "captured" }
    /// 上面全部常量。清单 `surfaces` 只能写自己定义的入口，写了这里面的会在登记时被剔除（见 `Catalog`）。
    public static var reserved: Set<Self> {
        [.menu, .search, .hotkey, .selectionToolbar, .editorToolbar, .pinMenu, .pinInline, .service, .intake, .resultPanel, .pipeline, .settings, .resume, .captured]
    }
}
extension Identifier where Tag == ScopeTag {
    public static var global: Self { "global" }
    public static var selection: Self { "selection" }
    public static var canvas: Self { "canvas" }
    /// 有键盘焦点的贴图。
    public static var pin: Self { "pin" }
}

/// 一次触发一个编号，由入口适配器生成。一次调用至多产生一个会话，因此它同时就是会话编号。
public struct InvocationID: Hashable, Sendable {
    private let value = UUID()
    public init() {}
}
