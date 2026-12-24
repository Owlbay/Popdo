# 框架扩展设计：插件共用的扩展点、裁决与并行约定

供框架卡 F01 至 F12 的实现者，以及八个插件团队共同遵守。需求以 [spec.md](../spec.md) 为准，写法沿用[总设计](../design.md)。本文把八份插件设计（同目录的 search、clipboard、ocr、translate、speech、record、windows、host）向框架提的需求合并成一组最小的扩展点，裁决它们之间的矛盾，并定下并行开发时谁改哪个文件。另一份还是草稿的「全部快捷键」设计（`specs/shortcut-map/spec.md`，在 `shortcut-map` 工作树里）提的 F1 至 F10 也一并对齐，但它的目标不在本轮预建之列。

约束只有一条：**契约只增不改**。新字段都排在构造器末位并带默认值，新协议要求都带默认实现，`contractVersion` 不升；截图三个组件不改一行也照常构建、照常工作。文中的 Swift 声明都**未编译**，签名以 F01 落地后的源码为准。

**核实状态**（2026-12-24，macOS 27.3，Swift 6.4.4；只读源码与无界面命令行，没有运行应用、测试或任何带窗口的程序）

| 事项 | 怎么核实的 | 结果 |
|---|---|---|
| SwiftPM 对空目标目录 | 临时小包（`scratchpad/design/framework/emptytarget`），`swift package describe` 与 `swift build` | 库产品里的目标目录为空时报错 `target 'B' referenced in product 'P' is empty`；放一个只有注释的 `.swift` 就能构建。空的测试目标只有警告，放一个 `import Testing` 的文件后警告消失 |
| 依赖检查怎样认模块 | 读 `Tests/ContractsTests/DependencyTests.swift` | 只认 `Core/*`、`Services/*`、`Shared/*`、`Plugins/<插件>/<一层子目录>`。组件可导入 `Contracts`、同插件 `Common`，以及 `Package.swift` 里**同一行** `component("模块"…)` 写了名字的服务或共享目标；`Look` 只许用系统框架；别的共享目标可以导入契约与服务（T13 的 `RequestReview` 已是先例） |
| 路由现在认哪些入口 | 读 `CommandRouter.swift` | `ownEntries` 写死六个，`Handoff.surfaces` 写死三个；`Handoff.actions` 滤掉调用方自己的动作，`perform` 不滤；宿主入口失败走 `onFailure`，交接来的失败抛回发起方 |
| 现有组件会不会被新规则碰到 | `grep` `Plugins/Capture` | 没有 `usesTarget: true` 的动作，没有 `.control(.pause)` 的动作，没有对 `SessionControl`、`FailureCode` 的穷举 `switch`。`FailureCode` 加值已有先例（T13 加了 `external`） |
| 「需要处理」现在怎么算权限 | 读 `PluginCenterModel.swift` 第 130 行 | 只看动作的 `permissions`，清单里另写的权限不算 |
| `triggers` 的类型 | 读 `Manifest.swift` | `Set<Trigger>`，没有次序，所以「新绑定默认按住」必须另加字段 |
| 没有组件的插件头 | 读 `Plugins.swift` | `plugins(from:_:)` 会滤掉，所以八个插件头可以一次加全而不出现在界面上 |
| 菜单常用项里写了还没交付的动作 | 读 `StatusMenu.swift`、界面规格第 5 节 | 不可用的不列；固定次序是搜索、区域截图、截图识字、文字翻译 |
| T05、T11、T13 的真实接口 | 只读三个工作树 `base-workload`、`base-microphone`、`base-external` 的源码与 `git diff` | 见第 4 节。三者各改了 `Package.swift` 与 `Plugins.swift` 一两行 |
| `INFOPLIST_FILE` 与 `GENERATE_INFOPLIST_FILE = YES` 同时设置时合并 | 没构建 | **待实测**，F03 第一步做；不合并时的退路见第 6 节 |
| 辅助功能授权变化有没有通知 | 没测 | **待实测**（分布式通知 `com.apple.accessibility.api`）；收不到时只在请求结束与本应用回到前台时重查 |

## 1. 全貌

先走一个例子：用户打开「剪贴板历史」面板，选中一张图按 ⌘E 交给编辑；面板里另一条提示「收藏占满了」，点「管理收藏」。

```mermaid
sequenceDiagram
    participant RD as 恢复驱动（宿主，E3）
    participant R as CommandRouter
    participant H as 历史组件
    participant N as 提示（宿主，E6）
    participant E as 编辑组件
    Note over RD: 启动完成。清单写了 resume，wantsResume 读偏好为真
    RD->>R: start(clipboard.history.watch, 入口 .resume)
    R->>H: 创建实例，perform：开始记录
    H->>R: activities = [记录剪贴板 · 复制时]（E4，菜单与「正在运行」页据此显示）
    Note over H: 用户打开面板，选中图片按 ⌘E
    H->>R: handoff.actions(at: .resultPanel, for: .image)（E1）
    R-->>H: 编辑、钉住、识字（各自在 entries 里写了 .resultPanel；没开的不在）
    H->>R: handoff.perform(编辑, at: .resultPanel, 图像)
    R->>E: perform
    Note over H: 又复制了一张大图，放不下
    H->>N: notices.show(「已复制，但没有存进历史」[管理收藏])
```

怎么看：组件只做三件事——在清单里**声明**（入口面、恢复动作、数据分类、标题），向能力表**领用**宿主能力（询问、提示、定位、文件、数据目录、快捷键、权限），在自己的登记文件里**登记**界面上的附属物（设置区、开启前确认、维护）。其余都由框架按声明算出来。

```mermaid
flowchart LR
    subgraph 清单里声明
      A1[surfaces · isShared · resume]
      A2[data · optionalPermissions]
      A3[failureTitle · entryTitles · scopeTitles · prefersHold · staysInSelection · sources]
    end
    subgraph 能力表里领用
      B1[.prompts .notices .files]
      B2[.reveal .shortcuts .permissions]
      B3[.dataFolder .selectionAccessory]
    end
    subgraph 登记文件里登记
      C1[settings · beforeEnable · maintenance · launch]
    end
    A1 --> R[路由与运行时 F04]
    A2 --> D[数据与权限 F05 F08]
    A3 --> U[菜单、快捷键页、搜索、失败提示 F09 F10 F11]
    B1 --> S[宿主实现 F07]
    B2 --> T[宿主实现 F06 F08 F09]
    B3 --> V[F05 F12]
    C1 --> W[设置窗与装配 F03 F06]
```

规则四条：

1. **能声明的不写代码，能领用的不自己造**。失败标题、界面名、常用项次序这类以前要主会话改 App 文件的东西，改成清单字段。
2. **跨插件共用的入口常量在 `Contracts`，只给自己用的在自己的目标里并写进清单 `surfaces`**。
3. **一个组件要拆成几个目标时，多出来的目标做成「可缺席的能力」**，不引入「组件的部分」这种新概念。
4. **设置区、确认、维护都不创建组件实例**（MOD-01、MOD-03）。它们拿到的是 `SettingsContext`，不是实例。

## 2. 扩展点

十三项。前十项是契约与宿主能力，后三项是宿主界面。每项写：做什么、放哪里、谁实现、谁用、与现有契约的关系。

| # | 扩展点 | 目标与文件 | 实现 | 使用 | 与现有契约 |
|---|---|---|---|---|---|
| E1 | 入口面：`EntryID.resultPanel`、`.pipeline`、`.settings`、`.resume`；`ComponentManifest.surfaces` | `Contracts/Identifiers.swift`、`Manifest.swift`；`CommandRouting/CommandRouter.swift` | F01、F04 | 剪贴板、识字、翻译、听写、录制、长截图、窗口 | 新常量、新字段（默认空）。原六个宿主入口、三个交接入口不变 |
| E2 | 插件公共部分：`ComponentManifest.isShared`；公共部分的控制动作作用于同插件的会话 | `Manifest.swift`；`PluginRuntime.swift`、`CommandRouter.swift`；功能页 | F01、F04、F06 | 翻译（面板）、录制（暂停或继续、停止） | 新字段（默认假）。没有公共部分的插件行为不变 |
| E3 | 后台恢复：`ComponentManifest.resume`、`Component.wantsResume(_:)`；关着时的维护 | `Manifest.swift`、`Component.swift`；`App/Shell/ResumeDriver.swift`；`Registration.maintenance` | F01、F04、F05 | 剪贴板、目录索引、窗口吸附、录屏恢复 | 新字段（默认 nil）、协议新增带默认实现的静态方法 |
| E4 | 进行中的工作：`Component.activities`、`CommandCenter.activities`；`Holding.detail`、`more`；`SessionStatus.clock`；`Ledger.changes` | `Contracts/Activity.swift`、`Component.swift`、`Invocation.swift`、`Ownership.swift`、`Hosting.swift` | F01、F04 | T06、菜单、功能页；剪贴板、目录索引、识字、窗口、录制、听写提供 | 协议新增带默认实现的属性；结构新增末位默认参数 |
| E5 | 数据目录与分类：`DataClass`、`DataDeclaration`、`ComponentManifest.data`、能力 `.dataFolder` | `Contracts/HostPlaces.swift`、`Manifest.swift`；`PluginRuntime/DataVault.swift`；`App/Shell/System/SystemDataFolder.swift` | F01、F05 | 剪贴板、目录索引、录屏、长截图；T06 | `storedData` 保留；`DataVault` 现有三个方法不变，另加按类的 |
| E6 | 宿主能力六把钥匙：`.prompts`、`.notices`、`.files`、`.reveal`、`.shortcuts`、`.permissions` | 协议在 `Contracts/HostDialogs.swift`、`HostPlaces.swift`、`HostKeys.swift`；实现在 `App/Shell/System/` | F01；F06、F07、F08、F09 | 见下文各小节 | 全是新协议、新钥匙。`PermissionAccess` 仍不发给组件 |
| E7 | 设置区、开启前确认：`SettingsContext`；`Registration.settings`、`beforeEnable` | `Contracts/Settings.swift`；`App/Composition/Registration.swift`、`App/Settings/Features/` | F01、F03、F06 | 八个插件全部 | 新类型。功能页现有的开关、键帽、警告条不变 |
| E8 | 清单增补：`failureTitle`、`entryTitles`、`scopeTitles`、`optionalPermissions`、`prefersHold`；`Invocation.trigger`；`FailureCode.told`；`Catalog.currentID(for:)`；`ContentVersion.isClosed`、`sharesSource(with:)`；`KeyCombo` 的显示文字 | `Manifest.swift`、`Invocation.swift`、`Catalog.swift`、`Content.swift`、`Contracts/KeyCombo+Text.swift` | F01；读它们的是 F06、F09、F10 | 全部插件 | 新字段都带默认值；`FailureCode` 加一个值 |
| E9 | 快捷键与目标窗口：按下时填 `Invocation.target`、按组件暂停、重新核对、`prefersHold` 生效 | `Hotkeys/HotkeyCenter.swift`、`App/ShortcutSettings/`、`StillCapture/FrontWindow.swift` | F09 | 窗口、听写、「全部快捷键」 | `HotkeyCenter` 新增方法与属性，已有的不变 |
| E10 | 搜索来源：`ComponentManifest.sources`、`SearchProviding`、`SearchRequest`、`SearchBatch`、`SearchItem`；`CommandCenter.search…` | `Contracts/SearchSource.swift`、`Hosting.swift`；`CommandRouter.swift`；`App/Shell/Search/` | F01、F04、F11 | 应用、文件；宿主的命令、功能、交入三个来源 | 新字段、新协议。`SearchItem` 从 App 搬进契约，App 里那份删掉 |
| E11 | 选区附属卡：能力 `.selectionAccessory`、`ActionDescriptor.staysInSelection` | `Services/Selection/SelectionAccessory.swift`、`Manifest.swift`；`Plugins/Capture/Shot/` | F01、F12 | 补卡「选区内识字与翻译结果」 | 新能力、新字段（默认假）。`SelectionSession.attach` 不变 |
| E12 | 外观基础件：`FloatingPanel`、`StatusStrip`、`ShortcutCap`、`StatusMark`、`CardGroup` 标题行右侧位；不上屏排版 `Offscreen` | `Shared/Look/` 新文件与 `Settings.swift`；`TestSupport/Offscreen.swift` | F02 | 听写、录制、窗口、剪贴板、识字、「全部快捷键」、宿主各页 | 只加不改 |
| E13 | 菜单与失败提示按声明生成：常用项次序一次写全、动作多的组件收进子菜单、活动打勾、`Holding.detail`、`failureTitle`、`.told` 不弹窗 | `App/Shell/StatusMenu.swift`、`FailureNotice.swift` | F10 | 全部插件 | 现有菜单行不变 |

### E1 入口面

```swift
// Contracts/Identifiers.swift
extension Identifier where Tag == EntryTag {
    /// 组件自己的结果窗或面板：识字校对窗、翻译面板、听写结果、录制结果窗、长截图完成窗、历史面板。
    public static var resultPanel: Self { "resultPanel" }
    /// 组件之间不带界面的调用（截图翻译先取识别行）。
    public static var pipeline: Self { "pipeline" }
    /// 设置区发起。只有宿主能用。
    public static var settings: Self { "settings" }
    /// 启动后、开启后的后台恢复。只有宿主能用。
    public static var resume: Self { "resume" }
}
// ComponentManifest 末位新增 surfaces: [EntryID] = []
```

| 路由里的集合 | 现在 | 改成 |
|---|---|---|
| 宿主认作「自己界面」的入口 | 菜单、搜索、快捷键、选区工具栏、编辑工具栏、贴图菜单 | 再加 `.resultPanel`、`.pipeline`、`.settings`、`.resume`，以及目录里全部组件声明的 `surfaces` |
| 交接允许的入口 | 选区工具栏、编辑工具栏、贴图菜单 | 再加 `.resultPanel`、`.pipeline`，以及**调用方自己**清单里的 `surfaces` |

- `handoff.actions(at:for:target:)` 仍然不含调用方自己的动作；`handoff.perform` 可以发起自己的动作（现状如此，这次只是入口放开）。吸附松手、布局面板、「重录」就是这样重新发起自己的动作。
- 想出现在别人结果面板里的动作，在 `entries` 里写 `.resultPanel`；面板按内容类型取：`.image` 得到编辑、钉住、识字，`.lines`、`.text` 得到翻译、钉住、校对，`.video` 得到转成动图。对方没开就取不到，按钮自然不出现。
- 不提供「按用途找动作」。确实要把某个固定键绑到某一个动作（历史面板的 ⌘E）时，允许比较动作编号字符串，仅此一种用途；取不到就没有这个键。
- `.settings`、`.resume` 进来的调用失败时路由不调 `onFailure`，改调新增的 `onUnattendedFailure`（装配处接到功能页的记录，不弹窗）。理由：设置区自己显示原因，启动恢复不该弹窗。
- F04 顺手给截图的「编辑」「钉住」在 `entries` 里加 `.resultPanel`（两处各一个词，不加也不影响它们现有行为）。

### E2 插件公共部分

```swift
// ComponentManifest 末位新增 isShared: Bool = false
```

- 公共部分是一个没有自己开关的组件：同插件里任何一个普通组件开着，它就可用；最后一个关掉时，它走同样的停用流程（等在途调用、`shutdown()`、查账）。`SwitchBook` 不记它，首次打开与功能总页不把它算进组件数。
- 功能页上它没有组件行，它的动作排在组件卡之前（画板 LangSetTrans 的第一张卡）。
- 公共部分里角色是 `.control(…)` 的动作，作用于**同插件任一组件**最近的那个支持该控制的会话。`.control(.pause)` 在该会话已暂停（`status.paused`）时改发 `.resume`，所以「暂停或继续」只要一个动作。
- 只有公共部分、没有普通组件的插件不列出（`Plugins.plugins(from:_:)` 的过滤条件相应改成「至少有一个非公共组件」，F03 做）。

### E3 后台恢复与关着时的维护

```swift
// ComponentManifest 末位新增 resume: ActionID? = nil      本组件的一个动作，entries 含 .resume
public struct ResumeProbe { public let preferences: any Preferences; public let folder: (DataClass) -> URL? }   // 目录不存在返回 nil，不创建
// Component 协议新增，带默认实现：
static func wantsResume(_ probe: ResumeProbe) -> Bool   // 默认 true
```

```mermaid
flowchart TD
    A[启动完成（非恢复模式），或某组件刚被开启] --> B{清单写了 resume?}
    B -->|否| Z[不创建实例，照旧等第一次调用]
    B -->|是| C{wantsResume（读偏好与目录，不创建实例）}
    C -->|否| Z
    C -->|是| D["center.start(resume 动作, 入口 .resume)"]
    D --> E[路由照常查开关与能力、创建实例、perform]
    E -->|失败| F[记到功能页，不弹窗]
```

| 组件 | `resume` | `wantsResume` 为真的条件 |
|---|---|---|
| `clipboard.history` | `clipboard.history.watch`（新增，不列出） | 已同意且没有暂停 |
| `search.files` | `search.files.sync` | 偏好里有没暂停的目录 |
| `windows.layout` | `windows.sync` | 用默认实现（恒为真）：要靠活实例的 `availability` 在权限被拒时放开键 |
| `record.video` | `record.video.recover` | `.recovery` 目录非空 |

关着但留有数据的组件（现在只有剪贴板历史的到期清理）：登记文件给 `Registration.maintenance[组件]`，宿主在启动完成、系统唤醒、日期变更（系统通知，不设定时器）时各调用一次，传 `SettingsContext`。只在组件关着时调用；开着时由实例自己清。

### E4 进行中的工作

```swift
// Contracts/Activity.swift
public struct Activity: Sendable, Identifiable, Equatable {
    public enum State: Sendable, Equatable { case running, listening, paused, deferred(DeferralReason), attention(String) }
    public var id: String, title: String, symbol: String
    public var detail: String?          // 「3 个目录」「3 / 8 段」「复制时」
    public var fraction: Double?
    public var state: State
    public var control: ActionID?       // 本组件的一个动作：暂停、继续或取消
}
// Component 协议新增（默认 []）：var activities: [Activity] { get }          只问已存在的实例
// CommandCenter 新增（默认 []）：var activities: [(component: ComponentID, activity: Activity)] { get }
// Holding.init 末位新增 detail: String? = nil, more: [ActionID] = []；count 为 0 时不画徽章
public struct SessionClock: Sendable, Equatable { public var elapsed: Duration; public var runningSince: ContinuousClock.Instant? }
// SessionStatus.init 末位新增 clock: SessionClock? = nil
// Ledger 新增 changes：占用增减后在主线程合并发一次
```

- 一种类型管三件事：常驻监听（`listening`）、后台作业（`running` 加 `fraction`）、被系统暂缓（`deferred`，原因就是 T05 的 `DeferralReason`）。host.md 原来的 `Watch` 与 `Job` 并进来，组件在 `WorkJob.state` 变化时自己更新对应的 `Activity`，页面不直接读 `WorkCenter.jobs`，避免一件事出两行。
- 组件的活动或保持项变了，照现有做法调 `handoff.changes.send()`。
- 时长不靠每秒 `report`：会话带 `clock`，只在开始、暂停、继续、收尾时各报一次，菜单栏图标按时钟自己算（补卡「菜单栏活动状态」）。

### E5 数据目录与分类

```swift
// Contracts/HostPlaces.swift
public enum DataClass: String, Sendable, CaseIterable, Codable { case content, cache, recovery }
public struct DataDeclaration: Sendable, Equatable {
    public var kind: DataClass, title: String
    public var clear: ActionID?       // 组件开着时，「清除…」改为发起它（确认框、保留什么由组件定）
    public var recover: ActionID?     // 只用于 .recovery：「恢复…」发起它
}
// ComponentManifest 末位新增 data: [DataDeclaration] = []；storedData 保留，只写了它的组件整体算 content
@MainActor public protocol DataFolder: AnyObject {
    /// `Data/<组件编号>/<类>/`，按需创建，权限 0700。组件停用后抛 `.disabled`。
    func url(_ kind: DataClass) throws(ActionError) -> URL
}
extension Capability where Service == any DataFolder { public static var dataFolder: Self { Self("host.dataFolder") } }
// DataVault 新增：directory(for:kind:)、bytes(of:) -> [DataClass: Int]、erase(_:kind:)
```

| 类 | 是什么 | 「权限与数据」页行尾 | 清除之后 |
|---|---|---|---|
| `content` | 用户留下的内容 | 「清除…」，要确认 | 组件保持关闭（现有流程） |
| `cache` | 能再生成（目录索引、长图分块） | 「清除」 | 按原来的开关重新开启，随后由 E3 恢复 |
| `recovery` | 没录完的片段 | 「恢复…」 | 任何「清除」都不碰它 |

不提供「组件报摘要」「让活实例放手」两个方法：摘要放在各自的设置区里，清除一律走现有的「先停干净再删」。登记文件里要目录时写 `SystemDataFolder(vault: app.data, owner: owner).url(.cache)`，不再直接碰 `app.data`。

### E6 宿主能力

```swift
// Contracts/HostDialogs.swift
public struct Question: Sendable {
    public struct Row: Sendable { public var symbol: String, title: String, text: String }
    public struct Option: Sendable { public var id: String, title: String }
    public struct Choice: Sendable { public var label: String, options: [Option], selected: String }
    public struct Button: Sendable { public enum Role: Sendable { case primary, normal, destructive, cancel }
                                     public var id: String, title: String, role: Role }
    public var title: String, detail: String?
    public var rows: [Row] = [], choice: Choice? = nil      // 说明式的确认（「从现在起记录复制的内容？」）
    public var buttons: [Button]                             // 至多三个，恰好一个 .cancel
}
public struct Answer: Sendable, Equatable { public var button: String; public var choice: String? }
@MainActor public protocol Prompts: AnyObject {
    /// 不阻塞。设置窗开着就贴在上面，否则居中。Task 取消时收起并按 `.cancel` 那个按钮返回。
    func ask(_ question: Question) async -> Answer
}

public struct Notice: Sendable {
    public enum Tone: Sendable { case done, plain, warning }
    public enum Place: Sendable { case pointer, near(CGRect), screenTop }
    public var title: String, detail: String? = nil, tone: Tone = .plain, place: Place = .pointer
    public var button: String? = nil       // 至多一个按钮
    public var stays = false               // false：约 4 秒后自己收起
    public var key: String? = nil          // 同一个 key 的新提示顶掉旧的
}
@MainActor public protocol Notices: AnyObject {
    /// 不激活、不收键盘，旁白念一次。凭据结束即收起；组件停用时自动收起。
    @discardableResult func show(_ notice: Notice, onButton: (@MainActor () -> Void)?) -> Subscription
}

// Contracts/HostPlaces.swift
public struct FilePick: Sendable { public enum Kind: Sendable { case file([String]), folder, application }   // file 的参数是类型标识
                                    public var kind: Kind, message: String? = nil, startAt: URL? = nil }
@MainActor public protocol FileAccess: AnyObject {
    /// 面板开着时 Task 被取消：收起并抛 `.cancelled`。
    func pick(_ request: FilePick) async throws(ActionError) -> FileRef
    /// 用户选好位置后，`write` 写到同卷的临时文件，成功再替换；取消或失败不留半成品。`onChosen` 的含义同 `ImageFiles.save`。
    func save(suggestedName: String, type: String, onChosen: @escaping @MainActor () -> Void,
              write: @escaping @Sendable (URL) async throws -> Void) async throws(ActionError) -> FileRef
    func open(_ file: URL) async throws(ActionError)        // 用默认应用打开
    func reveal(_ files: [URL])                             // 在访达中显示
    func preview(_ file: URL)                               // Quick Look
}

public enum RevealTarget: Sendable, Equatable {
    case feature(PluginID, anchor: String? = nil, argument: String? = nil)   // 功能页；anchor 是页内的一块，argument 交给设置区
    case component(ComponentID)                 // 所属功能页里的这个组件行（「去开启」）
    case shortcuts, shortcut(ActionID)          // 「快捷键」页；或其中这个动作那一行
    case keyPreset(ComponentID)                 // 这个组件全部建议键的批量预检面板
    case permission(Permission)                 // 没问过：走说明窗再请求；问过没给：打开系统设置对应面板
    case services(purpose: String? = nil)       // 「服务」页；purpose 用 T13 `ServicePurpose` 的原始值
    case running, general
}
@MainActor public protocol Revealing: AnyObject { func reveal(_ target: RevealTarget) }

// Contracts/HostKeys.swift
@MainActor public protocol Shortcuts: AnyObject {
    var changes: ChangeSignal { get }
    /// 现在按下就有用的全局键；没绑、关闭、冲突为 nil。只读，任何动作都可以问。
    func combo(for action: ActionID) -> KeyCombo?
    /// 本组件的全局键是否被用户整体暂停（窗口布局的「快捷键」开关）。
    var isOwnPaused: Bool { get set }
    /// 领一个占用：期间本应用的全局键全部撤下，凭据结束即恢复。与快捷键页录键走同一条路。
    func pauseGlobalKeys() -> Subscription
}
@MainActor public protocol PermissionGate: AnyObject {
    var changes: ChangeSignal { get }
    func isGranted(_ permission: Permission) -> Bool
    func wasAsked(_ permission: Permission) -> Bool
    /// 用清单里写的用途说明，走宿主同一套说明窗与系统请求。清单 `permissions` 里没有的权限抛 `.notAccepted`。
    func request(_ permission: Permission) async throws(ActionError) -> Bool
}
```

钥匙：`.prompts`（`host.prompts`）、`.notices`（`host.notices`）、`.files`（`host.files`）、`.reveal`（`host.reveal`）、`.shortcuts`（`host.shortcuts`）、`.permissions`（`host.permissions`）。都按 Owner 各发一份，有副作用的方法先 `owner.checkActive()`。

| 钥匙 | 谁用 | 说明 |
|---|---|---|
| `.prompts` | 搜索、剪贴板、录制、长截图、窗口；`SettingsContext` 里也是它 | 宿主的 `Prompt` 包一层。异步代码里仍然不许 `runModal` |
| `.notices` | 剪贴板、识字取字、窗口 | 听写的收音浮条、录制条不是它，那是组件自己的面板，用 E12 的 `FloatingPanel` 与 `StatusStrip` |
| `.files` | 搜索、录制、长截图、宿主的交入 | 图片仍用现有 `ImageFiles`。启动应用、查在跑的副本只有应用搜索用，留在 `SearchApps` 里 |
| `.reveal` | 除宿主外的全部插件 | 取代各组的 `.settingsOpener`、`SettingsLink`、`host.settingsLink`、`SettingsRouter`、`openSettings(page:)` |
| `.shortcuts` | 听写、窗口、「全部快捷键」 | 改键仍只在「设置 → 快捷键」一处（CTL-02），这里只读、暂停，不能绑 |
| `.permissions` | 听写、窗口 | 只放行组件自己清单里写了用途的权限。动作级的 `permissions` 照旧由路由在 `perform` 前请求 |

`KeyCombo` 的显示文字（`displayText`、`spokenText`、`keyText`、`searchNames`）从 `App/Shell/KeyComboText.swift` 搬到 `Contracts/KeyCombo+Text.swift`。理由：`KeyCombo` 本来就是契约类型，服务、组件、App 三层都要显示它，三层都能导入的只有契约。

### E7 设置区与开启前确认

```swift
// Contracts/Settings.swift
@MainActor public final class SettingsContext {
    public let component: ComponentID
    public let preferences: any Preferences        // 本组件的偏好，可读写
    public let changes: ChangeSignal               // 开关、偏好、活实例、绑定任一变化
    public let argument: String?                   // `.feature(…, argument:)` 带来的参数，读一次即清
    public let prompts: any Prompts, reveal: any Revealing, permissions: any PermissionGate, shortcuts: any Shortcuts
    public var isEnabled: Bool { get }
    public func liveInstance() -> (any Component)?           // 只取已有的，不创建
    public func folder(_ kind: DataClass) -> URL?            // 不存在返回 nil，不创建
    /// 领用本组件清单里声明过的能力，身份是宿主组件，设置窗关闭即作废。只应调用只读方法。
    public func service<S>(_ key: Capability<S>) throws(ActionError) -> S
    /// 以 `.settings` 入口发起本组件的动作并等到终态。失败原样抛回，宿主不另弹提示。
    @discardableResult public func perform(_ action: ActionID, input: Content = .empty) async throws(ActionError) -> Content
}

// App/Composition/Registration.swift（应用层）
struct SettingsSection {
    enum Slot { case below, trailing, page(order: Int) }   // 所属组件行下方的几行｜行尾｜组件卡之后的一块
    var component: ComponentID                              // 给它哪个组件的 SettingsContext；公共部分也可以
    var slot: Slot
    var view: @MainActor (SettingsContext) -> AnyView
}
// Registration 新增字段：
//   settings: [SettingsSection] = []
//   beforeEnable: [ComponentID: @MainActor (SettingsContext) async -> Bool] = [:]     返回假则开关不动
//   maintenance: [ComponentID: @MainActor (SettingsContext) async -> Void] = [:]
//   launch: @MainActor (Composition) -> Void = { _ in }                               启动完成时接一次线（如系统服务菜单的处理者）
```

- 视图写在插件自己的目标里（`Settings/` 子目录），用 `Look` 的 `CardGroup`、`SettingsRow`、`WarningBar` 搭；登记文件只写一行把它接上。只有一种写法，不另做「声明式设置项」：一个开关或单选本来就是几行 SwiftUI。
- 组件关着时设置区照常显示（「留有 128 条」「目录」一组），所以它不能依赖实例。要活实例上的东西用 `liveInstance()` 转成本插件 `Common` 里的协议；要别的能力（麦克风设备、服务目录）用 `service(_:)`。
- 设置区里要放某个动作的键帽，用 `Look.ShortcutCap(action:)`：它经环境值向宿主取与快捷键页同一份控件，绑定、冲突文字都是宿主的。
- 服务不单独登记设置。服务自己的设置（如 `LiveCapture` 的倒计时）由用它的插件放进自己的设置区：视图经 `context.service(.liveCapture)` 读写服务公开的属性，值仍存在 `service.<服务名>` 的偏好里。
- 开启前确认只有一条路：功能页的开关、首次打开窗、`RevealTarget.component` 的「去开启」，开启前都先调 `beforeEnable[组件]`。组件内部仍要自己守住「没同意就不工作」，因为测试台不走这条路。

### E8 清单增补

| 字段 | 位置 | 默认 | 读它的 |
|---|---|---|---|
| `failureTitle: String?` | `ActionDescriptor` | nil（「没有完成」） | `FailureNotice`；原来写死的表留作回退 |
| `entryTitles: [EntryID: String]` | `ActionDescriptor` | 空 | 交入列表、系统服务（「作为原文翻译」「翻译所选文字」） |
| `prefersHold: Bool` | `ActionDescriptor` | 假 | 快捷键页：新绑定默认按住 |
| `staysInSelection: Bool` | `ActionDescriptor` | 假 | 截图组件：交接后选区不收场（E11） |
| `scopeTitles: [ScopeID: String]` | `ComponentManifest` | 空（退回组件标题） | 固定按键页 |
| `optionalPermissions: Set<Permission>` | `ComponentManifest` | 空 | 「需要处理」= 问过仍没给的（动作权限 ∪ 清单权限）− 可选权限 |
| `trigger: ActionDescriptor.Trigger?` | `Invocation` | nil | 听写：按住还是点按 |
| `FailureCode.told` | `Invocation.swift` | — | 组件已在自己的界面交代过：功能页照记，宿主不弹窗 |
| `Catalog.currentID(for:)` | `Catalog.swift` | — | 常用项、别名里的旧动作编号 |
| `ContentVersion.isClosed`、`sharesSource(with:)` | `Content.swift` | — | 识字：区分「改过」与「来源关了」、复用同源窗口 |

### E9 快捷键与目标窗口

```swift
// HotkeyCenter 新增
public var target: () -> ScreenTarget? = { nil }      // 按下时为 usesTarget 的动作取前台窗口，填进 Invocation.target
public func setPaused(_ paused: Bool, for component: ComponentID)   // 存偏好 host.hotkeyPauses；状态是 .suspended(nil)
public func isPaused(_ component: ComponentID) -> Bool
public func recheck()                                  // 重读系统保留键；记了失败的绑定各再试一次；已注册成功的不动、不注销
public func pauseAll() -> Subscription                 // 与 isRecording 同一条路，可叠加
// StillCapture/FrontWindow.swift：extension ScreenTargets { static func frontWindow() -> ScreenTarget? }
```

- 按下的那一刻取前台窗口（`CGWindowList`，最前的普通层窗口，本应用自己的不算），不要授权。菜单在 `menuWillOpen`、搜索面板在打开前各取一次，对 `usesTarget` 的动作带上同一个目标；搜索输入行右侧显示目标应用（画板 WinSearch）。现有动作没有 `usesTarget`，不受影响。
- `Invocation.trigger` 由快捷键中心按绑定的 `hold` 填。
- 快捷键页：界面名读 `scopeTitles`；出现时调 `recheck()`；认 `RevealTarget.shortcut`；提供 `.keyPreset` 的批量预检面板；录到 ⌘⏎ 这类常用组合时给一句提醒。
- 「首次打开不列默认关闭的组件的建议键」归 T08（host.md 5.5：快捷键卡片只列选中组件的动作），不在这张卡。

### E10 搜索来源

形状照 [search.md](search.md) 第 3 节原样采纳：`SearchSourceDescriptor`、`SearchRequest`、`SearchToken`、`SearchProviding`、`SearchBatch`、`SearchItem`，以及 `CommandCenter` 的 `searchSources`、`search(_:_:update:)`、`searchEnded(_:)`（都带默认实现）。三处与别的扩展点对齐：条目动作的失败标题字段也叫 `failureTitle`；去设置的按钮经 `.reveal`；确认窗经 `.prompts`。

面板的可视零件（条件标签、结果行、底栏、预览栏）由 F11 放进 `Look/SearchParts.swift`，剪贴板历史面板照着搭自己的窗口；不把搜索面板本身泛化成「范围列表面板」。

### E11 选区附属卡

```swift
// Services/Selection/SelectionAccessory.swift
@MainActor public protocol SelectionAccessories: AnyObject {
    /// 在发起这次调用的那个选区的工具栏下方挂一张卡。不是从选区工具栏来的，或选区已不在，抛 `.stale`。
    func attach(_ card: NSView, for call: Invocation, primary: (@MainActor () -> Void)?) throws(ActionError) -> any AccessorySlot
}
@MainActor public protocol AccessorySlot: AnyObject {
    var ended: ChangeSignal { get }                  // 改选、换工具、选区关闭：卡已撤，接收方据此取消在途工作
    func replace(_ card: NSView, primary: (@MainActor () -> Void)?)
    func stepAside() -> @MainActor () -> Void        // 弹确认框前让开，返回恢复用的闭包
    func closeSelection()                            // 要到窗口里继续时收掉选区
    func detach()
}
extension Capability where Service == any SelectionAccessories { public static var selectionAccessory: Self { Self("service.selection.accessory") } }
```

卡在的时候：选区不收场、发起它的按钮点亮、回车归卡的主按钮。组件自己开的选区（截图识字、截图翻译）仍用现有的 `SelectionSession.attach`，不走这里。

### E12 外观基础件

```swift
// Shared/Look/FloatingPanel.swift
open class FloatingPanel: NSPanel {
    public struct Style { public var takesKeyboard = false, hidesFromCapture = true, closesOnEscape = false, closesOnResign = false }
    public init(content: NSView, style: Style = Style())
    public func place(below rect: CGRect)            // 贴在目标外侧下缘，放不下贴内侧
    public func placeAsPanel()                       // 与搜索面板同一套位置规则
}
// Shared/Look/StatusStrip.swift：转圈、进度条、警告或完成图标之一，一句话，一句次要文字，至多三个按钮
// Shared/Look/SettingsEnvironment.swift：ShortcutCap(action: String)、环境值 revealAnchor
// Shared/Look/Settings.swift：CardGroup 标题行右侧位、StatusMark
// TestSupport/Offscreen.swift：把视图放进从不显示的窗口里排版，按辅助功能标识找控件
```

`Look` 只归框架卡改。插件要一个共用外观件时先写在自己的目标里，出现第二个使用者时由框架卡上移。

### E13 菜单与失败提示

- `StatusMenu.common` 一次写成 `host.search`、`capture.shot.region`、`ocr.text.region`、`translate.text`；没交付的查不到，自然不列。之后的定制归 T08。
- 「全部工具」里同一个组件的动作超过 8 个时收进以组件标题命名的子菜单，按 `placement.group` 分段（窗口布局的 21 个）。
- 某个动作等于一条 `Activity.control` 时，这一行打勾；`deferred` 时行尾写暂缓短句。
- 菜单标题不随目标屏改叫法（竖屏的「上、中、下三分之一」只在布局面板与设置页里出现）。理由：只有窗口一个使用者，菜单打开时再问实例会让菜单依赖实例存在。

## 3. 没有采纳的

| 需求 | 谁提的 | 为什么不做 | 怎么办 |
|---|---|---|---|
| 一个组件由多个目标拼成（`ComponentAssembly`、`PartLinks`） | 识字 | 听写已经用「可缺席的能力」做到同样的事，不需要新概念 | 见第 5 节裁决 13 |
| 类型化提供者 `providers(of:)` | 翻译 | `Catalog` 与 `ComponentHost` 已在契约里，引擎目录用它们就能落地 | 照 translate.md 3.3 |
| 窗口与面板的呈现服务 | 识字 | 建窗是组件自己的事，编辑窗已是先例 | 自己建窗，包在本插件的协议后面；面板用 `FloatingPanel` |
| 按用途找动作 | 剪贴板、听写 | 多一个要全体维护的概念，实际只为两个按钮 | E1 的说明 |
| 内容版本的变化通知、向来源取当前内容 | 识字 | 只有一个使用者；`ContentSource` 不在主线程，通知要另建一套 | 窗口成为主窗口时与每次输出前查 `isCurrent`；只显示「图片改过了」，不给「重新识别」 |
| `Content.lines` 的「顺序不明」标记 | 识字、翻译 | 调用方已能用评分决定要不要给「校对」 | 不加 |
| 声明式设置项 | 识字 | 与「登记视图」重复 | E7 |
| 组件报数据摘要、让活实例放手 | 宿主、搜索 | 摘要属于各自的设置区；清除走现有停用流程更简单 | E5 |
| 「读取剪贴板」进权限页（`Permission` 加值） | 剪贴板 | 只有一个使用者，且系统这一项的行为还没实测 | 只在历史的设置区与面板里显示 |
| 可替换的时钟与定时器进测试支持 | 剪贴板 | 只有一个使用者 | 放自己的 `HistoryEnvironment` |
| `FailureCode.encoding`、倒计时胶囊进 `Look`、一次存多张图 | 录制 | 各只有一个使用者 | 用 `.file`；`LiveCapture` 自带；`pick(.folder)` 后自己逐个写 |
| 搜索面板泛化成范围列表面板 | 剪贴板 | 两个面板的状态机不同，只共用外观 | E10 的 `SearchParts` |
| 失败提示里登记替代动作 | 识字 | 任务索引里已有待办卡「失败提示的就地重试」 | 留给那张卡 |
| 菜单行随目标屏换标题、动作图标用自绘图片 | 窗口 | 只有一个使用者，退路可用 | 菜单与搜索用系统图标，设置页与面板自绘 |
| 权限没给时路由直接让快捷键入口不可用 | 窗口 | 会改变截图现有行为（现在按键会出说明窗） | 窗口组件自己在 `availability(of:)` 里看 `.permissions`，问过没给就返回 `.notAccepted` |

## 4. 与在建底座的真实接口对齐

各设计里凡是写「以它们落地的为准」的地方，一律换成下表右列。

| 设计里的写法 | 真实接口（已读源码） |
|---|---|
| `WorkBudget`、`.workBudget`、`lane`、`admit(bytes:)`、`tryAdmit`、`IndexPacing` 接 T05、`FakeBudget` | 协议 `Workload` 在 `Contracts/Workload.swift`，钥匙 `.workload`。`begin(_:_:writingTo:)` 得到 `WorkJob`；每批之间 `await job.turn()`（被暂缓时挂起，`job.state` 给出 `.deferred(原因)`）；要内存额度用 `job.take(_:bytes:)` 或 `offer`，返回 `Hold`；做完 `finish()`。车道用预设 `.textRecognition`、`.videoFrames`、`.gifExport`、`.longImage`。替身 `Bench+Workload`、`FakePressure` |
| 目标名 `Microphone`；`MicrophoneGate`、`MicrophoneLease`、`acquire(title:session:) async`、`lost` 信号 | 目标 `MicrophoneAccess`，协议 `MicrophoneService`，钥匙 `.microphone`。`acquire(as: MicrophoneUser, for:) throws(ActionError) -> Hold`，**同步**，被占抛 `.busy(占用组件, 会话)`；`user`、`reveal(_:)`、`devices`。**没有「丢失」信号**：设备被拔由采集方自己听 `AVCaptureDevice` 的断开通知后放手。麦克风用途说明与权利文件已由 T11 加好 |
| `externalRequests`、`send(OutboundDraft)`、`confirm(草稿) → 凭证`、`FakeExternalRequests` | 目标 `ExternalRequests`，钥匙 `.external`。`ExternalClient.confirm(_: ExternalCall, on:) -> ReviewOutcome`，通过后 `send(_:approval:)`；适配器遵守 `ExternalAdapter`（纯数据）；确认框里的额外按钮（「重录」）用 `ExternalCall.alternative`，录音预览用 `ReviewAudio`；错误文案用 `ExternalError.text(service:purpose:)`。替身 `FakeExternal`、`Bench+External` |
| `Providers`、`ProviderDirectory`、`ProviderUse`、服务编号 `String` | T14 的服务部分**还没有人设计**（host.md 只做了设置页）。定为：目标 `Services/Providers`，钥匙 `.providers`；`ProviderDirectory` 继承 T13 的 `ServiceDirectory`，用途用 `ServicePurpose`、编号用 `ServiceID`、配置用 `ServiceConfiguration`，不另造一套；其余方法照 host.md 7.1 |
| `SystemPermissions` 的请求是同步的、麦克风分支是空壳 | T11 已改成异步并补了麦克风；语音识别分支由 F08 补，T31 不再改这个文件 |

翻译的 `VendorCall.finalize`（发出前用机密字段算签名）要落在 T13 的 `Authentication` 上；有道的签名放在请求体里，`Authentication` 现有的写法表达不了时，T29 开工前向 T13 提，**待核对**。

## 5. 矛盾裁决

同一件事不同名字或不同做法的，定一个；右列是各设计里被替换掉的写法，已经直接改进那八份文件。

| # | 事 | 裁决 | 被替换的写法 |
|---|---|---|---|
| 1 | 打开设置并定位 | 能力 `.reveal`，`Revealing`、`RevealTarget` | 搜索 `.settingsOpener`；翻译 `.settingsLink`、`SettingsPlace`；听写 `host.settingsLink`；宿主 `SettingsRouter`；窗口 `openSettings(page:)` |
| 2 | 数据目录 | 能力 `.dataFolder`，分 `content`、`cache`、`recovery` 三类，`Data/<组件>/<类>/` | 搜索从 `Composition.data` 直接取；宿主的 `thumbnails` 类、`dataSummary`、`discard` |
| 3 | 组件自己面板的入口 | 跨插件的统一用 `.resultPanel`；只给自己用的写进 `surfaces` | 识字 `ocrToolbar`；翻译 `.textPanel`；录制 `.resultToolbar`；听写的面板入口；剪贴板的待定入口 |
| 4 | 不带界面的接力 | `.pipeline` 在契约里 | 识字、翻译各自写字面量 |
| 5 | 后台恢复 | 清单 `resume` 加静态 `wantsResume` | 搜索 `hasConfirmedWork` 与 `resume()`；剪贴板的实例方法 `resume()`；窗口的 `.system` 入口；录制的启动扫描 |
| 6 | 开启前确认 | 登记 `beforeEnable`，界面用 `.prompts` 的说明式确认 | 宿主 `ComponentManifest.consent`；剪贴板的闭包；窗口的 `beforeEnable` 同名保留 |
| 7 | 包内询问 | 能力 `.prompts` | 搜索 `ask`；录制把 `Prompt.show` 包成闭包注入；窗口「询问窗」 |
| 8 | 不抢焦点的结果提示 | 能力 `.notices` | 识字 `toasts`、`ToastPresenting`；窗口与剪贴板用 `FloatingPlate` 自建 |
| 9 | 浮动面板与状态条 | `Look` 的 `FloatingPanel`、`StatusStrip` | 各组的 `StatusBar`、`StatusLine`、自建不激活面板 |
| 10 | 活动上报 | `Component.activities` 一种 | 宿主 `Watch`、`Job`；搜索的 `activities`（同名，形状统一）；剪贴板靠账本上一笔零字节占用来表示「正在运行」 |
| 11 | 保持项的状态文字 | `Holding.detail`，`count` 仍是整数、0 不画徽章 | 「`count` 改成可选」 |
| 12 | 组件已经自己交代过的失败 | 抛 `.failed(.told, 文案)` | 听写 `call.presented(error)` |
| 13 | 一个组件拆成几个目标 | 有开关的那个目标拥有组件与清单；其余目标登记成能力，组件在 `optional` 或动作的 `requires` 里声明 | 识字的三「部分」；翻译面板另见 14 |
| 14 | 没有开关、随功能在的部分 | 清单 `isShared` | 翻译的「公共部分组件」「`role: .shared`」；录制的「插件级控制动作」与 `SessionControl.pauseOrResume` |
| 15 | 选区内的结果卡 | 能力 `.selectionAccessory`、字段 `staysInSelection` | 识字 `InlineSlot`、`presentsInline` |
| 16 | 按需权限 | 能力 `.permissions` 加清单 `optionalPermissions` | 听写 `host.permissions`；窗口的空动作 `windows.authorize` |
| 17 | 会话时长 | `SessionStatus.clock` | 听写每秒 `report` 一次 |
| 18 | 新绑定默认按住、调用带触发方式、读自己的键 | `prefersHold`、`Invocation.trigger`、`.shortcuts` | 听写第 12 节第 6、7 项的各自写法 |
| 19 | 文件面板与访达 | 能力 `.files` | 搜索 `.workspace`、`.folderPicker`；宿主 `FileActions`；录制「文件面板扩展」 |
| 20 | 失败标题、固定键的界面名 | 清单字段 `failureTitle`、`scopeTitles` | 各组「请主会话在 `FailureNotice.swift`、`ShortcutModel.swift` 加一行」 |
| 21 | 插件专用的测试替身放哪 | 放 `Tests/<插件>TestSupport`（普通目标）；`ToolkitTestSupport` 不依赖任何插件 | 翻译把 `FakeTranslationEngine` 放进 `ToolkitTestSupport` |
| 22 | 插件在侧栏的次序 | 搜索 5、截图 10、剪贴板 20、识字 40、翻译 50、语音输入 60、录制 70、窗口 80、键位 90 | 各组各自提的数 |
| 23 | 系统服务菜单的属性表 | `Config/App-Info.plist` 由 F03 建空表并接上，T26 只填 `NSServices`；处理者在登记的 `launch` 里设 | T26 改 `App.xcconfig` 与 `AppDelegate.swift` |
| 24 | 语音识别的用途说明与权限分支 | F03 加 `INFOPLIST_KEY_NSSpeechRecognitionUsageDescription`，F08 补 `SystemPermissions` | T31 改这两个文件 |

「全部快捷键」设计（草稿，在另一棵工作树，本次没有改它）向框架提的十项，对到本文如下；它定稿时照右列改名。为免与本文的框架卡编号混淆，左列写作「键 1」至「键 10」。

| 它的编号 | 它要的 | 本文 |
|---|---|---|
| 键 1 | 键帽文字做成服务目标 `KeyText` | E8：放契约 `Contracts/KeyCombo+Text.swift`，不另建目标（F01） |
| 键 2、3、4 | `SystemKeys`、`MenuKeys`、`KeyDirectory` | 只有它用，留在它自己的服务目标里，不在本轮 |
| 键 5 | 重新核对 | E9：`HotkeyCenter.recheck()`，已注册成功的不注销（F09） |
| 键 6 | `host.reveal`、`RevealTarget` | E6：同名采用，目标多了功能页锚点、服务页等几种（F06） |
| 键 7 | `optionalPermissions` | E8（F01、F06） |
| 键 8 | 面板外壳 | E12：`Look.FloatingPanel`（F02） |
| 键 9 | `host.keyPause` 单独一把钥匙 | E6：并进 `.shortcuts` 的 `pauseGlobalKeys()`（F09） |
| 键 10 | 登记 | F03：插件头与类别已留；目标由它自己一次加入 |

裁决 13 落到识字上：`ocr.text` 由 `OCRVision` 拥有，清单里写全部动作；`OCRQuickCopy` 登记能力 `ocr.quickCopy`（取字流程），`ocr.text.quickCopy` 在 `requires` 里写它，没登记时这个动作不可用、不出现；`OCRExternal` 登记能力 `ocr.engines`（即 `OcrEngineSource`）。`OCRQuickCopy` 那一行 `Package.swift` 里仍然没有 `ExternalRequests`，依赖检查照样能证明取字发不了网。

## 6. 并行约定

### 一次加好的（F03）

之后任何插件卡都不再改下面这些文件；确实要改，报给主会话。

| 文件 | F03 一次写进去的 |
|---|---|
| `Packages/Toolkit/Package.swift` | 下表全部目标与测试目标、库产品名单、`ToolkitTestSupport` 的依赖 |
| 每个新目标的目录 | 一个只有一行注释的 `Placeholder.swift`（测试目标是 `import Testing`）。各组写进第一个真文件时删掉它 |
| `App/Composition/Plugins.swift` | 八个插件头加 `shortcuts`（次序见裁决 22；它的名称等那份规格定稿，届时只改这一行的标题）；`registrations` 列全下表「登记文件」一栏的名字；过滤条件改成「至少有一个非公共组件」 |
| `App/Composition/<插件>/<目标>+Registration.swift` | 每个一行占位 `static let xxx = Registration()`；各组以后只改自己的这个文件 |
| `App/Composition/Host/{Data,Settings,Dialogs,Permissions,Shortcuts}+Registration.swift` | 宿主能力的五个占位登记，同样先列进 `registrations`；F05 至 F09 各填一个，不再碰 `Plugins.swift` |
| `App/Composition/Registration.swift` | E7 的四个新字段 |
| `App/Composition/Composition.swift`、`App/Shell/AppDelegate.swift` | 把 `shell`、`focus`、提示窗的开法留成登记闭包取得到的属性；启动完成时由 `AppDelegate` 调一次，依次执行各登记的 `launch` |
| `App/Shell/Categories.swift` | `shortcuts` 归「查找」 |
| `Config/App.xcconfig`、`Config/App-Info.plist` | 语音识别的用途说明；`INFOPLIST_FILE = Config/App-Info.plist` 与一个空属性表（**待实测**能否与自动生成合并；不能时改成把文件放进 `App/` 并加一条成员例外，同样只做这一次） |

| 目标 | 目录 | 依赖（`Contracts` 之外） | 登记文件 | 归谁 |
|---|---|---|---|---|
| `SearchCommon`、`SearchApps`、`SearchFiles`、`SearchIndex` | `Plugins/Search/{Common,Apps,Files,Index}` | `Look`；后三个另加 `SearchCommon` | `Search/{Apps,Files,Index}` | 搜索组 |
| `ClipboardHistory` | `Plugins/Clipboard/History` | `Look` | `Clipboard/History` | 剪贴板组 |
| `OCRCommon`、`OCRVision`、`OCRQuickCopy`、`OCRExternal` | `Plugins/OCR/{Common,Vision,QuickCopy,External}` | Vision、QuickCopy：`OCRCommon`、`Selection`、`Look`；External：`OCRCommon`、`ExternalRequests`、`Providers` | `OCR/{Vision,QuickCopy,External}` | 识字组 |
| `TranslateCommon`、`TranslatePanel`、`TranslateSystem`、`TranslateModel`、`TranslateAPI`、`TranslateDeepL`、`TranslateYoudao` | `Plugins/Translate/{Common,Panel,System,Model,API,DeepL,Youdao}` | Panel：`TranslateCommon`、`Look`、`Selection`；Model、API：`TranslateCommon`、`ExternalRequests`、`Providers`；其余：`TranslateCommon` | `Translate/{Panel,System,Model,API,Vendors}` | 翻译组 |
| `SpeechCommon`、`SpeechDictation`、`SpeechInsert`、`SpeechExternal` | `Plugins/Speech/{Common,Dictation,Insert,External}` | Dictation：`SpeechCommon`、`MicrophoneAccess`、`Look`；Insert：`SpeechCommon`；External：`SpeechCommon`、`ExternalRequests`、`Providers` | `Speech/{Dictation,Insert,External}` | 语音组 |
| `LiveCapture` | `Services/LiveCapture` | `Look`、`StillCapture`、`MicrophoneAccess` | `LiveCapture` | 录制组 |
| `CaptureCommon`、`CaptureScroll` | `Plugins/Capture/{Common,Scroll}` | `Look`；Scroll 另加 `LiveCapture`、`CaptureCommon`。`CaptureEditor` 那一行加 `CaptureCommon` | `Capture/Scroll` | 录制组 |
| `RecordCommon`、`RecordVideo`、`RecordGIF` | `Plugins/Record/{Common,Video,GIF}` | `LiveCapture`、`Look`；后两个另加 `RecordCommon` | `Record/{Common,Video,GIF}`（`Common` 登记公共部分 `record.controls`） | 录制组 |
| `WindowsLayout` | `Plugins/Windows/Layout` | `Look` | `Windows/Layout` | 窗口组 |
| `ActivityLedger`、`LoginItem` | `Core/ActivityLedger`、`Services/LoginItem` | — | — | 宿主组 |
| `Providers` | `Services/Providers` | `ExternalRequests` | `Providers` | T14 的服务部分（待指派） |
| 测试目标 | `Tests/<目标>Tests`，另有 `OCRTestSupport`、`TranslateTestSupport`、`OCRFlowTests`、`SearchFlowTests` | 各自的目标 | — | 同各目标 |

- 组件的那一行必须写成一行 `component("模块", path: …, services: […])`，依赖检查按行匹配。
- T05、T11、T13 的目标（`WorkBudget`、`ResourcePressure`、`MicrophoneAccess`、`ExternalRequests`、`RequestReview`）与登记（`.workload`、`.microphone`、`.external`）以它们的卡为准。F03 在三者合入之后做；有哪个还没合入，F03 先给它放同名占位，合入时主会话用它的源文件替换占位，`Package.swift` 那几行不变。
- T07 的三个检查目标（`StageCheck`、`StageCheckTool`、`ReleaseMatrix`）不进库产品、没人依赖，由 T07 自己一次加入；「全部快捷键」的目标等它的设计定稿后由该组一次加入。这是 F03 之后仅有的两次 `Package.swift` 改动。
- 去掉一个组件的做法不变：删目录、删它的登记文件与 `Plugins.swift` 里的名字、删 `Package.swift` 里的行。

### 每个目录归谁

| 目录 | 归谁 | 别人能不能改 |
|---|---|---|
| `Sources/Core/Contracts/` | F01 | 不能。要加字段报给主会话，攒成下一张契约卡 |
| `Sources/Core/{CommandRouting,PluginRuntime}/` | F04、F05（`DataVault.swift`） | 不能 |
| `Sources/Core/Hotkeys/`、`App/ShortcutSettings/` | F09；之后归「全部快捷键」那组 | 不能 |
| `Sources/Shared/Look/` | F02、F11（`SearchParts.swift`）；T14 设置页可加新文件 `Forms.swift` | 只许加新文件，不改已有文件 |
| `Sources/Services/Selection/`、`Plugins/Capture/Shot/` | F12 | 不能 |
| `Sources/Services/StillCapture/` | F09 加 `FrontWindow.swift`；T12 改 `ScreenTargets.swift` | 各改各的文件 |
| `Sources/TestSupport/` | 每张框架卡、每个服务卡加自己的新文件 | 不改别人的文件；`Bench.swift` 只由 F01 动 |
| `Sources/Plugins/<插件>/`、`Tests/<插件…>/`、`App/Composition/<插件>/` | 该插件组 | 不能 |
| `App/Settings/`、`App/PluginCenter/` | F06；之后 T06（权限与数据页、`readOccupying`）、T08（首次打开） | 按这个次序串行 |
| `App/Shell/StatusMenu.swift`、`FailureNotice.swift` | F10 → 补卡「菜单栏活动状态」→ T08 | 按这个次序串行 |
| `App/Shell/Search/` | F11 → T08（常用项排前、固定）→ T09（内容态、拖入）；T07 的路标随时 | 按这个次序串行 |
| `App/Shell/System/` | F06、F07、F08、F09 各加自己的新文件；`SystemPermissions.swift` 只归 F08 | 各改各的文件 |
| `App/{ActivityInspector,FavoriteCommands,Onboarding,ContentIntake,ProviderSettings}/` | 宿主组各卡 | 不能 |
| `App/SelectedTextService/`、`Config/App-Info.plist` | T26 | 不能 |

框架卡之间唯一的共同文件是 `Composition.swift`：F04、F06、F09、F10、F11 各加不超过五行接线，由主会话按卡号顺序合入。

## 7. 框架卡与开工批次

| 卡 | 做什么 | 主要文件 | 依赖 |
|---|---|---|---|
| [F01](../tasks/F01-contracts.md) | 契约增补与宿主能力的替身 | `Core/Contracts/`、`TestSupport/` | T05 |
| [F02](../tasks/F02-look.md) | 外观基础件与不上屏排版 | `Shared/Look/`、`TestSupport/Offscreen.swift` | 无 |
| [F03](../tasks/F03-scaffold.md) | 目标、占位与登记骨架 | `Package.swift`、`App/Composition/`、`Config/` | F01；T05、T11、T13 |
| [F04](../tasks/F04-routing.md) | 入口面、公共部分、后台恢复、活动与搜索的路由 | `CommandRouter.swift`、`PluginRuntime.swift`、`App/Shell/ResumeDriver.swift` | F01、F03 |
| [F05](../tasks/F05-data.md) | 数据目录、分类与关着时的维护 | `DataVault.swift`、`App/Shell/System/SystemDataFolder.swift` | F01、F03 |
| [F06](../tasks/F06-settings.md) | 设置区、开启前确认、设置定位、公共部分与可选权限在功能页的显示 | `App/Settings/`、`App/PluginCenter/` | F01、F02、F03 |
| [F07](../tasks/F07-dialogs.md) | 询问、结果提示、文件面板 | `App/Shell/System/` 三个新文件 | F01、F02、F03 |
| [F08](../tasks/F08-permissions.md) | 按需权限与语音识别分支 | `SystemPermissions.swift`、`PermissionGateway.swift` | F01、F03、T11 |
| [F09](../tasks/F09-hotkeys.md) | 快捷键扩展与目标窗口 | `HotkeyCenter.swift`、`App/ShortcutSettings/`、`FrontWindow.swift` | F01、F02、F03 |
| [F10](../tasks/F10-menu.md) | 菜单与失败提示按声明生成 | `StatusMenu.swift`、`FailureNotice.swift` | F01、F04 |
| [F11](../tasks/F11-search.md) | 搜索来源落地与面板扩展 | `App/Shell/Search/`、`Look/SearchParts.swift` | F01、F04 |
| [F12](../tasks/F12-selection-accessory.md) | 选区附属卡 | `Services/Selection/`、`Plugins/Capture/Shot/` | F01 |

```mermaid
flowchart LR
    F01 --> F03
    F02 --> F06 & F07 & F09
    F03 --> F04 & F05 & F06 & F07 & F08 & F09
    F01 --> F12
    F04 --> F10 & F11
```

**批次**（同一批里的卡可以同时做；括号里是它等的框架卡）

| 批 | 框架卡 | 这时可以开工的插件卡 |
|---|---|---|
| 0 | F01、F02 | 无（只可以写设计与测试样本） |
| 1 | F03 | F03 合入即可：各卡里不碰框架的纯逻辑——T19 的 `Names`；T22 的存储、采样、面板模型（第 1 至 3 步）；T23 的 `OCRCommon` 纯函数；T26 的 `TranslateCommon`；T31 的 `SpeechCommon` 与状态机；T12 的契约文件与 `FakeLiveCapture`；T34 的 `ClipWriter`；T35 的 `GIFWriter`；T18 的 `Stitcher`；T36 的几何与执行器；T06 的 `ActivityLedger`；T08 的 `LoginItem`；T07；T14 服务部分（等 T13） |
| 2 | F04、F05、F06、F07、F08、F09、F12 | T19 整卡（F06、F07，面板部分等 F11）；T20（T19 的 `Names`；F06，面板部分等 F11）；T22 其余（F04、F05、F06、F07；面板的外观件等 F11）；T23（T05；F04、F06、F07）；T26（F04、F06）；T31（T11；F04、F06、F08、F09）；T12（F07）；T36（F04、F06、F07、F08、F09）；T06（F04、F05，页面接入等 F06）；T14 设置页（F06） |
| 3 | F10、F11 | T21（T20、T05；F04、F05）；T24（T23；F07）；T25（T23、T13、T14）；T27（T26）；T28、T29（T26、T13、T14）；T32（T31）；T33（T31、T13、T14）；T34（T12；F04、F05、F06、F07）；T18（T12；F04、F05、F07）；T37（T36）；窗口布局面板（T36）；补卡「菜单栏活动状态」（F10）；T08（F06、F10、F11）；T36 的子菜单验收（F10） |
| 4 | — | T30（T29）；T35（T34）；T38（T36、T37）；T09（T08；F11、F07）；补卡「选区内识字与翻译结果」（T23、T26、T27；F12）；`OCRFlowTests`、`SearchFlowTests` |
| 5 | — | T39、T40、T41 |

## 8. 要用户决定的

各组提的问题里，有稳妥默认的都留在各自设计的「风险与待实测」里，不重复问。剩下四个：

| # | 问题 | 不回答时的做法 |
|---|---|---|
| 1 | 会弹窗、要授权或要真人按键的真机实测什么时候可以跑；届时用不用个人开发证书签名（ad hoc 重建后系统可能要重新授权） | 一律不跑。相关结论标「未验证」，A 类验收卡在这一步 |
| 2 | 取字的可信门槛。实测系统识别的评分只有 0.3、0.5、1.0 三档，中英混排的行最高 0.5，按现在的 0.9 混排内容永远先进校对 | 保持 0.9（已拍板决策 13 写的是「默认，可改」），T23 用样本集给出各档错误率后再请你定 |
| 3 | 「全部快捷键」是第九个插件，而已定稿的规格写的是八个插件、十五个组件（决策 2，「默认，可改」）。并入本轮并修订规格，还是按独立规格另排 | 按独立规格另排。框架这一轮只为它留编号 `shortcuts`、类别与用得上的扩展点（E6、E8、E9、E12），不预建它的目标；它自己的十个待定问题（含建议键 ⌃⌘S 落在系统保留键里怎么办）留在它的规格里问 |
| 4 | 外接服务（DeepL、有道、模型、云端转写）的真实联调要你的密钥，并会产生费用。提供不提供 | 不联调。验收记「模拟通过」，真实联调标「未验证」 |

## 9. 风险与待实测

| 事项 | 为什么拿不准 | 不成立时 |
|---|---|---|
| `INFOPLIST_FILE` 与自动生成合并 | 没构建 | 第 6 节的退路 |
| 占位目标让干净构建变慢 | 约 30 个新目标，各一个空文件 | 实测；明显变慢时把还没人开工的目标从库产品名单里先拿掉（它们仍在 `targets` 里） |
| `.control(.pause)` 在已暂停时改发 `.resume` | 是对已有角色的补充说明 | 现在没有任何动作用到它；若实现时发现歧义，改成给公共部分的动作另加一个布尔字段 |
| 设置区以宿主身份领用能力 | 能力的工厂按 Owner 发放，宿主的 Owner 一直有效 | 有副作用的能力（麦克风占用）会记到宿主名下。约定只调只读方法；F06 的测试断言设置窗关闭后账上为零 |
| 辅助功能授权变化的通知 | 没测 | 只在请求结束与回到前台时重查，窗口吸附会晚一步发现已授权 |
| 提示的摆放位置、停留时长 | 界面规格只给了编辑窗内的结果提示 | F07 先照编辑窗的样子做，位置三种够各组用；规格补了再改，只动宿主实现 |
| 前台窗口的判定（菜单栏菜单打开时前台应用是否不变） | 要真机 | 菜单改在 `menuWillOpen` 之前的鼠标按下时取 |
| T14 服务部分没有设计者 | 八组都把它当别组的 | 第 4 节已给出公开面；批次表把它放在批 1，等 T13 |
| 「全部快捷键」设计里的名字与本文不同（`KeyText` 是服务目标、`host.keyPause` 是单独的钥匙） | 那份设计在另一棵工作树，本次没有改它 | 它定稿时照本文改：显示文字在契约里，暂停全局键是 `.shortcuts` 的一个方法，`RevealTarget` 用本文的 |
