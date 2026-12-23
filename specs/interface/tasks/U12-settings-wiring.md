# U12 接入新设置窗，撤掉旧页

指派：opus　　依赖：U05、U07、U08、U09、U10、U11、U16、U20

背景：新设置窗的各部分（框架 U07、功能页 U08、逐项处理窗 U09、权限与数据 U10、快捷键页 U11、首次打开 U20）都已单独做好。这张卡把它们接上，删掉旧的插件中心页和欢迎页，并把依赖旧页面的测试改到新界面上。依赖 U16 只是因为都改 `AppTests/CaptureFlowTests.swift` 和 `AppTests/EditorTests.swift`，排在它后面。

## 范围

要改的文件：
- `App/Composition/Composition.swift`：第 57-58 行两个宿主偏好的名称；第 64 行 `runtime.askUnsaved` 改接 U09 的窗；第 99-109 行 `settingsPages` 改成给新框架供页；第 100-101 行的互跳。
- `App/Shell/AppDelegate.swift`：第 27 行建窗；第 32-34 行首次打开（改开 U20 的窗，「已欢迎」在关窗或开始后写）；恢复启动打开「功能」总页；第 80 行 `openPlugins()` 改为打开「功能」总页；退出时的多项询问。
- `App/Shell/HostComponent.swift`：加 `host.welcome`「首次设置…」（只进搜索，在清单里排在「退出」之前）；`Shell` 协议相应加一个方法。`AppTests/Support.swift` 的 `RecordingShell` 实现了这个协议，要补上新方法。
- `App/Shell/StatusMenu.swift`：只删 `StatusMenu.symbol`（U04 为 `WelcomePage` 留着的），不动菜单结构。
- `App/PluginCenter/PluginCenterDialogs.swift`：第 33-42 行的多项总询问改成规格 7.6 的分流（一项、退出多项、关闭功能多项）。
- `App/ShortcutSettings/ShortcutModel.swift`、`ShortcutsPage.swift`：去掉建议键提示条；「去开启」改跳功能页。
- 删除：`App/Shell/Settings/SettingsWindow.swift`、`WelcomePage.swift`、`App/PluginCenter/PluginCenterPage.swift`、`ComponentDetailView.swift`（`ChooseComponentsView` 若仍被 U08 的页面使用，先搬到 `App/Settings/Features/`）。`PluginCenterModel.swift` 里只被旧页面用到的部分一并删掉（含第 73 行的筛选名「已启用」「需处理」），第 361 行的旧名改掉；第 37、279、283、358、360 行的「停用」改成「关闭」的说法，「重新释放」改「重试」。
- `PluginCenterModel.resetHostPreference`（约第 323-328 行）做完后要通知菜单栏图标重算：它不发 `runtime.changes`。由 `Composition` 传一个闭包进来，闭包里调 U04 提供的方法。
- 测试：见下。

不许碰：`Packages/`；U07–U11、U20 已做好的页面内部（发现问题记进报告，不顺手改）；`App/Shell/StatusMenu.swift` 的菜单结构。

可参照：现有的装配 `Composition.swift:86`（`attachDialogs(to:)`）、`:113-120`（`DialogHost`）。

## 照哪些画板

SettingsShot、SettingsShotDark、BaseRecovery、BaseQuit、BaseStopUnsaved、First；整体对照规格「13 对照表」里设置相关的几行。

## 要点

- 侧栏本轮的内容：上段 快捷键、权限与数据；下段 截图。「功能」总页的出现条件见规格 7.3。
- 分流见规格 7.6 的流程图。场合（关闭哪个功能，或退出）由 App 层在发起前记下，不改 `PluginRuntime.askUnsaved` 的签名。
- 首次打开：关窗后不注册任何键；点「开始」后只注册打开的那几项。
- 恢复模式：菜单的「管理功能…」和启动时都落到「功能」总页。
- 旧页面 ID `welcome`、`plugins` 不再存在；`shortcuts` 保留。
- 两个模型谁来启停：`PluginCenterModel`（侧栏、功能页、总页、权限与数据页共用）和 `ShortcutModel`（功能页、快捷键页共用）只在 `isWatching` 时更新。改成由设置窗打开时启动、关闭时停止，各页不自行停止；离开快捷键页只取消正在进行的录入。否则切到别的页时侧栏的计数和三角会停更。
- 逐项处理窗接上真实的未保存项：缩略图、说明、位置由 U16（编辑）填好；贴图的由 U17 填，U17 没做完时那几行只有图标和名称，不影响本卡。

## 要改的现有测试

- 删掉 `SettingsWindow`、`SettingsPage`、改掉 `settingsPages` 后，凡是直接建旧设置窗的测试都要换成新窗：`AppTests/CommandTests.swift:227`、`:341`；`AppTests/ForegroundTests.swift:14`；`AppTests/HostTests.swift:119`、`:166`、`:180`；`AppTests/PluginCenterTests.swift:86`、`:113`；`AppTests/ShortcutTests.swift:61`、`:89`。只换建窗的写法，断言不动。
- `AppTests/SearchTests.swift`：`:119` 空词搜索的结果多一条「首次设置…」；`:131`、`:136` 按次序选中，新动作排在「退出」之前时它们不变，跑一遍确认。
- `AppTests/HostTests.swift`：`:117` `设置窗口首次显示就有标题_关闭后可再次打开到指定页`（`:122` 的页 ID 数组、标题）。
- `AppTests/PluginCenterTests.swift`：整个套件改名「功能管理」并改到新界面上。逐条处理：`:160` `查看插件中心不创建实例_不请求授权`、`:442` `筛选与查找`、`:477` `关掉详情或窗口后不再读占用`、`:507` `只用键盘能选中_开关_看详情_返回`（`:527` 的窗口标题）、`:602` `开关_图标按钮与提示都有中文名称` 改为对新页面断言；`:171` `停用时取消_总询问与逐项询问都保持原状`（`:175` 的「有 3 项未保存」）与 `:184`、`:210` 改走逐项处理窗；其余用例只换打开页面的方式。每条用例要么保留、要么在报告里写明由 U08、U09、U10 的哪条新用例取代，不许悄悄删。
- `AppTests/ShortcutTests.swift`：`:176` `设置损坏_…`、`:314`、`:326`（建议键提示条去掉，改为断言首次打开窗口里的行为或删除并注明）、`:410` `插件详情与快捷键设置互相直达`（第 417 行现在断言切到快捷键页后插件中心模型已停止，改成断言关窗后两个模型都停止、换页时都不停）。
- `AppTests/CaptureFlowTests.swift`：`:214` `有未保存内容时关插件总开关_取消则三个组件与画布原样`（`:222` 的「有 2 项未保存」）。
- `AppTests/EditorTests.swift`：`:143` `退出时逐项询问_取消则留下继续编辑`。
- `AppTests/FirstRunTests.swift`：补「已欢迎只在关窗或开始后写入」「搜索「首次设置…」能再次打开，关窗仍不注册键」。
- 新增：重置损坏的 `host.switches` 或 `host.hotkeys` 后菜单栏图标回到待命（规格 B07）；「功能」总页的落点（规格 B28：平时不列；恢复模式、有冲突项、开关损坏时出现；从「管理功能…」打开时临时出现，关窗后消失）。

## 完成标准

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `ls App/Shell/Settings App/PluginCenter/PluginCenterPage.swift App/PluginCenter/ComponentDetailView.swift 2>&1` 都提示不存在。
- [ ] `grep -rn --include='*.swift' '"[^"]*\(插件中心\|MacToolkit\|停用\|启用\|重新释放\)' App` 只剩别名里的「插件中心」、`.MacToolkit-` 临时文件名和 `MACTOOLKIT_` 环境变量（这条只查字符串，注释不算）。
- [ ] 报告里有一张表：旧「插件中心」套件的每条用例现在叫什么、在哪个文件。
