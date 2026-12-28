# T03 卡片与把手：浮窗、拖出、菜单、键盘

指派：opus　　依赖：T02

背景：给架子一个看得见的样子，并让缩略图能拖出去。卡片与把手两种样式共用同一扇窗，只差「新图到了要不要自己展开」。做完后组件功能完整，但仍没登记进应用。对应 spec 第 3（卡片与把手）、4、7 节。

范围：
- 要改：`Plugins/Capture/Shelf/` 里新增面板、缩略图视图、把手、菜单、拖出的文件；T02 留下的展示者接口接上；清单里补作用域 `shelf` 的固定键；翻译表；测试加进 `ShelfOffscreenTests`。
- 不许碰：`Plugins/Capture/Pin/`、`App/Shell/Search/`（`fix/drag-out-aside` 在改）、`Core/`。贴图里有用得上的摆放算法也不要直接引用，组件之间不能互相导入；要共用就原样搬进 `Capture/Common`，只搬不改行为，并在提交说明里写明。
- 可参照：`PinPanel`（无边框、不激活、不抢键盘、`constrainFrameRect`、让出询问窗）、`PinBar`（悬停按钮、提示）、`SearchPanel` 的 `hold` / `pull` / `lift`（按下先准备、拖过 4 点才起拖、起拖可替换）。

要点：
- 面板平时 `canBecomeKey` 为假；只有「用键盘操作拖放架」之后才接键盘，Esc 交还。
- 起拖做成可替换的闭包，测试里只检查交出去的拖动项（一个文件地址，只许复制），不真的拖。
- 拖起后整扇窗变淡且不接鼠标，结束 0.3 秒后恢复（spec 开放问题 7：真机不行就改成收起，改之前先报告）。
- 菜单里的交接动作取自 `handoff.actions(at: .resultPanel, for: .image)`，不写任何别的组件的动作 ID；对方声明 `replacesSource` 的，成功后这张移出架子。
- 「复制为文件」写的是 T02 的同一个临时文件。
- 透明处不接鼠标；本应用有询问窗或保存面板时排到它后面。
- 旁白名称、自定义操作、把手的名称与值，见 spec 第 7 节。

测试约束：窗口一律用 `Offscreen` 或建了不 `orderFront` 的面板；不调用 `makeKey`、`NSApp.activate`；剪贴板、保存面板、交接都用替身。只跑 `ShelfOffscreenTests`。真机项只登记，不做。

完成标准：
- [ ] `swift test --package-path Packages/Toolkit --filter '^ShelfOffscreenTests\.'` 通过
- [ ] 新用例：四个角的位置都在可见区域内且离边 16 点；超过 60% 高度时可滚动；把手样式下自动上架不展开、主动上架展开；按下前目录空、按下后有文件、拖动项正确；菜单项随交接动作增减；`replacesSource` 的动作成功后移出；键盘各键；旁白名称
- [ ] 往 `docs/status/device-tests.md` 追加 spec「真机」里与卡片、拖出有关的几项
