# 翻译（T26–T30 与「选区内翻译结果」）实现设计

供 T26、T27、T28、T29、T30 和新卡「选区内识字与翻译结果」翻译部分（下称 TR）的实现者共同遵守。需求以 [spec.md](../spec.md) 为准，界面与用词以[界面规格](../../interface/spec.md)为准，公共写法照 [design.md](../design.md)（下称「总设计」）。本文只规定翻译这一块代码怎么分、接口长什么样。三者冲突时停下来问。

**验证状态**（2026-12-24，macOS 27.3，Xcode 27.3，部署目标 15.0；没有运行应用、测试或任何带窗口的程序）

| 检查 | 结果 |
|---|---|
| `Translation.framework` 与 `_Translation_SwiftUI.framework` 的 `.swiftinterface` | 已读。15.0 起取得 `TranslationSession` 的唯一途径是 SwiftUI 的 `translationTask`；`TranslationSession(installedSource:target:)`、`cancel()`、`isReady`、`canRequestDownloads`、`TranslationError.notInstalled` 都要 26.0 |
| 无界面小程序查 `LanguageAvailability`（`scratchpad/design/translate/probe`） | 能在没有窗口、没有应用包的进程里用。支持 21 种语言；没装语言包的语言对返回 `.supported`；英语→藏语、英语→英语返回 `.unsupported`；`status(for: "42", to:)` 抛 `unableToIdentifyLanguage` |
| 同一小程序试 26.0 的直接会话 | 没装语言包时 `canRequestDownloads == false`、`isReady == false`，`translations(from:)` 抛 `notInstalled`，不弹窗、不下载 |
| `NLLanguageRecognizer` 判断源语言 | 样句判为英语（0.97） |
| `NSApplication.h` | `servicesProvider` 可用；头文件写明 `NSSetShowsServicesMenuItem` 已无效，**服务菜单项不能按开关动态隐藏** |
| `DependencyTests.swift` | 只认「`Plugins/<插件>/<一层子目录>`」为模块，同插件只放行 `Common`。目录因此与任务索引略有出入，见第 2 节 |
| 语言包已装时的真实翻译、`translationTask` 在各种窗口里是否触发、系统下载框、服务菜单真机表现、DeepL 与有道真实联调 | **未测**。本机没装任何语言包，也没有授权的密钥；见第 13 节 |

## 1. 全貌

先走一遍具体例子：用户在别的应用里选中一句英文，点服务菜单的「翻译所选文字」，首选是系统翻译。

```mermaid
sequenceDiagram
    participant S as SelectedTextService（App，T26）
    participant R as CommandRouter
    participant P as 面板部分 translate.panel（T26）
    participant D as 引擎目录（T26）
    participant E as 系统翻译 translate.system（T27）
    S->>R: availability(translate.text, .text, .service)
    Note over S: 不可用就提示「未开启」，不读选区
    S->>R: start(translate.text, .text(选中文字))
    R->>P: perform(call)
    P->>D: routes，按首选挑一条
    D->>E: 按需创建实例，取它的引擎
    P->>P: 开窗、填原文，perform 返回 .empty
    P->>E: start(请求, 舞台)
    E-->>P: detected(英语) → finished(译文)
    Note over P: 复制、钉住、改字、换语向都只在这扇窗里
```

规则归成六条，后面都是它们的展开：

1. **面板是「公共部分」，引擎是组件。** 「文字翻译」等动作归面板部分 `translate.panel`，它没有自己的开关，本功能任一引擎开着它就在（清单写 `isShared: true`，[框架扩展设计](framework.md) E2）。三个引擎组件没有面向用户的动作，只提供引擎对象。
2. **面板只认 `TranslationEngine` 协议。** 协议和值类型放 `TranslateCommon`，面板与引擎都依赖它，互不导入。
3. **一次翻译 = 一个 `TranslationRun`**：一串事件加恰好一个终态。等用户（缺语言包、待发送）也是事件，不是引擎自己弹窗前的暗状态。
4. **带着原文打开、改字后停顿时自动开始。** 外接路线在用户对这个服务记住过确认时自动发送，否则停在「待发送」，点了才出确认框；服务菜单、拖入带来的原文没改过之前一律停在「待发送」（[翻译自动化](../../translate-auto/spec.md)）。确认框与发送只经 T13 的出口。
5. **一套状态机两种外观。** 窗口面板和选区卡片共用 `PanelModel`，差别只在视图和「舞台」。
6. **窗口面板是独立副本，选区卡片跟随选区。** 面板开出来后不随来源移动或关闭；但来源在关之前又改过（如加了遮挡），带来的原文与译文一起作废（F14、XFR-05）。选区改选或关闭，卡片即撤（XFR-05）。

## 2. 目标划分与依赖方向

```mermaid
flowchart TD
    App["App：SelectedTextService、Translate/*+Registration"] --> Panel[TranslatePanel]
    App --> System[TranslateSystem]
    App --> Model[TranslateModel]
    App --> API[TranslateAPI]
    App --> DeepL[TranslateDeepL]
    App --> Youdao[TranslateYoudao]
    App --> Google[TranslateGoogle]
    App --> Azure[TranslateAzure]
    App --> Niu[TranslateNiu]
    App --> Libre[TranslateLibre]
    Panel --> Common[TranslateCommon]
    System --> Common
    Model --> Common
    API --> Common
    DeepL --> Common
    Youdao --> Common
    Google --> Common
    Azure --> Common
    Niu --> Common
    Libre --> Common
    Panel --> Look
    Panel --> Selection
    Model --> Ext["ExternalRequests（T13）· Providers（T14）"]
    API --> Ext
    Common --> Contracts
```

| 目录（`Packages/Toolkit/Sources/Plugins/Translate/`） | 目标 | 卡 | 内容 |
|---|---|---|---|
| `Common` | `TranslateCommon` | T26 建，T29 加 `Vendor.swift` | 语言、路线、请求、事件、`TranslationEngine`、`EngineDirectory`、`RoutePreference`、厂商协议。只依赖 Contracts 与系统框架 |
| `Panel` | `TranslatePanel` | T26；TR 加选区部分 | 面板部分组件、`PanelModel`、窗口与视图、设置区视图 |
| `System` | `TranslateSystem` | T27 | 组件 `translate.system`、`SystemEngine`、`SystemTranslator` 协议与真实现 |
| `Model` | `TranslateModel` | T28 | 组件 `translate.model` 与引擎；Chat Completions 的请求与流解析在 `Providers` 里 |
| `API` | `TranslateAPI` | T29 | 组件 `translate.api`，把厂商协议接到外接出口 |
| `DeepL` | `TranslateDeepL` | T29 | DeepL 适配器，纯函数 |
| `Youdao` | `TranslateYoudao` | T30 | 有道适配器，纯函数 |
| `Google` | `TranslateGoogle` | [免费额度的翻译服务](../../free-translation/spec.md) T03 | 谷歌翻译适配器，纯函数 |
| `Azure` | `TranslateAzure` | [免费额度的翻译服务](../../free-translation/spec.md) T04 | 微软翻译适配器，纯函数 |
| `Niu` | `TranslateNiu` | [免费额度的翻译服务](../../free-translation/spec.md) T05 | 小牛翻译适配器，纯函数 |
| `Libre` | `TranslateLibre` | [免费额度的翻译服务](../../free-translation/spec.md) T06 | LibreTranslate 适配器，纯函数 |

- **与任务索引的两处出入。** 索引写的是 `API/Core`、`API/DeepL`、`API/Youdao` 三层目录；`DependencyTests` 只认两层，三层目录里的目标它看不见，互相导入也不会报。所以摊平成 `API`、`DeepL`、`Youdao`，厂商协议按 MOD-06 的原话放进公共部分 `Common`。适配器因此只导入 `TranslateCommon`，连 `TranslateAPI` 都不导入。
- `App/Info.plist` 改放 `Config/App-Info.plist`：`App/` 是同步文件夹，放进去会被当成资源再拷一次，要改工程文件才能排除；放 `Config/` 只需在 `App.xcconfig` 加一行 `INFOPLIST_FILE`（这一行与空属性表由框架卡 F03 加好，T26 只往表里填 `NSServices`）。它与 `GENERATE_INFOPLIST_FILE = YES` 合并生效，F03 已实测。
- `Package.swift` 的行（已由框架卡 F03 一次加好，各卡不再改这个文件）：

```swift
component("TranslateCommon", path: "Translate/Common"),                                   // T26
component("TranslatePanel", path: "Translate/Panel", services: ["TranslateCommon", "Look", "Selection"]),   // T26；"Selection" 由 TR 加
component("TranslateSystem", path: "Translate/System", services: ["TranslateCommon", "Look"]),    // T27
component("TranslateModel", path: "Translate/Model", services: ["TranslateCommon", "ExternalRequests", "Providers"]),  // T28
component("TranslateAPI", path: "Translate/API", services: ["TranslateCommon", "ExternalRequests", "Providers"]),      // T29
component("TranslateDeepL", path: "Translate/DeepL", services: ["TranslateCommon"]),      // T29
component("TranslateYoudao", path: "Translate/Youdao", services: ["TranslateCommon"]),    // T30
// 下面四行随「免费额度的翻译服务」加
component("TranslateGoogle", path: "Translate/Google", services: ["TranslateCommon"]),
component("TranslateAzure", path: "Translate/Azure", services: ["TranslateCommon"]),
component("TranslateNiu", path: "Translate/Niu", services: ["TranslateCommon"]),
component("TranslateLibre", path: "Translate/Libre", services: ["TranslateCommon"]),
```

`ExternalRequests` 是 T13 已落地的目标名（能力 `.external`）；`Providers` 是 T14 的目标名（能力 `.providers`，`ProviderDirectory` 继承 T13 的 `ServiceDirectory`，用途用 `ServicePurpose.translate`，编号用 `ServiceID`），见[框架扩展设计](framework.md)第 4 节。

**去掉一个引擎**：删它的目录、登记文件、`Plugins.swift` 里的名字和 `Package.swift` 里的行，其余不动。各家厂商没有各自的登记文件，共用 `App/Composition/Translate/Vendors+Registration.swift`（登记名 `.translateVendors`），去掉其中一家是删那里它的导入与它那一行；去掉翻译接口时这份文件连同 `.translateVendors` 一起去掉，它导入了 `TranslateAPI`。三个真实引擎全去掉后，`TranslatePanelTests` 用测试引擎照跑（T26 完成标准、A32）。

顺序：T26 → T27；T28、T29 等 T14；T30 等 T29；TR 等 T26、T27、T23 与选区那两项框架能力。T27、T28、T29 可并行，T30 与 T28 可并行。

## 3. 对外契约

### 3.1 清单与动作

| 组件 | 目标 | 默认 | `provides` | 动作 |
|---|---|---|---|---|
| `translate.panel`（公共部分，无开关） | TranslatePanel | 随功能 | — | 见下表 |
| `translate.system` 系统翻译，图标 `display` | TranslateSystem | 开 | `translate.engine` | 无 |
| `translate.model` 模型翻译，图标 `cube` | TranslateModel | 关 | `translate.engine` | 无 |
| `translate.api` 翻译接口，图标 `server.rack` | TranslateAPI | 关 | `translate.engine` | 无 |

| 动作 | 卡 | 标题与别名 | 接受 | 入口 | `requires` | 其他 |
|---|---|---|---|---|---|---|
| `translate.text` | T26 | 文字翻译；翻译、翻译所选文字、作为原文翻译 | 空、文字、行 | 菜单、搜索、热键、`.service`、`.intake`、`.resultPanel` | `translate.engine` | 窗口就绪即返回；`effects` 为空；`followsSource: true`，凭调用带来的版本知道来源改过没有 |
| `translate.shot` | TR | 截图翻译；框选翻译 | 空 | 菜单、搜索、热键 | `.selection`、`.handoff`、`ocr.text`、`translate.engine` | `permissions: [.screenCapture]`，`effects: [.capturesScreen]`，`onRepeat: .reveal` |
| `translate.image` | TR | 翻译 | 图像 | `.selectionToolbar` | `.handoff`、`.selectionAccessory`、`ocr.text`、`translate.engine` | `placement: .init(.primary, 60)`，`staysInSelection: true`、`followsSource: true`（后者是前者的前提：选区服务凭调用带来的版本认选区），结果留在选区（见 needs） |
| `translate.key.run` | T26 | 翻译（固定键 ⌘⏎） | — | — | — | 作用域 `translate.panel`，在 `TranslateCommon` 里扩展 `ScopeID` |

- `translate.text` 的 `effects` 为空是有意的：它只开窗。外发发生在用户点「发送…」之后，由引擎经 T13 的出口做。这样系统选词、拖入这两个外部入口才进得来（路由拒绝带 `.sendsNetwork` 的动作从外部入口进入），也正好保证「外部入口不会直接外发」（CTL-08）。
- 快捷键都不给建议键（KEY-01）。
- 面板部分的 `optional`：`.handoff`、`.clipboard`、`.preferences`、`translate.directory`、`translate.preference`、`.reveal`。贴图关着时 `handoff.actions(at: .resultPanel, for: .lines)` 为空，钉住按钮自然消失。

### 3.2 TranslateCommon（T26）

```swift
public typealias LanguageID = String          // BCP-47：en、ja、zh-Hans、zh-Hant。各引擎自己换成厂商代码

public struct TranslationRoute: Hashable, Sendable, Codable {
    public var engine: ComponentID            // translate.system / .model / .api
    public var service: String?               // T14 的服务配置编号；系统翻译为 nil
}
public struct RouteInfo: Sendable, Identifiable {
    public enum State: Sendable, Equatable { case ready, issue(String), systemOnly }   // issue：菜单里灰显并写在右侧，如「密钥无效」「要先测试」
    public var id: TranslationRoute
    public var title: String, symbol: String
    public var isExternal: Bool
    public var state: State
    public var credit: VendorCredit?          // 译文旁要写的出处，默认 nil
}
public struct LanguageOption: Sendable, Hashable { public var id: LanguageID; public var needsDownload: Bool }

public struct TranslationRequest: Sendable {
    public var segments: [String]             // 按换行拆好，不含空行；顺序即原文顺序
    public var from: LanguageID?              // nil = 自动
    public var to: LanguageID
    public var route: TranslationRoute
}
public struct TranslationOutput: Sendable, Equatable {
    public var text: String                   // 整段译文，一定有
    public var segments: [String]?            // 与 request.segments 逐段对齐时才有；对不上就给 nil，不得凑数
    public var from: LanguageID?              // 认不出时为 nil，不因此拦下
}
public enum TranslationEvent: Sendable {
    case detected(LanguageID)
    case waiting(Waiting)                     // 引擎停下，等 proceed()
    case working(Working)
    case partial(String)                      // 到此刻为止的全文，不是增量
    case finished(TranslationOutput)          // 终态
    case failed(TranslationFailure)           // 终态
}
public enum Waiting: Sendable, Equatable { case pack(LanguageID), confirm }
public enum Working: Sendable, Equatable { case downloading(LanguageID), sending, receiving }
public enum TranslationFailure: Error, Sendable, Equatable {
    case cancelled, unknownLanguage, unsupported(LanguageID), sameLanguage(LanguageID)
    case tooLong(count: Int, limit: Int, unit: Unit)          // Unit: characters, segments, kilobytes
    case needsSetup, badKey, forbidden, rateLimited, quota(Quota)   // Quota: monthly, balance；monthly 指免费额度用完，不一定按月
    case offline, unreachable, server(Int?), timeout(billed: Bool), interrupted, clockSkew, redirected, badReply
    case refused(String, Remedy)              // 厂商说得清、上面装不下的原因，原样显示。Remedy: setUp（服务设置…）、changeService（换服务）
    case systemOnly, engineClosed
}

@MainActor public protocol TranslationRun: AnyObject {
    var events: AsyncStream<TranslationEvent> { get }   // 只消费一次；终态之后结束
    func proceed()                                      // 回答 waiting：下载、或弹确认框
    func cancel()                                       // 随时可调；流以 .failed(.cancelled) 结束
}
@MainActor public protocol TranslationEngine: AnyObject {
    var routes: [RouteInfo] { get }                     // 立即返回，不探测网络
    var changes: ChangeSignal { get }
    func languages(for route: TranslationRoute) async -> (from: [LanguageOption], to: [LanguageOption])
    func start(_ request: TranslationRequest, on stage: any TranslationStage) -> any TranslationRun
}
/// 引擎要窗口的地方：系统翻译的承载视图、下载框、发送确认框。
@MainActor public protocol TranslationStage: AnyObject {
    var window: NSWindow? { get }
    func mount(_ view: NSView) -> @MainActor () -> Void       // 挂一块不可见视图，返回撤下它的闭包
    func stepAside() -> @MainActor () -> Void                 // 弹窗前调用；窗口面板里什么也不做，选区里先让开
}
/// 引擎组件遵守它，目录据此取出引擎。
@MainActor public protocol TranslationEngineSource: Component { var engine: any TranslationEngine { get } }
```

| 取舍 | 决定 | 理由 |
|---|---|---|
| 引擎怎样被调用 | 类型化对象，不走 `ActionHandoff` | 交接只能回一个 `Content`，带不了语向、流式片段和「等用户」这类中间状态 |
| `partial` | 全文快照 | 面板只留最新一份，丢中间帧也不会错字；文本只有几千字，重复拷贝无所谓 |
| 等用户 | `waiting` 事件加 `proceed()` | 「缺语言包」「待发送」在画板上是面板自己的卡片，按钮在面板里；引擎不该不打招呼就弹窗 |
| 分段 | 面板按换行拆，引擎尽力逐段对齐 | 选区卡片与双语贴图要逐行对照；对不上时退成一整块，不伪造对应关系 |
| 语言编号 | BCP-47 字符串 | 系统用 `Locale.Language`，DeepL、有道各有代码，中间需要一个都能换算的写法 |

### 3.3 引擎目录与首选（T26）

```swift
@MainActor public protocol EngineDirectory: AnyObject {       // 能力键 translate.directory
    /// 装着的引擎组件，按清单里的次序。不创建实例。
    var engines: [EngineInfo] { get }                         // EngineInfo { id, title, isOn }
    /// 已开启的引擎给出的全部路线，按组件在清单里的次序。会创建已开启引擎的实例，关着的不碰。
    var routes: [RouteInfo] { get }
    func engine(for route: TranslationRoute) throws(ActionError) -> any TranslationEngine
    /// 引擎开关、路线变了。凭据结束即撤掉全部监听。
    func observe(_ body: @escaping @MainActor () -> Void) -> Subscription
}
@MainActor public protocol RoutePreference: AnyObject {       // 能力键 translate.preference
    var changes: ChangeSignal { get }
    var preferred: PreferredRoute { get }                     // .builtIn 或 .service(String)
    var title: String { get }                                 // 首选的名称，如「系统翻译」「DeepL」
}
```

- `LiveEngineDirectory(catalog:host:)` 用 Contracts 里已有的 `Catalog` 与 `ComponentHost`：挑出 `provides` 含 `translate.engine` 且 `admission == nil` 的组件，`activate` 后把实例转成 `TranslationEngineSource`。不改框架就能落地；框架若提供通用的「领取别的组件提供的对象」（见 needs），只换登记那一行。
- 目录给面板的 `TranslationRun` 外面包一层：引擎的 `Owner` 作废后不再转发任何事件，并补一个 `.failed(.engineClosed)`；终态恰好一个，引擎没给就停了时补 `.interrupted`；一次 `waiting` 只放过一次 `proceed()`，连按不会弹两次确认框。迟到片段因此在边界上就被挡住，不靠每个引擎自觉（T27、T28 完成标准）。
- `RoutePreference` 的实现 `ProviderPreference` 写在 `App/Composition/Translate/Panel+Registration.swift`，读「服务 → 首选 → 翻译」。面板和系统翻译因此不依赖 T14。
- 默认路线：`.builtIn` → `translate.system` 的路线；`.service(id)` → `service == id` 的路线。**找不到就不换**：面板照常打开、保留原文，显示「首选的翻译服务用不了」加「换服务」（SVC-01）。面板里选的路线只管这一扇窗（「仅这次」）。

### 3.4 厂商协议（T29，`Common/Vendor.swift`）

```swift
// 厂商适配器仍是纯数据进、纯数据出，分成与 T13 `ExternalAdapter` 对得上的两步（原来的闭包 `VendorCall.finalize` 取消）。
// `TranslateAPI` 里有一个通用的桥，把任何 `TranslationVendor` 包成 `ExternalAdapter`：
//   call(…)          → ExternalAdapter.draft(_:for:)                            确认框里看到的和最终发出的都来自它
//   authenticate(…)  → ExternalAdapter.authentication(for:service:secret:at:)   确认之后、发出之前调用一次
public struct VendorCall: Sendable {
    public enum Body: Sendable { case json(Data), form([(name: String, value: String)]) }
    public var path: String                                   // 一律是 POST；主机取自服务配置，适配器不给
    public var query: [(name: String, value: String)]         // 网址参数，默认空，如微软的 api-version；算在确认的内容里，不许放密钥
    public var body: Body                                     // 不含时间戳、随机数、密钥与签名
}
public struct VendorFields: Sendable, Equatable {             // 服务配置里不保密的几项
    public var host: String                                   // 只供核对，改不了去处
    public var account: String?                               // 应用 ID 这类账号
    public var region: String?                                // 用户填的区域，没填是 nil
}
public struct VendorCredit: Sendable, Equatable {             // 译文旁必须写明的出处
    public var text: String, image: String?, link: URL?       // 没有图时显示文字；点了在浏览器里打开
    public var mustStay: Bool                                 // 带不了出处的地方不给，目前只有贴图
}
public struct VendorMismatch: Error, Sendable, Equatable { public var text: String }   // 密钥与配置对不上，不得带密钥
public struct VendorAuth: Sendable {
    public var headers: [String: String]                      // DeepL：密钥头
    public var fields: [(name: String, value: String)]        // 有道：应用编号、盐、时间戳、签名；出口追加在 form 正文之后，不许与正文字段重名
}
public protocol TranslationVendor: Sendable {
    var kind: String { get }                                  // 与 T14 的服务类型编号一致，如 "deepl"、"youdao"
    var isMetered: Bool { get }                               // 超时文案分两句的依据
    var needsSecret: Bool { get }                             // 默认 true；为 false 时没有密钥照常进 authenticate，secret 是空串
    var credit: VendorCredit? { get }                         // 默认 nil
    var languages: (from: [LanguageID], to: [LanguageID]) { get }   // 静态表，不联网
    /// 本地预检，不外发：语言、长度、配置缺项。
    func check(_ request: TranslationRequest, fields: VendorFields) -> TranslationFailure?
    func call(_ request: TranslationRequest, fields: VendorFields) -> VendorCall
    /// 只有这时拿得到密钥。时间戳、随机数、签名都在这里算；密钥与配置对不上就抛出，请求不会发出。
    func authenticate(_ call: VendorCall, fields: VendorFields, secret: String, now: Date, salt: String) throws(VendorMismatch) -> VendorAuth
    func costNote(_ request: TranslationRequest, fields: VendorFields) -> String   // 确认框「费用」一行，如「62 字符，计入免费额度」
    /// HTTP 状态和业务码都看（API-03）。
    func parse(status: Int, body: Data, request: TranslationRequest) -> Result<TranslationOutput, TranslationFailure>
}
```

适配器是纯函数：不导入 `ExternalRequests`，源码里不出现 `URLSession`、`URLRequest`（各自的测试里用源码检查守住，A39）。`now`、`salt` 由调用方传入，签名因此可以用固定值测。测试厂商 `FakeVendor` 放 `TranslateAPITests`，没有 DeepL、有道也能走完面板。

## 4. 数据与存储

| 数据 | 存哪里 | 何时清 |
|---|---|---|
| `translate.panel` 的偏好 `PanelPreferences { target: LanguageID?; size: [Double]? }`，`settingsVersion = 1` | 宿主的 `Preferences` | 「重置设置…」。`target == nil` 即跟随系统首选语言 |
| 翻译首选服务、服务配置、密钥、能力验证 | T14（偏好与钥匙串） | 归 T14 |
| 原文、译文、已收片段、语言清单 | 只在内存，属于那一扇窗或那张卡片 | 关窗、关选区、停用即释放 |
| 翻译历史、译文缓存、请求日志 | **不存** | TRN-03 |

- 四个组件的 `storedData` 都为空，不用 `DataVault`。
- 「译成」的解析：`target ?? 系统首选语言`。系统首选取 `Locale.preferredLanguages.first`，只留语言与文字（`zh-Hans-CN` → `zh-Hans`）。面板里临时改只改这一扇窗，不写偏好。
- 模型翻译的指令是固定模板，不存偏好：「译成〈目标语言〉，保留代码和数字，只输出译文」。确认框「指令」一行显示的就是发出去的这一句（规格要求预览实际输入）。

## 5. 状态机与关键流程

### 5.1 面板阶段

`PanelModel`（`@MainActor @Observable`，不碰窗口）持有：原文与选区、源语言（nil 即自动）与检测结果、目标语言、路线、阶段、自己的 `ContentSource`。

```mermaid
stateDiagram-v2
    [*] --> 空闲
    空闲 --> 进行中: 开始
    进行中 --> 等用户: waiting(pack / confirm)
    等用户 --> 进行中: 下载… / 发送…
    等用户 --> 等用户: 取消下载框或确认框
    进行中 --> 完成: finished
    进行中 --> 未完成: 已有片段时断流、停止
    进行中 --> 出错: failed
    进行中 --> 等用户: 还没片段时点「取消」（外接回到待发送）
    完成 --> 已过期: 改字
    未完成 --> 已过期: 改字
    出错 --> 空闲: 改字
    等用户 --> 空闲: 改字
    已过期 --> 进行中: 翻译
    完成 --> 进行中: 换语言、换路线
    出错 --> 进行中: 重试…、换路线
    未完成 --> 进行中: 重试…
    空闲 --> 作废: 来源改过
    进行中 --> 作废: 来源改过
    等用户 --> 作废: 来源改过
    完成 --> 作废: 来源改过
    作废 --> 空闲: 重新输入原文
```

「作废」只出现在从识字来的窗口：来源在关之前又改过，原文、译文、撤销记录和在途的请求一起清掉，窗里写「图片改过了」；其余各态同样会转过去，图上略去。来源关闭不算改过。已经复制、钉住的不受影响。

另有「走不了」一态，也不在图里：引擎全关了、开着的引擎都没有服务配置、路线所属引擎被关、路线是外接而「只用系统自带」开着、首选找不到、这次选的服务没了。它只显示原因和一个出路按钮，原文照旧可改。

| 何时开始 | 本机路线（系统翻译） | 外接路线 |
|---|---|---|
| 带着原文打开（选词、拖入、识字选行、听写送译、选区） | 立即开始 | 走到「待发送」停下；服务记住了确认的直接发送。服务菜单、拖入带来的记没记住都停下 |
| 用户点「翻译」或按 ⌘⏎ | 开始 | 开始并直接弹确认框；取消确认框回到「待发送」。记住了的不弹框，直接发送 |
| 换语言、换路线、对调，且此前有译文或正在进行 | 立即重新开始 | 重新走到「待发送」；记住了的直接发送（服务菜单、拖入带来且没改过的仍停下） |
| 改字 | 有译文则划掉并写「原文已改」；停 0.5 秒自动开始 | 同左，待发送作废；停 1 秒，记住了的发送，没记住的走到「待发送」停下，都不弹框。「停止输入后自动翻译」关掉后两种路线都不自动开始 |
| 「重试」（外接写「重试…」） | 开始 | 开始并直接弹确认框（旧确认不复用，SVC-05）；记住了的不弹框 |
| 首选变了，这扇窗空闲、已作废或走不了（「只用系统自带」挡住的除外），也没自己选过路线 | 换成新的首选，不开始 | 同左 |

- 每次改字、换语言、换路线都 `source.advance()` 并取消在途的 `run`。事件写入前比对版本，过期的丢弃：先发 A、改字再发 B、A 迟到，A 写不进来。
- **原文框里有非空选区时，只送选中的那一段**；没有选区送全文。「选一段」按钮把焦点放回原文框，用的就是这条规则（API-02「允许重选短段」、TRN-03「所选修订文字」）。
- 对调（⇄）：源、目标互换，有当前译文时把译文放进原文框。源语言是「自动」且还没检测出来时不可点。
- 顶栏主按钮：空闲与已过期是「翻译」（原文为空时禁用）；发送中、接收中是「停止」；其余是「复制」（没有可复制的译文时禁用）。「复制」只写译文，未完成的片段也可复制；写成后按钮上写 1.5 秒「已复制」。
- 钉住按钮只在「完成」且贴图可用时出现，按编号认 `capture.pin.pin`，交出 `.lines`：逐段对齐时一段一行（`TextLine(原文, translation: 译文)`），否则整块一行。入口 `.resultPanel`。
- 左上角来源标记：输入是识别行时显示「N 行」，用户改过原文即撤掉。
- 窗口：普通窗口，可成为主窗口，打开时 `NSApp.comeForward()`（用户要在里面打字）。宽度不小于 640 时原文、译文并排，语言选择在顶栏中间；否则上下排，语言选择另起一行（画板 LangTransNarrow）。默认 820 × 300，最小宽 360，高并排时 300、上下排 360，尺寸记进偏好。带着内容来每次新开一扇；空手来时已有窗口就把最近一扇带到前面。

### 5.2 外接路线：待发送 → 确认 → 发送（T28、T29）

```mermaid
sequenceDiagram
    participant P as PanelModel
    participant E as 模型或接口引擎
    participant V as 适配器（纯函数）
    participant X as 外接出口（T13）
    P->>E: start(request, stage)
    E->>V: check（语言、长度、配置）
    alt 预检不过，或「只用系统自带」开着
        E-->>P: failed(tooLong / needsSetup / systemOnly …)，零请求
    else
        E-->>P: waiting(confirm)
        P->>E: proceed()（用户点「发送…」）
        E->>X: confirm(ExternalCall)：正文、地址、语言或模型与指令、费用
        alt 用户取消
            X-->>E: 取消，零请求
            E-->>P: waiting(confirm)
        else 用户点「发送」
            X-->>E: 通过，带一次性的 Approval
            E-->>P: working(sending)
            E->>X: send(call, approval:)，出口注入密钥，恰好发一次
            X-->>E: 状态码与分块正文
            E->>V: parse
            E-->>P: partial… → finished，或 failed
        end
    end
```

- 引擎只做三件事：让适配器准备请求、把它交给出口、把回复交给适配器解析。不建网络客户端、不重发、不跟随重定向、不换目的地。弹确认框之前先认一遍原文，各段都已经是目标语言（把握 0.9 以上；中文看简繁转换后变不变）就报 `sameLanguage`，不确认也不发；只要有一段不是就照发。系统翻译只认占多数的那种语言。
- 正文发出去之后断线、又不是自己取消的，算「没收到回复」（`timeout`），不算 `offline`、`unreachable`：对方可能已经处理并计费。发没发出去看系统数的已发出字节，只看错误码分不开，等响应头时断网也会报「没有网络」。
- HTTP 402 一律是余额不足。其余状态以适配器说的为准；适配器只报 `server(状态码)` 的，照写状态码。
- 出口在流中途因「只用系统自带」打开、配置被删而结束时，引擎报 `.failed(.systemOnly)` 或 `.engineClosed`，**已收片段一并丢弃**（SVC-06）。普通断流才留下片段并标「未完成」（LLM-02）。
- 模型翻译：`POST {地址}/chat/completions`（地址只到主机时补 `v1/`），正文只有 `model`、`stream`、`messages`（一条系统指令加一条用户消息，用户消息就是原文本身）。不带 `tools`，回复里出现工具调用按 `badReply` 处理。是否流式取 T14 记录的能力，未知按不流式。流以 `[DONE]` 或 `finish_reason` 正常结束；否则是 `interrupted`，说到长度上限（`finish_reason` 为 `length`）就停了的也是。输出原样当纯文本，分段对不上行数就不给 `segments`。
- 翻译接口：`translate.api` 一个组件带多家适配器。路线 = T14 里用途为翻译、类型有对应适配器的每份配置。没测过、改过配置后没重测的服务在菜单里灰显「要先测试」，选了也不发（SVC-04）；模型翻译同样。适配器清单在 `App/Composition/Translate/Vendors+Registration.swift`，一家一行，经能力键 `translate.vendors` 交给组件。

| | DeepL（T29） | 有道（T30） |
|---|---|---|
| 配置字段 | 套餐 Free / Pro（决定主机 `api-free.deepl.com` / `api.deepl.com`）、密钥 | 应用 ID、应用密钥 |
| 请求 | `POST /v2/translate`，JSON：`text` 数组、`target_lang`、可选 `source_lang`；密钥在 `Authorization: DeepL-Auth-Key` 头 | `POST /api`（`openapi.youdao.com`），表单：`q`、`from`、`to`、`strict=true`（不带它时遇到中文、英文会自己换方向）、`appKey`、`salt`、`curtime`、`signType=v3`、`sign` |
| 分段 | 一行一个 `text`，结果逐段对齐 | 各行用换行连成一个 `q`；回来按换行拆，行数对得上才算对齐 |
| 预检 | 超过 50 段；编码后整个请求体超过 128 KiB；不在语言表里 | 超过 5,000 字符；应用 ID 为空；不在语言表里 |
| 发出前核对密钥 | 密钥带 `:fx`，套餐却选了 Pro | 应用密钥为空 |
| 签名 | 无 | `sha256(应用ID + input + salt + curtime + 密钥)`；`q` 长度大于 20 时 `input` = 前 10 + 长度 + 后 10 |
| 计费标记 | `isMetered = true` | `isMetered = true` |
| 错误 | 401、403 → `badKey`；456 → `quota(.monthly)`；429、529 → `rateLimited`；413 → `tooLong`（没超过已知上限时 → `server`）；5xx → `server` | 业务码 108、202 → `badKey`；206 → `clockSkew`；401 → `quota(.balance)`；411、412 → `rateLimited`；102 → `unsupported`（说不准是哪一门时 → `server`）；103 → `tooLong`（没超过已知上限时 → `server`）；110 → `forbidden`；其余非 0 → `server` |

- 上表的端点、语言代码、业务码取自 [docs/research/08](../../../docs/research/08-translation-apis.md)，T29、T30 已对着官方公开文档逐项核对（规格 5.5 节要求），没有真的调用过。DeepL 的更新日志写明 50 段上限 2022 年已取消，规格 API-02 仍写着，照规格拦。
- 不带任何附加上下文字段（DeepL 的 `context` 不用）。DeepL 目标语要带变体：英语按系统地区取 `EN-US` 或 `EN-GB`，葡萄牙语同理，中文是 `ZH-HANS`、`ZH-HANT`。
- 有道的「长度」按 UTF-16 码元数算，签名截取与 5,000 上限用同一个算法；理由是三种算法里它最大，用它卡上限不会放过超长输入。官方没写单位，签名处的**待真实联调**（含表情与组合字符的 21 字符样本），算法集中在一个函数里，换单位只改一处。
- DeepL 的密钥带 `:fx`（一定是免费的）、套餐却选了 Pro 时，在确认之后、发出之前拦下，写「密钥是 Free 的，套餐选了 Pro」加「服务设置…」。选了 Free、密钥不带 `:fx` 时照发：官方没说新的免费档带不带。被拒了也不去试另一个主机（API-01）。
- 厂商说得清、现有类别装不下的原因走 `.refused(文字, 按钮)`：文字由适配器用中文写，不照搬回复，面板与服务表单都原样显示，不加服务名。它对应公共出口的 `ExternalError.rejected`，由后者翻回来的一律给「服务设置…」。
- 非 2xx 时，适配器记下自己解析出的失败，引擎优先用它，公共错误只作后备；「语言不支持」「太长」因此不会变成「出错（400）」。
- 谷歌、微软、小牛、LibreTranslate 的请求、上限、错误归类与出处见 [free-translation](../../free-translation/spec.md)，这里不重复。

### 5.3 系统翻译（T27）

系统框架被包在一个协议后面，引擎只跟协议说话：

```swift
protocol SystemTranslator: Sendable {
    func supported() async -> [LanguageID]
    func status(from: LanguageID, to: LanguageID) async -> PackStatus        // installed / needsDownload / unsupported
    func detect(_ text: String) async -> LanguageID?
    /// allowsDownload 为真时可能出现系统的下载框；用户取消按 .cancelled 返回。
    @MainActor func translate(_ segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool,
                              on stage: any TranslationStage) async throws(TranslationFailure) -> [String]
}
```

一次 `start` 的步骤，前四步都不需要视图：

1. 源语言是自动时用 `NLLanguageRecognizer` 判断，把握到 0.55 才算（中文把简繁相加；系统翻译不支持的语言要 0.98）；判断不出 → `unknownLanguage`。**总是带着明确的源语言去翻译**，这样系统不会自己弹选语言的表单，状态都落在面板的卡片上。
2. 源与目标相同（只比语言与文字）→ `sameLanguage`。必须自己先判：框架对相同语言返回的是「不支持」。「你好」「完成」这类简繁同形的词，识别器会随便认成一种，译成中文时一律当作目标语言，译成外语时当作系统首选的那种中文，免得去要另一种的语言包。
3. `status`：`unsupported` → `unsupported(语言)`；`needsDownload` → `waiting(.pack(语言))`，等 `proceed()`；`installed` → 直接第 4 步。缺的是哪一门，取源、目标里不是系统首选语言的那一门；两门都不是时，源语言装着就报目标语言，否则报源语言。
4. `proceed()` 之后 `working(.downloading)`，以 `allowsDownload: true` 翻译：下载框由系统画，面板只转圈（TRN-02）。没下成就重新查一次语言包：仍缺就回到 `waiting(.pack)`，已经装好（如关掉下载框而后台装完）就直接译。原文不动，**不转任何别的引擎**。
5. 译完 → `finished`，逐段对齐（批量接口按 `clientIdentifier` 对回原顺序）。

真实现 `AppleTranslator` 的要点：

- 每次翻译经 `stage.mount` 挂一块 0 × 0 的 `NSHostingView`，里面是带 `translationTask(source:target:action:)` 的空视图；系统把会话交进闭包。会话只在闭包里用，不存进属性；译完即撤下视图。15.0 到 27 走同一条路径，理由是少一半真机验证。
- `allowsDownload` 为真时先 `prepareTranslation()` 再译；为假且 `status` 已是 `installed` 时直接译。
- 取消：取消等待中的任务并撤下视图；26.0 起另调 `session.cancel()`。15.x 上框架未必中途停下，迟到结果由面板的版本比对丢弃。
- 语言清单：`supported()` 的结果按「语言 + 文字」合并地区变体（英语只列一项），中文按简体、繁体分列；系统首选语言排最前，其余按本地化名称排序。未安装的在菜单里带下载记号（画板 LangMenus），系统首选语言不标。清单只在打开语言菜单时查询，窗口存活期间缓存。
- 「管理…」只打开系统设置的「语言与地区」，不创建组件实例。

### 5.4 选区内翻译（TR）

```mermaid
sequenceDiagram
    participant S as Shot（截图组件）
    participant R as CommandRouter
    participant P as 面板部分
    participant O as 识字组件
    participant A as 选区附属槽（框架）
    S->>R: handoff.perform(translate.image, 图像, target)
    R->>P: perform(call)，图像已在自己名下
    P->>R: handoff.perform(识字的无界面动作, at: .pipeline, 图像)
    R->>O: perform
    O-->>P: .lines(识别行)
    P->>P: 释放图像，建 PanelModel(行)
    P->>A: attach(卡片, to: target)
    P-->>S: .empty（Shot 不收场，「翻译」按钮亮起）
    Note over P: 系统翻译立即出译文；外接停在待发送
    A-->>P: ended（改选、关闭、再点一次「翻译」）
    P->>P: 取消在途、撤卡片
```

- 找识字动作不写死对方的编号：`handoff.actions(at: .pipeline, for: .image, target: nil)` 里第一个 `produces` 含 `.lines` 的。识字失败原样抛回 Shot，由它在工具栏旁提示；**不调用翻译**（XFR-02）。
- 卡片照画板 LangRegionTrans：逐行「译文在上、原文在下」，底部是语向、路线、钉住、在窗口中打开、「复制译文」。有低置信行（`confidence < 0.9` 或缺评分）时多一个「校对」，把识别行交给识字的校对窗：在 `.resultPanel` 的交接清单里按编号找 `ocr.text.review`（ocr.md 3.1，T23 交付），没有就不显示。
- 还没有译文时，正文换成一句话和它的按钮（画板 LangStatesTrans），底部的语向、路线、「在窗口中打开」照旧。语向是一个按钮，菜单里分「源语言」「目标语言」。超过约五段在卡里滚动。底部放不下时先省路线的图标，再收短文字。
- 回车等于点强调色的那个按钮：有译文时是「复制译文」，待发送时是「发送…」；没有强调色按钮时不起作用。复制、钉住、校对做成后收起选区；没做成的原因写在卡上，可以再试。
- 卡片里要弹窗的事分两种。发送确认：`slot.stepAside()` → 确认框 → 恢复，结果仍回到卡片。下载语言包、选一段、改密钥、去开启、服务设置、在窗口中打开：先 `slot.closeSelection()`，再把同一个 `PanelModel` 交给一扇新面板窗口，在窗口里继续。理由：那些窗口与系统下载框都会被选区层压住。
- 搬进窗口时已经发出去的外接请求接着收，不重发；正在译的系统翻译借的是卡里的视图，随选区没了，在窗口里重来一次。停在「缺语言包」的那一次手里仍是卡给的 `RegionStage`，它从此转交给新窗口。
- `translate.shot`（独立的「截图翻译」）自己开选区：`begin(.init(mode: .region, confirmsOnRelease: true))` → `image()` → 同上识字、翻译 → `session.attach(卡片)`。`perform` 在选区关闭前不返回，循环等 `confirmed()`，用户重新框选就重来一遍。截图组件关着也能用。用方向键挪了框，旧译文当场撤下，写「图片改过了」，按回车或点「翻译」才认新的。没有文字时留着选区写「没有文字」，可以重新框；识字失败时收起选区，由宿主说明。在框里点一下，选区服务也当成确认，这里只认回车。
- 两条路共用卡片视图与 `PanelModel`，差别收在一个内部协议 `RegionMount`（挂载、让开、关闭选区）后面。

### 5.5 系统选词入口（T26，`App/SelectedTextService`）

```swift
@MainActor final class SelectedTextService: NSObject {
    init(center: any CommandCenter, notice: @escaping (ActionID, ActionError) -> Void)
    @objc func translateSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>)
    @objc func pinSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>)
    /// 两个方法都落到这里；read 只在动作可用时才被调用。
    func handle(_ action: ActionID, read: () -> String?)
}
```

1. 先问 `center.availability(of: action, kind: .text, from: .service)`。不可用 → `notice`（就是失败提示那一套：「「翻译」未开启」加「取消」「去开启」），**`read` 一次都不调用**。
2. 可用 → 读一次 `pboard.string(forType: .string)`；空或全是空白就什么也不做。
3. `center.start(Invocation(action: 固定编号, source: .service, input: .text(文字)))`。失败由路由统一提示。

- 方法名到动作编号的对应写死在代码里；`userData` 与文字内容都不参与选动作，文字只作为 `.text` 交出去（CTL-08、A38）。
- 这是系统交来的专用粘贴板，不是通用剪贴板；服务菜单这条路不读、不写通用剪贴板。快捷键取词在辅助功能读不到时借用通用剪贴板并还原（[翻译自动化](../../translate-auto/spec.md)第 1 节）。
- `Config/App-Info.plist` 的 `NSServices` 里收文字的两项：「翻译所选文字」→ `translateSelection`，「钉住所选文字」→ `pinSelection`；`NSPortName` 是 `Popdo`（可执行文件名），`NSSendTypes` 只收纯文字，没有 `NSReturnTypes`。第二项用的是贴图的「钉住」，它的 `entries` 含 `.service`。
- 同一张表、同一个处理者后来又加了收文件地址（`NSSendFileTypes`）的六项：`searchFolder` 见[搜索规格](../../search-navigation/spec.md)第 8 节；`handleFile`、`editImage`、`readImageText`、`pinImage`、`convertVideo` 见[右键菜单](../../context-menu/spec.md)第 4 节。
- 启动完成时登记处理者：`Translate/Panel+Registration.swift` 的 `launch` 闭包把它交给 `app.serviceMenu`。`NSApp.servicesProvider` 由 `AppDelegate` 传给装配，测试因此不碰系统的服务菜单。
- 菜单项不能随开关隐藏（见验证状态），所以规格写的是「无处理者时只展示开启提示」，本设计照做。

## 6. 并发与取消

- 全部 `@MainActor`。没有值得挪到后台的计算：JSON、SSE 行、SHA-256 都是几 KB 的事。后台只有系统框架与 T13 的网络。
- 面板每次开始都建一个消费事件的 `Task`，记在 `PanelModel` 名下，同时在账本上记一条 `ledger.hold(label: "翻译", for: owner)`，终态或取消时释放。「正在运行」页因此看得到，停用时账上有余也查得出。
- 各引擎自己记着发出去的 `run`，每次也在账本上记一条「翻译」，结束时放开。

| 起因 | 谁动手 | 结果 |
|---|---|---|
| 用户点「停止」「取消」 | `run.cancel()` | 有片段 → 未完成；没片段 → 回到待发送或空闲。不重发 |
| 改字、换语言、换路线 | `source.advance()` 加 `run.cancel()` | 旧事件按版本丢弃 |
| 关窗、选区结束 | `PanelModel.close()` | 取消并等待自己的任务，撤承载视图，放开订阅 |
| 关掉某个引擎 | 运行时调引擎的 `shutdown()`；目录的包装同时生效 | 该引擎全部 `run` 以 `engineClosed` 结束，片段丢弃；面板和别的引擎不受影响 |
| 关掉整个功能或最后一个引擎 | 面板部分的 `shutdown()` | 关掉全部窗口与卡片，取消并等待全部任务，账本归零 |
| 打开「只用系统自带」 | T13 的出口结束流 | `systemOnly`，片段丢弃，待发送作废；关掉限制后不重放 |
| 删除或修改服务配置 | T14 发 `changes`，引擎刷新 `routes` | 用着那条路线的面板进入「走不了」；在途由出口结束 |

- `shutdown()` 可重入：逐个取消、等待、置空，不靠清数组等释放（总设计第 3 节）。等待确认框或下载框时被取消，要收起窗口并按取消返回，否则停用会被拖成「没有停干净」。
- `translate.text` 的 `perform` 开完窗就返回，没有常驻会话；`translate.shot` 的 `perform` 持续到选区关闭，响应 Task 取消。
- 确认框、提示窗一律 `await`，任何 `async` 函数里不调用 `runModal`。

## 7. 错误与文案

〈名〉是路线的名称（「系统翻译」「DeepL」「本机模型」）。卡片用 Look 的状态行（见 needs），图标：出错是警告三角，进行中是转圈，待发送与缺包用各自的图标。带「…」的按钮会再弹窗；本机路线重试不弹窗，写「重试」。

| 情况 | 文案 | 按钮 |
|---|---|---|
| `unknownLanguage` | 认不出语言 | 选择语言（源语言菜单） |
| `waiting(.pack)` | 缺〈语言〉语言包 | 换服务、下载… |
| `working(.downloading)` | 正在下载〈语言〉语言包 | — |
| `unsupported` | 〈名〉不支持〈语言〉 | 换服务 |
| `sameLanguage` | 原文已经是〈语言〉 | 选择语言（目标语言菜单） |
| `waiting(.confirm)` | 〈名〉 | 发送… |
| `working(.sending)`，还没片段 | 〈名〉 | 取消 |
| `badKey` | 〈名〉不接受这个密钥 | 改密钥… |
| `forbidden` | 账户没开通文本翻译 | 换服务 |
| `rateLimited` | 〈名〉请求太频繁 | 重试… |
| `quota(.monthly)` / `quota(.balance)` | 〈名〉额度用完了 / 〈名〉余额不足 | 换服务 |
| `refused(文字, setUp / changeService)` | 〈文字〉 | 服务设置… / 换服务 |
| `offline` | 没有网络 | 重试… |
| `server(503)` / `server(nil)` | 〈名〉出错（503）/ 〈名〉出错 | 重试… |
| `timeout(billed: true)` | 没收到结果，可能已计费 | 重试… |
| `timeout(billed: false)`、`interrupted` 而没有片段 | 没收到完整结果，服务可能已处理过 | 重试… |
| `tooLong` | 5,312 / 5,000 字符；52 / 50 段；140 / 128 KB | 选一段 |
| `unreachable` | 〈名〉连不上 | 换服务 |
| `clockSkew` | 电脑时间不准，〈名〉没有接受 | 重试… |
| `needsSetup`；开着的引擎都没有服务配置（〈名〉是引擎名） | 〈名〉还没配好 | 服务设置… |
| `redirected` | 〈名〉把请求转到了别处，没有跟随 | 换服务 |
| `badReply` | 看不懂〈名〉的回复 | 重试… |
| `systemOnly` | 已设为只用系统自带 | 用系统翻译（系统翻译开着才有） |
| 路线所属引擎被关 | 「〈引擎名〉」未开启 | 换服务 |
| 首选找不到 | 首选的翻译服务用不了 | 换服务 |
| 这次选的服务没了 | 〈名〉用不了 | 换服务 |
| 引擎全关了 | 翻译方式全关了 | 去开启 |
| 未完成 | 已收文字，下面一行警告色「未完成」 | 复制、重试… |
| 已过期 | 划掉的旧译文，下面一行「原文已改」 | 翻译 |
| 作废 | 图片改过了 | — |

- 「换服务」弹出路线菜单（画板 LangMenus：小标题「仅这次」、各路线、`issue` 写在右侧并灰显、末项「服务设置…」）。「改密钥…」「服务设置…」「去开启」经 `.reveal` 打开设置的对应页。
- `sameLanguage`、`clockSkew`、`needsSetup`、`redirected`、`badReply`、「未开启」「首选用不了」七句画板上没有，按界面规格第 3 节的写法拟定，可改。
- 面板自己显示全部翻译错误，不经宿主的失败提示窗。交给宿主提示的只有 `perform` 抛出的：功能未开启、缺权限（`translate.shot`）、识字失败。标题是各动作清单里的 `failureTitle`：「没有翻译」。
- 诊断只记阶段、耗时与 `TranslationFailure` 的名字，不记原文、译文、地址、密钥（第 10 节）。

## 8. 设置页与菜单行

照画板 LangSetTrans。功能页由设置框架画，翻译只提供三块内容（扩展点见 needs）：

| 位置 | 内容 | 谁提供 |
|---|---|---|
| 页头 | 「翻译」加总开关 | 框架 |
| 第一张卡 | 「文字翻译」「截图翻译」两行键帽（面板部分的动作，排在组件之前） | 框架按清单生成；「截图翻译」随 TR 出现 |
| 第二张卡 | 三个引擎各一行开关 | 框架 |
| 「系统翻译」行下 | 「语言包」加「管理…」 | T27：`LanguagePacksRow` |
| 「模型翻译」「翻译接口」行尾 | 开着就出「添加服务…」，配过了也在（PLG-02）；「翻译接口」一家厂商都没装时不出 | `AddServiceAccessory`：点了发 `.addService`，到「服务」页直接开始添加，翻译接口只列装着的厂商，模型翻译直接是模型接口的表单（[translate-setup-links](../../translate-setup-links/spec.md)） |
| 第三张卡 | 「译成」弹出菜单；「服务」一行，右侧显示当前首选，点了去「服务」页 | T26：`TranslateDefaultsCard` |

- 设置区视图只读写偏好和 T14 的目录，**不创建任何组件实例**（MOD-01、MOD-03）。
- 「译成」的选项是 `TranslateCommon` 里的一张固定表（与系统翻译支持的语言一致，合并地区后 20 项），第一项「跟随系统」。不向引擎查询，理由同上；所选语言某个引擎不支持时，到用的时候显示「不支持」。
- 「服务」行不自己存首选，只是「服务 → 首选 → 翻译」的入口（SVC-01 归 T14）。
- 菜单：首层常用项 `translate.text` 写在 `App/FavoriteCommands/FavoritesStore.swift` 的 `usual`（不可用时不列）。「全部工具」的「语言」段按目录自动出现「文字翻译」「截图翻译」，`Categories.swift` 已有 `translate → 语言`，不用改。没有活动行，也没有 `holdings`。
- 「固定按键」页：作用域 `translate.panel` 没有专门的标题时退回组件标题「翻译」，不用改 App。

## 9. 性能与空闲时的零活动

| 时刻 | 发生什么 | 不发生什么 |
|---|---|---|
| 启动、开关功能、打开设置 | 只登记清单 | 不创建引擎实例，不查语言状态，不读 T14 的网络列表，不下载语言包 |
| 打开面板 | 创建面板部分与已开启引擎的实例（引擎 `init` 只存依赖）；读一次首选 | 不预热系统翻译，不查全部语言 |
| 开始一次系统翻译 | 查这一对语言的状态，挂承载视图，译完撤下 | 不自动下载 |
| 打开语言菜单 | 查一次支持的语言与各自状态，缓存到关窗 | 不定时刷新 |
| 最后一扇窗与卡片关闭 | 取消任务、撤视图、放开全部订阅；实例还在但不持有任何东西 | 没有计时器、轮询、通知监听 |

- 订阅（目录、首选、交接清单的 `changes`）只在有窗口或卡片时存在。
- 流式显示每个片段只做一次整段替换；片段过密时合并到下一帧再画，不逐字排版。
- 面板部分与引擎都不声明 `background`。

## 10. 隐私

- 系统翻译全程在设备上；语言包下载由系统发起、用户在系统下载框里同意。
- 外接请求只含：确认过的那段原文、语向、厂商协议必需的字段、鉴权。不带图片、音频、来源应用、未选的行、历史、此前的对话、设备信息、附加上下文（TRN-03、A09、A17）。
- 确认框里的正文就是将要发出的正文；语向、路线、原文任一变化都会走到新的 `start`，旧凭证没有地方可用。
- 密钥只在出口调用 `authentication(for:service:secret:at:)`（桥转给 `authenticate`）的那一刻进入适配器，适配器不保存、不打印；配置字段里没有密钥。
- 不存历史，不写缓存，关窗即释放。日志与诊断不含原文、译文、完整地址、请求体、密钥。系统批量请求的 `clientIdentifier` 只放段序号。
- 模型输出按纯文本显示：不识别链接、不渲染富文本、不执行、不自动写剪贴板（LLM-01）。
- 服务菜单的系统选词只收这一次交来的文字，不碰通用剪贴板。快捷键取词在辅助功能读不到时借用通用剪贴板并还原（[翻译自动化](../../translate-auto/spec.md)第 1 节）。

## 11. 测试（都不显示窗口）

一律 Swift Testing，用中文测试名写出被保证的行为，不写固定时长等待（总设计第 9 节）。

- **窗口与视图不进逻辑测试。** `PanelModel` 不碰 AppKit 窗口；组件有一个可替换的 `present`（默认开真窗口），测试换成只记录模型的替身。并排或上下排是纯函数 `PanelLayout.arrangement(width:)`。
- **`FakeTranslationEngine`**（`Tests/TranslateTestSupport/FakeTranslationEngine.swift`，T26；放本插件的测试支持目标，`ToolkitTestSupport` 不依赖任何插件）：按脚本吐事件，能卡住不响应取消、能在被关之后继续吐片段、能记录收到的请求与 `proceed`、`cancel` 次数。`Bench+Translate.swift` 把它装成一个测试引擎组件，配上真实路由与运行时。
- **系统翻译**：`FakeTranslator` 实现 `SystemTranslator`，可设各语言对的状态、译文、取消下载、慢返回。`AppleTranslator` 只做薄封装，靠第 13 节的真机清单。
- **适配器**：`check`、`call`、`parse` 全是纯函数，用固定的 `now`、`salt` 和字节样本测；另有一条源码检查「不出现 `URLSession`」。
- **引擎到出口**：用 T13 提供的可计数替身，核对请求次数、目的地、正文字节。
- **系统选词**：`handle(_:read:)` 传计数的闭包，不碰粘贴板。

| 卡 | 必须有的测试（故意改坏后应失败） |
|---|---|
| T26 | 带原文打开时本机路线立即开始、外接路线停在待发送；改字后旧译文过期且迟到结果不写回；对调语向后旧译文失效；复制只写译文；贴图关着没有钉住、仍能复制；首选找不到时不换路线；关掉引擎后迟到片段不写回；全部真实引擎不在时照样通过；没有可用引擎时 `read` 调用 0 次；选中文字形如动作编号或路径时只作为文字进入面板 |
| T27 | 已装语言包时成功且外接出口 0 请求；缺包取消后回到缺包、原文还在、别的引擎没被调用；相同语言、不支持、认不出各得对应终态；关掉组件后在途以 `engineClosed` 结束且面板别的路线可用；停用后账本为零 |
| T28 | 取消确认 0 请求、确认后恰好 1 次且正文只有指令与原文；断流留片段并标未完成；「只用系统自带」生效后片段丢弃、界面不再更新；重定向、限流、关闭后无第二次请求；回复含链接、命令、工具调用时只当文字；换地址后旧凭证不可用；没有系统翻译也能用 |
| T29 | 49、50、51 段与 128 KiB 上下各一字节；套餐决定主机且对不上时 0 请求；源语言可省；各状态码的归类；去掉 DeepL 后测试厂商仍能走完面板；关掉组件不影响别的引擎 |
| T30 | 20、21 字符与含表情、组合字符的签名输入；4,999、5,000、5,001；时钟偏差单独一态；各业务码的归类；与 DeepL 来回切换时各用各的机密字段；重试会再次确认；不依赖 DeepL 目标也能构建并通过 |
| TR | 识字失败时翻译 0 次调用；系统路线直接出译文、外接停在待发送；选区改选或关闭后迟到结果不显示；有低置信行才出现「校对」；关掉识字后两个动作都不可用而「文字翻译」仍可用（A24） |

运行方式同总设计；本文所有测试都在 `swift test` 里，不新增会弹窗的应用测试。`SelectedTextServiceTests` 放 `AppTests`，同样不开窗。

## 12. 每张卡的改动文件与交接

**框架裁决**（以[框架扩展设计](framework.md)为准；本文其余地方名字与本段不同的以本段为准）

| 本组要的 | 定下来的做法 | 框架卡 |
|---|---|---|
| 公共部分组件 | 清单 `isShared: true`：`translate.panel` 没有开关，任一引擎开着就在，全关时走完整停用流程；功能页上它的动作排在组件卡之前 | F01、F04、F06 |
| 面板入口 | 跨插件统一用契约里的 `EntryID.resultPanel`（原 `.textPanel`）。识字校对窗、听写结果、历史面板也用它取动作，翻译「收文字、收识别行」的动作在 `entries` 里写它即可出现在这些地方 | F01、F04 |
| 不带界面的接力 | `EntryID.pipeline` 进契约 | F01、F04 |
| 选区内结果 | 能力 `.selectionAccessory`、字段 `staysInSelection`，名字与本文一致。`attach` 只认当前选区发起、版本仍是当前的调用，改选之后才回来的译文挂不上去（抛 `.stale`），本组件照常丢弃 | F12 |
| 功能页扩展点 | `Registration.settings`，视图接收 `SettingsContext`；三块设置内容写在 `TranslatePanel/Settings/` 与各引擎目标里 | F06 |
| 设置跳转 | 能力 `.reveal`（原 `.settingsLink`、`SettingsPlace`）：「服务设置…」是 `.services(purpose: "translate")`，「去开启」是 `.component(…)` | F06 |
| 类型化提供者 | 不做。`LiveEngineDirectory(catalog:host:)` 用契约里现有的 `Catalog` 与 `ComponentHost` | — |
| 外接 | 用 T13 的真实接口：能力 `.external`，`ExternalClient.confirm(_:on:)` 后 `send(_:approval:)`，适配器遵守 `ExternalAdapter`。不需要闭包 `VendorCall.finalize`：厂商适配器分 `call`、`authenticate` 两步，桥到 `ExternalAdapter` 的 `draft` 与 `authentication(for:service:secret:at:)`；有道用 `.form` 正文加 `Authentication.fields`，DeepL 用 `Authentication.headers`（已读 T13 源码核对，见 3.4） | T13、T14 |
| 测试引擎 | 放 `Tests/TranslateTestSupport`，不进 `ToolkitTestSupport` | F03（占位） |
| 系统服务菜单 | `Config/App-Info.plist` 与 `INFOPLIST_FILE` 由 F03 建好，T26 只填 `NSServices`；处理者在登记的 `launch` 里设 | F03 |
| 失败标题、常用项 | 动作的 `failureTitle: "没有翻译"`；`translate.text` 已在常用项固定次序里 | F01、F10 |

`Package.swift` 的七个目标与测试、`Plugins.swift` 的插件头（次序 50）与五个占位登记（Panel、System、Model、API、Vendors）已由 F03 一次加好。`TranslateCommon` 在 F03 合入后即可开工。

| 卡 | 拿到 | 交出 | 新增或改动的文件 |
|---|---|---|---|
| T26 | Contracts、`Bench`、Look；框架卡 F04、F06 的「公共部分组件」（`isShared`）「`.resultPanel` 入口」「功能页扩展点」「设置跳转」 | `TranslateCommon`、面板部分与 `translate.text`、引擎目录、系统选词入口、测试引擎 | `Plugins/Translate/Common/{Languages,Route,Engine,EngineDirectory,RoutePreference,Segments}.swift`；`Plugins/Translate/Panel/{PanelComponent,PanelModel,PanelPhase,PanelCopy,PanelLayout,PanelPreferences,PanelWindow,PanelViews,PanelControls,TranslateDefaultsCard}.swift`；`Tests/TranslateTestSupport/{FakeTranslationEngine,Bench+Translate}.swift`；`Tests/TranslatePanelTests/`；`App/SelectedTextService/SelectedTextService.swift`；`App/Composition/Translate/Panel+Registration.swift`；`Config/App-Info.plist`；`AppTests/SelectedTextServiceTests.swift` |
| T27 | `TranslateCommon`、测试引擎的写法 | 组件 `translate.system` | `Plugins/Translate/System/{SystemComponent,SystemEngine,SystemTranslator,AppleTranslator,LanguagePacksRow}.swift`；`Tests/TranslateSystemTests/`（含 `FakeTranslator`）；`App/Composition/Translate/System+Registration.swift` |
| T28 | `TranslateCommon`、T13 的出口与替身、T14 的目录 | 组件 `translate.model` | `Plugins/Translate/Model/{ModelComponent,ModelEngine,AddServiceAccessory}.swift`；`Tests/TranslateModelTests/`；`App/Composition/Translate/Model+Registration.swift` |
| T29 | 同 T28 | 厂商协议、组件 `translate.api`、DeepL 适配器 | `Plugins/Translate/Common/Vendor.swift`；`Plugins/Translate/API/{APIComponent,APIEngine,VendorAdapter,AddServiceAccessory}.swift`；`Plugins/Translate/DeepL/{DeepLVendor,DeepLLanguages}.swift`；`Tests/{TranslateAPITests,TranslateDeepLTests}/`；`App/Composition/Translate/{API,Vendors}+Registration.swift` |
| T30 | 厂商协议 | 有道适配器 | `Plugins/Translate/Youdao/{YoudaoVendor,YoudaoSign,YoudaoLanguages}.swift`；`Tests/{TranslateYoudaoTests,TranslateFlowTests}/`；`Vendors+Registration.swift` 加一行 |
| TR | 面板部分、系统翻译、识字的无界面动作、选区附属槽、「结果留在选区」标记 | `translate.shot`、`translate.image`、选区卡片 | `Plugins/Translate/Panel/{RegionCard,RegionFlow,RegionMount}.swift`；`PanelComponent.swift` 的清单加两个动作；`Tests/TranslatePanelTests/RegionCardTests.swift`、`Tests/TranslatePanelComponentTests/RegionTests.swift`、`Tests/TranslateTestSupport/FakeReader.swift`、`AppTests/TranslateInlineTests.swift` |

**原先要主会话串行加的行**（框架裁决后只作记录：`Package.swift`、`Plugins.swift`、`App.xcconfig`、`StatusMenu.swift` 已由 F03、F10 加好；处理者在本组登记文件的 `launch` 里交给 `app.serviceMenu`，`NSApp.servicesProvider` 由 `AppDelegate` 传入的闭包设；失败标题写在动作的 `failureTitle`，不改 `FailureNotice.swift`；「钉住」加 `.resultPanel` 由 F04 做，加 `.service` 由 F21 做）

| 文件 | 行 | 卡 |
|---|---|---|
| `Package.swift` | 第 2 节各行，加各自的测试目标，库产品里加目标名；测试替身放 `Tests/TranslateTestSupport`（依赖 `TranslateCommon`），`ToolkitTestSupport` 不加依赖 | 各卡 |
| `App/Composition/Plugins.swift` | `pluginHeaders` 加 `PluginManifest(id: "translate", title: "翻译", symbol: "translate", order: 50, components: [])`；`registrations` 加 `.translatePanel`，以后各加 `.translateSystem`、`.translateModel`、`.translateAPI` | T26 起 |
| `App/Shell/AppDelegate.swift` | 启动完成时 `NSApp.servicesProvider = SelectedTextService(…)` | T26 |
| `Config/App.xcconfig` | `INFOPLIST_FILE = Config/App-Info.plist` | T26 |
| `App/Shell/StatusMenu.swift` | `common` 末尾加 `"translate.text"` | T26 |
| `App/Shell/FailureNotice.swift` | 标题表加 `translate.text`、`translate.shot` → 「没有翻译」 | T26、TR |
| `Plugins/Capture/Pin/PinComponent.swift` | 「钉住」的 `entries` 加 `.resultPanel`、`.service` | `.resultPanel` 由框架卡 F04 加，`.service` 由 F21 加，T26 不改这个文件 |
| `App/Composition/Translate/Panel+Registration.swift` | T14 落地后把 `RoutePreference` 的登记换成读 T14 的适配 | T14 之后 |

`Panel+Registration.swift` 的形状：

```swift
extension Registration {
    static let translatePanel = Registration(plugin: "translate", components: [TranslatePanelComponent.self], services: { app in
        // 先造好再交进闭包：能力表归装配所有，闭包里再引用装配就成了环。
        let directory = LiveEngineDirectory(catalog: app.center.catalog, host: app.runtime), preference = ProviderPreference(app.providers)
        app.capabilities.register(.translationDirectory) { _ in directory }
        app.capabilities.register(.routePreference) { _ in preference }
    }, settings: [
        SettingsSection(component: "translate.panel", slot: .page(order: 0)) { AnyView(TranslateDefaultsCard($0)) },
    ], launch: { app in
        app.serviceMenu(SelectedTextService(center: app.center) { [weak center = app.center] in center?.onFailure($0, $1) })
    })
}
```

给别组的话：识字校对窗和听写结果窗里固定叫「翻译」的按钮，在 `handoff.actions(at: .resultPanel, for:)` 取到的动作里按编号找 `translate.text`（框架裁决 26）。不取「第一个」：「钉住」同样接受文字与识别行，次序在前时按钮就成了钉住。找不到就不显示「翻译」（T23 另注）；找到后 `handoff.perform("translate.text", at: .resultPanel, input: .lines(选中的行) 或 .text(修订稿))`。T09 的拖入清单里「作为原文翻译」就是 `translate.text`，标题怎么写归 T09。

## 13. 风险与待实测

| 项 | 为什么拿不准 | 不成立时的退路 |
|---|---|---|
| `translationTask` 在窗口面板里的隐藏视图中触发 | 只读了接口，没有装语言包，没跑过 | 把承载视图做成可见的 1 × 1 透明视图；仍不行则 26.0 起改用直接会话，15.x 标为不支持并在卡片上说明 |
| 同上，在选区层（不激活、层级很高的面板）里触发 | 同上 | 选区卡片遇到系统路线时把文字转到面板窗口翻译；26.0 起已装语言包的可用直接会话，不需要视图 |
| 已装语言包时断网成功（A09） | 本机没装语言包 | 无退路，T27 真机验证时必须过 |
| 用户取消系统下载框时抛什么 | 文档没写 | 设计不区分抛了什么：重新查一次语言包，仍缺就回到「缺语言包」，已经装好就直接译 |
| 任务取消能否中止系统翻译 | 15.x 没有 `cancel()` | 结果按版本丢弃；长文本可能白算一次 |
| 很长的原文交给系统翻译要多久 | 没有公开上限 | 实测后给系统路线加本地段数上限，超了显示「超出长度」 |
| 「管理…」能否直达「翻译语言」 | 系统设置的地址没有公开文档 | 只打开「语言与地区」 |
| 服务菜单：新装后何时出现、是否默认勾选、应用没运行时由服务拉起能否收到这次调用 | 都要真机 | 出现得晚：首次打开时调一次 `NSUpdateDynamicServices()`。没默认勾选：在翻译页加一句指路。拉起后收不到：保留，由用户再点一次 |
| 有道签名的长度单位、换行是否原样返回 | 官方示例各语言不一致 | 单位集中在一个函数；换行不保留时不给 `segments`，整块显示 |
| 本机模型输出里的思考标记、代码围栏 | 模型各异 | 首版原样显示；确有困扰再议，不在适配器里猜 |
| 真实联调 | 没有用户授权的密钥，项目文档不构成付费调用授权 | 验收记「模拟通过」，真实联调标「未验证」，等用户自己发起 |
