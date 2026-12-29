# T04 面板停顿后自动翻译，已记住的外接路线自动发送
指派：opus　　依赖：T03

背景：状态机的改动。规格第 3、5 节，第 4 节里「面板怎么知道」一条，决策 10、11、18、19。

范围：
- 改：`Plugins/Translate/Common/`（`RouteInfo.skipsConfirm`、`TranslationRun.proceed(mayAsk:)`，都带默认值）；`Plugins/Translate/API/APIEngine.swift`、`APIComponent.swift`，`Plugins/Translate/Model/ModelEngine.swift`、`ModelComponent.swift`（填 `skipsConfirm`、把 `mayAsk` 传到出口、模型翻译把指令算进指纹）；`Plugins/Translate/Panel/PanelModel.swift`（计时、改回不重发、失败不再试、外部入口不自动外发）、`PanelPreferences.swift`（`autoTranslates`）；`Tests/TranslatePanelTests/`、`TranslateAPITests/`、`TranslateModelTests/`、`TranslateTestSupport/`。
- 不许碰：`PanelComponent.swift` 里除「把调用来源和 `autoTranslates` 交给模型」以外的部分（取词入口在 T05）；`PanelViews.swift` 的布局；各厂商适配器；系统翻译引擎。
- 时钟可注入；测试里不等真实时间。
- 自动开始的那次不许让出口弹框：用 `mayAsk: false`，放不行就回到「待发送」。

完成标准：
- [ ] `make test T=TranslatePanelTests` 通过，覆盖规格验收标准里列的各条
- [ ] `make test T=TranslateAPITests`、`make test T=TranslateModelTests`、`make test T=TranslateFlowTests` 通过
- [ ] `make check` 通过
