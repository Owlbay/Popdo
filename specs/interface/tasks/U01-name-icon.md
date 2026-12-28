# U01 改名与应用图标

指派：sonnet　　依赖：无

背景：应用显示名改成 Popdo，换上新图标（现在是斜的粗 p）。只改看得见的名字，标识符都不动，这样用户已有的快捷键和开关不丢。

## 范围

要改的文件：
- `Config/App.xcconfig`：第 4 行 `INFOPLIST_KEY_CFBundleDisplayName` 改为 Popdo；加 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`。
- 新建 `App/Resources/AppIcon.icon`（Icon Composer 文件）。`App/` 是同步文件夹，不用改 `project.pbxproj`。
- 新建 `AppTests/NameTests.swift`，套件「名称与图标」。

不许碰：`Config/App.xcconfig` 第 1、2 行（`PRODUCT_NAME`、`PRODUCT_BUNDLE_IDENTIFIER`）；`Config/AppTests.xcconfig`；`MacToolkit.xcodeproj`；`App/` 下任何 `.swift`（源码里的旧名由 U04、U05、U11、U12 各自改）。

可参照：图形数值的来源 `docs/design/marks.py`、`docs/design/simple.py`。

## 照哪些画板

Main、LogoA。

## 要点

- 名称与图标的全部数值见规格「1 名称与图标」，不重抄。
- `.icon` 满幅画，不自己画圆角底板和阴影。
- 构建后检查 macOS 15 的回退图：若包里没有可用的旧式图标或显示不对，改用 Asset Catalog（规格同一节给了那套数值），并在报告里写明用了哪种。
- 报告里写明：没有在真机上看过访达、系统设置里的名字与图标（那是 U19 的事）。

## 要改的现有测试

无。新增「名称与图标」套件：读 `Bundle.main` 的 `CFBundleDisplayName`、`CFBundleIdentifier`、`CFBundleIconName`，并确认包里有 `Assets.car`。

## 完成标准

- [ ] `xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' test` 全部通过，其中「名称与图标」通过（规格 B03）。
- [ ] `cd Packages/Toolkit && swift test` 全部通过（本卡不该影响它）。
- [ ] `git diff --stat` 只有上面三处。
