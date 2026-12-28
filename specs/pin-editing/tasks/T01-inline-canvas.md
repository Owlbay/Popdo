# T01 编辑组件：盖在贴图上的画布

指派：opus　　依赖：无

背景：给贴图提供「在原处编辑，完成后还我一张图」的动作。做完后动作可用，但贴图还没接上，界面没有变化。

范围：
- 要改：`Core/Contracts/Identifiers.swift`（入口）、`Core/CommandRouting/CommandRouter.swift`（`handoffEntries`）、`Plugins/Capture/Editor/`（新动作、无边框画布、工具条与样式条）、对应翻译表；测试放 `CommandRoutingTests`、`EditorOffscreenTests`。
- 不许碰：`Plugins/Capture/Pin/`、`Plugins/Capture/Shot/`。
- 可参照：`EditorController`（导出、未保存项、关闭）、`TopBar` 与 `StyleBar`（按钮与样式）、`PinLayout.bar`（避让，移到 `CaptureCommon` 共用时只搬不改行为）、`PinPanel`（不抢前台的浮窗）。

要点：
- `CanvasScrollView.margins` 现在是写死的静态值，直接编辑要零留白。
- Popdo 不在前台时，主菜单的 ⌘Z、⇧⌘Z、⌘C 不会送到这里，窗口要自己处理。
- 圆角、大小与贴图一致，不带阴影：阴影由下面的贴图出。

完成标准：
- [ ] `swift test --package-path Packages/Toolkit --filter '^(ContractsTests|CommandRoutingTests|EditorOffscreenTests)\.'` 通过
- [ ] 编辑窗口原有的离屏测试不改断言就通过
