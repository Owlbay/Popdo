# U15 编辑画布手感

指派：opus　　依赖：U02、U03

背景：在图上画东西的手感要照设计稿调：画完保持选中、带把手；粗细和字号各三档；马赛克可以一键换成遮挡；编号有预影；裁剪期间不能导出。这张卡只动画布和文档，不动窗口的顶栏与浮条（归 U16）。

## 范围

要改的文件：`Packages/Toolkit/Sources/Plugins/Capture/Editor/` 下的 `Canvas.swift`、`CanvasView.swift`、`Document.swift`、`Painter.swift`、`Geometry.swift`、`Pixelation.swift`、`TextLayout.swift`；`Packages/Toolkit/Tests/CaptureEditorTests/`（`EditingTests.swift`、`PainterTests.swift`、`SessionTests.swift`）。

不许碰：`EditorWindow.swift`、`EditorBars.swift`、`EditorComponent.swift`（归 U16）；`Document.swift:118-119` 的 `Tool.primary`、`Tool.more`（截图选区的首层靠它，次序不能变）；`Plugins/Capture/Shot`、`Pin`；`App/`。

可参照：现有的选中与把手、撤销分组的写法（`Canvas.swift`）；导出 `Painter.swift`。

## 照哪些画板

Editor、EditorDark（画布上的对象与把手）、LongEditCrop、LongEditCropDark、LongEditText、LongEditNumber、LongEditMosaic。

## 要点

- 见规格「11 编辑窗口」的「画布手感」和三档数值表。
- 画完保持选中并带把手；只有按在把手 9 点内才算调整，其他位置照常画新的。改颜色、粗细作用于刚画的对象。
- 三档的数值与默认中档做成画布的数据；不在档上时返回「没有选中的档」，样式条（U16）据此不高亮。
- 「改用遮挡」做成画布的一个操作：选中的马赛克原地换成同范围遮挡（涂抹的换成包住整笔的矩形），一步撤销；没选中时只切工具。按钮归 U16。
- 编号预影：不进文档、不进导出、不算未保存；只重画新旧两小块。
- 裁剪：框与三分线的画法（四角 26 长 4 粗，与选区角标相同）；提供「正在裁剪」的状态，供 U16 停用导出类操作。关窗、换工具仍按现有规则应用裁剪。有两件事不在本卡：「还原整张图」按钮在 `EditorBars.swift:126`，归 U16 去掉；裁剪中停用 ⌘C 也归 U16（画布没有自己的 ⌘C，`CanvasView.swift:357` 的 `copy` 属于文字输入框，没选中文字时转给窗口处理）。
- 黑色保持纯黑。
- 文字输入中的换行把手本卡不做（规格开放问题 3）。

## 要改的现有测试

`CaptureEditorTests/EditingTests.swift`、`SessionTests.swift` 里依赖「画完即取消选中」「默认粗细」的用例（`EditingTests.swift:184-185` 保证「从刚画完那块的角上能接着画」，改写时要留着这层意思）；`PainterTests.swift` 里依赖默认粗细或字号的像素断言。`SpeedTests.swift` 的门槛不许放宽。新增用例见规格 B20 里属于画布的几条：画完保持选中、把手 9 点内外、改颜色粗细作用于刚画的对象、默认中档与不在档上、改用遮挡、编号预影、「正在裁剪」的状态。

## 完成标准

- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过（`AppTests/CaptureFlowTests.swift:171` 的 2 点误差不放宽）。
- [ ] `git diff Packages/Toolkit/Sources/Plugins/Capture/Editor/Document.swift` 里 `Tool.primary`、`Tool.more` 两行没有变化。
