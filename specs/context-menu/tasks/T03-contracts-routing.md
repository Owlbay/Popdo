# T03 契约与路由收文件

指派：opus　　依赖：无

背景：系统服务这个入口现在只许带文字，放宽后访达才交得了文件。这是外部入口的边界，放多了就是安全问题。照规格第 7 节。

范围：

- 要改：`Core/Contracts/Content.swift`（`FileRef.Grant`）、`SearchSource.swift`（与 `lift` 同一处）、`Hosting.swift`（`CommandCenter`）；`Core/CommandRouting/CommandRouter.swift`（`externalKinds` 与新的 `searchToken`）；三个清单 `Capture/Editor/EditorComponent.swift`、`OCR/Vision/OcrComponent.swift`、`Record/GIF/GIFComponent.swift` 各加一个 `.service`；测试 `CommandRoutingTests/EntryTests.swift`、`SearchRoutingTests.swift`、`ContractsTests`，以及因为清单变了而写死的断言。
- 不许碰：`forbiddenExternally`、`ownEntries`、别的动作的入口、`contractVersion`。

要点：

- `searchToken` 在来源没开启时返回 nil，不创建组件实例；写法照 `liftSearch`。
- 新增的协议方法都有默认实现，现有的来源与测试替身不用改就能编译。

完成标准：

- [ ] 路由测试：`.service` 带 `.image`、`.file`、`.video` 时，上面三个动作与 `capture.pin.pin` 能用；带 `forbiddenExternally` 里任一种副作用的一律 `.notAccepted`，逐种列出
- [ ] 测试写死能从 `.service` 进来的动作全集，以后谁多加一个就失败
- [ ] `swift test --filter '^(ContractsTests|CommandRoutingTests|CaptureEditorTests|OCRVisionTests|RecordGIFTests)\.'` 通过
