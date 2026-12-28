# U28 截图工具条全部摆出来

指派：opus　　依赖：U14

背景：用户试用后说，截图后的工具要默认全部展示，收进「⋯」不方便（规格决策 52）。

## 范围

要改：`Packages/Toolkit/Sources/Plugins/Capture/Shot/{Shot,ShotToolbar}.swift`；`Tests/CaptureShotTests`、`Tests/CaptureFlowTests`、`Tests/SelectionAccessoryTests` 与 `AppTests/ShotTests.swift` 里受影响的用例；截图的画板 `docs/design/ui2.py`、`docs/design/f_long.py`（只动截图那几块，编辑那几块归 U29）、`docs/design/boards.md`、`docs/design/copy-audit.json`。
不许碰：`Plugins/Capture/Editor`（U29 同时在改）、`Services/Selection`、契约。

## 要点

- 照规格第 10 节「工具栏」。工具栏仍不认别的组件的动作 ID：分组只看 `placement` 的 `group`、`tier`，与动作是不是只要屏幕位置（`.live`）。先排 `primary` 再排 `more`，各自按 `order`：编辑的两层次序号是重叠的，不能只按 `order`。
- 没有东西收起时没有「更多」按钮，也没有空菜单。放不下时照旧从末尾收起；收起的在菜单里次序与外面一致，标注仍是一排图标。
- 两个重拍写字「3 秒」「5 秒」，悬停提示与旁白是全名。
- 键盘 Tab 走得到每一个，停上去显示名称；焦点在按钮增减时不丢。
- 识字、翻译的结果卡挂在下面时工具栏不缩。原来「多出来的空在更多与取消之间」只在卡更宽时成立，没有「更多」时也要成立。
- 选区靠屏幕右边、小选区、全屏模式时，整条都在屏内。

## 完成标准

- [ ] 宽 1024 点及以上的屏幕、全部组件开启时没有「更多」；报告写明整条实际多宽
- [ ] 窄屏用例：收起的一项不少，次序对
- [ ] `CaptureShotTests`、`CaptureFlowTests`、`SelectionAccessoryTests`、`ContractsTests` 通过；应用测试里要屏幕的写明没跑
- [ ] 离屏出图，浅色深色各一张，与更新后的画板 Capture、CaptureDark 逐处一致
