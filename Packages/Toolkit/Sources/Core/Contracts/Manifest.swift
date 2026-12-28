import Foundation
import Words

/// 契约版本。清单声明的版本不一致时拒绝登记并说明原因。
public let contractVersion = 1

/// 第一级：插件。单组件与多组件插件同一格式。
public struct PluginManifest: Sendable {
    public var id: PluginID
    public var title: String
    public var symbol: String
    /// 菜单、设置中的先后。
    public var order: Int
    public var contract: Int
    public var components: [ComponentManifest]
    /// 其他界面语言里的名称，只供搜索。
    public var searchNames = SearchNames()

    public init(id: PluginID, title: String, symbol: String = "puzzlepiece", order: Int = 100,
                contract: Int = contractVersion, components: [ComponentManifest]) {
        self.id = id; self.title = title; self.symbol = symbol
        self.order = order; self.contract = contract; self.components = components
    }
    public init(id: PluginID, title: Name, symbol: String = "puzzlepiece", order: Int = 100,
                contract: Int = contractVersion, components: [ComponentManifest]) {
        self.init(id: id, title: title.text, symbol: symbol, order: order, contract: contract, components: components)
        searchNames = SearchNames(title)
    }
}

/// 第二级：组件。纯数据，读取它不会创建任何业务实例。
public struct ComponentManifest: Sendable, Identifiable {
    public var id: ComponentID
    public var title: String
    public var summary: String
    public var enabledByDefault: Bool
    public var actions: [ActionDescriptor]
    /// 可选搭配。能领到的服务 = 各动作 requires 的并集 + optional，其余一律领不到。
    public var optional: Set<CapabilityID>
    /// 启用后向别的动作提供的能力记号，如 "ocr.text"。多个组件可提供同一个（任一引擎）。
    public var provides: Set<CapabilityID>
    /// 权限 → 给用户看的用途说明。
    public var permissions: [Permission: String]
    /// 后台活动说明；nil 表示空闲时无任何活动。
    public var background: String?
    /// 本组件保存的数据说明，供「清数据」列明范围。
    public var storedData: [String]
    public var settingsVersion: Int
    /// 组件自己的图标；空则用插件的图标。
    public var symbol: String
    /// 只给自己用的入口面（吸附松手、准备条）。本组件凭它们经交接取动作、发起动作。只能写自己定义的入口，
    /// 契约里已有的常量（`EntryID.reserved`）写了也会在登记时被剔除。
    public var surfaces: [EntryID]
    /// 插件公共部分：没有自己的开关，同插件任一普通组件开着它就可用。
    public var isShared: Bool
    /// 启动后、开启后由宿主以 `.resume` 入口发起的本组件动作；该动作的 `entries` 须含 `.resume`。
    public var resume: ActionID?
    /// 数据分类。空而 `storedData` 非空时，整个数据目录算 `.content`。
    public var data: [DataDeclaration]
    /// 固定按键页上各作用域的界面名；没写的退回组件标题。
    public var scopeTitles: [ScopeID: String]
    /// 缺了只少一部分功能的权限，不算「需要处理」。用途说明仍写在 `permissions` 里。
    public var optionalPermissions: Set<Permission>
    /// 本组件提供的搜索来源；非空时组件类型须遵守 `SearchProviding`。
    public var sources: [SearchSourceDescriptor]
    /// 其他界面语言里的名称，只供搜索。
    public var searchNames = SearchNames()

    public init(id: ComponentID, title: String, summary: String = "", enabledByDefault: Bool,
                actions: [ActionDescriptor], optional: Set<CapabilityID> = [],
                provides: Set<CapabilityID> = [], permissions: [Permission: String] = [:],
                background: String? = nil, storedData: [String] = [], settingsVersion: Int = 1, symbol: String = "",
                surfaces: [EntryID] = [], isShared: Bool = false, resume: ActionID? = nil,
                data: [DataDeclaration] = [], scopeTitles: [ScopeID: String] = [:],
                optionalPermissions: Set<Permission> = [], sources: [SearchSourceDescriptor] = []) {
        self.id = id; self.title = title; self.summary = summary; self.enabledByDefault = enabledByDefault
        self.actions = actions; self.optional = optional; self.provides = provides
        self.permissions = permissions; self.background = background
        self.storedData = storedData; self.settingsVersion = settingsVersion; self.symbol = symbol
        self.surfaces = surfaces; self.isShared = isShared; self.resume = resume
        self.data = data; self.scopeTitles = scopeTitles
        self.optionalPermissions = optionalPermissions; self.sources = sources
    }
    public init(id: ComponentID, title: Name, summary: String = "", enabledByDefault: Bool,
                actions: [ActionDescriptor], optional: Set<CapabilityID> = [],
                provides: Set<CapabilityID> = [], permissions: [Permission: String] = [:],
                background: String? = nil, storedData: [String] = [], settingsVersion: Int = 1, symbol: String = "",
                surfaces: [EntryID] = [], isShared: Bool = false, resume: ActionID? = nil,
                data: [DataDeclaration] = [], scopeTitles: [ScopeID: String] = [:],
                optionalPermissions: Set<Permission> = [], sources: [SearchSourceDescriptor] = []) {
        self.init(id: id, title: title.text, summary: summary, enabledByDefault: enabledByDefault, actions: actions, optional: optional,
                  provides: provides, permissions: permissions, background: background, storedData: storedData, settingsVersion: settingsVersion, symbol: symbol,
                  surfaces: surfaces, isShared: isShared, resume: resume, data: data, scopeTitles: scopeTitles,
                  optionalPermissions: optionalPermissions, sources: sources)
        searchNames = SearchNames(title)
    }

    public var declaredCapabilities: Set<CapabilityID> {
        actions.reduce(into: optional) { $0.formUnion($1.requires) }
    }
}

public enum Permission: String, Sendable, CaseIterable {
    case screenCapture, microphone, speechRecognition, accessibility
}

/// 动作描述（CTL-01）。归属由它所在的 ComponentManifest 决定，不从名称推断。
public struct ActionDescriptor: Sendable, Identifiable {
    /// 动作与实例、会话的关系。
    public enum Role: Sendable, Equatable {
        /// 需要时创建实例。
        case start
        /// 只在实例已存在时可用，如「显示隐藏的贴图」。不会为它创建实例。
        case whileLive
        /// 作用于本组件当前会话，如「停止录制」。由宿主按会话编号转交。
        case control(SessionControl)
    }
    /// 同一动作已有会话时再次触发：另起一个、回到已有界面、结束已有会话。
    public enum Repeat: Sendable { case startAnother, reveal, finish }
    public enum Trigger: Sendable { case press, hold }
    public enum Effect: Sendable {
        case readsClipboard, writesClipboard, writesFile, capturesScreen
        case recordsAudio, sendsNetwork, controlsOtherApp
        /// 只拿位置、不拿像素。接收方先显示实时预览并写明「当前遮挡和标注不会应用到实时画面」（CAP-05）。
        case startsLiveCapture
    }
    /// 在工具栏里的位置。首层还是「更多」、先后顺序都由动作自己声明，工具栏不认识具体动作。
    public struct Placement: Sendable, Equatable {
        public enum Tier: Int, Sendable { case primary, more }
        /// 标注工具在工具栏里自成一段，工具栏据此画分隔线。
        public enum Group: Sendable { case markup, other }
        public var tier: Tier, order: Int
        public var group: Group
        /// 只供菜单分段：同一组件的动作收进子菜单时，`section` 不同的之间画分隔线。工具栏不看它。
        public var section: Int
        public init(_ tier: Tier, _ order: Int, _ group: Group = .other, section: Int = 0) {
            self.tier = tier; self.order = order; self.group = group; self.section = section
        }
    }

    public var id: ActionID
    /// 含义发生不兼容变化时递增。
    public var version: Int
    /// 明确声明可兼容的旧 ID，热键偏好据此迁移。
    public var formerIDs: [ActionID]
    public var title: String
    public var aliases: [String]
    public var symbol: String
    /// 含 `.empty` 表示可以从菜单直接发起。
    public var accepts: Set<Content.Kind>
    public var produces: Set<Content.Kind>
    /// true：屏幕位置是输入的一部分（实时采集、排窗），执行前由路由复核目标。
    /// false：带来的位置只是摆放提示，失效也不影响执行。
    public var usesTarget: Bool
    /// true：结果跟随源内容，源版本一变就作废（OCR、译文）。false：交接完成即独立（贴图、编辑）。
    public var followsSource: Bool
    public var entries: Set<EntryID>
    public var scope: ScopeID
    public var role: Role
    /// 支持的触发方式；含 `.hold` 时松开等于对同一编号发 `.finish`。
    public var triggers: Set<Trigger>
    /// 必需能力：宿主服务，或任一已启用组件提供的记号。
    public var requires: Set<CapabilityID>
    /// 执行前必须授予的权限，由路由解释并请求。可选权限（录屏时的麦克风）不写在这里。
    public var permissions: [Permission]
    public var onRepeat: Repeat
    /// 运行期间宿主可以代发的控制；非空即持续动作，出现在「活动任务」。
    public var controls: Set<SessionControl>
    public var effects: Set<Effect>
    public var placement: Placement
    /// 仅为建议，宿主不会自动注册。scope 非全局时它就是固定键本身。
    public var suggestedKey: KeyCombo?
    /// 只对界面内固定键有意义：是否列在「固定按键」页。不列出的仍会拦住全局绑定。
    public var isListed = true
    /// 只对界面内固定键有意义：同一界面里写着同一个代号的几个键并成一行，用第一个的标题。没写的按标题相同并。
    public var keyGroup: String?
    /// 失败提示的标题；nil 用「没有完成」。
    public var failureTitle: String?
    /// 在某个入口里换一个叫法（交入列表的「作为原文翻译」、系统服务的「翻译所选文字」）；没写的用 `title`。
    public var entryTitles: [EntryID: String]
    /// 两种触发都支持时，新绑定默认按住。
    public var prefersHold: Bool
    /// 从选区工具栏交接给它之后选区不收场，结果以附属卡留在选区里。这样的动作须 `followsSource: true`。
    public var staysInSelection: Bool
    /// 接手后由它显示这张图，来源随即收起，屏幕上不留两张一样的（钉住）。只用于交接完成即独立的动作，即 `followsSource: false`。
    public var replacesSource: Bool
    /// 开关类动作：它等于本组件某条 `Activity.control` 时，菜单里这一行打勾。暂停、取消这类不要写。
    public var isToggle: Bool
    /// 其他界面语言里的名称与别名，只供搜索。不能放进 `aliases`：那里的字会写成、念成「也叫…」。
    public var searchNames = SearchNames()

    public init(id: ActionID, version: Int = 1, formerIDs: [ActionID] = [], title: String,
                aliases: [String] = [], symbol: String = "bolt",
                accepts: Set<Content.Kind> = [.empty], produces: Set<Content.Kind> = [.empty],
                usesTarget: Bool = false, followsSource: Bool = false,
                entries: Set<EntryID> = [.menu, .search, .hotkey], scope: ScopeID = .global,
                role: Role = .start, triggers: Set<Trigger> = [.press],
                requires: Set<CapabilityID> = [], permissions: [Permission] = [],
                onRepeat: Repeat = .startAnother, controls: Set<SessionControl> = [],
                effects: Set<Effect> = [], placement: Placement = .init(.more, 100),
                suggestedKey: KeyCombo? = nil,
                failureTitle: String? = nil, entryTitles: [EntryID: String] = [:],
                prefersHold: Bool = false, staysInSelection: Bool = false, replacesSource: Bool = false, isToggle: Bool = false) {
        self.id = id; self.version = version; self.formerIDs = formerIDs
        self.title = title; self.aliases = aliases; self.symbol = symbol
        self.accepts = accepts; self.produces = produces
        self.usesTarget = usesTarget; self.followsSource = followsSource
        self.entries = entries; self.scope = scope; self.role = role; self.triggers = triggers
        self.requires = requires; self.permissions = permissions
        self.onRepeat = onRepeat; self.controls = controls
        self.effects = effects; self.placement = placement; self.suggestedKey = suggestedKey
        self.failureTitle = failureTitle; self.entryTitles = entryTitles
        self.prefersHold = prefersHold; self.staysInSelection = staysInSelection; self.replacesSource = replacesSource; self.isToggle = isToggle
    }
    /// - Parameter aliases: 与名称相同的不算。几个动作的中文别名一样、英文不一样时，把名称也写在里面，翻译表里就各有一条。
    public init(id: ActionID, version: Int = 1, formerIDs: [ActionID] = [], title: Name,
                aliases: Synonyms? = nil, symbol: String = "bolt",
                accepts: Set<Content.Kind> = [.empty], produces: Set<Content.Kind> = [.empty],
                usesTarget: Bool = false, followsSource: Bool = false,
                entries: Set<EntryID> = [.menu, .search, .hotkey], scope: ScopeID = .global,
                role: Role = .start, triggers: Set<Trigger> = [.press],
                requires: Set<CapabilityID> = [], permissions: [Permission] = [],
                onRepeat: Repeat = .startAnother, controls: Set<SessionControl> = [],
                effects: Set<Effect> = [], placement: Placement = .init(.more, 100),
                suggestedKey: KeyCombo? = nil,
                failureTitle: String? = nil, entryTitles: [EntryID: String] = [:],
                prefersHold: Bool = false, staysInSelection: Bool = false, replacesSource: Bool = false, isToggle: Bool = false) {
        self.init(id: id, version: version, formerIDs: formerIDs, title: title.text, aliases: aliases?.words.filter { $0 != title.text } ?? [], symbol: symbol,
                  accepts: accepts, produces: produces, usesTarget: usesTarget, followsSource: followsSource,
                  entries: entries, scope: scope, role: role, triggers: triggers, requires: requires, permissions: permissions,
                  onRepeat: onRepeat, controls: controls, effects: effects, placement: placement, suggestedKey: suggestedKey,
                  failureTitle: failureTitle, entryTitles: entryTitles, prefersHold: prefersHold, staysInSelection: staysInSelection, replacesSource: replacesSource, isToggle: isToggle)
        searchNames = SearchNames(title, aliases)
    }

    /// 界面内固定按键，例如「复制 · 截图选区 · 回车」。只展示，不经路由执行；声明的次序就是列出的次序。
    public static func fixedKey(_ id: ActionID, _ title: String, in scope: ScopeID, _ key: KeyCombo, isListed: Bool = true, aliases: [String] = [], group: String? = nil) -> Self {
        var action = Self(id: id, title: title, aliases: aliases, entries: [], scope: scope, suggestedKey: key)
        action.isListed = isListed; action.keyGroup = group
        return action
    }
}

public struct KeyCombo: Hashable, Codable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Codable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let command = Self(rawValue: 1)
        public static let option = Self(rawValue: 2)
        public static let control = Self(rawValue: 4)
        public static let shift = Self(rawValue: 8)
    }
    /// 系统虚拟键码，与键盘布局无关；显示文字见 `KeyCombo+Text.swift`。
    public var keyCode: UInt16
    public var modifiers: Modifiers
    public init(_ keyCode: UInt16, _ modifiers: Modifiers = []) {
        self.keyCode = keyCode; self.modifiers = modifiers
    }
}
