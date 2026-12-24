# K08 面板外壳

指派：sonnet　　依赖：无

背景：搜索面板的窗口行为（不激活本应用、能收键盘、失去键盘就收起）写在应用层，包内的组件用不了。新面板要一模一样的行为（规格第 3 节）。这张卡在共享外观里做一个可复用的外壳（F8），只管窗口行为，不管里面画什么。

范围：

- 要改：新建 `Packages/Toolkit/Sources/Shared/Look/FloatingPanel.swift` 与 `Packages/Toolkit/Tests/LookTests/FloatingPanelTests.swift`。
- 不许碰：`App/Shell/Search/SearchPanel.swift`（搜索要不要改用这个外壳由那边决定）、`Look` 里现有的文件。
- 可参照：`App/Shell/Search/SearchPanel.swift` 的窗口设置和它的 `place()`；`Packages/Toolkit/Sources/Shared/Look/FloatingBar.swift`。

要点：

- 行为与搜索面板一致：不激活本应用；能成为键盘窗口；浮在普通窗口之上；跟到当前桌面，全屏应用上也能出现；标题栏透明、三个按钮隐藏但响应 ⌘W；失去键盘就收起（可关掉，给测试用）。
- 位置规则与搜索面板一致（鼠标所在的屏幕，同一个水平与垂直位置），宽度与最大高度由调用方给。
- 高度随内容变，由调用方告知；外壳不反推内容尺寸。
- Esc 交给调用方决定（新面板是先清空再收起）。
- `Look` 只许用系统框架，不导入本仓库任何目标。全应用激活自己只有一处（`NSApp.comeForward()`），这里不许出现任何激活调用。
- 测试不显示窗口：只建对象、查属性，不调用显示。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `swift test --package-path Packages/Toolkit --filter LookTests` 通过，新增：样式里有「不激活」；能成为键盘窗口、不能成为主窗口；层级与搜索面板相同；给定屏幕和尺寸算出的位置与搜索面板的规则一致
- [ ] `swift test --package-path Packages/Toolkit --filter DependencyTests` 通过（含「外观目标不依赖本仓库」「激活本应用只走一处」）
