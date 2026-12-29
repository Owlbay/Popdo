# T02 水印工具与样式条

指派：opus　　依赖：T01

背景：给出入口和样式条，记住文字与样式。做完后功能可用。

范围：
- 要改：`Plugins/Capture/Editor/` 的 `Document.swift`（`Tool`）、`EditorBars.swift`、`CanvasView.swift`（选中水印时在图上点按不画东西）、`EditorComponent.swift`（偏好）、对应翻译表；规格 `specs/interface/spec.md` 第 10、11 节的工具次序，`specs/native-toolkit/spec.md` 4.2 节；`docs/status/device-tests.md`；测试放 `EditorOffscreenTests`。
- 不许碰：`Painter.swift`、`Plugins/Capture/Pin/`。
- 可参照：马赛克的样式条（分段、滑杆、收窄），`GIFComponent` 读写偏好的写法。

要点：
- 截图选区的入口由 `Tool.more` 自动生成，加进去就有；顶栏默认宽会随之变宽，核对窄屏收起。
- 在文字框里打字时，单字母工具键与 Esc 的规则同画布上输入文字。

完成标准：
- [ ] `swift test --package-path Packages/Toolkit --filter '^(ContractsTests|EditorOffscreenTests)\.'` 通过
- [ ] 中英文、深浅色各离屏出一张样式条的图，没有截断
