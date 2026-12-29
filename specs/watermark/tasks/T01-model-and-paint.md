# T01 水印的数据与绘制

指派：opus　　依赖：无

背景：先让文档能带水印、画得对。界面还没有入口，用户看不到变化。

范围：
- 要改：`Plugins/Capture/Editor/Document.swift`、`Painter.swift`、`Canvas.swift`（水印变了要整幅重画，现在只按 `marks` 的变化圈范围）；测试放 `EditorOffscreenTests`。
- 不许碰：`EditorBars.swift`、`Plugins/Capture/Pin/`、`Plugins/Capture/Shot/`。
- 可参照：`Mark.Layer` 的固定层次、`TextLayout` 的排字、`Composer.make`。

完成标准：
- [ ] `swift test --package-path Packages/Toolkit --filter '^EditorOffscreenTests\.'` 通过，含验收标准里绘制、裁剪、撤销、空文字几条
