# 文本翻译 API 选型与验证

**建议先验证有道和 DeepL，暂缓腾讯云旧接口。** 两者分别覆盖国内应用签名和国际密钥鉴权，能用较少配置验证两种接入方式。已有云平台账号的团队可按授权条件选择其他服务。排序依据是配置与验证成本，译文质量、速度、可用地区、费用和数据留存均未实测。本次只查阅公开文档，没有读取凭据或调用翻译服务。

例如用户在英文报错截图里框出两行，改正一个型号后，只发送选中的一句。要再看第二家译文，用户需重新核对接收方和原文。

```text
本地框选识字 → 编辑和选择原文 → 选一家服务 → 本地检查语言、长度与配置
                                             ↓
               保留原文 ← 取消 ← 展示服务、目标域名、原文、语向和请求次数
                                             ↓ 确认一次
                                    发一次 → 对照译文或显示失败原因
```

## 中国服务

前两列记录官方资料及其缺口。末列是本项目建议。限制均针对列出的接口，账户速率与套餐需另查。

| 服务与依据 | 身份、请求差异与限制 | 适用场景与专项验证 |
|---|---|---|
| [有道智云文本翻译](https://ai.youdao.com/DOCSIRMA/html/trans/api/wbfy/index.html) | 用户配置应用 ID 即 appKey 和应用密钥。客户端生成随机串、秒级时间戳和 v3 签名。输入 q、from、to。长度超过 20 字符时签名输入采用首尾各 10 字符和原长，正文仍发送全文。单次最多 5,000 字符 | 国内短句、OCR 段落。验证 20 与 21 字符、组合字符和时钟偏移。每次重新确认后使用新随机串 |
| [阿里云 TranslateGeneral](https://help.aliyun.com/zh/machine-translation/developer-reference/api-alimt-2018-10-12-translategeneral) · [凭据说明](https://help.aliyun.com/zh/sls/developer-reference/access-key/) | 配置服务地域、AccessKey ID 与 Secret，使用临时凭据时还需 STS Token。通用版单次 5,000 字符，明确源语、目标语、原文与格式。云平台凭据说明只证明通用机制，须另核对账号可用端点和权限 | 适合已有阿里云身份管理的用户。固定纯文本，测试含尖括号、换行和路径的报错能否保持原样。区分凭据过期与翻译权限不足 |
| [火山引擎 TranslateText](https://docs.volcengine.com/docs/machine-translation/text-translation-api?lang=en) | 配置访问密钥 ID 和密钥，使用该页所链签名规范。文档列出服务 translate、区域 cn-north-1、版本 2020-06-01。文本数组总计不超过 5,000 字符。支持专业领域 | 适合术语较多的文档。先验证单段和空行，再验证多段总长度及顺序。专业领域可能改变输出和费用，首版不自动选择 |
| [百度通用翻译文档入口](https://api.fanyi.baidu.com/doc/21) · [领域翻译文档](https://api.fanyi.baidu.com/product/123) | **通用版待核实。** 公开通用页本次未取得完整参数表。领域版确认需 APPID、密钥、随机数、领域和签名，建议单次控制在 6,000 UTF-8 字节以内。该建议只适用于所引领域版 | 有领域词汇需求时再评估。通用版需重新确认端点、签名字段、请求编码、长度单位和开通权限。不得直接套用领域版参数 |
| [腾讯云 TMT 更新历史](https://cloud.tencent.com/document/product/551/17231) · [产品目录](https://cloud.tencent.com/document/product/551) | **暂停旧接口接入。** 第 17 次发布于 2026 年 7 月 8 日列出删除 TextTranslate。历史教程不能证明新账户仍能调用。当前替代文本接口、地域、鉴权和配额待核实 | 在官方明确新入口前不提供密钥填写框。其他产品的图片翻译或媒体翻译不能自动替代文本接口，更不能因此上传原图。此判断仅针对该 TMT 接口 |

## 全球服务

| 服务与依据 | 身份、请求差异与限制 | 适用场景与专项验证 |
|---|---|---|
| DeepL [鉴权](https://developers.deepl.com/docs/getting-started/auth) · [文本接口](https://developers.deepl.com/api-reference/translate/request-translation) | 选择 API Free 或 Pro 并填写 API 密钥，分别对应 api-free.deepl.com 和 api.deepl.com。密钥放授权头。目标语必填，源语可省略。每次最多 50 段，整个请求体上限 128 KiB | 适合个人自带 API 密钥。验证套餐与域名对应、英美英语变体、转义后体积。关闭附加上下文，绝不把同屏其他段落作为提示发送 |
| Google Cloud [鉴权](https://docs.cloud.google.com/translate/docs/authentication) · [配额](https://docs.cloud.google.com/translate/quotas) | Basic v2 可用 API 密钥，Advanced v3 需相应身份授权、项目和位置，不能直接复用 v2 密钥。一般文本 v3 单请求最多 30,000 个 Unicode 码点，v2 上限 100K 字节。官方建议短请求控制在约 5,000 码点 | 简单个人配置优先评估 v2，已有云项目授权再评估 v3。验证项目计费归属、请求格式和简繁代码，明确用纯文本。不要要求用户分发服务账号私钥 |
| Microsoft Azure Translator [身份验证](https://learn.microsoft.com/en-us/azure/ai-services/translator/text-translation/reference/authentication) · [限制](https://learn.microsoft.com/en-us/azure/ai-services/translator/service-limits) | 配置资源端点、订阅密钥。多服务或区域资源还要填写资源区域。另可使用 Microsoft Entra ID。单次翻译按所有目标语累计最多 50,000 字符 | 适合已有 Azure 资源的组织。核对全局与区域配置，按单目标语言发送。测试资源区域填错时能否准确提示，禁止自动遍历区域 |
| Amazon Translate [TranslateText](https://docs.aws.amazon.com/translate/latest/APIReference/API_TranslateText.html) · [AWS 签名](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_sigv-create-signed-request.html) | 配置区域、访问密钥 ID、秘密访问密钥，临时凭据另需会话令牌。采用 SigV4。单次原文上限 10,000 字节。自动识别源语依赖该区域支持 Amazon Comprehend | 适合已有 AWS 身份与区域策略的用户。优先显式选择源语。若开启自动识别，在确认前说明服务依赖，测试多字节超限与令牌过期 |

**一个容易踩坑的例子。** 4,000 个常用汉字约占 12,000 个 UTF-8 字节。只看字符数会放行 AWS 的超长输入。DeepL 还要计算包装文本的请求体。各服务分别预检，未确认字符计数规则时保守提示，禁止静默截断。以上限制不等于免费额度或计费单位。

## 插件与隐私建议

- **独立开关。** translate.api 默认关闭，与 translate.system 和 translate.model 分开。开启、保存设置、打开窗口均不发请求。关闭后注销动作，取消在途任务并忽略迟到结果。已发内容无法撤回。
- **配置。** 只显示所选服务需要的字段。地区、套餐和凭据引用按配置隔离，密钥与临时令牌存入本机钥匙串。使用最小权限身份。服务域名从受控列表选择，跨域重定向中止。网络授权若有需要，单独说明并由用户发起。
- **逐次确认。** 每次仅发送确认过的原文和语向、鉴权、协议所需字段。禁止携带截图、文件路径、来源应用、剪贴板历史、设备标识或额外语境。改字、换服务、换语言、重试均使旧确认失效。超限先让用户选择短段，每次单独发送。连接测试也展示待发样文并确认，提醒可能计费。
- **错误处理。** 分开显示凭据无效、权限不足、语向不支持、超长、限流、余额不足、断网与服务错误。即便 HTTP 成功也检查业务错误码。超时提示可能已计费，不自动重试、切换供应商或切换模型。日志不留原文、译文、密钥、完整网址和响应正文。

## 建议验收表

| 阶段 | 操作 | 通过条件 |
|---|---|---|
| 离线配置与路由 | 用虚构配置依次切换服务，打开、关闭插件，取消确认 | 零网络请求。密钥未串用，禁用项无可执行入口，资料缺失项不能提交 |
| 本地测试替身 | 原图放入两个不同标记，只确认其中一段。模拟延迟、限流、返回错误、重定向和取消 | 每次确认最多一次翻译请求，检查请求中只有所选段和必要参数。失败保留原文，关闭再开启后旧响应不能覆盖结果 |
| 长度与语言 | 各上限前一单位、正好上限、超过一单位分别测试，加入表情、组合字、换行和双引号 | 依据对应单位决定是否放行，超限无请求。简繁、地区变体和自动识别不可用时明确提示 |
| 未来授权联调 | 账号持有人主动选择某一服务，确认发送无隐私的测试句，核对服务端用量与译文 | 记录版本、地域、语向、请求次数、耗时和计费单位，原文与密钥不进报告。未完成前仅标候选 |
| 未来质量比较 | 相同语向各取 5 条界面消息、5 条技术报错、5 条自然语言，每次确认后送测，隐藏品牌交叉评分 | 分列误译、漏译、型号保留、换行保留和响应时间。未开通或不可达的服务单列，避免把覆盖不足当成质量差 |

上线前按实际账号重新核对服务协议、地区可用性、数据处理与保留政策、配额和价格。配置区域本身不能证明所有处理都留在当地。

## 2026-12-25 复核

只记这次在官方页面上查到的，与上文不一致时以这里为准。没有调用任何翻译接口。怎么接见[免费额度的翻译服务](../../specs/free-translation/spec.md)。

| 服务 | 查到的 | 来源 |
|---|---|---|
| 谷歌 Cloud Translation | 每月前 50 万字符免费，以最多 10 美元抵扣发放，Basic 与 Advanced 共用，不结转。超出后每 100 万字符 20 美元。必须开结算 | [定价](https://cloud.google.com/translate/pricing)、[设置](https://docs.cloud.google.com/translate/docs/setup) |
| 同上，每日上限 | 默认不限，可以调低，改了最长 24 小时后才生效。到了上限报 403 `Daily Limit Exceeded`。另一页提醒：封顶有延迟，应留余量 | [配额](https://docs.cloud.google.com/translate/quotas)、[封顶](https://docs.cloud.google.com/apis/docs/capping-api-usage) |
| 同上，署名 | 译文旁必须放它提供的「由 Google 翻译提供支持」图，不得改动。应用说明里要写明用了谷歌翻译 | [署名要求](https://docs.cloud.google.com/translate/attribution) |
| 微软 Azure Translator | F0 档每月 200 万字符免费，标准翻译与自定义训练合计。用完返回 403001。国际版定价页没有写超出后收不收费 | [定价](https://azure.microsoft.com/en-us/pricing/details/translator/)、[错误码](https://learn.microsoft.com/en-us/azure/ai-services/translator/text-translation/reference/status-response-codes) |
| 同上，账号 | 注册要电话和信用卡或借记卡。试用 30 天后要转成即付即用，否则停用 | [Azure 账户](https://azure.microsoft.com/en-us/pricing/purchase-options/azure-account) |
| 同上，接口 | 2026-06-06 版已正式发布，与 v3 不兼容，有迁移说明。单次最多 1,000 段、50,000 字符 | [接口](https://learn.microsoft.com/en-us/azure/ai-services/translator/text-translation/2026-06-06/translate-api)、[迁移](https://learn.microsoft.com/en-us/azure/ai-services/translator/text-translation/how-to/migrate-to-2026-06-06)、[限制](https://learn.microsoft.com/en-us/azure/ai-services/translator/service-limits) |
| 小牛翻译 | 每天免费 100 积分，约 20 万字符，当天有效。用完要另买积分或流量包，不足时返回 13001。单次最多 5,000 字符。原文一般在它的服务器上保留 3 个月 | [价格](https://niutrans.com/price/)、[接口](https://niutrans.com/documents/contents/transapi_text_v2)、[常见问题](https://niutrans.com/documents/contents/question/9) |
| LibreTranslate | 自己装的默认不限次数与长度，密钥选填，默认端口 5000。官方的托管服务收费 | [接口](https://docs.libretranslate.com/api/operations/translate/)、[安装](https://docs.libretranslate.com/guides/installation/)、[托管服务](https://portal.libretranslate.com/) |
| DeepL | 免费档 API Developer 是累计 100 万字符，用完不重置，要继续用须升级到 Growth。API Free（每月 50 万字符）与 API Pro 已不能再购买。免费档的条款保留永久存储原文与译文的权利 | [方案](https://support.deepl.com/hc/en-us/articles/360021200939-DeepL-API-plans)（正文 2026-10-02，取自帮助中心的[公开 JSON](https://support.deepl.com/api/v2/help_center/en-us/articles/360021200939.json)）、[条款](https://www.deepl.com/en/pro-license) |
| 同上，密钥 | 文档写 API Free 的密钥以 `:fx` 结尾，用 `api-free.deepl.com`。没有提到 Developer 的密钥带不带、用哪个主机 | [鉴权](https://developers.deepl.com/docs/getting-started/auth) |

**腾讯云旧接口（TMT 文本翻译）正在退市，不接。** 上文「待核实」的部分已查到：

| 日期 | 变化 | 来源 |
|---|---|---|
| 2026-07-08 | 接口文档删除 `TextTranslate` | [更新历史](https://cloud.tencent.com/document/product/551/17231) |
| 2026-10-01 | 停发免费资源包，已领的在有效期内仍可用。每秒请求数上限开始逐月缩减 | [公告 2448](https://cloud.tencent.com/announce/detail/2448) |
| 2027-01-31 | 文本翻译停售 | [公告 2482](https://cloud.tencent.com/announce/detail/2482) |
| 2027-07-31 | 停止全面支持 | 公告 2482 |
| 2027-10-01 | 每秒请求数上限归零，接口不可用 | 公告 2448 |
| 2030-12-31 | 停止所有服务。与上一行说法不一，两份公告都没有解释 | 公告 2482 |
