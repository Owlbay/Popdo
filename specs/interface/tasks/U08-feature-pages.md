# U08 功能页与「功能」总页（先不接入）

指派：opus　　依赖：U02、U03、U07、U11

背景：插件中心要拆成两样：每个功能自己的一页（开关、组件、动作与快捷键、状态），和一张只在出问题时出现的「功能」总页。这张卡把两种页面做出来并单独测试，接入归 U12。

## 范围

要改的文件：
- 新建 `App/Settings/Features/`（功能页、总页的视图）。
- `App/PluginCenter/PluginCenterModel.swift`：只许新增（例如「有进行中的任务或占着资源」的判断、组件图标）。已有的属性和方法不改不删，旧页面要继续能用。
- 新建 `AppTests/FeaturePageTests.swift`，套件「功能页」。

不许碰：`App/PluginCenter/PluginCenterPage.swift`、`ComponentDetailView.swift`、`PluginCenterDialogs.swift`；`App/Composition/`；`App/Shell/`；`App/ShortcutSettings/`（键帽录入用 U11 做好的控件，不改它）；`Packages/`。

可参照：现有的行与状态 `PluginCenterModel.swift:22-45`（`ComponentRow`）；先勾选组件的页面 `PluginCenterPage.swift` 里的 `ChooseComponentsView`；测试里搭假功能的办法 `AppTests/PluginCenterTests.swift:83-120`。

## 照哪些画板

SettingsShot、SettingsShotDark、NoPermission、BasePluginStates、States 上半（组件行的各种状态）、BaseRecovery、BaseRecoveryDark。

## 要点

- 功能页见规格「7.2 功能页」，总页见「7.3」。行内各状态的文字与按钮照 7.2 的表。
- 动作行右侧的键帽与快捷键页是同一个控件、同一份绑定（用 U11 的 `ShortcutModel`）。
- 「运行中」的口径：有进行中的任务或占着资源。旧的 `ComponentRow.isRunning`（`PluginCenterModel.swift:30`）不改，新加一个判断。
- 重置入口两处：组件行右键菜单、标题栏「更多」。
- 缺权限分两种（规格 7.2）。问过仍没给：页顶警告条，用到这项权限的组件行有橙三角和「去允许」，点了打开系统设置。没问过：没有警告条，没有三角。两种都不调用 `PermissionAccess.request`。
- 运行中、已暂停、关闭但留有数据三种行内状态本卡不做，现在没有组件会出现它们。
- 页面不自己启动、停止 `PluginCenterModel` 和 `ShortcutModel`（现在由各页的出现和消失来启停）。本卡的页面只读它们；谁来启停由 U12 定。测试里自己调 `start()`。
- 询问（清除、重置、未保存）沿用 `PluginCenterModel` 现有的流程，本卡不改它们的文案。
- 恢复模式下总页不建实例。

## 要改的现有测试

无（旧的「插件中心」套件原样通过）。新增「功能页」套件，内容见规格 B12，以及 B28 里属于页面的部分（总页在恢复模式、有冲突项、开关设置损坏时的内容；恢复模式下不建实例）。

## 完成标准

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过，含「功能页」；「插件中心」套件一条未改。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `git diff App/PluginCenter/PluginCenterModel.swift` 只有新增行。
