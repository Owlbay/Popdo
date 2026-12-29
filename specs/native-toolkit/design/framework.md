# 框架扩展设计：插件共用的扩展点、裁决与并行约定

供框架卡 F01 至 F14 的实现者，以及八个插件团队共同遵守。需求以 [spec.md](../spec.md) 为准，写法沿用[总设计](../design.md)。本文把八份插件设计（同目录的 search、clipboard、ocr、translate、speech、record、windows、host）向框架提的需求合并成一组最小的扩展点，裁决它们之间的矛盾，并定下并行开发时谁改哪个文件。另一份还是草稿的「全部快捷键」设计（`specs/shortcut-map/spec.md`，在 `shortcut-map` 工作树里）提的 F1 至 F10 也一并对齐，但它的目标不在本轮预建之列。

约束只有一条：**契约只增不改**。新字段都排在构造器末位并带默认值，新协议要求都带默认实现，`contractVersion` 不升；截图三个组件不改一行也照常构建、照常工作。契约目标的全部增补已经在包的副本里编译通过，**原文在附录 A，F01 照抄**；正文里的代码块是摘要，与附录不一致时以附录为准。别的目标的新增签名在附录 B，只编过签名（函数体是占位）。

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
| 契约增补能不能编译、会不会碰到现有代码 | 把 `Packages/Toolkit`、`App`、`AppTests` 复制到草稿目录，加上 T05 的 `Workload.swift`，按附录 A、B 改；`swift build --build-tests`（只编译不运行）、对 App 与 AppTests 的源码 `swiftc -typecheck -swift-version 6`，再写一个外部模块按公开接口把每个新类型用一遍 | 四项都通过。现有源码只有三处要跟着动：`SelectionSession.version` 是协议的新要求，`ActiveSelection` 与 `FakeSelection` 各补一个属性（F12）；`App/Shell/KeyComboText.swift` 搬进契约后删除（F01）；`Catalog.Conflict.Reason` 不能加值（`FeaturesPage.swift` 有一处穷举 `switch`），所以保留入口的冲突复用 `.reservedID`。`BindingState` 加 `.paused` 不打断任何现有代码。**测试一条没跑** |
| `INFOPLIST_FILE` 与 `GENERATE_INFOPLIST_FILE = YES` 同时设置时合并 | F03 构建一次，看产物的属性表 | 能合并，嵌套字典与自动生成的键都在 |
| 辅助功能授权变化有没有通知 | 分布式通知 `com.apple.accessibility.api` 已接上监听（F08），真机收不收得到没测 | **待实测**；收不到时只在请求结束与本应用回到前台时重查 |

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
      A3[failureTitle · entryTitles · scopeTitles · prefersHold · isToggle · staysInSelection · sources]
    end
    subgraph 能力表里领用
      B1[.prompts .notices .files]
      B2[.reveal .shortcuts .permissions]
      B3[.dataFolder .selectionAccessory]
    end
    subgraph 登记文件里登记
      C1[settings · beforeEnable · maintenance · launch · services]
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

写法上的三条总则，下面各节不再重复：

1. 公开结构体都有显式的 `public init`，可省的参数带默认值（跨模块用不到编译器合成的那个）。
2. 往已有的构造器加参数一律接在末位，次序固定：`ComponentManifest` 是 `surfaces, isShared, resume, data, scopeTitles, optionalPermissions, sources`；`ActionDescriptor` 是 `failureTitle, entryTitles, prefersHold, staysInSelection, isToggle`；`Placement` 是 `section`；`Holding` 是 `detail, more, menu`；`SessionStatus` 是 `clock`；`Invocation` 是 `trigger`。以后再加也只接在这些之后。
3. 按 Owner 发放的能力，都用 `Owner.onRevoke(_:)`（E4）在组件停用时收走这位 Owner 名下的东西（提示、询问窗、全局键占用、附属卡、文件面板、权限请求），不指望组件自己清理。每张实现卡都有一条「组件故意不清理就停用」的测试。

| # | 扩展点 | 目标与文件 | 实现 | 使用 | 与现有契约 |
|---|---|---|---|---|---|
| E1 | 入口面：`EntryID.resultPanel`、`.pipeline`、`.settings`、`.resume`；`ComponentManifest.surfaces`；保留入口 `EntryID.reserved` | `Contracts/Identifiers.swift`、`Manifest.swift`、`Catalog.swift`；`CommandRouting/CommandRouter.swift` | F01、F04 | 剪贴板、识字、翻译、听写、录制、长截图、窗口 | 新常量、新字段（默认空）。原六个宿主入口、三个交接入口不变 |
| E2 | 插件公共部分：`ComponentManifest.isShared`；公共部分的控制动作作用于同插件的会话 | `Manifest.swift`；`PluginRuntime.swift`、`CommandRouter.swift`；功能页 | F01、F04、F06 | 翻译（面板）、录制（暂停或继续、停止） | 新字段（默认假）。没有公共部分的插件行为不变 |
| E3 | 后台恢复：`ComponentManifest.resume`、`Component.wantsResume(_:)`；关着时的维护 | `Manifest.swift`、`Component.swift`；`App/Shell/ResumeDriver.swift`；`Registration.maintenance` | F01、F04、F05 | 剪贴板、目录索引、窗口吸附、录屏恢复 | 新字段（默认 nil）、协议新增带默认实现的静态方法 |
| E4 | 进行中的工作：`Component.activities`、`CommandCenter.activities`；`Holding.detail`、`more`、`menu`；`SessionStatus.clock`；`Ledger.changes`；`Owner.onRevoke(_:)` | `Contracts/Activity.swift`、`Component.swift`、`Invocation.swift`、`Ownership.swift`、`Hosting.swift` | F01、F04 | T06、菜单、功能页；剪贴板、目录索引、识字、窗口、录制、听写提供 | 协议新增带默认实现的属性；结构新增末位默认参数 |
| E5 | 数据目录与分类：`DataClass`、`DataDeclaration`、`ComponentManifest.data`、能力 `.dataFolder` | `Contracts/HostPlaces.swift`、`Manifest.swift`；`PluginRuntime/DataVault.swift`；`App/Shell/System/SystemDataFolder.swift` | F01、F05 | 剪贴板、目录索引、录屏、长截图；T06 | `storedData` 保留；`DataVault` 现有三个方法不变，另加按类的 |
| E6 | 宿主能力六把钥匙：`.prompts`、`.notices`、`.files`、`.reveal`、`.shortcuts`、`.permissions`；F15 另加 `.unsaved` | 协议在 `Contracts/HostDialogs.swift`、`HostPlaces.swift`、`HostKeys.swift`；实现在 `App/Shell/System/` | F01；F06、F07、F08、F09 | 见下文各小节 | 全是新协议、新钥匙。`PermissionAccess` 仍不发给组件 |
| E7 | 设置区、开启前确认：`SettingsContext`；`Registration.settings`、`beforeEnable` | `Contracts/Settings.swift`；`App/Composition/Registration.swift`、`App/Settings/Features/` | F01、F03、F06 | 八个插件全部 | 新类型。功能页现有的开关、键帽、警告条不变 |
| E8 | 清单增补：`failureTitle`、`entryTitles`、`scopeTitles`、`optionalPermissions`、`prefersHold`、`isToggle`、`Placement.section`；`Invocation.trigger`；`FailureCode.told`；`Catalog.currentID(for:)`；`ContentVersion.isClosed`、`sharesSource(with:)`；`KeyCombo` 的显示文字 | `Manifest.swift`、`Invocation.swift`、`Catalog.swift`、`Content.swift`、`Contracts/KeyCombo+Text.swift` | F01；读它们的是 F06、F09、F10 | 全部插件 | 新字段都带默认值；`FailureCode` 加一个值 |
| E9 | 快捷键与目标窗口：按下时填 `Invocation.target`、按组件暂停、重新核对、`prefersHold` 生效 | `Hotkeys/HotkeyCenter.swift`、`App/ShortcutSettings/`、`StillCapture/FrontWindow.swift` | F09 | 窗口、听写、「全部快捷键」 | `HotkeyCenter` 新增方法与属性，已有的不变 |
| E10 | 搜索来源：`ComponentManifest.sources`、`SearchProviding`、`SearchRequest`、`SearchBatch`、`SearchResult`；`CommandCenter.search…` | `Contracts/SearchSource.swift`、`Hosting.swift`；`CommandRouter.swift`；`App/Shell/Search/` | F01、F04、F11 | 应用、文件；宿主的命令、功能、交入三个来源 | 新字段、新协议。契约里的条目类型叫 `SearchResult`，不与 App 现有的 `SearchItem` 重名（同名时 `AppTests` 里两个模块都导入的文件会有歧义）；F11 把面板换成契约类型后删掉 App 那两个类型 |
| E11 | 选区附属卡：能力 `.selectionAccessory`、`ActionDescriptor.staysInSelection`、`SelectionSession.version` | `Services/Selection/SelectionAccessory.swift`、`Selection.swift`、`Manifest.swift`；`Plugins/Capture/Shot/` | F01、F12 | 补卡「选区内识字与翻译结果」 | 新能力、新字段（默认假）。`SelectionSession` 多一个只读属性 `version`（两个实现各补一行），`attach` 不变 |
| E12 | 外观基础件：`FloatingPanel`、`StatusStrip`、`ShortcutCap`、`TriggerPicker`、`StatusMark`、`CardGroup` 标题行右侧位；不上屏排版 `Offscreen` | `Shared/Look/` 新文件与 `Settings.swift`；`TestSupport/Offscreen.swift` | F02 | 听写、录制、窗口、剪贴板、识字、「全部快捷键」、宿主各页 | 只加不改 |
| E13 | 菜单与失败提示按声明生成：常用项次序一次写全、动作多的组件收进子菜单并按 `section` 分段、开关类动作打勾、`Holding.detail`、`failureTitle`、`.told` 不弹窗 | `App/Shell/StatusMenu.swift`、`FailureNotice.swift` | F10 | 全部插件 | 现有菜单行不变 |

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
    /// 契约里全部十二个入口常量。清单 `surfaces` 写了其中任何一个，登记时剔除。
    public static var reserved: Set<Self> { get }
}
// ComponentManifest 末位新增 surfaces: [EntryID] = []
// Catalog 新增 surfaces: Set<EntryID>（全部组件声明的自有入口，已不含保留入口）
```

| 路由里的集合 | 现在 | 改成 |
|---|---|---|
| 宿主认作「自己界面」的入口 | 菜单、搜索、快捷键、选区工具栏、编辑工具栏、贴图菜单 | 再加 `.resultPanel`、`.pipeline`、`.settings`、`.resume`，以及目录里全部组件声明的 `surfaces` |
| 交接允许的入口 | 选区工具栏、编辑工具栏、贴图菜单 | 再加 `.resultPanel`、`.pipeline`，以及**调用方自己**清单里的 `surfaces` |

- `handoff.actions(at:for:target:)` 仍然不含调用方自己的动作；`handoff.perform` 可以发起自己的动作（现状如此，这次只是入口放开）。吸附松手、布局面板、「重录」就是这样重新发起自己的动作。
- 想出现在别人结果面板里的动作，在 `entries` 里写 `.resultPanel`；面板按内容类型取：`.image` 得到编辑、钉住、识字，`.lines`、`.text` 得到翻译、钉住、校对，`.video` 得到转成动图。对方没开就取不到，按钮自然不出现。
- `surfaces` 只能写自己定义的入口。写了契约里已有的常量（`.intake`、`.service`、`.menu`、`.settings`、`.resume` 等，见 `EntryID.reserved`）不会生效：`Catalog` 登记时剔除那一项并记一条 `.reservedID` 冲突，组件照常登记。否则一份清单就能把外部入口变成「自己的界面」，绕开「外部入口不接受空输入与带副作用的动作」（CTL-08），或冒用宿主入口的身份。入口编号不要求带前缀（`Identifiers.swift` 写明不得从前缀推断归属）；两个组件写了同名的自有入口时各用各的，交接只认调用方自己清单里的那一个。
- **可用性可以按入口分开答（F17）**：`Component.availability(of:from:)`，默认等于 `availability(of:)`，不写的组件照旧。宿主只问带入口的这一个：快捷键中心用 `.hotkey`，菜单 `.menu`，搜索 `.search`，交接用它自己的入口，执行前的复核用那次调用的入口。
  - 用途是只放开全局键、留着别的入口：对 `.hotkey` 返回 `.notAccepted`，其余交给 `availability(of:)`。窗口布局在排除的应用到前台时就这样做。答案变了照旧调 `handoff.changes.send()`，键当场撤下或重新注册；重新注册不上的记为冲突。
  - 只有 `.notAccepted`、`.disabled`、`.missing` 会放开键；返回 `.stale`、`.busy`、`.needsSetup` 时键仍占着，按下才说原因。
  - 绑着的键因此放开时，快捷键中心的状态是 `.suspended(.notAccepted)`，菜单与搜索不显示这个键；快捷键页写「已暂停」，「全部快捷键」里键帽变淡，都与按组件暂停一样，不另造词。
- 不提供「按用途找动作」。确实要把某个固定键或固定名字的按钮对到某一个动作（历史面板的 ⌘E、识字窗与听写结果里的「翻译」）时，允许比较动作编号字符串；取不到就没有这个键或按钮。除此之外不许比较编号。
- `.settings`、`.resume` 进来的调用失败时路由不调 `onFailure`，改调新增的 `onUnattendedFailure`（装配处接到功能页的记录，不弹窗）。理由：设置区自己显示原因，启动恢复不该弹窗。
- `.resume` 入口没有人在场，路由对它另守两条（F04）：动作缺权限时不请求，直接按 `.needsPermission` 失败（记到功能页）；动作的 `effects` 里有采屏、录音、实时采集、联网或控制其他应用的，一律 `.notAccepted`。`readsClipboard` 不在此列，剪贴板监听就靠它。
- F04 顺手给截图的「编辑」「钉住」在 `entries` 里加 `.resultPanel`（两处各一个词，不加也不影响它们现有行为）；「钉住」另加 `.service`，系统服务菜单的「钉住所选文字」（T26）要用。翻译组不改截图的文件。
- 后来访达服务菜单能交文件（[右键菜单](../../context-menu/spec.md)第 7 节）：路由里 `.service` 能带的内容由只有文字放宽到文字、图片、文件、视频，副作用的禁令不变；`capture.editor.open`、`ocr.text.recognize`、`record.gif.convert` 的 `entries` 因此加了 `.service`。来源另有静态方法 `SearchProviding.token(_:for:)`，经 `CommandCenter.searchToken(_:for:)` 要「只看这一个文件」的标签。

### E2 插件公共部分

```swift
// ComponentManifest 末位新增 isShared: Bool = false
```

- 公共部分是一个没有自己开关的组件：同插件里任何一个普通组件开着，它就可用；最后一个关掉时，它走同样的停用流程（等在途调用、`shutdown()`、查账）。`SwitchBook` 不记它，首次打开与功能总页不把它算进组件数。
- 功能页上它没有组件行，它的动作排在组件卡之前（画板 LangSetTrans 的第一张卡）。
- 公共部分里角色是 `.control(…)` 的动作，作用于**同插件任一组件**最近的那个支持该控制的会话。`.control(.pause)` 在该会话已暂停（`status.paused`）时改发 `.resume`，所以「暂停或继续」只要一个动作。
- 只有公共部分、没有普通组件的插件不列出（`Plugins.plugins(from:_:)` 的过滤条件相应改成「至少有一个非公共组件」，F03 做）。
- 停用、退出都认得公共部分：运行时在停一批组件时，把「随这一批关闭而失去最后一个开着的普通组件」的公共部分一并算进去——一并问未保存、一并 `shutdown()`、一并查账；用户在未保存询问里留下了一部分时，按剩下的重算一次。现有的 `disable` 只取「这一批 ∩ 开着的」，公共部分不在开关里，不补这一步它永远停不掉。
- 只针对一个组件自己的操作（重置偏好、清数据、清缓存后重开）用新增的 `PluginRuntime.stop(_:)`：只停实例、不动开关，下一次调用照常重建；停完由发起方（`PluginCenterModel`）让恢复驱动对它再走一遍 E3。公共部分没有开关，只能走它；普通组件清 `cache` 类也走它（E5）。
- 公共部分释放失败时，原因显示在所属功能页的页头，带「重试」（现有的 `release(_:)`）。没释放干净之前同插件的组件开不了：`enable` 把同插件的公共部分纳入「是否已释放」的检查，仍是释放失败就抛同一个错。

### E3 后台恢复与关着时的维护

```swift
// ComponentManifest 末位新增 resume: ActionID? = nil      本组件的一个动作，entries 含 .resume
@MainActor public struct ResumeProbe {
    public let preferences: any Preferences
    public let folder: (DataClass) -> URL?      // 目录不存在返回 nil，不创建
}
// Component 协议新增，带默认实现：
static func wantsResume(_ probe: ResumeProbe) -> Bool   // 默认 true
// ComponentHost 新增，带默认实现（nil）：func type(of component: ComponentID) -> (any Component.Type)?   路由据此调静态方法，不创建实例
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
| `clipboard.history` | `clipboard.history.watch`（新增，不列出） | 已同意。**暂停着也恢复**：实例以暂停态起来、不监听，菜单才有「继续记录」 |
| `search.files` | `search.files.sync` | 偏好里有任何目录。**全部暂停也恢复**：实例不扫描，只为能显示「已暂停」与「继续」 |
| `windows.layout` | `windows.sync` | 用默认实现（恒为真）：要靠活实例的 `availability` 在权限被拒时放开键 |
| `record.video` | `record.video.recover` | `.recovery` 目录非空 |

理由：活动（E4）只问已存在的实例。暂停着就不恢复的话，重启之后暂停态没有实例，菜单与「正在运行」页都看不到它，也没有地方按「继续」。

resume 动作的三条规矩：

- **做完登记即返回**：开始监听、排好后台作业就返回 `.empty`，不把常驻工作当成一次会话挂着。常驻状态用 `activities` 表达。否则 `center.sessions` 里永远有一条没有控制项的会话，会一直占着前台。等用户答一个询问不算常驻（录屏恢复只弹一个窗，答完即返回）。`.settings` 入口的动作同理：`SettingsContext.perform` 等的是终态，动作只做完这一件事就返回。
- 不要权限、不带高危副作用（E1 末条，路由守）。
- 可以重复发起而无害：同一次启用里宿主只发一次，但组件被关了再开会再发。

关着但留有数据的组件（现在只有剪贴板历史的到期清理）：登记文件给 `Registration.maintenance[组件]`，宿主在启动完成、系统唤醒、日期变更（系统通知，不设定时器）时各调用一次，传 `SettingsContext`。

- 只在组件的运行状态是 `.off`（开关关着、没有实例、不在停止中）时调用。开着时由实例自己清；开着却没有实例（恢复失败）时这一轮不清，等下一次恢复成功。
- 维护与开启、清数据互斥：维护期间这个组件算忙。开启（`PluginCenterModel` 的唯一开启入口，E7）与清数据先取消维护的 Task 并等它结束，再往下做；维护的闭包须响应取消，并在每删一批之间查一次。实现归 F05（`Maintenance.settle(_:)`），F06 的开启入口调它。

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
// Holding.init 末位新增 detail: String? = nil, more: [ActionID] = [], menu: [Holding]? = nil；count 为 0 时不画徽章
//   menu：菜单栏的写法与「正在运行」页不同时给，菜单改列这几行，空数组即不列，nil 即菜单也用这一条
public struct SessionClock: Sendable, Equatable { public var elapsed: Duration; public var runningSince: ContinuousClock.Instant? }
// SessionStatus.init 末位新增 clock: SessionClock? = nil
// Ledger 新增 let changes = ChangeSignal()：占用增减后在主线程发出，同一轮里的多次增减合并成一次
// ChangeSignal.init 改成 nonisolated（它不碰主线程状态），非主线程隔离的 Ledger 才持有得了
// Owner 新增：func onRevoke(_ body: @escaping @MainActor @Sendable () -> Void) -> Subscription
//   作废时在主线程执行一次；已经作废时立即执行；凭据结束即不再通知
// Ledger 新增：func hostLease() -> (owner: Owner, end: @Sendable () -> Void)      宿主界面的一段临时身份，见 E7
```

- 一种类型管三件事：常驻监听（`listening`）、后台作业（`running` 加 `fraction`）、被系统暂缓（`deferred`，原因就是 T05 的 `DeferralReason`）。host.md 原来的 `Watch` 与 `Job` 并进来，组件在 `WorkJob.state` 变化时自己更新对应的 `Activity`，页面不直接读 `WorkCenter.jobs`，避免一件事出两行。
- 组件的活动或保持项变了，照现有做法调 `handoff.changes.send()`。
- `Owner.onRevoke` 是给共享服务用的：`Owner` 现在只有 `isActive` 可查，服务没法在组件停用的那一刻收走它名下的窗口、提示与占用。运行时停用组件时照旧调 `revoke()`，订阅者随即在主线程被通知。
- 收尾（`Session.isFinishing`）只进不出：路由转交了「结束」、组件报了 `isFinishing`、或组件报来停住的时钟而没说暂停，三样任一就进；之后漏带标记或时钟的照旧算收尾。出口只有同一次调用里重新来一遍，两种报法：带计时的，报过停住的时钟之后又报来一个**在那之后才起**的计时、没带 `isFinishing`，起得比那更早的计时与「已暂停」是迟到的旧状态，整条不要（F19）；不带计时的，报 `SessionStatus.isRestart`，与 `isFinishing` 或停住的时钟同来时仍按收尾算（F23）。`isRestart` 只在重来的那一遍真的开始时带一次，之后每次都带的话，按过「结束」后迟到的状态又会让它退出收尾。
- `Component.canReveal(会话)`：还没开始、或在收尾的会话，此刻收到 `.reveal` 能不能把界面带回来，默认不能。`CommandCenter.canReveal(会话)` 先看有没有声明 `.reveal`，已经开始的直接算能，其余问组件；宿主据此决定给不给「回到…」（F19）。
- `Component.canFinish(会话)`：路由记着在收尾的会话，其实已经从头再来、还没报出新的计时或 `isRestart` 时返回真，路由照样转交「结束」；默认为假，收尾中重复的「结束」不送达（F19）。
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
// DataVault 新增（签名见附录 B）：directory(for:kind:)、existingDirectory(for:kind:)、usage(of:) -> [DataClass: Int]、erase(_:kind:)
// 现有的 bytes(of:) -> Int 不动；按类的那个另起名字，免得同名重载在调用处有歧义
```

| 类 | 是什么 | 「权限与数据」页行尾 | 清除之后 |
|---|---|---|---|
| `content` | 用户留下的内容 | 「清除…」，要确认 | 组件保持关闭（现有流程） |
| `cache` | 能再生成（目录索引、长图分块、录制的暂存片段） | 「清除」 | 用 `PluginRuntime.stop(_:)` 停实例、删、不动开关；随后由 E3 恢复 |
| `recovery` | 没录完的片段 | 「恢复…」 | 任何「清除」都不碰它 |

`recovery` 的保护落在 `DataVault` 上而不是约定上：现有的整目录 `erase(_:)` 改成跳过 `recovery/`（把其余各项移进待删目录），`erase(_:kind:)` 对 `.recovery` 抛 `.notAccepted`。丢弃片段只有一条路：组件自己的「恢复…」动作里、用户逐个确认之后由组件删。现有「清除…」流程因此不会顺手删掉没录完的片段。

不提供「组件报摘要」「让活实例放手」两个方法：摘要放在各自的设置区里，清除一律走现有的「先停干净再删」。登记文件里要目录时写 `SystemDataFolder(vault: app.data, component: 组件编号, owner: owner).url(.cache)`，不再直接碰 `app.data`。组件编号单独传，不从 `owner.component` 取：设置区的 Owner 是宿主租约（E7），它的 `component` 是 `.host`。

### E6 宿主能力

```swift
// Contracts/HostDialogs.swift
public struct Question: Sendable {
    public struct Row: Sendable { public var symbol: String, title: String, text: String }
    public struct Option: Sendable { public var id: String, title: String }
    public struct Choice: Sendable { public var label: String, options: [Option], selected: String }
    public struct Button: Sendable { public enum Role: Sendable { case primary, normal, destructive, cancel }
                                     public var id: String, title: String, role: Role, isEscape = false }   // isEscape：F16
    public struct Icon: Sendable { public enum Tone: Sendable { case plain, warning, failure }               // F16
                                   public var symbol: String, tone: Tone = .plain }
    public var title: String, detail: String?
    public var rows: [Row] = [], choice: Choice? = nil      // 说明式的确认（「从现在起记录复制的内容？」）
    public var icon: Icon? = nil                             // F16；nil 是应用图标
    public var buttons: [Button]                             // 至多三个，恰好一个 .cancel；例外见「F16 补的字段」
    public var escape: Button? { get }                       // Esc 是哪个；取消、停用按它返回
}
public struct Answer: Sendable, Equatable { public var button: String; public var choice: String? }
@MainActor public protocol Prompts: AnyObject {
    /// 不阻塞。设置窗开着就贴在上面，否则居中。Task 取消时收起并按 `question.escape` 那个按钮返回。
    func ask(_ question: Question) async -> Answer
}

public struct Notice: Sendable {
    public enum Tone: Sendable { case done, plain, warning }
    public enum Place: Sendable { case pointer, near(CGRect) }    // 矩形用 CG 全局坐标（左上为原点、逻辑点），换算由实现做
    public var title: String, detail: String? = nil, tone: Tone = .plain, place: Place = .pointer
    public var button: String? = nil       // 至多一个按钮
    public var stays = false               // false：约 4 秒后自己收起
    public var key: String? = nil          // 同一个 key 的新提示顶掉旧的；也凭它 dismiss
    public var isOneLine = false, isDetailCode = false, showsIcon = true, spoken: String? = nil     // 样子与旁白，F16
}
@MainActor public protocol Notices: AnyObject {
    /// 不激活、不收键盘，旁白念一次。弹完不用管：到时自己收起，同 key 的新提示顶掉旧的，组件停用时全部收起。
    func show(_ notice: Notice, onButton: (@MainActor () -> Void)?)
    func dismiss(key: String)
}

// Contracts/HostPlaces.swift
public struct FilePick: Sendable { public enum Kind: Sendable { case file([String]), folder, application }   // file 的参数是类型标识
                                    public var kind: Kind, message: String? = nil }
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
    /// 现在按下就有用的全局键；没绑、关闭、冲突、所属组件的全局键被暂停为 nil。只读，任何动作都可以问。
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
    /// Task 取消或组件停用时立即抛 `.cancelled`，不等系统的弹窗，迟到的答复丢弃。
    func request(_ permission: Permission) async throws(ActionError) -> Bool
}
```

三处取舍：

- 提示不返回凭据。原来写的 `@discardableResult … -> Subscription` 自相矛盾：`Subscription` 释放即取消，丢掉返回值的那一刻提示就收起了。寿命改由四件事决定：停留时间、`stays`、同 `key` 顶替、组件停用；要提前收用 `dismiss(key:)`。
- 砍掉 `Place.screenTop` 与 `FilePick.startAt`：八份设计里没有使用者。`near` 的矩形用 CG 全局坐标，因为调用方手里的窗口矩形都来自 `CGWindowList` 或辅助功能；E12 `FloatingPanel.place(below:)` 用 AppKit 的全局坐标（左下角为原点）。
- `request` 的取消语义：系统的授权弹窗收不掉，所以实现不等它——Task 取消或 Owner 作废时立即抛 `.cancelled`，否则组件停用会被一个没人理的系统窗拖成「释放失败」。`request` 返回假说明用户刚在说明窗或系统窗里答过，调用方随后结束时抛 `.failed(.told, …)` 或 `.cancelled`，**不要抛 `.needsPermission`**，否则宿主会再弹一次说明窗。

钥匙：`.prompts`（`host.prompts`）、`.notices`（`host.notices`）、`.files`（`host.files`）、`.reveal`（`host.reveal`）、`.shortcuts`（`host.shortcuts`）、`.permissions`（`host.permissions`）。都按 Owner 各发一份，有副作用的方法先 `owner.checkActive()`。`.shortcuts`、`.permissions`、`.dataFolder` 三个的实现除了 Owner 还要一个组件编号（放行谁的清单、暂停谁的键、给谁的目录），由 `(component, owner)` 两个参数构造：给组件发时两者一致，给设置区发时组件是被设置的那个、Owner 是宿主租约（E7）。

| 钥匙 | 谁用 | 说明 |
|---|---|---|
| `.prompts` | 搜索、剪贴板、录制、长截图、窗口；`SettingsContext` 里也是它 | 宿主的 `Prompt` 包一层。异步代码里仍然不许 `runModal` |
| `.notices` | 剪贴板、识字取字、窗口 | 听写的收音浮条、录制条不是它，那是组件自己的面板，用 E12 的 `FloatingPanel` 与 `StatusStrip` |
| `.files` | 搜索、录制、长截图、宿主的交入 | 图片仍用现有 `ImageFiles`。启动应用、查在跑的副本只有应用搜索用，留在 `SearchApps` 里 |
| `.reveal` | 除宿主外的全部插件 | 取代各组的 `.settingsOpener`、`SettingsLink`、`host.settingsLink`、`SettingsRouter`、`openSettings(page:)` |
| `.shortcuts` | 听写、窗口、「全部快捷键」 | 改键仍只在「设置 → 快捷键」一处（CTL-02），这里只读、暂停，不能绑 |
| `.permissions` | 听写、窗口 | 只放行组件自己清单里写了用途的权限。动作级的 `permissions` 照旧由路由在 `perform` 前请求 |
| `.unsaved`（`host.unsaved`，F15） | 贴图「关闭全部贴图…」 | 组件自己的动作要丢掉没保存的内容时用，与关闭功能同一套询问，不另写。清单 `optional` 写 `Capability.unsaved.id`，`try await context.service(.unsaved).settle()` 返回后同步丢弃，中间不得有 `await`；取消抛 `.cancelled`，存不进去抛原因，两种都什么也没丢。询问期间占住这个组件，停用与退出抛 `.busy`，所以这个动作写 `onRepeat: .reveal`，并在 `control(_:session:)` 里把窗带回前台 |

#### F16 补的字段

都有默认值，不写就和以前一样。先看一个例子，取字复制之后：

```swift
notices.show(Notice(title: "已复制", detail: text, tone: .done, place: place, key: "quick",
                    isOneLine: true, isDetailCode: true, spoken: "已复制 \(lines) 行"), onButton: nil)
notices.show(Notice(title: "没有文字", place: place, button: "重新选", key: "quick",
                    isOneLine: true, showsIcon: false)) { [weak self] in self?.restart() }
```

| 字段 | 什么时候用 | 给谁用 |
|---|---|---|
| `Notice.isOneLine` | 一眼看完的短提示。高 40，`detail` 跟在标题后面，放不下时截 `detail`。原因要读全的（「没有写进历史」）不用 | 识字取字（LangQuick、LangStatesOcr） |
| `Notice.isDetailCode` | `detail` 是取来的字、代码、路径。「3 行」这类话不用 | 识字取字 |
| `Notice.showsIcon` | `.plain` 且旁边就是按钮的写假。`.done`、`.warning` 写了也不起作用：图标就是意思本身 | 识字取字、识别剪贴板图片 |
| `Notice.spoken` | `detail` 是用户的内容时**必须给**，否则旁白会当众念出来。整条的旁白名也跟着它 | 识字取字 |
| `Question.icon` | 画板的询问窗左上角不是应用图标时。要用什么的不写 `tone`（默认 `.plain`：显示器、键盘、麦克风），要当心写 `.warning`，已经出错写 `.failure` | 录制（RecAsk、RecBroke、RecUnsaved 的「打不开」）、窗口（WinDialogs）、长截图（LongAsk 的「没有保存」） |
| `Question.Button.isEscape` | 只有两个按钮、没有「取消」，而主按钮正是什么也不丢的那个：「放弃 / 查看」「放弃 / 换个位置…」「放弃 / 继续录制」。只能写在 `.primary` 上 | 录制（RecBroke、RecUnsaved）、长截图（LongAsk） |
| `ImageFiles.pickNamed()` | 选来的图要在窗口标题里写名字。只要图的仍用 `pick()` | 识字校对、宿主的交入 |
| `SelectionSession.isDragging` | 组件自己开的选区，选好停一下就开工，要等用户松手。不发变化，要用时现读；不要再靠工具栏藏没藏来猜 | 识字取字、截图翻译 |
| `ServiceConfiguration.imageLimit` | 发送前比图片的字节数，超了写「12 MB，服务上限 10 MB」并给「用系统识别」。nil 就照常发 | 外接识字 |
| `ProviderKind.imageLimit` | 登记服务的组件照服务商的说明填，单位是字节。**没有把握不填**：填小了会拦住本来能发的图。同一种服务的几种用途分开算，只看登记这个用途时写的 | 外接识字 |
| `StatusStrip.Kind.line` | 组件自己的面板要做成单行提示。用 `.notices` 的不必管 | 识字取字 |
| `StatusStrip.Kind.inset` | 状态排在窗口里：卡片的底、圆角 10、高 48，没有阴影。给 `width` 才会按窗口的宽度折行；底也是卡片色的地方分不开，不要叠着放。翻译的一句话（`NoticeView`）不用它：窗里的底就是卡片色，选区卡自己已是一块底板，而且要带箭头的菜单按钮与红字 | 识字校对 |
| `StatusStrip.Lead.wideProgress` | 有总数的长任务，「3 / 8」靠右，进度条占满其余宽度。要给 `width` 或排在窗口里，否则只有 90 宽 | 识别长图、导出 |
| `StatusStrip.Lead.blank` | 没有标记 | 同 `showsIcon` |
| `StatusStrip.Content.isDetailCode`、`.spoken` | 同 `Notice` 的两个 | 自己放 `StatusStrip` 的组件 |
| `Offscreen.labels`、`labeled(_:)` | 测试里断言旁白名：有哪些、什么次序，按名字找到再 `press()`。SwiftUI 的 `Menu`、写在按钮格子上的名字都读得到 | 全部测试 |

不用改代码就生效的两件：

- **提示按钮引出的工作占住前台焦点。** 按钮的闭包和它起的 `Task`（包括再往里起的）做完之前，宿主一直占着；留下的窗口关掉后回到原来的应用。因此不要在里面起一直不结束的 `Task`，那会让整个应用都不交还焦点；真要有，用 `Task.detached`。组件停用时占用当场结束。
  - 经交接发起的动作不必特别写，都用普通的 `Task`。一次性动作（识字、打开编辑）占到做完；持续动作（清单里 `controls` 非空：录制、听写）占到会话真正开始，也就是第一次 `report`、`handoff.perform` 返回的时候，之后不算在这次工作里（F17）。
- **组件报的 `.attention` 算「需要处理」。** 侧栏的三角（连同旁白）和「需要处理」筛选跟着变，报完照旧调 `handoff.changes.send()`。菜单栏图标不跟着亮。**功能页不会替组件写原因**：组件行和总页的行只显示没停干净、缺权限这类宿主知道的问题。所以报 `.attention` 的组件要在自己的设置区里写出原因和怎么办（搜索「文件」的目录行写「磁盘未连接」），否则用户看见三角，点进去却找不到是什么。所以 `.attention` 只给要用户动手的事，自己会好的写 `.deferred`。

`isEscape` 与「破坏性操作不许这样用」：规矩由 `Question.escape` 一处判断，不合规矩时正式实现在调试构建里断言，替身直接报错。危险的一侧不能兼作 Esc，回车也不归它；动作本身会丢东西的询问（「清除剪贴板历史？」）照旧留一个 `.cancel`，哪怕主按钮不标红，这一条判断不了，靠审查。

`KeyCombo` 的显示文字（`displayText`、`spokenText`、`keyText`、`searchNames`、`isNamedKey` 五个都搬，都改成 `public`）从 `App/Shell/KeyComboText.swift` 搬到 `Contracts/KeyCombo+Text.swift`；`Manifest.swift` 里 `KeyCombo` 那句「显示文字由 Hotkeys 换算」的注释同时改掉。理由：`KeyCombo` 本来就是契约类型，服务、组件、App 三层都要显示它，三层都能导入的只有契约。

### E7 设置区与开启前确认

```swift
// Contracts/Settings.swift（全文见附录 A）
@MainActor public final class SettingsContext {
    public let component: ComponentID
    public let preferences: any Preferences        // 本组件的偏好，可读写
    public let changes: ChangeSignal               // 开关、活实例、会话变化，或 deliver 送来了新参数
    public let prompts: any Prompts, reveal: any Revealing
    public let permissions: any PermissionGate, shortcuts: any Shortcuts     // 按本组件的清单与编号造的，不是宿主自己的
    public init(component:preferences:prompts:reveal:permissions:shortcuts:center:host:folder:services:onClose:)
    public var isEnabled: Bool { get }
    public func liveInstance() -> (any Component)?           // 只取已有的，不创建
    public func folder(_ kind: DataClass) -> URL?            // 不存在返回 nil，不创建
    public func takeArgument() -> String?                    // `.feature(…, argument:)` 带来的参数，取一次即清
    public func deliver(_ argument: String?)                 // 宿主送新参数（设置窗已开着也可以再送），随即发 changes
    /// 领用本组件清单里声明过的共享能力。按组件区分的五把（偏好、数据目录、权限、快捷键、交接）一律抛 `.missing`。
    public func service<S>(_ key: Capability<S>) throws(ActionError) -> S
    /// 以 `.settings` 入口发起**本组件**的动作并等到终态；别的组件的动作抛 `.notAccepted`。失败原样抛回，宿主不另弹提示。
    @discardableResult public func perform(_ action: ActionID, input: Content = .empty) async throws(ActionError) -> Content
    public func close()                                      // 宿主调用：退订并结束租约，可重复调用
}

// App/Composition/Registration.swift（应用层）
struct SettingsSection {
    enum Slot { case below, afterActions, trailing, page(order: Int) }   // 所属组件行下方、动作之前的几行｜动作之后的几行｜行尾｜组件卡之后的一块
    var component: ComponentID                              // 给它哪个组件的 SettingsContext；公共部分也可以
    var slot: Slot
    var actions: [ActionID] = []                            // 自己摆键帽的动作，功能页不再另列一行
    var view: @MainActor (SettingsContext) -> AnyView
}
// Registration 新增字段（都带默认值，现有四个登记不用改）：
//   settings: [SettingsSection] = []
//   beforeEnable: [ComponentID: @MainActor (SettingsContext) async -> Bool] = [:]     返回假则这个组件不开
//   maintenance: [ComponentID: @MainActor (SettingsContext) async -> Void] = [:]
//   launch: @MainActor (Composition) -> Void = { _ in }                               启动完成时接一次线（如系统服务菜单的处理者）
//   pages: @MainActor (Composition) -> [SidebarEntry] = { _ in [] }                   宿主各卡的设置页（正在运行、服务）
//   searchSources: @MainActor (Composition) -> [any SearchSource] = { _ in [] }       宿主的搜索来源（功能、交入）
```

- 构造是注入式的：全部依赖从 `init` 传进来，契约里不藏任何宿主实现。F06 用真实实现造；F05 的维护、各插件的测试用 F01 的替身造（`Bench.settingsContext(for:)`），所以批 2 的卡不必等 F06 才能测。
- **身份**。设置区不是组件实例，也不该用永不作废的宿主身份。宿主每造一个 `SettingsContext` 向账本领一段宿主租约（`Ledger.hostLease()`，E4）：Owner 的组件是 `.host`，`close()` 时作废。`service(_:)` 用「租约 + 被设置组件的清单」造的上下文放行——清单里没声明的照旧取不到；`close()` 之后凭它领到的门面都抛 `.disabled`，各服务经 `onRevoke` 收走它名下的东西。页面不可见、设置窗关闭、确认或维护结束时宿主调 `close()`。
- **按组件区分的五把钥匙不经 `service(_:)` 发**：偏好、数据目录、权限、快捷键、交接。它们的门面按 Owner 的组件定身份，用租约去领会领到宿主的那一份——读写到宿主的偏好、放行宿主的权限、暂停宿主的键。所以 `service(_:)` 对这五把一律抛 `.missing`，改用上下文上现成的 `preferences`、`folder(_:)`、`permissions`、`shortcuts`、`perform(_:)`：这几样是宿主按被设置组件的编号造好传进来的（E6 末段的 `(component, owner)` 构造）。
- **参数**不是只读常量：设置窗已经开着时再来一次 `.feature(…, argument:)`，同一个上下文要收得到。所以是宿主 `deliver`、设置区 `takeArgument`、`changes` 通知。
- `changes` 只转发命令中心的变化与新参数。绑定变化看 `shortcuts.changes`，授权变化看 `permissions.changes`；偏好是设置区自己写的，自己知道。
- 视图写在插件自己的目标里（`Settings/` 子目录），用 `Look` 的 `CardGroup`、`SettingsRow`、`WarningBar` 搭；登记文件只写一行把它接上。只有一种写法，不另做「声明式设置项」：一个开关或单选本来就是几行 SwiftUI。
- 组件关着时设置区照常显示（「留有 128 条」「目录」一组），所以它不能依赖实例。要活实例上的东西用 `liveInstance()` 转成本插件 `Common` 里的协议；要共享能力（麦克风设备、服务目录）用 `service(_:)`。
- 设置区里要放某个动作的键帽，用 `Look.ShortcutCap(action:)`；要让用户选「按住 / 按一下」，用 `Look.TriggerPicker(action:)`。两者经环境值向宿主取与快捷键页同一份控件与模型，绑定、冲突文字都是宿主的。
- 服务不单独登记设置。服务自己的设置（如 `LiveCapture` 的倒计时）由用它的插件放进自己的设置区：视图经 `context.service(.liveCapture)` 读写服务公开的属性，值仍存在 `service.<服务名>` 的偏好里。
- **开启只有一个入口**。功能页的组件开关与整功能开关、功能总页、首次打开窗、搜索里未开启功能的「去开启」，全部收进 `PluginCenterModel` 的一个方法：先等这些组件的维护结束（E3），再逐个调 `beforeEnable[组件]`，返回假的那个不开、其余照开，最后写开关。`RevealTarget.component` 只定位到组件行，不替用户开。组件内部仍要自己守住「没同意就不工作」，因为测试台不走这条路。
- 宿主各卡（T06 的「正在运行」页、T14 的「服务」页、T09 的交入来源）也经 `pages`、`searchSources` 登记，写在自己的登记文件里，不改 `Composition.swift`。

### E8 清单增补

| 字段 | 位置 | 默认 | 读它的 |
|---|---|---|---|
| `failureTitle: String?` | `ActionDescriptor` | nil（「没有完成」） | `FailureNotice`；原来写死的表留作回退 |
| `entryTitles: [EntryID: String]` | `ActionDescriptor` | 空 | 交入列表、系统服务（「作为原文翻译」「翻译所选文字」） |
| `prefersHold: Bool` | `ActionDescriptor` | 假 | 快捷键页：新绑定默认按住 |
| `staysInSelection: Bool` | `ActionDescriptor` | 假 | 截图组件：交接后选区不收场（E11）。写它的动作须 `followsSource: true` |
| `isToggle: Bool` | `ActionDescriptor` | 假 | 菜单：它等于本组件某条 `Activity.control` 时这一行打勾（E13） |
| `section: Int` | `ActionDescriptor.Placement` | 0 | 菜单：子菜单里不同 `section` 之间画分隔线（E13）。工具栏不看它 |
| `scopeTitles: [ScopeID: String]` | `ComponentManifest` | 空（退回组件标题） | 固定按键页 |
| `optionalPermissions: Set<Permission>` | `ComponentManifest` | 空 | 「需要处理」= 问过仍没给的：动作权限 ∪（清单权限 − 可选权限） |
| `trigger: ActionDescriptor.Trigger?` | `Invocation` | nil | 听写：按住还是点按 |
| `FailureCode.told` | `Invocation.swift` | — | 组件已在自己的界面交代过的**失败**：功能页照记，宿主不弹窗。不是故障的（用户取消、麦克风被别人占着且已显示）仍抛 `.cancelled`，功能页不记 |
| `Catalog.currentID(for:)` | `Catalog.swift` | — | 常用项、别名里的旧动作编号 |
| `ContentVersion.isClosed`、`sharesSource(with:)` | `Content.swift` | — | 识字：区分「改过」与「来源关了」、复用同源窗口；选区附属卡认选区（E11） |

### E9 快捷键与目标窗口

```swift
// HotkeyCenter 新增
public var target: () -> ScreenTarget? = { nil }      // 按下时为 usesTarget 的动作取前台窗口，填进 Invocation.target
public func setPaused(_ paused: Bool, for component: ComponentID)   // 存偏好 host.hotkeyPauses；状态是 .paused
public func isPaused(_ component: ComponentID) -> Bool
// BindingState 新增 case paused
public func recheck()                                  // 重读系统保留键；记了失败的绑定各再试一次；已注册成功的不动、不注销
public func pauseAll() -> Subscription                 // 与 isRecording 同一条路，可叠加
// StillCapture/FrontWindow.swift：extension ScreenTargets { static func frontWindow() -> ScreenTarget? }
```

- 按下的那一刻取前台窗口（`CGWindowList`，最前的普通层窗口，本应用自己的不算），不要授权。菜单在 `menuNeedsUpdate`、搜索面板在打开前各取一次，对 `usesTarget` 的动作带上同一个目标；搜索输入行右侧显示目标应用（画板 WinSearch）。现有动作没有 `usesTarget`，不受影响。
- `Invocation.trigger` 由快捷键中心按绑定的 `hold` 填。
- 按组件暂停是单独的状态 `.paused`，不复用 `.suspended(nil)`。后者的意思是「录入期间暂时撤下、照常显示」，`shortcut(for:)` 对它照常返回组合；暂停的键不该出现在菜单里，所以 `shortcut(for:)` 对 `.paused` 返回 nil，快捷键页显示「已暂停」。
- 「该不该向系统注册」只在一处判断，三个条件都不成立才注册：正在录入、`pauseAll()` 的占用数大于零、所属组件被暂停。任何一个变化都走同一个重算，不各自注册或注销——否则录入结束会把暂停组件的键注册回去。
- 「按住 / 按一下」的选择由 `Look.TriggerPicker(action:)` 提供（E12），宿主一侧用现成的 `ShortcutModel.setHold(_:_:)`。听写设置里的「按键方式」就是它，不另造接口。
- 快捷键页：界面名读 `scopeTitles`；出现时调 `recheck()`；认 `RevealTarget.shortcut`；提供 `.keyPreset` 的批量预检面板；录到 ⌘N 这类常用组合时给一句提醒。
- 快捷键页最下面另有一组「访达右键菜单」（后加，[右键菜单](../../context-menu/spec.md)第 6 节）：只显示系统里「用 Popdo 处理…」的键，不录入，按钮打开系统设置的「服务」，应用回到前台时重读。读系统键的那一处只找 `/Applications`、`/System`、`/Library/Services` 里的服务，应用放在别处时这一行一直写「未设置」。
- 「首次打开不列默认关闭的组件的建议键」归 T08（host.md 5.5：快捷键卡片只列选中组件的动作），不在这张卡。

### E10 搜索来源

形状以附录 A 的 `SearchSource.swift` 为准（F01 落地时的样子；之后新增的字段以源码与[搜索规格](../../search-navigation/spec.md)第 9 节为准），[search.md](search.md) 第 3 节是同一份：`SearchSourceDescriptor`、`SearchToken`、`SearchRequest`、`SearchResult`（含 `Icon`、`Accessory`、`Detail`、`Preview`、`Action`）、`SearchNotice`、`SearchControl`、`SearchBatch`、`SearchProviding`，以及 `CommandCenter` 的 `searchSources`、`search(_:_:update:)`、`liftSearch(_:_:)`、`searchEnded(_:)`（都带默认实现）。

- 契约里的条目叫 `SearchResult`。App 现有的 `SearchItem`、`SearchOutcome` 在 F11 之前照常工作，F11 把面板与命令来源换成契约类型后删掉。
- `SearchBatch.failure`：一个来源这次查失败了就给一个带 `failure` 的终批，`items` 里留着失败前已到手的结果；面板保留它们并给「重试」（现有 `SearchOutcome.failed` 的去处）。
- 条件标签的提取面板够得着：`center.liftSearch(来源, 文字)` 转给该来源的静态方法 `SearchProviding.lift`，路由经 `ComponentHost.type(of:)` 取类型，不创建实例。`lift` 与 `searchEnded` 在协议里有默认实现，只有文件来源要写。
- `SearchControl.toggle` 由来源改自己的状态，面板随后原词重查；`SearchNotice` 的按钮就是 `SearchResult.Action`：主要的一个是 `button`，其余在后加的 `moreButtons`；`options` 是卡里的勾选项，`category` 是放进哪一组。
- 改磁盘的条目动作（后加的 `.change`、`.edit`）用 `progressTitle` 给出底栏写的整句，如「正在移动」；`nil` 写「正在处理」。面板不拿 `title` 去拼：别的语言里拼不通。
- 与别的扩展点对齐三处：条目动作的失败标题字段也叫 `failureTitle`；去设置的按钮经 `.reveal`；确认窗经 `.prompts`。

面板的可视零件（条件标签、结果行、底栏、预览栏）由 F11 放进 `Look/SearchParts.swift`，剪贴板历史面板照着搭自己的窗口；不把搜索面板本身泛化成「范围列表面板」。

### E11 选区附属卡

```swift
// Services/Selection/SelectionAccessory.swift（全文见附录 B）
@MainActor public protocol SelectionAccessories: AnyObject {
    /// 在发起这次调用的那个选区的工具栏下方挂一张卡。认不出是当前选区发起的，抛 `.stale`。
    func attach(_ card: NSView, for call: Invocation, primary: (@MainActor () -> Void)?) throws(ActionError) -> any AccessorySlot
}
@MainActor public protocol AccessorySlot: AnyObject {
    var ended: ChangeSignal { get }                  // 改选、换工具、选区关闭、组件停用：卡已撤，接收方据此取消在途工作
    func replace(_ card: NSView, primary: (@MainActor () -> Void)?)
    func stepAside() -> @MainActor () -> Void        // 弹确认框前让开，返回恢复用的闭包
    func closeSelection()                            // 要到窗口里继续时收掉选区
    func detach()
}
extension Capability where Service == any SelectionAccessories { public static var selectionAccessory: Self { Self("service.selection.accessory") } }
// SelectionSession 新增：version；accessory、dismissAccessory()、isAside（截图组件据此点亮按钮、撤卡、判断选区看不看得见）；F16 加 isDragging
```

卡在的时候：选区不收场、发起它的按钮点亮、回车归卡的主按钮。组件自己开的选区（截图识字、截图翻译）仍用现有的 `SelectionSession.attach`，不走这里。

认「是哪一次选区」靠内容版本，不靠「现在有没有选区」：

- 每次选区一个 `ContentSource`，`SelectionSession.version` 给出当前版本；改选时前进，选区关闭时关闭。
- 截图组件从选区工具栏交接给 `staysInSelection` 的动作时带上 `session.version`（现在交接传的是 nil）。这类动作必须 `followsSource: true`：路由对不跟随来源的动作会把版本清掉。清单写了 `staysInSelection` 却没写 `followsSource` 的，F12 有一条遍历目录的测试直接判错。
- `attach` 核对三件事：`call.source == .selectionToolbar`、`call.version` 非空且与当前选区的版本同源（`sharesSource(with:)`）、仍是当前（`isCurrent`）。任何一条不满足抛 `.stale`。所以旧选区发起、迟到的调用挂不到新选区上，改选之后才回来的结果也挂不上来。
- 接收方停用时，服务经 `owner.onRevoke` 撤卡。

登记：`.selectionAccessory` 写在选区的登记文件 `App/Composition/Selection+Registration.swift` 里，多一行，F12 做（排在 F03 之后，F03 也改这个文件的一行）。此外没有别的卡改它：T12 的实时占用经 `Composition.liveOccupancy` 接进来（第 6 节）。

### E12 外观基础件

```swift
// Shared/Look/FloatingPanel.swift
open class FloatingPanel: NSPanel {
    public struct Style { public var takesKeyboard = false, hidesFromCapture = true, closesOnEscape = false, closesOnResign = false, radius = 14 }
    public init(content: NSView, style: Style = Style())
    public func place(below rect: CGRect, gap: CGFloat = 14)   // 贴在目标外侧下缘，放不下贴内侧。rect 是全局坐标，左下角为原点，与 Notice.Place.near 不同
    public func placeAsPanel(tallest: CGFloat = 0)             // 与搜索面板同一套位置规则
    public func place(_ rule: @escaping (CGSize) -> CGRect)    // 别的位置
}
// Shared/Look/StatusStrip.swift：转圈、进度条、警告或完成图标之一，一句话，一句次要文字，至多三个按钮
//   样子：bar（工具条旁）、notice（提示），F16 加 line（单行提示）、inset（贴在窗口里）与占满宽度的进度条，见 E6「F16 补的字段」
// Shared/Look/SettingsEnvironment.swift：ShortcutCap(action: String)、环境值 revealAnchor；TriggerPicker.swift：TriggerPicker(action:hold:press:)，后两个是两段的字
//   两个控件各经一个环境值（shortcutCap、triggerPicker）向宿主取实现；没有提供者时 ShortcutCap 显示空键帽，TriggerPicker 不显示
// Shared/Look/Settings.swift：CardGroup 标题行右侧位、StatusMark
// TestSupport/Offscreen.swift：把视图放进从不显示的窗口里排版，按辅助功能标识或旁白名找控件
```

`Look` 只归框架卡改。插件要一个共用外观件时先写在自己的目标里，出现第二个使用者时由框架卡上移。

### E13 菜单与失败提示

- 首层的常用项来自 `FavoritesStore`（T08），没定制过是 `host.search`、`capture.shot.region`、`ocr.text.region`、`translate.text`；没交付的查不到，自然不列。
- 「全部工具」里同一个组件的动作超过 8 个时收进以组件标题命名的子菜单，按 `placement.section` 分段（窗口布局的 25 个分七段）。不用 `placement.group`：它只有 `markup`、`other` 两个值，是给编辑工具栏分组用的。
- 动作写了 `isToggle` 且等于本组件某条 `Activity.control` 时，这一行打勾；没写的不打勾。理由：「暂停索引」「取消导出」也是 `control`，但不是开关，打勾会被读成「已暂停」。`deferred` 时行尾写暂缓短句。
- 菜单标题不随目标屏改叫法（竖屏的「上、中、下三分之一」只在布局面板与设置页里出现）。理由：只有窗口一个使用者，菜单打开时再问实例会让菜单依赖实例存在。

## 3. 没有采纳的

| 需求 | 谁提的 | 为什么不做 | 怎么办 |
|---|---|---|---|
| 一个组件由多个目标拼成（`ComponentAssembly`、`PartLinks`） | 识字 | 听写已经用「可缺席的能力」做到同样的事，不需要新概念 | 见第 5 节裁决 13 |
| 类型化提供者 `providers(of:)` | 翻译 | `Catalog` 与 `ComponentHost` 已在契约里，引擎目录用它们就能落地 | 照 translate.md 3.3 |
| 窗口与面板的呈现服务 | 识字 | 建窗是组件自己的事，编辑窗已是先例 | 自己建窗，包在本插件的协议后面；面板用 `FloatingPanel` |
| 按用途找动作 | 剪贴板、听写 | 多一个要全体维护的概念，实际只为两个按钮 | E1 的说明 |
| 向来源取当前内容 | 识字 | 只有一个使用者，要另建一套取图的往返 | 显示「图片改过了」，不给「重新识别」。变化通知已由 [F14](../tasks/F14-outdated-content.md) 补上：`ContentVersion.isOutdated` 与 `onOutdated(_:)` |
| `Content.lines` 的「顺序不明」标记 | 识字、翻译 | 调用方已能用评分决定要不要给「校对」 | 不加 |
| 声明式设置项 | 识字 | 与「登记视图」重复 | E7 |
| 组件报数据摘要、让活实例放手 | 宿主、搜索 | 摘要属于各自的设置区；清除走现有停用流程更简单 | E5 |
| 「读取剪贴板」进权限页（`Permission` 加值） | 剪贴板 | 只有一个使用者，且系统这一项的行为还没实测 | 只在历史的设置区与面板里显示 |
| 可替换的时钟与定时器进测试支持 | 剪贴板 | 只有一个使用者 | 放自己的 `HistoryEnvironment` |
| `FailureCode.encoding`、倒计时胶囊进 `Look`、一次存多张图 | 录制 | 各只有一个使用者 | 用 `.file`；`LiveCapture` 自带；`pick(.folder)` 后自己逐个写 |
| 搜索面板泛化成范围列表面板 | 剪贴板 | 两个面板的状态机不同，只共用外观 | E10 的 `SearchParts` |
| 失败提示里登记替代动作 | 识字 | 任务索引里已有待办卡「失败提示的就地重试」 | 留给那张卡 |
| 菜单行随目标屏换标题、动作图标用自绘图片 | 窗口 | 只有一个使用者，退路可用 | 菜单与搜索用系统图标，设置页与面板自绘 |
| 权限没给时路由直接让快捷键入口不可用 | 窗口 | 会改变截图现有行为（现在按键会出说明窗） | 窗口组件自己在 `availability(of:)` 里看 `.permissions`，问过没给就返回 `.notAccepted`。只想放开键、留着菜单的，用 `availability(of:from:)`（E1） |

## 4. 与在建底座的真实接口对齐

各设计里凡是写「以它们落地的为准」的地方，一律换成下表右列。

| 设计里的写法 | 真实接口（已读源码） |
|---|---|
| `WorkBudget`、`.workBudget`、`lane`、`admit(bytes:)`、`tryAdmit`、`IndexPacing` 接 T05、`FakeBudget` | 协议 `Workload` 在 `Contracts/Workload.swift`，钥匙 `.workload`。`begin(_:_:writingTo:)` 得到 `WorkJob`；每批之间 `await job.turn()`（被暂缓时挂起，`job.state` 给出 `.deferred(原因)`）；要内存额度用 `job.take(_:bytes:)` 或 `offer`，返回 `Hold`；做完 `finish()`。车道用预设 `.textRecognition`、`.videoFrames`、`.gifExport`、`.longImage`。替身 `Bench+Workload`、`FakePressure` |
| 目标名 `Microphone`；`MicrophoneGate`、`MicrophoneLease`、`acquire(title:session:) async`、`lost` 信号 | 目标 `MicrophoneAccess`，协议 `MicrophoneService`，钥匙 `.microphone`。`acquire(as title: String, for session: InvocationID) throws(ActionError) -> Hold`，**同步**，被占抛 `.busy(占用组件, 会话)`；另有 `user: MicrophoneUser?`、`reveal(_:)`、`devices`。被占时组件自己显示了「录屏正在用麦克风」就改抛 `.cancelled`（T11 已落地的约定：被占不是故障，功能页不记），没有自己的界面才原样抛出。**没有「丢失」信号**：设备被拔由采集方自己听 `AVCaptureDevice` 的断开通知后放手。麦克风用途说明与权利文件已由 T11 加好 |
| `externalRequests`、`send(OutboundDraft)`、`confirm(草稿) → 凭证`、`FakeExternalRequests` | 目标 `ExternalRequests`，钥匙 `.external`。`ExternalClient.confirm(_: ExternalCall, on:) -> ReviewOutcome`，通过后 `send(_:approval:)`；适配器遵守 `ExternalAdapter`（纯数据）；确认框里的额外按钮（「重录」）用 `ExternalCall.alternative`，录音预览用 `ReviewAudio`；错误文案用 `ExternalError.text(service:purpose:)`。替身 `FakeExternal`、`Bench+External` |
| `Providers`、`ProviderDirectory`、`ProviderUse`、服务编号 `String` | 目标 `Services/Providers`，钥匙 `.providers`，设计见 [providers.md](providers.md)。`ProviderDirectory` 继承 T13 的 `ServiceDirectory`，用途用 `ServicePurpose`、编号用 `ServiceID`、配置用 `ServiceConfiguration`，不另造一套。各适配器的登记文件在 `services` 里登记自己的 `ProviderKind`，`kinds` 只含登记过的；`ProviderEntry` 有 `streams`，图片上限是 `ServiceConfiguration.imageLimit` |
| `SystemPermissions` 的请求是同步的、麦克风分支是空壳 | T11 已改成异步并补了麦克风；语音识别分支由 F08 补，T31 不再改这个文件 |

翻译不需要原来那个闭包 `VendorCall.finalize`，T13 现有的接口已经够（读了 `ExternalAdapter.swift`）：`ExternalAdapter.authentication(for:service:secret:at:)` 在确认之后、发出之前调用一次，时间戳、随机数、签名都在那里算，返回 `Authentication { headers, fields }`。有道用 `.form` 正文，应用编号、盐、时间戳、签名放 `Authentication.fields`，`ExternalCenter` 把它们追加在正文之后（不许与正文字段重名）；DeepL 与模型接口用 `Authentication.headers`。translate.md 3.4 的厂商协议相应分成 `call`、`authenticate` 两步，仍是纯数据，由 `TranslateAPI` 里的桥接到 `ExternalAdapter`。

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
| 8 | 不抢焦点的结果提示 | 能力 `.notices`（`show` 不返回凭据，用 `key` 顶替与 `dismiss(key:)`） | 识字 `toasts`、`ToastPresenting`；窗口与剪贴板用 `FloatingPlate` 自建 |
| 9 | 浮动面板与状态条 | `Look` 的 `FloatingPanel`、`StatusStrip` | 各组的 `StatusBar`、`StatusLine`、自建不激活面板 |
| 10 | 活动上报 | `Component.activities` 一种 | 宿主 `Watch`、`Job`；搜索的 `activities`（同名，形状统一）；剪贴板靠账本上一笔零字节占用来表示「正在运行」 |
| 11 | 保持项的状态文字 | `Holding.detail`，`count` 仍是整数、0 不画徽章 | 「`count` 改成可选」 |
| 12 | 组件已经自己交代过的失败 | 抛 `.failed(.told, 文案)` | 听写 `call.presented(error)` |
| 13 | 一个组件拆成几个目标 | 有开关的那个目标拥有组件与清单；其余目标登记成能力，组件在 `optional` 或动作的 `requires` 里声明 | 识字的三「部分」；翻译面板另见 14 |
| 14 | 没有开关、随功能在的部分 | 清单 `isShared` | 翻译的「公共部分组件」「`role: .shared`」；录制的「插件级控制动作」与 `SessionControl.pauseOrResume` |
| 15 | 选区内的结果卡 | 能力 `.selectionAccessory`、字段 `staysInSelection`，凭选区的内容版本认选区 | 识字 `InlineSlot`、`presentsInline` |
| 16 | 按需权限 | 能力 `.permissions` 加清单 `optionalPermissions` | 听写 `host.permissions`；窗口的空动作 `windows.authorize` |
| 17 | 会话时长 | `SessionStatus.clock` | 听写每秒 `report` 一次 |
| 18 | 新绑定默认按住、调用带触发方式、读自己的键 | `prefersHold`、`Invocation.trigger`、`.shortcuts` | 听写第 12 节第 6、7 项的各自写法 |
| 19 | 文件面板与访达 | 能力 `.files` | 搜索 `.workspace`、`.folderPicker`；宿主 `FileActions`；录制「文件面板扩展」 |
| 20 | 失败标题、固定键的界面名 | 清单字段 `failureTitle`、`scopeTitles` | 各组「请主会话在 `FailureNotice.swift`、`ShortcutModel.swift` 加一行」 |
| 21 | 插件专用的测试替身放哪 | 放 `Tests/<插件>TestSupport`（普通目标）；`ToolkitTestSupport` 不依赖任何插件 | 翻译把 `FakeTranslationEngine` 放进 `ToolkitTestSupport` |
| 22 | 插件在侧栏的次序 | 搜索 5、截图 10、剪贴板 20、识字 40、翻译 50、语音输入 60、录制 70、窗口 80、键位 90 | 各组各自提的数 |
| 23 | 系统服务菜单的属性表 | `Config/App-Info.plist` 由 F03 建空表并接上，T26 只填 `NSServices`；处理者在登记的 `launch` 里设 | T26 改 `App.xcconfig` 与 `AppDelegate.swift` |
| 24 | 语音识别的用途说明与权限分支 | F03 加 `INFOPLIST_KEY_NSSpeechRecognitionUsageDescription`，F08 补 `SystemPermissions` | T31 改这两个文件 |
| 25 | 搜索条目的类型名 | 契约里叫 `SearchResult`；App 的 `SearchItem` 留到 F11 删 | search.md 的契约 `SearchItem` |
| 26 | 别人面板里的固定按钮（识字窗、听写结果里的「翻译」） | 在 `.resultPanel` 取到的动作里按编号找 `translate.text`，找不到就没有这个按钮 | 识字、听写「取第一个接受文字的动作」（会取到「钉住」） |
| 27 | 听写的「按键方式」 | `Look.TriggerPicker(action:)`，改的是快捷键绑定的 `hold` | 听写自己的偏好项 |
| 28 | 按类量数据大小 | `DataVault.usage(of:) -> [DataClass: Int]` | `bytes(of:)` 的同名重载 |

「全部快捷键」设计（草稿，在另一棵工作树，本次没有改它）向框架提的十项，对到本文如下；它定稿时照右列改名。为免与本文的框架卡编号混淆，左列写作「键 1」至「键 10」。

| 它的编号 | 它要的 | 本文 |
|---|---|---|
| 键 1 | 键帽文字做成服务目标 `KeyText` | E8：放契约 `Contracts/KeyCombo+Text.swift`，不另建目标（F01）。它的 `Keystroke`（一次按键的值类型）不在契约里，留在它自己的 `KeyDirectory` |
| 键 2、3、4 | `SystemKeys`、`MenuKeys`、`KeyDirectory` | 只有它用，留在它自己的服务目标里，不在本轮 |
| 键 5 | 重新核对 | E9：`HotkeyCenter.recheck()`，已注册成功的不注销（F09） |
| 键 6 | `host.reveal`、`RevealTarget` | E6：同名采用，目标多了功能页锚点、服务页等几种（F06） |
| 键 7 | `optionalPermissions` | E8（F01、F06） |
| 键 8 | 面板外壳 | E12：`Look.FloatingPanel`（F02） |
| 键 9 | `host.keyPause` 单独一把钥匙 | E6：并进 `.shortcuts` 的 `pauseGlobalKeys()`（F09） |
| 键 10 | 登记 | F03：插件头与类别已留；目标由它自己一次加入 |

该规格已定稿并照此对齐。

对到它的任务卡：K04（重新核对）、K06（设置定位）、K07（可选权限）、K08（面板外壳）由本文的 F09、F06、F01 与 F06、F02 覆盖，定稿时取消；K11 只留面板自己的部分，暂停全局键用 `.shortcuts`；K01 只剩 `Keystroke`。那棵工作树本次没有改。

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
| `App/Composition/Registration.swift` | E7 的六个新字段（`settings`、`beforeEnable`、`maintenance`、`launch`、`pages`、`searchSources`） |
| `App/Composition/Composition.swift`、`App/Shell/AppDelegate.swift` | 把 `shell`、`focus`、提示窗的开法留成登记闭包取得到的属性；启动完成时由 `AppDelegate` 调一次，依次执行各登记的 `launch`；设置窗的页面与搜索面板的来源改成「固定的几项 + 各登记的 `pages`、`searchSources`」；两个跨登记文件的接点（见下） |
| `App/Shell/Categories.swift` | `shortcuts` 归「查找」 |
| `Config/App.xcconfig`、`Config/App-Info.plist` | 语音识别的用途说明；`INFOPLIST_FILE = Config/App-Info.plist` 与一个空属性表（与自动生成的合并，已实测） |

| 目标 | 目录 | 依赖（`Contracts` 之外） | 登记文件 | 归谁 |
|---|---|---|---|---|
| `SearchCommon`、`SearchApps`、`SearchFiles`、`SearchIndex` | `Plugins/Search/{Common,Apps,Files,Index}` | `Look`；后三个另加 `SearchCommon` | `Search/{Apps,Files,Index}` | 搜索组 |
| `ClipboardHistory` | `Plugins/Clipboard/History` | `Look` | `Clipboard/History` | 剪贴板组 |
| `OCRCommon`、`OCRVision`、`OCRQuickCopy`、`OCRExternal` | `Plugins/OCR/{Common,Vision,QuickCopy,External}` | Vision、QuickCopy：`OCRCommon`、`Selection`、`Look`；External：`OCRCommon`、`ExternalRequests`、`Providers` | `OCR/{Vision,QuickCopy,OCRExternal}` | 识字组 |
| `TranslateCommon`、`TranslatePanel`、`TranslateSystem`、`TranslateModel`、`TranslateAPI`、`TranslateDeepL`、`TranslateYoudao` | `Plugins/Translate/{Common,Panel,System,Model,API,DeepL,Youdao}` | Panel：`TranslateCommon`、`Look`、`Selection`；System：`TranslateCommon`、`Look`；Model、API：`TranslateCommon`、`ExternalRequests`、`Providers`；其余：`TranslateCommon` | `Translate/{Panel,System,Model,API,Vendors}` | 翻译组 |
| `SpeechCommon`、`SpeechDictation`、`SpeechInsert`、`SpeechExternal` | `Plugins/Speech/{Common,Dictation,Insert,External}` | Dictation：`SpeechCommon`、`MicrophoneAccess`、`Look`；Insert：`SpeechCommon`；External：`SpeechCommon`、`ExternalRequests`、`Providers` | `Speech/{Dictation,Insert,SpeechExternal}` | 语音组 |
| `LiveCapture` | `Services/LiveCapture` | `Look`、`StillCapture`、`MicrophoneAccess` | `LiveCapture` | 录制组 |
| `CaptureCommon`、`CaptureScroll` | `Plugins/Capture/{Common,Scroll}` | `Look`；Scroll 另加 `LiveCapture`、`CaptureCommon`。`CaptureEditor` 那一行加 `CaptureCommon` | `Capture/Scroll` | 录制组 |
| `RecordCommon`、`RecordVideo`、`RecordGIF` | `Plugins/Record/{Common,Video,GIF}` | `LiveCapture`、`Look`；后两个另加 `RecordCommon` | `Record/{Common,Video,GIF}`（`Common` 登记公共部分 `record.controls`） | 录制组 |
| `WindowsLayout` | `Plugins/Windows/Layout` | `Look` | `Windows/Layout` | 窗口组 |
| `ActivityLedger`、`LoginItem` | `Core/ActivityLedger`、`Services/LoginItem` | — | — | 宿主组 |
| `Providers` | `Services/Providers` | `ExternalRequests` | `Providers` | T14 的服务部分 |
| 测试目标 | `Tests/<目标>Tests`，另有 `OCRTestSupport`、`TranslateTestSupport`、`OCRFlowTests`、`SearchFlowTests` | 各自的目标 | — | 同各目标 |

- 组件的那一行必须写成一行 `component("模块", path: …, services: […])`，依赖检查按行匹配。
- **跨登记文件共用的对象**放在 `Composition` 上，登记闭包调用时才读，所以与登记的先后无关。F03 留两个，默认值就是现在的行为：

  | 属性 | 默认 | 谁写 | 谁读 |
  |---|---|---|---|
  | `serviceDirectory: any ServiceDirectory` | `NoServices()`（经 `ServiceRelay` 转发） | `External+Registration.swift`，写成 `app.providers.source` | 同一个文件给 `ExternalCenter` 的目录 `app.serviceRelay`，转发到它 |
  | `liveOccupancy: () -> ActionError?` | `{ nil }` | `LiveCapture+Registration.swift`（T12） | `Selection+Registration.swift` 给 `SelectionCenter(…liveSession:)` 传 `{ app.liveOccupancy() }` |

- **一把钥匙的工厂里要领另一把**（宿主实现之间互相要用，例如文件面板要定位设置、设置定位要权限）：用 `CapabilityRegistry.service(_:for:)`（F04 加，只供装配处用，不查清单，记在同一个 Owner 名下）。写法：

  ```swift
  app.capabilities.register(.files) { owner in
      SystemFiles(owner: owner, reveal: app.capabilities.service(.reveal, for: owner))
  }
  ```

  组件拿不到 `CapabilityRegistry`，所以这条路绕不开清单。
- T05、T11、T13 的目标（`WorkBudget`、`ResourcePressure`、`MicrophoneAccess`、`ExternalRequests`、`RequestReview`）与登记（`.workload`、`.microphone`、`.external`）以它们的卡为准。F03 在三者合入之后做；有哪个还没合入，F03 先给它放同名占位，合入时主会话用它的源文件替换占位，`Package.swift` 那几行不变。
- T07 的三个检查目标（`StageCheck`、`StageCheckTool`、`ReleaseMatrix`）不进库产品、没人依赖，由 T07 自己一次加入；「全部快捷键」的目标等它的设计定稿后由该组一次加入；第三次是 U21 给 `RequestReview`、`ToolkitTestSupport` 加 `Look`。这是 F03 之后仅有的三次 `Package.swift` 改动。
- 去掉一个组件的做法不变：删目录、删它的登记文件与 `Plugins.swift` 里的名字、删 `Package.swift` 里的行。

### 每个目录归谁

| 目录 | 归谁 | 别人能不能改 |
|---|---|---|
| `Sources/Core/Contracts/` | F01 | 不能。要加字段报给主会话，攒成下一张契约卡 |
| `Sources/Core/{CommandRouting,PluginRuntime,CapabilityAccess}/` | F04、F05（`DataVault.swift`） | 不能 |
| `Sources/Core/Hotkeys/`、`App/ShortcutSettings/` | F09；之后归「全部快捷键」那组 | 不能 |
| `Sources/Shared/Look/` | F02、F11（`SearchParts.swift`）；T14 设置页可加新文件 `Forms.swift`；U21（[外观与主题](../../interface/theme.md)）在 F06、F11 之后改一次已有文件 | 只许加新文件，不改已有文件。要新颜色由框架卡加进用途表，每套主题一起补 |
| `Sources/Services/Selection/`、`Plugins/Capture/Shot/`、`App/Composition/Selection+Registration.swift` | F12（登记文件先由 F03 改一行） | 不能 |
| `Sources/Services/StillCapture/` | F09 加 `FrontWindow.swift`；T12 改 `ScreenTargets.swift` | 各改各的文件 |
| `Sources/TestSupport/` | 每张框架卡、每个服务卡加自己的新文件 | 不改别人的文件；`Bench.swift` 只由 F01 动 |
| `Sources/Plugins/<插件>/`、`Tests/<插件…>/`、`App/Composition/<插件>/` | 该插件组 | 不能 |
| `App/Settings/`、`App/PluginCenter/` | F06 → T06（权限与数据页、`readOccupying`）→ U22 与 U24 → U23 → T08（首次打开） | 按这个次序串行；U22 只建新文件，可与 U24 并行 |
| `App/Appearance/`、`App/Settings/General/` | U22、U23；之后 `General/` 归 T08 | 不能 |
| `App/Shell/StatusMenu.swift`、`FailureNotice.swift` | F10 → 补卡「菜单栏活动状态」→ T08 | 按这个次序串行 |
| `App/Shell/Search/` | F11 → U24 → T08（常用项排前、固定）→ T09（内容态、拖入）；T07 的路标随时 | 按这个次序串行 |
| `App/Shell/System/` | F06、F07、F08、F09 各加自己的新文件；`SystemPermissions.swift` 只归 F08 | 各改各的文件 |
| `App/{ActivityInspector,FavoriteCommands,Onboarding,ContentIntake,ProviderSettings}/` | 宿主组各卡 | 不能 |
| `App/SelectedTextService/`、`Config/App-Info.plist` | T26 | 不能 |

`Composition.swift` 的改动次序：F03（上表）→ F04、F05、F06、F09、F10、F11 各加不超过五行接线，由主会话按卡号顺序合入 → U22（不超过三行，`Plugins.swift` 的登记清单加一个名字）→ T08（首次打开的接线）。宿主其余各卡（T06、T09、T14）与全部插件卡都不改它：页面、搜索来源、服务都写在自己的登记文件里。

## 7. 框架卡与开工批次

| 卡 | 做什么 | 主要文件 | 依赖 |
|---|---|---|---|
| [F01](../tasks/F01-contracts.md) | 契约增补与宿主能力的替身 | `Core/Contracts/`、`TestSupport/` | T05 |
| [F02](../tasks/F02-look.md) | 外观基础件与不上屏排版 | `Shared/Look/`、`TestSupport/Offscreen.swift` | 无 |
| [F03](../tasks/F03-scaffold.md) | 目标、占位与登记骨架 | `Package.swift`、`App/Composition/`、`Config/` | F01；T05、T11、T13 |
| [F04](../tasks/F04-routing.md) | 入口面、公共部分、后台恢复、活动与搜索的路由 | `CommandRouter.swift`、`PluginRuntime.swift`、`CapabilityRegistry.swift`、`App/Shell/ResumeDriver.swift` | F01、F03 |
| [F05](../tasks/F05-data.md) | 数据目录、分类与关着时的维护 | `DataVault.swift`、`App/Shell/System/SystemDataFolder.swift` | F01、F03 |
| [F06](../tasks/F06-settings.md) | 设置区、唯一的开启入口与开启前确认、设置定位、公共部分与可选权限在功能页的显示、键帽与按键方式的提供者 | `App/Settings/`、`App/PluginCenter/` | F01、F02、F03、F04、F05、F07、F08、F09 |
| [F07](../tasks/F07-dialogs.md) | 询问、结果提示、文件面板 | `App/Shell/System/` 三个新文件 | F01、F02、F03 |
| [F08](../tasks/F08-permissions.md) | 按需权限与语音识别分支 | `SystemPermissions.swift`、`PermissionGateway.swift` | F01、F03、T11 |
| [F09](../tasks/F09-hotkeys.md) | 快捷键扩展与目标窗口 | `HotkeyCenter.swift`、`App/ShortcutSettings/`、`FrontWindow.swift` | F01、F02、F03 |
| [F10](../tasks/F10-menu.md) | 菜单与失败提示按声明生成 | `StatusMenu.swift`、`FailureNotice.swift` | F01、F04、F09（菜单打开时取前台窗口） |
| [F11](../tasks/F11-search.md) | 搜索来源落地与面板扩展 | `App/Shell/Search/`、`Look/SearchParts.swift` | F01、F04、F09（面板打开时取前台窗口） |
| [F12](../tasks/F12-selection-accessory.md) | 选区附属卡 | `Services/Selection/`、`Plugins/Capture/Shot/`、`Selection+Registration.swift` | F01、F03 |
| [F13](../tasks/F13-gaps.md) | 框架补缺：各团队做到一半提出的契约字段与接线 | 见卡；`Contracts` 只加字段 | F04、F06、F10、F11 |
| [F14](../tasks/F14-outdated-content.md) | 来源改过再关也算改过，识字与译文随之作废 | `Contracts/Content.swift`；第二步 `Plugins/OCR/`、`Plugins/Translate/` | F01；第二步 T23、T26 |
| [F16](../tasks/F16-gaps-2.md) | 框架补缺第二批：提示与询问的样子、提示按钮的焦点、选图带文件名、图片上限；只加字段，各组的收尾卡来用 | 见卡 | F13、F15、U21、T06、T42、T43 |
| [F17](../tasks/F17-availability-by-entry.md) | 可用性按入口分开答；持续动作开始后不占提示按钮的焦点 | 见卡 | F16、T46、T48 |

```mermaid
flowchart LR
    F01 --> F03
    F02 --> F06 & F07 & F09
    F03 --> F04 & F05 & F07 & F08 & F09 & F12
    F04 & F05 & F07 & F08 & F09 --> F06
    F04 & F09 --> F10 & F11
    F06 & F10 & F11 --> F13
```

批 2 里的次序：F04、F05、F07、F08、F09、F12 同时做，它们合入后做 F06。F06 等它们，是因为它要真的造出 `SettingsContext`（数据目录、询问、权限、键），并把维护的「先等结束」接进开启入口；别的卡不等 F06，测试用 F01 的替身造上下文。三处原来说不清归谁的，定下来：

- 快捷键页的页内定位与预检面板，F09 在快捷键页自己的模型上做成两个方法（滚到并标出某个动作、打开某个组件的预检面板），F06 的设置定位调它们。F09 因此不等 F06。
- 清除缓存后「按原来的开关重新开启」不存在了，改成只停实例（E5），归 F04 的 `stop(_:)` 与 F06 的清除流程。
- `RevealTarget.permission` 的跳转整个算 F06；F08 只提供说明窗、请求与 `PermissionGate`。

**批次**（同一批里的卡可以同时做；括号里是它等的框架卡）。各卡的依赖以这张表为准；[任务索引](../tasks/README.md)里指到这里，三十张插件卡卡头的「依赖」行只写了插件之间的次序，不再逐张补框架卡。

| 批 | 框架卡 | 这时可以开工的插件卡 |
|---|---|---|
| 0 | F01、F02 | 无（只可以写设计与测试样本） |
| 1 | F03 | F03 合入即可：各卡里不碰框架的纯逻辑——T19 的 `Names`；T22 的存储、采样、面板模型（第 1 至 3 步）；T23 的 `OCRCommon` 纯函数；T26 的 `TranslateCommon`；T31 的 `SpeechCommon` 与状态机；T12 的契约文件与 `FakeLiveCapture`；T34 的 `ClipWriter`；T35 的 `GIFWriter`；T18 的 `Stitcher`；T36 的几何与执行器；T06 的 `ActivityLedger`；T08 的 `LoginItem`；T07；T14 服务部分（等 T13，设计见 [providers.md](providers.md)） |
| 2 | F04、F05、F07、F08、F09、F12，然后 F06 | T19 整卡（F06、F07，面板部分等 F11）；T20（T19 的 `Names`；F06，面板部分等 F11）；T22 其余（F04、F05、F06、F07；面板的外观件等 F11）；T23（T05；F04、F06、F07）；T26（F04、F06）；T31（T11；F04、F06、F08、F09）；T12（F07）；T36（F04、F06、F07、F08、F09）；T06（F04、F05，页面接入等 F06）；T14 设置页（F06） |
| 3 | F10、F11 | T21（T20、T05；F04、F05）；T24（T23；F07）；T25（T23、T13、T14）；T27（T26）；T28、T29（T26、T13、T14）；T32（T31）；T33（T31、T13、T14）；T34（T12；F04、F05、F06、F07）；T18（T12；F04、F05、F07）；T37（T36）；补卡「菜单栏活动状态」（F10）；T08（F06、F10、F11）；T36 的子菜单验收（F10） |
| 4 | — | T30（T29）；T35（T34）；T38（T36、T37）；窗口布局面板（T36、T37：两张卡改同一批文件，面板排后）；T09（T08；F11、F07）；补卡「选区内识字与翻译结果」（T23、T26、T27；F12）；`OCRFlowTests`、`SearchFlowTests` |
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
| `.control(.pause)` 在已暂停时改发 `.resume` | 是对已有角色的补充说明，只有录制的公共部分用到 | 发现歧义时改成给公共部分的动作另加一个布尔字段 |
| 设置区用宿主租约领用能力 | 租约的组件是 `.host`：按组件记用量的服务（外接请求、后台作业）会把设置区的用量记到宿主名下 | 设置区只读设备列表、服务目录这类东西，用量为零；F06 的测试断言 `close()` 之后账上为零、凭旧门面再调抛 `.disabled`。真有设置区要发请求时再给租约加一个「代表谁」的字段 |
| 辅助功能授权变化的通知 | 已监听，真机没测 | 只在请求结束与回到前台时重查，窗口吸附会晚一步发现已授权 |
| 提示的摆放位置、停留时长 | 界面规格只给了编辑窗内的结果提示 | F07 先照编辑窗的样子做，位置三种够各组用；规格补了再改，只动宿主实现 |
| 前台窗口的判定（菜单栏菜单打开时前台应用是否不变） | 要真机 | 菜单改在 `menuNeedsUpdate` 之前的鼠标按下时取 |
| resume 动作被路由按副作用拦下 | 规则是新加的，只对了现有四个 resume 动作的清单（都不带被拦的副作用） | 以后有组件确实要在恢复时采集，再单独议，不放宽这条 |
| 维护与开启互斥靠「先取消再等」 | 维护闭包不响应取消时开启会被拖住 | F05 给等待设 5 秒上限，超时则这一次不开启，开关不动并提示「正在清理到期内容，稍后再开」；剪贴板的清理每批之间查取消 |
| 「全部快捷键」设计里的名字与本文不同（`KeyText` 是服务目标、`host.keyPause` 是单独的钥匙） | 那份设计在另一棵工作树，本次没有改它 | 它定稿时照本文改：显示文字在契约里，暂停全局键是 `.shortcuts` 的一个方法，`RevealTarget` 用本文的 |

## 附录 A 契约声明原文（F01 照抄）

F01 已落地，以后以源码为准。公开声明与这里一字不差；有三处函数体按复查改过：`Owner.revoke()` 每个回调执行前再看凭据是否有效，`Ledger.retryCleanup(of:)` 重试后发 `changes`，`Catalog` 把同一个保留入口合成一条冲突。

下面是 `Sources/Core/Contracts/` 在 F01 之后的全部增补，从编译通过的副本里原样取出（核实方法见开头的表）。新文件给全文，已有文件给差异。F01 只需再写替身与测试。

### A.1 新文件

`Contracts/Activity.swift`

```swift
/// 组件正在做的一件后台的事：常驻监听、后台作业，或被系统暂缓的作业。菜单、功能页、「正在运行」页据此显示。
public struct Activity: Sendable, Identifiable, Equatable {
    public enum State: Sendable, Equatable {
        case running, listening
        /// 用户按的暂停。
        case paused
        /// 系统暂缓，原因就是 `WorkJob.state` 给的那个。
        case deferred(DeferralReason)
        /// 需要用户处理，附一句原因。
        case attention(String)
    }
    /// 组件内唯一且稳定。
    public var id: String
    public var title: String, symbol: String
    /// 「3 个目录」「3 / 8 段」「复制时」。
    public var detail: String?
    public var fraction: Double?
    public var state: State
    /// 本组件的一个动作：暂停、继续或取消。nil 表示只能关组件。
    public var control: ActionID?
    public init(id: String, title: String, symbol: String, detail: String? = nil, fraction: Double? = nil,
                state: State, control: ActionID? = nil) {
        self.id = id; self.title = title; self.symbol = symbol
        self.detail = detail; self.fraction = fraction; self.state = state; self.control = control
    }
}

/// 会话的计时。只在开始、暂停、继续、收尾时各报一次，显示方按时钟自己算，不靠每秒 `report`。
public struct SessionClock: Sendable, Equatable {
    /// 已经累计的时长，不含正在走的这一段。
    public var elapsed: Duration
    /// 这一段从什么时候开始走；暂停或已收尾时为 nil。
    public var runningSince: ContinuousClock.Instant?
    public init(elapsed: Duration = .zero, runningSince: ContinuousClock.Instant? = nil) {
        self.elapsed = elapsed; self.runningSince = runningSince
    }
}
```

`Contracts/HostDialogs.swift`

```swift
import CoreGraphics

/// 一次询问：一句话、可带说明行与一个单选，至多三个按钮。
public struct Question: Sendable {
    public struct Row: Sendable {
        public var symbol: String, title: String, text: String
        public init(symbol: String, title: String, text: String) { self.symbol = symbol; self.title = title; self.text = text }
    }
    public struct Option: Sendable {
        public var id: String, title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }
    public struct Choice: Sendable {
        public var label: String, options: [Option], selected: String
        public init(label: String, options: [Option], selected: String) { self.label = label; self.options = options; self.selected = selected }
    }
    public struct Button: Sendable {
        public enum Role: Sendable { case primary, normal, destructive, cancel }
        public var id: String, title: String, role: Role
        public init(id: String, title: String, role: Role = .normal) { self.id = id; self.title = title; self.role = role }
    }
    public var title: String, detail: String?
    /// 说明式的确认（「从现在起记录复制的内容？」）用得到这两项。
    public var rows: [Row], choice: Choice?
    /// 至多三个，恰好一个 `.cancel`。
    public var buttons: [Button]
    public init(title: String, detail: String? = nil, rows: [Row] = [], choice: Choice? = nil, buttons: [Button]) {
        self.title = title; self.detail = detail; self.rows = rows; self.choice = choice; self.buttons = buttons
    }
}
public struct Answer: Sendable, Equatable {
    /// 按下的按钮的 `id`。
    public var button: String
    /// 有单选时是选中的那一项的 `id`。
    public var choice: String?
    public init(button: String, choice: String? = nil) { self.button = button; self.choice = choice }
}
/// 能力 `.prompts`。
@MainActor public protocol Prompts: AnyObject {
    /// 不阻塞。设置窗开着就贴在上面，否则居中。Task 取消或组件停用时收起，并按 `.cancel` 那个按钮返回。
    func ask(_ question: Question) async -> Answer
}

/// 不抢焦点的结果提示。
public struct Notice: Sendable {
    public enum Tone: Sendable { case done, plain, warning }
    public enum Place: Sendable {
        case pointer
        /// 贴着这个矩形。CG 全局坐标（左上为原点、逻辑点），与 `CGWindowList`、辅助功能一致；换算由实现做。
        case near(CGRect)
    }
    public var title: String, detail: String?
    public var tone: Tone, place: Place
    /// 至多一个按钮。
    public var button: String?
    /// false：约 4 秒后自己收起。
    public var stays: Bool
    /// 同一个 key 的新提示顶掉旧的；也凭它 `dismiss`。
    public var key: String?
    public init(title: String, detail: String? = nil, tone: Tone = .plain, place: Place = .pointer,
                button: String? = nil, stays: Bool = false, key: String? = nil) {
        self.title = title; self.detail = detail; self.tone = tone; self.place = place
        self.button = button; self.stays = stays; self.key = key
    }
}
/// 能力 `.notices`。
@MainActor public protocol Notices: AnyObject {
    /// 不激活、不收键盘，旁白念一次。弹完不用管：不常驻的到时自己收起，同 `key` 的新提示顶掉旧的，组件停用时全部收起。
    func show(_ notice: Notice, onButton: (@MainActor () -> Void)?)
    /// 收起本组件这个 `key` 的提示；没有就什么也不做。
    func dismiss(key: String)
}

extension Capability where Service == any Prompts { public static var prompts: Self { Self("host.prompts") } }
extension Capability where Service == any Notices { public static var notices: Self { Self("host.notices") } }
```

`Contracts/HostPlaces.swift`

```swift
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
    case running, general
}
/// 能力 `.reveal`。
@MainActor public protocol Revealing: AnyObject { func reveal(_ target: RevealTarget) }

extension Capability where Service == any DataFolder { public static var dataFolder: Self { Self("host.dataFolder") } }
extension Capability where Service == any FileAccess { public static var files: Self { Self("host.files") } }
extension Capability where Service == any Revealing { public static var reveal: Self { Self("host.reveal") } }
```

`Contracts/HostKeys.swift`

```swift
/// 能力 `.shortcuts`。只读、暂停，不能绑：改键仍只在「设置 → 快捷键」一处（CTL-02）。
@MainActor public protocol Shortcuts: AnyObject {
    var changes: ChangeSignal { get }
    /// 现在按下就有用的全局键；没绑、组件关闭、冲突、所属组件的全局键被暂停时为 nil。任何动作都可以问。
    /// 录键与 `pauseGlobalKeys()` 期间只是暂时撤下，照常返回。
    func combo(for action: ActionID) -> KeyCombo?
    /// 本组件的全局键是否被用户整体暂停（窗口布局的「快捷键」开关）。存盘，重启后仍在。
    var isOwnPaused: Bool { get set }
    /// 领一个占用：期间本应用的全局键全部撤下，凭据结束即恢复，组件停用时自动结束。与快捷键页录键走同一条路，可叠加。
    func pauseGlobalKeys() -> Subscription
}
/// 能力 `.permissions`。只放行本组件清单 `permissions` 里写了用途的权限。
@MainActor public protocol PermissionGate: AnyObject {
    /// 请求结束、本应用回到前台时发出。
    var changes: ChangeSignal { get }
    func isGranted(_ permission: Permission) -> Bool
    /// 为真而 `isGranted` 为假，即问过仍没给。
    func wasAsked(_ permission: Permission) -> Bool
    /// 用清单里写的用途说明，走宿主同一套说明窗与系统请求。清单 `permissions` 里没有的权限抛 `.notAccepted`。
    /// Task 取消或组件停用时立即抛 `.cancelled`，不等系统的弹窗（它收不掉），迟到的答复丢弃。
    /// 返回 false 即用户刚在说明窗或系统窗里答过：调用方随后结束时抛 `.failed(.told, …)` 或 `.cancelled`，
    /// 不要抛 `.needsPermission`，否则宿主会再弹一次。
    func request(_ permission: Permission) async throws(ActionError) -> Bool
}

extension Capability where Service == any Shortcuts { public static var shortcuts: Self { Self("host.shortcuts") } }
extension Capability where Service == any PermissionGate { public static var permissions: Self { Self("host.permissions") } }
```

`Contracts/Settings.swift`

```swift
import Foundation

/// 设置区、开启前确认、关着时的维护拿到的全部外界。不是组件实例，也不会创建实例（MOD-01、MOD-03）。
/// 由宿主按**这个组件的编号**造好各项再交进来；组件关着时照样可用。
@MainActor public final class SettingsContext {
    public let component: ComponentID
    /// 本组件的偏好，可读写。
    public let preferences: any Preferences
    /// 开关、活实例、会话变化，或 `deliver` 送来了新参数。绑定看 `shortcuts.changes`，授权看 `permissions.changes`。
    public let changes = ChangeSignal()
    public let prompts: any Prompts, reveal: any Revealing
    /// 按本组件的清单放行权限、按本组件暂停全局键，不是宿主自己的那一份。
    public let permissions: any PermissionGate, shortcuts: any Shortcuts

    private let center: any CommandCenter, host: any ComponentHost
    private let existingFolder: (DataClass) -> URL?
    private let services: ComponentContext
    private let onClose: @MainActor () -> Void
    private var argument: String?
    private var subscription: Subscription?

    /// - Parameters:
    ///   - folder: 这一类的数据目录；不存在返回 nil，不创建。
    ///   - services: 用宿主租约（`Ledger.hostLease()`）和本组件的清单造的上下文，`service(_:)` 从它领。
    ///   - onClose: `close()` 时调用一次，宿主在里面结束租约。
    public init(component: ComponentID, preferences: any Preferences, prompts: any Prompts, reveal: any Revealing,
                permissions: any PermissionGate, shortcuts: any Shortcuts,
                center: any CommandCenter, host: any ComponentHost,
                folder: @escaping (DataClass) -> URL?, services: ComponentContext,
                onClose: @escaping @MainActor () -> Void = {}) {
        self.component = component; self.preferences = preferences; self.prompts = prompts; self.reveal = reveal
        self.permissions = permissions; self.shortcuts = shortcuts
        self.center = center; self.host = host
        existingFolder = folder; self.services = services; self.onClose = onClose
        subscription = center.changes.observe { [weak self] in self?.changes.send() }
    }

    /// 现在能不能用：开关开着，且不在停止、释放失败或恢复模式里。
    public var isEnabled: Bool { host.admission(of: component) == nil }
    /// 只取已有的，不创建。
    public func liveInstance() -> (any Component)? { host.liveInstance(of: component) }
    /// 不存在返回 nil，不创建。
    public func folder(_ kind: DataClass) -> URL? { existingFolder(kind) }

    /// `RevealTarget.feature(…, argument:)` 带来的参数，取一次即清。
    public func takeArgument() -> String? { defer { argument = nil }; return argument }
    /// 宿主送来新参数（设置窗已开着时也可以再送）；随即发 `changes`。
    public func deliver(_ argument: String?) { self.argument = argument; changes.send() }

    /// 领用本组件清单里声明过的共享能力（麦克风设备、服务目录、实时采集的设置）。记在宿主租约名下，`close()` 后再用抛 `.disabled`。
    /// 按组件区分的五把（偏好、数据目录、权限、快捷键、交接）不从这里领，一律抛 `.missing`：用上面的属性与 `perform`。
    public func service<S>(_ key: Capability<S>) throws(ActionError) -> S {
        if Self.perComponent.contains(key.id) { throw .missing(key.id) }
        return try services.service(key)
    }
    private static let perComponent: Set<CapabilityID> = [
        Capability.preferences.id, Capability.dataFolder.id, Capability.permissions.id, Capability.shortcuts.id, Capability.handoff.id,
    ]

    /// 以 `.settings` 入口发起**本组件**的动作并等到终态；别的组件的动作抛 `.notAccepted`。失败原样抛回，宿主不另弹提示。
    @discardableResult public func perform(_ action: ActionID, input: Content = .empty) async throws(ActionError) -> Content {
        guard center.catalog.owner(of: action) == component else { throw .notAccepted }
        return try await center.start(Invocation(action: action, source: .settings, input: input)).value.get()
    }

    /// 页面不可见、设置窗关闭、确认或维护结束时由宿主调用：退订并结束租约。可重复调用。
    public func close() {
        guard subscription != nil else { return }
        subscription = nil
        onClose()
    }
}
```

`Contracts/SearchSource.swift`（之后只加过字段，如 `SearchResult.Action` 末位的 `progressTitle: String? = nil`；全部以源码为准）

```swift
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
        public var effect: Effect
        public init(id: String, title: String, symbol: String, key: KeyCombo? = nil, failureTitle: String? = nil, effect: Effect) {
            self.id = id; self.title = title; self.symbol = symbol; self.key = key; self.failureTitle = failureTitle; self.effect = effect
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
```

`Contracts/KeyCombo+Text.swift`：把 `App/Shell/KeyComboText.swift` 整个文件搬过来，去掉 `import Contracts`，给 `displayText`、`spokenText`、`keyText`、`searchNames`、`isNamedKey` 五个成员加 `public`，其余一字不改；App 里那个文件删除。

### A.2 已有文件的差异

```diff
--- Contracts/ChangeSignal.swift（现有）
+++ Contracts/ChangeSignal.swift（F01 之后）
@@ -21,7 +21,8 @@
 @MainActor public final class ChangeSignal {
     private struct Entry { weak var token: Subscription?; let body: @MainActor () -> Void }
     private var entries: [Entry] = []
-    public init() {}
+    /// 不碰主线程状态，所以任何地方都能造（`Ledger` 这类不在主线程隔离里的类型也能持有一个）。
+    public nonisolated init() {}
 
     public func observe(_ body: @escaping @MainActor () -> Void) -> Subscription {
         let token = Subscription()
```

```diff
--- Contracts/Identifiers.swift（现有）
+++ Contracts/Identifiers.swift（F01 之后）
@@ -39,6 +39,18 @@
     public static var service: Self { "service" }
     /// 主动拖入或粘贴（外部入口）。
     public static var intake: Self { "intake" }
+    /// 组件自己的结果窗或面板：识字校对窗、翻译面板、听写结果、录制结果窗、长截图完成窗、历史面板。
+    public static var resultPanel: Self { "resultPanel" }
+    /// 组件之间不带界面的调用（截图翻译先取识别行）。
+    public static var pipeline: Self { "pipeline" }
+    /// 设置区发起。只有宿主能用。
+    public static var settings: Self { "settings" }
+    /// 启动后、开启后的后台恢复。只有宿主能用。
+    public static var resume: Self { "resume" }
+    /// 上面全部常量。清单 `surfaces` 只能写自己定义的入口，写了这里面的会在登记时被剔除（见 `Catalog`）。
+    public static var reserved: Set<Self> {
+        [.menu, .search, .hotkey, .selectionToolbar, .editorToolbar, .pinMenu, .service, .intake, .resultPanel, .pipeline, .settings, .resume]
+    }
 }
 extension Identifier where Tag == ScopeTag {
     public static var global: Self { "global" }
```

```diff
--- Contracts/Manifest.swift（现有）
+++ Contracts/Manifest.swift（F01 之后）
@@ -40,15 +40,36 @@
     public var settingsVersion: Int
     /// 组件自己的图标；空则用插件的图标。
     public var symbol: String
+    /// 只给自己用的入口面（吸附松手、准备条）。本组件凭它们经交接取动作、发起动作。只能写自己定义的入口，
+    /// 契约里已有的常量（`EntryID.reserved`）写了也会在登记时被剔除。
+    public var surfaces: [EntryID]
+    /// 插件公共部分：没有自己的开关，同插件任一普通组件开着它就可用。
+    public var isShared: Bool
+    /// 启动后、开启后由宿主以 `.resume` 入口发起的本组件动作；该动作的 `entries` 须含 `.resume`。
+    public var resume: ActionID?
+    /// 数据分类。空而 `storedData` 非空时，整个数据目录算 `.content`。
+    public var data: [DataDeclaration]
+    /// 固定按键页上各作用域的界面名；没写的退回组件标题。
+    public var scopeTitles: [ScopeID: String]
+    /// 缺了只少一部分功能的权限，不算「需要处理」。用途说明仍写在 `permissions` 里。
+    public var optionalPermissions: Set<Permission>
+    /// 本组件提供的搜索来源；非空时组件类型须遵守 `SearchProviding`。
+    public var sources: [SearchSourceDescriptor]
 
     public init(id: ComponentID, title: String, summary: String = "", enabledByDefault: Bool,
                 actions: [ActionDescriptor], optional: Set<CapabilityID> = [],
                 provides: Set<CapabilityID> = [], permissions: [Permission: String] = [:],
-                background: String? = nil, storedData: [String] = [], settingsVersion: Int = 1, symbol: String = "") {
+                background: String? = nil, storedData: [String] = [], settingsVersion: Int = 1, symbol: String = "",
+                surfaces: [EntryID] = [], isShared: Bool = false, resume: ActionID? = nil,
+                data: [DataDeclaration] = [], scopeTitles: [ScopeID: String] = [:],
+                optionalPermissions: Set<Permission> = [], sources: [SearchSourceDescriptor] = []) {
         self.id = id; self.title = title; self.summary = summary; self.enabledByDefault = enabledByDefault
         self.actions = actions; self.optional = optional; self.provides = provides
         self.permissions = permissions; self.background = background
         self.storedData = storedData; self.settingsVersion = settingsVersion; self.symbol = symbol
+        self.surfaces = surfaces; self.isShared = isShared; self.resume = resume
+        self.data = data; self.scopeTitles = scopeTitles
+        self.optionalPermissions = optionalPermissions; self.sources = sources
     }
 
     public var declaredCapabilities: Set<CapabilityID> {
@@ -87,7 +108,11 @@
         public enum Group: Sendable { case markup, other }
         public var tier: Tier, order: Int
         public var group: Group
-        public init(_ tier: Tier, _ order: Int, _ group: Group = .other) { self.tier = tier; self.order = order; self.group = group }
+        /// 只供菜单分段：同一组件的动作收进子菜单时，`section` 不同的之间画分隔线。工具栏不看它。
+        public var section: Int
+        public init(_ tier: Tier, _ order: Int, _ group: Group = .other, section: Int = 0) {
+            self.tier = tier; self.order = order; self.group = group; self.section = section
+        }
     }
 
     public var id: ActionID
@@ -124,6 +149,16 @@
     public var suggestedKey: KeyCombo?
     /// 只对界面内固定键有意义：是否列在「固定按键」页。不列出的仍会拦住全局绑定。
     public var isListed = true
+    /// 失败提示的标题；nil 用「没有完成」。
+    public var failureTitle: String?
+    /// 在某个入口里换一个叫法（交入列表的「作为原文翻译」、系统服务的「翻译所选文字」）；没写的用 `title`。
+    public var entryTitles: [EntryID: String]
+    /// 两种触发都支持时，新绑定默认按住。
+    public var prefersHold: Bool
+    /// 从选区工具栏交接给它之后选区不收场，结果以附属卡留在选区里。这样的动作须 `followsSource: true`。
+    public var staysInSelection: Bool
+    /// 开关类动作：它等于本组件某条 `Activity.control` 时，菜单里这一行打勾。暂停、取消这类不要写。
+    public var isToggle: Bool
 
     public init(id: ActionID, version: Int = 1, formerIDs: [ActionID] = [], title: String,
                 aliases: [String] = [], symbol: String = "bolt",
@@ -134,7 +169,9 @@
                 requires: Set<CapabilityID> = [], permissions: [Permission] = [],
                 onRepeat: Repeat = .startAnother, controls: Set<SessionControl> = [],
                 effects: Set<Effect> = [], placement: Placement = .init(.more, 100),
-                suggestedKey: KeyCombo? = nil) {
+                suggestedKey: KeyCombo? = nil,
+                failureTitle: String? = nil, entryTitles: [EntryID: String] = [:],
+                prefersHold: Bool = false, staysInSelection: Bool = false, isToggle: Bool = false) {
         self.id = id; self.version = version; self.formerIDs = formerIDs
         self.title = title; self.aliases = aliases; self.symbol = symbol
         self.accepts = accepts; self.produces = produces
@@ -143,6 +180,8 @@
         self.requires = requires; self.permissions = permissions
         self.onRepeat = onRepeat; self.controls = controls
         self.effects = effects; self.placement = placement; self.suggestedKey = suggestedKey
+        self.failureTitle = failureTitle; self.entryTitles = entryTitles
+        self.prefersHold = prefersHold; self.staysInSelection = staysInSelection; self.isToggle = isToggle
     }
 
     /// 界面内固定按键，例如「复制 · 截图选区 · 回车」。只展示，不经路由执行；声明的次序就是列出的次序。
@@ -162,7 +201,7 @@
         public static let control = Self(rawValue: 4)
         public static let shift = Self(rawValue: 8)
     }
-    /// 系统虚拟键码，与键盘布局无关；显示文字由 Hotkeys 换算。
+    /// 系统虚拟键码，与键盘布局无关；显示文字见 `KeyCombo+Text.swift`。
     public var keyCode: UInt16
     public var modifiers: Modifiers
     public init(_ keyCode: UInt16, _ modifiers: Modifiers = []) {
```

```diff
--- Contracts/Invocation.swift（现有）
+++ Contracts/Invocation.swift（F01 之后）
@@ -8,14 +8,17 @@
     /// 输入来自可继续修改的画布时填写；路由只对 `followsSource` 的动作保留它。
     public package(set) var version: ContentVersion?
     public let target: ScreenTarget?
+    /// 快捷键触发时由快捷键中心按绑定填：按住还是按一下。别的入口为 nil。
+    public let trigger: ActionDescriptor.Trigger?
     /// 报告阶段；停用后的报告会被丢弃。持续动作的**首次报告表示「已经开始」**：
     /// 用户确认预览、采集已在进行时才能调用，发起方收到后就会收掉选区（CAP-05）。
     public package(set) var report: @MainActor @Sendable (SessionStatus) -> Void = { _ in }
 
     public init(id: InvocationID = InvocationID(), action: ActionID, source: EntryID,
-                input: Content = .empty, version: ContentVersion? = nil, target: ScreenTarget? = nil) {
+                input: Content = .empty, version: ContentVersion? = nil, target: ScreenTarget? = nil,
+                trigger: ActionDescriptor.Trigger? = nil) {
         self.id = id; self.action = action; self.source = source
-        self.input = input; self.version = version; self.target = target
+        self.input = input; self.version = version; self.target = target; self.trigger = trigger
     }
 }
 
@@ -47,8 +50,10 @@
     public var text: String
     public var fraction: Double?
     public var paused: Bool
-    public init(_ text: String, fraction: Double? = nil, paused: Bool = false) {
-        self.text = text; self.fraction = fraction; self.paused = paused
+    /// 带计时的会话（录制、听写）在开始、暂停、继续、收尾时各报一次。
+    public var clock: SessionClock?
+    public init(_ text: String, fraction: Double? = nil, paused: Bool = false, clock: SessionClock? = nil) {
+        self.text = text; self.fraction = fraction; self.paused = paused; self.clock = clock
     }
 }
 
@@ -70,4 +75,6 @@
 }
 public enum FailureCode: String, Sendable {
     case capture, clipboard, file, diskFull, image, hotkey, release, internalError, external
+    /// 组件已经在自己的界面里交代过：功能页照记，宿主不再弹窗。
+    case told
 }
```

```diff
--- Contracts/Component.swift（现有）
+++ Contracts/Component.swift（F01 之后）
@@ -18,6 +18,10 @@
     var unsaved: [UnsavedItem] { get }
     /// 正在保持、要让用户知道的状态，如「隐藏着 3 张贴图」。须立即返回、无副作用；没有就不报，不报数量为 0 的。
     var holdings: [Holding] { get }
+    /// 正在做的后台的事。须立即返回、无副作用；变了照 `holdings` 的做法调 `handoff.changes.send()`。
+    var activities: [Activity] { get }
+    /// 清单写了 `resume` 时，宿主在发起它之前先问。只读偏好与目录，不创建实例；为假就不恢复。
+    static func wantsResume(_ probe: ResumeProbe) -> Bool
     /// 此时用户已全部确认、入口已撤销、在途调用已取消（不响应取消的可能仍未返回）。关窗、撤监听、
     /// 取消并等待自己的 Task、显式释放全部引用。返回后本组件在账本上必须为零。
     /// 超过宽限、抛错或账上有余都显示「释放失败」，重试时会在同一实例上再次调用，因此必须可重入；
@@ -29,16 +33,31 @@
     public func control(_ control: SessionControl, session: InvocationID) {}
     public var unsaved: [UnsavedItem] { [] }
     public var holdings: [Holding] { [] }
+    public var activities: [Activity] { [] }
+    public static func wantsResume(_ probe: ResumeProbe) -> Bool { true }
 }
 
+/// `wantsResume` 能看到的东西。
+@MainActor public struct ResumeProbe {
+    public let preferences: any Preferences
+    /// 这一类的数据目录；不存在返回 nil，不创建。
+    public let folder: (DataClass) -> URL?
+    public init(preferences: any Preferences, folder: @escaping (DataClass) -> URL?) { self.preferences = preferences; self.folder = folder }
+}
+
 /// 组件正在保持的一种状态，菜单栏一行一个，点了就执行 `action`。
 public struct Holding: Equatable, Sendable {
     public var title: String, symbol: String
     public var count: Int
     /// 本组件自己的动作，须能从菜单发起。
     public var action: ActionID
-    public init(title: String, symbol: String, count: Int, action: ActionID) {
+    /// 状态文字，如「正在记录」「1 张隐藏」。有它时 `count` 可以传 0，0 不画徽章。
+    public var detail: String?
+    /// 排在 `action` 之后的其他动作，同样是本组件自己的。
+    public var more: [ActionID]
+    public init(title: String, symbol: String, count: Int, action: ActionID, detail: String? = nil, more: [ActionID] = []) {
         self.title = title; self.symbol = symbol; self.count = count; self.action = action
+        self.detail = detail; self.more = more
     }
 }
 
```

```diff
--- Contracts/Hosting.swift（现有）
+++ Contracts/Hosting.swift（F01 之后）
@@ -1,3 +1,5 @@
+import Foundation
+
 /// 路由看到的插件运行时。PluginRuntime 实现，测试可替换。
 @MainActor public protocol ComponentHost: AnyObject {
     var changes: ChangeSignal { get }
@@ -7,7 +9,12 @@
     func liveInstance(of component: ComponentID) -> (any Component)?
     /// 取得实例与本次启用的身份，必要时创建。同步执行，不会并发创建两份。
     func activate(_ component: ComponentID) throws(ActionError) -> (any Component, Owner)
+    /// 组件的类型，供路由调用静态方法（`wantsResume`、`lift`）；不创建实例。
+    func type(of component: ComponentID) -> (any Component.Type)?
 }
+extension ComponentHost {
+    public func type(of component: ComponentID) -> (any Component.Type)? { nil }
+}
 
 /// 所有入口（菜单、搜索、快捷键、拖入、选词）看到的命令中心。CommandRouter 实现。
 @MainActor public protocol CommandCenter: AnyObject {
@@ -29,7 +36,22 @@
     func cancel(_ session: InvocationID)
     /// 各组件正在保持的状态，按目录次序。只问已存在的实例，不创建。
     var holdings: [Holding] { get }
+    /// 各组件正在做的后台的事，按目录次序。只问已存在的实例，不创建。
+    var activities: [(component: ComponentID, activity: Activity)] { get }
+    /// 已开启组件的搜索来源，只读清单。
+    var searchSources: [(component: ComponentID, source: SearchSourceDescriptor)] { get }
+    /// 向一个来源查询，首次查询才创建实例。组件停用后到达的批次不会送到 `update`。来源不存在或组件不可用返回 nil。
+    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>?
+    /// 转给这个来源的 `SearchProviding.lift`，不创建实例。
+    func liftSearch(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)?
+    /// 面板收起。只通知已有实例的来源。
+    func searchEnded(_ session: UUID)
 }
 extension CommandCenter {
     public var holdings: [Holding] { [] }
+    public var activities: [(component: ComponentID, activity: Activity)] { [] }
+    public var searchSources: [(component: ComponentID, source: SearchSourceDescriptor)] { [] }
+    public func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? { nil }
+    public func liftSearch(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? { nil }
+    public func searchEnded(_ session: UUID) {}
 }
```

```diff
--- Contracts/Content.swift（现有）
+++ Contracts/Content.swift（F01 之后）
@@ -72,6 +72,10 @@
     let source: ContentSource
     let revision: Int?
     public var isCurrent: Bool { revision != nil && source.current.revision == revision }
+    /// 来源已经关了（而不是又改过）。
+    public var isClosed: Bool { source.current.revision == nil }
+    /// 是不是同一个来源的版本，不论新旧。
+    public func sharesSource(with other: ContentVersion) -> Bool { source === other.source }
     public static func == (a: Self, b: Self) -> Bool { a.source === b.source && a.revision == b.revision }
     public func hash(into hasher: inout Hasher) {
         hasher.combine(ObjectIdentifier(source)); hasher.combine(revision)
```

```diff
--- Contracts/Catalog.swift（现有）
+++ Contracts/Catalog.swift（F01 之后）
@@ -55,6 +55,12 @@
         for var plugin in compatible where pluginGroups[plugin.id]?.count == 1 {
             plugin.components.removeAll { $0.id == .host || componentGroups[$0.id]!.count > 1 }
             for index in plugin.components.indices {
+                // 保留入口不能当成自己的界面：否则外部入口的限制、宿主入口的身份都能被一份清单改掉（CTL-08）。
+                // 只剔除那一项并记一条 `.reservedID` 冲突，组件照常登记。
+                for entry in plugin.components[index].surfaces where EntryID.reserved.contains(entry) {
+                    found.insert(Conflict(reason: .reservedID, id: entry.rawValue, sources: ["\(plugin.id)/\(plugin.components[index].title)"]))
+                }
+                plugin.components[index].surfaces.removeAll(where: EntryID.reserved.contains)
                 plugin.components[index].actions.removeAll { actionGroups[$0.id]!.count > 1 || reserved.contains($0.id) }
                 register(plugin.components[index], in: plugin.id)
             }
@@ -78,4 +84,11 @@
     public func plugin(of id: ComponentID) -> PluginID? { componentIndex[id]?.plugin }
     public func action(_ id: ActionID) -> ActionDescriptor? { actionIndex[id]?.action }
     public func owner(of id: ActionID) -> ComponentID? { actionIndex[id]?.owner }
+    /// 把保存过的动作编号换成现在的：本来就是现在的原样返回，是某个动作 `formerIDs` 里的返回那个动作的编号，都不是返回 nil。
+    public func currentID(for id: ActionID) -> ActionID? {
+        if actionIndex[id] != nil { return id }
+        return actions.first { $0.formerIDs.contains(id) }?.id
+    }
+    /// 全部组件声明的自有入口，已不含保留入口。路由把它们认作本应用自己的界面。
+    public var surfaces: Set<EntryID> { Set(components.flatMap(\.surfaces)) }
 }
```

```diff
--- Contracts/Ownership.swift（现有）
+++ Contracts/Ownership.swift（F01 之后）
@@ -7,16 +7,38 @@
     /// 启用代次，每次创建实例递增。
     public let epoch: Int
     public let ledger: Ledger
-    private let active = Mutex(true)
+    private struct State { var isActive = true; var watchers: [UUID: @MainActor @Sendable () -> Void] = [:] }
+    private let state = Mutex(State())
 
     /// 组件和 App 都不自行创建：组件用 `ComponentContext.owner`，宿主代码用 `Ledger.host`。
     package init(component: ComponentID, epoch: Int = 1, ledger: Ledger) {
         self.component = component; self.epoch = epoch; self.ledger = ledger
     }
     /// 任意线程可读。
-    public var isActive: Bool { active.withLock { $0 } }
-    /// 只由插件运行时在停用时调用。
-    package func revoke() { active.withLock { $0 = false } }
+    public var isActive: Bool { state.withLock { $0.isActive } }
+    /// 只由插件运行时在停用时调用（宿主租约由 `Ledger.hostLease()` 给的 `end` 调用）。随即通知 `onRevoke` 的订阅者。
+    package func revoke() {
+        let bodies = state.withLock { state -> [@MainActor @Sendable () -> Void] in
+            state.isActive = false
+            defer { state.watchers = [:] }
+            return Array(state.watchers.values)
+        }
+        for body in bodies { Self.onMain(body) }
+    }
+    /// 作废时在主线程执行一次。共享服务凭它在组件停用时收走这位 Owner 名下的东西（提示、占用、卡片、采集），
+    /// 组件忘了清理也不会留下。已经作废时立即执行。凭据结束即不再通知。
+    public func onRevoke(_ body: @escaping @MainActor @Sendable () -> Void) -> Subscription {
+        let id = UUID()
+        let isLate = state.withLock { state -> Bool in
+            if state.isActive { state.watchers[id] = body }
+            return !state.isActive
+        }
+        if isLate { Self.onMain(body); return Subscription() }
+        return Subscription { [weak self] in self?.state.withLock { $0.watchers[id] = nil } }
+    }
+    private static func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
+        if Thread.isMainThread { MainActor.assumeIsolated(body) } else { Task { @MainActor in body() } }
+    }
     /// 共享服务的每个有副作用的方法先调用它。
     public func checkActive() throws(ActionError) {
         if !isActive { throw .disabled(component) }
@@ -79,10 +101,26 @@
         mutating func takeCleanup() -> (@Sendable () throws -> Void)? { defer { cleanup = nil }; return cleanup }
     }
     private let table = Mutex<[UUID: Record]>([:])
+    /// 占用增减之后在主线程发出；同一轮里的多次增减合并成一次。从任意线程放手都可以。
+    public let changes = ChangeSignal()
+    private let isAnnouncing = Mutex(false)
     public init() {}
 
     /// 宿主代码（面板拖入、菜单）使用的身份，永不作废。
     public var host: Owner { Owner(component: .host, epoch: 0, ledger: self) }
+    /// 宿主界面的一段临时身份（一扇设置区、一次开启前确认或维护）：记在宿主名下，调用 `end` 之后作废，
+    /// 凭它领到的门面此后都抛 `.disabled`，各服务经 `onRevoke` 收走它名下的东西。
+    public func hostLease() -> (owner: Owner, end: @Sendable () -> Void) {
+        let owner = Owner(component: .host, epoch: 0, ledger: self)
+        return (owner, { owner.revoke() })
+    }
+    private func announce() {
+        guard isAnnouncing.withLock({ queued in defer { queued = true }; return !queued }) else { return }
+        Task { @MainActor in
+            isAnnouncing.withLock { $0 = false }
+            changes.send()
+        }
+    }
 
     /// 登记一份资源并取得第一份占用。
     /// - Parameter cleanup: 最后一份释放时在锁外执行一次；抛错则留账，等待重试。
@@ -92,6 +130,7 @@
         table.withLock {
             $0[id] = Record(label: label, bytes: bytes, holders: [key: owner.holder], cleanup: cleanup)
         }
+        announce()
         return Hold(resource: id, key: key, ledger: self)
     }
     /// 不传组件即全部，供插件中心按需查看。
@@ -112,7 +151,8 @@
     }
 
     fileprivate func share(_ id: UUID, from key: UUID, with owner: Owner) -> Hold? {
-        table.withLock { all in
+        defer { announce() }
+        return table.withLock { all in
             guard all[id]?.holders[key] != nil else { return nil }
             let new = UUID()
             all[id]?.holders[new] = owner.holder
@@ -123,6 +163,7 @@
         table.withLock { $0[id]?.holders[key] != nil }
     }
     fileprivate func drop(_ id: UUID, _ key: UUID) {
+        defer { announce() }
         finish(id, table.withLock { all in
             guard let holder = all[id]?.holders.removeValue(forKey: key), all[id]?.holders.isEmpty == true else { return nil }
             all[id]?.last = holder
```

## 附录 B 其余目标的新增签名

这些不在契约目标里，各归所列的卡。签名在同一个副本里编过。都已落地，以后以源码为准。


`Core/Hotkeys/HotkeyCenter.swift`（F09）

```swift
// BindingState 新增一个值
    /// 用户把这个组件的全局键整体暂停了（`setPaused`）。偏好保留、按键已释放，不显示键，也不算冲突。
    case paused
// HotkeyCenter 新增一个存储属性
    /// 按下时为 `usesTarget` 的动作取前台窗口，填进 `Invocation.target`。
    public var target: () -> ScreenTarget? = { nil }
// shortcut(for:) 的 switch 不用改：`.paused` 落在 default，返回 nil

import Contracts
extension HotkeyCenter {
    /// 存偏好 `host.hotkeyPauses`；该组件全部绑定的状态变成 `.paused`。
    public func setPaused(_ paused: Bool, for component: ComponentID)
    public func isPaused(_ component: ComponentID) -> Bool
    /// 重读系统保留键；记了失败的绑定各再试一次；已注册成功的不动、不注销。
    public func recheck()
    /// 领一个占用，期间全部撤下；与 `isRecording` 合成同一个「该不该注册」的判断，可叠加。
    public func pauseAll() -> Subscription
}
```

`Core/PluginRuntime/DataVault.swift`（F05）与 `PluginRuntime.swift`（F04）

```swift
import Contracts
import Foundation
extension DataVault {
    /// `Data/<组件>/<类>/`，按需创建，权限 0700。
    public func directory(for id: ComponentID, kind: DataClass) throws(ActionError) -> URL
    /// 不存在返回 nil，不创建。
    public func existingDirectory(for id: ComponentID, kind: DataClass) -> URL?
    /// 各类占用的字节数；没有 `data` 声明的旧组件整个目录记在 `.content` 下。
    public func usage(of id: ComponentID) async -> [DataClass: Int]
    /// 只清这一类。`.recovery` 抛 `.notAccepted`：片段只能由组件自己的「恢复…」动作处理。
    public func erase(_ id: ComponentID, kind: DataClass) async throws(ActionError)
}
extension PluginRuntime {
    /// 只停实例、不动开关：等在途调用、`shutdown()`、查账，下一次调用照常重建。清缓存、重置偏好、处理公共部分用。
    public func stop(_ ids: Set<ComponentID>) async throws(ActionError)
}
// DataVault 现有的 erase(_:) 签名不变，行为改成跳过 recovery/；bytes(of:) -> Int 不变
```

`Core/CapabilityAccess/CapabilityRegistry.swift`（F04）

```swift
import Contracts
extension CapabilityRegistry {
    /// 只供装配处在一把钥匙的 `make` 里领另一把（宿主实现互相要用时）：不查清单，记在同一个 Owner 名下。没登记返回 nil。
    public func service<S>(_ key: Capability<S>, for owner: Owner) -> S?
}
```

`Services/Selection/SelectionAccessory.swift`（F12，新文件）与 `Selection.swift` 的一行

```swift
import AppKit
import Contracts

/// 能力 `.selectionAccessory`：把结果卡挂在别的组件开的选区里。
@MainActor public protocol SelectionAccessories: AnyObject {
    /// 在发起这次调用的那个选区的工具栏下方挂一张卡。
    /// 只认从选区工具栏交接来、带着版本的调用（`call.source == .selectionToolbar`、`call.version` 与当前选区同源且仍是当前）；
    /// 其余一律抛 `.stale`，所以旧选区发起的迟到调用挂不到新选区上。
    func attach(_ card: NSView, for call: Invocation, primary: (@MainActor () -> Void)?) throws(ActionError) -> any AccessorySlot
}
@MainActor public protocol AccessorySlot: AnyObject {
    /// 改选、换工具、选区关闭、组件停用：卡已撤，接收方据此取消在途工作。
    var ended: ChangeSignal { get }
    func replace(_ card: NSView, primary: (@MainActor () -> Void)?)
    /// 弹确认框前让开，返回恢复用的闭包。
    func stepAside() -> @MainActor () -> Void
    /// 要到窗口里继续时收掉选区。
    func closeSelection()
    func detach()
}
extension Capability where Service == any SelectionAccessories {
    public static var selectionAccessory: Self { Self("service.selection.accessory") }
}

// Selection.swift：SelectionSession 协议新增（ActiveSelection 与 FakeSelection 各补一个属性）
    /// 这次选区的内容版本：每次选区一个来源，改选即过期，`close()` 即关闭。
    var version: ContentVersion { get }
```
