# T01 厂商接口与错误通道

指派：opus　　依赖：无

背景：现有接口是按 DeepL、有道写的，装不下微软的网址参数和区域、没有密钥的自建服务，也没有地方写出处；厂商说得清的错误在公共出口往返时还会丢。先补齐，四家才能同时做。

范围：

- 要改：`Plugins/Translate/Common/{Vendor,Engine,Route}.swift`、`Plugins/Translate/API/{VendorAdapter,APIEngine}.swift`，`Plugins/Translate/Panel/PanelCopy.swift`；`Services/Providers/ProviderKind.swift`（加 `note`、`signUp`、`legal`，并写好四家的定义与次序）；`Services/Providers/ProviderCenter.swift` 只改判断「对方一时不行」的那一行；`Services/ExternalRequests/ExternalError.swift` 只改「本月额度用完」这一句；对应测试目标，连同 `AppTests/TranslateFlowTests.swift` 里写着「本月额度用完」的断言。
- 不许碰：`Core/Contracts`、公共出口的其他文件与行为、DeepL 与有道的目标、应用层代码。
- 可参照：`RequestDraft.query` 与 `ServiceConfiguration.region` 已经有了，只是没有接过来。

要点：

- 新增项照规格「接口」一表，都有默认值；DeepL、有道一行不改就能编译、原有测试原样通过，这是接口没有改坏的证据。
- 网址参数算在确认的内容里：参数不同，旧确认失效。补一条测试证明。
- `needsSecret` 为假且没有密钥时，`authenticate` 收到空串；为真时照旧报密钥无效。
- 错误通道：每次发送的适配器记下自己解析出、并照规格那张小表归一后的 `TranslationFailure`，引擎收到公共错误时优先用它；取消、过期、断网等不是厂商说的，仍按公共错误走。现有那句「再问一次适配器」（正文是空的）随之可以去掉。
- 402 的三处旧断言（`APIEngineTests`、`DeepLFlowTests`、`YoudaoFlowTests`）不改，它们是归一做对了的证据。
- `.refused(文字, 按钮)` 与 `ExternalError.rejected` 互相对应，面板与服务表单都显示这句原文字，不加服务名。现在 `.rejected` 回来会变成「还没配好」，DeepL 密钥与套餐不符的那条测试要一起看，行为有变就写进报告。
- `ProviderCenter` 现在把 500 以上的都当成「对方一时不行」、留着「已验证」。微软的业务码是六位数（400074），会被误认。改成只认 500 到 599，补两条测试：400074 要撤掉「已验证」；HTTP 503 带业务码 503000 时「已验证」留着（在 `VendorAdapter.swift` 里交给公共出口时报 HTTP 状态）。
- `signUp` 与 `legal` 由这张卡填。免责声明逐字抄谷歌署名页：<https://docs.cloud.google.com/translate/attribution>。各家申请页照规格那张表，打开官方页面核对后再写。
- 补一条测试：非 2xx 的「语言不支持」经引擎整路到面板，不变成「出错（400）」。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(TranslateCommonTests|TranslateAPITests|TranslateDeepLTests|TranslateYoudaoTests|TranslateFlowTests|TranslatePanelTests|ProvidersTests)\.'` 通过
- [ ] `pkgtest.sh <目录> --filter '^ExternalRequestsTests\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/翻译整路` 通过
- [ ] `git diff --stat` 里没有 DeepL、有道、契约的源文件，公共出口只有 `ExternalError.swift` 一行
