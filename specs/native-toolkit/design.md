# Popdo「截图标注版」实现设计

供 T01、T02、T03、T04、T10、T15、T16、T17 的实现者共同遵守。需求以 `specs/native-toolkit/spec.md` 为准，本文只规定代码怎么分、接口长什么样。两者冲突时停下来问，不要自行改接口。

文中「样例」是设计阶段写出的可编译起点，保存在本机 `.backup/design-sample/`，带完整代码的原文是 `.backup/design-full.md`，两者都不入库。接口的完整声明以落地后的源码为准，本文只留结构、规则和取舍。

**验证状态**（2026-12-22，macOS 27.3，Xcode 27.3 / Swift 6.4.4，部署目标 15.0）

| 检查 | 结果 |
|---|---|
| 样例包 `swift build`，Xcode 与命令行工具两套工具链 | 通过 |
| `swift test` | 63 个测试通过，跳过构建重复 8 次均通过，线程检查（TSan）零告警 |
| 变异检验（故意改坏实现） | 12 处改坏后对应测试均失败，含三个必需测试，见第 9 节 |
| 逐个去掉三个组件目标 | 其余组件不改代码，构建与测试均通过 |
| 按 T01、T02、T03、T04、T10、T15、T16、T17 完成时的文件子集分别构建 | 8 种都能编译并通过各自的测试，没有卡依赖后面的卡。T10 的样例没有专属测试，只确认能编译 |
| `xcodebuild` Debug、Release 与应用测试目标 | 通过，应用测试 7 个，其中两个弹出真实的提示窗与保存面板；Release 实际启动过，空闲 CPU 0.0%，再启动一份会自行退出 |
| 退出时（`.terminateLater`）弹提示窗 | 探针验证：窗口可见，合成的鼠标点击能送达并正常退出 |
| 真实截屏、授权弹窗、双屏、锁屏、VoiceOver | **未测**，需真机授权，由 T10、T15 至 T17 补 |
| 用个人证书签名 | **未测**，本机没有可用证书，只核对了构建设置会切换 |

## 1. 全貌

先走一遍具体例子：用户按 ⌃⌘S 截图，然后点「钉住」。

```mermaid
sequenceDiagram
    participant K as Hotkeys (T04)
    participant R as CommandRouter (T02)
    participant P as PluginRuntime (T03)
    participant S as Shot (T15)
    participant X as Selection (T10)
    participant N as Pin (T17)
    K->>R: start(capture.shot.region)
    R->>P: 判断开关，按需创建 Shot 与它的 Owner
    R->>R: 请求权限，授权后从头再核对
    R->>S: perform(call)
    S->>X: begin → 冻结画面，attach(工具栏)
    Note over S,X: 用户框选，点「钉住」
    X-->>S: changes（选定了位置，补上只认位置的按钮）；confirmed() 返回
    S->>X: image() → ImageRef，记在 Shot 名下
    S->>R: handoff.perform(capture.pin.pin, 图像)
    R->>R: 替 Pin 另开一份引用
    R->>N: perform(call)，图像已在 Pin 名下
    N-->>S: .empty，窗口就绪
    S->>S: 释放自己那份，close() 选区，返回
    Note over N: 此后停用 Shot，贴图不受影响
```

规则可以归成五条，后面的声明都是它们的展开：

1. **一次调用 = 一个 `perform`**。它返回 `Content` 或抛 `ActionError`，这就是唯一终态。会话就是「还没返回的 perform」，会话编号就是调用编号。
2. **一次启用 = 一个 `Owner`**。停用即作废。所有服务、后台结果、图像引用都认 Owner，迟到的东西因此写不回来。
3. **占用都在一本账 `Ledger` 上**。图像、选区、后台计算各记一条。停用后账上不为零就是「释放失败」。
4. **组件之间只经 `ActionHandoff`**。看得到动作描述，看不到对方的类型。
5. **可见性、可用性都是算出来的**，不保存「之前的状态」再恢复。

## 2. 目标划分与依赖方向

```mermaid
flowchart TD
    App["App（装配、菜单、设置、插件中心）"] --> Routing[CommandRouting]
    App --> Runtime[PluginRuntime]
    App --> Hotkeys
    App --> Plugins["CaptureShot · CaptureEditor · CapturePin"]
    App --> Selection
    Routing --> Access[CapabilityAccess]
    Runtime --> Access
    Selection --> Still[StillCapture]
    Plugins --> Contracts
    Shot[CaptureShot] --> Selection
    Access --> Contracts
    Hotkeys --> Contracts
    Still --> Contracts
```

- 路由与运行时互不依赖，都只认 Contracts 里的 `ComponentHost`、`CommandCenter`，在 App/Composition 里接上。
- 组件里依赖 `Selection` 的是 `CaptureShot`、`OCRVision`、`OCRQuickCopy`、`TranslatePanel`。组件拿不到 `StillCapture` 的原始帧。组件能导入哪些服务，以 `Package.swift` 里 `component(…, services:)` 写明的为准。
- 组件目标名 = 插件目录名 + 组件目录名，例如 `Plugins/Capture/Shot` 对应 `CaptureShot`。同插件共用代码放 `Plugins/<插件>/Common`。
- `Shared/Look`（U03）：品牌色与状态色、浮条、警告条、键帽、卡片组、设置行、品牌图形。只用 AppKit、SwiftUI，不依赖本仓库任何目标。服务、各组件和 App 可以依赖它，组件要在 `component(…, services:)` 里写明 `"Look"`。依赖检查为此只多放行一项：Services 层可以导入 `Look`。
- 「全部快捷键」的五个目标（需求见 [shortcut-map 规格](../shortcut-map/spec.md)与[快捷键整表](../shortcut-sheet/spec.md)）。除组件外都在 `Services/`，只有目录能导入两个来源：

  | 目标 | 做什么 | 可导入 |
  |---|---|---|
  | `SystemKeys` | 读系统快捷键、服务、全局的 App 快捷键 | `Contracts` |
  | `MenuKeys` | 读当前应用菜单里带快捷键的项 | `Contracts` |
  | `KeyDirectory` | 合并三方的键，判断冲突与盖住，按键反查。规则只此一份，面板与快捷键页共用。它是服务，不能导入 `Hotkeys`，自己的绑定与状态由宿主登记时喂入 | `Contracts`、`SystemKeys`、`MenuKeys` |
  | `CommandHold` | 留意长按 ⌘，只给出开始与结束。有人订阅又有「辅助功能」权限才监听 | `Contracts` |
  | `ShortcutsMap`（`Plugins/Shortcuts/Map`） | 「查快捷键」组件，把目录排成面板 | `Contracts`、`KeyDirectory`、`CommandHold`、`Look` |

- 键盘布局只在 `Contracts/KeyLayout.swift` 一处读（`UCKeyTranslate`），`package` 级别，不算公开契约。放在契约里是因为契约自己的键帽文字也要用，而它不能导入别的目标。
- 越界导入、未声明的服务、任何组件导入 `StillCapture`，都由 `ContractsTests/DependencyTests.swift` 检查，随每次 `swift test` 运行。不靠编译开关：实测 `--explicit-target-dependency-import-check error` 只在干净构建时拦下，紧接着的增量构建就放过，默认不开时不报错。

```text
Popdo.xcodeproj/project.pbxproj          T01 建好后不再改
Config/                                  T01  Base / App / AppTests .xcconfig，Signing.local.xcconfig.example
App/
├─ Shell/                                T01  main、AppDelegate、InstanceLock、MainMenu、HostComponent、菜单；Search/ 搜索面板
│  └─ System/                            T01  Prompt，以及剪贴板、图片文件、权限、系统事件的正式实现
├─ Composition/                          T01 建 Composition、Registration、Plugins；T02–T04 各接自己的线
│  ├─ Selection+Registration.swift       T10
│  └─ Capture/{Shot,Editor,Pin}+Registration.swift   T15 T16 T17
├─ PluginCenter/                         T03
├─ Settings/                             设置窗与各页 U07–U10、U20，见第 11 节
└─ ShortcutSettings/                     T04
AppTests/                                T01 建，各卡往里加自己的文件
Packages/Toolkit/
├─ Package.swift                         T01 建，每卡加自己的一两行
├─ Sources/Core/{Contracts T01, CapabilityAccess T02, CommandRouting T02, PluginRuntime T03, Hotkeys T04}
├─ Sources/Services/{StillCapture, Selection}          T10
├─ Sources/Shared/Look                                 U03
├─ Sources/Plugins/Capture/{Shot T15, Editor T16, Pin T17}
├─ Sources/TestSupport/                  替身，一类一个文件，归属见第 8 节
└─ Tests/{Contracts,CommandRouting,PluginRuntime,Hotkeys,StillCapture,Selection,CaptureShot,CaptureEditor,CapturePin,CaptureFlow}Tests
```

**串行集成的文件**只有这几个：`Package.swift`、`App/Composition/{Composition,Plugins}.swift`。功能卡在报告里写出要加的行，由主会话加入；其他文件各卡互不相交。

**去掉一个组件**：删它的目录、登记文件、`Plugins.swift` 里的名字，以及 `Package.swift` 里提到它的行（目标、产品名、测试目标 `CaptureFlowTests` 和它自己的）。其余代码不动。T07 复查时对每个组件照做一遍并跑测试。

顺序：T01 → T02 → T03 → T04。T10 只依赖 T01，可与 T02、T03 并行。T16、T17 在 T03 后开始，T15 还要等 T10；三者可并行。

## 3. Core/Contracts（T01）

本节是全部公共声明，连同实现原样落地。后续卡**只许新增，不许改已有签名**；确需改动时交主会话决定。

声明以源码为准：`Identifiers.swift`、`ChangeSignal.swift`、`Manifest.swift`、`Catalog.swift`、`Content.swift`、`ScreenTarget.swift`、`Invocation.swift`、`Component.swift`、`Ownership.swift`、`ImageRef.swift`、`HostServices.swift`、`Hosting.swift`、`CommandSearch.swift`。之后增补的见[框架扩展设计](design/framework.md)。

### 使用约定（容易写错的地方）

| 场合 | 正确写法 | 错误写法 |
|---|---|---|
| 后台重活 | `owner.run("用途", following: 版本, work: 后台算, commit: 主线程写回)` | 自己 `Task.detached` 后回主线程写 |
| 收到的图像 | `call.input` 里的引用已经记在自己名下，存下即持有，用完 `release()` | 再 `transferred(to: owner)` 一次 |
| 交接图像 | 直接传入，返回后释放自己那份 | 替接收方开引用，或等接收方「用完」 |
| 停用 | `shutdown()` 里逐个显式 `release()`、关窗、取消并等待自己的 Task | 只清空数组等 ARC |
| 浮窗可见 | `可见 = 用户想显示 且 未因锁屏隐藏 且 幕布未拉上` | 截屏前记下状态，截完恢复 |
| `ImageRef.cgImage()` | 当场绘制或编码 | 存进属性，账本就看不见了 |
| 弹提示窗、文件面板 | `await Prompt.show(…)`，或把闭包接口包成 continuation | `async` 函数里调用 `runModal` |
| 选区打开时弹任何窗口 | 先 `stepAside()`，没做成再恢复，做成了直接 `close()` | 直接弹，结果压在冻结画面下面 |
| 持续动作报告「已开始」 | 用户确认预览、采集已在进行时才首次 `call.report` | 一受理就 `report("准备中")`，发起方会提前收掉选区 |

- **任何 `async` 函数里都不得调用 `runModal`**。实测在 `@MainActor` 任务里开嵌套模态循环 1.5 秒，其他主线程任务前进 0 次：停用、宽限计时、倒计时、保存写回全部停住。`DependencyTests` 会搜源码，App 目录也在内。
- 弹窗、面板和一切等待用户的操作都要响应 Task 取消：收起窗口，按取消返回。否则停用组件会被它拖成「释放失败」。

- 控制面全部 `@MainActor`。只有 `work` 闭包、ScreenCaptureKit 调用和编码在后台。
- 目标用 Swift 6 语言模式默认设置，不开额外的 upcoming feature，不设默认隔离。
- `isolated deinit` 需要更高的系统版本，部署目标 15.0 不能用，所以账本用锁而不是主线程隔离。
- 部分成员是 `package`：`Owner.init`、`Owner.revoke()`、`Invocation` 的写入口。App 在包外，编译上就不能伪造身份或替换输入。

### 界面改版新增（U02）

只增不改，全部带默认值，`contractVersion` 不升。

| 位置 | 新增 | 默认 | 用途 |
|---|---|---|---|
| `ComponentManifest` | `symbol`，末位参数 | 空，空时用功能图标 | 功能页的组件行 |
| `ActionDescriptor.Placement` | `group`（`.markup`、`.other`），第三个参数 | `.other` | 截图工具栏分隔线与「更多」里的图标排 |
| `ActionDescriptor` | `isListed`；`fixedKey` 末位参数同名 | `true` | 固定按键页是否列出 |
| `ScopeID` | `.pin` | — | 贴图的固定按键 |
| `PermissionAccess` | `wasAsked(_:)` | `false` | 权限三态 |
| `UnsavedItem` | `detail`、`thumbnail`、`savedLocation`（主线程上取值的闭包） | 空 | 逐项处理窗 |
| `Component` | `holdings`，类型是新增的 `Holding`（标题、图标、数量、动作 ID） | 空 | 菜单栏的隐藏与穿透贴图 |
| `CommandCenter` | `holdings`：汇总活着的组件，不为此创建实例 | 空 | 菜单栏 |

## 4. 命令路由与能力领取（T02）

CapabilityAccess 与 CommandRouting 的对外声明（方法体省略，完整实现见样例同名文件，可直接采用）：

声明以源码为准：`CapabilityRegistry.swift`、`CommandRouter.swift`。

一次调用在路由里经过的检查，顺序固定：

```mermaid
flowchart LR
    A[同编号?] -->|在途| A1[共享同一终态]
    A -->|已结束| A2[.stale]
    A -->|新| B["availability：入口、类型、开关、能力、实例条件"]
    B --> C[版本与目标]
    C --> D[已有会话则按 onRepeat]
    D --> E[创建实例，输入换名，登记会话]
    E --> F[逐个请求权限]
    F --> G["从头再核对：取消、Owner、B、C"]
    G --> H[perform]
    H --> I["Owner 已作废或版本过期：丢弃结果并释放"]
    I --> J[结果改记到发起方名下]
```

- E 之前全部同步完成，所以「松开」紧跟「按下」到达时一定找得到会话。松手早于 perform 开始则按取消处理。
- `drain` 逐个组件调用：先取消该组件的全部会话再等待。运行时对同批组件同时发起，互相等待的会话不会卡住。
- 请求权限时被取消，路由立即返回，不等弹窗：`perform` 还没开始，不该算「释放失败」。
- 发起方在等待交接结果时被取消，会立即停止等待，但不取消接收方；还没交出去就已被取消的，不会启动接收方。
- 编号用过即作废，包括「停止」和「再按一次回到原界面」这两种不建会话的调用，迟到的重复停止因此碰不到后来的会话。
- 路由强持有运行时，运行时的 `drain` 用 weak 接回路由。会话任务比界面活得久，反过来用 unowned 实测会崩溃。

持续动作（录屏、长截图、GIF）从选区发起时，发起方等到**真正开始**才收场：

```mermaid
sequenceDiagram
    participant S as Shot
    participant R as CommandRouter
    participant L as 录屏（以后的卡）
    S->>S: stepAside()，选区让开
    S->>R: handoff.perform(录屏, .empty, target)
    R->>L: perform，请求权限、显示实时预览
    alt 用户返回、拒绝权限或目标失效
        L-->>S: 抛出原错误
        S->>S: 恢复选区，可重选
    else 用户确认，采集已开始
        L->>R: 首次 report
        R-->>S: 返回 .empty
        S->>S: close()
        Note over L: 之后的结果与失败归宿主，与 Shot 无关
    end
```
- 能力分两种：宿主服务（有对象可领）与组件提供的记号（`provides`，只影响可用性）。
- 外部入口 `.service`、`.intake` 拒绝空输入，也拒绝带读剪贴板、采集、录音、操作其他应用等副作用的动作。

## 5. 插件运行时（T03）

声明以源码为准：`PluginRuntime.swift`、`PreferenceVault.swift`、`DataVault.swift`。

停用分两段，中间的提交点是一次没有 `await` 的同步执行：

```mermaid
stateDiagram-v2
    [*] --> off
    off --> idle: enable
    idle --> live: 首次调用 activate
    live --> 询问: disable
    询问 --> live: 取消，或保存失败（全部保持原状）
    询问 --> stopping: 提交点。改开关、作废 Owner、撤入口
    stopping --> off: 在途结束、shutdown 完成、账本为零
    stopping --> releaseFailed: 在途或 shutdown 超过宽限、shutdown 抛错、账上有余
    releaseFailed --> stopping: release 重试，仍是原实例
```

- 未保存项**一次交给界面**。一项：不保存 / 取消 / 保存…。多项且是关闭功能：逐项处理窗。多项且是退出：先问一次（不保存 / 取消 / 逐项保存…）。`askUnsaved` 的签名不变。返回 nil 或漏答任何一项都按取消处理。
- 「放弃」只记录决定，全部项目都有答案后才进入提交点。「保存」只标记，不关窗，所以后一项失败时前面的窗口都还在。
- 询问期间内容又变了，版本号随之变，会当作新的一项重新询问。
- 过了提交点，同批组件**同时收尾、各自计时**，一个卡住不影响其他组件放干净。在途调用没结束的组件也会先调用 `shutdown()` 关窗、放图，再如实报告释放失败。
- 宽限默认 3 秒，在途调用与 `shutdown()` 各算一次，是建议值，不来自 spec。`shutdown()` 超时后仍在跑，重试会先等它结束，同一实例不会有两次收尾并发。
- `releaseFailed` 期间 `enable` 抛 `.busy`，禁止并存第二份实例。此时再次 `disable` 抛出 `.busy` 或释放失败，不会报成功；**正常返回就表示旧实例已经没了**。
- 退出时每轮都重新取一遍正在运行的组件，询问期间新开的也会问到；提交后不再受理任何业务调用。正在停用某个组件时退出会得到 `.busy`，应用留下。
- 偏好读不出来时先用默认值。第一次保存新值前，`PreferenceVault` 把原始数据另存到 `preferences-backup.<id>`，已有备份则不覆盖，只有用户重置该项才删。宿主的开关与热键走同一条路。
- 新版本新增的组件第一次见到时才套默认开关；已被用户整个关掉的插件不自动打开。
- 恢复启动（按住 Shift）时只有宿主动作可用，但仍可改开关。退出恢复模式即重新启动。

## 6. 快捷键（T04）

声明以源码为准：`HotkeyCenter.swift`、`CarbonHotkeys.swift`。

绑定（用户偏好）与注册（系统状态）分开存。改绑先注册新键，成功后才放开旧键；命令中心每次变化时同步对齐一次，被拒绝的键只试一次，等用户处理。

- 创建后不注册任何键，**全部能力登记完之后**由 `Composition` 最后一行调用 `start()`。提前对齐时动作都算「缺少能力」，已保存的热键会一个也注册不上。
- `bind`、`clear`、`apply` 是同一段代码，`preview` 与它共用判断。冲突按「整批改完之后」算，例如甲用 ⌃⌘A、乙用 ⌃⌘B，互换是可行的；若系统拒绝了乙的新键，乙退回 ⌃⌘B，占了 ⌃⌘B 的甲也一并退回并列出原因。

### 选型与核实结果

选用 Carbon `RegisterEventHotKey`：不需要任何授权，只收到自己注册的组合，能区分按下与松开。不用 `CGEventTap` 或 `NSEvent.addGlobalMonitorForEvents`，它们要辅助功能或输入监控授权，而且会看到全部按键。

一处例外只用于长按 ⌘ 显示快捷键整表：服务 `CommandHold` 用 `addGlobalMonitorForEvents`，掩码只有 `.flagsChanged`，只收修饰键变化，要「辅助功能」授权，开关默认关（[快捷键整表](../shortcut-sheet/spec.md)第 8 节）。全局键仍是 Carbon。

版本取自 `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk` 的头文件：

| 符号 | 最低系统 | 用途与注意 |
|---|---|---|
| `RegisterEventHotKey` / `UnregisterEventHotKey` | 10.0 | 头文件注明非线程安全，只在主线程调用 |
| `kEventHotKeyExclusive` | 10.5 | 必须带上，见下 |
| `kEventHotKeyPressed` / `kEventHotKeyReleased` | 10.0 | 按下、松开 |
| `CopySymbolicHotKeys` | 10.3 | 读系统已启用的热键，生成 `reserved` |
| `UCKeyTranslate` | 10.0 | 键码换算成当前布局的显示文字，只在 `Contracts/KeyLayout.swift` 调用 |

用两个进程抢同一组合实测的结果：

| 甲先注册 | 乙后注册 | 乙得到 |
|---|---|---|
| 普通 | 普通 | 0（成功） |
| 普通 | 独占 | 0 |
| 独占 | 普通 | 0 |
| 独占 | 独占 | -9878 `eventHotKeyExistsErr` |
| 同一进程重复注册 | 任意 | -9878 |
| 系统占用的 ⌘Space | 独占 | **0**，系统并不拒绝 |

因此冲突要查三处：本应用的绑定、`reserved`、系统返回值。对方没有用独占方式时**查不出来**，界面文案只能说「组合键不可用」，不能承诺「没有冲突」。

- 录入组合时设 `isRecording = true`，全部全局键先撤下，否则按键会先触发业务。录到按键后直接 `bind`：没过检查（被占用、保留键）时录入继续；通过检查则自动结束录入、恢复旧键，再走正常改绑，所以被系统拒绝时旧键仍有效。
- 锁屏、休眠时调用 `releaseHeld()`，按住的会话按取消处理，不提交内容。
- 面板内的按键（方向键、回车、⌘K、Esc）不走 `HotkeyCenter`，由各面板的 `keyDown` 处理；例外是区域截图框选完成前的 Esc，由 `HotkeyCenter.reserveSelectionEscape` 临时接收（CAP-02）；输入法组词期间（`NSTextInputClient.hasMarkedText()`）一律先交给输入法。
- 「重新核对」（`HotkeyCenter.recheck()`）只重试失败过的绑定，已注册成功的不注销：打开一个只读的面板，不能让能用的键变得不能用。
- 地球仪键（🌐）用 `KeyDirectory` 的 `Keystroke` 表示，契约的 `KeyCombo` 不加位：全局键注册不了带它的组合，加进契约就可能漏进绑定。
- 系统快捷键里带地球仪键的项照常列出，不与不带的比较：🌐⌃↓ 与 ⌃↓ 是两个键。

## 7. 静态采集与选区（T10）

### StillCapture（T10）

声明以源码为准：`StillCapture.swift`、`ScreenTargets.swift`。

### Selection（T10）

声明以源码为准：`Selection.swift`。

### 采集选型

| 符号 | 最低系统 | 用途 |
|---|---|---|
| `SCScreenshotManager.captureImage(contentFilter:configuration:)` | 14.0 | 单帧采集，无常驻流 |
| `SCContentFilter(display:excludingApplications:exceptingWindows:)` | 12.3 | 排除本应用全部窗口 |
| `SCContentFilter(desktopIndependentWindow:)` | 12.3 | 只取一扇窗口 |
| `SCContentFilter.pointPixelScale` / `.contentRect` | 14.0 | 输出像素尺寸 |
| `CGPreflightScreenCaptureAccess` / `CGRequestScreenCaptureAccess` | 10.15 | 查权限不弹窗；请求只在首次弹窗，被拒后须去系统设置 |
| `CGDisplayCreateUUIDFromDisplayID` | 10.4 | 辨认显示器是否还是原来那块 |
| `CGWindowListCopyWindowInfo` | 10.5 | 复核窗口身份 |

不能用的：`CGWindowListCreateImage` 在 15.0 已废止；`captureImage(in:)` 要 15.2；`captureScreenshot…` 要 26.0；`NSScreen.CGDirectDisplayID` 要 26.0，改用 `deviceDescription["NSScreenNumber"]`。

候选窗口的前后次序取自 `CGWindowListCopyWindowInfo(.optionOnScreenOnly)`，CGWindow.h 写明由前到后；`SCShareableContent.windows` 的头文件没有承诺次序，不能直接用。单窗口采集设 `ignoreShadowsSingleWindow`（14.0），否则输出尺寸按窗口算、画面却含阴影。

`SystemStillCapture.swift` 与 `ScreenTargets.swift` 的样例实现能编译，**没有在真机授权下跑过**，T10 要先验证它，至少包括：两扇重叠窗口命中上面那扇；窗口截图尺寸等于窗口点尺寸乘缩放，四边像素对齐、不带阴影。

### 选区的行为要点

1. `begin` 的顺序：查 `.busy` → 查权限 → 倒计时 → 复核屏幕 → 同时冻结所有在线屏 → 每屏一个不激活面板显示画面。用户在某屏开始框选后，丢弃其他屏的帧。
2. 倒计时用可取消的 `Task.sleep`。期间屏幕断开抛 `.stale`，用户取消抛 `.cancelled`，两种情况都没有采集过。
3. 冻结画面在账本上记一条 `Hold`，`close()` 释放。任何抛错路径都先关窗、释放、收起幕布再抛。
4. 正常情况靠采集过滤器排除本应用窗口，不动贴图。只有过滤不掉时才 `curtain.draw()`，隐藏后要等多久由真机测定。
5. 选区坐标统一为该屏**像素**、左上原点、整数。视图坐标只在绘制和命中时换算，裁剪直接用像素，两种缩放才能对齐到同一边缘。
6. 几何计算（拖边、方向键微调、停在屏幕边缘、工具栏避让）写成不依赖 AppKit 窗口的纯函数，单独测试。
7. 目标窗口关闭**不结束**截图：撤高亮、`target` 置 nil、发 `changes`、在选区层提示「窗口已关闭　点按窗口重选」，`confirmed()` 继续等。只有断屏、锁屏、休眠抛 `.stale`，而且之后一直抛。点定后才发现窗口没了，由 `image()` 抛 `.stale` 并回到选择。
   区域模式的圈选不走这条：选中的是冻结画面上的一块，窗口随后关闭不影响。控件位置由 `ScreenElements` 直接向窗口所属应用查询（问整个系统只会问到选区层自己），单次限时、同时只问一个，答案晚到或对方不答就只认窗口。
8. `stepAside()` 藏起选区层并交出键盘焦点，但冻结画面、选区与账本记录都不动。实测 `NSSavePanel` 的默认层级是 0，主菜单是 24；选区层要盖住菜单栏，所以不让开就一定压住面板。让开期间断屏、锁屏照常处理。
9. 静态选区不占用实时采集：让开后的预览与录制由接收方独立申请，不能因为选区还在就报 `.busy`。
10. 全应用一个选区中心，按 Owner 各发一份门面，在 `Selection+Registration.swift` 里登记：

```swift
extension Registration {
    static let selection = Registration(services: { app in
        let center = SelectionCenter(capture: SystemStillCapture(), curtain: app.curtain, events: app.systemEvents, liveSession: { [weak app] in app?.liveOccupancy() })
        app.capabilities.register(.selection) { center.service(for: $0) }
        app.capabilities.register(.selectionAccessory) { center.accessories(for: $0) }
    })
}
```

不要给 `.selection` 登记 `status`。可用性判断在 `onRepeat` 之前，一旦返回 `.busy`，再按一次截图键就会报占用，而不是回到已有选区。占用只由 `begin` 抛 `.busy(占用者, nil)`。

## 8. 每张卡的交接

每张卡只用到前面已有的东西。「测试起点」列出该卡结束时 `ToolkitTestSupport` 比之前多出的文件，它的依赖与 `Package.swift` 的目标随之同步增加；T10 与 T02、T03 并行，因此不碰 `Bench`。

| 卡 | 拿到 | 交出 | 登记文件 |
|---|---|---|---|
| T01 | spec、本文第 3、10 节 | 工程、Config、Contracts、宿主动作、系统服务实现、替身底子 | 建 `Composition.swift`、`Registration.swift`、`Plugins.swift` |
| T02 | Contracts | `CapabilityRegistry`、`CommandRouter`、菜单与搜索适配器 | 改 `Composition.swift`，删 T01 的临时命令中心 |
| T03 | `CapabilityRegistry`、`ComponentHost` | `PluginRuntime`、`SwitchBook`、`PreferenceVault`、`DataVault`、插件中心 | 改 `Composition.swift`，接 `persist`、`drain`、`askUnsaved` |
| T04 | `CommandCenter`、`PreferenceVault` | `HotkeyCenter`、`CarbonHotkeys`、快捷键设置页 | 改 `Composition.swift` |
| T10 | Contracts（`Owner`、`ImageRef`、`Curtain`） | `StillCapture`、`ScreenTargets`、`.selection` 能力 | `Selection+Registration.swift` |
| T15 | `.selection`、`.clipboard`、`.imageFiles`、`.handoff` | `ShotComponent` | `Capture/Shot+Registration.swift` |
| T16 | `.clipboard`、`.imageFiles`、`.handoff` | `EditorComponent` | `Capture/Editor+Registration.swift` |
| T17 | `.curtain`、`.clipboard`、`.imageFiles`、`.handoff`、`.systemEvents` | `PinComponent` | `Capture/Pin+Registration.swift` |

| 卡 | `Package.swift` 新增目标 | 测试起点（TestSupport 新增文件） |
|---|---|---|
| T01 | `Contracts`、`ToolkitTestSupport`、`ContractsTests` | `TestImage`、`FakeHostServices`、`FakeSystemEvents`、`FakeHostComponent`、`Waiting` |
| T02 | `CapabilityAccess`、`CommandRouting`、`CommandRoutingTests` | `Script`、`RouterBench`（含 `FakeHost`）、`ContentEquality` |
| T03 | `PluginRuntime`、`PluginRuntimeTests` | `Bench`（真实路由加运行时，不含选区与热键） |
| T04 | `Hotkeys`、`HotkeysTests` | `FakeRegistrar`、`Bench+Hotkeys` |
| T10 | `StillCapture`、`Selection` 及各自测试 | `FakeStillCapture`、`FakeSelection` |
| T15 | `CaptureShot`、`CaptureShotTests` | `Bench+Selection` |
| T16、T17 | 各自组件与测试 | 无。三张卡都完成后由主会话加 `CaptureFlowTests` |

### T01 菜单栏宿主与公共契约

- 复制样例的 Contracts、`Config/`、工程文件、`App/Shell`、`App/Composition`。`Package.swift` 先只写已有目录的目标，SwiftPM 不接受指向空目录的目标。
- 宿主动作：`host.search`（建议键 ⌃⌘J，不出现在搜索结果里）、`host.settings`、`host.plugins`、`host.quit`。它们是普通组件的普通动作，只是永远可用。插件中心在 T03 之前显示空列表。
- T02 之前需要能单独跑：写一个约 25 行的 `HostOnlyCenter: CommandCenter`，只执行宿主动作，T02 完成时删掉。
- **只运行一份**（HST-01）：装配之前先拿 `InstanceLock`，拿不到就激活已有的那份并退出。用文件锁不用进程表，两份同时启动时也恰好留下一份，崩溃后系统自动放开。样例已写好，实测第二份会退出。再次打开应用走 `applicationShouldHandleReopen`，打开设置窗口。
- **主菜单**：样例 `MainMenu.make()`，用户看不见，但标准编辑快捷键靠它的菜单项分发。没有它，搜索框和画布文字都收不到 ⌘C、⌘V、⌘A、⌘Z。
- 提示窗与文件面板只用样例 `Prompt`。`ImageFiles` 的实现用 `Prompt.show(panel)`，写一条「面板开着时取消任务，面板收起并抛 `.cancelled`」的测试。
- `SystemEvents` 的正式实现用 `Subscription(onEnd:)` 计数，照 `FakeSystemEvents` 的写法：首个订阅者到来才注册系统通知，最后一个离开就撤掉。
- 系统服务的要点：剪贴板先备好全部表示，再 `clearContents` 加一次写入，图像只写 `ImageRef.pngData()`；保存先写同目录临时文件再替换；权限请求前先用 `reason` 解释。
- 锁屏没有公开通知。在 CoreGraphics、AppKit、Foundation、Security 等头文件里都没找到，只能监听未公开的分布式通知 `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked`，并以公开的 `NSWorkspace.screensDidSleepNotification`、`sessionDidResignActiveNotification` 兜底。代码里要注明这是未公开依赖。
- **退出必须离开当前任务再调 `terminate`**。实测在 `perform` 里直接调用会永久卡死，见样例 `AppDelegate.quit()`。

### T02 统一命令入口与会话控制

- 样例的 `CommandRouter` 与 `CapabilityRegistry` 是完整实现，测试在 `CommandRoutingTests`，以它为起点补齐验收项。测试用 `RouterBench`，其中 `FakeHost` 代替 T03 的运行时。
- 接 `Composition.swift` 时 `isTargetCurrent` 先写 `{ _ in false }`：T10 之前没有使用位置的动作。T10 交付后由主会话改成 `ScreenTargets.isCurrent`。
- 菜单首层：活动行（`sessions` 中 `controls` 非空的任务，加组件的 `holdings`）｜常用项｜全部工具、设置…、退出；其余命令在「全部工具」子菜单。打开菜单时重新读取，不缓存。
- 搜索用 `CommandSearch.rank`，查询结果带编号，只接受最新一次；用户移动过选择后，迟到结果不能换掉回车目标。
- `onFailure` 接到统一提示。`.needsPermission` 给「打开系统设置」，`.cancelled` 不提示。

### T03 插件中心、组件开关与生命周期

- 样例的 `PluginRuntime`、`PreferenceVault`、`DataVault` 可直接采用，主要工作是界面与验收测试。
- 单组件插件只显示一个开关。总开关关闭时组件开关仍可点，单独打开某个组件，视为只要它。
- `enable(plugin:)` 返回 false 时弹出勾选，再调用 `enable(_:)`。
- 「占用」从 `ledger.entries(of:)` 读，只在详情打开时读，不设定时器。
- 清数据：先列 `storedData`（没写的列 `data` 各类的标题）与 `usage(of:)` 的大小，确认后停用组件，**`disable` 正常返回**才 `erase`，抛错就停下。与重置偏好是两个按钮。
- `askUnsaved`：一项用 `Prompt` 弹窗（不保存 / 取消 / 保存…）；多项且是关闭功能用逐项处理窗；多项且是退出先问一次（不保存 / 取消 / 逐项保存…）。签名不变。逐项处理窗的「全部保存…」依次为每项弹保存面板。
- 退出时的询问在 `.terminateLater` 的模态循环里弹出。探针已确认提示窗在其中能响应点击，仍要用真实插件走一遍注销。
- `vault.damaged` 或 `hasBackup` 为真的项，在功能页的组件行和「功能」总页标出「设置读不出来」加「重置…」。

### T04 全局快捷键与冲突回退

- 样例的 `HotkeyCenter`、`CarbonHotkeys` 可直接采用。`CarbonHotkeys` 只编译过，没有用真实按键测过。
- 首次引导（T08）不在本里程碑，绑定默认为空。首次打开窗口给建议键的开关，否则用户没有可用的截图热键；设置页不再有「一键采用」。
- 设置页分两组：可改的全局键；只读的固定键，由 `scope != .global` 的描述生成。
- 批量恢复先用 `preview` 列出整批结果，确认后 `apply`。两者结论一致，只有系统拒绝要到 `apply` 才知道。
- 在 `Composition.init` 里 `hotkeys.start()` 必须是最后一行，在所有 `services` 登记之后。

### T10 单屏选区与静态采集服务

见第 7 节。测试位图用 `TestImage`，它有已知颜色的边界与角块，可以检查偏移一个像素和上下颠倒。

### T15 截图命令与选区工具栏

- 样例 `ShotComponent` 的 `perform` 骨架可以保留：`begin → attach → 循环 { confirmed → deliver }`，失败留在循环里重试，包括窗口刚好关闭时 `image()` 抛的 `.stale`。
- 弹保存面板、确认框或转实时采集之前都先 `stepAside()`，取消或失败后恢复，成功直接 `close()`。样例的 `aside` 已是这个写法。
- 工具栏不认识任何具体动作，按 `placement` 排。顺序：画笔 10、荧光笔 20、马赛克 30、遮挡 40、识字 50、翻译 60、钉住 70；`primary` 在前、`more` 在后，全部摆出来，放不下才从末尾收进「更多」。取消、复制固定在末尾。
- 实现 `control(.reveal, …)`：截图中再次触发时把选区带回最前。样例没有实现。
- `handoff.changes` 与 `session.changes` 触发时都重建按钮：前者是组件开关，后者是选定位置。只订阅前者，录屏、长截图按钮永远不出现。放不下时先收起次要按钮，「复制」始终可见。
- 交接时总是带上 `target`，接收方可以在原位置打开。
- 转实时采集：传 `.empty` 加 `target`，不传图像。实时预览、「当前遮挡和标注不会应用到实时画面」的提示和确认按钮都由接收方显示（CAP-05 要求它们在同一处），Shot 不另弹一次。本卡用测试动作验证：让开 → 预览里返回则选区回来 → 开始后才收场，起点是 `CaptureShotTests`。
- 样例的 `deliver` 失败后没有提示用户，正式实现要在工具栏旁显示原因。

### T16 图像标注与扁平导出

- 文档是纯值类型：对象数组加裁剪矩形，坐标一律为图像像素。撤销、重做就是值的两个栈，不写逐操作的逆运算。
- 预览与导出共用同一个绘制函数。顺序固定：底图 → 马赛克 → 荧光、画笔、形状、文字、编号 → 遮挡 → 裁剪。遮挡矩形用 `integral` 向外取整。
- 荧光笔一笔合成一条路径，一次描边再半透明叠加，回扫才不会加深。
- 每次修改都调用 `ContentSource.advance()`，关闭画布调用 `close()`，旧的识别与译文自动失效。
- 选区首层的画笔、荧光笔、马赛克、遮挡各是一个动作，入口 `.selectionToolbar`，执行时在 `call.target` 处打开画布并选中该工具。
- 马赛克只作用于底图，不处理后加的文字和笔迹；要盖住它们用遮挡。
- 对外只交合成图，绝不把底图引用交出去。`CaptureEditorTests` 里有检查。
- 撤销、重做、复制实现为响应链方法 `undo:`、`redo:`、`copy:`，由主菜单分发，不装按键监听。

### T17 桌面图钉

- 面板用 `NSPanel`，`.nonactivatingPanel`、`.floating` 层级。
- 可见性按第 3 节的公式算：监听 `Curtain.changes` 与锁屏事件后重算，不写「恢复」。锁屏置 `hiddenByLock`，解锁不自动清除，由「显示隐藏的贴图」清除。
- 有贴图才订阅 `SystemEvents`，最后一张关闭即取消；测试断言停用后 `observerCount` 为 0。
- 保存只标记 `saved`，**不关窗**，关窗只在用户关闭或 `shutdown()`。样例已有「第二张保存失败，两张都还在」的测试。
- 断屏时把窗口收回仍在线的屏幕。复制给出原分辨率合成图，不带透明度。
- 贴图工具条的铅笔取 `handoff.actions(at: .pinInline, …)` 的第一项（没有时照旧取 `.pinMenu` 的第一项），菜单里的「在窗口中编辑」取自 `.pinMenu`；编辑器停用时都自然消失。
- 从剪贴板钉住是单独一个动作（`requires: [.clipboard]`，`effects: [.readsClipboard]`），样例里没有，需要补上。

## 9. 测试约定

- 一律 Swift Testing，测试名用中文写出被保证的行为。改动共享脚本（`static var script`）的套件加 `.serialized`。
- 系统调用都在协议后面：`HotkeyRegistrar`、`StillCapture`、`SelectionService`、`Clipboard`、`ImageFiles`、`PermissionAccess`、`SystemEvents`。逻辑测试用替身，真实现只做薄封装，并单独做真机检查。
- `RouterBench` 只有路由和假运行时；`Bench` 是真实路由加运行时，再按需 `addSelection()`、`startHotkeys(…)`，是组件测试的起点。
- 组件测试只导入自己这个组件，对方用测试动作扮演（`Peer`、`Receiver`）。三个真实组件放在一起只有 `CaptureFlowTests` 一条。这样去掉任一组件，其余测试照跑（MOD-06）。
- 替身要能表现真实的坏情况：卡住（`Gate` 不响应取消）、面板开着、窗口关闭、断屏，不只有立即成功。
- 不写固定时长等待，用 `eventually { 条件 }` 或闸门。
- 替身不进 App：`ToolkitTestSupport` 不在库产品里。

替身文件归属见第 8 节的表。

三个必需测试：

| 要求 | 位置 | 故意改坏后 |
|---|---|---|
| 迟到结果丢弃 | `ContractsTests` 的「停用后到达的后台结果不提交」、`RoutingTests` 的「停用后返回的迟到结果被丢弃_重开的实例不受影响」 | 去掉代次检查，两处均失败 |
| 同名冲突与登记顺序无关 | `ContractsTests` 的同名测试，乱序 50 次比对 | 去掉排序即失败 |
| 图像最后持有者释放才清理 | `ContractsTests` 的「最后持有者释放才清理_且只清理一次」，另有清理失败留账重试 | 不等最后持有者即失败 |

另外 8 处也逐一改坏过，对应测试均失败：热键过早启动、持续动作受理即返回、偏好不备份、退出时固定组件集合、退出提交后仍受理、停止编号不作废、贴图保存即关窗、保存时选区不让开。

运行：

```bash
swift test --package-path Packages/Toolkit
xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' test
```

## 10. 工程、签名与装配（T01）

工程用文件系统同步文件夹（`PBXFileSystemSynchronizedRootGroup`，`objectVersion = 77`），增删文件不改工程。App 只链接包里唯一的库产品 `Toolkit`，新增组件也不改工程。构建设置全部放 xcconfig。

| 取舍 | 决定 | 理由 |
|---|---|---|
| 沙盒 | 不开 | 后续要操作其他应用的窗口与读取任意目录 |
| hardened runtime | 两种配置都写 YES | Release 按加固运行，实测 ad hoc 签名能启动。ad hoc 的 Debug 构建里 Xcode 会自动关掉；强行打开时库校验拦下调试动态库，应用起不来 |
| `get-task-allow` | Release 不注入 | 否则任何调试器都能附加，加固失去意义 |
| 符号表 | Release 从可执行文件里去掉，另存在 `Popdo.app.dSYM`；Debug 保留 | 带着它应用有 36.94 MiB，超过 35 MiB，去掉后 17.62 MiB。崩溃记录要用同一次构建的 dSYM 才能还原出函数名，发出去的每一版都要留着 |
| 默认签名 | ad hoc（`-`） | 本机目前没有代码签名证书 |

```mermaid
flowchart LR
    B[Base.xcconfig 默认 ad hoc] --> Q{有 Signing.local.xcconfig?}
    Q -->|没有| A[ad hoc]
    Q -->|有，不入库| C[Apple Development 加 Team ID]
```

切换只需复制 `Config/Signing.local.xcconfig.example` 并填 Team ID，删除即切回。`.gitignore` 要加 `Config/Signing.local.xcconfig`。

预计 ad hoc 签名每次重建后身份都会变，屏幕录制授权可能要重新给；这一点**没有实测**。T10 开始真机测试前，建议用户先在 Xcode 里建一个个人开发证书。

声明以源码为准：`Popdo.xcodeproj/project.pbxproj`、`Config/Base.xcconfig`、`Config/App.xcconfig`、`Config/AppTests.xcconfig`、`Config/Signing.local.xcconfig.example`、`Packages/Toolkit/Package.swift`、`App/Composition/Registration.swift`、`App/Composition/Plugins.swift`、`App/Composition/Capture/Shot+Registration.swift`、`App/Composition/Composition.swift`、`App/Shell/HostComponent.swift`、`App/Shell/AppDelegate.swift`、`App/Shell/InstanceLock.swift`、`App/Shell/MainMenu.swift`、`App/Shell/System/Prompt.swift`、`App/Shell/System/SystemPermissions.swift`。

## 11. 设置窗与首次打开（界面改版）

代替 T01 的设置窗口框架和 T03 的插件中心页。规则见[界面规格](../interface/spec.md)第 7 节。

| 部分 | 代码 | 约定 |
|---|---|---|
| 窗口与侧栏（U07） | `App/Settings/PopdoSettingsWindow`、`SidebarEntry`、`SidebarModel`、`SidebarView` | 820 × 560，最小 640 × 420，自动保存名 `popdoSettings`。调用方用一个闭包供页，每页一个 `SidebarEntry`（分上段、功能段，带灰显、运行中、需要处理、可查找的组件与动作）；框架管侧栏、查找、筛选。页面用 `searchMark(_:)` 标出可被查找定位的块。`isListed` 为假的页只在指定打开时出现 |
| 功能页与「功能」总页（U08） | `App/Settings/Features/` | `PluginCenterModel.entries(shortcuts:restart:)` 给出总页（`features`）和各功能页（编号即功能 ID） |
| 逐项处理窗（U09） | `App/Settings/Unsaved/` | 入口 `UnsavedSheet.ask(…)`，场合（关闭功能或退出）由发起方事先记下，经 `runtime.askUnsaved` 接入 |
| 权限与数据页（U10） | `App/Settings/PermissionsData/` | 页面编号 `permissions`；打开页面只查权限状态，不触发授权 |
| 页头 | `App/Settings/PageHeader` | 各页共用，页头放在滚动区外面 |
| 首次打开（U20） | `App/Settings/FirstRun/` | 独立窗口只记草稿，点「开始」把要绑的键交给调用方；关窗与开始都由调用方写「已欢迎」 |

快捷键页、功能页和首次打开窗口共用键帽控件（`App/ShortcutSettings/KeyCapture.swift`），它只把录到的组合交给调用方。

接入（U12）：`PluginCenterModel` 与 `ShortcutModel` 由设置窗打开时启动、关闭时停止，各页不自行停止；离开快捷键页只取消正在进行的录入。重置损坏的 `host.switches` 或 `host.hotkeys` 不发 `runtime.changes`，要另外通知菜单栏图标重算。旧的 `SettingsWindow`、`WelcomePage`、`PluginCenterPage`、`ComponentDetailView` 删除。
