# T08 登记、DeepL 说法、上级规格

指派：sonnet　　依赖：T03–T07

背景：把做好的四家接进应用，并让文档与实际一致。

范围：

- 要改：`App/Composition/Translate/Vendors+Registration.swift`（四行）；`Plugins/Translate/DeepL/DeepLVendor.swift` 与 `ProviderKind.deepL`（费用一句、`note`、`signUp`，以及决策 9 的密钥核对；连同 `DeepLVendorTests`、`DeepLFlowTests`、`RequestReviewTests` 里写着旧话的断言）；`specs/native-toolkit/design/translate.md`；`Services/ExternalRequests/RequestSummary.swift` 只改 `ServiceFee.quota` 那句文字为「计入免费额度」；`Verification/StageReports/combos.json` 与 `Tests/ReleaseMatrix/MatrixTests.swift` 里的翻译名单；`README.md`；谷歌出处图放进应用资源；`specs/native-toolkit/spec.md` 5.5 节（建议首批那一段、API-01、API-02、服务表）与第 8 条决策、待定 5；`docs/research/08-translation-apis.md` 末尾补「2026-12-25 复核」一节；应用测试。
- 不许碰：四家的实现、界面代码。

要点：

- `AppTests/TranslateFlowTests.swift` 写死了五种类型的名单，改成九种，次序：DeepL、有道、谷歌、微软、小牛、LibreTranslate、模型接口、PaddleOCR、whisper.cpp。
- 裁剪组合：`combos.json` 里 `translate.api` 的目标加上四家；`MatrixTests` 里跟着 `TranslateAPI` 走的由两家改成六家。
- `translate.md`：「计入每月额度」与「本月额度用完」各改成规格里的说法；密钥核对那两处改成只拦「带 `:fx` 却选 Pro」；第 5 节补 `.refused`；接口代码块补 `query`、`region`、`needsSecret`、`credit`。
- DeepL 的说明、费用与申请入口照规格。
- `README.md` 写明「谷歌翻译由 Google Translate 提供」并链接 Cloud Translation，这是署名页的要求。
- 谷歌的图放进资源 `GoogleTranslateCredit`，用它署名页提供的原文件，不重画；下载前先告诉主会话文件名、来源与大小，由主会话问过用户再取。没拿到就先用文字。
- 复核一节只写查到的与来源，不写推测。腾讯旧接口写明停发免费额度与停售日期。
- 应用测试写进 `AppTests/TranslateFlowTests.swift`，`reply` 里补谷歌、小牛的合成回复：换用谷歌、小牛时译文下有出处，换回系统翻译就没有；谷歌没有「钉住」；旧的 DeepL、有道服务不用重填。
- 再加一条应用测试：`vendors` 里每一家都能在「添加服务」里看到，编号不重复。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/翻译接口接入 -only-testing:AppTests/服务表单 -only-testing:AppTests/翻译整路` 通过
- [ ] `pkgtest.sh <目录> --filter '^(TranslateDeepLTests|TranslateFlowTests|RequestReviewTests|ContractsTests|ReleaseMatrix)\.'` 通过
