# T23 服务与外接请求

指派：opus　　依赖：T02、T03、T06、T07、T08、T09（表单标签的宽度由它改），且 `feat/free-translation` 已合入

范围：`Services/Providers`、`Services/ExternalRequests`、`App/ProviderSettings`、`Plugins/Speech/External`，合入前数过 151 处，合入后重数。

先拆逻辑，**单独一个提交**，不含译文：

- `ProviderDirectory.swift:13` 的 `.incompatible(String)` 会随配置存盘。改存代号，显示时取字。旧值：认得的句子（「认不出样图」「不收图片」「没有选模型」等，从代码里列全）换成代号，认不出的照原样显示。不因此要求用户重新测试。
- `ExternalTranscription.swift:64` 按「，」切错误文字分标题和说明：改成错误自己给出两段。
- 服务的默认名（`ProviderCenter.swift:151-160`）存进了配置。没改过名的显示时现取，改过的不动；判断用「等于任一语言的默认名」。

再照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 「某某额度用完了」一类名字加谓语，每种错误一整句；名字两边按中西文补空格的规则只留给中文。
- 费用说明里的数量用 `Words.locale`。`RequestSummary.swift:62` 把 kB 换成 KB 的做法两种语言各看一遍。
- 状态列宽 76（`ServicesPage.swift:78`）、表单、服务名片的长说明（401 变 677）是重点。
- 发给模型的指令与测试样本（`Providers/Samples.swift:7、14`）、匹配对方返回的词、钥匙串标签注明「不译」。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^(ProvidersTests|ExternalRequestsTests|SpeechExternalTests)\.'` 通过，含旧配置读入的用例
- [ ] `apptest.sh <目录>` 跑「服务表单」「服务页」「外接请求接入」「外接转写接入」通过
