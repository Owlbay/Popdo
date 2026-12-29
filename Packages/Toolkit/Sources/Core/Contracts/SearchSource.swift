import Foundation

/// 结果分成的四类。看起来是一个文件的文件夹（`.xcodeproj`、照片图库）归 `files`，`.app` 归 `apps`。
public enum SearchCategory: String, Sendable, CaseIterable { case commands, apps, folders, files }
/// 一类里一共有几条，含没列进 `items` 的。`isExact` 为假时至少有这么多，写成「200+」。
public struct SearchCount: Sendable, Hashable {
    public var value: Int
    public var isExact: Bool
    public init(value: Int, isExact: Bool) { self.value = value; self.isExact = isExact }
}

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
    /// 会给出哪几类结果，面板据此画类别、决定换类别时问不问它。空的不归类。
    public var categories: Set<SearchCategory>
    /// 来源声明：刚打开、「全部」里还没输入时，面板也问它。为真的要在 `search` 返回前给出最终一批，只看自己的偏好，不读用户的文件。
    /// 唯一例外是第一次探测系统搜索开没开：先当场给一批不算答完的，探测在后台做，有了答案再给最终一批。
    public var answersBlank: Bool
    /// 来源声明：不归类的行排在命令与应用后面、文件夹与文件前面，不写组名。有级别 0 的、而命令与应用都没有时，排到它们前面。
    /// 归了类的行照旧在自己那一组。
    public var leadsFiles: Bool
    public init(id: String, title: String, order: Int, understandsTokens: Bool = false, categories: Set<SearchCategory> = [], answersBlank: Bool = false, leadsFiles: Bool = false) {
        self.id = id; self.title = title; self.order = order; self.understandsTokens = understandsTokens; self.categories = categories
        self.answersBlank = answersBlank; self.leadsFiles = leadsFiles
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
    /// `nil`：不是位置标签。非 `nil`：是「所在文件夹」，内容从最外层到上一级；`[]` 表示它自己就是最外层，不是「没有位置」。
    /// 里面各个的 `trail` 一律 `nil`，要用第 i 段当位置时由面板补上前 i 段。
    public var trail: [SearchToken]?
    /// 后缀、种类、日期、大小为真。进入文件夹时只留下为真的。
    public var isFilter: Bool
    public init(id: String, source: String, title: String, symbol: String, value: String, trail: [SearchToken]? = nil, isFilter: Bool = false) {
        self.id = id; self.source = source; self.title = title; self.symbol = symbol; self.value = value
        self.trail = trail; self.isFilter = isFilter
    }
    /// 是不是同一处。只能用它比：编号每次随机、标题会变，`==` 对两次分别造出的同一处永远不等。
    public func isSamePlace(as other: SearchToken) -> Bool { source == other.source && value == other.value }
}
public struct SearchRequest: Sendable {
    /// 面板每打开一次换一个。
    public let session: UUID
    /// 已提成标签的部分不在里面。
    public let text: String
    /// 至多一个位置标签（`trail` 非 `nil`），新的替换旧的。
    public let tokens: [SearchToken]
    /// 只要这一类；`nil` 时看 `scope`。
    public let category: SearchCategory?
    /// 一次要几类时写是哪几类，这时 `category` 是 `nil`。两个都是 `nil` 才是「全部」。
    public let scope: Set<SearchCategory>?
    /// 是不是「全部」。
    public var isAll: Bool { category == nil && scope == nil }
    public init(session: UUID, text: String, tokens: [SearchToken] = [], category: SearchCategory? = nil, scope: Set<SearchCategory>? = nil) {
        self.session = session; self.text = text; self.tokens = tokens; self.category = category; self.scope = scope
    }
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
            /// 改动磁盘上的东西。做完留在面板里，写出结果并给「撤销」；取消经 Task，抛错同 `run`。
            case change(@MainActor @Sendable () async throws(ActionError) -> SearchOutcome)
            /// 下一层动作，展开时才取，如「打开方式」。
            case submenu(@MainActor @Sendable () async throws(ActionError) -> [Action])
            /// 在动作层里就地改一段文字，如「改名」。
            case edit(SearchEdit)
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
        /// 非 nil 时代替 `symbol` 画，如「打开方式」里的应用图标。
        public var icon: Icon?
        /// 画成红字。
        public var isDestructive: Bool
        /// `key` 只在动作层里有效，在列表里按不执行，如 ⌘⌫。
        public var needsLayer: Bool
        /// 非 nil 时先在动作层里用这句话再确认一次。
        public var confirmation: String?
        /// 会打开别的窗口（选文件夹、选应用、分享）：那个窗口还在时，面板不因失去键盘收起；面板拿回键盘后照常。
        public var opensWindow: Bool
        public var effect: Effect
        /// 来源填：这一项正选着，如筛选里的「图片」。面板在前面画勾。
        public var isOn: Bool
        /// 来源填：做的时候系统可能接连弹几个授权窗。只用于这种动作。面板等动作返回才算做完，中间拿回键盘也不算；
        /// 期间不因授权窗拿走键盘而收起，用户自己点走、换到别的应用仍照常收起。
        /// 与 `opensWindow` 不同：那个一拿回键盘就算窗口关了。
        public var asksSystem: Bool
        /// 改动磁盘的（`.change`、`.edit`）做的时候底栏写的整句，如「正在移动」；nil 写「正在处理」。面板不拿 `title` 去拼。
        public var progressTitle: String?
        public init(id: String, title: String, symbol: String, key: KeyCombo? = nil, failureTitle: String? = nil, startsGroup: Bool = false, staysOpen: Bool = false,
                    icon: Icon? = nil, isDestructive: Bool = false, needsLayer: Bool = false, confirmation: String? = nil, opensWindow: Bool = false, effect: Effect,
                    isOn: Bool = false, asksSystem: Bool = false, progressTitle: String? = nil) {
            self.id = id; self.title = title; self.symbol = symbol; self.key = key; self.failureTitle = failureTitle; self.startsGroup = startsGroup; self.staysOpen = staysOpen
            self.icon = icon; self.isDestructive = isDestructive; self.needsLayer = needsLayer; self.confirmation = confirmation; self.opensWindow = opensWindow; self.effect = effect
            self.isOn = isOn; self.asksSystem = asksSystem; self.progressTitle = progressTitle
        }
    }

    /// 来源内唯一且稳定。不同来源可以重名。
    public var id: String
    public var title: String
    public var icon: Icon
    /// 第二行小字。非 nil 时这一行画成双行。
    public var subtitle: String?
    /// 来源填：第二行放不下时省略末尾，留住开头，如短语的内容。为假时省略开头，如文件的路径。
    public var subtitleKeepsStart: Bool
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
    /// 归哪一类。nil 时用来源声明里唯一的那一类；声明了几类又没给的，不归类。
    public var category: SearchCategory?
    /// 拖出去的文件。
    public var dragFile: URL?
    /// 内容还在云端，没下载：不取缩略图，行尾画云朵。
    public var isRemote: Bool
    /// 非 nil 就能进入：进入后的位置标签，`trail` 不能是 nil。
    public var enter: SearchToken?
    /// 不在当前这一层，在更深处。组内先按它排，再按级别。
    public var isDeeper: Bool
    /// 执行、预览、拖出之前问一次还是不是原来那一个；返回不通过的原因，nil 是通过。
    public var verify: (@MainActor @Sendable () async -> String?)?
    /// 来源填：所在文件夹的位置标签，`trail` 不能是 nil；已在最外层的不填。动作改写到这里时，面板去了以后选中原来那一行。
    public var container: SearchToken?
    /// 来源填：不是正常命中，是猜的，如打错字时。面板放到最后「可能是」一组；命令与应用有正常命中时不画。
    public var isGuess: Bool
    /// 来源填：固定的时间，nil 是没固定。刚打开时面板把非 nil 的归到「固定」一组，照它从早到晚排。
    public var pinnedAt: Date?
    public init(id: String, title: String, icon: Icon, subtitle: String? = nil, origin: String, level: Int,
                shortcut: String? = nil, accessories: [Accessory] = [], isDimmed: Bool = false, unavailable: String? = nil,
                preview: Preview? = nil, quickLook: URL? = nil, details: [Detail] = [], actions: [Action],
                category: SearchCategory? = nil, dragFile: URL? = nil, isRemote: Bool = false, enter: SearchToken? = nil, isDeeper: Bool = false,
                verify: (@MainActor @Sendable () async -> String?)? = nil,
                container: SearchToken? = nil, isGuess: Bool = false, pinnedAt: Date? = nil, subtitleKeepsStart: Bool = false) {
        self.id = id; self.title = title; self.icon = icon; self.subtitle = subtitle; self.origin = origin; self.level = level
        self.shortcut = shortcut; self.accessories = accessories; self.isDimmed = isDimmed; self.unavailable = unavailable
        self.preview = preview; self.quickLook = quickLook; self.details = details; self.actions = actions
        self.category = category; self.dragFile = dragFile; self.isRemote = isRemote; self.enter = enter; self.isDeeper = isDeeper; self.verify = verify
        self.container = container; self.isGuess = isGuess; self.pinnedAt = pinnedAt; self.subtitleKeepsStart = subtitleKeepsStart
    }
}

/// 改动做完的结果。
public struct SearchOutcome: Sendable {
    /// 底栏写的一句，如「已移到废纸篓」。
    public var text: String
    /// 原来那一行还能用：原件没动，如「复制到…」。为假时那一行标「已处理」，不能再打开。
    public var keepsRow: Bool
    /// nil 是不能撤销。放不回去就抛错，说明它现在在哪。
    public var undo: (@MainActor @Sendable () async throws(ActionError) -> Void)?
    public init(text: String, keepsRow: Bool = false, undo: (@MainActor @Sendable () async throws(ActionError) -> Void)? = nil) { self.text = text; self.keepsRow = keepsRow; self.undo = undo }
}
/// 就地改一段文字。次序：`validate` 通过，`confirm` 有话就再问一次，然后 `commit`。
public struct SearchEdit: Sendable {
    public let text: String
    /// 一开始选中 `text` 的哪一段，如后缀前的部分。
    public let selection: Range<String.Index>
    /// 提交按钮写什么；nil 用动作的名称。
    public let button: String?
    /// 返回不能提交的原因；nil 是可以。
    public var validate: @MainActor @Sendable (String) async -> String?
    /// 返回提交前要再问的那句话；nil 是不用问。
    public var confirm: @MainActor @Sendable (String) -> String?
    public var commit: @MainActor @Sendable (String) async throws(ActionError) -> SearchOutcome
    /// - Parameter selection: `text` 自己的下标；nil 是全选。
    public init(text: String, selection: Range<String.Index>? = nil, button: String? = nil, validate: @escaping @MainActor @Sendable (String) async -> String? = { _ in nil },
                confirm: @escaping @MainActor @Sendable (String) -> String? = { _ in nil }, commit: @escaping @MainActor @Sendable (String) async throws(ActionError) -> SearchOutcome) {
        self.text = text; self.selection = selection ?? text.startIndex..<text.endIndex; self.button = button; self.validate = validate; self.confirm = confirm; self.commit = commit
    }
}

/// 提示条：一句话、一个图标、至多一个按钮。写了 `options` 或 `moreButtons` 的画成一张卡。
public struct SearchNotice: Identifiable, Sendable {
    public var id: String
    public var text: String, symbol: String
    public var button: SearchResult.Action?
    /// 放在哪一组；nil 放在列表末尾。
    public var category: SearchCategory?
    /// 卡里的勾选项。
    public var options: [SearchControl]
    /// 排在 `button` 后面的按钮。
    public var moreButtons: [SearchResult.Action]
    public init(id: String, text: String, symbol: String = "exclamationmark.triangle", button: SearchResult.Action? = nil,
                category: SearchCategory? = nil, options: [SearchControl] = [], moreButtons: [SearchResult.Action] = []) {
        self.id = id; self.text = text; self.symbol = symbol; self.button = button
        self.category = category; self.options = options; self.moreButtons = moreButtons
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
    /// 来源填：画在名称前的图标，如「筛选」的漏斗。nil 只画名称。
    public var symbol: String?
    /// 来源填：非 nil 时点它展开这一层动作，不调用 `toggle`。面板每次展开时才取。
    public var menu: (@MainActor @Sendable () -> [SearchResult.Action])?
    public init(id: String, title: String, isOn: Bool, toggle: @escaping @MainActor @Sendable () -> Void,
                symbol: String? = nil, menu: (@MainActor @Sendable () -> [SearchResult.Action])? = nil) {
        self.id = id; self.title = title; self.isOn = isOn; self.toggle = toggle; self.symbol = symbol; self.menu = menu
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
    /// 各类一共几条，组末一行用。没写的类别，面板只知道列出来的这些。
    public var counts: [SearchCategory: SearchCount]
    /// 没有结果时写什么。不要放进 `notices`：有提示条，面板就不算「没有结果」。
    public var emptyText: String?
    /// 换成真实路径后的位置标签。面板拿它替换现在那个，不重问。
    public var place: SearchToken?
    /// 来源填：自己一条也没有、别的来源有时，面板在它那一组（`category`）画成一行小字，可带按钮。不算结果，不能选中。
    public var missNotice: SearchNotice?
    public init(items: [SearchResult], unlisted: Set<String> = [], isFinal: Bool, notices: [SearchNotice] = [], controls: [SearchControl] = [],
                status: String? = nil, emptyActions: [SearchResult.Action] = [], failure: ActionError? = nil,
                counts: [SearchCategory: SearchCount] = [:], emptyText: String? = nil, place: SearchToken? = nil, missNotice: SearchNotice? = nil) {
        self.items = items; self.unlisted = unlisted; self.isFinal = isFinal; self.notices = notices; self.controls = controls
        self.status = status; self.emptyActions = emptyActions; self.failure = failure
        self.counts = counts; self.emptyText = emptyText; self.place = place; self.missNotice = missNotice
    }
}

/// 清单写了 `sources` 的组件遵守它。查询不登记成会话：取消只靠返回的 Task，组件在 `shutdown()` 里取消并等待自己的查询。
@MainActor public protocol SearchProviding: Component {
    /// 当场或稍后、分批调用 `update`。返回值供换词、收起时取消。
    /// - Parameter source: 清单 `sources` 里的编号；一个组件有多个来源时据此区分。
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>?
    /// 把已经写完整的条件从文字里提成标签；没有可提的返回 nil。只做字符串解析，所以是静态的，不创建实例。
    nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)?
    /// 同上，多知道现在的位置标签，逐字打路径时才接得下去。默认当作没有位置，调用上面那个。
    /// 答复里有位置标签就替换 `place`；只吃掉文字、位置不变的（单独一个 `/`），把 `place` 原样放回 `tokens`，`tokens` 是空的等于没有可提的。
    nonisolated static func lift(_ source: String, _ text: String, at place: SearchToken?) -> (tokens: [SearchToken], rest: String)?
    /// 只看这一个文件的标签。不收文件的来源用默认实现，返回 nil。只由地址拼出标签，不看磁盘，所以同样是静态的，不创建实例。
    nonisolated static func token(_ source: String, for file: URL) -> SearchToken?
    /// 面板收起：丢掉缓存、关只读连接。
    func searchEnded(_ session: UUID)
}
extension SearchProviding {
    public nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? { nil }
    public nonisolated static func lift(_ source: String, _ text: String, at place: SearchToken?) -> (tokens: [SearchToken], rest: String)? { lift(source, text) }
    public nonisolated static func token(_ source: String, for file: URL) -> SearchToken? { nil }
    public func searchEnded(_ session: UUID) {}
}
