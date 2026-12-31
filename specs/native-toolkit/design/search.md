# 搜索实现设计（T19、T20、T21）

供 T19、T20、T21 的实现者共同遵守。需求以 [spec.md](../spec.md) 为准，界面以[界面规格](../../interface/spec.md)第 9 节和画板 BaseSearch*、SearchFile、BaseSettingsSearch、BaseFolder*、BaseAlias、BaseAppFolders 为准，写法沿用[截图那一套的设计](../design.md)（下称「总设计」）。本文只定代码怎么分、接口长什么样、数据怎么存。与规格冲突时停下来问。文中的 Swift 声明都**未编译**，签名以落地后的源码为准。

分类、逐层浏览、筛选写法、文件与应用的操作、内置过滤规则由[搜索规格](../../search-navigation/spec.md)（下称「搜索规格」）后加，本文已照现状改过；那边写清楚的这里不重复，只说代码在哪、与原设计差在哪。选目录卡、固定、筛选、文件夹别名、容错、算数与网页等由[搜索补充](../../search-extras/spec.md)（下称「搜索补充」）再加，同样处理。

**核实状态**（2026-12-24，macOS 27.3，Apple M5 Max，Swift 6.4.4，部署目标 15.0。探针都是没有界面的命令行程序，放在本机临时目录，不入库）

| 事项 | 结果 |
|---|---|
| 这台机器的 Spotlight | `mdutil -s /` 显示索引与搜索已关闭，正好当「系统检索不可用」的环境 |
| Spotlight 关着时的表现 | `MDItemCreate` 对存在的路径返回 nil；`MDQueryExecute` 返回成功、0 条；`NSMetadataQuery` 0.05 秒就报收集完成、0 条。**没有任何错误信号**，所以「不可用」只能靠探针判断 |
| `MDQuerySetDispatchQueue`、`NSMetadataQuery.operationQueue` | 头文件：10.6、10.9 起。`kMDItemTextContent` 标注为只写，能进谓词、读不出内容 |
| 拼音：`applyingTransform(.toLatin)` | 整词转写能分辨部分多音字（重庆 → chong qing），单字转写不能（重 → zhong）；「银行」两种都错成 yin xing。10 万个含汉字的名称整词转写 3.5 秒，纯 ASCII 名称先判断后跳过只要 2.5 毫秒 |
| 应用目录枚举 | `/System/Applications` 65 个 9 毫秒，`/Applications` 35 个 3 毫秒；读 65 个应用的包信息 38 毫秒。Safari 在 `/Applications/Safari.app` 就看得到 |
| 本地化名称 | 命令行探针里 `localizedNameKey` 给的是英文名（进程没有中文本地化）。工程的 `developmentRegion` 是 zh-Hans；用同样设置的探针程序试过，给的是中文名（计算器、实用工具）。应用本身里待真机确认 |
| FSEvents | `FileEvents + UseExtendedData + WatchRoot` 每条事件带路径与文件号；停掉监听后的离线改动能用 `sinceWhen` 补回，并以 `HistoryDone` 收尾；根目录改名收到 `RootChanged` |
| FSEvents 的盲区 | 整个目录移走只有目录自己的两条改名事件，子项没有事件；离线期间「在目录里新建文件、再把目录改名」只报旧路径。结论：事件只当「这个目录该重看了」，不当操作记录 |
| `FSEventStreamCreateRelativeToDevice` | 在数据卷上可用，事件路径相对卷根、不带开头的斜杠。相对路径要用 `realpath(3)` 算：`resolvingSymlinksInPath` 会把 `/private/tmp` 变成 `/tmp`，实测因此一条事件也收不到 |
| 系统 SQLite | 3.54.0，带 FTS5（含 trigram 分词），`THREADSAFE=2` |
| SQLite 顺序扫描（`instr` 匹配名称、全拼、首字母，按级别排序取 200 条） | 10 万行：中位 8 至 11 毫秒，库 18 MiB（约 195 字节一行）。100 万行：中位 79 至 108 毫秒，库 190 MiB。合成数据，只说明量级 |
| `SF_DATALESS`、`volumeUUIDStringKey`、`NSWorkspace.OpenConfiguration.createsNewApplicationInstance` | 头文件里都有 |
| 真实打开应用、访达定位、Quick Look、文件夹授权弹窗、Spotlight 开着时的查询、M1 8 GB 上的速度 | **未测**，会弹窗或要别的环境，列在第 16 节 |

## 1. 全貌

先走一遍例子：用户在面板里输入 `合同/报价 ext:pdf -草稿`，回车打开第一条。

```mermaid
sequenceDiagram
    participant P as 搜索面板（宿主）
    participant R as CommandRouter
    participant F as FilesComponent（T20）
    participant I as DirectoryIndex（T21）
    participant S as Spotlight
    P->>P: 把「合同/」「ext:pdf 」提成条件标签，文字剩「报价 -草稿」
    P->>R: search("files", 第 7 号请求)
    R->>F: 首次才创建实例；search(请求, update)
    par 独立索引
        F->>I: query（后台，可取消）
        I-->>F: 命中、被隐藏的根、可能过期的根
    and 系统检索
        F->>S: 范围 = 个人目录加已添加目录
        S-->>F: 分批到达，或探针说「这里没有系统索引」
    end
    F->>P: update(批次)：按路径合并，标出级别与「正文」
    Note over P: 请求号过期的批次不收；选中行不被抢
    P->>F: 回车 → 先调这一行的 verify
    F->>P: 复核：文件还在原处、还是原来那个、所在根仍可查
    Note over P: 不通过：面板留着，这一行变灰并写原因，词还在
    P->>F: 通过：收起面板，执行动作「打开」
```

规则七条，后面都是它们的展开：

1. **来源就是组件的一种能力**。组件在清单里声明「我是一个来源」，面板经命令中心问它；实例在第一次查询时才创建。组件之间互不认识，文件组件也不导入独立索引。
2. **一次查询 = 一个请求号**。来源只管把「目前的全部结果」交回去；过期与否由面板按请求号判断，停用与否由 `Owner` 判断，来源不自己记「上一次」。
3. **用户的决定存在偏好里，能重新算出来的存在数据目录里**。目录清单、暂停、不查找规则、别名是偏好；索引是缓存，清掉后照偏好重建。
4. **索引只做一件事：把「待核对目录」队列做空**。首次扫描、文件事件、补漏、重建、移动都是往队列里放目录。队列落盘，所以暂停、崩溃、重启都从原处接着做。
5. **目录的状态是算出来的**：`显示状态 = f(卷在不在, 根目录能不能读, 用户暂停, 系统暂缓, 队列空不空)`，不保存「之前是什么状态」。
6. **执行前复核，失效就停**：执行、预览、拖出之前，面板都先调这一行的 `verify` 重新看一眼对象，不对就留在面板里报失效，绝不换成同名的另一个。复核在收起面板之前做。
7. **浏览只读磁盘，不读索引**：进了一个文件夹，这一层一律现读，读到的不落库、不监听；更深的才问索引或系统搜索，两路都没有时当场往下找。

## 2. 目标划分与依赖方向

```mermaid
flowchart TD
    App["App（面板、设置窗、登记）"] --> Apps[SearchApps]
    App --> Files[SearchFiles]
    App --> Index[SearchIndex]
    Apps --> Common[SearchCommon]
    Files --> Common
    Index --> Common
    Common --> Contracts
    Common --> Look
    Index -.实现.-> FI["FileIndex 协议（在 SearchCommon）"]
    Files -.只认.-> FI
```

| 目标 | 目录 | 卡 | 内容 |
|---|---|---|---|
| `SearchCommon` | `Plugins/Search/Common` | T19 建，T20 加 | 名称键与匹配级别、查询语法、不查找规则、内置的开发缓存规则、打开次数、已连接的卷、`FileIndex` 协议与钥匙、`FilesSettings`、不查找的编辑控件 |
| `SearchApps` | `Plugins/Search/Apps` | T19 | 组件 `search.apps`：应用目录、别名、打开与定位，设置里的两扇面板 |
| `SearchFiles` | `Plugins/Search/Files` | T20 | 组件 `search.files`：Spotlight 来源、两路合并、条件标签、正文开关、文件动作，当场读文件夹与往下找，「同时查正文」「终端应用」「不查找」几处设置 |
| `SearchIndex` | `Plugins/Search/Index` | T21 | **不是组件**，是文件组件的内部能力：SQLite 存储、扫描与核对、文件事件、卷，设置里的「目录」一组与添加面板 |

- 独立索引做成「能力」而不是组件。理由：规格把它定为文件组件的设置项（第 1 节层级表），而 T21 晚于 T20，文件组件又不能导入它（MOD-06）。做法是 `SearchCommon` 定义 `FileIndex` 协议和钥匙 `.fileIndex`，`SearchIndex` 实现，`App/Composition/Search/Index+Registration.swift` 登记，文件组件在清单的 `optional` 里声明。没登记时领取抛 `.missing`，文件组件只剩 Spotlight 一路，不改代码。
- `Package.swift` 的写法：`component("SearchCommon", path: "Search/Common", services: ["Look"])`，其余三个 `services: ["SearchCommon", "Look"]`。`DependencyTests` 现有规则已放行「同插件的 Common」，不用改。
- 去掉 `SearchIndex`：删目录、登记文件和 `Package.swift` 里的行，其余不动。去掉 `SearchApps` 或 `SearchFiles` 同理。T07 复查时各做一遍。
- 两个组件都不依赖 `Selection`、`StillCapture`，不声明任何 `Permission`。文件夹访问不在四种权限之内，被拒时在目录行上说明，不进「权限与数据」页的权限组。

```text
Packages/Toolkit/Sources/Plugins/Search/
├─ Common/   Names.swift  FileQuery.swift  FileType+Known.swift  ExcludeRule.swift  CacheRules.swift  FilesSettings.swift  OpenCounts.swift
│            FileIndex.swift  Volumes.swift  ExcludeEditor.swift
├─ Apps/     AppsComponent.swift  AppCatalog.swift  AppFolders.swift  AppsSettings.swift  AppLauncher.swift
│            Settings/{AppsSection, AliasSheet, AppFoldersSheet, AppsSettingsModel}.swift
├─ Files/    FilesComponent.swift  FileSource.swift  FileActions.swift  FolderListing.swift  Spotlight.swift  SystemSpotlight.swift  Merge.swift  FileRows.swift
│            Settings/{FilesSection, ExcludeSection, CachesSheet, CacheRuleText, FolderAliasSheet, FilesSettingsModel}.swift
└─ Index/    DirectoryIndex.swift  IndexStore.swift  IndexReader.swift  Schema.swift  Database.swift  FileTree.swift  ChangeFeed.swift
             StopFlag.swift  IdleIndex.swift  Settings/{FoldersSection, AddFolderSheet, FoldersModel}.swift
Packages/Toolkit/Tests/{SearchCommon,SearchApps,SearchFiles,SearchIndex,SearchFlow}Tests/
App/Composition/Search/{Apps,Files,Index}+Registration.swift
```

## 3. 对外契约

### 来源怎么由组件提供（要框架做，见第 15 节 N1）

现在 `SearchSource`、`SearchItem`、`SearchOutcome` 在 `App/Shell/Search`，包里的组件够不着。定下的做法：**声明进 Contracts，路径走命令中心**。契约里的条目类型叫 `SearchResult`，不与 App 现有的 `SearchItem` 重名；App 那两个类型由 F11 在面板换用契约类型后删掉。

下面是摘要。全部声明（含每个结构体的 `public init`）在[框架扩展设计](framework.md)附录 A 的 `SearchSource.swift`，是 F01 落地时的样子。后来只加字段、不改旧的：分类、位置标签、复核、改磁盘的动作等见搜索规格第 9 节，全部以源码 `Core/Contracts/SearchSource.swift` 为准。其中与本文关系最大的：

| 新增 | 做什么 |
|---|---|
| `SearchSourceDescriptor.categories`、`SearchRequest.category`、`SearchResult.category` | 面板据此分组、定模式（由[搜索模式](../../search-modes/spec.md)改，原为画类别）；来源据此只查那一类 |
| `SearchRequest.scope`、`isAll` | 一个模式含几类时，`category` 是 `nil`，`scope` 写是哪几类，如「文件」含文件夹时的 `[.folders, .files]`。两个都是 `nil` 才是「全部」，来源用 `isAll` 判断，不能只看 `category`。出自[搜索模式](../../search-modes/spec.md)第 7 节 |
| `SearchSourceDescriptor.leadsFiles`、`SearchResult.subtitleKeepsStart` | 不归类的来源，整组排在命令与应用后面、「打开网址」与文件夹、文件前面；第二行放不下时省略末尾，不省略开头。都默认 `false`，面板不认来源的编号。出自[常用短语](../../phrases/spec.md)第 3 节 |
| `SearchToken.trail`、`isFilter` | 位置标签：走到了哪个文件夹；进入时只留筛选 |
| `SearchResult.enter`、`isDeeper`、`verify`、`dragFile` | 能不能进去；在不在这一层；执行前复核；拖出 |
| `SearchBatch.counts`、`emptyText`、`place` | 组末一行的数字；没有结果时写什么；换成真实路径后的位置 |
| `Action.Effect` 的 `.change`、`.submenu`、`.edit` | 改磁盘并能撤销；下一层动作；就地改名 |
| `SearchSourceDescriptor.answersBlank`、`SearchResult.pinnedAt`、`isGuess`、`container` | 刚打开时也问它；「固定」「可能是」两组；看所在的文件夹（⌘↑）。出自搜索补充第 8 节，下三行同 |
| `Action.isOn`、`asksSystem` | 前面画勾；做的时候系统会弹授权窗，面板不因失去键盘收起 |
| `SearchControl.symbol`、`menu` | 输入行右侧的「筛选」：点它展开一层动作，不切换开关 |
| `SearchBatch.missNotice`、`SearchEdit.button` | 「没找到文件，个人文件夹没查」那行小字；填别名时提交按钮写「完成」 |
| `Action.progressTitle` | 改磁盘的动作做的时候，底栏写的整句，如「正在移动」；`nil` 写「正在处理」。由来源给整句，面板不拿 `title` 去拼 |

下面的声明没有写上这些字段。

```swift
// Contracts/SearchSource.swift（新增文件）
public struct SearchSourceDescriptor: Sendable, Identifiable, Equatable {
    public var id: String              // "apps"、"files"，全应用唯一
    public var title: String           // 占位文字与「正在查…」用：应用、文件
    public var order: Int              // 同一级别里的先后：命令 0、应用 10、文件 20
    public var understandsTokens: Bool // false：请求里带条件标签时不问它，直接算查完、零条
}
// ComponentManifest 末位新增 `sources: [SearchSourceDescriptor] = []`，契约版本不升。

public struct SearchToken: Hashable, Sendable { public var id, source, title, symbol, value: String }
public struct SearchRequest: Sendable {
    public let session: UUID           // 面板每打开一次换一个
    public let text: String            // 已提成标签的部分不在里面
    public let tokens: [SearchToken]
}

public struct SearchResult: Identifiable, Sendable {
    public enum Icon { case symbol(String), file(URL) }                 // file：这个路径的图标，面板只为可见行加载
    public enum Accessory { case text(String), symbol(String, name: String), button(String), tag(String) }   // tag：描边小标签，如「正文」
    public struct Detail { public var label, value: String }
    public struct Preview { public var file: URL?; public var details: [Detail] }   // 选中时右侧的预览栏
    public struct Action: Identifiable, Sendable {
        public enum Effect {
            case run(@MainActor @Sendable () async throws(ActionError) -> Void)      // 抛错时面板用 failureTitle 提示
            case rewrite(text: String, tokens: [SearchToken])                        // 只改写输入行再重查（「只在这里搜索」）
        }
        public var id, title, symbol: String
        public var key: KeyCombo?            // 面板里的按键，由面板分发
        public var failureTitle: String?
        public var startsGroup, staysOpen: Bool   // 前面画分隔线；执行后不收起面板，照原词重查
        public var effect: Effect
    }
    public var id, title: String
    public var icon: Icon
    public var subtitle: String?
    public var origin: String
    public var level: Int                    // 0 至 4，见第 4 节
    public var shortcut: String?
    public var accessories: [Accessory]
    public var isDimmed: Bool
    public var unavailable: String?
    public var preview: Preview?
    public var quickLook: URL?               // 空格与 ⌘Y
    public var details: [Detail]
    public var actions: [Action]             // 第一个是回车执行的默认动作
}
public struct SearchNotice: Identifiable, Sendable {       // 提示条：一句话、一个图标、一个按钮；后来加了 category（放进哪一组，nil 在列表末尾）、options、moreButtons
    public var id, text, symbol: String
    public var button: SearchResult.Action?
}
public struct SearchControl: Identifiable, Sendable {      // 输入行右侧的开关，如「正文」
    public var id, title: String
    public var isOn: Bool                                  // true 实心带勾，false 描边
    public var toggle: @MainActor @Sendable () -> Void     // 来源改完自己的状态后返回，面板随即原词重查
}
public struct SearchBatch: Sendable {                      // 每一批都是这个来源目前的全部结果，不是增量
    public var items: [SearchResult]
    public var unlisted: Set<String>                       // 仍有效、只是排在后面没列出来的编号；面板据此不把选中的行当成失效，移开后也留在原位，按回去还是它
    public var isFinal: Bool
    public var notices: [SearchNotice]
    public var controls: [SearchControl]
    public var status: String?                             // 底栏左侧，如「正在查正文」
    public var emptyActions: [SearchResult.Action]         // 没有结果时的按钮
    public var failure: ActionError?                       // 非 nil：这次查失败了，这一批就是终态；items 是失败前已到手的
}

@MainActor public protocol SearchProviding: Component {
    /// 当场或稍后、分批调用 `update`。返回值供换词、收起时取消。`source` 是清单 `sources` 里的编号。
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>?
    /// 把已经写完整的条件从文字里提成标签。只做字符串解析，所以是静态的，不创建实例。默认实现返回 nil。
    nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)?
    /// 面板收起：丢掉缓存、关只读连接。默认实现什么也不做。
    func searchEnded(_ session: UUID)
}
// CommandCenter 新增（带默认实现）：
//   var searchSources: [(component: ComponentID, source: SearchSourceDescriptor)]   已开启组件的来源，只读清单
//   func search(_ source: String, _ request: SearchRequest, update: …) -> Task<Void, Never>?
//   func liftSearch(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)?   转给来源的静态 lift，不创建实例
//   func searchEnded(_ session: UUID)        只通知已有实例的
```

- 走命令中心而不是让 App 直接碰运行时。理由：开关、正在停止、恢复模式这些判断只有一处（CTL-04）；路由创建实例时拿得到 `Owner`，可以在 `update` 外面再包一层「Owner 已作废就丢弃」，来源写漏了也写不回来。面板提取条件标签也走它（`liftSearch`），因为面板拿不到组件的类型。
- 查询不登记成会话。理由：它没有终态要给谁，取消只靠返回的 Task；组件在 `shutdown()` 里取消并等待自己的查询即可。
- 查失败了给一个带 `failure` 的终批，已经给出的结果留在 `items` 里。面板保留它们并给「重试」，只重问这个来源。

### 清单与动作

| 组件 | 动作 | 入口 | 说明 |
|---|---|---|---|
| `search.apps`「应用」，默认开，图标 `a.square` | `search.apps.refresh`「刷新应用列表」 | 搜索 | 立刻重读全部应用文件夹（APP-01 的手动刷新） |
| | `search.apps.aliases`「管理应用别名…」，别名「别名」 | 搜索 | 打开设置的「搜索」页并弹出别名面板 |
| `search.files`「文件」，默认开，图标 `doc` | `search.files.addFolder`「添加搜索目录…」 | 搜索 | 打开设置的「搜索」页并弹出添加面板；需要 `.fileIndex` |
| | `search.files.sync` | 设置，`start` | 设置区改完目录清单、暂停或不查找后发；会创建实例，让索引照新设置对账 |
| | `search.files.refresh`、`search.files.rebuild` | 设置 | 输入 `.text(根目录编号)`；需要 `.fileIndex` |
| | `search.files.pauseIndex`「暂停目录索引」、`search.files.resumeIndex`「继续目录索引」 | 搜索、设置 | 作用于全部目录；需要 `.fileIndex`，没有目录或已是该状态时不可用 |
| | `search.files.clearIndex`「清除目录索引」 | 设置 | 先弹自己的确认框，再清掉并照清单重扫；「权限与数据」页的「清除…」在组件开着时走它 |

- 应用没有「重读设置」的动作：设置区改完偏好，经 `liveInstance()` 直接调活着的实例的 `reload()`；没有实例就不用管。
- 两个清单都写 `sources`：应用 `("apps", "应用", 10, 不认标签，类别「应用」)`，文件 `("files", "文件", 20, 认标签，类别「应用、文件夹、文件」)`。文件来源也写「应用」：浏览时遇到的应用包归那一类。两个都写 `answersBlank: true`：刚打开时只看自己的偏好当场答，列选目录卡与固定的（搜索补充第 2、8 节）；例外只有问一次系统搜索开没开。
- `search.files` 另写 `background: "监听已添加目录里的改动"`、`storedData: ["目录索引（只有文件名与位置，没有正文）"]`、`optional: [.fileIndex, .spotlight, .fileDisk, .clipboard, .preferences, .files, .fileWork, .imageFiles, .reveal, .handoff, .prompts, .dataFolder, .workload]`（末两项由索引用），并写 `resume: "search.files.sync"`（该动作的 `entries` 含 `.settings`、`.resume`）与 `data: [DataDeclaration(kind: .cache, title: "目录索引", clear: "search.files.clearIndex")]`。`search.apps` 的 `storedData` 为空，`optional: [.appFolders, .appWorkspace, .clipboard, .preferences, .files, .fileWork, .reveal, .handoff]`；启动应用（可指定新实例）与查在跑的副本只有它用，留在 `SearchApps` 自己的端口里，不进框架。
- 改名、移动、复制、移到废纸篓、打开方式、在终端打开都经能力 `.fileWork`（契约 `FileWork`，正式实现 `App/Shell/System/SystemFileWork.swift`），组件自己不碰磁盘。没登记时这些动作不列。
- 结果行上的动作（打开、在访达中显示、复制路径、预览、设置别名…）不是 `ActionDescriptor`，是条目自带的。理由：它们的对象是某一条结果，进不了菜单和快捷键；对应的面板内按键由面板登记成固定键（N2）。
- 设置专用的动作只给 `.settings` 入口，所以不出现在菜单、搜索和快捷键页。

### SearchCommon 的公共声明

```swift
// Names.swift（T19）
public struct NameKey: Sendable, Hashable {
    public let fold: String   // 整个名称：NFC、不分大小写、全半角、变音符号
    public let py: String     // 去掉后缀后的全拼连写，夹着的字母数字原样保留；不含汉字时为空
    public let ini: String    // 同上，每个汉字取首字母
}
public enum Names {
    public static func key(_ name: String) -> NameKey
    public static func fold(_ text: String) -> String
    /// 0 完全相同（或与去掉后缀的名称相同）｜1 前缀｜2 拼音首字母前缀｜3 包含（名称、全拼、首字母任一）｜nil 不匹配
    public static func level(_ key: NameKey, _ needle: String) -> Int?
}

// FileIndex.swift（T20 定义，T21 实现）
@MainActor public protocol FileIndex: AnyObject {
    var changes: ChangeSignal { get }              // 某个目录的状态或数量变了；扫描中至多每 0.5 秒一次
    var roots: [RootStatus] { get }                // 立即返回
    func apply(_ settings: FilesSettings)          // 照新的目录清单、暂停、不查找规则对账
    func query(_ query: FileQuery, limit: Int) async throws(ActionError) -> IndexAnswer   // 后台执行，响应取消
    func isCurrent(_ hit: FileHit) -> Bool         // 执行前复核
    var skipped: [CacheRule.Group: Int] { get }    // 内置规则各组略过了多少个文件夹
    func querySkipped(_ query: FileQuery, limit: Int) async throws(ActionError) -> [FileHit]        // 名称对得上、却被略过的
    func skips(_ paths: [String]) async throws(ActionError) -> [String: CacheRule.ID]              // 这些路径里哪些被略过了
    func locate(_ folder: URL) async -> RootRecord?                                                // 把一个文件夹认成目录记录
    func refresh(_ root: UUID); func rebuild(_ root: UUID)
    func clear() async throws(ActionError)         // 整份索引删掉，随即照目录清单从头扫描；删不掉就抛出，旧的留着
    func searchEnded()                             // 面板收起：关只读连接
    func shutdown() async                          // 停监听、等当前批次、关库
}
public struct IndexAnswer: Sendable {
    public var hits: [FileHit]
    public var hidden: [UUID: RootStatus.Display]  // 有命中但整根被隐藏：离线、无权访问、目录不见了
    public var stale: Set<UUID>                    // 命中里有来自暂停目录的
    public var incomplete: Set<UUID>               // 首次扫描或重建还没做完的
    public var stopped: Set<UUID>                  // 写不进去、或来自新版本，停在那里的
    public var links: [FileHit]                    // 只要文件夹时，名称对得上的链接；指向哪里由来源去看
    public var counts: [SearchCategory: SearchCount] // 每一类一共几条，数到上限的算不准
}
extension Capability where Service == any FileIndex { public static var fileIndex: Self { Self("search.fileIndex") } }
```

`RootStatus` 带 `id`、`title`、`symbol`（文件夹或磁盘）、`path`、`isWatched`（有流）、`display`（第 7 节状态表里的那几种）、`count`、`total`（只有重建时有）、`bytes`、`checkedAt`、`unreadable`（里面有文件夹读不了时才有：总数，前 5 个的位置与原因——系统没授权、文件夹自己不让读、盘出错）。

## 4. 匹配、排序与查询语法（SearchCommon）

**级别**（APP-03、9.1 节「命令与搜索」）

| 级别 | 条件 | 例子（对「流水账」） |
|---|---|---|
| 0 | 别名或全名完全相同 | `lsz`（别名）、`流水账` |
| 1 | 名称或别名的前缀 | `流水` |
| 2 | 拼音首字母前缀；应用的英文缩写（只在应用这边生成） | `ls`；`vsc` 对「Visual Studio Code」 |
| 3 | 包含：名称、全拼、首字母任一 | `水账`、`shuizhang` |
| 4 | 只有正文命中（仅文件，且开了正文） | — |

- 多个词取交集，整条的级别取各词里最差的一个。面板先分组再排：命令、应用两组按各自最好的级别定先后，同级命令在前；文件夹、文件固定跟在后面；写了 `leadsFiles` 的来源（现在只有短语）夹在两者之间，只有它有 0 级、命令与应用都没有时才整组提到最前。它们晚到，位置固定才不会把看见的行往下推。组内按级别，同级照来源自己给的次序：照原字对上的在前（搜「截图」时「截屏…」在后），再是固定的，再是最近常从 Popdo 打开的，文件再按名称短的在前、修改时间新的在前、路径。次序因此稳定。完全同名的（0 级）仍在常用的前缀命中之前。
- 只写条件、不写词时，文件改按修改时间排，索引与系统搜索都照时间挑前 200 条；排除词与目录线索不算词。在文件夹里照旧，时间次序由「按时间」开关定。
- 应用打错字（`SearchApps`，`isGuess`）：应用与命令都没有命中才列，至多 3 个，在最后「可能是」一组。只猜全由英文字母、数字写成的，规则见搜索补充第 5 节。
- 文件夹别名：完全相同算 0 级，开头相同 1 级，中间含有 3 级；不受「不查找」限制，撤了权或没连接的不碰。
- 与 `Contracts.CommandSearch` 的四级一致。命令来源也给 `level`（N2），「命令」「应用」两组谁在前就靠它比。
- 全拼不校验音节边界。理由：跨音节的误命中只会落在第 3 级末尾，换来的是 SQLite 一条语句就能筛完排好。
- 拼音用整词转写、建索引时算好落盘。理由：整词才分得出一部分多音字，但每个名称要 35 微秒，不能在查询时对十万行现算；纯 ASCII 名称跳过。
- 多音字读错（如「银行」）不另建读音表。理由：规格给的办法是别名（应用）；文件按名称字面仍能查到。列入第 16 节观察。
- Spotlight 一路不保证拼音。理由：谓词只能匹配字面，拼音命中要靠独立索引。界面不宣称两路等价。

**查询语法**（FIL-03，`FileQuery.parse`，纯函数）

| 写法 | 含义 | 退化 |
|---|---|---|
| 空格分开的词 | 都要命中名称（或拼音） | — |
| 整串以 `/` 或 `~/` 开头 | 就是路径，空格也算在内：最后一个斜杠之前是所在文件夹，之后是筛选字；整串名称完全相同的排第一 | — |
| `"2026/12 报告"` | 引号里的整句原样匹配，空格、斜杠、减号都是普通字 | 没有配对的引号当普通文字 |
| `甲/乙/词` | 「甲」「乙」依次是上级目录的线索，不必相邻；最后一段是名称词，可以为空 | 空段忽略 |
| `ext:pdf,docx`、`*.pdf` | 后缀等于其中一个，不分大小写，开头的点忽略 | 有一个为空时整段当普通文字 |
| `种类:图片`、`kind:image` | 也认照片、图像、视频、录像、音乐、录音、文档、压缩文件、源码，标签上写标准叫法。先按系统文件类型认，系统归不进任何一类的查 `FileType+Known.swift` 的补充清单 | 读不懂的值当普通文字 |
| `改于:本周`、`dm:week` | 改动时间在那一段里；另有前天、上周、最近7天（`dm:7d`，中间不空格） | 同上 |
| `大小:>100mb`、`size:>100mb` | 十进制，不含文件夹；可以写两个合成一段范围 | 同上 |
| `-草稿` | 名称字面不含「草稿」（不看拼音） | 单独一个 `-` 当普通文字 |

- 提成标签的时机（`FilesComponent.lift`）：斜杠已经打出来的每一段目录线索；后面跟了空白、已写完整的筛选（后缀、种类、改于、大小）。`-词` 留在文字里（画板 SearchFile、BaseSearchNone）。标签的 `value` 是 `dir:合同`、`ext:pdf`，`kind:image`、`dm:week`、`size:>…b`，或确切目录的 `at:<绝对路径>`（旧的 `at:<根编号>/<相对路径>` 照样认得）。绝对路径的那种带着 `trail`，就是面板画的那串路径；一次请求至多一个。面板只在输入法没有组词时调用 `lift`。
- 请求里有文件的标签时，应用与命令来源不参与（`understandsTokens` 为假）。这就是「切换范围后不残留上一个范围的候选」。
- 只有目录线索（`合同/`）、没有名称词也没有筛选时，还不知道是哪一个：列出名称匹配末位标签的目录本身，底栏写「接着输入文件名」；每行按 ⌘↓ 进入（由[搜索模式](../../search-modes/spec.md)改，原为 Tab），把标签换成确切目录。
- 限定到确切目录之后就是逐层浏览：没写字列这一层的内容，写了字这一层里的在前、更深的在后，见第 7 节。
- 空输入按模式回应（由[搜索模式](../../search-modes/spec.md)改，原为按类别）：首个模式先列选目录卡与固定的，再接它自己的空白内容；「应用」列全部应用；「命令」「全部」列命令；「文件夹」列个人、桌面、文稿、下载、已连接的磁盘与已添加的目录，只列名字、不去读里面，有 iCloud 云盘的也列；「文件」列最近从 Popdo 打开过的，没有、又没选过目录时给选目录卡。单个 ASCII 字符 Spotlight 不问，独立索引照答。理由：一个字母在系统索引里的命中多到没有意义。

**不查找规则**（FIL-02，`ExcludeRule`）

`hidden`（名称以点开头或带隐藏标志的目录）、`packages`（应用包等包的内部）、`name(String)`（目录名，不分大小写）、`suffix(String)`（文件后缀）、`path(String)`（某个目录）。默认：`hidden`、`name(.git)`、`name(node_modules)`、`name(.build)`、`packages`。输入框里的文字这样认：以 `*.` 开头是后缀，含斜杠是目录路径，其余是目录名。

「不查找」有两份，分开存，合起来判：

| | 用户的规则 | 内置的开发缓存规则 |
|---|---|---|
| 在哪 | 偏好 `FilesSettings.excludes` | 代码 `CacheRules.swift` 的 `CacheRule.all`，照抄[规则表](../../search-navigation/rules.md) |
| 怎么改 | 用户自己增删 | 随应用更新；用户只能按组关，偏好里只存关掉的组 |
| 认什么 | 名称、后缀、目录 | 固定位置、独特的名称，或普通名称加标志文件（`target` 旁边有 `Cargo.toml`） |

- 分开存的理由：老用户升级能拿到新规则，自己改过的也不被覆盖。
- 三条路共用同一个 `ExcludeFilter(规则, off: 关掉的组)`：扫描、监听到改动、Spotlight 与正文结果按路径过滤。同一个文件夹在三条路上结论一致，有测试守着。先后与受保护的文件夹见搜索规格第 5 节。
- 用户自己添加的目录若正是缓存文件夹，里面不再套内置规则，用户自己的规则仍有效。
- 应用包本身不作为文件结果列出（APP-01）；浏览时遇到的归「应用」一类。

## 5. 数据与存储格式

**偏好**（经 `.preferences`，每个组件一个 Codable 值，`settingsVersion` 都是 1）

```swift
struct AppsSettings: Codable {                  // search.apps
    var folders: [String] = []                  // 用户添加的应用文件夹，绝对路径；三个固定的不存
    var aliases: [AliasRecord] = []
    var openCounts: OpenCounts?                 // 打开次数
    var pinnedApps: LossyList<PinnedApp>?        // 固定的，至多 8 个：路径、包标识、名称、固定的时间
}
struct AliasRecord: Codable, Hashable { var alias, path, name: String; var bundleID: String? }
public struct FilesSettings: Codable, Sendable { // search.files，定义在 SearchCommon
    public var searchesContent = false
    public var excludes: [ExcludeRule] = ExcludeRule.defaults
    public var roots: [RootRecord] = []
    // 后加的一律可选：关掉的规则组、按时间排的文件夹、只看这一层、不再提示选目录、终端应用、打开次数、
    // 固定的文件与文件夹（至多 8 个）、文件夹别名（至多 32 个）
}
public struct RootRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String        // 显示名，添加时取目录名
    public var path: String         // 添加时的绝对路径，只用于显示和「重新选择…」
    public var volume: String       // 卷 UUID；没有 UUID 的网络卷用挂载来源字符串
    public var relative: String     // 相对卷根，不带开头的斜杠
    public var isPaused = false
}
```

- 偏好的写法只有一种：**先读最新的，改一个字段，立刻存**，全在主线程的一段同步代码里。组件和设置区都这样写，谁也不拿缓存的旧值整份覆盖。组件另留一份只读的缓存，自己写完，或设置区调 `reload()`、发 `sync` 时刷新。
- 别名一条对应一个应用副本（路径加包标识）。同一个别名可以给多个应用，搜索时并列（APP-02）；别名比较用 `Names.fold`，长度上限 32。
- 固定与文件夹别名认「卷加相对路径」，不认文件号：很多应用存盘会换掉原文件。另存上次的完整路径与名称，只给刚打开时显示。用 `LossyList` 存，有一条缺字段只丢那一条。
- 「搜网页」用哪个搜索引擎是宿主的偏好（`App/Shell/Search/WebSource.swift`），不在本组。
- 后加的字段一律可选。理由：加必填的，旧版存下的偏好会整份读不出来，用户的目录清单就显示成空的。
- 打开次数（`OpenCounts`）：应用、文件各一份，记位置、标识、次数与最近日期，不记输入过什么。至多 500 条，隔 14 天次数折半，90 天没再打开就删；用到时才算，没有定时器。应用认包标识加路径，文件认位置加「文件还是文件夹」。只用来排序。关掉就停止记录并清掉。
- 应用目录不落盘。理由：实测全部读一遍不到 100 毫秒，少一份要清理、会过期的数据。「先列已有结果」指本次运行里上一轮的结果。

**索引库**（`Data/search.files/cache/index.sqlite`，目录经能力 `.dataFolder` 的 `.cache` 类取，见[框架扩展设计](framework.md) E5）

```sql
pragma user_version = 1;  pragma journal_mode = wal;  pragma auto_vacuum = incremental;

create table volume(id integer primary key, key text not null unique,   -- 卷 UUID 或挂载来源
                    history text);                                      -- 事件库的 UUID
create table root  (id integer primary key, key text not null unique,   -- key 是 RootRecord.id
                    volume integer not null, relative text not null,
                    entry integer not null, inode integer not null,     -- 根目录自己那一行；0 表示共用外层的行
                    last_event integer,                                 -- 已经入队的最后一个事件号
                    mode integer not null,                              -- 0 平时｜1 首次扫描｜2 重建
                    total integer, pass integer not null, count integer not null, checked_at real);
create table entry (id integer primary key, tree integer not null,      -- 属于哪个 root；负数表示暂存
                    parent integer not null,                            -- 0 表示它就是一棵树的根，-1 是暂存的最上面一行
                    name text not null, fold text not null, py text not null, ini text not null, stem integer not null,
                    kind integer not null,                              -- 0 文件｜1 目录｜2 符号链接｜3 自己不列、里面要列
                    inode integer not null, mtime integer not null, size integer not null,
                    pass integer not null);                             -- 重建时的轮次号
create table pending(entry integer primary key, tree integer not null, deep integer not null, pass integer not null); -- 待核对的目录
create table unreadable(entry integer primary key);                     -- 读不了的子目录
create table meta(key text primary key, value text not null);           -- 也记着当前生效的内置规则：编号对内容摘要
create table if not exists skipped(entry integer primary key, rule text not null); -- 被内置规则略过的文件夹，各记命中哪条；索引全在 Schema.swift
```

- 存父子关系而不是整条路径。理由：目录改名、移动只改一行，子项不用动（8.4 节「名称、父子关系」）。路径在查询时沿父级拼出来，同一轮查询里按目录缓存。
- 根目录的路径存「卷加相对路径」。理由：同名外盘重连、换了挂载点都按卷 UUID 认，不会沿用另一块盘的记录（FIL-06）。
- 名称、全拼和首字母共用 FTS5 trigram 候选索引，原文仍在 `entry`。至少三个 Unicode 标量的词可以用首尾三字筛选候选，仍按完整条件核对。短词、限定目录里按原名匹配、没有索引或还没补齐时，仍按编号顺序扫描。
- `skipped` 是后加的表，`user_version` 没变：版本一变，老索引就要整个重扫。每次打开时补建，只读的一方把没有这张表当成空。被略过的文件夹自己留一行（`kind = 3`），里面的不进索引。
- `meta` 里的摘要与代码里的规则表对不上时（应用升级、开关了一组），只重看受影响的文件夹。
- 不存正文、不存文件副本、不存图标和缩略图。
- `user_version` 比认识的新：不打开，目录行显示「索引来自新版本」，只给「重建…」。比认识的旧：整库按清单重建。库打不开或报损坏：改名成 `index.sqlite.bad`（下次建成后删掉，期间算进占用），全部目录进入重建。理由：索引是缓存，目录清单在偏好里，重扫在用户同意过的范围内。
- 嵌套的根（已有「工作」又加「工作/合同」）共用同一批行：内层根只是 `root.entry` 指向外层树里的那一行，所以同一路径只出现一次。移除外层时先把内层根的那一行改成 `parent = 0` 并把它的子树改记到自己名下，再删外层其余的行。外层变得不可查（离线、无权访问）时同样把内层拆出去。

## 6. 应用（T19）

```mermaid
flowchart LR
    Q[查询] --> C{本次运行读过目录?}
    C -->|没有| L[后台读全部应用文件夹] --> A
    C -->|读过| A[当场给出内存里的结果]
    A --> S{这次打开面板核对过?}
    S -->|没有| V["后台核对：列目录比对路径与修改时间，只重读变了的包"] --> U[有变化再给一次全量结果]
    S -->|核对过| E[结束]
```

- **应用文件夹**：固定三个，不能移除（画板 BaseAppFolders 的锁）：「系统」= `/System/Applications`、`/System/Library/CoreServices/Applications`、`/System/Library/CoreServices/Finder.app`；「应用程序」= `/Applications`；「个人 / 应用程序」= `~/Applications`。用户添加的排在后面，显示成「上级 / 目录名」。
- **枚举规则**：只收 `isApplication` 的包，不进任何包的内部，隐藏项跳过，普通子文件夹最多往下两层（`/Applications/Utilities` 这类）。
- **每个应用记**：路径、包标识、版本（`CFBundleShortVersionString`）、名称集合（本地化名称、去掉 `.app` 的文件名、`CFBundleName`、`CFBundleDisplayName`，去重后各算一个 `NameKey`）、所在文件夹、包目录的修改时间。
- **只在有查询时碰磁盘**：没有监听、没有定时器。一次面板会话（同一个 `session`）只核对一次；`search.apps.refresh` 和应用文件夹面板里的「刷新」强制重读。
- **结果行**：双行。名称是本地化名称，副标题是所在文件夹的显示名，行尾是版本；这一行是靠别名命中的，再加一个描边标签写别名（画板 BaseSearchApp）。图标交给面板按路径加载。正在运行的行尾有圆点。同名的不同路径各占一行（APP-02）。命中的全部给面板，由它在「全部」里收成 4 条加组末一行。
- **动作**：打开 ⏎｜在访达中显示 ⌘⏎｜固定（已固定的是「取消固定」）｜复制路径 ⌥⌘C｜复制名称｜显示包内容｜设置别名…；正在运行的另有（分隔）隐藏｜退出｜强制退出…（红字，先再确认一次）。访达与 Popdo 自己不给后三项；刚打开时「固定」一组里的应用也没有，那时不问系统谁在运行。「退出」不设键：⇧⌘Q 是系统的「注销」，真机上还没试过。「显示简介」也还没试过，暂不列（`hasTriedInfo`）。条目编号是路径，稳定不变。
- **打开**（`AppLauncher`）：
  1. 复核（`verify`，在收起面板之前）：路径还在、还是应用包、包标识与记录相同。不对就答「应用不在原处了」，面板把这一行变灰，下一次查询不再列它。
  2. 一律走系统的「打开」，给真实路径，并禁止用别处的同一应用顶替（`allowsRunningApplicationSubstitution = false`）。所选这份已经在跑，系统会把它带到前面，窗口全关掉的也会重新开出窗口；不用 `activate()`，后台发出的激活请求系统可以不理会。只有同一包标识在别处跑、所选这份没在跑时才带 `createsNewApplicationInstance`。
  3. 全程经 `Workspace` 协议，测试里不会真的启动任何东西。
- **别名失效**：别名指向的路径不在目录里时，搜索不列它（APP-04：不启动同名副本），记录保留。别名面板里这一行副标题写「应用已移走」，给「重新关联…」（选一个 `.app`，换掉路径与包标识）。应用还在、只是不在任何应用文件夹里的，写「不在应用文件夹里」。
- **关闭组件**：`shutdown()` 取消并等待读取任务，丢掉目录。命令照常可查；文件来源在全局结果里不列应用包，浏览文件夹时照列。

## 7. 文件与独立索引（T20、T21）

### 两路来源与合并（T20）

在「设置 → 搜索 → 文件」选文件搜索来源。现有目录和排除规则不变，切换来源不重建索引。每到一批就按**路径**合并后整份交给面板。

| 来源 | 文件名 | 正文 |
|---|---|---|
| 混合搜索（默认） | 同时问已添加目录的索引和 Spotlight | 按开关 |
| 独立索引优先 | 先问已添加的目录。少于 3 个有效命中时补查 Spotlight，够 3 个时可点「也查 Spotlight」临时扩大范围。没有添加目录时走 Spotlight | 按开关 |
| 仅独立索引 | 只查已添加的目录。没有目录就给添加入口，不探测 Spotlight，范围外的历史、固定项和别名也不带回 | 暂时停用，离开此模式恢复原偏好 |

直接交入一个文件或显式打开目录时仍可以看指定对象。仅独立索引模式下不从该目录递归遍历磁盘。

- 按名称查找时默认隐藏临时文件、日志和常见编译产物，在截取名额前过滤。可关闭该选项，也可以写 `ext:log`、输入带后缀的名称或进入目录。用户固定的、从 Popdo 打开过的和刚改名移动的照样列出。开着「同时查正文」时，正文命中的日志也列出，算只有正文命中，其余几种仍隐藏。不会从索引中删除这些文件。
- 单个英文词按分隔符、驼峰和字母与数字的交界识别完整词。名称相同和名称前缀仍优先，完整单词与拼音首字母同级。保留固定、常用排序，同等匹配时优先已添加的目录，降低个人资源库中的普通应用数据权重，网盘目录除外。
- 2 至 3 个英文字母在单词中间的命中不计入优先模式的 3 项门槛。有更强匹配时才收起，可点「词中匹配」展开。引号、筛选、固定和常用项不受收起规则影响。临时开关只对本次查询生效。实测和复现步骤见[文件搜索相关性](../../../docs/research/13-search-relevance.md)。

- 合并键是规范化后的绝对路径；同一路径取较好的级别。只有正文命中的记第 4 级，行尾加「正文」标签（画板 BaseSearchBody）。不同目录的同名文件各占一行（FIL-04）。
- 文件夹与文件各有 200 条名额，互不挤占；每一类一共多少写进 `counts`，数到上限或没查完的标成不准，面板写「200+」。排在后面没列出的编号写进 `unlisted`。
- 结果行一律双行：名称；副标题是「根目录显示名 / 相对的上级目录」，不在任何根下面的从个人目录写起。行尾是修改日期（「12月20日」，跨年带年份）。
- 预览栏：后缀对应的类型是图片、PDF、影音、演示文稿、表格、文字处理文档时声明 `preview`，纯文本、代码、文件夹、未知类型不声明。理由：对上两张画板（选中 md 没有预览栏、选中 pdf 有），而且只看后缀，不为此读文件。预览栏里是缩略图加「修改」「大小」两行，由面板画。
- 动作在 `FileActions.swift`，种类、按键与哪些位置不给，见搜索规格第 4 节。「显示简介」「分享…」要访达与系统分享菜单配合，真机上还没试过，暂不列（`hasTriedInfo`、`hasTriedShare`，试成了改成 `true`）。
- 执行前复核（`verify`）：文件还在；来自索引的命中另核对文件号（卷支持持久编号时）与所在根仍可查。不对就答「文件不在原处了」，面板留着、这一行变灰。会改磁盘的另由 `.fileWork` 凭设备号加文件号再认一次，认不准的不列这些动作。

**逐层浏览与当场往下找**（`FolderListing.swift`）

| 做什么 | 怎么做 | 上限 |
|---|---|---|
| 列这一层 | 每次现读磁盘，不读索引；不往里走、不落库、不监听。被略过的文件夹照列，标「不查找」 | 读 5 万项，列 2000 项，超出写「只列出前 2000 项」 |
| 找更深的 | 这里在独立索引或系统索引里时，查它们 | 同上面的名额 |
| 当场往下找（`FolderWalk`） | 写了字、两路索引都没有时，从这一层往下，先浅后深；换词就停。只有独立索引、没有系统搜索时也找一遍，只补索引不收的应用（由[搜索模式](../../search-modes/spec.md)第 5 节加）。没有单独添加的桌面、文稿、下载、云盘等不进去，免得弹授权窗 | 5 万项、2 秒，或够 2000 条；没找完写明 |

- 读磁盘都走 `DiskLane`：各开一条自己的线程，等的人只等「读完或取消」，迟到的丢掉。理由：网络盘不答复、系统在等用户授权时，读取会停在系统里收不回来，不能拖住输入、收起与停用。它不记进账本：账本要等它结束才平，而它可能永远不结束。
- 只有用户自己进了那个文件夹，或自己写出路径并以斜杠结尾，才去读。云端没下载的不读，免得触发下载。

**Spotlight**（`Spotlight` 协议，正式实现 `SystemSpotlight`）

- 用 `NSMetadataQuery`，挂在自己的串行 `OperationQueue` 上，不占主线程的运行循环。换词先等 120 毫秒再发（可取消），取消时 `stop()`。
- 范围：个人目录加全部已添加目录；有确切目录的标签时只查那个目录。目录线索标签、`-词`、不查找规则在结果回来后按路径过滤（`kMDItemPath` 不能进谓词）。
- 名称谓词：每个词 `kMDItemFSName LIKE[cd] "*词*"`，后缀 `LIKE[c] "*.pdf"`。正文谓词：每个词 `kMDItemTextContent CONTAINS[cd]`。回来的先按目录线索、`-词` 与不查找规则过滤；写了词时符合条件的满 2000 条就停，每一路留最好的 200 条；只写条件不写词时收完，边收边只留最新的 200 条，不然最近改的可能没进来。
- 可用性探针：对范围里每个根取 `MDItemCreate`，为 nil 就当这个范围没有系统索引。理由：关着的时候查询照样「成功、0 条」，不探就会把不可用说成没有文件（HST-05）。探针结果按面板会话缓存，「重试」时重探。
- 系统搜索这一路只问系统建好的索引，不遍历目录，不读文件内容，不下载云端占位文件。文件来源并不都是这样：浏览时现读一层、没有索引时当场往下找，见上面。

**输入行与提示**

| 场合 | 显示 |
|---|---|
| 「同时查正文」开着 | 在「文件」、浏览时，或「全部」里写了词：输入行右侧实心带勾的「正文」；点一下关掉并重查 |
| 关着 | 输入行右侧不画，没有结果时也一样。从「筛选」（⌘F）里开，「文件」与浏览时才有 |
| 这里没有系统搜索 | 「筛选」里不列「正文」 |
| 正在看「文件夹」「应用」 | 都不列：它们没有正文 |
| 正文还没回来 | 底栏「正在查正文」，输入行转圈 |

按钮改的就是设置里那一个开关，没有第二份状态。

### 独立索引的工作方式（T21）

**核对一个目录**是唯一的工作单元。从 `pending` 取一个目录，列出它现在的子项，与库里的子项比：

```mermaid
flowchart TD
    P[取一个待核对目录] --> L{列得出来?}
    L -->|不存在| G[这一行连同子树进暂存]
    L -->|无权读| X[根的 unreadable 加一，跳过]
    L -->|列出来了| D[逐个子项比对]
    D --> N{库里这个目录下有它?}
    N -->|有| U["名称、时间、大小有变就改；深核对时把子目录入队"]
    N -->|没有| M{是目录，同卷有同文件号的目录行?}
    M -->|有，且卷支持持久编号| C["认领：改父级与名称，子树的 tree 跟着改，深核对入队"]
    M -->|没有| I["新增一行；是目录就深核对入队"]
    D --> R[库里有、现在没有的子项进暂存]
    U & C & I & R & G & X --> T{队列空了?}
    T -->|否| P
    T -->|是| E["清空暂存，mode 归零，记 checked_at，收缩库文件"]
```

- 「暂存」是 `tree` 为负的行（绝对值是卷），查询看不到。先暂存、后清空，移动才不会变成「删掉再整棵重扫」：目的地核对时按文件号把它认领回来。
- 被不查找规则挡住的、符号链接指向的内容、带 `SF_DATALESS` 标志的目录都不往下走。符号链接本身记一行（`kind = 2`）。挂在里面的别的盘也不进去。
- 一批 = 至多 2000 行或 50 毫秒，一个事务。每批之间依次：看是否已取消 → `await job.turn()`（T05 的 `WorkJob`） → 看这个根是否仍可做（没被暂停、移除、撤权）。
- 重建不清空旧行：`pass` 加一，根目录深核对入队，核对到的行改成新轮次并重算三个键，队列空了再删旧轮次的行。理由：重建期间旧结果仍可查，不会用空结果说文件不存在（3.2 节目录范围示例）。进度写「已核对 / 上次总数」；首次扫描没有总数，只转圈写已收录数（T21 另注）。

**事件**（`ChangeFeed` 协议，正式实现用 FSEvents）

- 每个最外层根一条流，`FSEventStreamCreateRelativeToDevice`，标志 `FileEvents | UseCFTypes | WatchRoot`，延迟 0.5 秒，回调在自己的串行队列。
- 收到一批：事件的上级目录浅核对入队，事件本身是目录的把它自己也入队；带 `MustScanSubDirs` 的深核对入队；`RootChanged` 触发根目录身份复核。**入队与 `last_event` 在同一个事务里写**，崩溃不丢事件；写不进去的那一批不算听到，下次从它之前接着听。整批都没有要管的就不写库，事件号先记在内存里，随下一次写入或停流时存下。路径里有被不查找规则挡住的一段，回调里直接丢，不碰库。
- 「先订阅再枚举」：添加目录时先起流，再把根目录入队。
- 重启、重新开启、取消暂停、磁盘重连时怎么续：

| 条件 | 做法 |
|---|---|
| 卷的事件库 UUID 与存的相同，且 `last_event` 不大于当前事件号 | 从 `last_event` 起流，补回离线期间的改动 |
| UUID 变了、取不到，或事件号回绕 | 从现在起流，根目录深核对入队（只重查这一个根） |
| 根目录的文件号与存的不同（被替换） | 记下新文件号，深核对入队 |
| 卷不是本地卷 | 不起流，只有手动「刷新」；目录行不承诺实时 |

**目录行的状态**（画板 BaseFolderStates）按下表自上而下取第一条成立的：

| 条件 | 行内显示 | 查询时 |
|---|---|---|
| 卷不在线 | 橙三角「磁盘未连接」 | 命中隐藏，出提示条 |
| 根目录读不了 | 副标题「结果已隐藏」，橙三角「无权访问」加「重新选择…」 | 命中隐藏，出提示条 |
| 根目录不存在 | 副标题「结果已隐藏」，橙三角「目录不见了」加「重新选择…」 | 同上 |
| 用户暂停 | 副标题「n 项，可能过期」，按钮「继续」 | 照常列出，出提示条 |
| 队列非空且系统暂缓 | 次要色「〈原因〉后继续」 | 照常；首次扫描或重建中出提示条 |
| 队列非空 | 首次扫描：转圈加暂停钮，副标题「n 项」。重建：进度条加暂停钮，副标题「n / 总数 项」。其余：转圈加「正在核对改动」 | 同上 |
| 有子目录读不了 | 红三角加「「桌面」读不了」或「3 个文件夹读不了」，悬停列前 5 个与原因。按钮照原因：系统没授权「去允许」，文件夹自己不让读「在访达中显示」，盘出错或几种混着「重试」 | 照常 |
| 以上都不是 | 副标题「n 项，x MB」，右侧上次检查时间 | 照常 |

```mermaid
stateDiagram-v2
    direction LR
    [*] --> 做事: 添加并扫描（队列里只有根目录）
    做事 --> 最新: 队列空
    最新 --> 做事: 文件事件、刷新、重建、补漏
    做事 --> 暂缓: turn() 说等一下
    暂缓 --> 做事: 压力解除（仍未暂停、未撤权时）
    做事 --> 暂停: 用户暂停（停流，存事件号）
    最新 --> 暂停
    暂缓 --> 暂停
    暂停 --> 做事: 用户继续（按上表续流）
    做事 --> 不可达: 卷离线、读不了、不见了
    最新 --> 不可达
    不可达 --> 做事: 卷回来且身份相符，或重新选择
```

- 用户暂停存在偏好的 `isPaused`，系统暂缓只在内存里。压力解除时循环自己往下走，走之前照样看 `isPaused`，所以解除压力不会盖掉用户的暂停（LIT-02）。
- 暂停期间：流已停、不枚举、库只读。查询照常，但执行前的复核一步不少（A31）。
- 关闭文件组件 = `shutdown()`：停全部流并存事件号、等当前批次结束、关库、释放账本上的两条占用。索引留着（FIL-07）。重新开启时由宿主恢复（N5），各根按续流表补漏。
- 打开设置页时，凡是命中被隐藏的目录（离线、读不了、不见了）都再 `sync` 一次：移走又移回、权限给回来没有通知，挂载通知也可能漏掉。
- 移除目录：从偏好里删掉并 `sync`，索引删它独有的行（嵌套的根见第 5 节），文件不动。
- 清除目录索引有两条路，做的是同一件事，都不动目录清单：
  - 组件开着：宿主发 `search.files.clearIndex`，组件弹自己的确认框（要写出目录数），清掉后随即照清单重扫，开关不动。只有它能在库开着时安全地删，也只有它知道有几个目录。删不掉就抛「目录索引删不掉」，由宿主弹提示；旧的留着，之后点「重试」也不会再悄悄清掉。
  - 组件关着：命令中心不收它的动作，由宿主删 `cache` 目录，开关仍是关的。下次开启时重新扫描。
- 组件关着、索引还留着时，`IdleIndex` 以宿主的身份把它登记成可重建的磁盘缓存「目录索引」；磁盘缺空间时会被清掉，下次开启照目录清单重新初扫。组件开着、有任何一个目录停在用户按的「暂停」、恢复模式，都不登记；动手删之前在主线程再核对一次，那时已经开启或暂停的不删。
- 两个入口各自问不问（占用空间组以 T06 合入后的为准）：

  | 入口 | 组件开着 | 组件关着 |
  |---|---|---|
  | 「权限与数据」页的占用空间组 | 「清除…」，组件自己问 | 「清除」，不问：缓存能再生成（`clearCache`） |
  | 功能页组件行右键「清除数据…」 | 组件自己问 | 宿主通用的「清除「文件」的数据？」（`eraseData`） |

## 8. 并发与取消

| 东西 | 在哪跑 | 取消与停用 |
|---|---|---|
| 两个组件、`DirectoryIndex`、各设置模型 | `@MainActor` | — |
| 读应用文件夹、核对 | `owner.run("读应用列表", work:, commit:)` | 停用后到不了 `commit`；`shutdown()` 里取消并等待 |
| 索引查询 | 只读连接，`owner.run("查文件名", …)` 的 `work` 里 | Task 取消时 `sqlite3_interrupt`；新查询到来先打断旧的 |
| 索引写入（`IndexStore`） | 一个 actor，独占写连接 | 每批之间看取消；`shutdown()` 等当前批次 |
| FSEvents 回调 | 流自己的串行队列，只做过滤后转给 `IndexStore` | 停流后 `FSEventStreamInvalidate`，再不会有回调 |
| 看磁盘：列一层、往下找、复核 | `DiskLane` 自己的线程 | 等的人随取消离开，线程做完自己结束，迟到的丢掉 |
| Spotlight | 查询自己的 `OperationQueue` | `stop()`；结果经 `owner.run` 的 `commit` 回主线程 |

- 迟到结果有两道闸：面板的请求号，和 `owner.run` 提交前的 `Owner` 检查。组件自己不再记代次。
- 账本上的占用：读应用列表、每次查询各一条（随 `owner.run` 自动记、自动放）；索引另记「目录监听」（每条流一条）和「目录索引」（队列非空时，由 `WorkJob` 记）。`shutdown()` 返回时四类都为零，否则就是释放失败。
- 写连接只在队列非空时开着，做空就关。只读连接在面板会话的第一次查询时开，`searchEnded` 时关。空闲时两个都没有。
- 全部等待都响应取消；本设计里没有 `runModal`，文件夹选择经 `.files` 的 `pick(.folder)`（[框架扩展设计](framework.md) E6）。

## 9. 错误与文案

| 情况 | 出现在哪 | 文字 | 按钮 |
|---|---|---|---|
| 正文查不了（范围没有系统索引，或查询出错） | 面板提示条 | 现在查不了正文，文件名仍可搜索 | 重试 |
| 系统检索不可用，也没有添加目录 | 刚打开时在最上面，写了词在文件一组里，一张卡 | 选几个文件夹，就能按名称找文件（勾选项：整个个人文件夹；取消它才列桌面、文稿、下载；iCloud 云盘、网盘、插着的外接盘；网盘由[搜索范围](../../search-scope/spec.md)加，默认不勾，和设置里的「添加目录」共用 `SearchCommon` 的 `ReadyPlaces`） | 选其他…、不用、开始 |
| 同上，用户选过「不用」 | 只在「文件」「文件夹」模式里出那张卡（由[搜索模式](../../search-modes/spec.md)改，原为类别） | 同上 | 同上 |
| 有命中的根离线 | 面板提示条（磁盘图标）；几个目录查不了时合成一条「3 个目录查不了」 | 〈目录名〉未连接 | 搜索范围… |
| 有命中的根读不了或不见了 | 面板提示条 | 〈目录名〉无权访问／〈目录名〉不见了 | 搜索范围… |
| 命中里有暂停的根 | 面板提示条 | 〈目录名〉已暂停，结果可能过期 | 继续 |
| 首次扫描或重建没做完 | 面板提示条，至多每秒更新一次 | 已收录 12,400 项，还没扫完 | — |
| 索引写不进去，或来自新版本 | 面板提示条 | 〈目录名〉的索引停了，结果可能不全 | 搜索范围… |
| 同名的文件夹都被内置规则略过了 | 文件夹一组的提示条 | 略过了 3 个叫「build」的缓存文件夹 | 列出来 |
| 同名的文件夹都被用户的「不查找」按名称挡下了 | 文件夹一组的提示条 | 「不查找」略过了 3 个叫「node_modules」的文件夹（没查全时写「3 个以上」） | 列出来、看不查找的规则 |
| 只看一类，名额用满了，后面还有 | 底栏 | 只列出前 200 项，再多写几个字（浏览时只有更深处的占名额，数字可能更大） | — |
| 没有结果 | 面板空状态 | 没有结果；查了：…；没查：…（iCloud 云盘、没加的网盘与没加的盘也写，至多 3 处，其余写「等」；网盘由[搜索范围](../../search-scope/spec.md)加） | 至多两个：换个目录…、看不查找的规则；个人文件夹、iCloud 云盘、网盘或插着的外接盘有没查的，后一个换成「添加目录…」；写了筛选时是「清除筛选」「换个目录…」 |
| 只写了英文字母，个人文件夹只靠系统检索在查 | 面板空状态 | 拼音只能在添加过的目录里用 | 添加目录…、换个目录…（写了筛选时是「清除筛选」「添加目录…」） |
| 「全部」里真的没有结果 | 面板空状态，宿主加 | 同上两行 | 前面留一个（有「添加目录…」就留它），后面加「搜网页」；回车不归它 |
| 别的来源有命中、文件一个也没有，加过目录而个人文件夹没查 | 文件一组里一行小字 | 没找到文件，个人文件夹没查 | 添加目录… |
| 固定的不在原处了 | 那一行变灰 | 不在了；文件与文件夹：盘没插写「磁盘未连接」，撤了权写「没有权限」。应用一律写「不在了」 | 更多动作里只剩「取消固定」 |
| 只打了一个字母 | 面板空状态 | 接着输入文件名 | — |
| 应用一类没有结果 | 面板空状态 | 没有结果 | 添加应用文件夹… |
| 浏览的文件夹读不了 | 面板空状态 | 文件夹不在了／没有权限／磁盘未连接／文件夹还在云端 | 回上一级（在云端的另有「在访达中显示」） |
| 没有结果，来源没给按钮 | 面板空状态 | 没有结果 | 清除输入 |
| 执行、预览、拖出前应用已移走 | 面板里那一行变灰 | 应用不在原处了 | — |
| 同上，文件已移走 | 同上 | 文件不在原处了 | — |
| 文件读不了 | 提示窗，标题「没有打开」 | 没有权限打开这个文件 | 关闭 |
| 别名重复 | 别名面板底部一行 | 「〈另一个应用〉」也用 〈别名〉，搜索时两个都会列出 | — |
| 索引写不进去 | 目录行，红三角 | 磁盘满了写「磁盘已满，索引停了」，别的原因写「索引写不进去」 | 重试 |
| 索引来自新版本 | 目录行，红三角 | 索引来自新版本 | 重建… |

- 「搜索范围…」「添加目录…」「换个目录…」的去处：「搜索范围…」打开设置的「搜索」页并滚到「目录」一组；面板里的「添加目录…」直接弹系统的选文件夹窗口，选完当场收录，不经过设置（命令「添加搜索目录…」仍去设置）；「换个目录…」把查询改写成只带一个「选目录」标签，结果列出各根目录和名称匹配的目录，回车把标签换成那个确切目录。「清除筛选」去掉筛选、目录线索与排除词，只留要找的词；所在的文件夹留着。
- 提示条都放在它所属的那一组里（`SearchNotice.category`），没写的在列表末尾。
- 有提示条时面板不显示居中的「没有结果」，只显示提示条。理由：没扫完、离线、无权访问都不是「没有文件」。这条要面板配合（N2）。
- 系统暂缓的原因由 T05 给固定枚举，本卡只映射成短句：录屏中「录屏结束后继续」、内存紧张「内存紧张，稍后继续」、磁盘紧张「磁盘空间不足，稍后继续」。短句在 `Contracts/DeferralText.swift`，只此一份。
- 当初没有画板的几句（目录不见了等）是本文定的，按界面规格第 3 节的写法：结果、原因、下一步。
- 诊断只记次数、耗时、行数和错误类别；查询文字、文件名、路径一律不进日志和账本的标签。

**确认窗**（都经能力 `.prompts`；设置区里是 `SettingsContext.prompts`）

| 触发 | 标题 | 正文 | 按钮 |
|---|---|---|---|
| 目录行「移除…」 | 移除「工作目录」？ | 删除它的索引，文件不受影响。（里面有单独添加的目录时再加一句：「合同」单独添加过，继续保留。） | 取消、移除（红） |
| 目录行「重建…」 | 重建「工作目录」的索引？ | 重新扫描 36,900 项，期间结果可能不全。 | 取消、重建 |
| 清除目录索引（组件开着） | 清除目录索引？ | 释放 18 MB。下次搜索要重新扫描 3 个目录，文件不受影响。 | 取消、清除（红） |
| 「目录」的「恢复默认…」（由[搜索范围](../../search-scope/spec.md)加） | 目录恢复默认？ | 只留整个个人文件夹。「归档盘」「合同」的索引会删除，文件不受影响。（个人文件夹没加过时开头是「改为只查整个个人文件夹，会重新扫描。」；名称至多列三个，其余写「等 n 个」，n 是总数。） | 取消、恢复默认（红） |
| 「不查找」的「恢复默认…」（同上） | 「不查找」恢复默认？ | 去掉「*.tmp」「vendor」，加回「隐藏文件夹」，打开全部开发缓存规则。（只写真的会变的。） | 取消、恢复默认（红） |

## 10. 设置页与菜单行

「搜索」页是宿主的功能页（界面规格 7.2），本组只往里放自己的设置区（N4）。照画板 BaseSettingsSearch，自上而下：

| 位置 | 内容 | 卡 | 写入 |
|---|---|---|---|
| 「应用」组件行下 | 「应用文件夹　n 个　管理…」「别名　n 个　管理…」「常用的在前」开关与「清除」 | T19、搜索规格 T13 | 开关与清除改 `openCounts` |
| 面板「应用文件夹」 | 四行以上：名称、应用数；固定的画锁，用户加的给减号。底部「添加…」「刷新」「完成」 | T19 | 改 `AppsSettings.folders`；「刷新」在面板里重数各文件夹 |
| 面板「别名」 | 每行：图标、名称、所在文件夹、别名输入框、清除。失效的行写「应用已移走」加「重新关联…」。底部「添加应用…」「完成」 | T19 | 输入框失去焦点或回车时写 `aliases` |
| 「文件」组件行下 | 「同时查正文」开关、「常用的在前」开关与「清除」、「终端应用」选择、「别名　n 个　管理…」 | T20、搜索规格 T13、T14、搜索补充 E10 | 写 `searchesContent`、`openCounts`、`terminal`、`folderAliases` |
| 面板「文件夹别名」 | 照应用的「别名」面板，底部「添加文件夹…」。失效的写「不在了」「磁盘未连接」或「没有权限」，只能清除，没有「重新关联…」 | 搜索补充 E10 | 同应用别名，写 `folderAliases` |
| 「目录」一组，组名右侧加号 | 每个根一行，状态见第 7 节；「…」菜单：刷新、在访达中显示、重建…、移除…。有个人文件夹以外的目录时，加号左边多一个「恢复默认…」（由[搜索范围](../../search-scope/spec.md)加）：问过以后只留整个个人文件夹 | T21 | 改 `roots` 后发 `search.files.sync`；刷新、重建发对应动作 |
| 面板「添加目录」 | 目录选择（由[搜索范围](../../search-scope/spec.md)改成菜单：整个个人文件夹、iCloud 云盘、网盘、外接盘，加过的不列，分隔线后「其他…」弹文件夹面板；一项都没有时点了直接弹面板）、三个勾选加一个输入框的「不查找」、两行说明、「取消」「添加并扫描」 | T21（不查找的部分用 T20 的 `ExcludeEditor`） | 勾选写回全局的 `excludes`，再加一条 `RootRecord`，发 `sync` |
| 「不查找」一组，组名右侧加号 | 每条规则一个可去掉的标签；一行「开发缓存与构建产物　略过了 n 个文件夹　管理…」。规则与默认五条不同或关过任何一组时，加号左边多一个「恢复默认…」（由[搜索范围](../../search-scope/spec.md)加）：问过以后回到默认五条、十组全开 | T20、搜索规格 T14 | 写 `excludes` 后发 `sync` |
| 面板「开发缓存与构建产物」 | 十组各一个开关与略过的数量，点开看这一组认哪些名称、要什么标志 | 搜索规格 T14 | 写 `offCacheGroups` 后发 `sync` |

- 页尾另有宿主自己的一行「搜网页用」：必应、百度、Google（搜索补充 E18）。
- 没有 `.fileIndex`（没装 T21）时不出现「目录」一组。文件组件关着时「目录」「不查找」两组照常显示、可改，目录行的数字来自 `IndexSummary`（只读打开库读两个数就关），不为此创建实例。
- `IndexSummary` 在 `IndexReader.swift` 里。
- 设置区读数据的两条路：偏好（每次 `context.changes` 或自己写完后重读）；活着的实例上的 `FileIndex.roots` 与 `changes`（经 `context.liveInstance()` 转成 `SearchCommon` 里的协议）。只在页面可见时订阅，关页即退订（A30）。
- 添加面板里的说明两行照画板：「「不查找」对所有目录生效。」「会收录 Spotlight 里排除的位置。只记文件名，不记正文。」（FIL-01 的范围提示）。
- 「同时查正文」只是偏好，打开它不做任何事；真正查询时才问 Spotlight。
- 「搜索范围…」等从面板跳过来的入口经 `.reveal`（`RevealTarget.feature("search", anchor:argument:)`），带上要弹的面板和要选中的应用。

**组件行状态与正在运行**（样子照 BasePluginStates，由宿主画，数据经 N5 的 `activities`）

| 情况 | 「文件」组件行 | 「正在运行」页 |
|---|---|---|
| 有流、队列空 | 无 | 「目录监听　n 个目录」 |
| 队列非空 | 转圈加「n 项」 | 「目录扫描　〈目录名〉　n 项」加「暂停」 |
| 全部根都被用户暂停 | 「已暂停」加「继续」（`search.files.resumeIndex`） | 同左 |
| 系统暂缓 | 暂停符号加「内存紧张，稍后继续」等 | 同左 |
| 有根不可达、读不全、写不进去 | 侧栏画三角（算「需要处理」）；原因写在目录行上，组件行不写 | 「目录索引」加原因 |

**菜单栏**：两个组件都没有菜单行，不报 `holdings`。理由：规格列的活动行只有停止收音或录制、贴图、暂停历史；索引的暂停与继续在设置和搜索命令里。

**「权限与数据」页**：占用空间组里「目录索引　18 MB　清除…」。清除的两条路见第 7 节。画板上的「70,896 项」不在这一页显示：框架定了组件不报摘要（E5），项数只在搜索设置的目录行显示。

## 11. 性能与空闲时的零活动

| 项 | 目标或上限 | 依据 |
|---|---|---|
| 应用查询 | 内存里匹配，当场返回；首次读目录 ≤ 150 毫秒（M1 待实测） | 探针 100 个应用约 50 毫秒 |
| 文件名查询，10 万项暖查询 | P95 ≤ 100 毫秒（9.2 节） | 探针 8 至 11 毫秒。成品早先量到过 46、73、77 毫秒；机器很忙时 85 至 480 毫秒；最近发布版三次 137、100、42 毫秒，那时别的程序占着处理器，待空闲时复量 |
| 进入有 2000 项的本地文件夹 | ≤ 150 毫秒 | 测试量到约 70 至 80 毫秒 |
| 100 万项 | 只记录，不设目标 | 探针 79 至 108 毫秒，M1 上预计超线 |
| 改名可见 | 2 秒内 | 事件延迟 0.5 秒加一批核对 |
| 库大小 | 约 200 字节一项 | 探针 |
| 写连接缓存 | 8 MiB；只读连接 4 MiB；不开内存映射 | 常驻内存预算 80 MiB |
| 单批 | 2000 行或 50 毫秒 | 前台输入优先，取消最多等一批 |
| 扫描中的通知 | `changes` 至多每 0.5 秒一次 | 设置页不逐行刷新 |

- 旧库由原后台任务每批补至多 1,000 项，进度和索引一起提交，新增、改名和删除随行更新。查询耗时、写入开销和库大小见[文件搜索基准](../../../docs/research/12-file-search.md)。
- 列目录先用 `readdir` 加 `fstatat`。100 万项首扫太慢时换 `getattrlistbulk`，接口（`FileTree`）不变。

**空闲时在做什么**

| 配置 | 空闲时存在的东西 |
|---|---|
| 两个组件都开，没查过 | 什么都没有：没有实例、监听、定时器、数据库连接 |
| 查过应用 | 一个实例和内存里的应用目录（一百多条记录），没有监听 |
| 查过文件，没有添加目录 | 一个实例；面板收起后没有连接、没有在途查询 |
| 添加了目录 | 每个最外层根一条 FSEvents 流（内核推送，不轮询），可移动卷另有挂载通知。没有改动就没有唤醒 |
| 全部目录被暂停 | 没有流、没有连接 |

- 没有任何定时器和轮询。扫描进度靠批次结束时发信号，系统暂缓靠 `WorkJob.turn()` 的异步等待。
- 根里有不断变化的目录（构建输出）时事件会很密：被不查找规则挡住的路径在回调里就丢掉；同一目录在队列里只有一条。仍然偏高时在第 16 节记录。
- 图标、缩略图、Quick Look 都由面板只为可见行、选中行加载，本组不缓存任何图片。

## 12. 隐私

- 索引只有名称、父子关系、类型、时间、大小、文件号。没有正文、摘要、缩略图。
- 只扫描用户确认过的目录，开启文件组件本身不扫描任何东西（8.2 节）。此外只在用户自己进了一个文件夹、或写出它的路径并以斜杠结尾时，当场读那一层；在里面写了字而没有索引时才往下找。读到的不留。添加前写明会收录 Spotlight 排除的位置。
- 不要求完全磁盘访问，不改系统的 Spotlight 设置，不跟随符号链接走出范围，不触发云端占位文件下载。
- 被撤权、移除、离线的根，命中当场隐藏（查询时按树过滤），不等清理完成。撤权没有通知，常在这次查询里才由索引发现：文件来源收到索引的答复后按那时的目录状态重算，系统搜索给的命中不论先到后到都剔除，里面单独添加的目录照留。
- 查询文字不落盘、不进日志、不发给任何服务；本组没有网络请求。Spotlight 查询在本机系统服务里完成。面板里的「搜网页」「打开 〈网址〉」是宿主的来源（`WebSource`）：用户自己选了，才把那几个字交给默认浏览器，平时不发、不预取。
- 打开次数只在本机偏好里，记位置、次数与最近日期，不记输入过什么；设置里能关、能清。
- 改磁盘的动作只在用户选了它之后做：从不覆盖同名文件，没有永久删除。
- 别名和目录清单属于偏好（8.4 节），随「重置设置」清掉；索引属于数据，随「清除…」清掉；两者互不牵连。
- 复制路径只在用户选了这个动作时写一次剪贴板，经 `.clipboard`。

## 13. 怎样写成不显示窗口的测试

全部在包测试里完成，不启动应用、不弹面板、不碰真实的应用目录和用户文件。系统调用都在协议后面：

| 协议 | 正式实现 | 替身（放各自的测试目标，不进 `ToolkitTestSupport`） |
|---|---|---|
| `AppFolders`（列应用文件夹、读包信息） | `FileManager`、`Bundle` | `FakeAppFolders`：内存里的应用表，**记录每次枚举**，可改、可删 |
| `Workspace`（打开应用与文件、访达定位、查在跑的进程） | `NSWorkspace` | `FakeWorkspace`：只记调用，可设「这个包标识已从别处在跑」 |
| `Spotlight`（查询、探针） | `NSMetadataQuery`、`MDItemCreate` | `FakeSpotlight`：按脚本分批、乱序、卡住不回、报不可用 |
| `FileDisk`（看一眼路径、现读一层、认标志文件） | `readdir`、`fstatat` 等，只在 `DiskLane` 上调用 | `FakeDisk`：内存里的文件夹，可以永不返回 |
| `FileWork`（改名、移动、废纸篓、打开方式、终端） | `SystemFileWork`，另有只动临时目录的应用测试「文件操作」 | `FakeFileWork`：只记调用（在 `ToolkitTestSupport`） |
| `FileTree`（列目录、取文件信息） | `readdir`、`fstatat` | `World`：内存里的目录树，支持新建、改名、移动、删除、读不了、占位目录、不稳定的文件号 |
| `ChangeFeed`（事件流、事件库 UUID、当前事件号） | FSEvents | 同一个 `World`：手动投事件，可丢、可合并、可断档、可换 UUID |
| `Volumes`（在线的卷、挂载与卸载） | `URLResourceValues`、`NSWorkspace` 通知 | 同一个 `World`：两块同名不同 UUID 的盘，插拔 |
| `WorkJob.turn()`（能不能派下一批） | T05 的 `Workload`：`begin("目录索引", .background)` 得到 `WorkJob`，每批之间 `await job.turn()` | `bench.addWorkload()` 给的 `FakePressure`：手动说紧张、说缓解，用的是框架的替身 |

SQLite 用真的，库放测试自己的临时目录。时间用注入的 `now`。等待一律 `eventually`，不写固定时长。组件测试用 `Bench`，对面的组件一概不导入。

**每张卡必须有的测试**（测试名用中文写出被保证的行为）

| 卡 | 测试 |
|---|---|
| T19 | 别名与拼音找到同名应用里指定的那一份，打开与定位用的是同一条路径｜移走后刷新，别名不指向同名的另一份，别名记录还在｜没有应用查询时枚举次数为零｜一次面板会话只核对一次｜停用后到达的读取结果不提交｜同一包标识已从别处在跑时带新实例打开｜重复别名并列列出 |
| T20 | 两个目录同名文档，带目录标签只剩目标｜只有正文含的词，开了正文才出现并标「正文」｜查询乱序，旧请求的批次不覆盖新结果｜Spotlight 探针为假时出「查不了正文」提示条，名称结果还在，Spotlight 这一路的遍历计数为零｜两路同一路径只出一行｜不查找规则对两路都生效｜执行前文件已换成另一个，报失效不打开｜`lift` 与 `FileQuery.parse` 的语法表逐行 |
| T21 | 不碰 Spotlight 也能查到目标（名称、拼音、目录线索、后缀、排除）｜**随机改动对照**：对 `World` 做几百步随机的新建、改名、跨目录移动、删除，其间随机丢事件、暂停、重启，最后索引导出的路径集合与全量枚举一致｜暂停期间零枚举、零流，已有结果可查并带过期提示，执行前复核拦下已删的｜系统暂缓时不派下一批，放行后继续；用户暂停的不被放行带起来｜撤权后命中当场隐藏｜同名卷重连不认另一块盘的记录｜关闭再开启、清除、移除外层保留内层｜重建期间旧结果可查｜崩溃在批次中间（事务没提交）后重开，结果仍与全量一致 |

**规模测量**（T21，按专项文档）：1 万、10 万、100 万三档合成目录，记录首扫耗时、库大小、空闲内存、查询 P50 与 P95、改动可见延迟、峰值 CPU。合成树建在测试的临时卷位置，跑完删除。这一项标成可单独运行的套件，不随每次 `swift test`。

**只能真机验的**放 `AppTests` 并标明要人在场：真实打开应用、访达定位、文件夹面板、Spotlight 开着的机器上的名称与正文查询。平时不跑。

## 14. 每张卡的改动文件与交接

| 卡 | 拿到 | 交出 | 串行集成的行 |
|---|---|---|---|
| T19 | N1、N2（来源契约与面板）、N4（设置区）；`.clipboard`、`.preferences` | `SearchCommon`（`Names`）、`SearchApps`、`Search/Apps+Registration.swift`；没有 N7 时自带 `Workspace` 与文件夹面板的登记 | `Package.swift` 两个目标与测试；`Plugins.swift` 加 `.searchApps` 和插件头 `PluginManifest(id: "search", title: "搜索", symbol: "magnifyingglass", order: 5, components: [])` |
| T20 | T19 的 `Names`；N1、N2、N4 | `SearchCommon` 其余文件（含 `FileIndex` 协议与钥匙）、`SearchFiles`、`Search/Files+Registration.swift` | `Package.swift` 一个目标与测试；`Plugins.swift` 加 `.searchFiles` |
| T21 | T20 的 `FileIndex`、`FilesSettings`、`ExcludeRule`、`ExcludeEditor`；T05 的暂缓接口；N5（恢复与状态） | `SearchIndex`、`Search/Index+Registration.swift`（登记 `.fileIndex`；数据目录与 `WorkJob.turn()` 要的 `.workload` 都从文件组件的上下文领） | `Package.swift` 一个目标与测试；`Plugins.swift` 加 `.searchIndex` |

- **T19 的第一个提交**只有 `SearchCommon/Names.swift` 和它的测试。它一合入，T20 就可以与 T19 的其余部分并行。
- T20 交给 T21 的是协议而不是实现：T20 的测试里用 `FakeFileIndex` 走通合并、隐藏、过期提示；T21 的测试只导入 `SearchIndex` 和 `SearchCommon`。两边放在一起的只有一条 `SearchFlowTests`（主会话在三张卡都完成后加，去掉任一目标时连同这一行删掉）。
- 登记文件的样子（未编译）：

```swift
extension Registration {
    static let searchApps = Registration(plugin: "search", components: [AppsComponent.self])
    static let searchFiles = Registration(plugin: "search", components: [FilesComponent.self])
    static let searchIndex = Registration(services: { app in
        app.capabilities.register(.fileIndex) { [unowned capabilities = app.capabilities] owner in
            DirectoryIndex(context: capabilities.context(for: owner, manifest: FilesComponent.manifest))
        }
    })
}
```

- 各卡不改 `App/Shell/Search`、`App/Settings` 里已有的文件；面板与设置框架的改动由提供 N1、N2、N4 的卡做。本组在 App 里只新增三个登记文件。
- 现有的 `CommandSource` 搬到新契约后要多给 `level`（照 `CommandSearch` 的四级），由做 N2 的卡改。

## 15. 要框架提供的

**框架裁决**（以[框架扩展设计](framework.md)为准；下表原文保留作需求记录，名字与本段不同的以本段为准）

| 本组编号 | 定下来的做法 | 框架卡 |
|---|---|---|
| N1 | 采纳（E10）。类型进契约，条目类型叫 `SearchResult`；条目动作的失败标题字段叫 `failureTitle`；批次带 `failure`；面板经 `center.liftSearch` 提条件标签 | F01、F04 |
| N2、N3 | 采纳。条件标签、结果行、底栏、预览栏的外观另放 `Look/SearchParts.swift` 供别的面板复用 | F11 |
| N4 | 设置区（E7）：登记 `Registration.settings`，视图接收 `SettingsContext`。`ask` 改用 `context.prompts`；不提供 `present`，面板由设置区自己用 SwiftUI 的 `.sheet` 弹；跳转参数用 `context.takeArgument()` 取（取一次即清；设置窗开着时再来一次跳转，`context.changes` 会再发） | F06 |
| N5 | 后台恢复（E3）：清单写 `resume: "search.files.sync"`，静态方法叫 `wantsResume(_:)`（原 `hasConfirmedWork`），不另有实例方法 `resume()`。`wantsResume` 在偏好里**有任何目录**时为真，全部暂停也恢复：实例不扫描、没有流与连接，只为让「已暂停」与「继续」显示得出来（活动只问已有的实例）。`search.files.sync` 排好队列就返回，不把索引当成一次会话挂着。状态用 `Component.activities`（E4） | F01、F04 |
| N6 | 用 T05 的真实接口：能力 `.workload`，`Workload.begin` 得到 `WorkJob`，每批之间 `await job.turn()`；被暂缓时 `job.state` 是 `.deferred(原因)`，把它映射到自己的 `Activity` | T05 |
| N7 | 打开文件、访达定位、预览、选目录或应用用能力 `.files`（E6）。启动应用（可指定新实例）、查在跑的进程留在 `SearchApps` 自己的端口，测试换替身 | F07 |
| N8 | 数据分类（E5）：索引是 `.cache` 类，清除经声明里的 `clear` 交给 `search.files.clearIndex`；组件关着时宿主直接删目录。项数不进「权限与数据」页，只在本功能的设置区显示 | F05 |
| N9 | 命令的由 T08 做。应用、文件夹、文件的「固定」「取消固定」由搜索补充 E08 做，各来源存自己的，经 `SearchResult.pinnedAt` 交给面板；没有用面板统一加的办法 | — |
| N10 | 能力 `.reveal`（原 `.settingsOpener`） | F06 |

`Package.swift` 的四个目标与测试、`Plugins.swift` 的三个登记与插件头（次序 5）、三个占位登记文件已由 F03 一次加好；第 14 节「要主会话改的」一栏不再需要，本组只写 `Plugins/Search/`、`Tests/Search…/` 与 `App/Composition/Search/` 里的文件。T19 的 `Names` 在 F03 合入后即可开工，面板部分等 F11。

硬依赖标「必须」，其余写了没有时的退路。

| 编号 | 能力 | 希望的样子 | 没有时 |
|---|---|---|---|
| N1 必须 | 搜索来源契约 | 第 3 节：`sources` 清单字段、`SearchProviding`、`SearchRequest`、`SearchBatch`，`CommandCenter` 的 `searchSources` / `search` / `searchEnded`；面板的来源清单随 `center.changes` 重算 | 无法开工 |
| N2 必须 | 搜索面板扩展 | 条目：按路径加载图标、`level` 跨来源排序、预览栏（缩略图加明细）、Quick Look（空格与 ⌘Y）、描边标签附件；动作：带按键并由面板分发（⌘⏎、⌥⌘C、空格、⌘Y 登记为 `.searchPanel` 的固定键）、可抛错并用 `failureTitle` 提示、可改写查询；输入行：条件标签（调用 `lift`，退格删末位标签）、右侧控件；提示条自带文字、图标与按钮；空状态按钮；有提示条时不写「没有结果」；预览栏出现时收起行尾日期；`RowID` 稳定不变 | 无法照画板交付 |
| N3 | 选中行的归属 | 同步来源都答完后定一次默认选中（取排序后的首行），此后只有用户能改；现在是「第一个到的来源的首行」，接入应用后会选错 | 应用的精确命中可能不在选中行 |
| N4 必须 | 功能页里的设置区 | 登记时给：挂在哪个组件行下或页尾哪一组、一个接收 `SettingsContext` 的视图。`SettingsContext` 有：本组件的 `Preferences`（可读写）、`perform(动作, 输入)`（入口 `.settings`）、`changes`、`liveInstance()`、`ask(提示窗)`、`present(面板)`、跳转带来的参数。实例不因打开设置而创建 | 无法交付设置 |
| N5 | 后台工作的恢复与状态 | 启动和开启组件后，宿主对声明了的组件调用静态的 `hasConfirmedWork(偏好)`，为真才创建实例并调 `resume()`；`Component.activities`（标题、明细、运行 / 监听 / 用户暂停 / 系统暂缓加原因 / 需要处理、可用的控制动作）供组件行、侧栏筛选、「正在运行」页 | 在 `Index+Registration.swift` 里订阅 `runtime.changes`，文件组件开着且偏好里有未暂停的根就发 `search.files.sync`；组件行状态先不显示 |
| N6 | 后台退让（T05） | 每批之间 `await` 一次：放行，或给出固定枚举的原因并在解除时返回；不轮询 | `IndexPacing` 默认实现永远放行 |
| N7 | 系统工作区与文件夹面板 | `.workspace`：打开应用（可指定新实例）、打开文件、访达定位、查在跑的进程；`.folderPicker`：选一个目录或应用，响应取消。`ToolkitTestSupport` 配替身 | 协议放 `SearchCommon`，正式实现由本组的登记文件用 `NSWorkspace` 与 `Prompt` 接上 |
| N8 | 数据行的说明与清除 | 组件给一个静态函数，不建实例地报告「项数、是否可再生成、清除确认的正文」；可再生成的数据清完后按原来的开关重新开启 | 用现有通用行与通用确认；清除后组件保持关闭，用户自己再开 |
| N9 | 固定（T08） | 面板给声明了稳定编号的条目加「固定」 | 应用的更多动作里先没有这一项（后来由搜索补充 E08 补上） |
| N10 | 打开设置并定位 | `.reveal`（原写作 `.settingsOpener`）：打开某一页、滚到某一块、带一个参数给设置区 | 「设置别名…」「搜索范围…」「添加目录…」只能打开设置窗，不定位 |

## 16. 风险与待实测

| 事项 | 为什么拿不准 | 不成立时 |
|---|---|---|
| 应用里 `localizedNameKey` 是否给中文名 | 只用同样设置的探针程序试过 | 另读包里 zh-Hans 的显示名；仍没有就只按英文名，并在验收里写明 |
| 同一包标识的另一份已在运行时，带新实例打开是否真的启动所选路径 | 启动应用会打扰用户，没有试 | 先激活失败再提示「另一份〈应用名〉正在运行」，不静默激活别的副本 |
| 非沙盒应用枚举「文稿」「桌面」「下载」、外盘、网络卷里的目录，系统何时弹访问确认、拒绝后返回什么错误 | 要真机点系统弹窗 | 以实际错误码归到「无权访问」；启动补漏若会在无人操作时弹窗，改成等第一次查询或打开设置页再补 |
| ad hoc 签名重建后文件夹访问是否要重新确认 | 与总设计里录屏授权的顾虑相同 | 真机测试前用个人开发证书 |
| Spotlight 开着时：`MDItemCreate` 探针对已索引目录是否稳定非 nil；`NSMetadataQuery` 挂私有队列的批次行为；受保护目录里的结果是否被系统过滤 | 这台机器关着 Spotlight | 探针改成「查一个确知存在的名称」；批次不稳就改 `MDQuery` 加调度队列 |
| Spotlight 能否匹配拼音 | 同上 | 不承诺；拼音靠独立索引 |
| M1 8 GB 上 10 万项的 P95、100 万项的数字、首扫吞吐 | 探针在 M5 Max 上跑 | 第 11 节的退路 |
| 100 万项时父级回溯与路径拼接的耗时 | 只测了单条 0.09 毫秒 | 目录路径缓存改成按树预热 |
| 整词拼音的多音字准确率 | 只看了十几个词 | 记录样本错误率；错得多再评估读音表 |
| 超大目录移动后的深核对 | 一次目录改名会重看整棵子树 | 在线事件且文件号可靠时改成只核对目录本身一层 |
| 构建目录这类高频改动对空闲 CPU 的影响 | 没有长时间观测 | 对连续触发的目录加退避（同一目录两次核对至少隔 2 秒） |
| 网络卷、exFAT 的文件号稳定性与事件 | 没有设备 | 这类卷不做认领、不起流，只手动刷新 |
| 面板拖入、固定、「功能未开启」行与本组条目的配合 | 归 T08、T09 | 本组只保证条目编号稳定、动作可枚举 |
| 结果里的图片交给编辑、识字 | 已由搜索补充 E07 做：编辑、识字、钉住、转成动图，由各功能自己登记，功能关着就不列 | 真的编辑窗口、贴图没有一起试过，见第 17 节 |

## 17. 真机待验清单

下面的都**没有验证**。要弹系统窗、动别的应用或占用屏幕，等用户同意后在真机上逐项记「是」或「否」。前五组对应搜索规格验收标准里的真机五条，最后六组对应搜索补充。

| 组 | 逐项 | 不成立时 |
|---|---|---|
| 授权窗 | 没给过权限时进入「文稿」：出现授权窗时面板不收；点允许后面板还在、内容列出；点不允许后写「没有权限」；首次选目录点「开始」后接连弹几个窗，面板也不收 | 改成先说明再读 |
| 废纸篓 | 移到废纸篓后点「撤销」回到原处，macOS 15 与当前系统各一次；主菜单「撤销」与 ⌘Z 一样 | 撤不回来就改成先确认（搜索规格决策 12） |
| 简介、分享、⇧⌘Q | 「显示简介」调得起访达的简介窗；分享菜单贴着面板弹出，点回原应用时收起、不抢键盘，按 Esc 时键盘回面板；⇧⌘Q 在动作层里收得到、不触发注销 | 前两项试成了才把 `hasTriedInfo`、`hasTriedShare` 改成 `true`；⇧⌘Q 不成就一直不设键 |
| 拖出 | 结果行拖到访达与聊天窗口；指针出了面板边缘面板就让开，放成了收起，没放成回来；不把它当成交入 | 只留「复制文件」 |
| 旁白 | 念得出组名、条数与「文件夹」；自定操作的次序与动作层一致 | 改标签 |
| 面板与别的窗口 | 右键菜单弹出时面板不收；选文件夹窗口关掉后键盘回到面板；已切到别的应用时不抢 | 查 `opensWindow` 的处理 |
| 输入 | 动作层里用中文输入法打字、滚动条拖得动；改名时把文件拖到名称框里不出错 | 按现象修 |
| 应用的操作 | 真的退出（含有没保存的内容时）、强制退出、隐藏、显示包内容；iPhone、iPad 应用也试 | 该类应用不给这一项 |
| 终端与打开方式 | 系统「终端」与换过的终端都停在对的文件夹；「打开方式」列得出应用与图标，「选其他应用…」能用 | 按现象修 |
| 云盘、外盘 | iCloud 没下载的文件夹写「还在云端」、不触发下载；网络盘断开时面板不卡，写「磁盘未连接」 | 按现象修 |
| 从访达过来 | 服务菜单「在 Popdo 里搜索」只在选中文件夹时出现；Popdo 没运行时也收得到；选了几个只搜第一个；收起后焦点回访达。另有五项收一个文件：「用 Popdo 处理…」和编辑、提取文字、钉住、转成动图（[右键菜单](../../context-menu/spec.md)第 4、5 节），真机逐项见[能力测试清单](../../../docs/status/device-tests.md)搜24 至搜27 | 按现象修 |
| 系统搜索 | 在开着 Spotlight 的机器上，名称、正文、`种类:代码` 都有命中，与独立索引一致 | 见第 16 节 |
| 外观 | 换过系统强调色后，选中行、模式、勾选在真窗口里看得清，深浅色各一次 | 改颜色 |
| 整个个人文件夹 | 点「开始」加上它：记下项数、首次扫描用时、索引大小、查询快慢 | 超过 10 万项又慢于 100 毫秒，报给用户改默认勾选 |
| 接连授权 | 桌面、文稿、下载各问一次，三个窗点完面板与词都在；拒绝桌面后设置写「「桌面」读不了」，「去允许」打开的是「文件与文件夹」那一页 | 按现象修 |
| 加 iCloud 云盘 | 会不会另外问授权；扫描后没下载的文件仍没下载 | 改说明或不列 |
| 拔插外接盘 | 目录、固定、别名的结果随拔插隐藏又回来；盘没插时，固定的文件与文件夹写「磁盘未连接」，固定的应用写「不在了」 | 按现象修 |
| 加着整个个人文件夹时空闲 | 资源库一直有变化时，处理器占用没有明显升高 | 见第 16 节构建目录一行 |
| 图片交给别的功能 | 从结果里选编辑、识字、钉住、转成动图，真的窗口打开，原文件不变 | 按现象修 |
