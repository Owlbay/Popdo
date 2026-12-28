# 宿主组设计：活动与占用、常用项、首次用途、登录启动、拖入与粘贴、检查方法、服务配置页

状态：待审　　覆盖：T06、T07、T08、T09，以及 T14 的设置页　　上位文档：[功能需求](../spec.md)、[总体设计](../design.md)、[界面规格](../../interface/spec.md)、[任务卡](../tasks/README.md)

本文只写这五张卡自己的设计。五条总规则、契约只增不改、测试约定、用词与文字精简规则都照总体设计与界面规格，不重复。每个决策后面的「因为」是理由。文案里标「新」的是画板上没有、按文字精简规则补的。

## 0 验证状态

| 事实 | 怎么核实的 | 结论 |
|---|---|---|
| `SMAppService.mainApp` 的可用版本与状态 | SDK 头文件 `ServiceManagement/SMAppService.h` | macOS 13 起可用。状态四个：`notRegistered`、`enabled`、`requiresApproval`、`notFound`。`register` 的错误里有 `kSMErrorLaunchDeniedByUser`、`kSMErrorAlreadyRegistered`、`kSMErrorInvalidSignature`；有 `openSystemSettingsLoginItems()` |
| 进程资源统计的单位 | 无界面小程序实测（忙等 0.5 秒，读 `proc_pid_rusage(RUSAGE_INFO_V4)`） | `ri_user_time`、`ri_system_time` 是 mach 时间单位，不是纳秒：本机 timebase 125/3，按纳秒读得 0.012 秒，乘 timebase 得 0.495 秒，与 `getrusage` 的 0.498 秒一致。同用户进程可读，pid 1 读不了（EPERM）。`proc_listchildpids` 能列出子进程 |
| 程序读剪贴板会不会被系统拦 | SDK 头文件 `NSPasteboard.h` | macOS 15.4 起有 `accessBehavior`：程序读通用剪贴板可能弹系统询问；「用户发起且与粘贴相关」的读取始终放行。只读类型另有 `detectMetadata` |
| 监听别的应用里的鼠标事件要不要权限 | SDK 头文件 `NSEvent.h` | 全局监听里只有按键类事件要辅助功能权限，鼠标事件不要 |
| 系统「服务」菜单怎么登记 | 工程配置 | 只能写在 Info.plist 的 `NSServices`。工程现在 `GENERATE_INFOPLIST_FILE = YES`、没有 Info.plist 文件，`INFOPLIST_KEY_` 写不了数组。T26 加了 `Config/App-Info.plist`，构建时与自动生成的键合并 |
| 会话进度变了入口知不知道 | 读 `CommandRouter` | 进度报告已经触发 `CommandCenter.changes`。账本放掉占用时也通知（`Ledger.changes`，F01） |
| 不激活面板在别处按下鼠标时是否先收起、能否接住拖入 | 没测，要显示窗口 | 待实测，退路见 6.3 |
| ad hoc 签名下登录启动是否可用 | 没测，会改用户的登录项 | 待实测，退路见 5.4 |
| 文件时长能否不加载 AVFoundation 取得 | 没测 | 待实测，退路见 6.2 |

## 1 全貌

```mermaid
flowchart LR
  subgraph 入口
    M[菜单常用项]
    S[搜索面板]
    D[拖入 粘贴 打开图片]
    F[首次打开]
  end
  subgraph 设置页
    G[通用]
    R[正在运行]
    P[权限与数据 占用空间]
    V[服务]
  end
  subgraph 本组模块
    FC[FavoriteCommands]
    CI[ContentIntake]
    OB[Onboarding]
    AI[ActivityInspector]
    AL[Core/ActivityLedger]
    PS[ProviderSettings]
    LI[Services/LoginItem]
  end
  subgraph 框架
    CC[CommandCenter]
    RT[PluginRuntime]
    LG[Ledger]
    DV[DataVault]
    HK[HotkeyCenter]
    PV[Services/Providers 别组]
  end
  M --> FC
  S --> FC
  S --> CI
  D --> CI
  F --> OB
  G --> FC
  G --> LI
  R --> AI
  P --> AI
  V --> PS
  FC --> CC
  CI --> CC
  OB --> RT
  OB --> HK
  AI --> AL
  AL --> CC
  AL --> LG
  AI --> DV
  AI --> RT
  PS --> PV
```

怎么看：左边是用户碰到的地方，中间是本组写的模块，右边是已有或要别组提供的框架。本组模块之间互不调用，都只向右。T07 不在图里，它是应用外的检查工具（第 8 节）。

## 2 目标划分与依赖

```text
Packages/Toolkit/
  Sources/Core/ActivityLedger/      T06  把会话、常驻监听、留着的内容、后台作业并成行；纯逻辑，只依赖 Contracts
  Sources/Services/LoginItem/       T08  登录启动，ServiceManagement 在协议后面
  Sources/TestSupport/              T08  FakeLoginItem
  Tests/ActivityLedgerTests/        T06
  Tests/LoginItemTests/             T08
  Tests/StageCheck/                 T07  统计、报告、进程探针协议（普通目标，不进库产品）
  Tests/StageCheckTool/             T07  可执行目标 stagecheck，应用外采样
  Tests/ReleaseMatrix/              T07  测试目标
App/
  ActivityInspector/                T06  「正在运行」页、占用空间的分类
  FavoriteCommands/                 T08  常用项规则与偏好、通用页里的那一组、「功能未开启」来源（通用页在 Settings/General）
  Onboarding/                       T08  用途四格，接在 Settings/FirstRun 上
  ContentIntake/                    T09  拖入、粘贴、打开图片、面板的内容态
  ProviderSettings/                 T14  服务页与表单（配置、凭据、状态在别组的 Services/Providers）
scripts/stage-reports/          T07  方法说明、组合清单、各阶段报告
Config/EmptyHost.xcconfig           T07  空宿主构建
```

| 决策 | 因为 |
|---|---|
| `ActivityLedger` 放 Core、只导入 Contracts，页面放 App | 并行规则是纯函数，包测试随时能在后台跑；页面要 SwiftUI 与 `PluginCenterModel` |
| `LoginItem` 不登记成能力，由 `Composition` 直接交给通用页 | 只有宿主用；登记了就等于让任何组件都能改登录项 |
| `StageCheck` 放 `Tests/` 下，照 `HotkeyHolder` 的做法 | 它不该被 App 链接到；`tests()` 之外的目标只有这个位置有先例 |
| T14 的页面只导入 `Services/Providers` 的公开面，不碰钥匙串、不发请求 | 卡的职责边界：T14 管配置，T13 管确认与发送；页面再多一条路就要再守一遍限制 |

串行集成文件（框架裁决后）：`Package.swift`、`Plugins.swift` 已由 F03 一次加好，宿主各卡不再改。`Composition.swift` 只有 T08 改（首次打开与常用项的接线，排在全部框架卡之后）；T06、T09、T14 的设置页与搜索来源写在各自的登记文件里，经 `Registration.pages`、`searchSources` 接上。各卡的行见第 13 节。

## 3 要框架补的能力

**框架裁决**（以[框架扩展设计](framework.md)为准；下表原文保留作需求记录，名字与本段不同的以本段为准）

| 编号 | 定下来的做法 | 框架卡 |
|---|---|---|
| N1、N3 | 合成一种 `Activity`（`Component.activities`、`CommandCenter.activities`），状态含监听、运行、用户暂停、系统暂缓（带 T05 的 `DeferralReason`）、需要处理。不另读 `WorkCenter.jobs`。报了「需要处理」的组件，侧栏三角与「需要处理」筛选都算上（`PluginCenterModel.needsAttention` 一处），菜单栏图标不跟着亮；功能页的组件行不显示它的原因，由组件写在自己的设置区里（F16） | F01、F04、F16 |
| N2 | `Holding.detail`、`more`；`count` 为 0 不画徽章 | F01、F10 |
| N4 | `Ledger.changes`（主线程合并发出） | F01 |
| N5 | `DataClass` 只有 `content`、`cache`、`recovery` 三类（缩略图并入 `cache`）；`ComponentManifest.data: [DataDeclaration]`；能力 `.dataFolder`。不做 `dataSummary`、`discard` | F01、F05 |
| N6 | 不放进清单。改为登记 `Registration.beforeEnable[组件]`（闭包，返回是否继续），全部开启入口（功能页的组件开关与整功能开关、功能总页、首次打开、搜索里的「去开启」）都收进 `PluginCenterModel` 的一个方法，在里面先等维护结束再调它；`RevealTarget.component` 只定位到组件行，不替用户开；说明式确认的界面用能力 `.prompts` 的 `Question.rows` 与 `choice` | F03、F06、F07 |
| N7 | `ActionDescriptor.entryTitles` | F01 |
| N8 | 能力 `.files`（原 `FileActions`）：`open`、`reveal`、`preview`，另有 `pick`、`save` | F01、F07 |
| N9 | 能力 `.reveal`（原 `SettingsRouter`）：`Revealing.reveal(_ target: RevealTarget)`，目标有功能页（带锚点与参数）、组件行、快捷键行、权限行、服务页、正在运行、通用 | F01、F06 |
| N10 | `CardGroup` 标题行右侧位、`StatusMark` 由 F02 加。表单页 `FormSheet`、`FieldRow` 在 `Look/Forms.swift`（T14 设置页加）；可拖动排序的行只有一个使用者，由 T08 写在自己的目录里 | F02、T14 |
| N11 | 见 7.1：公开面照本文，类型对齐 T13 | T14 |
| N12 | `ToolkitTestSupport` 的 `Offscreen`；可注入的提问即 `FakePrompts` | F02、F01 |
| N13 | `Catalog.currentID(for:)` | F01 |

各卡对共用文件的改动次序：`StatusMenu.swift` 是 F10 → 补卡「菜单栏活动状态」（F18，已完成，见 `record.md` 第 10 节）→ T08；`App/Shell/Search/` 是 F11 → T08 → T09；`App/Settings/`、`PluginCenterModel.swift` 是 F06 → T06 → T08。`Package.swift` 里 `ActivityLedger`、`LoginItem` 两个目标已由 F03 加好；T07 的三个检查目标由 T07 自己一次加入。

本组不自己造、列给框架的。详细形状在各节用到处；别组的清单以结构化答复为准，这里只留索引。

| 编号 | 能力 | 现在的情况 | 谁用 |
|---|---|---|---|
| N1 | 常驻监听的登记 `Watch` | `ComponentManifest.background` 只是一句静态说明，开着没开着、能不能暂停都查不到 | T06；T22、T21、T36 提供 |
| N2 | `Holding` 加副文字与多个动作 | 只有标题、数量、一个动作，画不出「3 张贴图　1 张隐藏　显示　全部关闭…」 | T06；T17、T22 |
| N3 | 后台作业清单（标题、进度、暂缓原因、取消） | T05 的事，现在没有 | T06；T21、T24 |
| N4 | `Ledger.changes` | 放掉占用不通知，`PluginCenterModel` 只能每秒再看一次 | T06、功能页 |
| N5 | 数据分类 `DataClass`：目录、占用、清除、能力钥匙、组件给的摘要 | `DataVault` 只有每个组件一个目录和总字节；注释说钥匙等 T22 再定 | T06；T22、T21、T34、T24 |
| N6 | 开启前确认 `ComponentManifest.consent` | 没有；功能页与首次打开各写一遍就会不一致 | T08 自选、功能页；T22、T31 提供文案 |
| N7 | 动作在各入口的标题 `ActionDescriptor.entryTitles` | 只有一个标题，写不出「作为原文翻译」「翻译所选文字」 | T09；T26、T23、T17 |
| N8 | 文件的打开、在访达中显示、预览 `FileActions` | 没有 | T09；T19、T20、T34 |
| N9 | 打开设置到某一页某一行 `SettingsRouter` | `Shell.openSettings()` 不带参数，且是宿主私有 | T08、T14；T26「服务设置…」、T20「添加目录…」 |
| N10 | Look：`CardGroup` 标题行右侧位、可拖动排序的行、表单页 `FormSheet` 与 `FieldRow`、状态标记 `StatusMark` | 没有 | T08、T14；T20、T22、T26 |
| N11 | `Services/Providers` 的公开面 `ProviderDirectory` | 别组的 T14 部分 | T14 设置页；T26、T23、T31 的服务菜单 |
| N12 | 测试支持：不上屏宿主 `Offscreen`、不上屏检查、可注入的提问 | 现有应用测试多数真的开窗口 | 所有带界面的卡 |
| N13 | `Catalog.currentID(for:)`：旧动作 ID 换成现在的 | 只在 `HotkeyCenter` 里私有地做了一遍 | T08；别名、历史记录 |

## 4 T06 活动归属与占用

### 4.1 「正在运行」页的数据从哪来

规则：页面不保存任何行，每次收到变化信号就从来源重新算一遍（总规则第五条）。

| 组 | 来源 | 一行的内容 | 按钮 |
|---|---|---|---|
| 进行中 | `center.sessions` 里 `controls` 非空的；`center.activities` 里 `state` 是 `.running`、`.deferred`、`.attention` 的 | 动作标题；带计时的会话写时长（「02:14」），再加 `status.text`（「3 / 8 段」）；还没报告过的写「尚未开始」；作业的暂缓原因（「录屏结束后继续」） | 还没报告过的只给「取消」；会有 `.finish` 的给「停止」（长截图写「完成」），能暂停的给「暂停 / 继续」，其余给「取消」；收尾时（`Session.isWindingUp`）不给按钮、副文字「正在收尾」 |
| 进行中（置顶） | `runtime.state(of:)` 是 `.stopping` 或 `.releaseFailed(原因)` | 组件名，「正在停止」或原因（「仍占用：麦克风」），后者带警告色三角；这个组件的其他行不再列 | 没停干净的给「重试」，走 `PluginCenterModel.retryRelease` |
| 一直开着 | `center.activities` 里 `state` 是 `.listening`、`.paused` 的 | 标题，触发时机（「复制时」「拖窗口时」） | 有控制动作的写「暂停」「继续」，控制是开关的写「关闭」；没有的给「关闭」，即关掉这个组件（公共部分没有开关，不给） |
| 留着的内容 | `center.holdings`（N2）；各活实例的 `unsaved`，这一组里已有自己汇总行的组件不再逐条列（贴图只占一行） | 标题，副文字（「1 张隐藏」「没有保存」） | `Holding` 给的动作；未保存项给「打开」，与逐项处理窗同一个入口 |

三组都空时居中写「没有任务」（14 点次要色）。没交付的功能自然没有行。

合并规则在 `ActivityLedger`：

```swift
public struct ActivityRow: Identifiable, Equatable, Sendable {
    public enum ID: Hashable, Sendable { case release(ComponentID), session(InvocationID), activity(ComponentID, String), holding(ActionID), unsaved(ContentVersion) }
    public enum Group: Sendable, CaseIterable { case running, standing, kept }
    public enum Mark: Sendable { case none, recording, spinner, warning }
    public enum Button: Equatable, Sendable {
        case control(SessionControl, InvocationID), cancel(InvocationID)      // 活动的暂停、继续、取消都是 .action(Activity.control, from:)
        case action(ActionID, from: EntryID), closeComponent(ComponentID), retryRelease(ComponentID), open(ComponentID, ContentVersion)
    }
    public var id: ID, group: Group, owner: ComponentID
    public var title: String, symbol: String, detail: String?, clock: SessionClock?, mark: Mark
    public var buttons: [Labeled]                     // Labeled { title: String, symbol: String, button: Button }
}
public enum Unreleased: Equatable, Sendable { case stopping, failed(String) }     // 运行时的状态在别的目标里，由页面换成它
public enum ActivitySnapshot {
    /// 纯函数。次序：没停干净、正在停止、会话（按开始先后）、作业；组内其余按目录次序。
    public static func rows(sessions: [Session], unreleased: [ComponentID: Unreleased], activities: [(component: ComponentID, activity: Activity)],
                            holdings: [Holding], unsaved: [(component: ComponentID, item: UnsavedItem)], catalog: Catalog,
                            finishTitles: [ActionID: String], deferralText: (DeferralReason) -> String) -> [ActivityRow]
}
```

| 决策 | 因为 |
|---|---|
| 页上不显示任何内存数字 | 同一进程里分不出各插件的内存，给数就是虚报（LIT-01）；账本里的字节只用来判断「占着没放」 |
| 红点只给 `effects` 含 `.startsLiveCapture` 的会话，其余进行中的给转圈 | 不让组件自己挑样式。菜单栏图标的红点另有判断：看会话带不带计时（`record.md` 第 10 节），所以听写时它亮、这一页给转圈 |
| 「关闭」直接关组件，不另造「停监听」 | 常驻监听关掉就是这个组件不工作了，状态只有开关一处 |
| 多个持有者共用的占用只在账本里出现一次，页面不按持有者拆 | 账本已经保证只记一次；拆开就要再守一遍 |

需要的契约（框架裁决：N1 的 `Watch` 与 N3 的 `Job` 合成一种 `Activity`，由框架卡 F01 落在 `Contracts/Activity.swift`；下面是定下来的形状）：

```swift
public struct Activity: Sendable, Identifiable, Equatable {
    public enum State: Sendable, Equatable { case running, listening, paused, deferred(DeferralReason), attention(String) }
    public var id: String, title: String, symbol: String
    public var detail: String?          // 「复制时」「3 / 8 段」
    public var fraction: Double?
    public var state: State             // deferred 的原因就是 T05 的 DeferralReason，短句由宿主的 DeferralText 给
    public var control: ActionID?       // 暂停、继续或取消；nil 表示只能关组件
}
extension Component { public var activities: [Activity] { [] } }      // 只问已存在的实例
extension CommandCenter { public var activities: [(component: ComponentID, activity: Activity)] { [] } }
// Holding 新增带默认值的参数：detail: String? = nil, more: [ActionID] = []
// 作业不另读 WorkCenter.jobs：组件在 WorkJob.state 变化时更新自己的 Activity，避免一件事出两行
```

### 4.2 占用空间的分类

一行 = 一个组件的一类数据。

| 类 `DataClass` | 说明 | 行尾 | 点了做什么 |
|---|---|---|---|
| `content` | 用户保留的内容 | 红字「清除…」 | 组件声明了清除动作就启动它（确认框与哪些受保护由组件定，例如剪贴板的收藏）；没声明的走现有 `PluginCenterModel.eraseData` |
| `cache` | 能再生成（缩略图也算这一类） | 「清除」，不确认；组件声明了清除动作的写「清除…」、走那个动作 | 只停实例（`PluginRuntime.stop(_:)`，开关不动），删这一类的目录，随后让恢复驱动对它再走一遍（F04、F06） |
| `recovery` | 待恢复的片段 | 「恢复…」；没有能用的恢复动作时只列大小 | 启动组件声明的恢复动作，组件关着时先开启它；这一类永远不被「清除」碰到（在 `DataVault` 里守：整目录清除跳过 `recovery/`，按类清除对它抛错） |

需要的契约（N5；框架裁决后的形状，由框架卡 F01、F05 落地）：

```swift
public enum DataClass: String, Sendable, CaseIterable, Codable { case content, cache, recovery }
public struct DataDeclaration: Sendable, Equatable { public var kind: DataClass, title: String; public var clear: ActionID?; public var recover: ActionID? }
// ComponentManifest 新增参数 data: [DataDeclaration] = []；storedData 保留，只有它的组件整体算 content
// 不要组件报摘要、不要 discard：项数这类摘要放在各功能自己的设置区；清除一律先停干净再删
// DataVault：directory(for:kind:)  → Data/<组件ID>/<类>/；existingDirectory(for:kind:)（不创建）；usage(of:) -> [DataClass: Int]；erase(_:kind:)
//   按类量大小的方法叫 usage，不与现有的 bytes(of:) -> Int 同名（同名重载在调用处有歧义）
// 能力钥匙 .dataFolder，服务 DataFolder { func url(_ kind: DataClass) throws(ActionError) -> URL }
```

| 决策 | 因为 |
|---|---|
| 没有数据（0 字节）的行不显示；摘要只问已存在的实例，没有实例就只显示大小 | 卡的另注；刷新设置页不能把插件启动起来（MOD-03） |
| 重置偏好、清缓存、删内容是三个入口三条代码路径，没有「全部清除」 | 完成标准要求三类分开；批量按钮正是会误删受保护项的地方 |
| 量大小时按（卷，文件号）去重，用现有 `bytes(of:)` 同一种口径 | 硬链接的共享文件只计一次；两处数字不能对不上 |
| 低空间时的自动回收不在本卡 | 那是 T05 的限额，本卡只展示 |

### 4.3 页面的生命周期

```mermaid
sequenceDiagram
  participant U as 用户
  participant P as 正在运行页 / 占用空间组
  participant M as RunningModel / StorageModel
  participant F as 框架
  U->>P: 打开页面
  P->>M: start()
  M->>F: 订阅 center.changes（「正在运行」另订阅 ledger.changes）
  M->>F: 读一遍来源
  F-->>M: 变化信号（无参数）
  M->>F: 再读一遍来源，重算行
  P->>M: 量占用（一个可取消的任务，后台线程遍历）
  U->>P: 切走或关窗
  P->>M: stop()
  M->>F: 退订全部，取消量占用的任务
```

- 模型里没有计时器。「02:14」由那一行的视图按会话给的 `SessionClock` 自己算，只在显示着、且正在走时每秒跳一次，页面关了随视图一起没有。
- 同一轮主循环里来多个信号只重算一次（置一个待办标记）。
- 量占用重新开始时取消上一次，页面切走或清除之后回来的旧结果丢掉；动作结束、组件开关变了才重量，会话进度不算。
- `PluginCenterModel.readOccupying` 跟 `ledger.changes` 走，不每秒再看。

### 4.4 完成标准怎么测

| 标准 | 测法（都不开窗口） |
|---|---|
| 多持有者 | 账本里一份占用两个持有者，`rows` 只出一行；放掉一个仍在，放掉最后一个消失 |
| 过期调用 | 会话在跑时关组件：行消失；对旧会话编号发控制，什么也不发生 |
| 清理失败 | 替身组件的 `shutdown` 抛 `.failed(.release, …)`：出「重试」行；重试成功前再开启被拒，实例数始终是 1 |
| 退出后无诊断计时器 | `stop()` 后各 `ChangeSignal` 的订阅数为 0、没有在跑的任务；再改账本，模型的行不变 |
| 三类操作分开 | 清缓存后内容目录与偏好原样；重置偏好后两类目录原样；`recovery` 目录在任何清除后都在 |

## 5 T08 首次配置与常用动作

### 5.1 常用项的规则

偏好 `host.favorites`（走 `PreferenceVault`，版本 1）：

```swift
struct Favorites: Codable, Equatable { var order: [ActionID]? }   // nil = 没定制过，跟随默认表
```

默认表是四个动作 ID 常量（`FavoritesStore.usual`）：搜索 `host.search`、区域截图 `capture.shot.region`、截图识字 `ocr.text.region`、文字翻译 `translate.text`。因为规格把这四项写死了，用常量比新增一个「默认常用排名」契约参数少一个谁都能往里填的口子。

```mermaid
flowchart TD
  A[读偏好] --> B{order 是 nil?}
  B -- 是 --> C[候选 = 默认表]
  B -- 否 --> D[候选 = order，旧 ID 先换成现在的]
  C --> E[留下此刻在菜单入口可用的]
  D --> E
  E --> F[显示的常用项，最多 4 个]
```

例子：`order = [搜索, 截图识字, 区域截图, 文字翻译]`，识字功能被关掉。菜单显示 搜索、区域截图、文字翻译，通用页写「3 / 4」并出现「+」。

- 不动它，之后再开识字：截图识字回到第二位。
- 这时加了「窗口截图」：`order` 会到 5 个，于是把此刻不可用的（截图识字）从 `order` 里去掉；之后再开识字，它只在「全部工具」里。

一般规则：

| 规则 | 因为 |
|---|---|
| `order` 最多 4 项，其中此刻不可用的不显示但留着位置 | QCK-04：保留固定偏好，再开启且有名额时回原位 |
| 加第五项时先挤掉此刻不可用的（靠后的先挤）；没有可挤的就不让加 | 「已满则留在全部工具」不用另存「谁被挤过」，规则仍是算出来的 |
| 第一次固定、取消或排序时才把默认表写进 `order` | 没定制的用户，之后开了识字，常用项里会自己多出截图识字（界面规格 5 节的固定次序） |
| 能固定的：入口含 `.menu`、`role == .start`、`isListed`、全局可用、不是设置、功能、退出 | 停止录制、显示隐藏的贴图、设置与退出不占名额（QCK-03） |
| 目录里查不到的 ID 留在偏好里、不显示、不执行 | 降级再升级不丢设置；失效动作不再执行 |

读的地方三处，都读同一个 `FavoritesStore`：`StatusMenu`、搜索面板空词时的列表（常用项排最前，行尾 `pin.fill`）、通用页。

固定的入口两处：通用页的「+」菜单，搜索面板 ⌘K 浮层末尾的「固定 / 取消固定」（只有命令能固定；固定后面板不收起）。满 4 个时：通用页不出现「+」；⌘K 里的「固定」仍可执行，结果是打开设置的通用页并在常用项组上方出提示条「最多 4 个，先移走一个」（新）。因为浮层里不放点不了的项，又要有明确反馈。

### 5.2 通用页

侧栏第一项 `SidebarEntry("general", "通用", symbol: "gearshape", section: .general)`。页头右侧是版本号（`CFBundleShortVersionString`，12 点次要色）。

| 区 | 内容 |
|---|---|
| 外观 | 外观与主题，见[主题规格](../../interface/theme.md) |
| 卡片 | 「登录时启动」+ 开关；系统未允许时开关左边加警告色「系统未允许」与强调色按钮「打开系统设置」 |
| 组「菜单栏常用项」 | 组名右侧「n / 4」，未满时再加「+」（宽 26 高 22）。行高 40：拖动把手、图标、名称、当前快捷键（次要色，没有就空）、「—」按钮（读屏「取消固定「X」」）。一项都没有时写「没有常用项」 |
| 「+」菜单 | 列能固定且还没固定的动作，按类别与 `placement` 排 |

键盘：行可聚焦，⌥↑ ⌥↓ 移动，⌫ 取消固定；读屏有「上移」「下移」动作。因为拖动必须有键盘替代。

### 5.3 「功能未开启」行与进功能页

新搜索来源 `FeatureSource`（宿主自己的，不属于任何组件）。只在有查询词时工作，用 `CommandSearch.rank` 在目录上比对，不读任何用户内容。

| 命中 | 行 | 回车 |
|---|---|---|
| 已关闭组件的动作（按标题、别名、旧称、拼音） | 灰色，行尾「去开启」；同一个组件至多列 3 行 | 开启这个组件（公共部分开启整个功能，没有默认项时打开它的功能页让用户勾），走 `PluginCenterModel` 唯一的开启入口（要确认的在里面照 N6 确认）；开启后这一行由命令来源接手 |
| 功能名或组件名（「剪贴板」「贴图」） | 功能图标 + 名称，来源写「设置」 | 已开的打开它的功能页（N9）；关着的同上去开启 |

「钉图」「置顶」「分屏」「听写」这些叫法写在各组件清单的 `aliases` 里，本卡不存词表。因为叫法属于功能，功能没交付时也不该能搜到。

关着的组件没有实例，它的搜索来源根本没有登记，所以查询词到不了它；`FeatureSource` 与命令来源都在本机算。查询词不写日志。

### 5.4 登录启动

```swift
public enum LoginItemStatus: Sendable, Equatable { case off, on, needsApproval }
public enum LoginItemError: Error, Equatable { case denied, failed(code: Int) }
@MainActor public protocol LoginItem: AnyObject {
    var isSupported: Bool { get }                            // 为假时整行不显示
    var status: LoginItemStatus { get }                      // 每次现读系统
    func setEnabled(_ on: Bool) throws(LoginItemError)
    func openSystemSettings()
}
```

`SystemLoginItem` 只用 `SMAppService.mainApp`，不装 LaunchAgent、不带辅助程序。因为 QCK-02 要求关闭后不留别的自启动入口，只用一种登记就只需核对一处。

```mermaid
stateDiagram-v2
  [*] --> 关 : status 是 notRegistered 或 notFound
  关 --> 开 : 开关拨开，register 成功且 status = enabled
  关 --> 系统未允许 : register 报 LaunchDeniedByUser，或 status = requiresApproval
  关 --> 关 : register 报别的错，开关弹回，行下红字
  系统未允许 --> 开 : 用户在系统设置里允许后回到本应用
  系统未允许 --> 关 : 开关拨关，unregister
  开 --> 系统未允许 : 用户在系统设置里关掉后回到本应用
  开 --> 关 : 开关拨关，unregister 后 status = notRegistered
```

| 决策 | 因为 |
|---|---|
| 不存任何偏好，开关的位置 = `status != .off` | 系统是唯一来源；自己存一份就会与系统设置里的实际状态不一致 |
| 只在两个时刻读状态：通用页出现、通用页开着时本应用重新变成活跃 | 用户从系统设置回来能立刻看到；不轮询 |
| 「系统未允许」时只给「打开系统设置」，不再调 `register` | QCK-02：不能反复申请 |
| 成没成以调用之后读到的状态为准：重复登记、重复注销报错也算成功；没报错但状态没变算没设成 | 重复拨开不是错 |
| 每次 `register`、`unregister` 之后都重新读一次状态再显示 | 完成标准：成功、拒绝、关闭时能核对系统状态 |

待实测与退路：ad hoc 签名下 `register` 若报 `kSMErrorInvalidSignature`，这一行整行不显示（`SystemLoginItem.isSupported` 登记失败后变假，只在这次运行内有效）；因为未交付的功能不显示，也不留灰色占位。`notFound` 在从未登记时是否出现、是否该当「关」，同一次实测确认。

### 5.5 首次打开的用途四格

接在现有 `FirstRunModel / View / Window` 上，窗宽仍 520。

| 用途 | 选中的组件（都与交付清单取交集） |
|---|---|
| 推荐 | 清单里 `enabledByDefault` 的 |
| 只用搜索 | `search.apps`、`search.files` |
| 截图与标注 | `capture.shot`、`capture.editor`、`capture.pin` |
| 自选 | 从切过来那一刻的选择起步，逐个勾 |

- 交集为空的用途不出现；结果与「推荐」完全相同的用途也不出现。因为未交付的不显示，两格选出同样的东西只会让人猜区别。
- 非自选时下面是功能方格（4 列，高 74，圆角 10，选中的 2 点强调色边），只展示、不可点，读屏读作「已选 / 未选」。要改就点「自选」。因为自选是另一种布局（每行一个功能加各组件的复选框），方格再可点就多一种状态迁移。
- 自选时每行：功能图标、功能名（宽 62）、各组件复选框。勾了缺搭档的组件，行下一行次要色说明（用功能页现有的「需要识字」文案），不替用户补勾。允许全不勾。
- 组件有 N6 的确认时（剪贴板历史），勾选当下弹它的确认，取消就不勾。文案归组件所属的卡。
- 快捷键卡片只列选中组件的动作；「搜索」这一行在「截图与标注」下不出现，自选时搜索功能已交付却一个都没勾也不出现（照画板）。开关跟随勾选、用户动过就不再跟随，沿用 `FirstRunModel.touched`。

```mermaid
sequenceDiagram
  participant U as 用户
  participant W as 首次打开窗
  participant C as Composition.finishFirstRun
  participant R as PluginRuntime
  participant H as HotkeyCenter
  U->>W: 选用途、勾组件、改键
  W->>H: preview（只预检，不注册）
  U->>W: 点「开始」
  W->>C: started(选择, 键)
  C->>C: 写 host.welcomed
  C->>H: apply(开关不用变的功能的键)
  C->>R: 改过的开关：先关，再逐个开启
  C->>H: apply(其余的键，没开成的不绑)
  Note over U,C: 关窗 = 跳过：不改开关，不注册任何键，只写 host.welcomed
```

| 决策 | 因为 |
|---|---|
| 开关要变的功能先改开关再绑键 | 键能不能绑要看动作此刻可用不可用；已开着的当场绑，中途退出也不丢 |
| 「跳过」什么都不改 | 启动时 `SwitchBook.adopt` 已按默认开好，这正是「推荐」；不抢按键 |
| 以后从搜索再打开这个窗：直接停在自选、带着当前开关，「开始」只应用用户改过的差别 | 已有设置不被引导覆盖；更新不重新套预设 |
| 开启失败的组件逐个报「「X」没有开启」，其余照常 | 一项失败不该让整次配置作废 |
| 本窗不请求任何系统权限 | QCK-01；权限由第一次使用触发 |

### 5.6 搜索模式的偏好

面板用哪几个模式、什么次序存在 `host.search.modes`（`SearchModes`，规格见[搜索模式](../../search-modes/spec.md)第 6、7 节）：

- `order`、`on` 都可选。没存过，或 `on` 里一个认识的都没有时用默认：只开「应用」「文件」。
- 不认识的编号原样留着，再存一次也不丢；`order` 里缺的补在末尾。编号发布后不改。
- 面板打开时读一次，开着时改了下次打开才生效。
- 模式是宿主的概念，来源只认类别。来源的组件关掉时面板不列那个模式，偏好不动，开回来还在原处。
- 设置里那一组由宿主登记，不属于哪个组件，所以「应用」「文件」都关着时也在。拖动排序与常用项共用 `ReorderRows.swift`。

## 6 T09 主动拖入与粘贴

### 6.1 交入的内容怎么分类

只看本次交入的那一项，不解析父目录、不枚举目录、不看邻近文件。

| 交入的东西 | 归类 | 交给动作的内容 | 头部 |
|---|---|---|---|
| 一个文件，类型是图片且 ImageIO 读得出头 | 图片 | 动作收 `.file` 的给 `.file(FileRef(url, .drop))`，只收 `.image` 的给 `ImageFiles.load` 解出的 `.image` | 缩略图 84×48、文件名、「1320 × 480」 |
| 没有文件的图片数据（浏览器里拖图、剪贴板里的图） | 图片 | `.image` | 缩略图、「图片」或「剪贴板图片」、尺寸 |
| 一个视频文件 | 视频 | `.video(FileRef)` | 图标格 44×44、文件名、时长 |
| 一个别的文件或文件夹，以及读不出头的图片格式（.psd） | 其他文件 | `.file(FileRef)` | 图标格、文件名、大小（文件夹不写） |
| 文字 | 文字 | 填进输入框，并记为「交入的文字」 | 不变，仍是搜索 |
| 两项以上 | 错误 | — | 「一次只能放一个」 |
| 文件不存在或没有读的权限 | 错误 | — | 「读不了「X」」（新） |
| 只有文件承诺、没有实际文件 | 错误 | — | 「这里收不了，先存成文件」（新） |

| 决策 | 因为 |
|---|---|
| 列动作前只读图片头（尺寸与缩略图），整张解码等到选了只收 `.image` 的动作才做 | 拖进来不一定要用；大图整张解码是几十兆内存 |
| 能给 `.file` 就给 `.file` | 编辑窗口要文件名来显示「没有保存」的是哪张 |
| 文件承诺首版不收 | 收了就要在临时目录落一份文件，取消后还得清；规格要求取消后不留临时内容 |
| 拖进来的文字只当查询词，不当命令名或路径 | CTL-08 |

### 6.2 内容态里列什么

动作 = `center.actions(for: 内容类型, target: nil, from: .intake)`，按 `placement` 排，标题用 N7 的入口标题。路由已经拦住外部入口上有副作用的动作（读剪贴板、截屏、录音、发网、写盘），本卡不再判断。

| 情况 | 列表 |
|---|---|
| 图片，有动作 | 各动作（编辑、钉住、识字…），第一项选中带 ⏎ |
| 视频，有动作 | 各动作（转成动图）+ 宿主行「在访达中显示」 |
| 其他文件；或图片、视频在目录里根本没有对应动作 | 宿主行「打开」（⏎）、「预览」（N8） |
| 没有文件的图片，目录里也没有对应动作 | 一行次要色「没有能用的功能」 |
| 目录里有对应动作但组件关着 | 一行次要色「X未开启」+ 强调色「去开启」（高 56）；开启后列表自己变成上面的样子 |
| 交入的文字，且有收 `.text` 的动作 | 普通搜索结果之后，末尾加这些动作（「作为原文翻译」） |

- 永远等用户选。只有一个动作也不自动执行（规格 2.5 节）。
- 「交入的文字」只在输入框内容与粘贴或拖入的那段完全相同时成立，用户改一个字就不再是。因为只有明确交入的内容能交给会外发的动作，手敲的查询词不行（QCK-04）。
- 时长先问 `MDItem` 的 `kMDItemDurationSeconds`。待实测：没被系统索引的卷上拿不到；退路是不显示时长，不为一行副文字加载 AVFoundation。

键盘入口是一个搜索来源 `IntakeSource`，出两行：「打开图片…」「使用剪贴板图片」。空词时排在命令之后，有词时按名称比对。

| 行 | 做什么 |
|---|---|
| 打开图片… | 能力 `.files` 的 `pick`（留得住文件，编辑窗口能写出文件名，也不必先解整张图），选完进入同一个内容态；取消回到搜索 |
| 使用剪贴板图片 | 这一刻读一次 `Clipboard.read([.image])`；没有图就是错误态「剪贴板里没有图片」，不拿历史补 |
| 错误态里的「选图片…」 | 同「打开图片…」。只有「这里收不了，先存成文件」不给这个按钮 |

⌘V：面板里按下时只看剪贴板的类型。有文件的（访达会附带文件名那段文字），或有图片而没有文字的，走交入（同上表分类）；其余照常粘进输入框并记为交入的文字。待实测：经 `performKeyEquivalent` 拦下的 ⌘V 是否仍被系统算作「用户发起的粘贴」而不弹询问；退路是改走输入框编辑器的 `paste(_:)`。「使用剪贴板图片」不是粘贴手势，系统可能弹它自己的询问，这是系统行为，不绕；`accessBehavior == .alwaysDeny` 时错误态写「系统不让读剪贴板」（新）。

### 6.3 面板的状态

```mermaid
stateDiagram-v2
  [*] --> 搜索 : 打开面板
  搜索 --> 等拖入 : 失去键盘时鼠标左键正按着
  搜索 --> [*] : 失去键盘且鼠标没按着，或 Esc
  等拖入 --> 可放下 : 拖到面板上
  可放下 --> 等拖入 : 拖出面板
  等拖入 --> [*] : 在面板外松手
  可放下 --> 读取中 : 松手放入
  搜索 --> 读取中 : ⌘V 交入文件或图片，或选了两行键盘入口之一
  读取中 --> 内容态 : 认出一项
  读取中 --> 错误态 : 多项、读不了、没有图片
  内容态 --> 执行 : 回车或点一个动作
  内容态 --> 搜索 : Esc 或点 ×，放掉读到的内容
  错误态 --> 搜索 : Esc 或点 ×
  错误态 --> 读取中 : 选图片…
  执行 --> [*] : 动作已受理，面板收起
  执行 --> 内容态 : 动作被拒，原因写在面板里
```

「失去键盘就收起」的改法（规格允许 T09 改）：

- 判断抽成纯状态机 `PanelDismissal`，输入是失去或拿到键盘（带鼠标是否按着、内容态要不要留着）、拖入进出面板、松开、放入或拖动结束这几个事件，输出是「收起」或「留着」。真实的鼠标状态在协议 `MouseWatch` 后面。
- 失去键盘那一刻读 `NSEvent.pressedMouseButtons`。左键在别的应用里按着就进「等拖入」（按在本应用自己的窗口上照常收起），同时装一个只听左键松开的全局监听；松手、放入、收起三条路都把监听拆掉。因为拖动是从别的应用里按下开始的，那一下必然让面板失去键盘；而只是点了别处的用户，松手时面板照样收起，只晚一次点击的时间。
- 放入后面板 `makeKey()`，键盘回到面板，回车即「编辑」。两步：拖入、回车。
- 内容态、读取中、错误态里失去键盘不收起（用户可能去访达再拖一个）；再按一次搜索热键或 Esc 收起。

待实测（要显示窗口，等用户离开电脑时做）：失去键盘是否发生在按下时、那一刻按键状态是否已经置位。不激活面板 `makeKey()` 后不会把应用带到前台，已在 macOS 27.3 实测；只是 `NSApp.isActive` 会变成真，判断前台要看 `NSWorkspace` 的前台应用。退路：面板打开期间一直装着左键按下、松开的全局监听，由它而不是 `resignKey` 决定收起；仍不行则首版只保留键盘入口与 ⌘V，拖入标为未交付并从面板提示里去掉。

### 6.4 并发与取消

- 一次交入一个编号。读取（看头、取缩略图、取时长）在后台任务里；新的交入、Esc、收起都取消旧任务，旧编号的结果丢掉。照 `SearchModel` 现有的查询编号做法。
- 解出的 `ImageRef` 记在宿主名下（`ledger.host`）；交给动作时由路由另记一份给接收方，面板自己那份在收起或回到搜索时放掉。取消后账本里没有它，也没有历史、缩略图缓存或临时文件。
- 执行走 `center.start(Invocation(action:, source: .intake, input:))`。选中的那个做完之前再按回车不算（`IntakeModel.isRunning`）。

### 6.5 与系统选词入口的分工

`NSServices` 的登记（`Config/App-Info.plist`）、读选中文字都在 T26（卡面范围）。本卡出两边共用的一个小件 `ExternalEntry`：给内容类型和入口，返回能用的动作；一个都没有时返回「哪个功能关着」。T26 的服务处理先问它，没有处理者就不读选区，只给开启提示（TRN-01）。因为「外部内容 → 列兼容动作 → 启动」只该有一份实现。

访达里选中的文件也经服务菜单交来（后加，[右键菜单](../../context-menu/spec.md)第 4、5 节），处理者仍是 `SelectedTextService`。选了不止一个就不做。

- 编辑、提取文字、钉住、转成动图：先问功能能不能用，再看文件，经 `ExternalEntry` 拼出输入，以 `.service` 入口启动菜单项写明的那个动作。
- 「用 Popdo 处理…」：向来源要「只看这一个文件」的标签，经 `openSearch(on:)` 打开搜索面板；没有来源答得了（「文件」组件关着）时经 `openIntake(_:)` 走 `IntakeModel.take`，即本节的内容态。

## 7 T14 的设置页

### 7.1 要别组提供的公开面（N11）

框架裁决：T14 的服务部分还没有人设计，公开面就按本节定，放 `Services/Providers`，能力 `.providers`，但**类型对齐 T13 已落地的名字**——`ProviderDirectory` 继承 T13 的 `ServiceDirectory`（`isSystemOnly`、`configuration(of:)`、`secret(for:)`、`changes`）；下面的 `ProviderUse` 就是 T13 的 `ServicePurpose`，服务编号的 `String` 就是 `ServiceID`，`ProviderEntry` 里与 `ServiceConfiguration` 重复的字段直接取它的。下面的代码是原稿，名字以这段话为准。

```swift
public enum ProviderUse: String, Sendable, CaseIterable { case ocr, translate, transcribe }
public enum ConnectionState: Sendable, Equatable { case untested, ok, invalidKey, needsRetest, unreachable }
public enum CapabilityState: Sendable, Equatable { case verified, claimed, untested, incompatible(String) }
public struct ProviderEntry: Sendable, Identifiable, Equatable {       // 一份配置，只读，不含密钥
    public var id: String, name: String, kind: String, host: String, use: ProviderUse, symbol: String
    public var model: String?, connection: ConnectionState, capability: CapabilityState
    public var models: [ModelOption], modelsUpdated: Date?
}
public struct ProviderKind: Sendable, Identifiable { public var id, title, symbol: String; public var uses: [ProviderUse]; public var fields: [ProviderField]
                                                           public var imageLimit: Int? }   // F16：单张图片的字节上限，没有把握不填；随配置交给组件，不落盘
public struct ProviderDraft: Sendable { public var id: String?, kind: String, use: ProviderUse, values: [String: String], secret: String? }  // secret nil = 不改
@MainActor public protocol ProviderDirectory: AnyObject {
    var changes: ChangeSignal { get }
    var kinds: [ProviderKind] { get }                 // 只含已交付的适配器
    var entries: [ProviderEntry] { get }
    var systemOnly: Bool { get }
    var inFlight: Int { get }                         // 正在进行的外接请求数
    func setSystemOnly(_ on: Bool)                    // 开：立即作废待确认预览，取消列表、测试、在途请求
    func choices(for use: ProviderUse) -> [ProviderChoice]      // 系统项在前；每项带能不能选与原因
    func preferred(for use: ProviderUse) -> String              // 已按 systemOnly 算好的生效值
    func setPreferred(_ id: String, for use: ProviderUse)
    func problems(in draft: ProviderDraft) -> [String: String]  // 字段 → 原因；纯本地，不联网
    func save(_ draft: ProviderDraft) throws(ActionError) -> String
    func remove(_ id: String) async throws(ActionError)         // 同步清专属凭据与缓存
    func refreshModels(for draft: ProviderDraft) async throws(ActionError) -> [ModelOption]   // 经 T13
    func test(_ draft: ProviderDraft) async -> Result<CapabilityState, ActionError>            // 经 T13，含它的确认框
}
```

页面只调这些，不自己判断地址安全不安全、不自己存任何状态。因为同一条限制只该在公共外接服务里守一次（SVC-06）。

### 7.2 服务页

侧栏 `SidebarEntry("services", "服务", symbol: "server.rack", section: .general)`；`kinds` 为空时不列出。页头右侧「+ 添加…」。

| 区 | 内容 |
|---|---|
| 卡片 | 「只用系统自带」，副文字「识字、翻译、语音输入」（只写已交付的用途），开关 |
| 组「首选」 | 每个有引擎的用途一行，行尾弹出按钮，选项来自 `choices(for:)`；不能选的灰显并在右侧写原因（「密钥无效」） |
| 组「已添加」 | 行高 44：类型图标、名称、主机（次要色）、用途图标、状态（宽 76）、`chevron.right`；点开是编辑表单。没有配置时整组不出现 |

状态一格只显示一个标记，从上往下取第一个成立的：

| 条件 | 显示 |
|---|---|
| `connection == .invalidKey` | 红色三角「密钥无效」 |
| `connection == .needsRetest` | 「要重新测试」 |
| `capability == .incompatible(原因)` | 灰色，写原因（「不收图片」） |
| `capability == .verified` | 绿色「✓ 已验证」 |
| `capability == .claimed` | 「厂商称支持」 |
| 其余 | 「未测试」 |

| 操作 | 行为 | 因为 |
|---|---|---|
| 拨开「只用系统自带」 | `inFlight > 0` 先问「只用系统自带？」「停止正在进行的 N 个外接请求。发出的内容无法撤回。」；为 0 直接生效 | 没有可损失的东西就不问 |
| 拨关 | 直接生效，不重发任何请求 | SVC-06 |
| 开着「只用系统自带」时 | 首选都显示系统项且外接项不可选；已添加照常列出，可查看、改名、删除；「+ 添加…」仍可用但测试与刷新不可用 | 保存配置不联网；存下来的首选没被改写，拨关后自己回来 |
| 把首选设成一个连接不是 `.ok` 的服务 | 先走一次测试（T13 的确认）；没通过就弹「「有道」没有通过测试」加原因，首选不变。密钥无效时按钮是「关闭」「改密钥…」，其余只有「关闭」 | 首选是以后每次默认要用的，不能指向没验证过的服务 |
| 本页出现、保存、启动 | 一个请求都不发 | SVC-04 |

### 7.3 添加与编辑表单

两步，都是挂在设置窗上的表单页（有模型一栏的宽 440，其余宽 350，N10）：先「添加服务」选类型（列表 + 「取消」「继续」），再填这一类的字段。字段由 `ProviderKind.fields` 给，页面不为某个厂商写专门的界面；能用于多种用途的类型在末尾加「用于」单选。

别的设置页可以用 `RevealTarget.addService(purpose:kinds:)` 直接进这两步（[translate-setup-links](../../translate-setup-links/spec.md)）：第一步只列 `kinds` 里的类型，空表示这个用途的全部；只有一种就跳过第一步；一种也没有只标出那个用途；已经有表单或列表开着时原样不动。这样进来的表单，「用于」预选带来的用途。

```mermaid
stateDiagram-v2
  [*] --> 填写
  填写 --> 有问题 : problems 非空
  有问题 --> 填写 : 改到没有问题
  填写 --> 测试中 : 测试连接…，且 T13 的确认通过
  测试中 --> 已验证 : 通过
  测试中 --> 没通过 : 失败，原因写在对应字段下
  测试中 --> 填写 : 停止，或开了只用系统自带
  已验证 --> 填写 : 改了地址、区域、密钥或模型
  没通过 --> 填写 : 改任一字段
  填写 --> 刷新模型中 : 点刷新
  刷新模型中 --> 填写 : 成功换新列表；失败留旧列表并写时间
  填写 --> [*] : 添加或保存，取消
  已验证 --> [*] : 添加或保存
```

| 状态 | 左下 | 右下 |
|---|---|---|
| 填写 | 「测试连接…」；编辑时另有红字「删除…」 | 「取消」「添加」或「保存」 |
| 有问题 | 「测试连接…」不可点 | 「添加」不可点 |
| 测试中 | 转圈「测试中」+「停止」 | 「添加」不可点 |
| 已验证 | 绿色「✓ 已验证」 | 可点 |
| 没通过 | 「重新测试…」 | 可点（存下来是「密钥无效」或「未测试」） |
| 只用系统自带时的编辑 | 「删除…」可用，「测试连接…」不可点，说明「已设为只用系统自带」 | 只有名称可改，「取消」「保存」 |

- 没测试也能添加，存下来是「未测试」。因为画板上两个按钮并列；能不能用由首选那一步把关。
- 密钥框用 `SecureField`。编辑时不回显，占位「已保存」，留空 = 不改。密钥只在这张表单的局部状态里，关掉表单即清空。
- 模型一栏：弹出菜单列缓存的列表，旁边一个刷新按钮，下面「列表更新于 14:20」；菜单末尾「手动填写…」换成文本框。打开表单不刷新，列表为空时就只有「手动填写…」和刷新按钮。
- 改了地址、区域、密钥、模型之中任一项，表单里的验证标记当场消失。这是拿草稿与已存的比出来的，不等保存。
- 删除先问「删除「视觉模型」？」「密钥和测试结果一起删除。」，按钮「取消」「删除」，后者是红字且不是默认按钮。

并发：改了相关字段就取消进行中的测试与刷新，回来的旧结果不算；结论另由 `ProviderDirectory` 按连接比对。关表单、点停止、开「只用系统自带」、关设置窗都取消任务。因为慢的测试结果不能盖到用户已经改过的表单上。

## 8 T07 分阶段构建与性能检查

### 8.1 组成

| 件 | 位置 | 做什么 |
|---|---|---|
| 统计与判定 | `Tests/StageCheck` | 三轮、每轮 100 次、升序第 95 项、超时判失败；内存中位数；CPU 累计；达标判定 |
| 进程探针 | 同上，协议 `ProcessProbe` | 列进程树、读资源统计；真实实现用 `proc_pid_rusage`、`proc_listchildpids`、`proc_pidpath` |
| 组合清单 | 同上，`Matrix` | 由 `combos.json` 里的组件与默认开关、加上登记代码里已交付的生成：推荐、全关、空宿主、逐项只开一个组件、逐个只开一个插件（只有一个组件的插件不另列）；另列卡面要求的固定组合（单独听写、单独翻译适配器、压力测试）及其可复现输入 |
| 报告 | 同上，`StageReport` | 每个组合每项指标一个格：数值与三轮原始样本、未测及原因、或「替身」 |
| 采样工具 | `Tests/StageCheckTool`，可执行 `stagecheck` | 在应用之外运行：`sample --pid --warmup 120 --seconds 600` 每秒采一次 |
| 空宿主构建 | `Config/EmptyHost.xcconfig` + `Plugins.swift` 里一处 `#if STAGE_EMPTY_HOST`，在拷贝里连插件目标一起去掉 | 登记表为空的可执行文件，作体积与首次打开的基线 |
| 说明与结果 | `scripts/stage-reports/` | `README.md`（环境要求、步骤、怎么读报告）、`combos.json`、每阶段的 `*.json` 与由它生成的 `*.md` |

```mermaid
flowchart LR
  A[combos.json 与登记代码] --> B[Matrix 生成组合]
  B --> C[逐个组合在真机上跑]
  C --> D[stagecheck 采样 得到原始样本]
  D --> E[统计与判定]
  E --> F[StageReport]
  G[合成样本] --> E
  B --> F
  F --> H[未交付或没跑的格写 未测]
```

怎么看：上面一条是真机路径（T39、T40、T41 用），`合成样本` 那条是本卡的测试路径。两条路共用同一份统计与报告代码，所以用合成样本测过的判定规则就是真机用的那份。

### 8.2 判定规则

| 指标 | 规则 | 因为 |
|---|---|---|
| 面板唤起 | 每轮 100 个样本升序取第 95 个，≤ 120 毫秒；任一样本超过 2 秒或没就绪记为超时，该轮失败，样本不删；三轮都过才达标 | 规格 9.2 |
| 内存 | 每秒把进程树各进程的 `ri_phys_footprint` 相加，600 个和取中位数，≤ 80 MiB | 规格 9.2；不拿 RSS 代替 |
| CPU | 窗口首尾 `ri_user_time + ri_system_time` 之差，乘 timebase 换成秒，进程树求和，≤ 3 单核秒 | 单位已实测（第 0 节），不换算就小了约 42 倍 |
| 唤醒 | `ri_pkg_idle_wkups + ri_interrupt_wkups` 的增量，同一窗口；拿不到就写未测 | 分析文档要求同一种计数器才能比 |
| 进程去重 | 一个进程的身份是（pid，`ri_proc_start_abstime`）；从子进程链和「可执行文件在应用包里」两条路找到的同一进程只算一次；中途退出的进程按它最后一次读数计入 | pid 会复用；短命进程不能丢 |
| 体积 | 签名后 .app 内普通文件的逻辑字节数 ≤ 35 MiB；另列图标资源一行；各模块的份额由链接映射按目标文件归并 | 另注要求基线加入新图标；按模块归并就不用为每个组合各编一次 |
| 能不能判达标 | 样本来源是真机且机型、内存、系统大版本与基准一致才给「达标 / 不达标」；设备不符只记数值；来源是替身的写「替身」，永不算通过 | 完成标准最后一条 |

### 8.3 应用里要加的东西

只有路标，没有计时器：`OSSignposter` 两处。搜索热键处理开始到面板第一帧显示且拿到键盘，是一段区间；菜单栏图标可用是一个事件。没有工具在录时它们几乎不花时间。唤起耗时由工具从路标读出；首次打开 = 「菜单可用」事件的时刻减 `ri_proc_start_abstime`。

从应用外用 `log stream --signpost` 读路标，时刻与进程自己的时钟实测相差 5 至 67 微秒，够 120 毫秒量级的判定用，不需要退路。

### 8.4 注册检查与动作步数

- 重复 ID、依赖没人提供：给 `Catalog` 喂坏的清单，断言整批校验不通过。
- 错误导入：把 `DependencyTests` 里的规则抽成 `StageCheck.ImportRule`，原测试改成调它，本卡再用几段坏的源码文本测它。规则本身不变。
- 动作步数按现在的界面重算，写成数据表放进报告，每行指向走这条流程的应用测试：区域截图 3 步（热键、框选、回车），取字 2 步，已有图片到编辑 2 步（拖入、回车），停止录制至多 2 步（开菜单、点活动行）。

## 9 错误与文案

| 场合 | 条件 | 文案 | 按钮 |
|---|---|---|---|
| 正在运行 | 组件 `.releaseFailed(原因)` | 组件名 + 原因 | 重试 |
| 正在运行 | 三组都空 | 没有任务 | — |
| 占用空间 | 清除失败 | 走 `PluginCenterModel.record`，「没有清除「X」的数据」 | 重试 |
| 通用 | 登录项被系统拒绝或待批准 | 系统未允许 | 打开系统设置 |
| 通用 | `register` 报别的错 | 行下红字「没有设成」（新） | 开关本身 |
| 通用、⌘K | 常用项已满时固定 | 最多 4 个，先移走一个（新） | — |
| 搜索 | 命中已关闭功能的动作 | 灰色行 | 去开启 |
| 首次打开 | 键被占用 | 组合键不可用（现有） | 当场改 |
| 首次打开 | 某组件开启失败 | 「X」没有开启（现有） | — |
| 拖入 | 两项以上 | 一次只能放一个 | 选图片… |
| 拖入 | 文件读不了 | 读不了「X」（新） | 选图片… |
| 拖入 | 只有文件承诺 | 这里收不了，先存成文件（新） | — |
| 拖入 | 对应功能关着 | X未开启 | 去开启 |
| 剪贴板图片 | 没有图 | 剪贴板里没有图片 | 选图片… |
| 剪贴板图片 | 系统设成一律拒绝 | 系统不让读剪贴板（新） | 选图片… |
| 内容态执行 | `start` 抛错 | `FailureNotice.text(for:)` 的现有文案，写在面板里 | 视原因：去开启、去允许 |
| 服务表单 | 远端地址不是 https | 不是本机地址，要用 https | — |
| 服务表单 | 本机 http 地址 | 次要色说明「本机服务也可能转发到别处」（新） | — |
| 服务表单 | 密钥被拒 | 「有道」不接受这个密钥 | 重新测试… |
| 服务表单 | 刷新列表失败 | 没连上，列表是昨天 18:20 的 | 刷新按钮 |
| 服务页 | 设首选时测试没过 | 「X」没有通过测试 + 原因 | 关闭；密钥无效时另有「改密钥…」 |

所有询问都走 `Prompt.show`，按按钮身份判断，危险按钮不作默认。`ActionError` 到文案的对应只用 `FailureNotice` 现有的一份，本组不另写。

## 10 性能与空闲时的零活动

| 件 | 空闲时 | 什么时候才动 |
|---|---|---|
| 正在运行页、占用空间组 | 没有订阅、没有任务、没有计时器 | 页面开着：订阅变化信号；量占用是一次性的后台任务 |
| 常用项 | 一份几十字节的偏好 | 开菜单、开面板、开通用页时读 |
| `FeatureSource` | 无 | 面板开着且有查询词时在内存里的目录上比对 |
| 登录启动 | 无 | 通用页出现、页面开着时应用变活跃、用户拨开关 |
| 拖入 | 无；面板没开时不登记任何全局监听 | 面板开着才接受拖入；全局鼠标监听只在「等拖入」期间存在 |
| 服务页 | 无，不发任何请求 | 用户点测试、刷新 |
| T07 的路标 | 没人录时可忽略 | 工具在录时 |

本组不加任何启动时的工作：偏好第一次被读时才解码，页面模型第一次打开设置窗时才建。

## 11 隐私

- 查询词、拖入的文件名与路径、剪贴板内容、密钥、完整地址都不进日志、诊断与账本标签。账本标签只写类别与尺寸（「拖入的图片 1320×480」）。
- 面板头部只显示文件名，不显示路径。
- 剪贴板只在两种明确动作下读，各读一次：⌘V、「使用剪贴板图片」。面板打开时不读、不探类型。
- 拖入只用系统交过来的那几个地址；不枚举、不看同目录的其他文件、不建索引、不写历史。
- 服务页列表里只显示主机名；密钥只经 `ProviderDraft.secret` 单向交给别组，页面读不回来。
- T07 的报告只有计数、时长、字节与组件 ID；测试输入是合成的。

## 12 怎样写成不显示窗口的测试

原则：逻辑都在模型里，测试只造模型和替身；新增的套件一律不带 `.ownsScreen`，因此随时能在后台跑。

| 要测的 | 做法 |
|---|---|
| 各页面与表单的行为 | 直接造 `RunningModel`、`StorageModel`、`FavoritesStore`、`LoginItemModel`、`FirstRunModel`、`IntakeModel`、`ProviderSettingsModel`、`ProviderFormModel`，调方法、读属性。模型不靠视图的 `.task` 启动，测试自己调 `start()` |
| 询问 | 模型收一个提问闭包（照 `PluginCenterDialogs.Ask`），测试给一个记下请求并返回选择的闭包。不出现任何提示窗 |
| 菜单 | 造 `MenuContent`，对一个 `NSMenu` 调 `menuNeedsUpdate`，读菜单项。不弹出菜单（`StatusMenuTests` 已是这样）。造 `StatusMenu` 会往菜单栏放图标，要屏幕 |
| 菜单栏图标 | `StatusIcon` 给会话与时刻直接算，`StatusTicker` 收到的变化记下来看，`StatusMenu.draw` 画到普通按钮上（`StatusIconTests`） |
| 拖入 | 接收逻辑是普通对象 `IntakeDrop.accept(pasteboard:)`，测试给自己命名的剪贴板（`NSPasteboard(name:)`），不碰拖动会话、不碰用户的剪贴板 |
| 面板收不收起 | `PanelDismissal` 是纯状态机，按事件序列断言输出；鼠标状态由 `MouseWatch` 替身给 |
| 打开图片 | `ImageFiles` 替身返回临时目录里生成的图 |
| 登录启动 | `FakeLoginItem` 能表现：成功、被拒、待批准、报别的错、外部改了状态。`SystemLoginItem` 只测状态与错误的映射函数，测试里永不调 `register` |
| 服务页 | `ProviderDirectory` 替身带闸门：测试中卡住、列表超时、失败、成功；断言停止与改字段后旧结果不落地 |
| T07 | `ProcessProbe` 替身给合成的进程树与读数序列；统计函数吃合成样本 |
| 确实要看布局或可达性时 | N12 的 `Offscreen.host(view)`：视图放进一个从不显示的窗口里排版，按辅助功能标识找控件。待实测：SwiftUI 在从不显示的窗口里是否触发 `onAppear`；不触发也不影响，因为模型不靠它 |
| 防止退步 | 一个文本检查（照 `DependencyTests` 的写法）：本组新增的测试文件里不得出现 `orderFront`、`makeKeyAndOrderFront`、`present()`、`beginSheet`、`runModal`、`NSPasteboard.general` |

必须上屏才能确认的只有第 14 节的几项实测，按「用户离开电脑时才跑、一有键鼠动作就停」的约定单独安排，不放进日常测试。

## 13 每张卡的改动文件与交接

| 卡 | 新建 | 改动（别的卡建的文件） | 串行集成文件里加的行 |
|---|---|---|---|
| T06 | `Sources/Core/ActivityLedger/*`、`Tests/ActivityLedgerTests/*`、`App/ActivityInspector/{RunningModel,RunningPage,StorageModel,StorageSection}.swift`、`AppTests/{Running,Storage}Tests.swift` | `App/Settings/PermissionsData/{PermissionsDataModel,PermissionsDataPage}.swift`：占用空间组换成分类行；`App/PluginCenter/PluginCenterModel.swift`：`readOccupying` 改跟 `ledger.changes` | 无。目标已由 F03 加好；「正在运行」页经本卡登记文件的 `Registration.pages` 接上 |
| T07 | `Tests/StageCheck/*`、`Tests/StageCheckTool/*`、`Tests/ReleaseMatrix/*`、`scripts/stage-reports/{README.md,combos.json}`、`Config/EmptyHost.xcconfig` | `Tests/ContractsTests/DependencyTests.swift`：规则改为调 `ImportRule`；`App/Shell/Search/SearchPanel.swift`、`App/Shell/AppDelegate.swift`：各加路标 | `Package.swift`：三个目标；`Plugins.swift`：`#if STAGE_EMPTY_HOST` |
| T08 | `Sources/Services/LoginItem/*`、`Sources/TestSupport/FakeLoginItem.swift`、`Tests/LoginItemTests/*`、`App/FavoriteCommands/{FavoritesStore,FavoritesSection,FeatureSource}.swift`、`App/Settings/General/LoginRow.swift`、`App/Onboarding/{Purpose,PurposeView}.swift`、`AppTests/{Favorites,General,Onboarding,FeatureSource}Tests.swift` | `App/Shell/StatusMenu.swift`：`common` 换成闭包；`App/Shell/Search/CommandSource.swift`：常用项排前、⌘K 加固定；`App/Settings/FirstRun/*`：用途、选择、`started` 带上选择 | `Composition.swift`（`Package.swift` 的目标已由 F03 加好）：建 `FavoritesStore`、加「通用」一项、加 `FeatureSource`、`finishFirstRun` 先改开关 |
| T09 | `App/ContentIntake/{IntakeItem,IntakeProbe,IntakeModel,IntakeView,IntakeDrop,IntakeSource,PanelDismissal,ExternalEntry}.swift`、`AppTests/{Intake,PanelDismissal}Tests.swift` | `App/Shell/Search/{SearchPanel,SearchModel,SearchView}.swift`：内容态、拖入登记、收起判断交给 `PanelDismissal` | 无。`IntakeSource` 经本卡登记文件的 `Registration.searchSources` 接上，`ImageFiles`、`Clipboard` 从登记闭包拿到的 `Composition` 上取 |
| T14 设置页 | `App/ProviderSettings/{ProviderSettingsModel,ServicesPage,ProviderFormModel,ProviderFormSheet,KindPickerSheet,ProviderDialogs}.swift`、`AppTests/{ProviderSettings,ProviderForm}Tests.swift` | 无 | 无。「服务」页经本卡登记文件的 `Registration.pages` 接上 |

交接要点：

- T06：框架卡 F01、F04、F05 没到位前（原 N1、N2、N3、N5），页面只用已有来源（会话、`holdings`、组件状态、每组件总字节），对应的组与分类行不出现；到位后只是多几个来源，页面结构不变。
- T08：默认表里后两个动作 ID 要与 T23/T24、T26 的清单一致；开启前确认（`Registration.beforeEnable`，框架卡 F06）没到位前自选里不出现需要确认的组件（它们本来也未交付）。
- T09：给 T26 的是 `ExternalEntry`；动作要出现在内容态里，组件清单要在 `entries` 里写 `.intake`（编辑、贴图已写）。「结果失效」「只写了目录」「还没有添加目录」三格属 T19、T20，不在本卡。
- T14：页面对着 `ProviderDirectory` 替身就能做完；真实现到位后在 `Composition` 换一行。「测试 X？」确认框是 T13 的，页面不画。
- T07：给 T39、T40、T41 的是 `stagecheck` 与 `scripts/stage-reports/README.md`；本卡自己不产出任何真机数字。

## 14 风险与待实测

| 项 | 不成立时的退路 | 谁在什么时候测 |
|---|---|---|
| 拖动开始时面板不先收起（6.3） | 改由全局鼠标监听决定收起；再不行首版只留键盘入口与 ⌘V | T09 开工第一件事，上屏，用户离开时 |
| 放入后不激活面板能拿到键盘 | 放入后调 `NSApp.comeForward()`，代价是原应用失去前台 | 同上 |
| 拦下的 ⌘V 不触发系统的粘贴询问（6.2） | 改走输入框编辑器的 `paste(_:)` | T09，上屏 |
| ad hoc 签名下能登记登录项；`notFound` 的含义（5.4） | 登录启动一行不显示 | T08，要真的改一次登录项，测完改回 |
| `MDItem` 给得出视频时长（6.2） | 不显示时长 | T09，无界面小程序即可 |
| SwiftUI 在不显示的窗口里的行为（第 12 节） | 只测模型，布局留给 T39 的画板比对 | 首个用到 `Offscreen` 的卡 |
| N1–N13 来得晚 | 各卡按第 13 节的「没到位前」先做能做的部分；需要的参数都带默认值，不挡别组 | 主会话排期 |
| 画板上的服务菜单是静态的，功能关着也会出现在系统菜单里 | 规格已允许：点了只给开启提示，不读选区 | T26 |
