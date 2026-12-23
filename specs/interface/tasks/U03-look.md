# U03 共享外观 Look

指派：opus　　依赖：无

背景：品牌色、浮条、警告条、键帽、卡片组、设置行会被选区、三个截图组件和 App 同时用到。先做成一个只依赖系统框架的目标，后面的卡直接拿来用，不各写一套。

## 范围

要改的文件：
- 新建 `Packages/Toolkit/Sources/Shared/Look/`。
- `Packages/Toolkit/Package.swift`：加目标 `Look`（只依赖系统框架，不能用会自动带上 `Contracts` 的 `service()` 写法）和测试目标 `LookTests`；把 `Look` 加进产品 `Toolkit`；给 `Selection` 以及 `component("CaptureShot"…`、`component("CaptureEditor"…`、`component("CapturePin"…` 三行（`Package.swift:41-43`）加上 `"Look"`。
- `Packages/Toolkit/Tests/ContractsTests/DependencyTests.swift`：放行规则。
- 新建 `Packages/Toolkit/Tests/LookTests/`。

不许碰：`Sources/Core`、`Sources/Services`、`Sources/Plugins` 下的任何源码（本卡只提供，不替换别人的用法）；`App/`。

可参照：现有浮条的画法 `Sources/Services/Selection/OverlayParts.swift:152` 起的 `ToolbarContainer`；现有键帽的样子 `App/ShortcutSettings/ShortcutsPage.swift`。

## 照哪些画板

Tray（品牌图形）、SettingsShot、SettingsKeys（卡片组、行、键帽）、NoPermission（警告条）、Capture（浮条）。深色对照同名 Dark 画板。

## 要点

- 内容与数值见规格「4 外观常量」：品牌色与状态色、浮条、警告条、键帽（含虚线「+」）、卡片组、设置行、品牌图形（一横一点，可按给定尺寸画成模板图；另给「需要处理」用的一横加橙三角，不是模板图，颜色由调用方按深浅给，见规格第 5 节）。
- 同时提供 AppKit 与 SwiftUI 两种用法的，只做后面的卡确实要用的：浮条底板与条内按钮（AppKit，选区、编辑、贴图用）；警告条、键帽、卡片组、设置行（SwiftUI，设置用）；颜色两边都给。
- 「降低透明度」「增强对比度」打开时，浮条用不透明底并保留描边。
- 依赖检查怎么改（`DependencyTests.swift:43-50`）：Services 层现在只许导入 `Contracts` 和别的服务。改成另外放行 `Look` 这一个名字；加一条新检查：`Look` 的源码不导入本仓库任何目标。其余规则原样。
- 品牌黄不要做成「强调色」的别名：它只在规格列出的几处使用。

## 要改的现有测试

- `DependencyTests.swift` 的 `各层只依赖允许的层`（放行 `Look`），并新增一条 `外观目标不依赖本仓库`。
- 新增 `LookTests`：深浅两套颜色取值；键帽、警告条的尺寸；浮条在「降低透明度」下的底。

## 完成标准

- [ ] `cd Packages/Toolkit && swift test` 全部通过，其中「依赖方向」套件通过（规格 B05）。
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] `grep -rn "^import" Packages/Toolkit/Sources/Shared/Look` 只出现 AppKit、SwiftUI、Foundation、CoreGraphics。
