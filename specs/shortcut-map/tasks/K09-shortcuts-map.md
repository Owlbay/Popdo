# K09 「查快捷键」组件与面板

指派：opus　　依赖：K05、F01、F02

背景：新功能本体。前面的卡把数据和能力都备好了，这张卡只做一件事：把快捷键目录给的条目排成面板，处理查找、选中和前往（规格第 2–8、12、15 节）。它自己不读系统、不碰别的应用、不注册任何键。

`.reveal`、`.permissions` 的正式实现（F06、F08）不必等：测试用 F01 给的替身。接上真的归 K10。

范围：

- 要改：新建 `Packages/Toolkit/Sources/Plugins/Shortcuts/Map/` 与 `Packages/Toolkit/Tests/ShortcutsMapTests/`。
- 主会话先在 `Package.swift` 加好：`component("ShortcutsMap", path: "Shortcuts/Map", services: ["Look", "KeyDirectory"])`，产品里加 `"ShortcutsMap"`，`tests("ShortcutsMapTests", ["ShortcutsMap", "KeyDirectory"])`。与 K05 的目标一次加入。
- 不许碰：别的组件、`Core`、服务目标、应用层。不许导入 `Hotkeys`、`SystemKeys`、`MenuKeys`。不许直接调用辅助功能接口或读系统偏好。外壳缺什么写进报告，不改 `Look`。
- 可参照：`Packages/Toolkit/Sources/Plugins/Capture/Pin/PinComponent.swift`（清单与组件的写法）；`App/Shell/Search/SearchView.swift`（输入行、列表行、底栏的画法和尺寸，以及 `choosable`：单击选中、双击执行）；`Packages/Toolkit/Sources/Shared/Look/Settings.swift` 里的键帽；`Look/FloatingPanel.swift` 与它的测试 `Tests/LookTests/FloatingPanelTests.swift`（不显示窗口怎么测面板）；`TestSupport/Offscreen.swift`（离屏排版）；`TestSupport` 里的 `FakeReveal`、`FakePermissionGate`、`Bench.settingsContext(for:)`。
- 照画板：KeysPanel、KeysPanelDark、KeysConflict、KeysConflictDark、KeysFind、KeysLookup、KeysLookupDark、KeysApp、KeysAppDark、KeysNoPermission、KeysJump、KeysStates（「按键查找」「按键查到的键」两格归 K11）。

要点：

- 清单照规格第 15 节：一个组件、一个动作「全部快捷键」，没有建议键，后台活动为空，存的只有「各组是否展开」。
  - 可选权限两处都要写：`permissions: [.accessibility: "列出当前应用的快捷键"]`（用途）与 `optionalPermissions: [.accessibility]`（不算需要处理）。写进动作的 `permissions` 就成了必需，不要写。
  - 领用：动作的必需能力 `.keyDirectory`；组件清单 `optional` 写 `.reveal`、`.permissions`、`.preferences`。**先不写 `.shortcuts`**，由 K11 连同按钮一起加。
- 面板开着时再触发动作，收起。
- **面板是 `Look.FloatingPanel` 的子类**，外壳管显示、失焦收起与摆放，这里只设与它默认值不同的：
  - 样式 `Style(takesKeyboard: true, hidesFromCapture: false, closesOnEscape: false, closesOnResign: true, radius: 16)`：与搜索面板一样进得了截图；Esc 分两步，由面板自己处理。
  - 摆放用 `placeAsPanel(tallest: 620)`。内容写死宽 680，高度由模型按行数算（最高 620）；外壳照内容尺寸走，不要让它去量一个会滚动的列表。
  - `collectionBehavior` 改成与搜索面板相同的三项 `.moveToActiveSpace`、`.fullScreenAuxiliary`、`.transient`。
  - ⌘W 自己接：外壳没有标题栏，系统的「关闭」对它不起作用。
  - Esc：中文输入法正在组词时先让给输入法；查找框有内容时清空；空的时候收起。
  - `title` 写「全部快捷键」，旁白念它。收起后的清理放在 `onClose`，任何一种关法都会走到。
- 前台应用在动作触发的那一刻取一次（面板不激活本应用，此时前台还是用户原来的应用），之后不再跟着变；名称也由这里取，一起交给目录的第三步。
- **打开分两步**（规格第 3 节「分两步显示」）：先向目录要第一步的快照，立刻显示；再在后台要系统的那一步，到了并入。「当前应用」上次是展开的并且有权限，再去读菜单，读的时候标题右边转圈。上次是收起的，不读。
- 系统那一步到达时：已显示的行不重建、不做动画；选中跟着条目走。用户已经按过键、点过或滚过，选中不变、它在屏幕上的位置不变；还没动过，列表停在顶端，选中落到冲突组第一行。
- 分组、次序、默认展开哪些、行上写什么，照规格第 3 节的表。进了冲突组的行不在原组重复。行上的原因直接用目录给的那一句，不自己拼。
- **没在生效、又没有原因的行**（`trouble` 是 `.idle`，例如这个功能的全局键被整体暂停；规格第 5 节「表里没有的组合」）：照常列在 Popdo 组，键帽半透明，不写原因，不进冲突组，去处仍是「去修改」。画板没有单独一格，键帽的样子照 KeysFind 里没选中的「截图翻译」那一行。
- **行内没有按钮。** 去处只在底栏右边写一次，随选中行变。
- **鼠标**：单击选中，双击等于 ⏎；底栏右边的去处能点；点键帽与点这一行别处一样；点组标题收展。没有去处的行点了只选中。
- **键盘**：↑↓、←→ 收展、⏎ 前往、Esc 先清空再收起。
- 冲突成对时两行各自能选中，各有各的去处。
- 查找照规格第 4 节：
  - 打字始终是文字，**不变成键块**。下面的结果跟当前文字走：是一个完整的组合键就反查（只认恰好相等，地球仪位也算），否则按名称筛选；只写修饰键是筛选。
  - 反查按目录给的次序列。哪一行变灰写「被盖住」只看 `KeyOwner.isCovered`，不按行号算：没有名称的保留键排在前面时，后面那一行不因此变灰。Popdo 的行已有自己的原因时写那一句，不写「被盖住」，其中是冲突的也不变灰（画板 KeysLookup）。行上不重复键帽，结果末尾有「其他应用的全局快捷键查不到」。
- 每一行的去处照规格第 6 节的表。去处对应的调用：

  | 去处 | 调用 |
  |---|---|
  | 去设置、去修改 | `.reveal` 的 `.shortcut(动作)`；固定按键没有自己的行，用 `.shortcuts` |
  | 去开启 | `.reveal` 的 `.component(组件)` |
  | 打开系统设置 | 目录的 `openSystemSettings(for:)` |
  | 去允许 | `.permissions` 的 `request(.accessibility)` |

  调用之后收起自己。「去允许」的请求归组件持有，不归面板：面板收起不能把它取消；组件停用时才取消。没领到对应能力时，那一行没有去处。
- **「去允许」不用 `.reveal(.permission(…))`**：它对问过没给的直接打开系统设置，少了规格第 8 节要的说明窗。
- **功能页上「权限」那一行也在这张卡画**（规格第 8 节的三态，画板 KeysSettings、KeysStates）：做成组件目标里的一个设置区视图，参数是 `SettingsContext`，由 K10 登记。
  - 状态读 `context.permissions` 的 `isGranted`、`wasAsked`，跟着它的 `changes` 刷新。
  - 没问过：只有「用到时询问」四个字的状态，没有按钮。问过没给：「去允许」，走 `context.reveal` 的 `.permission(.accessibility)`，直接打开系统设置。已允许：「已允许」。
  - 这里任何时候都不调用 `request`。
- 查不全时怎么说，照规格第 7 节的表，一个字不多。「其他应用的全局快捷键查不到」永远是列表最末一行，展开哪些组都在。界面里不得出现「没有冲突」「可用」「一切正常」这类话。
- 带地球仪键的键帽写成「🌐⌃F」，用 `Keystroke` 的显示文字，不自己拼。
- 收起之后什么都不留：不持有快照、不持有菜单内容、没有订阅、没有定时器。再打开重新读。
- 前台是本应用自己时没有「当前应用」一组。
- 旁白：每一行念「名称，键，原因」，键用念法而不是符号；冲突不能只靠颜色，行上有文字（HST-07）。底栏的去处念得出来。
- 用词照界面规格第 2、3 节。界面上说「功能」不说「插件」。
- 测试不显示面板：测模型（分组、筛选、反查、去处、收起后的状态）；视图只做能离屏渲染的检查。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `pkgtest.sh <工作目录> --filter ShortcutsMapTests` 通过，至少包含：
  - 冲突组在最前、成对、不在原组重复，两行各自的去处不同；没有冲突时没有这一组
  - 第一步的条目先显示；系统那一步后到，选中的条目不变；用户没动过时选中落到冲突组第一行
  - 「当前应用」收起时不调用菜单读取，展开后才调用；没有权限时那一组里只有一行，去处是「去允许」；前往后恰好请求了一次辅助功能，收起面板没有取消它，组件停用才取消
  - 打字「cmd f」查的是 ⌘F，再打「5」查的是 ⌘F5，查找框里始终是文字；「ctrl d」与「ctrl delete」各查各的；写全的组合键只认恰好相等；查「F」不出现 🌐F
  - `trouble` 为 `.idle` 的行：在 Popdo 组里、键帽标成半透明、没有原因、不计冲突；`trouble` 为空的行键帽不透明
  - 反查次序；没有名称的保留键排在第一行、Popdo 已生效的键在第二行时，第二行不变灰，写「系统可能在用」；反查没结果的两行文字
  - 规格第 6 节表里每类行的去处各一例；没有去处的行按 ⏎、双击都不前往
  - 「其他应用的全局快捷键查不到」在各组全收起、展开「当前应用」、按名称筛选三种情况下都是最末一行
  - 收起后模型不持有快照和订阅；再次触发动作收起
  - 面板的样式与上面写的一致，能成为键盘窗口、不能成为主窗口；Esc 先清空再收起；⌘W 收起。都不显示窗口（照 `FloatingPanelTests` 的写法），真的显示出来的样子归 K14
  - 功能页「权限」一行：三态各一例；没问过时没有按钮；点「去允许」只请求了 `.permission(.accessibility)` 这个去处，没有发起权限请求；授权变化后状态跟着变
  - 清单的可选搭配里没有 `Capability.shortcuts`；辅助功能在 `permissions` 与 `optionalPermissions` 里都有，动作的 `permissions` 里没有
- [ ] `pkgtest.sh <工作目录> --filter ContractsTests` 通过（含依赖方向与用词）
- [ ] `grep -rnE '"[^"]*(没有冲突|一切正常|全部正常|未被占用|插件)[^"]*"' Packages/Toolkit/Sources/Plugins/Shortcuts` 没有输出
