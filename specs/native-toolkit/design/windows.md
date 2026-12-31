# 「窗口布局」实现设计

供 T36、T37、T38 与补卡「窗口布局面板」的实现者共同遵守。需求以 `specs/native-toolkit/spec.md` 第 7 节（WIN-01 至 WIN-15）为准，界面以 `specs/interface/spec.md` 与画板 Win* 为准，底座的规矩以 `specs/native-toolkit/design.md` 为准。本文只规定代码怎么分、接口长什么样、每一步怎么判。与规格或底座冲突时停下来问。

**验证状态**（2026-12-24，macOS 27.3，Xcode 27.3，本机一块屏、装有 Rectangle）

| 检查 | 结果 |
|---|---|
| SDK 头文件：位置、尺寸、最小化、模态、子角色、`AXUIElementIsAttributeSettable`、`AXUIElementCopyMultipleAttributeValues`、`AXUIElementSetMessagingTimeout`、`AXIsProcessTrusted`、`kAXErrorCannotComplete`、`kAXErrorAPIDisabled` | 都有公开声明 |
| 全屏属性 | 头文件里只有 `kAXFullScreenButtonAttribute`，**没有** `kAXFullScreenAttribute`。`"AXFullScreen"` 是未公开的属性名 |
| `_AXUIElementGetWindow` | 没有头文件声明；`HIServices.tbd` 有导出符号，探针用 `@_silgen_name` 声明后能链接。没有调用过 |
| `NSEvent` 全局监听 | 头文件注明：只有按键类事件需要辅助功能；发给本应用自己的事件不会送到全局监听 |
| 分区公式（无界面探针） | 可用宽 1440、边距 8、间距 8：左右各 708，中缝 8；三分之一 469、469、470；零边距 1441 宽二分为 720、721 |
| 屏幕坐标换算（探针） | `visibleFrame` 按主屏高度翻转后与 `CGDisplayBounds` 同一坐标系 |
| 耗时（探针，10 扇窗口） | 取全部在屏窗口 0.52 毫秒；按窗口号取一扇 0.08 毫秒；`AXIsProcessTrusted()` 0.01 毫秒 |
| 读系统平铺开关 | 非沙盒进程能读 `com.apple.WindowManager` 的 `EnableTilingByEdgeDrag`；本应用不开沙盒（`Config/App.xcconfig`） |
| 本机 Rectangle 的标识 | `com.knollsoft.Rectangle` |
| 真实排窗、全局鼠标监听、落点框、面板、多屏、撤权、无响应的应用 | **未测**。都要辅助功能授权和真实窗口，会打扰正在用电脑的人。逐项列在第 15 节，由各卡在用户离开时补 |

探针在本机 `/private/tmp/claude-501/s/611242121116/scratchpad/design/windows/probe.swift`，不入库。

## 1. 全貌

先走一个例子：前台是「终端」，用户按 ⌃⌥←。

```mermaid
sequenceDiagram
    participant K as Hotkeys
    participant T as 目标窗口（底座，需求 1）
    participant R as CommandRouter
    participant C as WindowsLayout
    participant E as LayoutEngine（后台）
    participant A as 终端（AX）
    K->>T: 按下时取前台窗口
    K->>R: start(windows.leftHalf, target: .window(号, pid))
    R->>R: 开关、权限（辅助功能）、目标仍在屏
    R->>C: perform(call)
    C->>C: 主线程：读屏幕快照、设置、排除名单
    C->>E: owner.run("排窗")
    E->>A: 一次批量读：角色、子角色、可否改位置与尺寸、当前矩形
    E->>E: 纯函数算目标矩形（1440 宽、边距 8、间距 8 → 708）
    E->>A: 写尺寸、位置、尺寸，再读回
    E-->>C: 结果：已放好 / 受限 / 没变 / 拒绝
    C->>C: 主线程：记还原点，受限时不提示
    C-->>R: .empty
```

一般规则：

1. **插件只认 `call.target`**，自己不找「当前窗口」。热键、菜单、搜索的目标由底座在发起那一刻取好；吸附和面板经交接带上自己锁定的窗口。理由：三个入口作用于同一扇窗（A33），路由现成的目标复核对它们都生效。
2. **窗口身份只用 `ScreenTarget.Window`**（窗口号加进程号）。AX 元素只在后台执行时现找现用，不缓存。理由：AX 元素会失效，窗口号能用 `CGWindowList` 免授权核对。
3. **算和做分开**。算矩形、判热区、排屏幕次序都是纯函数；碰系统的只有 `System/` 里协议后面的四个类型。
4. **吸附只在松手时改窗口**，并且走路由里同一个布局动作。拖动途中只读窗口列表、只画落点框。
5. **每一次写入后读回一次，不重试**。读回的矩形决定提示和还原点。

## 2. 目标划分与依赖方向

一个组件 `windows.layout`，一个目标 `WindowsLayout`，放 `Packages/Toolkit/Sources/Plugins/Windows/Layout/`。

三张卡写的范围 `Plugins/Windows/Layouts`、`Commands`、`Snapping`、`Displays` 都落成这个目录下的**子目录**。理由：`DependencyTests` 把 `Plugins/<插件>/<子目录>` 的每个直接子目录当成一个独立组件，组件之间不能互相导入；而分区、命令、吸附、多屏共用同一份几何与同一个执行器，三张卡的归属也都写的是 `windows.layout`。

```
Plugins/Windows/Layout/
├── Layouts/     分区的网格描述、几何纯函数、21 个分区图（自绘）
├── Commands/    组件与清单、21 个动作表、执行器、还原记录、连按循环、排除名单、同类工具
├── Displays/    屏幕快照、当前屏判定、次序、跨屏换算、共享边
├── Snapping/    拖动跟踪、热区判定、落点框
├── Panel/       布局面板
├── Settings/    设置的存储格式与三页设置视图
└── System/      WindowSystem、PointerEvents、DisplayProvider、AppDirectory 四个协议与真实实现，合成一把钥匙的 LayoutEnvironment
```

| 目标 | 可以导入 | 说明 |
|---|---|---|
| `WindowsLayout` | `Contracts`、`Look` | `Package.swift`：`component("WindowsLayout", path: "Windows/Layout", services: ["Look"])` |
| `WindowsLayoutTests` | `WindowsLayout`、`ToolkitTestSupport` | `Tests/WindowsLayoutTests/`；T38 的集成测试放它的 `Integration/` 子目录（卡里写的 `Tests/Integration/Windows` 按包里「一个目标一个目录」的规矩落在这里） |
| 应用侧 | — | `App/Composition/Windows/Layout+Registration.swift` 一个新文件；串行文件只动 `Package.swift` 与 `App/Composition/Plugins.swift` |

不导入 `StillCapture`、`Selection`、`Hotkeys`、别的插件。绑定归宿主，本组件不存快捷键。

## 3. 对外契约

### 清单

| 字段 | 值 |
|---|---|
| 插件 | `PluginManifest(id: "windows", title: "窗口", symbol: "rectangle.split.2x1")`，默认关闭 |
| 组件 | `windows.layout`，标题「窗口布局」 |
| `permissions` | `.accessibility`：「用来移动窗口，不读取屏幕。」（画板 WinDialogs 原文，宿主的说明窗直接用） |
| `background` | 「开着拖动吸附时，留意鼠标的按下、拖动和松开。」 |
| `storedData` | 「吸附方式、每个角和边的布局、间距、排除的应用」 |
| `optional` | `.handoff`、`.preferences`、`.systemEvents`、`.curtain`、`.captureProbe`（正在截图或录制）、`.notices`（浮条）、`.prompts`（询问）、`.permissions`（`availability`）、`.layoutEnvironment`（本组件自己的能力：读写窗口、屏幕、鼠标的入口，由 `Windows/Layout+Registration.swift` 登记真实实现，没登记组件就开不起来，测试据此换替身）、`.keyConflicts`（设置页用：哪个键没生效、为什么）、`.shortcuts`（面板格子上的键）、`.reveal`（面板打开设置与系统授权页）。清单没写的领不到 |
| `settingsVersion` | 1 |

### 21 个布局动作

共同字段：`accepts: [.empty]`、`usesTarget: true`、`role: .start`、`triggers: [.press]`、`permissions: [.accessibility]`、`effects: [.controlsOtherApp]`、`entries: [.menu, .search, .hotkey, .windowSnap, .windowPanel]`。

三分类动作的 ID 不带方向。理由：同一个键、同一条底边在横屏是左中右、在竖屏是上中下，绑定和热区设置不该因为换了屏就失效。清单里的 `title` 用横屏叫法，竖屏叫法放进 `aliases`（搜索两种都能搜到），菜单与面板按目标屏显示（见第 8 节）。

| 次序 | ID | 标题（竖屏） | 建议键 | 网格（列数,起列,跨列 / 行数,起行,跨行） |
|---|---|---|---|---|
| 1 | `windows.leftHalf` | 左半屏 | ⌃⌥← | 2,0,1 / 1,0,1 |
| 2 | `windows.rightHalf` | 右半屏 | ⌃⌥→ | 2,1,1 / 1,0,1 |
| 3 | `windows.topHalf` | 上半屏 | ⌃⌥↑ | 1,0,1 / 2,0,1 |
| 4 | `windows.bottomHalf` | 下半屏 | ⌃⌥↓ | 1,0,1 / 2,1,1 |
| 5 | `windows.center` | 居中 | ⌃⌥C | 不改尺寸 |
| 6 | `windows.maximize` | 最大化 | ⌃⌥⏎ | 1,0,1 / 1,0,1 |
| 7 | `windows.maxHeight` | 最大高度 | 空 | 只改纵向 |
| 8–11 | `windows.topLeft`、`topRight`、`bottomLeft`、`bottomRight` | 左上角、右上角、左下角、右下角 | ⌃⌥1、2、3、4 | 2×2 的四格 |
| 12 | `windows.larger` | 放大 | 空 | 相对当前矩形 |
| 13 | `windows.smaller` | 缩小 | 空 | 相对当前矩形 |
| 14 | `windows.restore` | 还原 | ⌃⌥⌫ | 用还原记录 |
| 15–17 | `windows.firstThird`、`centerThird`、`lastThird` | 左、中、右三分之一（上、中、下三分之一） | ⌃⌥D、F、G | 横屏 3 列取 1；竖屏 3 行取 1 |
| 18–19 | `windows.firstTwoThirds`、`lastTwoThirds` | 左、右三分之二（上、下三分之二） | ⌃⌥E、T | 横屏 3 列取 2；竖屏 3 行取 2 |
| 20–21 | `windows.previousDisplay`、`nextDisplay` | 上一屏、下一屏 | ⌃⌥⇧←、⌃⌥⇧→ | 跨屏换算，T38 |

键码取自 `HIToolbox/Events.h`：← 0x7B、→ 0x7C、↓ 0x7D、↑ 0x7E、1–4 为 0x12–0x15、D 0x02、F 0x03、G 0x05、E 0x0E、T 0x11、C 0x08、回车 0x24、退格 0x33。

建议键只写进 `suggestedKey`，本组件不绑任何键（宿主本来就不会自动注册）。「默认不占任何键」还靠首次打开窗口：它只列默认开启的功能的建议键，已经开着的功能也列，所以窗口布局关着时不出现这 18 行（需求 5）。

### 另外四个动作

| ID | 标题 | 入口 | 权限 | 作用 |
|---|---|---|---|---|
| `windows.snapToggle` | 拖动吸附 | 菜单、搜索、热键 | 辅助功能 | 在「关闭」与上一次用的方式之间切换。菜单行打勾：动作写 `isToggle: true`，吸附开着时本组件报一条 `Activity`，它的 `control` 就是这个动作 |
| `windows.panel` | 布局面板 | 菜单、搜索、热键 | 无 | 打开或收起面板，`usesTarget: true`（面板锁定这扇窗）。没有建议键。排除的应用在前台时照样能打开：「已排除 [取消排除]」就写在面板里；它的键照样放开，见「可用性」 |
| `windows.sync` | 不显示 | `.resume`、`.settings`（清单写 `resume: "windows.sync"`） | 无 | 重读设置并对齐后台状态。启动后、开启后、设置页改动后各调用一次（需求 2、4） |
| （原 `windows.authorize`，取消） | — | — | — | 框架裁决：不要这个空动作。面板上的「去允许」用能力 `.permissions` 的 `request(.accessibility)`；问过仍没给时用 `.reveal` 的 `.permission(.accessibility)` 打开系统设置 |

理由：把「恢复后台活动」「设置变了」「去授权」都做成一次普通调用，就不需要组件自己碰权限服务，也不需要设置页和活实例之间另开通道。

### 新入口

```swift
extension EntryID {
    static let windowSnap = EntryID("windows.snap")     // 吸附松手
    static let windowPanel = EntryID("windows.panel")   // 布局面板与结果浮条上的按钮
}
```

这两个入口由本组件经 `ActionHandoff.perform` 发起，调用的是**自己**的动作。现在路由只认写死的六个入口，交接只认三个界面入口（需求 3）。框架裁决：清单写 `surfaces: [.windowSnap, .windowPanel]`，路由与交接就认它们（[框架扩展设计](framework.md) E1）。

### 可用性

`availability(of:)` 只有三种情况返回 `.notAccepted`（宿主据此放开全局键、收起菜单行）：

| 条件 | 影响的动作 | 理由 |
|---|---|---|
| 前台应用在排除名单里 | 21 个布局动作；「布局面板」「拖动吸附」只对快捷键 | WIN-04：排除应用在前台时把键还给它。后两个的菜单与搜索入口留着，「取消排除」只能从面板里按 |
| 只有一块屏 | 上一屏、下一屏 | WIN-12：单屏时不可用 |
| 辅助功能问过仍没给 | 21 个布局动作、「拖动吸附」「布局面板」 | WIN-02：拒绝后不占着键。还没问过时照常可用，第一次用时才问 |
| 其余 | 无 | 没有窗口、窗口不能动这类事只有执行时才知道，用浮条交代 |

「只对快捷键」写在 `availability(of:from:)` 里（F17）：入口是 `.hotkey` 时对这两个动作返回 `.notAccepted`，其余入口与其余动作都等于 `availability(of:)`。绑着的键放开期间，快捷键页写「已暂停」，与整体暂停一样。

前两项的结论翻转时才调用 `handoff.changes.send()`，授权变化的信号每次来都调用。前台换到本应用自己时不算换（搜索、设置窗打开时保持上一个结论）。离开排除应用后宿主按原绑定重新注册，注册不上就是快捷键页里的「已被占用」，这就是规格说的「离开再检查冲突」。

## 4. 数据与存储格式

一个组件一个值，经 `Preferences` 存取。

```swift
struct LayoutSettings: Codable, Equatable, Sendable {
    var snap: SnapMode = .off                 // off、direct、modifier
    var lastSnap: SnapMode = .direct          // 菜单开关重新打开时回到哪种
    var snapModifier: SnapModifier = .option  // option、control、shift、command
    var zones: [String: String] = [:]         // 热区名 → 动作 ID 或 "none"；没有的项取默认表
    var seamSnap = false
    var cycleSizes = false
    var screenMargin = 0                      // 点
    var windowGap = 0                         // 点
    var excluded: [ExcludedApp] = []          // bundleID 加添加时的显示名
    var didSetUpKeys = false                  // 「快捷键」开关已经定过，不再替用户改
}
```

| 规则 | 理由 |
|---|---|
| `zones` 只存用户改过的项，读不到或动作 ID 不认识时取默认 | 以后调整默认表、动作改名都不用迁移 |
| 十个热区名：`topLeft`、`top`、`topRight`、`left`、`right`、`bottomLeft`、`bottomFirst`、`bottomCenter`、`bottomLast`、`bottomRight` | 与画板 WinSetSnap 的十个按钮一一对应 |
| 默认表：四角→对应四分之一；左、右→半屏；上→最大化；底边三段→`firstThird`、`centerThird`、`lastThird` | 规格 7.3 |
| 边距、间距存用户填的值；用的时候按目标屏的上限截断，不回写 | 换了小屏不该悄悄改掉设置 |
| 排除名单存 bundle ID，显示名只作应用已卸载时的后备 | 路径会变，标识不变 |
| 快捷键、快捷键总开关不在这里 | 绑定归宿主（需求 5） |

只在内存里的三样，关闭插件即清：

| 名称 | 内容 | 上限 |
|---|---|---|
| `RestoreBook` | 每扇窗口一条：操作前所在的屏（连它当时的样子）、操作前矩形、操作后读回的矩形与所在的屏；写了却读不回时另留着上一条可用的 | 64 条，超出丢最旧的 |
| `SizeCycle` | 最近一次半屏动作的（窗口、动作、屏幕 UUID、结果矩形、第几步） | 1 条 |
| `PendingDrop` | 吸附松手到 `perform` 之间的（窗口、指针所在屏、拖动前矩形） | 1 条 |

不存窗口标题、内容、截图（规格 8.4）。

## 5. 几何（`Layouts/`、`Displays/`）

全部用 **CG 全局坐标**（左上为原点、逻辑点），与 AX 和 `CGWindowList` 一致。`NSScreen` 的矩形在 `DisplayProvider` 里按主屏高度翻转一次，之后不再出现左下原点。

```swift
struct Display: Equatable, Sendable { let id: CGDirectDisplayID; let uuid: String; let frame, visible: CGRect; var isPortrait: Bool { visible.height > visible.width } }
struct DisplayLayout: Equatable, Sendable { let displays: [Display] }      // 每次命令、每次拖动开始时现取，不缓存
struct Zone: Equatable, Sendable { var cols, col, colSpan, rows, row, rowSpan: Int }

enum Geometry {
    static func segments(_ length: Int, _ n: Int, gap: Int) -> [(start: Int, length: Int)]
    static func rect(_ zone: Zone, in visible: CGRect, margin: Int, gap: Int) -> CGRect
    static func limit(for displays: [CGRect], margin: Int, gap: Int) -> (margin: Int, gap: Int)   // 另一项不动时各自的最大值
    static func target(for action: LayoutAction, current: CGRect, on display: Display, settings: LayoutSettings, step: Int = 0) -> CGRect?   // 还原与换屏为 nil
    static func knownAction(of rect: CGRect, on display: Display, settings: LayoutSettings, step: Int = 0) -> LayoutAction?
}
```

| 规则 | 写法 | 理由 |
|---|---|---|
| 分段 | 可用长度 = 可用区边长 − 2×边距；`total = 可用长度 − (n−1)×间距`；每段 `total / n` 向下取整，余量全给末段 | 规格的 708 例子与「奇数余量归末段」，探针已核对 |
| 跨段 | 起点取首段起点，终点取末段终点，中间的间距算在内 | 三分之二与相邻的三分之一之间正好留一条间距 |
| 竖屏 | `isPortrait` 时三分类动作把列换成行 | 规格 7.2 |
| 边距、间距上限 | 三分后每段不小于 160 点宽、二分后每段不小于 120 点高，对所有已连接的屏取最小 | 规格要求「按当前屏幕能容纳的最大值算，不写死 120」；160×120 是常量 `Geometry.minimumZone`，可调 |
| 居中 | 尺寸不变，放到可用区（扣边距）正中；比可用区大时只挪不缩 | 「居中保持尺寸」，大小固定时左右分屏也可只挪位置贴边 |
| 最大高度 | 横坐标与宽度不变，上下占满可用区 | 规格 7.2 |
| 放大、缩小 | 宽、高各加减可用区的 5%，中心不动，再整体挪回可用区内；不超过可用区，不小于可用区的 25%；已经超出上下限的那一边不动 | 规格 7.2；下限是本文定的，避免缩成一条 |
| 连按循环 | 半屏动作的那一维按 1/2 → 2/3 → 1/3 取三分网格的 2 段、1 段，始终贴原侧 | WIN-06 |
| 当前屏 | 与窗口相交面积最大的屏；并列时取指针所在的那块 | WIN-12 |
| 认出已知分区 | 当前矩形与某个动作在当前屏算出的矩形四边都差不到 1 点，按表里的次序取第一个 | 跨屏时「已知分区按目标方向重算」不需要记状态，重启后也认得 |

## 6. 状态机与关键流程

### 6.1 一次布局动作（T36）

```mermaid
flowchart TD
    S[perform] --> T{call.target 是窗口?}
    T -->|否| N1["浮条：没有可移动的窗口"]
    T -->|是| X{窗口的应用在排除名单?}
    X -->|是| NA[抛 .notAccepted，不出提示]
    X -->|否| Q[排队：同一时刻只跑一个，等着的最多一个]
    Q --> I[后台：找到 AX 窗口，批量读一次]
    I -->|找不到或超时| N2["浮条：「X」的窗口不能移动 [排除]"]
    I --> G{合格?}
    G -->|最小化、全屏、模态、悬浮、本应用| N1
    G -->|位置不可写| N2
    G -->|尺寸不可写且动作要改尺寸| N3["浮条：「X」窗口大小固定"]
    G -->|合格| P[纯函数算目标矩形]
    P -->|与当前差不到 1 点| U[没变：不记还原点，不提示]
    P --> W[写尺寸 → 位置 → 尺寸，读回一次]
    W -->|读回等于目标| OK[记还原点]
    W -->|变了但不等于目标| L[保证标题栏够得着，记还原点，不提示]
    W -->|"完全没变，位置也不在目标上"| N2
    W -->|"完全没变，但只差大小"| U
```

要点：

- **找 AX 窗口**：`AXUIElementCreateApplication(pid)` 取 `kAXWindowsAttribute`，逐个用 `_AXUIElementGetWindow` 对窗口号。这个符号未公开，用 `dlsym` 在运行时取，取不到或报错时退到「AX 矩形与该窗口的 CG 矩形完全相等的唯一一个」；并列时取 `AXMain` 为真的，还不唯一就按找不到处理，不猜。理由：同一应用多窗口时，公开接口没有别的办法把窗口号对上。
- **合格的判定**（WIN-04）：角色是 `AXWindow`；子角色不是 `AXSystemDialog`、`AXFloatingWindow`、`AXSystemFloatingWindow`；`AXModal` 不为真；`AXMinimized` 不为真；`"AXFullScreen"` 不为真；进程不是本应用。非模态的 `AXDialog` 与 `AXUnknown` 放行（很多应用的设置窗和跨平台框架的主窗是这两种，**待实测**清单见第 15 节）。`"AXFullScreen"` 读不到时的退路：窗口矩形等于整块屏的 `frame` 就当全屏。
- 平滑排窗使用目标屏幕的 `CADisplayLink`。按实际经过时间取样，曲线为 `cubic-bezier(.35, 0, .25, 1)`，总时长 280 毫秒。辅助功能写入在后台串行执行，至多保留最新一帧。单帧写入超过约 33 毫秒就提前落位。连续改变方向时先停下并读回当前帧，再执行新命令，不把中间帧当成还原点。以下几种不打断，等在途动画落位后再执行：后一个动作要从窗口当前的大小或位置推算（居中、最大高度、放大、缩小、换屏）；在途的是换屏、还原或拖动吸附，停在半路会认错屏；窗口大小固定而后一个动作要改大小。关闭动画或开启系统的减少动态效果时跳过中间帧。
- **最终落位的写入次序**：尺寸、位置、尺寸。理由：先缩小才放得进新位置，挪过去以后原来被屏幕边界挡住的尺寸才写得进去。三次写完读回一次，到此为止，不循环（WIN-13「不反复强改」）。只改位置时只写一次。对方没应答就不再写下一步；写过却读不回来时，改问窗口列表此刻的位置，并把这条还原记录标成「没等到回应」。
- **受限时保住标题栏**：读回的矩形如果上沿在可用区之外，或左右都伸出可用区，再写一次位置，让左上角落在可用区内。只此一次。
- **超时**：对用到的应用元素和窗口元素各设 `AXUIElementSetMessagingTimeout(…, 1.0)`，不设全局值。理由：全局值会连带影响同进程里别的插件（听写插入也用 AX）。第一次读就超时即放弃。
- **排队**：执行器同一时刻只跑一个；等着的最多一个，新来的顶掉还没开始的，被顶掉的那次抛 `.cancelled`。理由：按住两个键快速连按时，中间那一步没必要真做，窗口也不会收到交叠的写入。

### 6.2 还原与连按

| 事件 | `RestoreBook` | 理由 |
|---|---|---|
| 布局动作读回的矩形与操作前不同（含受限） | 覆盖为「操作前矩形」 | WIN-08：只要实际变了就留还原点 |
| 没变、取消、完全失败 | 不动 | 不覆盖上一条 |
| 吸附 | 操作前矩形取**拖动开始时**的矩形 | WIN-08 |
| 「还原」时当前矩形 ≠ 记录里的操作后矩形（主屏换了、坐标平移的先换算再比） | 作废这一条，浮条「没有可还原的布局」 | 用户手动挪过。不装观察者，用到时再比 |
| 还原读回等于记录 | 删掉这一条 | 不变成来回切换 |
| 还原只恢复了位置或部分尺寸 | 留着，浮条「只还原了位置 [重试]」；位置也没到时写「没有完全还原」 | WIN-08 |
| 记录里的屏幕 UUID 已不在 | 先问「原来的屏幕已断开」，同意后按 6.5 的换算放到当前屏 | WIN-13 |
| 那块屏还在，但位置或分辨率变了 | 不问，按 6.5 的相对位置换算到它现在的可用区 | 原来的坐标可能已经在屏幕外 |
| 每次命令开始，且记录不为空 | 按窗口号问一次记录里的窗口还在不在（最小化、在别的桌面的算在），删掉已不在的 | 不必监听窗口关闭 |

`SizeCycle` 只在「连按切换大小」打开时用：窗口、动作、屏幕都与上一次相同，且当前矩形等于上一次的结果，步数加一；否则从第一步开始；吸附不算一步，也断开之前的。按住不放不连跳由宿主滤掉连发保证。

### 6.3 拖动吸附（T37）

吸附的总状态是算出来的：

```mermaid
stateDiagram-v2
    [*] --> 关: 设置为「关闭」或插件关闭
    关 --> 等授权: 设置为直接拖动或按住按键，未授权
    关 --> 监听: 已授权
    等授权 --> 监听: 授权变化的信号，或下一次 sync、布局动作时发现已授权
    监听 --> 等授权: 按下、拖动途中查询或松手时发现权限没了，或来了授权变化的信号（撤掉监听与预览）
    监听 --> 暂停: 幕布拉上或正在实时采集
    暂停 --> 监听: 采集结束
    监听 --> 关: 用户关闭
```

「监听」时装一个全局监听，只收左键按下、拖动、松开（按住按键的方式再加修饰键变化）。「等授权」「暂停」「关」都不装。一次拖动内部：

```mermaid
stateDiagram-v2
    [*] --> 待命
    待命 --> 已按下: 左键按下（查一次权限，0.01 毫秒）
    已按下 --> 待命: 松开（一次普通点击，什么都没查）
    已按下 --> 探查: 第一次拖动事件，取指针下最上层的普通窗口
    探查 --> 放弃: 没有窗口 / 属于排除的应用 / 窗口尺寸变了（在拉伸）/ 30 次事件后位置仍没变（拖的是文件或文字）
    探查 --> 移动中: 窗口位置变了且尺寸没变
    移动中 --> 命中: 指针进了热区（接缝要先在同侧停满 300 毫秒）
    命中 --> 移动中: 移出热区，撤落点框
    命中 --> 命中: 换了热区或换了屏，只显示新目标
    移动中 --> 已取消: Esc
    命中 --> 已取消: Esc，撤落点框
    命中 --> 提交: 松开时仍命中
    提交 --> 待命: 经交接发起同一布局动作，入口 windowSnap，目标是这扇窗
    移动中 --> 待命: 松开
    放弃 --> 待命: 松开
    已取消 --> 待命: 松开
```

要点：

- **怎样算「已确认的窗口移动」**：只用 `CGWindowList`。第一次拖动事件取一次全部在屏窗口（0.5 毫秒），找指针按下处最上层的 layer 0 窗口并记下矩形；之后每个拖动事件按窗口号取一次（0.08 毫秒）比对，位置变了而尺寸没变才算。确认之后不再查。理由：拖动途中不给对方应用发 AX 消息，不会拖慢它；拖文件、选文字、拉伸边缘、拖本应用的贴图（本应用的事件到不了全局监听）自然都不触发。
- **确认后查一次合格**：在后台做一次 6.1 的批量读，结果记在这次拖动里。不合格即放弃；尺寸不可写的窗口只对设成「居中」的热区出落点。读超时（250 毫秒）按合格处理，交给松手时的执行去判。**待实测**：对方正处在拖动循环里时 AX 读是否及时返回。
- **热区判定**是纯函数 `HotZones.hit(_:in:settings:modifiers:isShared:)`：
  - 取指针所在屏的 `frame`（不是可用区，指针够得到菜单栏和程序坞下面的边）。
  - 角先于边：离一条边不到 8 点、同时离相邻边不到 48 点，就是角。
  - 底边扣掉两个角区后三等分。
  - 按住按键的方式下，事件带的修饰键里没有所选的那个就不算命中。
  - 该热区设成「不吸附」不算命中。还原、放大、缩小、上一屏、下一屏不能设到热区上，存着的认不出时按默认。
  - 这条边外面紧挨着另一块屏（共享边）时（角上碰到的两条边都是才算，有一条在外沿就照外沿处理）：没开「两屏接缝也吸附」不算命中；开了要停满 300 毫秒。
- **接缝的 300 毫秒**：进入共享边的 8 点带时起一个一次性的延时任务，到点才出落点框；离开这条带或越到另一块屏就取消并重新判定。指针停住不动时没有事件，所以必须用这一个延时任务，不是轮询。
- **落点框**的矩形与松手后的结果用同一个 `Geometry.target`，四边各内缩 5 点，品牌黄 4 点描边、圆角 12、填充 `rgba(255,181,31,.18)`，内外各一圈 1 点深色线保证在任何壁纸上看得见（画板 `land()`）。无边框、不激活、鼠标穿透的面板，一次吸附只建一个、撤掉时只 `orderOut`，关闭吸附时才释放。
- **层次**：落点框与被拖的窗口同一层级，排在它**下面**（`order(.below, relativeTo: 窗口号)`），画板就是这样画的。**待实测**：对别的进程的窗口号是否生效；不生效的退路是浮在最上层，18% 的填充本身看得透。
- **Esc**：只在「移动中」和「命中」期间加装一个全局按键监听，只看键码 0x35，松手即撤。它只能旁听，Esc 同时也会到前台应用。**待实测**：拖动途中前台应用拿到 Esc 是否有副作用；有的话改向底座要「会话期间的临时全局键」。
- **松手提交**：先在主线程记下 `PendingDrop`，再发起交接。`perform` 看到入口是 `.windowSnap` 且窗口相同，就用其中的屏幕（指针所在屏，不是窗口面积最大的屏）和拖动前矩形。路由照常复核权限与目标，窗口这时已经不在就得到 `.stale`，不会去动别的窗口。
- **立即撤销**：锁屏、睡眠、屏幕变化（`SystemEvents`）、前台换了应用、权限没了、插件停用、幕布拉上，任何一个发生都把这次拖动转成「已取消」。

本应用自己的截图选区盖着全屏时，鼠标事件发给本应用，到不了全局监听，吸附自然不判定；`Curtain.isDrawn` 再兜一层。录制这类不盖屏的实时采集看能力 `.captureProbe`（需求 9）：有带 `capturesScreen` 或 `startsLiveCapture` 的调用在进行、或有实时采集的占用，就算正在采集。

### 6.4 布局面板（补卡）

`windows.panel` 的 `perform` 打开面板后立即返回，面板记成一条占用。再次调用即收起。理由：面板不是一次有头有尾的会话，等它关闭才返回会让同一组件的布局动作嵌在这次调用里。

| 项 | 做法 |
|---|---|
| 窗口 | Look 的 `FloatingPanel`（无边框、不激活、可成为 key）。不激活本应用，目标应用保持在前台。`LayoutEnvironment.panel` 是它的注入点，测试里不建真的 |
| 位置 | 目标窗口所在屏的可用区右上角，各内缩 8 点；没有目标时取指针所在屏。画板画在菜单栏图标下方，两者在主屏上是同一处，这样不必向宿主要图标位置 |
| 尺寸 | 宽 540，圆角 14；7 列 3 行，按 21 个动作的表序；格间距 4，圆角 9；有任何一项绑了键时格高 66，否则 48 |
| 头部 | 目标应用的图标与名称；右侧是当前悬停或选中的动作名；齿轮「窗口设置」 |
| 锁定 | 打开时记下 `call.target`，之后不再变 |
| 键盘 | 打开时什么都不选，误按回车不动窗口。方向键在格子间移动并跳过变淡的格：左右照次序走、到行尾接下一行，上下取那一行里最近的；回车或空格执行；Tab 在格子与右上角的按钮之间换；Esc 收起。每格是一个按钮，旁白读「左半屏，⌃⌥←」；键盘换选后播报同一句，悬停不播报 |
| 预览 | 悬停或选中时用 6.3 的同一个落点框画出结果，不改窗口 |
| 执行 | `handoff.perform(动作, at: .windowPanel, target: 锁定的窗口)`。先收起再执行，落点框不盖在动着的窗口上 |
| 窗口关了 | 没有通知可收，也不轮询：每次选格、悬停、执行之前核对一次，没了就换成「没有可移动的窗口」 |
| 屏幕插拔、授权变了 | 重新摆放并重算状态 |
| 收起 | Esc、失去 key、点面板外、前台换了应用、锁屏、睡眠、插件停用。请求权限期间失去 key 不收起；系统的请求不等用户答复就返回，所以用户去系统设置时面板随前台收起，授权后重新打开（WIN-02，不重放） |

打开时在后台做一次 6.1 的批量读，决定状态（画板 WinPanelStates）：

| 情况 | 头部 | 格子 |
|---|---|---|
| 没有目标或不合格 | 没有可移动的窗口 | 全部变淡 |
| 未授权 | 移动窗口需要「辅助功能」权限 [去允许] | 全部变淡。「去允许」：没问过时调能力 `.permissions` 的 `request(.accessibility)`；问过仍没给的，收起面板并打开系统设置 |
| 尺寸不可写 | 「X」 窗口大小固定 | 可用左右贴边、居中、换屏，有记录时可还原 |
| 应用已排除 | 「X」 已排除 [取消排除] | 全部变淡。按钮直接改设置 |
| 只有一块屏 | 正常 | 上一屏、下一屏变淡 |
| 没有还原记录 | 正常 | 还原变淡 |
| 目标在竖屏上 | 正常 | 三分类用竖屏的图与叫法 |

### 6.5 多屏（T38）

| 规则 | 写法 |
|---|---|
| 次序 | 先分列：一块屏的中心横坐标落在某一列第一块屏的横向范围内就归这一列；列按最左的横坐标排，列内按纵坐标从上到下。上一屏、下一屏在这个次序上循环 |
| 跨屏换算 | 当前矩形是已知分区（第 5 节，半屏连按出来的三分之二、三分之一也算）就在目标屏按同一个动作重算（竖屏自动换成上中下）；否则保持尺寸（超过目标可用区时截到可用区），中心点在可用区里的相对位置不变，再整体挪回可用区内 |
| 不同缩放 | 全程逻辑点，不需要换算 |
| 单屏 | `availability` 返回 `.notAccepted`；`SystemEvents.displaysChanged` 时重算并发变化信号 |
| 共享边 | `DisplayLayout.seams(on:of:)` 给出一条边上与别的屏相贴的区间，`isSeam(_:of:at:)` 判某一点，供 6.3 用 |
| 断屏还原 | 见 6.2。同意后用上一行的「否则」分支把操作前矩形换到当前屏 |

只移动目标这一扇窗，不跨桌面空间搬别的窗口，不改系统或 Rectangle 的任何设置。

## 7. 并发与取消

| 情形 | 行为 |
|---|---|
| 所有状态（设置、还原记录、拖动状态、面板） | `@MainActor` |
| AX 读写 | 只在 `owner.run("排窗")` 的 `work` 里；`WindowSystem` 是 `Sendable`，不持有状态 |
| 两次布局动作挨得很近 | 6.1 的排队规则 |
| 写到一半被取消 | 每一步写入前查一次取消；已经写了的不回滚，照常读回并记还原点（用户还能按「还原」） |
| 执行途中插件被停用 | `owner.run` 不让结果进 `commit`；`shutdown()` 等正在跑的那一个结束（最坏是几次 1 秒的超时） |
| 拖动途中的合格查询晚回来 | 结果带着这次拖动的编号，编号不符就丢掉 |
| 接缝延时任务 | 离开、换屏、松手、取消时一律 `cancel()` |
| `shutdown()` | 撤全局监听与按键监听、关落点框与面板、取消延时任务、清三样内存记录、结束 `SystemEvents` 与前台应用的订阅。不改任何窗口的位置 |
| 提示窗 | 不 `runModal`。「原来的屏幕已断开」经底座的询问服务（需求 8） |

## 8. 设置页与菜单行

### 设置页（需求 4 提供挂点；视图在本目标的 `Settings/`）

页头「窗口」与总开关、权限警告条由宿主画。警告条用底座现成的句式「窗口需要「辅助功能」权限」加「去允许」，排在分页控件上面，缺权限时再下面还有一行「窗口布局」和它自己的「去允许」；画板写的是「移动窗口需要…」、只有一条，以底座为准。这块设置区声明 `actions`（全部能绑键的动作），功能页就不再逐行列它们。查找或「设置快捷键」定位到某个动作时，先换到摆着它的那一页，再框出来。下面分三页：

| 页 | 行 | 绑定 |
|---|---|---|
| 布局 | 卡片头「快捷键」、按钮「应用预设…」、开关（默认关） | 开关是宿主的「暂停这个组件的全局键」（`context.shortcuts.isOwnPaused` 取反，需求 5）。关着时格子不显示键帽。「默认关」不是宿主那一侧的默认值（它默认不暂停）：开启前确认（`LayoutConsent.ask`，登记在 `beforeEnable`）通过后写一次 `isOwnPaused`，并在本组件偏好里记下已经设过（`didSetUpKeys`），之后不再动它。没有同类工具时写成暂停；有同类工具时按用户选的写。从没设过、功能也没开时，开关照默认显示关；用户自己拨一次也算设过，开启时不再替他改。应用预设不会替用户打开这个开关 |
| | 7×3 的格子：分区图 50×33、名称、键帽或虚线「+」 | 键帽是宿主给的控件，与快捷键页同一份绑定；录入框与没录成的原因也由它显示，比格子宽：盖在旁边的键帽上面，靠边的往里挪，不撑开那一行。保存过的键没有生效（「已被占用」等）会一直留着，不能盖住旁边：键帽照原样，名称前加一个三角，原因在悬停提示和旁白里。哪些键没生效由能力 `.keyConflicts` 告诉（登记处从快捷键页那份状态接上） |
| | 「布局面板」一行，行尾是键帽，只在「快捷键」开着时有 | 画板没有画；不摆就没有地方给它绑键 |
| | 「平滑移动窗口」开关（默认开），跟随系统的减少动态效果设置 | `smoothMovement` |
| | 「连按切换大小」开关（默认关），旁边三张小图 | `cycleSizes` |
| | 「屏幕边距」「窗口间距」步进器，「N 点」 | 超过上限时红框加红字「最多 N 点」，不保存，保留原值 |
| 拖动吸附 | 「拖动吸附」分段：关闭、直接拖动、按住按键 | `snap`。选了「按住按键」多出一行「按住」弹出菜单，默认「⌥ Option」。「快捷键」开关开着时，这一行多一个键帽，绑「拖动吸附」这个动作（画板没有画；不摆就没有地方给它绑键） |
| | 屏幕示意图上十个按钮，各显示当前布局的小图 | 点开菜单：当前布局打勾、「下半屏」（只有底边三段有）、「其他布局 ›」、「不吸附」。吸附关着时整块 45% 透明、不可点 |
| | 「两屏接缝也吸附」开关 | `seamSnap` |
| | 警告条「「Rectangle」也在吸附 [关闭吸附]」 | 进入这一页时查一次同类工具，开着吸附且查到才显示 |
| | 说明文字一行（系统平铺开着时） | 读一次 `com.apple.WindowManager` 的 `EnableTilingByEdgeDrag`，为真或没有存值（系统默认开着）就显示 |
| 排除的应用 | 应用图标、名称、「−」；末行「+ 添加应用」；空的时候只有标题与「+ 添加应用」 | SwiftUI `.fileImporter(allowedContentTypes: [.applicationBundle])`，贴在设置窗上，取 bundle ID |

每次改动：存 `LayoutSettings`，然后经设置上下文发起 `windows.sync`。视图不为了画自己去创建组件实例，只读写设置。

「应用预设…」打开宿主的批量预检面板（画板 WinSetPreset），内容是本组件全部建议键：冲突的列在上面并写明原因与结果（「保持 ⌃⌘←」或「留空」），可用的列在下面，按钮「应用 N 个」。⌘⏎ 的提醒（「⌘⏎ 常用来发送」）是录键控件的事，对所有插件都该有（需求 5）。

### 菜单与搜索（需求 6、7）

「窗口布局 ›」一行，子菜单分段：半屏四个｜四角四个｜三分五个｜居中、最大化、最大高度、放大、缩小｜上一屏、下一屏｜还原｜拖动吸附、布局面板。这一行在「全部工具」里；没有组合键的动作行尾空着。

| 行 | 状态 |
|---|---|
| 布局动作 | 行尾是实际绑定的键，「快捷键」开关关着时不写；不可用（排除应用在前台、单屏的上下一屏）时不出现。排除的应用在前台时子菜单只剩「拖动吸附」「布局面板」 |
| 整个子菜单 | 辅助功能问过仍没给时一项都不剩，「窗口布局 ›」整行不出现；还没问过时照常列出，第一次用时才问 |
| 三分类五项 | 菜单与搜索里一律用横屏的叫法与图（框架裁决：菜单行不随目标屏改标题）；上、中、下只在布局面板与设置页出现，搜索仍能用别名搜到 |
| 拖动吸附 | 「监听」时打勾；「暂停」时打勾并在行尾写灰字，文字由底座定（现在是「录屏结束后继续」，画板写「录制时暂停」）；「等授权」「关」不打勾 |
| 布局面板 | 无状态 |

搜索面板里选窗口动作时，输入行右侧显示目标应用的图标与名称（画板 WinSearch），由宿主画。

## 9. 错误与文案

`perform` 的结果只有三种：做成了或受限但改了，返回 `.empty`；没做成且已经用浮条说清楚，抛 `.failed(.told, 文案)`（需求 8，宿主只记录不弹窗）；路由自己判出的失败照宿主的规矩走。

| 情形 | 文案 | 按钮 | 来源 |
|---|---|---|---|
| 没有目标、目标不合格 | 没有可移动的窗口 | 无 | WinStates |
| 位置不可写、找不到 AX 窗口、对方超时或拒绝、读回完全没变 | 「X」的窗口不能移动（取不到应用名写「这个应用的窗口不能移动」） | 排除；应用没有标识时没有按钮 | WinStates |
| 尺寸不可写而动作要改尺寸 | 「X」窗口大小固定 | 无 | 面板文案，用作浮条是本文新增 |
| 读回与目标不同（应用有最小尺寸等） | 不提示 | — | 用户决定，WIN-13 |
| 还原只成功一部分 | 只还原了位置；位置也没到时「没有完全还原」 | 重试 | WinStates；后一句画板没有 |
| 没有还原记录或记录已作废 | 没有可还原的布局 | 无 | **本文新增，画板没有** |
| 还原时原屏已断开 | 原来的屏幕已断开 | 取消、还原到这块屏幕 | WinDialogs（询问窗） |
| 未授权 | 允许辅助功能／用来移动窗口，不读取屏幕。 | 以后、打开系统设置 | WinDialogs（宿主的说明窗） |
| 执行前窗口已关闭（路由判 `.stale`） | 宿主现有的那一句 | — | 建议宿主对这类失败改用浮条（需求 8） |
| 排除应用里经面板执行 | 不提示 | — | 面板头部已经写明 |
| 开启时发现同类工具 | 「Rectangle」也在管理窗口／同时使用会重复响应。 | 三选一；取消、打开 | WinDialogs（需求 8 的开启前确认） |
| 设置页：系统平铺开着（没有存值也算，系统默认开着） | 系统的「拖移到屏幕边缘来平铺」也开着，两边会同时出现落点。 | 无 | **本文新增，画板没有** |

浮条按钮：「重试」经 `handoff.perform(windows.restore, at: .windowPanel, target:)`；「排除」直接把这个应用加进设置并发起 `windows.sync`。浮条出现在目标窗口所在的屏，样子与停留时间由底座定。

同类工具的名单（WIN-01 要求 T36 开工时定并写回规格）：`KnownTools.names` 里有五个：Rectangle（本机核对过），Rectangle Pro、Moom、Loop、Swish（标识取自 Homebrew 的安装清单）。Magnet、BetterSnapTool 没查到标识，没有加。检测是开启那一刻与进入吸附设置页时各读一次正在运行的应用，不轮询。

## 10. 性能与空闲时的零活动

| 状态 | 常驻的东西 |
|---|---|
| 插件关闭 | 没有实例，没有监听，没有键 |
| 插件开启，吸附关闭，没有排除名单 | 实例本身；`SystemEvents` 的一个订阅（屏幕变化时才触发）。没有定时器，没有鼠标监听 |
| 有排除名单 | 再加「前台应用变了」的一个系统通知 |
| 吸附开着，鼠标没按下 | 再加一个全局监听。没有事件就没有任何执行 |
| 一次普通点击 | 一次 `AXIsProcessTrusted()`，0.01 毫秒 |
| 一次拖动 | 一次全部窗口列表 0.5 毫秒；确认前每个事件 0.08 毫秒，最多 30 次；确认时一次后台 AX 读；之后每个事件只跑纯函数 |
| 命中期间 | 一个落点框面板、一个按键监听、最多一个 300 毫秒的延时任务 |
| 一次布局动作 | 一次批量读、三次写、一次读回，加可能的一次补位；目标是按键到窗口到位 100 毫秒以内，**待实测** |

没有任何轮询。权限只在有事发生时查：按下鼠标与松手提交时、布局动作执行前（路由）与读写窗口前、面板刷新时、宿主问可用性时、`windows.sync`，吸附开着时截屏开始与结束，以及授权变化的信号到来时。

## 11. 隐私

- 只读窗口的位置、尺寸、角色与状态，以及应用的标识、名称、图标。不读窗口标题与内容，不读屏幕像素，不截图（WIN-02）。
- 存盘的只有第 4 节的设置；还原记录只在内存，关闭插件、退出应用即无。
- 日志与诊断里只写动作 ID、结果类别、耗时，不写应用名与窗口矩形。
- 不联网。
- 未公开依赖共三处，都有公开接口的退路：`_AXUIElementGetWindow`（对窗口号）、`"AXFullScreen"`（判全屏）、`com.apple.WindowManager` 的偏好键（只读，判系统平铺）。

## 12. 怎样写成不显示窗口的测试

系统调用全在协议后面，包里的测试只用替身，不建窗口、不装真监听、不要权限。

```swift
protocol WindowSystem: Sendable {
    var isTrusted: Bool { get }
    func onScreen() -> [WindowInfo]                                   // CG：窗口号、pid、矩形、层，前后次序
    func info(_ window: ScreenTarget.Window) -> WindowInfo?            // CG
    func existing(_ windows: Set<ScreenTarget.Window>) -> Set<ScreenTarget.Window>   // CG：这些里还在的
    func inspect(_ window: ScreenTarget.Window, timeout: Double) throws(WindowFault) -> WindowTraits   // AX 批量读
    func place(_ window: ScreenTarget.Window, _ rect: CGRect, resize: Bool, stop: @Sendable () -> Bool) throws(WindowFault) -> CGRect   // 写入并读回；每写一步前问一次要不要停
}
@MainActor protocol PointerEvents { func watch(_ kinds: Set<PointerEvent.Kind>, _ body: @escaping @MainActor (PointerEvent) -> Void) -> Subscription }
@MainActor protocol DisplayProvider { func layout() -> DisplayLayout; var pointer: CGPoint { get } }
@MainActor protocol AppDirectory { func identity(of process: Int32) -> AppIdentity?; var front: AppIdentity? { get }; var running: Set<String> { get }; func onFrontChange(_ body: @escaping @MainActor (AppIdentity) -> Void) -> Subscription; /* 另有 installed、identity(at:)、tilesByDragging，设置页用 */ }
@MainActor protocol PreviewPresenting { func show(_ rect: CGRect, below window: ScreenTarget.Window?); func hide(); func close() }
```

| 测什么 | 怎么测 |
|---|---|
| 分段、网格、上限、居中、放大缩小、循环、认分区、屏幕次序、跨屏换算、共享边 | 纯函数加数值表。必有：1440/8/8 → 708；1441 → 720、721；竖屏三分；两屏并排与上下叠的次序 |
| 热区 | `HotZones.hit` 的表：四角先于边、底边三段、修饰键、不吸附、接缝开与关 |
| 执行器 | `FakeWindows` 可设成：照单全收、有最小尺寸、只接受位置、尺寸不可写、位置不可写、完全不理、超时、窗口中途消失。断言写入次数不超过四次、还原点与提示的对应 |
| 还原与连按 | 连续两次只还原上一步；手动挪过即作废；部分还原保留；循环在换窗、换动作、换屏后重置 |
| 拖动 | `FakePointer` 喂事件序列、`FakeWindows` 按步改窗口矩形：点击不查窗口；拖文件 30 次后放弃；拉伸放弃；确认后进热区出预览；Esc 后到松手不再出；松手只发一次交接，入口是 `.windowSnap` |
| 接缝延时 | 用闸门控制的时钟（注入 `LayoutEnvironment.wait`），不写固定等待 |
| 撤权、锁屏、幕布 | 改替身的 `isTrusted`、发 `SystemEvent`、拉幕布，断言预览收起、监听数归零 |
| 启停十轮 | `FakePointer`、`FakeApps` 数订阅，十轮开启关闭后都是零（T38） |
| 路由整合 | `RouterBench` 加本组件：三个入口带同一目标得到同一矩形；目标消失得到 `.stale` 且替身没有收到写入；排除应用在前台时布局动作不可用 |
| 面板 | 只测 `PanelModel`：状态表、方向键跳过变淡的格、回车发出的动作与目标。`LayoutPanel` 窗口本身不在包测试里建 |
| 设置 | `LayoutSettings` 的编解码、未知动作 ID 回到默认、超限拒绝 |

真窗口、真监听的检查只有第 15 节那张清单，放应用测试目标，按「会弹窗的测试只在用户离开电脑时跑」的约定执行。

## 13. 要底座提供的

**框架裁决**（以[框架扩展设计](framework.md)为准；下表原文保留作需求记录，名字与本段不同的以本段为准）

| # | 定下来的做法 | 框架卡 |
|---|---|---|
| 1 | 快捷键按下时、菜单打开时、搜索面板打开前各取一次前台窗口，给 `usesTarget` 的动作填 `Invocation.target`；搜索输入行右侧显示目标应用 | F09、F10、F11 |
| 2 | 清单写 `resume: "windows.sync"`，入口是 `.resume`（原 `.system`）。`wantsResume` 用默认实现（恒为真）：组件开着就在启动后创建实例，理由见第 10 项 | F01、F04 |
| 3 | 清单 `surfaces: [.windowSnap, .windowPanel]`；交接认调用方自己声明的入口，并可发起自己的动作 | F01、F04 |
| 4 | `Registration.settings`，视图接收 `SettingsContext`。键帽用 `Look.ShortcutCap(action:)`；「应用预设…」用 `context.reveal.reveal(.keyPreset("windows.layout"))` 打开宿主的批量预检面板；发起动作用 `context.perform`；设置改动后发 `windows.sync`（入口 `.settings`） | F06、F09 |
| 5 | 按组件暂停全局键：能力 `.shortcuts` 的 `isOwnPaused`（设置区里是 `context.shortcuts`，它按本组件的编号造，暂停的是本组件的键）；暂停时快捷键页显示「已暂停」，菜单与搜索不显示这些键；默认值由本组件在首次确认后设一次（见第 8 节设置表）。⌘⏎ 提醒在快捷键页。首次打开只列默认开启的和已经开着的功能的建议键（T46 改在 `FirstRunModel`） | F09；T08 |
| 6 | 同一组件的动作超过 8 个时菜单自动收进子菜单并按 `placement.section` 分段：菜单里的动作 `section` 取 0 至 6，对应菜单一节写的七段（`placement.group` 只有两个值，分不出来）；打勾只给写了 `isToggle` 且等于某条活动 `control` 的动作，本组件只有「拖动吸附」；行尾备注只有系统暂缓一种。**不做**随目标屏改标题 | F01、F10 |
| 7 | 不做。菜单与搜索用系统图标，设置页与面板自绘 | — |
| 8 | 浮条用能力 `.notices`（`place: .near(窗口矩形)`，矩形用 CG 全局坐标，就是辅助功能读回来的那个，不用换算；一个按钮；`show` 不返回凭据，同 `key` 的新浮条顶掉旧的）；已告知的失败抛 `.failed(.told, …)`；询问用能力 `.prompts`；开启前确认用 `Registration.beforeEnable`（三选一用 `Question.choice`）。路由判出的目标失效仍用宿主现有提示，不改 | F07、F01、F10、F06 |
| 9 | 不进框架。由 `Windows/Layout+Registration.swift` 登记能力 `.captureProbe`：看进行中的调用有没有采集屏幕的，再看 `LiveCapture` 的占用。结束时不轮询，跟着幕布与会话的变化信号重看一次 | — |
| 10 | 不改路由。组件在 `availability(of:)` 里看能力 `.permissions`：辅助功能问过仍没给就返回 `.notAccepted`，快捷键中心对它本来就放开键；`permissions.changes` 来了就发 `handoff.changes`。面板上「去允许」调 `request(.accessibility)` 返回假时不抛错，面板照旧写着「移动窗口需要「辅助功能」权限」。这要求实例在启动后就存在，所以第 2 项的 `wantsResume` 恒为真 | F08 |
| 11 | `Look.FloatingPanel(style: takesKeyboard)` | F02 |
| 12 | 目标窗口在测试里直接设 `HotkeyCenter.target` 闭包；`FakeNotices`、`FakePrompts` 在 `ToolkitTestSupport`；`RouterBench` 支持 `.resume`、`.settings` 入口与清单 `surfaces` | F01、F04、F09 |

取消空动作 `windows.authorize`（第 3、8 节已改）。几何与执行器（`Layouts/`、`Commands/LayoutEngine` 等纯逻辑）在 F03 合入后即可开工；菜单子菜单的验收等 F10。

「无」表示没有就做不出对应的完成标准。

| # | 能力 | 为什么 | 没有时的退路 |
|---|---|---|---|
| 1 | 目标窗口：热键、菜单、搜索为 `usesTarget` 的动作填 `Invocation.target`；搜索输入行显示目标应用 | A33，WIN-03；听写插入也要「唤起前的那扇窗」 | 热键与菜单：`target` 为空时本组件自己取前台窗口（临时代码，底座到位后删）。搜索：无 |
| 2 | 常驻恢复：清单声明一个动作，启动后、开启后由宿主以 `.system` 入口各调用一次 | 重启后吸附继续；排除应用一到前台就放开键。剪贴板历史、目录索引同样需要 | 无（T37） |
| 3 | 组件自己的入口：交接接受组件声明的入口，并可发起自己的动作 | 吸附松手与面板都必须走路由（T37 明文）。听写组的第 4 项是同一件事 | 无 |
| 4 | 设置区：登记处给视图；上下文给本组件的设置存取、某个动作的键帽控件、批量应用建议键的预检面板、发起本组件动作、打开设置某一页 | 画板的三页设置。听写组第 1、10 项的扩展 | 无 |
| 5 | 快捷键：按组件暂停全局键；首次打开窗口不列默认关闭的组件的建议键；录键时对 ⌘⏎ 这类常用组合给提醒 | WIN-01「默认不占任何键」「快捷键独立开关」，WIN-05 | 开关关＝逐个清除，开＝打开预设面板（丢自定义键，不达标） |
| 6 | 菜单：组件的动作收进一个子菜单并分段；向活实例问每一行的勾选、行尾备注、随目标改的标题 | 画板 WinMenu、WinStates | 无 |
| 7 | 动作图标可由登记处提供图片 | 21 个分区图自绘，菜单、搜索、快捷键页共用 | 菜单与搜索先用系统图标（已核对 `rectangle.lefthalf.inset.filled` 等存在），设置页与面板用自绘 |
| 8 | 提示：状态浮条（带一个按钮）；「已告知」的失败不再弹窗；目标失效改用浮条；组件可用的询问窗；开启组件前的确认步骤（带单选） | 第 9 节。听写组第 2、8 项 | 浮条先在本目标里用 `FloatingPlate` 自己搭；失败抛 `.cancelled`；断屏询问改成浮条按钮；开启确认改成设置页的警告条 |
| 9 | 「正在实时采集」的信号 | WIN-14；静态截图用现成的 `Curtain` | 录制交付前没有影响；交付时由录制那张卡补 |
| 10 | 权限：问过仍没给时按键入口不可用并放开键；权限状态变了发信号 | WIN-02「拒绝时热键不保持活动」 | 键继续占着，每次按下出说明窗（不达标）；吸附在下一次 `sync` 或布局动作成功时才发现已授权 |
| 11 | 可接收键盘的不激活浮动面板（Look） | 面板；听写、识字的结果面板同类 | 照 `PinPanel` 自建 |
| 12 | 测试支持：目标窗口替身、浮条与询问的替身、`RouterBench` 支持 `.system` 入口 | 第 12 节的路由整合测试 | 本组先放在自己的测试目录里 |

## 14. 每张卡的改动文件与交接

框架裁决后没有串行文件：`Package.swift` 的目标与测试目标、`Plugins.swift` 的插件头（次序 80）与占位登记 `Windows/Layout+Registration.swift` 已由框架卡 F03 加好。之后三张卡都只在自己的子目录里加文件。

### T36 布局命令

| | |
|---|---|
| 拿到 | T03、T04 现成的运行时与热键；需求 1、3、4、5、6、8 |
| 新增 | `Layouts/{Zone,Geometry,ZoneGlyph}.swift`；`Commands/{LayoutComponent,LayoutActions,LayoutEngine,Targeting,RestoreBook,SizeCycle,KnownTools,LayoutNotice}.swift`；`Displays/{DisplayLayout,CurrentDisplay}.swift`；`System/{WindowSystem,AXWindowSystem,DisplayProvider,AppDirectory}.swift`；`Settings/{LayoutSettings,LayoutSettingsModel,LayoutSettingsView,LayoutTab,ExcludedTab}.swift`；`App/Composition/Windows/Layout+Registration.swift` |
| 交出 | `Geometry.target`、`LayoutEngine.apply`、`Targeting.inspect` 的结果类型、`PreviewPresenting` 协议、`LayoutSettings` 全部字段（含吸附的，默认值即关闭）、`PendingDrop` 的读取点 |
| 测试起点 | `GeometryTests`（708 那一条先写）、`LayoutEngineTests`（含还原记录）、`RoutingTests` |
| 写回规格 | WIN-01 的同类工具名单 |

### T37 拖动吸附

| | |
|---|---|
| 拿到 | T36 的执行器、几何、设置；需求 2、3、9、10 |
| 新增 | `Snapping/{DragTracker,HotZones,SnapState,PreviewPanel}.swift`；`System/PointerEvents.swift`；`Settings/{SnapTab,ZoneMap}.swift` |
| 改动 | `LayoutComponent`：`windows.snapToggle`、`windows.sync` 里对齐吸附状态；`holdings` 加监听与落点框 |
| 交出 | `HotZones.hit` 里共享边的判断留一个注入点（`isShared(edge, display) -> Bool`）；`PreviewPanel` 给面板卡复用 |
| 测试起点 | `HotZonesTests`、`DragTrackerTests`（点击、拖文件、拉伸、确认、Esc、松手各一条） |

### T38 多屏

| | |
|---|---|
| 拿到 | T36、T37 |
| 新增 | `Displays/{DisplayOrder,CrossDisplay,Seams}.swift`；`Tests/WindowsLayoutTests/Integration/` |
| 改动 | 接上 `previousDisplay`、`nextDisplay` 与单屏时的不可用；`HotZones` 的共享边注入点接 `Seams`；`DragTracker` 加 300 毫秒延时与越屏重判；`RestoreBook` 的断屏分支 |
| 测试起点 | `DisplayOrderTests`、`CrossDisplayTests`、启停十轮 |

### 窗口布局面板

| | |
|---|---|
| 拿到 | T36；`PreviewPanel`（T37，没有时面板先不画预览）；竖屏叫法（第 3 节的表，T36 已有） |
| 新增 | `Panel/{LayoutPanel,PanelModel,PanelView}.swift` |
| 改动 | `LayoutComponent`：`windows.panel` |
| 可并行 | T36 合入后与 T37 并行 |

## 15. 风险与待实测

都要真实窗口与授权，在用户离开电脑时做；每条写了不成立时的退路。

| # | 待实测 | 不成立时 |
|---|---|---|
| 1 | `_AXUIElementGetWindow` 在当前系统可用，返回的号与 `CGWindowList` 一致 | 已有矩形匹配的退路；系统升级后符号消失也只是退到它 |
| 2 | `"AXFullScreen"` 对原生全屏的窗口为真 | 用「矩形等于整块屏」判断 |
| 3 | 菜单栏菜单打开时前台应用不变（目标取得到） | 由底座在菜单打开前取（需求 1 本来就这样要求） |
| 4 | 写「尺寸、位置、尺寸」后一次读回就是最终值，没有动画中的中间值 | 读回前等一个主循环周期；对开着 `AXEnhancedUserInterface` 的应用，执行期间临时关掉、做完恢复（Rectangle 的做法，未公开属性） |
| 5 | 常见应用的子角色：终端、访达、浏览器、Electron、Java、Qt、系统设置 | 调整 6.1 的放行表 |
| 6 | 全局鼠标监听在未授权输入监控时能收到别的应用的拖动事件 | 头文件只说按键类需要授权。收不到就得改用事件捕获，那需要另一项权限，届时停下来问。需要改写事件时，用底座的滚动事件服务的做法，见[鼠标：滚动](../../mouse-scroll/spec.md) |
| 7 | 拖动途中对被拖应用做 AX 读能及时返回 | 250 毫秒超时后按合格处理 |
| 8 | 落点框排在别的进程的窗口下面 | 浮在最上层 |
| 9 | 松手后立刻写入不会被对方应用自己的拖动收尾覆盖 | 提交前等一个主循环周期 |
| 10 | Esc 旁听不引起前台应用的副作用 | 向底座要会话期间的临时全局键 |
| 11 | 不激活的面板成为 key 后方向键、回车、Esc 都到面板；此时排窗正常 | 面板改为激活本应用并在收起时把焦点还回去（要底座的焦点管理对组件开放） |
| 12 | 无响应的应用：1 秒超时生效，不卡主线程 | 已在后台执行；最坏是一次浮条晚出 |
| 13 | 多屏、不同缩放、竖屏、接缝、热插拔 | 本机只有一块屏，T38 需要外接屏 |
| 14 | 与 Rectangle 同时开着时的重复响应 | 这正是开启时提示的原因；不改它的设置 |
| 15 | macOS 自带平铺与本吸附同时出现时的观感 | 只提示，不改系统设置 |

画板与本文的出入（都取了保守做法，没有另外提问）：权限警告条用底座句式；「拖动吸附」页在快捷键开着时多一个键帽，「布局」页的网格下面多「布局面板」一行；菜单用系统图标，暂停时的行尾文字由底座定；询问窗用应用图标，「没有可移动的窗口」用通用的信息图标；新增两句文案（「没有可还原的布局」、系统平铺那一句）；「窗口大小固定」从面板文案借作浮条；面板从热键或搜索打开时的位置；执行后面板收起；不能移动的窗口在面板里也写「没有可移动的窗口」。
