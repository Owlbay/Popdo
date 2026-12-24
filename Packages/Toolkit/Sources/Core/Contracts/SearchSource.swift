import Foundation

/// 组件提供的一个搜索来源。写在清单 `sources` 里，读它不创建实例。
public struct SearchSourceDescriptor: Sendable, Identifiable, Equatable {
    /// "apps"、"files"，全应用唯一。
    public var id: String
    /// 占位文字与「正在查…」用：应用、文件。
    public var title: String
    /// 同一级别里的先后：命令 0、应用 10、文件 20。
    public var order: Int
    /// false：请求里带条件标签时不问它，直接算查完、零条。
    public var understandsTokens: Bool
    public init(id: String, title: String, order: Int, understandsTokens: Bool = false) {
        self.id = id; self.title = title; self.order = order; self.understandsTokens = understandsTokens
    }
}

/// 输入行里的一个条件标签。
public struct SearchToken: Hashable, Sendable {
    public var id: String
    /// 属于哪个来源。
    public var source: String
    public var title: String, symbol: String
    /// 来源自己认的值，如 `dir:合同`、`ext:pdf`。
    public var value: String
    public init(id: String, source: String, title: String, symbol: String, value: String) {
        self.id = id; self.source = source; self.title = title; self.symbol = symbol; self.value = value
    }
}
public struct SearchRequest: Sendable {
    /// 面板每打开一次换一个。
    public let session: UUID
    /// 已提成标签的部分不在里面。
    public let text: String
    public let tokens: [SearchToken]
    public init(session: UUID, text: String, tokens: [SearchToken] = []) { self.session = session; self.text = text; self.tokens = tokens }
}

/// 一条搜索结果。
public struct SearchResult: Identifiable, Sendable {
    public enum Icon: Sendable, Hashable {
        case symbol(String)
        /// 这个路径的图标，由面板只为可见行加载。
        case file(URL)
    }
    /// 行尾附件，画在快捷键后面。
    public enum Accessory: Sendable, Hashable {
        /// 日期、版本这类短字。
        case text(String)
        /// 图标，`name` 供旁白念。
        case symbol(String, name: String)
        /// 按钮，点了与回车一样执行默认动作，如「去开启」。
        case button(String)
        /// 描边小标签，如「正文」。
        case tag(String)
    }
    public struct Detail: Sendable, Hashable {
        public var label: String, value: String
        public init(label: String, value: String) { self.label = label; self.value = value }
    }
    /// 选中时右侧的预览栏：缩略图由面板按 `file` 加载，下面列 `details`。
    public struct Preview: Sendable, Hashable {
        public var file: URL?
        public var details: [Detail]
        public init(file: URL? = nil, details: [Detail] = []) { self.file = file; self.details = details }
    }
    public struct Action: Identifiable, Sendable {
        public enum Effect: Sendable {
            /// 执行。抛错时面板用 `failureTitle` 提示；`.cancelled` 不提示。
            case run(@MainActor @Sendable () async throws(ActionError) -> Void)
            /// 不执行代码，只把输入行改写成这段文字与这些标签，再重查（「只在这里搜索」）。
            case rewrite(text: String, tokens: [SearchToken])
        }
        /// 条目内唯一且稳定。刷新后按它找回选中的动作，不能随次序或文案变化。
        public var id: String
        public var title: String, symbol: String
        /// 面板里的按键，由面板分发。
        public var key: KeyCombo?
        /// 失败提示的标题；nil 用「没有完成」。
        public var failureTitle: String?
        /// 前面画一条分隔线，另起一组。写在第一个动作上不画。
        public var startsGroup: Bool
        /// 执行后面板不收起，做完照原词重查，结果就地看得见，如「固定」「去开启」。
        public var staysOpen: Bool
        public var effect: Effect
        public init(id: String, title: String, symbol: String, key: KeyCombo? = nil, failureTitle: String? = nil, startsGroup: Bool = false, staysOpen: Bool = false, effect: Effect) {
            self.id = id; self.title = title; self.symbol = symbol; self.key = key; self.failureTitle = failureTitle; self.startsGroup = startsGroup; self.staysOpen = staysOpen; self.effect = effect
        }
    }

    /// 来源内唯一且稳定。不同来源可以重名。
    public var id: String
    public var title: String
    public var icon: Icon
    /// 第二行小字。非 nil 时这一行画成双行。
    public var subtitle: String?
    /// 归属，如功能名。旁白总会念，行内只在重名时显示。
    public var origin: String
    /// 匹配级别 0 至 4，越小越靠前：完全相同、前缀、拼音首字母、包含、只有正文命中。跨来源先按它排，再按来源的 `order`。
    public var level: Int
    public var shortcut: String?
    public var accessories: [Accessory]
    /// 图标与名称画成灰色，仍可执行，如没有开启的功能。
    public var isDimmed: Bool
    /// 非 nil 时选得中但不能执行，底栏显示这句原因。
    public var unavailable: String?
    public var preview: Preview?
    /// 空格与 ⌘Y 用 Quick Look 打开的文件。
    public var quickLook: URL?
    /// 旁白逐条念的说明。
    public var details: [Detail]
    /// 第一个就是回车执行的默认动作。只有不能执行的条目才可以为空。
    public var actions: [Action]
    public init(id: String, title: String, icon: Icon, subtitle: String? = nil, origin: String, level: Int,
                shortcut: String? = nil, accessories: [Accessory] = [], isDimmed: Bool = false, unavailable: String? = nil,
                preview: Preview? = nil, quickLook: URL? = nil, details: [Detail] = [], actions: [Action]) {
        self.id = id; self.title = title; self.icon = icon; self.subtitle = subtitle; self.origin = origin; self.level = level
        self.shortcut = shortcut; self.accessories = accessories; self.isDimmed = isDimmed; self.unavailable = unavailable
        self.preview = preview; self.quickLook = quickLook; self.details = details; self.actions = actions
    }
}

/// 列表末尾的提示条：一句话、一个图标、至多一个按钮。
public struct SearchNotice: Identifiable, Sendable {
    public var id: String
    public var text: String, symbol: String
    public var button: SearchResult.Action?
    public init(id: String, text: String, symbol: String = "exclamationmark.triangle", button: SearchResult.Action? = nil) {
        self.id = id; self.text = text; self.symbol = symbol; self.button = button
    }
}
/// 输入行右侧的一个开关，如「正文」。
public struct SearchControl: Identifiable, Sendable {
    public var id: String
    public var title: String
    /// true 画成实心带勾，false 画成描边。
    public var isOn: Bool
    /// 来源改完自己的状态后返回，面板随即原词重查。
    public var toggle: @MainActor @Sendable () -> Void
    public init(id: String, title: String, isOn: Bool, toggle: @escaping @MainActor @Sendable () -> Void) {
        self.id = id; self.title = title; self.isOn = isOn; self.toggle = toggle
    }
}

/// 一个来源对一次请求的答复。每一批都是这个来源**目前的全部**结果，不是增量。
public struct SearchBatch: Sendable {
    public var items: [SearchResult]
    /// 仍然有效、只是排在后面没列进 `items` 的编号。列出过的行被晚到的挤出去时要写在这里，否则面板当它没了，不让执行。
    public var unlisted: Set<String>
    /// 这个来源对这次请求答完了。
    public var isFinal: Bool
    public var notices: [SearchNotice]
    public var controls: [SearchControl]
    /// 底栏左侧，如「正在查正文」。
    public var status: String?
    /// 没有结果时的按钮。
    public var emptyActions: [SearchResult.Action]
    /// 非 nil：这个来源这次查失败了，这一批就是终态。`items` 里是失败前已到手的结果，面板留着它们并给「重试」。
    public var failure: ActionError?
    public init(items: [SearchResult], unlisted: Set<String> = [], isFinal: Bool, notices: [SearchNotice] = [], controls: [SearchControl] = [],
                status: String? = nil, emptyActions: [SearchResult.Action] = [], failure: ActionError? = nil) {
        self.items = items; self.unlisted = unlisted; self.isFinal = isFinal; self.notices = notices; self.controls = controls
        self.status = status; self.emptyActions = emptyActions; self.failure = failure
    }
}

/// 清单写了 `sources` 的组件遵守它。查询不登记成会话：取消只靠返回的 Task，组件在 `shutdown()` 里取消并等待自己的查询。
@MainActor public protocol SearchProviding: Component {
    /// 当场或稍后、分批调用 `update`。返回值供换词、收起时取消。
    /// - Parameter source: 清单 `sources` 里的编号；一个组件有多个来源时据此区分。
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>?
    /// 把已经写完整的条件从文字里提成标签；没有可提的返回 nil。只做字符串解析，所以是静态的，不创建实例。
    nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)?
    /// 面板收起：丢掉缓存、关只读连接。
    func searchEnded(_ session: UUID)
}
extension SearchProviding {
    public nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? { nil }
    public func searchEnded(_ session: UUID) {}
}
