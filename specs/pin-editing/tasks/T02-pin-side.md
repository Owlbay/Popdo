# T02 贴图组件：交出去、换回来

指派：opus　　依赖：T01

背景：把铅笔接到新动作上，完成后原地换图。做完后整个功能可用。

范围：
- 要改：`Plugins/Capture/Pin/`、`Editor/EditorComponent.swift` 里 `capture.editor.open` 在 `.pinMenu` 的叫法（`entryTitles`）、对应翻译表；测试放 `PinOffscreenTests`、`CapturePinTests`、`AppTests/CaptureFlowTests.swift`；规格 `specs/interface/spec.md` 第 12 节、`specs/native-toolkit/spec.md` PIN-03、`docs/status/device-tests.md`。
- 不许碰：`Plugins/Capture/Shot/`、编辑组件的画布。
- 可参照：`PinComponent.hand`、`run`（占用与失败说明）、`Tests/CapturePinTests/Table.swift` 的 `Peer`（扮演编辑器）。

要点：
- 图片换了，贴图的窗口、编号、位置、缩放、不透明度都不变；旧图的引用当场释放。
- 「状态」表里由贴图负责的几行，都要有用例。

完成标准：
- [ ] `swift test --package-path Packages/Toolkit --filter '^PinOffscreenTests\.'` 通过
- [ ] 用户离开电脑时，`swift test --package-path Packages/Toolkit --filter '^CapturePinTests\.'` 通过
