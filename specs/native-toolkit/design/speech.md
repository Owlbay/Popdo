# 语音输入实现设计（T31、T32、T33）

供 T31、T32、T33 的实现者共同遵守。需求以 [spec.md](../spec.md) 为准，界面以[界面规格](../../interface/spec.md)和画板 Mic* 为准，写法沿用[截图那一套的设计](../design.md)（下称「总设计」）。本文只定代码怎么分、接口长什么样、每一步谁负责。与规格冲突时停下来问。

**核实状态**（2026-12-24，macOS 27.3，Xcode 27.3，部署目标 15.0）

| 事项 | 结果 |
|---|---|
| `SFSpeechRecognizer`、`requiresOnDeviceRecognition`、`supportsOnDeviceRecognition` | 头文件：macOS 10.15 起，27.3 SDK 未标弃用。`addsPunctuation` 13 起 |
| `SpeechAnalyzer`、`DictationTranscriber`、`SpeechTranscriber`、`AssetInventory` | `.swiftinterface`：全部 macOS 26 起，部署目标 15.0 用不了 |
| 只读探针（不请求授权、不开麦克风）：`authorizationStatus()` | 返回未决定，没有弹窗 |
| 同一探针：本机识别能力 | `supportedLocales` 63 个；zh-CN、en-US 支持本机识别，zh-TW、zh-HK、yue-CN、ja-JP 在这台机器上不支持。结论：能力随机器上已装的语言变，必须每次开始前现查 |
| `CGPreflightPostEventAccess` / `CGRequestPostEventAccess`、`CGEventPostToPid`、`CGEventKeyboardSetUnicodeString` | 头文件：10.15、10.11、10.4 起 |
| `kAXSelectedText`、`kAXSelectedTextRange`、`kAXSecureTextFieldSubrole`、`IsSecureEventInputEnabled` | 头文件里都有 |
| `AVCaptureAudioDataOutput.audioSettings`（指定输出格式） | 头文件：只有 macOS 有 |
| 工程里没有 `App/Info.plist` | 用途说明写在 `Config/App.xcconfig` 的 `INFOPLIST_KEY_*`，任务卡说的「App/Info.plist」指这里 |
| 真实收音、识别、插入、外接请求 | **未测**，全部要授权或联网，列在第 14 节 |

## 1. 全貌

先走一遍：用户在「文本编辑」里按住 ⌃⌘M 说「周四下午三点交付」，松开，把「三点」改成「四点」，按回车。

```mermaid
sequenceDiagram
    participant K as Hotkeys
    participant R as CommandRouter
    participant D as Dictation (T31)
    participant M as 麦克风协调 (T11)
    participant C as AudioCapture
    participant E as SpeechEngine
    K->>R: 按下：start(speech.dictation.start)
    R->>D: perform(call)
    D->>M: acquire → 占用（被占则抛 .busy）
    D->>D: 查权限、查语言能不能本机识别
    D->>C: start，样本直接交给 E
    C-->>D: 第一块样本
    D->>R: report 一次（带 clock），浮条显示「正在听」
    K->>R: 松开：control(.finish)
    R->>D: control(.finish)
    D->>C: stop
    D->>M: release（先放麦克风）
    D->>E: finish → 等最终文字
    E-->>D: 「周四下午三点交付」
    D->>D: 显示结果面板
    D-->>R: 返回 .empty，会话结束
    Note over D: 用户改字、按回车：只把改后的文字写进剪贴板，面板关闭
```

六条规则，后面都是它们的展开：

1. **一次听写 = 一次 `perform`，到结果面板出现为止**。校对阶段不算会话（理由：麦克风已放开，菜单不该还显示「停止听写」；总设计里编辑、贴图也是窗口就绪即返回）。
2. **听写只有一个组件、一个动作**。插入（T32）与外接转写（T33）不是组件，是两个可缺席的能力，由各自的目标实现、在 App/Composition 登记，听写在清单的 `optional` 里声明（理由：规格定了 15 个可开关组件，语音只有「听写」一个；删掉任一目标，听写不改代码照常构建）。
3. **听写自己显示失败**，不走宿主的提示窗（理由：画板 MicStates 的十二格都画在浮条上，还带「回到录屏」「重录」这类当场能点的按钮）。
4. **权限在 `perform` 里按当前设置请求**，动作描述的 `permissions` 留空（理由：语音识别只有选系统识别时才要，辅助功能只有开了插入才要；麦克风也放进来，授权期间松手才能提示「重新按住」）。
5. **声音只在内存里**。系统识别时样本直接进识别器，不留；外接时留一份 16 kHz 单声道片段，最多 45 秒约 1.4 MB，记在账本上。任何路径都不写盘。
6. **写别的应用只写一次**。写之前复核目标，写之后核对结果，核对不了就说「可能已插入」，不再试。

## 2. 目标划分与依赖方向

```mermaid
flowchart TD
    App["App/Composition/Speech/*+Registration"] --> Dict[SpeechDictation]
    App --> Ins[SpeechInsert]
    App --> Ext[SpeechExternal]
    Dict --> Common[SpeechCommon]
    Ins --> Common
    Ext --> Common
    Dict --> Mic["Microphone (T11)"]
    Dict --> Look
    Ext --> Req["ExternalRequests (T13)"]
    Ext --> Prov["Providers (T14)"]
    Common --> Contracts
```

三个目标互不导入，只认 `SpeechCommon` 里的协议（`DependencyTests` 已放行同插件的 `Common`）。目标名照总设计：插件目录名加组件目录名。

```text
Packages/Toolkit/Sources/Plugins/Speech/
├─ Common/                         SpeechCommon      T31 建
│  ├─ AudioClip.swift              内存里的一段录音，能编成 WAV
│  ├─ SpokenText.swift             先后两段话怎么接
│  ├─ TextInsertion.swift          插入的协议、钥匙、不能插入的原因
│  └─ ClipTranscription.swift      外接转写的协议、钥匙、识别方式的选择
├─ Dictation/                      SpeechDictation   T31
│  ├─ DictationComponent.swift     清单、perform、control、shutdown
│  ├─ DictationSession.swift       一次听写的状态机，不碰窗口与系统框架
│  ├─ DictationSettings.swift      偏好值
│  ├─ Settings/{SettingsModel,SettingsView}.swift  设置区的行
│  ├─ Wording.swift                全部文案，状态 → 文案是纯函数
│  ├─ PanelState.swift             浮条与结果面板的状态、操作与 PanelSurface 协议
│  ├─ PanelModel.swift             给视图用的可观察包装
│  ├─ PanelWindow.swift            窗口：PanelWindows、ReviewPanel
│  ├─ StripView.swift              浮条的视图
│  ├─ ReviewView.swift             结果面板的视图
│  ├─ AudioCapture.swift           协议 + SystemAudioCapture
│  ├─ SampleTap.swift              样本的去处与音量
│  ├─ SpeechEngine.swift           协议 + AppleSpeechEngine
│  └─ Environment.swift            注入点
├─ Insert/                         SpeechInsert      T32
│  ├─ TextTargetProbe.swift        协议 + SystemTextTargetProbe（辅助功能与事件投递的薄封装）
│  ├─ InsertionRules.swift         纯函数：能不能插、走哪条路、怎样算写进去了
│  └─ SystemTextInsertion.swift    实现 TextInsertion
└─ External/                       SpeechExternal    T33
   ├─ TranscriptionAdapters.swift  whisper.cpp 与 /v1/audio/transcriptions：请求草稿与响应解析，纯函数
   ├─ Multipart.swift
   └─ ExternalTranscription.swift  实现 ClipTranscription，接 T13、T14
App/Composition/Speech/{Dictation,Insert,SpeechExternal}+Registration.swift
Packages/Toolkit/Tests/{SpeechCommon,SpeechDictation,SpeechInsert,SpeechExternal}Tests/
```

`Package.swift` 每卡加的行（由主会话串行加入）：

```swift
component("SpeechCommon", path: "Speech/Common"),                                                           // T31
component("SpeechDictation", path: "Speech/Dictation", services: ["SpeechCommon", "MicrophoneAccess", "Look"]),   // T31
component("SpeechInsert", path: "Speech/Insert", services: ["SpeechCommon"]),                               // T32
component("SpeechExternal", path: "Speech/External", services: ["SpeechCommon", "ExternalRequests", "Providers"]), // T33
```

`MicrophoneAccess`、`ExternalRequests` 是 T11、T13 已落地的目标名（能力 `.microphone`、`.external`）；`Providers` 是 T14 的目标名（能力 `.providers`，用途 `ServicePurpose.transcribe`）。见[框架扩展设计](framework.md)第 4 节。这几行已由框架卡 F03 写进 `Package.swift`。

**去掉插入或外接**：删目录、登记文件、`Plugins.swift` 里的名字、`Package.swift` 里它的行与测试目标。听写领不到对应能力，设置里那一行不出现，结果面板只有「复制」，其余不变。

## 3. 对外契约

### 清单与动作（T31）

| 项 | 值 | 理由 |
|---|---|---|
| 组件 | `speech.dictation`，标题「听写」，默认关，图标 `mic`，`background: nil`，`storedData: []` | 待命零活动，不存内容 |
| 动作 | `speech.dictation.start`，标题「听写」，别名「按住说话」「语音输入」「说话转文字」「语音转文字」 | 菜单行是「听写 00:08」「停止听写」，标题要能拼进去 |
| 入口与触发 | `entries: [.menu, .search, .hotkey, .resultPanel]`，`triggers: [.press, .hold]`，`prefersHold: true`，不给建议键 | 默认不绑；按住只能来自快捷键，菜单与搜索自然是点按。`.resultPanel` 是给自己的结果面板「重录」用的：经交接重新发起自己的动作，入口必须在 `entries` 里 |
| 重复触发 | `onRepeat: .finish`，`controls: [.finish, .reveal]` | 点按模式再按一次即停；菜单的「停止听写」是同一个控制 |
| 必需能力 | 麦克风协调、`.clipboard`、`.preferences`、`.systemEvents` | 缺一不可 |
| 可选能力 | `.handoff`、插入、外接转写，以及第 12 节里宿主新增的几项 | 缺了只少对应功能 |
| `permissions`（动作） | 空 | 见规则 4 |
| `permissions`（清单，用途说明） | 麦克风「听写时用麦克风收音，说完就停」；语音识别「在这台电脑上把你说的话转成文字」；辅助功能「把听写的文字写进你正在用的输入框」 | 权限页与说明窗用 |
| `effects` | `.recordsAudio`、`.writesClipboard` | 外部入口因此进不来 |
| 固定键 | 作用域 `speech.result`：回车「复制或插入」，Esc「放弃」 | 列在固定按键页，也拦住全局绑定 |

结果面板里的文字框不收换行：回车就是主按钮，粘贴进来的换行换成空格（理由：听写结果本来是一段话；没有换行，向别的应用写字时就不可能替用户按下回车）。输入法组词期间回车、Esc 先交给输入法。

### SpeechCommon（T31 建，T32、T33 实现）

```swift
/// 16 kHz、单声道、16 位。只在内存里。
public struct AudioClip: Sendable {
    public let samples: [Int16]
    public var duration: Duration { get }
    /// 0…1，最响的一个样本。
    public var peak: Double { get }
    /// 44 字节头加样本。文件名由发送方另给，不含路径与设备名。
    public func wav() -> Data
}

public enum InsertionBlock: Sendable, Equatable {
    /// 应用、窗口、控件或光标变了。一旦出现就不再恢复。
    case changed
    case secure, terminal, hasSelection, notFound, needsPermission
}
public enum InsertionOutcome: Sendable, Equatable { case inserted, unverified }
/// 开始听写时记下的目标。不透明，细节在实现方手里。
public struct InsertionTicket: Sendable, Hashable { public let id: UUID; public let appName: String? }

@MainActor public protocol TextInsertion: AnyObject {
    /// 开始听写时调用一次。不弹授权；没权限、认不出也照样返回凭据，之后 `check` 给出原因。
    func capture() async -> InsertionTicket
    /// 此刻还能不能插入。只读。
    func check(_ ticket: InsertionTicket) async -> InsertionBlock?
    /// 先复核再写，只写一次。复核不过抛 `.stale`、不写，原因再用 `check` 取。抛别的错一律当作可能已写进去。
    func insert(_ text: String, into ticket: InsertionTicket) async throws(ActionError) -> InsertionOutcome
    func discard(_ ticket: InsertionTicket)
}

public enum RecognitionChoice: Sendable, Hashable { case system, service(String) }
public struct TranscriptionService: Sendable, Identifiable, Equatable {
    public let id: String, title: String
    /// 主机，如「127.0.0.1:8080」。
    public let detail: String
    /// 现在不能用的原因，如「要先测试」；能用为 nil。
    public let problem: String?
}
public enum TranscriptionOutcome: Sendable, Equatable {
    case text(String)
    /// 确认框里点了「重录」。
    case rerecord
    /// 标题、补充一句、能不能「重新发送…」。片段由调用方留着。
    case failed(title: String, detail: String?, canResend: Bool)
    /// 所选服务不在了或还没有服务。
    case noService
}
@MainActor public protocol ClipTranscription: AnyObject {
    var changes: ChangeSignal { get }
    /// 只读配置，不探测网络。
    var services: [TranscriptionService] { get }
    /// 就是「服务」页里转写的首选，两处是同一份。
    var choice: RecognitionChoice { get set }
    /// 预览确认 → 只发一次 → 文字。用户取消预览抛 `.cancelled`。
    /// `onSend` 在用户确认之后、发出之前通知一次：听写据此才显示「正在转写」。
    func transcribe(_ clip: AudioClip, language: String, onSend: @escaping @MainActor () -> Void) async throws(ActionError) -> TranscriptionOutcome
}

/// 先后得到的两段话怎么接：外接转写的分段、接着上一段再录的，用同一条规则。
/// 挨着汉字、假名、全角标点直接相连，别的文字（含韩文）之间空一格。
public enum SpokenText { public static func join(_ old: String, _ new: String) -> String }

extension Capability where Service == any TextInsertion { public static var textInsertion: Self { Self("speech.insertion") } }
extension Capability where Service == any ClipTranscription { public static var clipTranscription: Self { Self("speech.transcription") } }
```

登记写法与选区一样，按 Owner 各发一份，实现里每个有副作用的方法先 `owner.checkActive()`：

```swift
extension Registration {
    static let speechInsert = Registration(services: { app in
        app.capabilities.register(.textInsertion) { SystemTextInsertion(owner: $0) }
    })
}
```

### 对底座的期望

T11、T13、T14 由别的团队设计，这里只写听写用到的最小面。它们落地的签名不同时，只改 `DictationSession.record()`（T11）和 `ExternalTranscription.swift`（T13、T14）两处。

| 来自 | 听写要的 | 用在哪 |
|---|---|---|
| T11 | `acquire` 同步完成、不弹窗、不开设备；被占时抛 `.busy(占用组件, 占用会话)`；返回的占用可重复 `release()`，记在账本上 | 准备阶段第一步 |
| T11 | 输入设备的列表与变化；选了哪个由听写自己记（第 4 节） | 设置页的「麦克风」 |
| T11 | 「回到占用者界面」的办法（见第 12 节第 9 项） | 「回到录屏」 |
| T13 | 一次调用完成「预览确认 → 发一次 → 回结果」；预览能放一段可试听的录音；确认框能多一个按钮「重录」；失败给标题、补充句、能否重试，超时按是否收费分两句；30 秒超时 | T33 |
| T14 | 用途为转写的服务列表；转写首选（含「系统」）可读可写；类型里有 whisper.cpp（只填地址）与云端转写；「只用系统自带」开着时外接一律不可用 | T33；设置页的「识别」 |

## 4. 数据与存储格式

**偏好**（`Preferences`，`settingsVersion = 1`）

```swift
struct DictationSettings: Codable, Equatable {
    /// BCP-47，如 "zh-CN"。nil：按系统语言顺序取第一个能本机识别的。
    var language: String? = nil
    /// nil：跟随系统。连名字一起记，拔掉以后设置页还叫得出它。
    var microphone: Microphone? = nil   // { id, name }
    var insertsIntoOtherApps = false
}
```

读不出来用默认值继续（`PreferenceVault` 会留底）。每次开始听写时现读，不缓存（理由：设置页改完不用通知活着的实例）。

不在这里存的两样，各只有一个出处：

| 设置 | 存在哪 | 理由 |
|---|---|---|
| 快捷键、按住还是点按 | `HotkeyBinding`（宿主） | 所有入口共用一份绑定，规格不许插件另存 |
| 识别方式 | T14 的转写首选，经 `ClipTranscription.choice` 读写 | 「服务」页与本页是同一个值 |

**落盘**：没有。不用 `DataVault`。

**账本**

| 条目 | 何时记 | 何时清 |
|---|---|---|
| 麦克风占用（T11 记） | `acquire` | 停止收音的同一段执行里，早于等待转写 |
| 「听写录音」加字节数 | 外接方式开始采集时 | 转写成功、放弃、关面板、关闭功能 |
| 「听写转写」 | 开始等最终文字或外接结果 | 得到结果、取消 |

## 5. 状态机与关键流程

```mermaid
stateDiagram-v2
    [*] --> 准备
    准备 --> 提示: 占用、缺权限、语言不支持、没有麦克风、没有服务、服务用不了
    准备 --> 收音: 第一块样本到达，首次 report
    准备 --> [*]: 取消，或松手时还没有样本
    收音 --> 转写: 松手、再按、停止、满 45 秒
    收音 --> 转写: 锁屏、休眠、设备断开、权限被关（记下原因）
    收音 --> 提示: 同上，用的是外接方式（不自动发，按钮「发送…」）
    收音 --> [*]: 取消（清空）
    转写 --> 待发送: 外接方式且有声音
    待发送 --> 转写: 确认发送
    待发送 --> 准备: 重录
    待发送 --> [*]: 取消
    转写 --> 校对: 得到文字。perform 返回
    转写 --> 提示: 没听到声音、没收到结果
    转写 --> [*]: 取消（丢弃迟到结果）
    提示 --> 准备: 重录
    提示 --> 待发送: 重新发送…、发送…
    提示 --> 转写: 重新发送…，识别方式已改回系统
    提示 --> [*]: 关闭
    校对 --> 准备: 重录（丢掉这段）
    校对 --> 准备: 再次触发听写（接着录，这段留着）
    校对 --> [*]: 复制成功、插入已核实、放弃
```

「准备」到「转写」在 `perform` 里；到「校对」或「提示」时 `perform` 已经返回，面板由组件自己拿着，`shutdown()` 负责关。

### 准备的顺序（固定）

1. `acquire` 麦克风。被占 → 提示「录屏正在用麦克风」。
2. 开着「插入到其他应用」且领得到插入能力：`capture()` 记目标，与后面几步同时进行（理由：目标要在用户动手之前记下，又不能拖慢开始）。
3. 读识别方式。选了服务但服务不在 → 提示「还没有转写服务」；在但没测过或密钥无效 → 提示服务名加原因。都在收音之前说，不等录完。
4. 麦克风权限；系统识别再加语音识别权限。没问过就请求，问过没给直接提示，不再弹窗。
5. 系统识别：查这个语言有没有识别器、支不支持本机识别、此刻可不可用。
6. 开始采集。没有输入设备，或打开后 5 秒没来第一块样本 → 提示「没有可用的麦克风」。
7. 第一块样本到达：首次 `call.report`，显示「正在听」。

每个 `await` 之后重查 `Task.isCancelled` 与 `owner.isActive`。任何一步没过都先 `release` 麦克风再显示提示。

**授权时松手**：第 4 步真的弹过授权窗，其间收到 `.finish`，授权通过后不收音，提示「重新按住 ⌃⌘M 说话」（按住模式）或直接结束（点按模式）。没弹窗而松手早于第一块样本，按误触处理，直接结束不提示（理由：用「有没有样本」判断，不用时长阈值，测试里不必等时间）。

### 停止与转写

- 停止的四个来源走同一个函数，只生效一次：`control(.finish)`（松手、再按、菜单）、浮条上的「停止」、满 45 秒、中断。
- 顺序固定：报 `isFinishing` 并换成「正在转写」 → 停采集 → 放麦克风 → 才开始等文字（理由：停设备要等一会儿，这期间菜单不该还给「停止听写」）。
- 计时来自注入的每秒一跳的序列：第 1 跳起浮条显示时长（会话状态只在开始时带 `SessionStatus.clock` 报一次，不每秒 `report`），第 40 跳起显示「还剩 5 秒」到「还剩 1 秒」，第 45 跳停止。
- 系统识别的结果只有三种去处：

| 识别器给出 | 去向 |
|---|---|
| 最终结果，有字 | 校对 |
| 最终结果是空的，或出错、停止后 5 秒没等到最终结果，且从没出过草稿 | 提示「没听到声音」 |
| 出错，或停止后 5 秒没等到最终结果，但出过草稿 | 提示「没有转写出来」，草稿不交付（MIC-02） |

- 中断（锁屏、休眠、设备断开、权限被关）：系统识别照常等最终结果，有字就进校对，面板带一句原因，只能复制；没字就直接结束。外接方式不自动发，提示原因加「发送…」，录音留着。

### 外接转写（T33 接上后）

```mermaid
sequenceDiagram
    participant D as Dictation
    participant X as ExternalTranscription (T33)
    participant G as 外接出口 (T13)
    Note over D: 收音中：样本只进内存片段，没有任何请求
    D->>D: 停止，放麦克风。peak 低于阈值 → 「没听到声音」，不往下走
    D->>X: transcribe(clip, language, onSend)
    X->>G: 请求草稿 + 预览（试听、地址、模型、语言、大小、费用）
    alt 取消
        G-->>D: .cancelled，片段释放
    else 重录
        G-->>D: .rerecord，片段释放，重新开始
    else 发送
        X-->>D: onSend：浮条显示「正在转写」，报 isFinishing
        G->>G: 只发一次
        G-->>X: 响应
        X-->>D: .text → 校对，片段释放
    else 没收到完整结果
        X-->>D: .failed(…, canResend: true)，片段留着，「重新发送…」再走一遍确认
    end
```

- 浮条在确认期间收起，确认框是 T13 的；发送后浮条显示「正在转写」加取消。
- 识别方式在确认或发送期间变了（`changes` 触发且 `choice` 与开始时不同）：取消这次调用，用新的选择重新走确认。旧响应由 T13 丢弃。
- 仅用外接时第 4、5 步不碰语音识别权限与 `SFSpeechRecognizer`。
- 留着的录音只在用户关掉提示、点「重录」、另起一次并开始收音、转写成功、关闭功能时释放。「重新发送…」没能发起（别的操作占着、路由拒绝）时，提示与录音原样放回；正有一次在进行，就等它收场再放回。
- 重新发送时识别方式已改回系统：把这段录音交给系统识别，不必重录。没有语音识别权限、不支持这种语言、没转写出来，都照样提示并留着录音；从「去允许」「更换…」回来，提示变成「没有转写出来」加「重新发送…」。

### 插入（T32）

```mermaid
flowchart TD
    A["点「插入到「文本编辑」」或按回车"] --> B{"复核 check"}
    B -->|有原因| N["只留「复制」，写出原因"]
    B -->|通过| K{"回车已抬起?"}
    K -->|抬起了，或不是按回车| H["收起结果面板"]
    K -->|没等到：键盘给了别处、面板关了| B
    H --> W{"控件能直接改选中文字?"}
    W -->|能| X["设 AXSelectedText，一次"]
    W -->|不能，但内容可改，且有事件投递权限| Y["向目标进程发带 Unicode 的按键，一次"]
    W -->|都不行| N2["没找到输入位置"]
    X --> V{"读回，光标前移了这么多字?"}
    Y --> V
    V -->|是| OK["结束"]
    V -->|否或读不到| U["再显示面板，写「可能已插入，先看看「文本编辑」」，只留「复制」"]
```

**等回车抬起**：按下回车就算收下，按钮变灰、字不能改，不接受第二次交付；抬起以后才收起面板并写入（理由：面板一收，还按着的回车连发就落到目标应用里了）。没等到抬起就不写，回到复核。「复制」同样等抬起再收面板。用 Esc（或焦点在 × 上按空格）放弃时，文字和目标当场丢掉、面板当场看不见，但键盘留到抬起才交还，连发的都吞掉。按着 ⌘ 时的抬起系统不派给窗口，所以每次收到按键、每次要等之前都再查一遍键盘的实际状态。⌘⏎ 不交付。

**记目标**（`capture`）：前台应用的进程号与包名、该应用的焦点窗口、焦点控件、选区范围、字符数、能否设置选中文字、能否改内容，以及当时安全输入是否开着（理由：结果面板一拿到键盘，密码框就会把它关掉）。记下以后就听前台应用的变化。读辅助功能在后台线程做，每个应用的消息超时设 0.25 秒（理由：对方卡死时默认要等 6 秒）。

**复核**（`check`）按下表从上到下，命中即返回：

| 条件 | 结果 |
|---|---|
| 没有辅助功能权限 | `needsPermission` |
| 之前已判过 `changed` | `changed` |
| 记目标时就没有前台应用 | `notFound` |
| 从记目标起前台换过别的应用（切走又切回也算，本应用自己来到前台不算），或此刻前台应用、焦点窗口、焦点控件、选区起点与记下的不同 | `changed`，并记住 |
| 记目标时或此刻安全输入开着，或控件子角色是安全文本框 | `secure` |
| 包名在终端名单里 | `terminal` |
| 选区长度不为零 | `hasSelection` |
| 记目标时就没读到焦点控件或选区（包括当时没有权限、之后才补上），此刻对方没有应答，角色不是文本框、文本区、组合框，或目标是本应用自己 | `notFound` |
| 控件不能直接改选中文字，且内容不可改或没有事件投递权限 | `notFound` |

- 结果面板是不激活的面板，拿键盘时前台应用仍是原来那个，所以「前台应用没变」可以直接比（**待实测**，退路见第 14 节）。
- 重新复核的时机：面板出现、面板得到或失去键盘、前台应用变化、授权变化、点按钮时。不轮询。
- 两条写入的路在写之前选定，写了就不换路（理由：换路等于投递第二次）。发按键时每个事件最多 20 个 UTF-16 单元，按字素切，`flags` 清空，按下与抬起各一次。写之前把换行、制表符等控制字符换成空格；之后每 100 毫秒读一次、最多 1 秒，光标要正好前移这么多，读得到全文长度时也要多出这么多。
- 终端名单：`com.apple.Terminal`、`com.googlecode.iterm2`、`dev.warp.Warp-Stable`、`net.kovidgoyal.kitty`、`com.mitchellh.ghostty`、`org.alacritty`、`io.alacritty`、`co.zeit.hyper`、`com.github.wez.wezterm`。
- 剪贴板不读不写，不发 ⌘V，不发回车。

## 6. 并发与取消

| 在哪条线上 | 做什么 |
|---|---|
| 主线程 | 状态机、面板、全部决定 |
| 采集队列 | 把样本转成 `[Int16]`；系统识别时追加给识别请求，外接时追加进带锁的片段；每 1600 个样本算一次音量回主线程（约每秒 10 次，按样本数不按计时器） |
| 识别器回调 | `recognizer.queue = .main`，回调里只取出文字、是否最终、有无错误 |
| 后台 | 读写辅助功能；外接请求由 T13 发 |

- 每次听写一条自己的信号流，松手、到时、中断、识别与外接结果都排进去，一次处理一个；收场后没人再听，迟到的回调因此碰不到下一次（MIC-03「忽略旧回调」）。
- `perform` 里所有等待都响应取消。取消一律是「清空」：停采集、放麦克风、取消识别任务、释放片段、收起浮条，抛 `.cancelled`。
- 锁屏时按住的会话会被 `HotkeyCenter.releaseHeld()` 取消，所以**按住模式下锁屏是清空，点按模式下锁屏是带原因进校对**。两个监听谁先到都一样：进校对要先等一次 `await`，取消在那之前已经生效。
- `control(.finish)` 同步送达，只置标记并唤醒状态机，不在里面做耗时的事。
- `shutdown()`：取消并等待自己的任务 → 停采集 → `release` 占用 → `discard` 目标 → 释放片段 → 关面板 → 撤 `SystemEvents` 订阅。可重入，返回后账上为零。
- 收音期间才订阅 `SystemEvents`，停止即撤。

## 7. 界面与文案

浮条与结果面板的尺寸、间距、颜色照 `docs/design/f_mic.py`（`strip`、`busybar`、`result`、`states_`、`rstates`）：浮条有草稿时宽 420、没有时 340，提示宽 340、结果面板宽 460，圆角 14；控制行高 48；收音圆点 28、底色用 `.recordingRed`；波形 3 宽 6 距、高 24；草稿 15 号次要色；结果文字 16 号、行高 1.65、最少 96 高；警告条用 `warningFill`；底栏高 52。

| 面板 | 拿不拿键盘 | 理由 |
|---|---|---|
| 收音、转写、提示浮条 | 不拿 | 用户的光标要留在原处；所以收音时没有 Esc，取消靠浮条上的 × |
| 结果面板 | 拿，但不激活本应用 | 要改字；前台应用不变，插入目标才不失效 |

位置：有键盘焦点的那块屏的可见区域内水平居中，底边离可见区域底部 140。可以拖走，不记位置。

**收音浮条**

| 情况 | 显示 |
|---|---|
| 第 1 秒内 | 「正在听」，波形是一排点 |
| 之后 | 时长「00:08」；系统识别时上面一行是草稿 |
| 最后 5 秒 | 「还剩 4 秒」，失败色 |
| 按住模式 | 右侧「松开停止」加停止图标、× |
| 点按模式 | 主按钮「停止 ⌃⌘M」（没绑键或放不下时只写「停止」）、× |
| 转写中 | 转圈加「正在转写」、×（取消） |

**提示浮条**（错误 → 文案 → 按钮）

| 原因 | 文案 | 按钮做什么 |
|---|---|---|
| 麦克风权限问过没给 | 没有麦克风权限 | 去允许：打开系统设置对应页 |
| 语音识别权限问过没给 | 没有语音识别权限 | 去允许 |
| `acquire` 抛 `.busy` | 录屏正在用麦克风（名称取占用组件的标题） | 回到录屏 |
| 结果为空，或片段太静 | 没听到声音 | 重录 |
| 没有输入设备，或 5 秒没来样本 | 没有可用的麦克风 | 选麦克风…：打开设置里那一行 |
| 没有识别器或不支持本机识别 | 系统识别不了这种语言 | 更换…：打开设置里「语言」那一行 |
| 识别器此刻不可用 | 系统识别现在用不了 ※ | 更换… |
| 有草稿但没等到最终结果 | 没有转写出来 ※ | 重录 |
| 录好的一段没转写出来，录音还在 | 没有转写出来 ※ | 重新发送… |
| 外接：收音中断，还没发 | 中断的原因，如「锁屏后停止录音，后面的没录上」 | 发送… ※ |
| 外接：首选的服务现在用不了 | 服务名，第二行是原因，如「要先测试」 ※ | 服务设置…：打开「服务」页里转写那一组 |
| 外接：没收到完整结果 | T13 给的两行，如「没收到完整结果」「服务可能已处理过」 | 重新发送…；不能重发时是「重录」 |
| 外接：没有服务 | 还没有转写服务 | 添加服务…：同上 |
| 授权时已经松手 | 重新按住 ⌃⌘M 说话（没绑键写「重新按住快捷键说话」） | 无，4 秒后自己收起 |

带 ※ 的画板里没有，是本设计补的，交界面负责人过目后可改。有按钮的提示留到用户关闭或下次开始。

**结果面板**：左「翻译」「重录」，右是交付按钮，右上 ×「放弃」。

| 情况 | 警告条 | 右侧按钮 |
|---|---|---|
| 没开插入，或没有插入能力 | 无 | 复制（主） |
| 开了插入且 `check` 通过 | 无 | 复制、插入到「应用名」（主） |
| `changed` | 输入位置已改变，文字还在这里 | 复制（主） |
| `secure` | 密码框里不能插入 | 复制（主） |
| `terminal` | 终端里不能插入 | 复制（主） |
| `hasSelection` | 插入会盖掉选中的文字 | 复制（主） |
| `notFound` | 没找到输入位置 | 复制（主） |
| `needsPermission` | 插入需要「辅助功能」权限，条内「去允许」 | 复制（主） |
| 写入后核对不了 | 可能已插入，先看看「应用名」（认不出名字写「原来的位置」） | 复制（主） |
| 设备断开 | 麦克风断开，后面的没录上 | 复制（主） |
| 锁屏 | 锁屏后停止录音，后面的没录上 | 复制（主） |
| 休眠 | 电脑休眠后停止录音，后面的没录上 | 复制（主） |
| 权限被关 | 麦克风权限关了，后面的没录上 | 复制（主） |
| 复制失败 | 没有复制，剪贴板写不进去 | 再复制一次（主） |

- 中断的原因优先于插入的原因：中断后本来就不能插入（MIC-03）。中断过或已经写过一次之后，到面板关闭为止都只能复制，接着录的那段也一样。
- 「复制」只写文字框里现在的字，成功即关面板；失败留着。文字为空时主按钮不可用。
- 「翻译」在交接能力里找得到翻译动作时才出现（见第 12 节第 5 项），点了把现在的文字交过去，`version` 传 nil（理由：交出去的是一份独立的字，关掉听写面板不该让译文作废）。交接失败把对方的文案写在警告条里，认不出的写「现在翻译不了」※。
- 「重录」丢掉这段文字，从「准备」重来（见第 12 节第 4 项）；真的开始收音了才丢，没能开始时文字还在，没能发起时写「现在录不了」※。校对时再次触发听写是接着录：面板留着，浮条放在它上方，新的一段按 `SpokenText` 接在后面；没录成、取消或没听到声音，上一段不变。理由：再按一次快捷键多半是还有话要说，已经改过的字不能不声不响地丢。
- 旁白：收音圆点念「正在收音」，草稿用礼貌的实时播报，状态变化发一次通告。文案里不用界面规格换掉的旧词（`WordingTests` 会查）。

## 8. 设置页与菜单行

设置页（画板 MicSettings、MicSettingsEngine、MicSettingsPerm）由宿主的设置区画，听写只给出行（第 12 节第 1 项）。给行的代码不创建组件实例。

| 组 | 行 | 控件 | 出现条件 | 读写 |
|---|---|---|---|---|
| 一 | 快捷键 | 键帽 | 总在 | 宿主的绑定 |
| 一 | 按键方式 | 登记为快捷键那张卡里排在后面的一块（`.afterActions`）。两段：按住说话 / 点按开始和停止。控件是 `Look.TriggerPicker(action: "speech.dictation.start")`，与上一行的键帽同一个宿主提供者 | 总在；没绑键时不可点，停在「按住说话」 | 绑定的 `hold`（宿主的快捷键偏好，本组件不另存） |
| 二 | 识别 | `Look.ChoiceMenu`：系统（不联网）、各服务（右侧小字是主机；没测过或密钥无效的灰掉，小字换成原因）、分隔线、服务设置… | 领得到外接转写时 | `ClipTranscription.choice` |
| 二 | 语言 | 菜单：第一项「跟随系统」（没选过就是它），其余是此刻能本机识别的语言，用系统给的语言名；已选的即使不支持也列出。识别选了外接服务时全部列出，不查本机能力 | 总在 | `language` |
| 二 | 麦克风 | 菜单：跟随系统、各输入设备 | 总在 | `microphone` |
| 三 | 插入到其他应用 | 开关；开着而没有辅助功能权限时，开关左边写「缺「辅助功能」权限」加「去允许」 | 领得到插入时 | `insertsIntoOtherApps` |

- 语言菜单打开时才查一遍能力，不在打开设置页时查（理由：要给每个语言建一个识别器）。画板上的「中文（普通话）」是示意。
- 打开「插入到其他应用」的那一下，没有辅助功能权限就请求一次；之前不请求（T32 完成标准）。真正插入前仍要复核。
- 页顶的警告条与侧栏的提醒只算麦克风：语音识别与辅助功能写在清单的 `optionalPermissions` 里，宿主不算它们（第 12 节第 3 项）。缺语音识别在开始听写时提示，缺辅助功能写在自己那一行。
- 权限与数据页的麦克风、语音识别、辅助功能三行由清单的用途说明自动得出，不用另写。

**菜单行**不用写代码：`controls` 非空，`StatusMenu` 已经会列。对应关系如下。

| 阶段 | 菜单 |
|---|---|
| 准备（还没 report） | 听写 尚未开始；取消听写 |
| 收音 | 听写 00:08；停止听写 |
| 停止后等文字 | 听写 正在收尾；取消听写 |
| 校对 | 不列（已不是会话） |

「全部工具」里「听写」在语言一段，`ActionCategory` 已有 `speech` 的映射。菜单栏图标在收音时变红点加时长（F18），读的是会话状态里的 `clock`，自己按时钟算时长。

## 9. 性能与空闲时的零活动

| 状态 | 允许有什么 |
|---|---|
| 功能关着 | 没有实例、没有监听 |
| 开着、待命 | 只有宿主注册的快捷键。没有实例（首次触发才建）、不开麦克风、不建识别器、不查语言能力、不探测服务 |
| 收音 | 采集队列、每秒一跳的计时、约每秒 10 次的音量更新、`SystemEvents` 订阅 |
| 校对 | 一个面板。只在面板得失键盘、前台应用变化时复核目标 |
| 面板关掉后 | 回到待命。实例留着但不持有任何东西 |

- 识别器每次听写新建，用完即放，不预热（规格 9.3）。
- 片段上限：45 秒 × 16000 × 2 字节 = 1,440,000 字节。到上限即停止，不会再长。
- 目标延迟按专项 `docs/research/09-voice-input.md` 第 4 节，T31 真机测后记录：按键到可收音、停止到麦克风释放、停止到最终文字。

## 10. 隐私

- 系统识别：`requiresOnDeviceRecognition = true`，并且事先确认 `supportsOnDeviceRecognition`；不满足就停在提示，不建任务（理由：只设前一个标志不足以保证不联网）。
- 待命与关着时不碰麦克风。授权只在用户触发听写、或在设置里点「去允许」、或打开插入开关时请求。
- 仅用外接时不请求语音识别权限，不创建 `SFSpeechRecognizer`。
- 外接：确认之前零请求；请求里只有这段 WAV（文件名固定 `audio.wav`）、语言、模型等协议字段，不带窗口标题、目标应用、设备名。
- 插入只读目标的角色、选区范围与字符数，不读内容；这些值不进日志、不进偏好。
- 诊断只记阶段、时长、片段秒数、错误类别。文字、草稿、应用名都不记。
- 没有语音历史。面板一关，文字就没了。

## 11. 测试约定

全部包测试都不显示窗口、不碰麦克风、不建识别器、不读辅助功能、不联网。做法是把系统的东西都从 `DictationEnvironment` 传进来，并且让窗口只是状态的投影。

| 注入点（`DictationEnvironment`） | 正式实现 | 测试替身 |
|---|---|---|
| `capture: () -> any AudioCapture` | 每次听写新建一个 `SystemAudioCapture`（`AVCaptureSession`） | 由测试喂样本、报断开 |
| `engine: any SpeechEngine` | `AppleSpeechEngine` | 由测试给草稿、最终结果、错误，或卡住不回 |
| `ticks: () -> AsyncStream<Void>` | 每秒一跳 | 由测试一跳一跳给，不等真实时间 |
| `wait: (Duration) async -> Void` | `Task.sleep` | 由测试决定何时到时 |
| `preferredLanguages: () -> [String]` | `Locale.preferredLanguages` | 固定的列表 |
| `frontChanges` | 前台应用变化的通知 | 由测试触发 |
| `surface: () -> any PanelSurface` | `PanelWindows` | 只记下「显示了什么」，不建窗口 |

- 环境照 `PinComponent` 的做法：组件上的 `var environment = DictationEnvironment.system`，测试在 `activate` 之后换掉。
- 起点是 `Bench` 加麦克风替身（T11 交付）与本组 `Fakes.swift` 里的 `FakeCapture`、`FakeEngine`、`FakeSurface`、`FakeInsertion`、`FakeTranscription`、`FakeHandoff`。测试通过 `bench.run`、`router.control`、`router.cancel` 驱动，对 `PanelState` 断言文案与按钮。
- 等待一律用 `eventually` 或闸门，不写固定时长。
- 对方组件用测试动作扮演：翻译用一个 `accepts: [.text]` 的 `Receiver`，录屏用一个先占住麦克风替身的 `Peer`。
- T32：`InsertionRules` 是纯函数，直接测；`SystemTextInsertion` 对 `TextTargetProbe` 的替身测「只写一次」「写后核对不了不重试」。
- T33：适配器是纯函数，对请求草稿与响应字节测；`ExternalTranscription` 对 T13 的模拟出口测请求次数与内容。不用真实密钥，主机用 `asr.example.invalid`。
- 真机检查不进自动测试，列在第 14 节，由卡的负责人在用户同意的时间手动做，并记录系统版本与结果。

必须有的测试（故意改坏对应实现后应当失败）：

| 卡 | 测试 | 保证的事 |
|---|---|---|
| T31 | 停止后先放麦克风再等文字 | 识别器卡住时占用已经为零 |
| T31 | 取消后迟到的最终结果不显示 | 收场后仍处理信号即失败 |
| T31 | 授权期间松手不补录 | 授权通过后没有采集开始 |
| T31 | 录屏占着麦克风时听写提示占用，录屏不受影响；反过来也一样 | A22 |
| T31 | 第 45 跳自动停止，第 40 跳起倒计时 | MIC-03 |
| T31 | 复制只写改后的文字 | 剪贴板替身收到的是面板里的字 |
| T31 | 不支持本机识别时不建识别任务 | 引擎替身的 `begin` 调用数为零 |
| T31 | 关闭功能后账本为零、订阅为零 | 收音中、转写中、校对中各关一次 |
| T32 | 六种原因各只留复制 | 含 `changed` 不恢复 |
| T32 | 写入只发生一次 | 核对失败后 `insert` 不再调用探针的写方法 |
| T32 | 没开插入时不查也不请求辅助功能 | 探针与权限替身调用数为零 |
| T33 | 收音中、取消后请求数为零；确认后恰好一次 | A18、A39 |
| T33 | 换了识别方式后旧结果不显示 | XFR-05 |
| T33 | 失败后片段还在，成功、放弃、关闭后释放 | 账本上「听写录音」的有无 |

## 12. 要框架提供的

**框架裁决**（以[框架扩展设计](framework.md)为准；下表原文保留作需求记录，名字与本段不同的以本段为准）

| # | 定下来的做法 | 框架卡 |
|---|---|---|
| 1 | 设置区（E7）：`Registration.settings`，视图写在 `SpeechDictation/Settings/`，接收 `SettingsContext`；麦克风设备列表用 `context.service(.microphone).devices` | F06 |
| 2 | `Look.FloatingPanel`（不激活、不收键盘、不进录屏）与 `StatusStrip`；浮条、提示、结果面板都用它们搭 | F02 |
| 3 | 能力 `.permissions`（`PermissionGate`：`isGranted`、`wasAsked`、`request`、`changes`），只放行清单 `permissions` 里写了用途的。清单另写 `optionalPermissions: [.speechRecognition, .accessibility]`，宿主的「需要处理」不算它们；「现在的设置会用到哪些」不另做接口，由设置区自己按偏好显示。语音识别的系统分支与用途说明由框架卡做。`request` 返回假说明用户刚在说明窗或系统窗里答过：本组件在条内提示后抛 `.failed(.told, …)`，不抛 `.needsPermission`（否则宿主再弹一次）；等待授权时松手或被取消，`request` 立即抛 `.cancelled` | F01、F08、F03 |
| 4 | 入口 `EntryID.resultPanel`：结果面板用它取「翻译」、交接；也能用它重新发起自己的动作（「重录」） | F01、F04 |
| 5 | 不做「按用途找动作」。结果面板的「翻译」在 `handoff.actions(at: .resultPanel, for: .text)` 里按编号找 `translate.text`（框架裁决 26），找不到就没有这个按钮。不取「第一个」：「钉住」也接受文字 | — |
| 6 | `Invocation.trigger`（`.hold` 或 `.press`，快捷键中心按绑定填）；能力 `.shortcuts` 的 `combo(for:)` 读自己动作现在的键，文字用契约里的 `KeyCombo.displayText` | F01、F09 |
| 7 | 动作写 `prefersHold: true`；设置区的「按键方式」用 `Look.TriggerPicker(action:)`（框架裁决 27），改的就是绑定的 `hold` | F01、F02、F06、F09 |
| 8 | 失败且已经在条内交代过的，抛 `.failed(.told, 文案)`：宿主不弹窗，功能页照记。不是故障的仍抛 `.cancelled`、功能页不记：用户取消，以及麦克风被占且已提示「录屏正在用麦克风」（T11 已落地的约定） | F01、F10 |
| 9 | T11 已有：`acquire(as title: String, for session: InvocationID) throws(ActionError) -> Hold`（同步）；`MicrophoneService.reveal(_:)` 把占用者的界面带到前面，`user` 给出占用者 | T11 |
| 10 | 能力 `.reveal`：`.feature("speech", anchor:)`、`.services(purpose: "transcribe")` | F06 |

会话时长不每秒报告：开始时报一次带 `clock` 的 `SessionStatus`，菜单栏图标自己按时钟算（裁决 17）。`SpeechCommon` 与状态机在 F03 合入后即可开工。

退路写「无」的四项（1、3、4、7）是 T31 的前置，其余可以先按退路做。

| # | 能力 | 为什么 | 没有时的退路 |
|---|---|---|---|
| 1 | 设置区：组件给出设置行，宿主画，不为此创建实例 | 第 8 节的六行；识字、翻译、录制、窗口都要 | 无，T31 的设置只能用默认值，卡不算完成 |
| 2 | 浮动面板与状态浮条（Look） | 浮条、提示、结果面板；录制的控制条、长截图的提示条同类 | 在 `PanelWindow.swift` 里用现有的 `FloatingPlate`、`FloatingBarButton` 自己搭，交付后换掉 |
| 3 | 按需权限：组件在 `perform` 里查状态、请求、打开系统设置；并能报告「现在的设置会用到哪些权限」 | 规则 4；`SystemPermissions` 里麦克风与语音识别还是空壳，系统请求的接口是同步的 | 无 |
| 4 | 面板入口：组件自己的面板可以作为交接的入口，也能重新发起自己的动作 | 「翻译」「重录」。现在交接只认选区、编辑、贴图三个入口 | 无 |
| 5 | 按用途找动作 | 结果面板只要「翻译」一个按钮，不该写死别人的动作编号 | 取「接受文字、产出识别行」的第一个动作 |
| 6 | 调用带触发方式；组件能读自己动作当前的快捷键文字 | 「松开停止」还是「停止 ⌃⌘M」；「重新按住 ⌃⌘M 说话」 | 来源是快捷键时一律当按住，文案里不写键 |
| 7 | 两种触发都支持的动作可以声明「新绑定默认按住」 | 规格定默认按住说话，现在新绑定默认是按一下 | 无，默认会与规格相反 |
| 8 | 组件已经自己交代过的失败：不弹宿主提示窗，但功能页仍记一笔 | 规则 3 | 自己显示后抛 `.cancelled`，功能页不记 |
| 9 | 回到占用者的界面 | 「回到录屏」 | 按钮不显示，只写「录屏正在用麦克风」 |
| 10 | 打开设置的某一页并标出某一行 | 「更换…」「选麦克风…」「添加服务…」「服务设置…」 | 只打开设置窗 |

T11、T13、T14 的期望见第 3 节末尾的表。

## 13. 每张卡的改动文件与交接

| 卡 | 拿到 | 交出 | 新增或修改的文件 |
|---|---|---|---|
| T31 | T03、T04、T11，第 12 节第 1、3、4、7 项 | `SpeechCommon`、`DictationComponent`、两个替身协议的正式实现、设置行 | `Plugins/Speech/Common/*`、`Plugins/Speech/Dictation/*`、`Tests/SpeechDictationTests/*`、`App/Composition/Speech/Dictation+Registration.swift`；语音识别的用途说明已由框架卡 F03 加进 `Config/App.xcconfig`，`SystemPermissions.swift` 的语音识别分支由 F08 补，本卡不改这两个文件、`AppTests` 里一条「用途说明存在」 |
| T32 | T31 | `SystemTextInsertion` | `Plugins/Speech/Insert/*`、`Tests/SpeechInsertTests/*`、`App/Composition/Speech/Insert+Registration.swift` |
| T33 | T31、T13、T14 | `ExternalTranscription`、两个适配器 | `Plugins/Speech/External/*`、`Tests/SpeechExternalTests/*`、`App/Composition/Speech/SpeechExternal+Registration.swift` |

框架裁决后没有要串行集成的文件：`Package.swift`、`Plugins.swift`（插件头次序 60）与三个占位登记已由 F03 一次加好，`SystemPermissions.swift` 归 F08。以下原文留作记录——串行集成的仍只有 `Package.swift` 与 `App/Composition/Plugins.swift`：三张卡各报出要加的行，`Plugins.swift` 另加一次插件头 `PluginManifest(id: "speech", title: "语音输入", symbol: "mic", order: 60, components: [])`。`SystemPermissions.swift` 与 T11 改的是同一个文件的相邻分支，T11 先合。

**T31 要点**

- 状态机里外接与插入的分支在本卡就写好，对 `SpeechCommon` 的协议用替身测（理由：T32、T33 因此不碰听写的源码，可以并行，也可以各自删掉）。
- `AppleSpeechEngine`：`taskHint = .dictation`，`shouldReportPartialResults = true`，`addsPunctuation = true`，`requiresOnDeviceRecognition = true`。样本包成 16 kHz 单声道 16 位的 `AVAudioPCMBuffer` 追加。
- `SystemAudioCapture`：`AVCaptureSession` 加 `AVCaptureAudioDataOutput`，`audioSettings` 指定 16 kHz 单声道 16 位线性 PCM；设备按偏好里记的标识取，`nil` 用系统默认（理由：比 `AVAudioEngine` 换设备干净，断开有现成通知，一种格式两种识别方式都能用）。`stop()` 返回后不再有回调。
- `SystemPermissions`（由框架卡 F08 实现，这里是对它的要求）：语音识别的查询用 `authorizationStatus() == .authorized`，受限按没给处理；第一次请求走系统弹窗，问过之后才改为打开系统设置。
- 用途说明：「在这台电脑上把你说的话转成文字，不会上传。」
- 麦克风的用途说明与加固运行时的 `com.apple.security.device.audio-input` 归 T11，T31 真机检查前确认已经有。

**T32 要点**

- 只实现 `SpeechCommon.TextInsertion`，不改听写。按钮、警告条、设置行在 T31 里已经随能力有无显示。
- 事件投递权限用 `CGPreflightPostEventAccess()` 只查不请求；没有它就没有「发按键」这条路，结果是 `notFound`。
- 「去允许」走第 12 节第 3 项请求辅助功能。

**T33 要点**

- whisper.cpp：`POST <地址>/inference`，`multipart/form-data`，字段 `file`、`response_format=json`、`language`；无鉴权；取响应的 `text`，去掉每行首尾空白和表示没有人声的 `[BLANK_AUDIO]`，各行按 `SpokenText` 接起来。
- 云端转写：`POST <地址>/audio/transcriptions`（地址只到主机时补 `v1/`），字段 `file`、`model`、`language`、`response_format=json`；鉴权头由 T13 按凭据引用加，适配器拿不到密钥；取 `text`。
- `language` 取所选语言的两字母代码，如 zh-CN → `zh`；粤语、吴语归到 `zh`，挪威语写 `no`。
- 确认框里 whisper.cpp 的「模型」写「由服务决定」（理由：请求里不带模型，用哪个由对方启动时定）。
- 响应里文字为空 → `.text("")`，听写按「没听到声音」提示，按钮是「重录」。401、403、429、5xx 的文案用 T13 的公共分类。
- 适配器不建网络客户端、不重试、不改地址。

## 14. 风险与待实测

都要真机、授权，并且在用户同意的时间做。每项写了不成立时怎么办。

| # | 待实测 | 不成立时的退路 |
|---|---|---|
| 1 | 识别请求接受 16 kHz 单声道 16 位的缓冲，识别质量不降 | 在 `AppleSpeechEngine` 里用 `AVAudioConverter` 转成 `nativeAudioFormat`；采集格式不变 |
| 2 | 不激活的结果面板拿到键盘时，前台应用仍是原应用，它的焦点控件也没变 | 复核时不比前台应用，只比进程号仍在、焦点窗口与控件相同 |
| 3 | 结果面板收起后，向目标进程发的按键能进原来的输入框 | 发按键这条路关掉，只留直接改选中文字；设置行旁注明支持范围 |
| 4 | 常用应用里两条路各自的可用情况：文本编辑、备忘录、Safari 与 Chrome 的网页输入框、微信、飞书、VS Code | 结果记进卡的报告；不可用的应用落到「没找到输入位置」，不另做适配 |
| 5 | 有了辅助功能权限时 `CGPreflightPostEventAccess()` 是否为真 | 为假就单独请求一次事件投递权限，用途说明并进辅助功能那一句 |
| 6 | 按住组合键不放时，系统不会重复发「按下」 | 重复会被 `HotkeyCenter` 当成丢键而取消。要在 `CarbonHotkeys` 里滤掉重复，属 T04 |
| 7 | 收音中在系统设置里关掉麦克风权限的表现 | 以采集报错加权限状态判断；系统若直接结束进程，这一格无法呈现，记为限制 |
| 8 | `NSScreen.main` 在本应用不在前台时是不是有键盘焦点的那块屏 | 改用指针所在的屏 |
| 9 | 设备端识别停止后多久给最终结果，5 秒够不够 | 调整等待上限，仍不交付草稿 |
| 10 | 片段多静算「没听到声音」（暂定峰值低于 0.006，约 −45 dBFS） | 按实测调整，只影响外接 |
| 11 | ad hoc 签名重建后麦克风、语音识别、辅助功能授权是否要重给 | 真机检查前先建个人开发证书（总设计第 10 节同一建议） |

已知限制：

- 终端只认名单里的应用。编辑器内置的终端认不出，会当普通输入框；因为不发回车，后果是多出一行没执行的字。
- macOS 26 起有只在本机运行的新识别接口。本轮不用（理由：部署目标 15.0 用不了，用它要多一条路径并管理语言资源下载）。`SpeechEngine` 是协议，以后加一个实现即可。
- 这台机器上繁体中文、粤语、日语不支持本机识别。听写不引导下载语言资源，只提示更换。
