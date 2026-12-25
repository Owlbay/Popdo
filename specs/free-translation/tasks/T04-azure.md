# T04 微软翻译

指派：sonnet　　依赖：T01

背景：免费量最大的官方接口，用完就停，不会扣钱。

范围：

- 要改：新建 `Plugins/Translate/Azure/`（`AzureVendor`、`AzureLanguages`）与 `Tests/TranslateAzureTests/`。
- 不许碰：其余全部。
- 可参照：`Plugins/Translate/DeepL/`，结构逐文件照抄。

要点：

- 用 `api-version=2026-06-06`：正文是 `inputs`，回复是 `value` 数组，译文语种字段叫 `language`。不要照网上的 v3 例子写。
- `language` 不给就是自动认；`detectedLanguage` 当作可有可无。
- 错误码是六位数字，前三位是 HTTP 状态。403001 是额度用完，不是没有权限。401 分不出是密钥错还是区域错，照规格写「密钥或区域不对」。
- 区域前后的空白去掉；空的当没填。
- 语言代码与应用内的基本一致；`pt` 是巴西葡语，葡萄牙的是 `pt-pt`，挪威语是 `nb`。

资料：
<https://learn.microsoft.com/en-us/azure/ai-services/translator/text-translation/2026-06-06/translate-api>、
<https://learn.microsoft.com/en-us/azure/ai-services/translator/text-translation/reference/status-response-codes>、
<https://learn.microsoft.com/en-us/azure/ai-services/translator/service-limits>

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过（用词、颜色、按钮名称）
- [ ] `pkgtest.sh <目录> --filter '^TranslateAzureTests\.'` 通过，含规格验收里对它的各条
