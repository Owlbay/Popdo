# K09 「查快捷键」组件与面板

指派：opus　　依赖：K01、K05、K06、K07、K08

背景：新功能本体。前面的卡把数据和能力都备好了，这张卡只做一件事：把快捷键目录给的条目排成面板，处理查找、选中和前往（规格第 2–8、12、15 节）。它自己不读系统、不碰别的应用、不注册任何键。

范围：

- 要改：新建 `Packages/Toolkit/Sources/Plugins/Shortcuts/Map/` 与 `Packages/Toolkit/Tests/ShortcutsMapTests/`。
- 主会话先在 `Package.swift` 加好：`component("ShortcutsMap", path: "Shortcuts/Map", services: ["Look", "KeyText", "KeyDirectory"])`，产品里加 `"ShortcutsMap"`，`tests("ShortcutsMapTests", ["ShortcutsMap", "KeyDirectory", "KeyText"])`。
- 不许碰：别的组件、`Core`、服务目标、应用层。不许导入 `Hotkeys`、`SystemKeys`、`MenuKeys`。不许直接调用辅助功能接口或读系统偏好。
- 可参照：`Packages/Toolkit/Sources/Plugins/Capture/Pin/PinComponent.swift`（清单与组件的写法）；`App/Shell/Search/SearchView.swift`（输入行、列表行、底栏的画法和尺寸，以及 `choosable`：单击选中、双击执行）；`Packages/Toolkit/Sources/Shared/Look/Settings.swift` 里的键帽。
- 照画板：KeysPanel、KeysPanelDark、KeysConflict、KeysConflictDark、KeysFind、KeysLookup、KeysLookupDark、KeysApp、KeysAppDark、KeysNoPermission、KeysJump、KeysStates（「按键查找」「按键查到的键」两格归 K11）。

要点：

- 清单照规格第 15 节：一个组件、一个动作「全部快捷键」，没有建议键，后台活动为空，可选权限「辅助功能」，存的只有「各组是否展开」。领用 `KeyDirectory`、`host.reveal`、`host.preferences`。**清单里不提 `host.keyPause`**，那个钥匙还不存在，由 K11 连同按钮一起加。
- 面板开着时再触发动作，收起。
- **打开分两步**（规格第 3 节「分两步显示」）：先向目录要第一步的快照，立刻显示；再在后台要系统的那一步，到了并入。「当前应用」上次是展开的并且有权限，再去读菜单，读的时候标题右边转圈。上次是收起的，不读。
- 系统那一步到达时：已显示的行不重建、不做动画；选中跟着条目走。用户已经按过键、点过或滚过，选中不变、它在屏幕上的位置不变；还没动过，列表停在顶端，选中落到冲突组第一行。
- 分组、次序、默认展开哪些、行上写什么，照规格第 3 节的表。进了冲突组的行不在原组重复。行上的原因直接用目录给的那一句，不自己拼。
- **行内没有按钮。** 去处只在底栏右边写一次，随选中行变。
- **鼠标**：单击选中，双击等于 ⏎；底栏右边的去处能点；点键帽与点这一行别处一样；点组标题收展。没有去处的行点了只选中。
- **键盘**：↑↓、←→ 收展、⏎ 前往、Esc 先清空再收起。
- 冲突成对时两行各自能选中，各有各的去处。
- 查找照规格第 4 节：
  - 打字始终是文字，**不变成键块**。下面的结果跟当前文字走：是一个完整的组合键就反查（只认恰好相等，地球仪位也算），否则按名称筛选；只写修饰键是筛选。
  - 反查按目录给的次序列，第一行之后变灰写「被盖住」，行上不重复键帽，结果末尾有「其他应用的全局快捷键查不到」。
- 每一行的去处照规格第 6 节的表。前往走 `host.reveal` 或目录的「打开系统设置」，然后收起自己。「去允许」传的是 `.permission(.accessibility, for: 本组件)`。
- 查不全时怎么说，照规格第 7 节的表，一个字不多。「其他应用的全局快捷键查不到」永远是列表最末一行，展开哪些组都在。界面里不得出现「没有冲突」「可用」「一切正常」这类话。
- 带地球仪键的键帽写成「🌐⌃F」，用 K01 的显示文字，不自己拼。
- 收起之后什么都不留：不持有快照、不持有菜单内容、没有订阅、没有定时器。再打开重新读。
- 前台是本应用自己时没有「当前应用」一组。
- 旁白：每一行念「名称，键，原因」，键用念法而不是符号；冲突不能只靠颜色，行上有文字（HST-07）。底栏的去处念得出来。
- 用词照界面规格第 2、3 节。界面上说「功能」不说「插件」。
- 测试不显示面板：测模型（分组、筛选、反查、去处、收起后的状态）；视图只做能离屏渲染的检查。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `swift test --package-path Packages/Toolkit --filter ShortcutsMapTests` 通过，至少包含：
  - 冲突组在最前、成对、不在原组重复，两行各自的去处不同；没有冲突时没有这一组
  - 第一步的条目先显示；系统那一步后到，选中的条目不变；用户没动过时选中落到冲突组第一行
  - 「当前应用」收起时不调用菜单读取，展开后才调用；没有权限时那一组里只有一行，去处是「去允许」，传出去的去处带着本组件的编号
  - 打字「cmd f」查的是 ⌘F，再打「5」查的是 ⌘F5，查找框里始终是文字；「ctrl d」与「ctrl delete」各查各的；写全的组合键只认恰好相等；查「F」不出现 🌐F
  - 反查次序；反查没结果的两行文字
  - 规格第 6 节表里每类行的去处各一例；没有去处的行按 ⏎、双击都不前往
  - 「其他应用的全局快捷键查不到」在各组全收起、展开「当前应用」、按名称筛选三种情况下都是最末一行
  - 收起后模型不持有快照和订阅；再次触发动作收起
  - 清单的可选搭配里没有 `host.keyPause`
- [ ] `swift test --package-path Packages/Toolkit --filter DependencyTests` 通过
- [ ] `swift test --package-path Packages/Toolkit --filter WordingTests` 通过
- [ ] `grep -rnE '"[^"]*(没有冲突|一切正常|全部正常|未被占用|插件)[^"]*"' Packages/Toolkit/Sources/Plugins/Shortcuts` 没有输出
