# T05 截图、编辑、长截图：复制或保存后通知

指派：opus　　依赖：T01（与 T02–T04 无关：没有接收方时什么都不发生）。`specs/pin-editing`、`specs/watermark` 对 `EditorWindow.swift` 的改动合入之后再动手

背景：三处来源在复制或保存成功后调用 T01 的扩展。做完后只要拖放架开着，截图收场就会自动上架。对应 spec 第 2 节的「上架」表。

范围：
- 要改：`Plugins/Capture/Shot/Shot.swift`（`send` 里复制、保存成功之后）、`Plugins/Capture/Editor/EditorWindow.swift`（`startCopy`、`saveImage` 成功之后）、`Plugins/Capture/Scroll/LongResult.swift`（单张的复制、保存成功之后）；各自的离屏或流程测试。
- 不许碰：`Plugins/Capture/Shelf/`、`Plugins/Capture/Pin/`、三个组件的清单（它们已经声明了交接能力）、`Core/`。
- 可参照：这三处已有的 `handoff.perform` 调用和图片引用的交接、释放写法。

要点：
- 只在「上架」表里写「是」的收场调用；交给钉住、识字、翻译、录制的路径不调用，取消与失败不调用，分段保存不调用。
- 不等结果，不改各自原来的返回值、收场次序和耗时；通知出错不显示任何东西。
- 同一份内容只通知一次：选区每次都通知；编辑窗口记住上次通知时的文档，没改就不再通知（复制后又保存只算一次）；长截图每个结果只一次。
- 图片引用：交出去的是另一份引用，自己手里那份照原来的路径释放。三个组件里都不能出现架子的名字或动作 ID。
- 带上屏幕位置：选区的 `target`，编辑窗口的 `canvas.target`，长截图没有就传空。

测试约束：用记录调用的交接替身，不开会显示的窗口。只跑改到的三个组件各自的离屏目标；`CaptureShotTests`、`CaptureEditorTests`、`CaptureScrollTests` 会弹窗、抢键盘，只在用户离开时跑，没跑就写明。

完成标准：
- [ ] `swift test --package-path Packages/Toolkit --filter '^(SelectionAccessoryTests|EditorOffscreenTests|ScrollOffscreenTests)\.'` 通过，原有断言不改
- [ ] 新用例：「上架」表每一行一个，断言交接替身在 `captured` 入口上收到的次数（1 或 0）；编辑窗口复制两次、中间不改，只收到一次；改一笔再复制，收到第二次；通知失败时复制与保存的结果不变、账本上不多出图片
