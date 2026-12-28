# 服务配置与获取模型：实现设计（T14 的服务部分）

供 T14 设置页与 T25、T28、T29、T30、T33 的实现者使用。需求以 [spec.md](../spec.md) 5.1 节（SVC-01 至 SVC-06）与 CTL-07 为准；公开面由[框架扩展设计](framework.md)第 4 节与 [host.md](host.md) 7.1 定下，本文写它落地后的样子。页面不在这里。

## 1. 分工

先走一个例子：用户添加「本机模型」，测试通过，设为翻译首选，之后翻译一段话。

```mermaid
sequenceDiagram
    participant P as 设置页
    participant C as ProviderCenter（T14）
    participant X as ExternalCenter（T13）
    participant T as 翻译组件
    P->>C: refreshModels(草稿)、test(草稿)
    C->>X: 临时编号的配置 + 列表请求或合成样本
    X->>C: source：查配置、取密钥，每一步都核对
    X-->>P: 列表；测试前先弹确认框
    P->>C: save(草稿)，setPreferred
    T->>C: preferred(.translate)、entries
    T->>X: confirm → send（ServiceID）
```

| 归谁 | 管什么 |
|---|---|
| `Services/Providers` | 配置、首选、「只用系统自带」、列表与测试的结论、密钥的存取与删除 |
| T13 `ExternalRequests` | 校验地址、确认、发一次、取消、作废旧确认。本目标不联网 |
| 各适配器的卡 | 一家服务的请求与返回，以及拿什么样本测试 |

## 2. 文件

| 文件 | 内容 |
|---|---|
| `ProviderDirectory.swift` | 钥匙 `.providers`、协议、页面与组件看到的类型 |
| `ProviderKind.swift` | 类型与表单字段、画板上五种类型的定义、`ProviderSupport` |
| `ProviderCenter.swift` | 唯一的实现、发送边界用的 `source`、存储格式 |
| `ModelNames.swift` | `/v1/models` 与 Ollama `/api/tags` |
| `ChatCompletions.swift` | 识字与翻译共用的请求与返回格式 |
| `Samples.swift` | 模型接口用于翻译、识字的测试样本 |
| `SecretStore.swift` | 钥匙串协议与真实实现 |

## 3. 与 host.md 7.1 原稿不同的地方

| 原稿 | 落地 | 因为 |
|---|---|---|
| `systemOnly`、编号 `String`、`ProviderUse` | `isSystemOnly`、`ServiceID`、`ServicePurpose` | 框架裁决：类型对齐 T13 |
| `ProviderEntry` 各字段 | 直接带一份 `ServiceConfiguration`，另加状态、列表与 `streams` | 不重复；`streams` 是翻译要的「能不能分段返回」 |
| 系统项编号 | `ServiceID?`，nil 是系统 | 编号里不必留一个特殊值 |
| `test` 返回 `Result<CapabilityState, ActionError>` | 返回 `ProviderTest`，里面是 `Result<CapabilityState, ExternalError>`；多一个 `on window` | 错误要能落到具体那一格（`ProviderKind.field(for:)`），确认框要贴在设置窗上 |
| `refreshModels` 返回数组 | 返回 `ModelList` | 没保存的草稿也能先取列表，结果由草稿带着，关掉表单就没了 |
| `save` 同步 | `async` | 钥匙串可能弹解锁询问，不能占着主线程 |
| `ConnectionState.unreachable` | 去掉 | 连不上是一时的，页面也没有这个状态；错误本身由 `test` 返回 |
| `setPreferred` 不抛错 | 只收测过的，否则抛原因 | 首选不能指向没验证过的服务，只在一处守 |

`ProviderDirectory` 继承 `ServiceDirectory`，所以带着 `secret(for:)`。组件与页面拿到的这一份一律抛错；真能取的 `ProviderCenter.source` 只交给 `ExternalCenter`。否则任何声明了 `.providers` 的组件都能读密钥。

## 4. 状态

- **草稿**：`ProviderDraft` 带着 `test` 与 `models` 两份结果。每份结果记着对谁做的（`Connection`：类型、地址、区域、账号、密钥；新填的密钥只记摘要），保存与显示时比对，对不上就不算。页面因此不必自己清标记，只要显示 `status(of:)`。
- **临时编号**：测试与取列表时，把草稿登记成一份临时配置交给 T13，用完即撤。删除原来那份会连带撤掉它的草稿。
- **结论**（`Health`）跟着配置存、跟着配置删。

| 改了什么 | 连接 | 能力 | 列表 |
|---|---|---|---|
| 名称 | 不变 | 不变 | 不变 |
| 模型 | 不变 | 按新模型查，没测过就是未测试；换回来仍算数 | 不变 |
| 用途 | 不变 | 清空 | 不变，标记按新用途重算 |
| 地址、区域、账号、密钥 | 要重新测试 | 清空 | 清空 |

| 测试结果 | 记成 |
|---|---|
| 通过 | 连接正常，已验证；翻译另记是否分段返回 |
| 适配器抛 `.unsuitable(原因)` 或判定不够格 | 连接正常，不兼容（原因） |
| `.unauthorized` | 密钥无效 |
| 没发出去（取消、没网、连不上、钥匙串不给密钥、请求不合规则），以及超时、断流、限流、额度、余额不足、5xx | 不变：说明不了什么 |
| 其余 | 这个模型退回未测试 |

- **能力只有两个来源**：测试结果；列表里厂商写明的字段（`input_modalities`、`capabilities`），只用来判断收不收图片。名字不参与。「厂商称支持」仍要测试才能设为首选。
- **「不收图片」只认整句**：发了图、而且对方明说不支持图片输入，才算。错误正文里会有模型名和回显的原文，只出现 vision、image 这几个词不算。
- **识字的测试**用一张写着「TAP 2468」的合成图，答案里有 2468 才算数：有的服务会悄悄丢掉图片照样回答。
- **首选不替用户换**：服务删了、改了用途或密钥失效，`preferred(for:)` 照样返回它，`choices(for:)` 里列着它与原因。「只用系统自带」开着时返回 nil，存着的不动，关掉后自己回来。

## 5. 存储

| 数据 | 存哪 | 何时清 |
|---|---|---|
| 配置、首选、开关、结论、模型列表（至多 1000 个名字） | 偏好 `host.providers`，版本 1 | 删除服务；「重置」 |
| 密钥 | 登录钥匙串，`local.popdo.app.providers`，每把一个新编号 | 换密钥、换地址、删除服务 |
| 没删掉的密钥编号 | 同上偏好的 `trash` | 下次保存或删除时再试 |
| 有没有查不到编号的密钥（`hasOrphans`） | 同上 | 清完；没清成的下次保存或删除时再试 |

- 保存的次序：先写新密钥，再存偏好，最后删旧密钥。中间哪步不成，都退回原样。
- 偏好读不出来时按「只用系统自带」开着算：不知道用户开没开，就先不让发。
- 读不出来的那份偏好里记着原来的密钥编号，用户点「重置」会连它的备份一起删。所以重置之后（`finishReset`）列出钥匙串里本应用的全部编号，删掉现有配置没引用、也不是正在保存的。没重置之前不动，那份也许还救得回来。
- 密钥绑在存它时的地址上（`CredentialReference.origin`）。换了地址就不沿用；必填的类型要求重新填，可不填的当没填。
- 用登录钥匙串而不是数据保护钥匙串：后者要 Team ID 签名的权利，ad hoc 构建用不了。代价是每次重新构建后，系统可能再问一次能否读取。

## 6. 适配器怎么接

`ProviderKind` 另有两个可空的网址，表单里显示成链接：`signUp`（「去申请」）和 `keys`（「查看密钥」，已有账号时去哪里看密钥；没有固定网址就不填）。各家填什么见 [translate-setup-links](../../translate-setup-links/spec.md#表单里的链接)。

在自己的登记文件里加一行，类型和用途才会出现在「添加服务」里：

```swift
static let translateModel = Registration(plugin: "translate", components: [TranslateModelComponent.self], services: { $0.providers.add(.chatTranslation) })
// 自己的适配器：测试与业务走同一个，才证明得了业务能用
ProviderSupport(.whisper, for: .transcribe, adapter: WhisperServer(), sample: { sample })
```

| 卡 | 登记 |
|---|---|
| T25 | `.chatVision`；`.paddleOCR` 配自己的适配器，样图用 `ProviderSample.png` |
| T28 | `.chatTranslation` |
| T29、T30 | `.translation(.deepL, by: DeepLVendor())`、`.translation(.youdao, by: YoudaoVendor())`：两家共用 `TranslateAPI` 的 `VendorAdapter`，都登记在 `Translate/Vendors+Registration.swift` |
| T33 | `.whisperTranscription`、`.modelTranscription`：`.whisper`、`.model` 的 `.transcribe` 配自己的适配器 |

- 模型接口的路径用 `service.endpoint.modelPath("chat/completions")`：地址只写到主机（`http://127.0.0.1:11434`）时补 `v1/`，自带路径的原样接在后面。
- `ChatCompletions` 只发一条指令加一份内容。识字用 `ChatCompletions(sendsImage: true)`，翻译用 `ChatCompletions()`；用反了抛 `.malformed`，不会发出。要不要分段取 `entry.streams`；对方不理会、一次给全时照样读得出来。`isCut` 是说到长度上限就停了，译文要当未完成。
- 有道把签名放在表单正文里：T13 的 `Authentication.fields` 就是在正文后面追加字段，并拿得到草稿里的 `q`、账号、密钥与时间，**不用增补**。`ProvidersTests` 里有一个照它写的例子。

## 7. 核实状态

| 事项 | 结果 |
|---|---|
| `NSAllowsLocalNetworking` | 写在 `Config/App-Info.plist`，构建时与自动生成的键合并。应用测试在 127.0.0.1 与 localhost 上各开一个口子，用真的网络出口连通。**拿掉这一项，在 macOS 27.3 上照样连得通**，所以它在这一版上不是必需的；macOS 15、26 没有测，留着 |
| 真实钥匙串 | **未测**：测试一律用内存替身 |
| 各家列表里的能力字段、「不收图片」的报错说法 | 凭公开文档的记忆，**没有联网核对**。认不出时退回未测试或普通报错，不会误判成能用，也不会凭只言片语判成不收图片 |
| 真实服务 | **未测** |
