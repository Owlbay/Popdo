# T16 窗口布局

指派：sonnet　　依赖：T02、T03、T05、T06、T07、T08

范围：`Plugins/Windows/Layout`，137 处。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 设置页 7 列格子（`LayoutTab.swift:24`）每格约 80，最窄约 54；`Right Two Thirds` 要 95，现在会压到邻格。改成最多两行、居中，或按可用宽度减少列数。中文界面仍是 7 列。
- 横屏竖屏叫法不同（左、中、右 与 上、中、下），英文也分两套。
- 「「某某」窗口大小固定」「…的窗口不能移动」（`LayoutNotice.swift`）：有名字和没名字各写一整句。
- `SnapTab.swift:34` 指向系统设置里的名称，用 `systemName`。`Panel/PanelView.swift:24` 的「辅助功能」引用 T06 给的写法，不自己写。
- 分段控件不收缩（`LayoutSettingsView.swift:19`），看拉长版。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^WindowsLayoutTests\.'` 通过或记待补，其中有英文下最窄设置窗每一格不重叠的用例
