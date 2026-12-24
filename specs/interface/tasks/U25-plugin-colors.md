# U25 各插件换用颜色名

归属：底座　　指派：sonnet　　依赖：U24；剪贴板、识字、翻译、语音、录制、窗口、搜索、长截图、查快捷键的界面都已合入底座

背景：各插件是在主题之前写的，界面色各抄了一份。等它们都合入后由这一张卡统一换掉，各组不用各改各的。合入前各组照常写，不因主题停工。

## 范围

要改的文件（只改颜色，不改排版和行为；行号以合入后的为准）：

| 插件 | 文件 | 自写的颜色 |
|---|---|---|
| 剪贴板 | `Clipboard/History/Panel/HistoryPanelView.swift`，设置区 | `control`、`chosen`、`menu` |
| 识字 | `OCR/Vision/{ReviewStrip,ReviewView,ReviewList,OriginalView}.swift` | `reviewCard`、`reviewStage`、`reviewBar`，编辑中的行底 |
| 翻译 | `Translate/Panel/{PanelControls,PanelViews}.swift` | `panelBar`、`sourcePane`、`targetPane`、`control`、`quiet`、`hint` |
| 语音 | `Speech/Dictation/{StripView,ReviewView}.swift` | 收音圆标；`PanelButtonView` 的 `look: .secondary` 与颜色无关，改名 `.plain` |
| 录制 | `Services/LiveCapture/Bars/`、`Framing/`，`Record/` | `track`、`picked`、`slot`，压暗 |
| 窗口 | `Windows/Layout/Settings/LayoutTab.swift` | `control` |
| 搜索 | `Search/Files/Settings/ExcludeSection.swift`，应用的设置区 | `fill` |
| 长截图 | `Capture/Common/LongOverview.swift`，`Capture/Scroll/` | `side` |
| 查快捷键 | `Shortcuts/Map/` | 合入后看 |

另改 `Packages/Toolkit/Tests/ContractsTests/ColorNamesTests.swift`：扫描范围扩到全部源码，补例外表；仍只跳过 `Sources/TestSupport` 与 `Look/` 的四个颜色数据文件。合入后才出现的新界面（录制完成窗、长截图完成窗、窗口布局面板等）一并在内，以扫描结果为准，不以上表为限。

不许碰：`Look/`、`App/`、U24 改过的目录。

## 照哪些画板

各插件自己的画板，浅深各一遍，默认主题下不能变样。规格「先看这里」列出的差异除外。

## 要点

- 名字对照见规格第 2 节。翻译的 `hint` 并入 `quiet`。
- 翻译窗里长期留着的图标现在用绘制闭包上色，换主题不会重画：改成模板图加 `contentTintColor`。
- 识字原图上的框改用固定值 `#9A5B00`，不再借 `warning` 加固定浅色外观。
- 听写条的收音圆标改用 `recordingRed`，去掉强设浅色外观。
- 长图概览黄框外圈由 50% 并到 `brandOutline` 的 55%。
- 「各抄一份取色函数」的注释（「Look 没有公开它」）一起删掉。

## 要改的现有测试

只改断言了旧名字的地方。

## 完成标准

- [ ] 规格 C10 通过：扫描范围是全部源码，没有「待迁移」一类的例外。
- [ ] 每个插件的主要窗口、浮条、设置区，用 `Offscreen` 验证「先建后换」与「直接建」一样，浅深各一次。
- [ ] 剪贴板缩略图、识字与长截图的输出在三套主题下逐像素相同（规格 C12 的其余部分）。
- [ ] 不要屏幕：`swift test` 全部通过。
- [ ] 要屏幕，由主会话在用户离开电脑后跑：应用测试全量通过。builder 不跑，在报告里写「待主会话跑」。
