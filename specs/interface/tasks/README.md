# 界面改版：任务卡总览

规格见 [../spec.md](../spec.md)，它有两份附件：[../revisions.md](../revisions.md)（native-toolkit 规格修订表）、[../later-cards.md](../later-cards.md)（后续卡各照哪些画板）。卡号 U01–U20。每张卡是一个能单独提交、单独回退的单元：做完能编译，两套测试全过。

两条测试命令（每张卡的完成标准都要跑）：

```bash
cd Packages/Toolkit && swift test
xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test
```

应用测试会启动测试宿主。测试宿主一启动就返回（`AppDelegate.swift:16` 的 `guard !isTesting`），不去取单实例锁，所以用户装在 /Applications 的旧版开着也不碍事，不用让用户退出，更不要自己去退。

## 卡片表

| 卡 | 标题 | 指派 | 依赖 | 主要改哪里 |
|---|---|---|---|---|
| [U01](U01-name-icon.md) | 改名与应用图标 | sonnet | 无 | `Config/App.xcconfig`、`App/Resources` |
| [U02](U02-contracts-manifests.md) | 契约新增与组件清单 | opus | 无 | `Core/Contracts`、三个截图组件的清单 |
| [U03](U03-look.md) | 共享外观 Look | opus | 无 | `Shared/Look`、`Package.swift`、依赖检查 |
| [U04](U04-status-menu.md) | 菜单栏图标与分层菜单 | opus | U02、U03 | `App/Shell/StatusMenu.swift`、`HostComponent.swift` |
| [U05](U05-prompts.md) | 提示、权限与失败文案 | sonnet | U04 | `FailureNotice`、`SystemPermissions`、`PluginCenterDialogs`，`Composition` 里一处调用 |
| [U06](U06-search-panel.md) | 搜索面板 | opus | U03、U04 | `App/Shell/Search` |
| [U07](U07-settings-frame.md) | 设置窗口框架（先不接入） | opus | U03 | 新建 `App/Settings` |
| [U08](U08-feature-pages.md) | 功能页与「功能」总页（先不接入） | opus | U02、U03、U07、U11 | 新建 `App/Settings/Features` |
| [U09](U09-unsaved-sheet.md) | 逐项处理未保存内容的窗（先不接入） | opus | U02、U03 | 新建 `App/Settings/Unsaved` |
| [U10](U10-permissions-data.md) | 权限与数据页（先不接入） | sonnet | U02、U03、U07 | 新建 `App/Settings/PermissionsData` |
| [U11](U11-shortcuts-page.md) | 快捷键页与固定按键页 | opus | U02、U03、U04 | `App/ShortcutSettings` |
| [U12](U12-settings-wiring.md) | 接入新设置窗，撤掉旧页 | opus | U05、U07–U11、U16、U20 | `Composition`、`AppDelegate`，删旧页 |
| [U13](U13-selection-overlay.md) | 选区层与倒计时 | opus | U02、U03 | `Services/Selection` |
| [U14](U14-shot-toolbar.md) | 截图工具栏 | opus | U02、U03、U04、U13 | `Plugins/Capture/Shot` |
| [U15](U15-editor-canvas.md) | 编辑画布手感 | opus | U02、U03 | `Plugins/Capture/Editor`（画布与文档） |
| [U16](U16-editor-window.md) | 编辑窗口 | opus | U04、U15 | `Plugins/Capture/Editor`（窗口与顶栏） |
| [U17](U17-pin-passthrough.md) | 贴图与鼠标穿透 | opus | U02、U03、U04 | `Plugins/Capture/Pin` |
| [U18](U18-spec-sync.md) | 同步 native-toolkit 规格与任务卡，加旧名扫描 | sonnet | U01–U17、U20 | `specs/native-toolkit`（照两份附件改） |
| [U19](U19-acceptance-install.md) | 整体验收、打包并安装 | opus | U18 | 只写验收记录 |
| [U20](U20-first-run.md) | 首次打开窗口（先不接入） | sonnet | U03、U11 | 新建 `App/Settings/FirstRun` |

U20 是从 U12 里拆出来的，所以编号在最后；它排在 U12 之前做。

## 依赖图

```mermaid
flowchart LR
    U01
    U02 --> U04
    U03 --> U04
    U03 --> U07
    U02 --> U09
    U03 --> U09
    U02 --> U13
    U03 --> U13
    U02 --> U15
    U03 --> U15
    U04 --> U05
    U04 --> U06
    U04 --> U11
    U04 --> U17
    U07 --> U10
    U13 --> U14
    U04 --> U14
    U15 --> U16
    U04 --> U16
    U11 --> U08
    U07 --> U08
    U11 --> U20
    U05 --> U12
    U08 --> U12
    U09 --> U12
    U10 --> U12
    U16 --> U12
    U20 --> U12
    U12 --> U18
    U14 --> U18
    U17 --> U18
    U06 --> U18
    U01 --> U18
    U18 --> U19
```

## 先后与可并行分组

同一组里的卡不改同一个文件，可以并行；组与组之间按顺序。

| 组 | 卡 | 说明 |
|---|---|---|
| 1 | U01、U02、U03 | 互不相干：工程配置、契约与清单、新目标 |
| 2 | U04、U07、U09、U13、U15 | 菜单；三样新东西（不碰已有文件）；选区；画布 |
| 3 | U05、U06、U10、U11、U14、U16、U17 | 都排在 U04 之后，各改各的源码和各自的测试文件 |
| 4 | U08、U20 | 都要用 U11 的键帽控件；只新建文件 |
| 5 | U12 | 接入，改动面最大，单独做 |
| 6 | U18 | 规格同步与扫描 |
| 7 | U19 | 验收与安装 |

第 3 组的例子：U05 改 `CommandTests`、`HostTests`、`PluginCenterTests` 和 `Composition.swift` 里的一处调用；U06 改 `SearchTests`；U11 改 `ShortcutTests`；U14 改 `ShotTests`；U16 改 `EditorTests`、`CaptureFlowTests`；U17 改 `PinTests`；U10 只新建文件。七张卡没有共同的文件。

## 会被多张卡碰的文件

下表每一行，卡按从左到右的顺序做，后一张在前一张提交之后才开工。括号里是各自管的部分，互不重叠。

**应用测试**

| 文件 | 先后 |
|---|---|
| `AppTests/HostTests.swift` | U04（菜单与图标 `:21`、`:78`、`:90`）→ U05（提示 `:129`–`:154`）→ U12（设置窗 `:117`、`:166`、`:180`） |
| `AppTests/CommandTests.swift` | U04（套件「菜单里的活动任务」）→ U05（套件「授权提示」、`:359`）→ U12（建设置窗的 `:227`、`:341`） |
| `AppTests/ForegroundTests.swift` | 只有 U12（建设置窗的 `:14`） |
| `AppTests/Support.swift` | 只有 U12（`RecordingShell` 补「首次设置」的方法） |
| `AppTests/PluginCenterTests.swift` | U04（`menuTitles` 与宿主标题 `:102`、`:122`、`:262`）→ U05（提示的标题与按钮名）→ U12（整套改到新界面，含建窗的 `:86`、`:113`） |
| `AppTests/SearchTests.swift` | U04（标题 `:118`、`:131`）→ U06（套件「搜索面板」）→ U12（`:119` 多一条「首次设置…」） |
| `AppTests/ShortcutTests.swift` | U04（`badges`、「搜索命令」）→ U11（页面，含 `:392`、`:402` 和 `:326` 里的两句文案）→ U12（建窗的 `:61`、`:89`，以及 `:176`、`:314`、`:326`、`:410`） |
| `AppTests/CaptureFlowTests.swift` | U02（`:175`「实色遮挡」）→ U04（菜单 `:67`、`:195`、`:237`）→ U16（`:177`、`:228`「已复制」）→ U12（`:222` 未保存询问） |
| `AppTests/PinTests.swift` | U02（动作与组件名称）→ U04（`:222` 菜单栏恢复）→ U17（其余） |
| `AppTests/ShotTests.swift` | U04（`:106` 菜单）→ U14（其余） |
| `AppTests/EditorTests.swift` | U02（`:78`「实色遮挡」）→ U16（`:80`、`:111`、`:130`）→ U12（`:143` 退出询问） |
| `AppTests/SelectionTests.swift` | 只有 U13 |

**包测试**

| 文件 | 先后 |
|---|---|
| `Tests/ContractsTests/DependencyTests.swift` | 只有 U03 |
| `Tests/ContractsTests/ContractsTests.swift`、`ComponentTests.swift` | 只有 U02 |
| `Tests/CaptureFlowTests/CaptureFlowTests.swift` | U02（标题）→ U14（首层工具） |
| `Tests/CaptureShotTests/*` | U02（固定键标题）→ U14 |
| `Tests/CaptureEditorTests/*` | U02（「遮挡」）→ U15（`EditingTests`、`PainterTests`、`SessionTests` 里画布的用例）→ U16（`SessionTests` 里窗口的用例） |
| `Tests/CapturePinTests/*` | U02（名称与 `holdings`）→ U17 |
| `Tests/SelectionTests/*` | 只有 U13 |

**源码**

| 文件 | 先后 |
|---|---|
| `Packages/Toolkit/Package.swift` | 只有 U03（一次把 `Look` 加给选区和三个组件） |
| `ShotComponent.swift`、`EditorComponent.swift`、`PinComponent.swift` 的清单 | U02 改现有行 → U14、U16、U17 各只追加一行（⌘S、⌘O、「取消鼠标穿透」） |
| `EditorComponent.swift`、`PinComponent.swift` 里生成未保存项的地方 | U02 不碰 → U16（编辑）、U17（贴图）各填说明、缩略图、保存后的位置 |
| `Plugins/Capture/Editor/EditorBars.swift` | 只有 U16（含去掉「还原整张图」按钮） |
| `Plugins/Capture/Editor/Document.swift` | U02（`Tool` 标题）→ U15（三档等数据）→ U16（新增编辑窗口自己的工具次序）。`Tool.primary`、`Tool.more` 谁都不改 |
| `Services/Selection/OverlayView.swift` | U13 → U14（只为转发 ⌘S） |
| `App/Shell/AppDelegate.swift` | U04（图标状态、正常启动）→ U05（退出文案 `:52`、`:59`、`:72`）→ U12（建窗、首次打开、`openPlugins`） |
| `App/Shell/StatusMenu.swift` | U04（重写，保留 `StatusMenu.symbol`）→ U12（只删 `StatusMenu.symbol`，不动菜单结构） |
| `App/Shell/HostComponent.swift` | U04（标题与固定键）→ U12（加 `host.welcome`） |
| `App/Shell/System/SystemPermissions.swift` | U02（是否问过）→ U05（提示文案） |
| `App/PluginCenter/PluginCenterDialogs.swift` | U05（单项、清除、重置、失败）→ U12（多项分流） |
| `App/PluginCenter/PluginCenterModel.swift` | U08（只新增）→ U12（删旧页面专用的部分、换掉「停用」等旧词、重置后通知菜单栏图标） |
| `App/ShortcutSettings/*` | U11 → U12（去掉建议键提示条、改跳转） |
| `App/Composition/Composition.swift` | U05（只改 `center.onFailure` 里 `FailureNotice.show` 这一处调用）→ U12（其余） |
| `App/Shell/Categories.swift` | U04 新建 → U11 只读 |

## 提交

主会话在审查每张卡后提交，一张卡一个提交。U19 不产生提交（验收记录在被忽略的目录里）。规格定稿后，先单独提交 `specs/interface/` 再开工。

## 外观与主题（U21–U27）

规格是单独的一份：[../theme.md](../theme.md)，已于 2026-12-24 定稿，验收项 C01–C14。

| 卡 | 标题 | 指派 | 依赖 | 主要改哪里 |
|---|---|---|---|---|
| [U21](U21-theme-look.md) | 主题数据与颜色用途名 | opus | F06、F11 | `Shared/Look`、`Package.swift` |
| [U22](U22-appearance-settings.md) | 外观设置与「通用」页 | opus | U21 | 新建 `App/Appearance`、`App/Settings/General` |
| [U23](U23-circle-reveal.md) | 切换时圆形铺开 | opus | U22、U24 | `App/Appearance/CircleReveal.swift`、`TapSettingsWindow.swift` |
| [U24](U24-base-colors.md) | 底座与截图换用颜色名，加扫描 | sonnet | U21、F12、T06 | `App`、`Services/Selection`、`Plugins/Capture` 三个组件 |
| [U25](U25-plugin-colors.md) | 各插件换用颜色名 | sonnet | U24，全部插件已合入 | `Plugins`、`Services/LiveCapture` |
| [U26](U26-theme-acceptance.md) | 外观与主题验收 | opus | U21–U25 | 只写验收记录 |
| [U27](U27-placeholder-colors.md) | 查找框的占位字跟主题 | opus | U25 | `App/Shell/Search`、`App/ShortcutSettings`、`Plugins/Clipboard` 各一处 |
| [U28](U28-selection-all-tools.md) | 截图工具条全部摆出来 | opus | U14 | `Plugins/Capture/Shot`、截图的画板 |
| [U29](U29-editor-all-tools.md) | 编辑窗口顶栏全部摆出来 | opus | U16 | `Plugins/Capture/Editor`、编辑的画板 |

```mermaid
flowchart LR
    F06 --> U21
    F11 --> U21
    U21 --> U22 --> U23 --> U26
    U21 --> U24 --> U23
    F12 --> U24
    T06 --> U24
    U24 --> U25 --> U26
    P[全部插件合入] --> U25
    U23 --> T08
    U24 --> T09
```

- U21 等 F06、F11 合入再开工：它们各往 `Look/` 加了一个用到颜色的文件，U21 先做的话那两个文件没人换色，F11 还会因内部颜色名改了而编译不过。U22 本来就要等 F06，总的完工时间不受影响。
- U22 与 U24 可以并行，文件不重叠：`App/Settings/General/`、`App/Appearance/` 只归 U22，`App/` 其余的颜色归 U24。U23 等两张都合入。
- 先后碰同一个文件的：`TapSettingsWindow.swift`（U24 改一行底色 → U23 换容器）、`AppearanceCenter.swift`（U22 → U23）、`ColorNamesTests.swift`（U24 → U25）、`GeneralPage.swift`（U22 → T08）。
- T08 在 U23 之后开工，在「通用」页里往下加自己的两组。
- 新的应用套件「外观设置」「通用页」「圆形铺开」「各主题出图」都不带 `.ownsScreen`，随时能跑；应用测试全量会弹窗、抢键盘，只由主会话在用户离开电脑后跑。
