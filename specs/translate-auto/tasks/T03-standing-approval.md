# T03 外接服务记住确认
指派：opus　　依赖：无

背景：发送边界的改动。让出口能对「翻译用途的文字请求」按服务免询问，并提供「不许问」的调用方式。规格第 4 节、决策 12 至 17。

范围：
- 改：`Services/ExternalRequests/`（`ExternalCenter.confirm` 的判定、`mayAsk`、`RequestSummary` 的勾选框文字、`RequestReviewer.ask` 带回勾选、`ServiceDirectory` 记住与查询、`ExternalRecord` 的标记）；`Shared/RequestReview/`（勾选框）；`Services/Providers/`（存、配置一变即清、删服务即删）；`App/ProviderSettings/`（「发送前不再询问」一行与「恢复询问」）；对应的测试与 `TestSupport/Bench+External.swift`、`Bench+Providers.swift`。
- 不许碰：`Plugins/` 下任何文件（引擎改调用方式在 T04）；`Transport.swift`；凭据与钥匙串。
- 新参数都带默认值，OCR、语音、翻译三处现有调用不改就能编译，行为不变。
- 模型翻译的指令怎样算进「变了就重新询问」：出口这边提供一个由调用方给出的附加指纹（或等价办法），T04 在模型引擎里把指令填进去。
- 新字走 `tr(…)`，跑 `scripts/languages/sync.sh` 并补英文。

完成标准：
- [ ] `make test T=ExternalRequestsTests` 通过，覆盖规格验收标准里列的各条
- [ ] `make test T=OCRExternalTests`、`make test T=SpeechExternalTests`、`make test T=TranslateAPITests`、`make test T=TranslateModelTests` 仍通过（没被改坏）
- [ ] `make check` 通过
