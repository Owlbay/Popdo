# K06 定位到设置里的某一行

由 [F01](../../native-toolkit/tasks/F01-contracts.md)（协议与能力 `.reveal`）、[F06](../../native-toolkit/tasks/F06-settings.md)（实现与切页）、[F09](../../native-toolkit/tasks/F09-hotkeys.md)（快捷键页里滚到那一行）完成；页内落点的几处细节归 [K12](K12-shortcuts-page.md)。本卡不单独派。

对照：

| 原来要求 | 归谁 | 说明 |
|---|---|---|
| 去处的枚举、协议、能力 `host.reveal` | F01 | `RevealTarget` 的 `.shortcuts`、`.shortcut(动作)`、`.component(组件)` |
| 实现、登记；设置窗开着且停在别的页时也能跳 | F06 | `App/Shell/System/SettingsReveal.swift` |
| 去某功能的页 | F06 | `.component` 落在所属功能页，只定位，不替用户开启 |
| 滚到那一行 | F09 | 它写的是「滚到并标出某个动作那一行」 |
| 清掉残留的查找词；退出「固定按键」子页；键盘焦点落在那一行；不进入录入 | K12 | F09 没有写 |
| 样子与用户自己点选这一行完全相同，不新增样式 | K12 | F09 的「标出」没说用哪种样式，K12 定死为现有的选中样式 |
| 页面第一次出现之前设的选中也要滚到 | K12 | F09 没有写 |
| 动作不在页里时停在页头，不报错 | K12 | F06 只写了「目标页还没交付时只打开设置窗」 |
| 「去允许」：没问过、问过没给都先出宿主的说明窗，用途取该组件清单里的那一句 | K09 | 用能力 `.permissions` 的 `request`（F08）。不用 `.reveal(.permission)`：它对问过没给的直接打开系统设置，少了规格第 8 节的说明窗，也没有写用途从哪个组件取 |
