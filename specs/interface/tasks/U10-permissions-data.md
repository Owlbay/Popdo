# U10 权限与数据页（先不接入）

指派：sonnet　　依赖：U02、U03、U07

背景：设计稿有一页「权限与数据」，原来没有任何卡负责。本轮先做其中两样：权限总览，和按组件显示占用并清除。分类占用以后归 T06。接入归 U12。

## 范围

要改的文件：
- 新建 `App/Settings/PermissionsData/`。
- 新建 `AppTests/PermissionsDataTests.swift`，套件「权限与数据」。

不许碰：`App/PluginCenter/`（占用的读取用 `PluginCenterModel` 现有的接口，不改它）；`App/Shell/System/SystemPermissions.swift`；`App/Composition/`；`Packages/`。

可参照：占用的读取与停止 `App/PluginCenter/PluginCenterModel.swift:90`（`path`）、`:122-136`（`start()` / `stop()`）；清除的流程 `PluginCenterDialogs.swift:52-63`；现有的验证 `AppTests/PluginCenterTests.swift:477` `关掉详情或窗口后不再读占用`。

## 照哪些画板

BaseData、BaseDataDark。

## 要点

- 见规格「7.4 权限与数据」。
- 权限行从各组件清单的 `permissions` 汇总：权限名、哪些功能用到、三态之一。打开页面只调 `isGranted` 和「是否问过」，不调 `request`。
- 没问过：只有文字「用到时询问」，没有按钮。问过仍没给：按钮「去允许」，点了打开系统设置。两种都不调用 `request`。
- 每行写哪些功能用到这项权限；用途全文（组件清单里的说明）放悬停提示和旁白。
- 占用空间组：只列有 `storedData` 的组件；一个都没有时整组不显示。现在三个组件都没有，所以用假组件测。
- 页面消失后停止读取占用。

## 要改的现有测试

无。新增「权限与数据」套件，内容见规格 B14。

## 完成标准

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过，含「权限与数据」。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `git diff --stat` 里没有已有文件的改动。
