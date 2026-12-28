# 翻译服务的配置跳转

状态：已完成（2026-12-28），开放问题按默认。只剩登录后各家链接的落点没核对，步骤在[真机清单](../../docs/status/device-tests.md)的「服1」

上级规格是 [native-toolkit](../native-toolkit/spec.md) 的 PLG-02、SVC-01 至 SVC-06，与 [free-translation](../free-translation/spec.md)。这里只写新增与改动，没写的照上级。

## 目标

给想在翻译里多加几家服务的人：在「翻译」页点一下就开始填，在表单里点一下就到拿密钥的网页。

以添加 DeepL 为例（「翻译接口」已打开）：

| | 现在 | 做完后 |
|---|---|---|
| 入口 | 「添加服务…」只在一家都没配时出现，加过一家就没了 | 开着就一直在 |
| 到表单 | 跳到「服务」页 → 点「添加…」→ 在混着识字、语音的列表里找 → 继续 | 直接弹出只列翻译接口的列表 → 继续 |
| 拿密钥 | 「去申请」到方案页，要自己找密钥在哪；有道没有链接 | 「去申请」与「查看密钥」各到对应的那一页，有道也有 |

## 非目标

- 不改识字、语音输入的「添加服务…」。接口留好了，它们以后要用只改调用处。
- 不改「服务」页自己的「添加…」，它照旧列出全部类型。
- 不在「翻译」页里另做一份服务列表或表单。
- 不自动填密钥，不读剪贴板，不接各家的登录授权。
- 不自动把新加的服务设为首选（SVC-01）。

## 约束

- 打开表单、点链接都不发任何翻译或探测请求（SVC-03）。链接只在用户点了才用默认浏览器打开，网址是写死的 https，不带用户的任何内容。
- 跳转只定位，不替用户打开组件开关（现有规则，`SettingsSectionTests` 有断言）。
- 已经有一张表单在填时不换掉它，里面的内容会丢（现有规则）。
- 翻译插件不依赖「服务」页的代码，只经过契约里的 `RevealTarget`。

## 设计

### 关键流程

```mermaid
flowchart LR
    A["翻译页<br/>翻译接口 · 添加服务…"] -->|"限 6 家翻译接口"| C[选类型]
    B["翻译页<br/>模型翻译 · 添加服务…"] -->|"只有模型接口一种"| D[填表]
    C --> D
    D -->|去申请 / 查看密钥| W[浏览器：那一家的网页]
    D --> E[测试、添加]
    E --> F["停在服务页，标出翻译的首选"]
```

### 接口

| 位置 | 改动 |
|---|---|
| `Contracts` 的 `RevealTarget` | 新增 `case addService(purpose: String, kinds: [String] = [])`。`purpose` 用 `ServicePurpose` 的原始值，`kinds` 用服务类型编号，空表示这个用途的全部类型。原有的 `.services(purpose:)` 不变 |
| `SettingsLanding` | 新增 `adding: [String]?`，nil 是不添加 |
| `SettingsRouter` | `.addService` 打开 `services` 页，`anchor` 是用途，`adding` 是 `kinds` |
| `ProviderSettingsModel` | 能按用途与类型编号开始添加；`Sheet` 记住这次能选的类型与用途，选类型的列表从 `Sheet` 取 |
| `ProviderKind` | 新增 `keys: URL?`，默认 nil：已有账号时去哪里看密钥。`signUp` 的含义不变 |

「服务」页收到 `adding` 时：

| 情况 | 结果 |
|---|---|
| 能选的不止一种 | 弹出「添加服务」，只列这些，停在第一种 |
| 只有一种 | 跳过选类型，直接是它的表单 |
| 一种也没有（编号不认得，或这个版本没有） | 只标出那个用途，不弹空列表 |
| 已经有表单或列表开着 | 原样不动 |
| 用途不认得 | 只打开「服务」页 |

- 从这里添加的服务，表单的「用于」预选跳转带来的用途。模型接口能用于多种用途，现在默认取第一种（识字），不改的话从翻译页加出来的是识字服务。用户仍可以改。
- 「服务」页已经开着时再跳过来，同样要弹出。
- 弹出与标出用途同时生效：表单收起后，「翻译」的首选那一行仍有标记，用户接着就能选。

### 「翻译」页的两个按钮

「翻译接口」「模型翻译」行尾的「添加服务…」：组件开着就显示，不再看有没有配置过。

- 翻译接口：`.addService(purpose: "translate", kinds: 已登记的全部厂商编号)`
- 模型翻译：`.addService(purpose: "translate", kinds: ["model"])`

### 表单里的链接

「去申请」后面加「查看密钥」（英文 `View API Key`），样式与「去申请」相同，没有 `keys` 的不显示。次序是「去申请」「查看密钥」「免责声明」。

| 服务 | 去申请 `signUp` | 查看密钥 `keys` |
|---|---|---|
| DeepL | `https://www.deepl.com/pro#api`（不变） | `https://www.deepl.com/your-account/keys` |
| 有道 | `https://ai.youdao.com/console/#/app-overview/create-application`（新增） | `https://ai.youdao.com/console/` |
| 谷歌翻译 | `https://console.cloud.google.com/apis/enableflow?apiid=translate.googleapis.com` | `https://console.cloud.google.com/apis/credentials` |
| 微软翻译 | `https://portal.azure.com/#create/Microsoft.CognitiveServicesTextTranslation` | 无：密钥在用户自己建的资源里，没有固定网址 |
| 小牛翻译 | `https://niutrans.com`（不变） | `https://niutrans.com/cloud/api/list` |
| LibreTranslate | 安装说明（不变） | 无 |
| 模型接口、PaddleOCR、whisper.cpp | 无 | 无：地址由用户填，不知道是哪一家 |

新网址 2026-12-28 从各家官方文档里取得：[DeepL](https://developers.deepl.com/docs/getting-started/auth)、[有道](https://ai.youdao.com/doc.s)、[谷歌启用接口](https://docs.cloud.google.com/translate/docs/setup)与[密钥](https://docs.cloud.google.com/docs/authentication/api-keys)、[微软](https://learn.microsoft.com/en-us/azure/ai-services/translator/how-to/create-translator-resource)、[小牛](https://niutrans.com/documents/contents/trans_text)。登录以后的样子没有核对，需要用户的账号。

### 数据

不改存储格式，旧服务原样可用。

## 已拍板决策

| # | 决策 | 理由 |
|---|---|---|
| 1 | 默认，可改。「跳转」两种都做：应用里直达添加表单，表单里直达拿密钥的网页 | 需求没说是哪一种，两段路都绕；两张卡互不依赖，不要哪种就删哪张 |
| 2 | 默认，可改。截图只当作参考样式（标题旁放跳转和「+」），不改文件搜索的设置 | 截图是另一款应用的「文档搜索」页，文字说的是翻译 |
| 3 | 新增跳转目标，不给 `.services` 加参数 | 「服务设置…」也用 `.services`，它要的是看设置，不能弹表单 |
| 4 | 从「翻译接口」进来不列模型接口 | 模型接口归「模型翻译」管，那个开关可能关着，加了也用不了 |
| 5 | 按钮在组件关着时不显示 | 关着时加好了也用不了；替用户打开又违反「只定位」。见开放问题 1 |
| 6 | 添加完停在「服务」页，不跳回「翻译」页 | 下一步通常是设首选，就在这一页 |
| 7 | 谷歌、微软的「去申请」从产品介绍页改到控制台 | 介绍页上还要再找入口；要不要绑卡、怎样收费，表单说明已经写了 |

## 开放问题

| # | 问题 | 不决定时的默认 |
|---|---|---|
| 1 | 「翻译接口」「模型翻译」默认关着，关着时「翻译」页上看不到「添加服务…」。要不要关着也显示，添加成功后自动打开那一项？这会给「只定位，不替用户开」开一个例外 | 不要，先开开关再添加 |
| 2 | 翻译窗的服务菜单里只有「服务设置…」，要不要再加一项「添加服务…」？ | 不加 |

## 验收标准

`pkgtest.sh`、`apptest.sh` 由主会话给，用法与「通过」怎么算见 [shortcut-map 的约定](../shortcut-map/tasks/README.md)。

- [x] 运行 `pkgtest.sh <目录> --filter '^(ContractsTests|ProvidersTests|TranslateAPITests|TranslateModelTests)\.'`，全部通过
- [x] 运行 `apptest.sh <目录> -only-testing:AppTests/服务页 -only-testing:AppTests/服务表单`，全部通过
- [x] 运行 `apptest.sh <目录> -only-testing:AppTests/设置定位`，全部通过；`.addService` 到 `services` 页，带着用途与类型
- [x] 测试：从「翻译接口」进来，列表正好是 6 家，没有模型接口、PaddleOCR、whisper.cpp
- [x] 测试：从「模型翻译」进来直接是模型接口的表单，「用于」是翻译
- [x] 测试：已有一张填了一半的表单时再跳转，填的内容都在
- [x] 测试：已配过一家时按钮仍在；关掉组件，按钮消失
- [x] 测试：上表每个链接点了才打开，网址与表一致；整个过程发出 0 个请求
- [x] 可观察：中文、英文各出一次谷歌的表单图，三个链接不重叠、不截断
- [ ] 用户点一遍：登录后，五家的链接都停在能申请或能看到密钥的那一页（需要真账号，自动测试做不到）
