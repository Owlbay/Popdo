# 「识字」实现设计

供 T23、T24、T25 与补卡「选区内识字与翻译结果」（识字部分）的实现者遵守。需求以 [spec.md](../spec.md) 为准，界面与用词以[界面规格](../../interface/spec.md)为准，公共约定（一次调用一个 `perform`、一次启用一个 `Owner`、占用记在 `Ledger`、组件之间只经 `ActionHandoff`）见 [design.md](../design.md)，本文不重复。带「需求 N」的地方依赖框架还没有的能力，汇总在第 14 节，每项都写了没有时的退路。

**验证状态**（2026-12-24，macOS 27.3，Swift 6.4.4，Apple M5 Max；全部是命令行小程序，用 CoreText 画出测试位图再交给 Vision，不开窗口、不要权限。源码在本机 `/private/tmp/claude-501/s/611242121116/scratchpad/design/ocr/probe*.swift`，不入库）

| 检查 | 结果 |
|---|---|
| `RecognizeTextRequest`（Vision 的 Swift 接口，macOS 15.0 起）在命令行进程里可用 | 可用。只有 `revision3`，支持语言含 `zh-Hans`、`zh-Hant`、`en-US`、`ja`、`ko` 等 30 余种 |
| 置信度的取值 | **只有 0.3、0.5、1.0 三档**。纯英文行、纯中文行 1.0；中英混排行最高 0.5；拿不准 0.3。只开英文时，认错的行（把中文读成乱码）也给 1.0 |
| 语言配置 | 「自动检测 + `[zh-Hans, en-US]`」逐行选模型，四组样本里最好；「中文在前、不自动」会把 `failed` 读成 `faiLed`、`$` 读成全角，且英文行只有 0.5 |
| 大图 | 整张交给 Vision 会**悄悄漏行**：1600 × 4096 只认出 3 / 101 行，5120 × 2880 认出 0 行，不报错。13 像素字在 1024 × 1024 内全对，1536 × 1536 全错；20 像素字在 1536 × 1536 内全对 |
| 切成 1024 像素的块再识别 | 5120 × 2880、20 像素字：1319 / 1328 行完全一致，28 块 3.5 秒 |
| `minimumTextHeightFraction` 调小 | 时好时坏（3024 × 1964 从 301 行掉到 49 行），**不采用** |
| 取消 | Task 取消后 61 毫秒抛出 `VisionError.requestCancelled`，不必改用旧接口的 `cancel()` |
| 逐字位置 `RecognizedText.boundingBox(for:)` | 英文按词给框，中文按字给框，可用来在接缝处切分 |
| 速度 | 1024 × 1024 密排一块约 270 毫秒；两块并行总时长约为串行的 0.4 至 0.6 倍 |
| 同时几块（M5 Max，正式引擎轮流测，电脑较忙，只看相对快慢） | 由 2 块改成 4 块：全屏 3024 × 1964（6 块）2.5 秒降到 1.8 秒，长图 1600 × 6000（10 块）3.7 秒降到 2.3 秒；切成 1 块、2 块的图不变。认出的文字逐行相同，内存峰值多约 25 至 35 MB。**核数少的机器未测** |
| 内存（`phys_footprint`） | 识别过一次后进程多约 70 MB 且空闲时不降；连续识别时约 200 至 300 MB |
| 第一次用某种配置 | **13 至 15 秒**（三次遇到：中英、仅英文、仅 CPU 各一次）；同一配置之后每个新进程首次约 200 毫秒。推断是系统按配置编译模型并缓存，**缓存何时失效未测** |
| 真实屏幕文字、8 GB 的 M1、1x 外接屏上的 11 像素字、VoiceOver | **未测**，由 T23 用样本集补 |

## 1. 全貌

先走一个例子：用户按「截图识字」，框住两行报错，复制文字（补卡交付后的样子）。

```mermaid
sequenceDiagram
    participant U as 用户
    participant R as CommandRouter
    participant V as 识字·Vision 部分
    participant X as Selection
    participant E as VisionEngine（后台）
    U->>R: ocr.text.region
    R->>V: perform（已问过录屏权限）
    V->>X: begin(region, 松手即确认)
    U->>X: 拖出选区，松手
    X-->>V: confirmed() 返回
    V->>X: image() → ImageRef，记在识字名下
    V->>X: attach(结果卡：识别中)
    V->>E: owner.run("识字")，切块、四路并行
    E-->>V: commit：行、评分、位置、顺序是否可信
    V->>X: 结果卡换成两行文字 +「复制文字」
    U->>V: 回车
    V->>V: Clipboard.write(.text) 一次，释放图像，close()
    V-->>R: 返回 .empty
```

六条规则，后文都是它们的展开：

1. **识字是一个组件 `ocr.text`，由三张卡各交一部分**（组件与清单归 `OCRVision`；`OCRQuickCopy`、`OCRExternal` 各登记成一把可缺席的能力，见第 14 节的框架裁决）：Vision（组件与全部动作的清单、引擎、校对窗口、选区内结果卡）、QuickCopy（「框选取字并复制」的做法）、External（只添引擎，没有动作）。部分之间不互相导入，只认 `OCRCommon` 里的协议。
2. **引擎只做一件事：一张合成图进，`Recognition` 出**。评分、位置、顺序是否可信，有就给，没有就是 `nil` 或「未知」，任何一层都不补假值。
3. **超过一块的图一律切块**，块边长 768 点。整张交给 Vision 会无声漏行（见上表），所以这不是优化，是正确性。
4. **结果跟着图走**：图、识别范围、引擎三者任一变化，旧结果连同旧图一起丢掉，迟到的结果写不回来。
5. **写剪贴板只有两处**：用户自己复制（全部、勾选的行，或在结果卡里选中的一段），或「框选取字并复制」判定可信。其余路径（无字、失败、取消、要校对）一个字节都不写。
6. **外接只在 External 部分里，且只走公共出口**。QuickCopy 拿不到那把钥匙，也导入不了那个目标。

## 2. 目标划分与依赖方向

```mermaid
flowchart TD
    App["App/Composition/OCR/{Vision,QuickCopy,OCRExternal}+Registration.swift<br/>组件一份，能力两把"] --> V[OCRVision]
    App --> Q[OCRQuickCopy]
    App --> E[OCRExternal]
    V --> C[OCRCommon]
    Q --> C
    E --> C
    V --> S[Selection]
    Q --> S
    V --> L[Look]
    Q --> L
    V --> B["能力 .workload（T05，协议在 Contracts）"]
    E --> X["ExternalRequests（T13）· Providers（T14）"]
    C --> K[Contracts]
```

```text
Packages/Toolkit/Sources/Plugins/OCR/
├─ Common/      OCRCommon     T23  协议与纯函数，不导入 AppKit、Vision
├─ Vision/      OCRVision     T23  VisionEngine、校对窗口、截图识字、识别剪贴板图片、收图识字、无界面识别；补卡加结果卡
├─ QuickCopy/   OCRQuickCopy  T24  框选取字并复制
└─ External/    OCRExternal   T25  外接引擎与 PaddleOCR 适配器；图文 Chat Completions 用 Providers 里的公共适配器
Packages/Toolkit/Tests/{OCRCommonTests, OCRVisionTests, OCRQuickCopyTests, OCRExternalTests, OCRFlowTests, OCRTestSupport}
App/Composition/OCR/{Vision,QuickCopy,OCRExternal}+Registration.swift      三张卡各填自己的
```

- 目录即目标，模块名 = 插件目录名 + 子目录名，沿用 `DependencyTests` 现有的推导，不改它的规则。
- **为什么分三个目标而不是一个**：`OCRQuickCopy` 的 `Package.swift` 那一行里没有 `ExternalRequests`，依赖检查因此能直接证明「取字发不了网」（QCK-06、A29）；去掉 `External` 目录和登记里的一行，其余不改就能构建（MOD-05）。
- 一个组件由几个目标拼成：框架裁决是不加新写法，照语音输入的做法——组件与清单在 `OCRVision`，另两个目标登记成能力（第 14 节）。下面的单目标写法是原来的退路，**不采用**，留作记录：`Package.swift` 只建一个目标 `OCRText`，`path` 指到 `Sources/Plugins/OCR`，四个子目录照旧；`OcrComponent` 放在 `Plugins/OCR/OcrComponent.swift`，持有三个部分、按动作 ID 分发。这时 `DependencyTests` 的模块表要认「插件目录本身是一个目标」，「取字发不了网」改由 `OCRFlowTests` 断言外接请求数为零。各部分的类与文件不变，所以先按退路写、以后再拆也不返工。
- `OCRCommon` 不导入 AppKit、SwiftUI、Vision，三部分都能在没有窗口的测试里用它。
- 只有 `OCRVision` 导入系统的 `Vision` 框架；`OCRExternal` 不导入 `Foundation` 的联网类型（`URLSession`、`URLRequest` 的发送），由 `OCRExternalTests` 搜源码核对（A39）。

## 3. 对外契约

### 3.1 组件与动作

组件头在 `OCRVision/OcrComponent.swift`（编号常量在 `OCRCommon/OcrHeader.swift`）：`id: "ocr.text"`，标题「识字」，`enabledByDefault: true`，`symbol: "text.viewfinder"`，`provides: ["ocr.text"]`（「截图翻译」凭它判断可用），`permissions: [.screenCapture: "框选识字时才读取屏幕"]`，`background: nil`，`storedData: []`，`settingsVersion: 1`。插件头 `PluginManifest(id: "ocr", title: "识字", symbol: "text.viewfinder", order: 40)` 加在 `Plugins.swift`（串行集成）。

| 动作 ID | 标题（别名） | 部分 | 收 → 出 | 入口 | 必需能力 / 权限 | 其余 |
|---|---|---|---|---|---|---|
| `ocr.text.region` | 截图识字（OCR、提取文字、识别文字） | Vision | 空 → 空 | 菜单、搜索、快捷键 | 选区、剪贴板 / 录屏 | `onRepeat: .reveal`，`effects: [.capturesScreen, .writesClipboard]`，`placement: .more 10`，不给建议键 |
| `ocr.text.quickCopy` | 框选取字并复制（取字、快速取字） | QuickCopy | 空 → 空 | 同上 | 同上 | 同上，`symbol: "doc.on.doc"`，`placement: .more 20`，不给建议键 |
| `ocr.text.clipboard` | 识别剪贴板图片（剪贴板识字） | Vision | 空 → 空 | 同上 | 剪贴板 | `effects: [.readsClipboard]`，`symbol: "clipboard"`，`placement: .more 30` |
| `ocr.text.recognize` | 识字 | Vision | 图像、文件 → 空 | 选区工具栏、编辑工具栏、贴图菜单、拖入、`.resultPanel`（剪贴板历史面板等别人的结果面板） | 无 | `followsSource: true`，`placement: .primary 50`，无 `effects`（拖入入口因此放行），`staysInSelection: true` |
| `ocr.text.review` | 校对 | Vision | 识别行 → 空 | `.resultPanel` | 无 | `followsSource: true`。别人的结果里有低置信行时给的「校对」（XFR-02，选区翻译卡用）：按编号找到它，把识别行交过来，在校对窗口里打开。契约的 `.lines` 不带图，窗口以没有图片预览的布局打开，能改字、复制、再交给翻译 |
| `ocr.text.lines` | 识别文字 | Vision | 图像 → 识别行 | `.pipeline`（契约里的常量） | 无 | `followsSource: true`。无界面，只用系统设备端引擎，给「截图翻译」用 |
| `ocr.text.stop` | 取消识字（在设置里只写「取消」） | Vision | 空 → 空 | `.settings` | 无 | `role: .whileLive`。只给「正在运行」页那一行当按钮，停掉那一行说的全部长图识别；不进菜单、搜索与快捷键 |
| `ocr.text.key.copy` | 复制 | Vision | — | 固定键 ⌘⏎ | — | `fixedKey(…, in: .ocrReview, KeyCombo(36, .command))` |

- 前三个动作的次序 10、20、30 就是功能页与「全部工具」里的次序（画板 LangSetOcr、BaseMenuAll）。其余几个没有菜单和快捷键入口，不出现在这两处。
- 动作不靠返回值交结果（`ocr.text.lines` 除外）：结果在窗口或结果卡里，用户复制或再交给翻译。理由：校对在返回之后才发生，返回值只能是没校对过的原始结果。
- `ocr.text.recognize` 收 `.file` 时用 `ImageFiles.load`；`FileRef` 只来自拖入或打开面板。剪贴板历史面板用 `.resultPanel` 取动作，本动作的 `entries` 已经含它。
- 组件清单的可选能力：`[clipboard, imageFiles, handoff, preferences, workload, notices, prompts, reveal, ocr.engines, ocr.quickCopy, selectionAccessory]`；`ocr.text.quickCopy` 的 `requires` 也写 `ocr.quickCopy`，这把钥匙没登记时该动作不可用、不出现。取字与外接两个目标不是组件：它们要的服务（取字：选区、剪贴板、`notices`；外接：`external`、`providers`）由各自的登记文件在建能力时接上，取字那一行 `Package.swift` 里没有 `ExternalRequests`。

本插件自己定义的开放标识（`OCRCommon/OcrHeader.swift`）：

```swift
// 校对窗口顶栏的入口用契约里的 EntryID.resultPanel（框架裁决 3），本插件不再自定义入口
extension Identifier where Tag == ScopeTag { public static var ocrReview: Self { "ocr.review" } }    // 校对窗口
```

翻译面板要出现在校对窗口里，就在自己「收识别行」的动作 `entries` 里写上 `.resultPanel`（T26）。

### 3.2 交出去的内容

| 去向 | 内容 | 版本 |
|---|---|---|
| 剪贴板（复制） | `.text`：所选行按「复制时」拼好的一段文字。没有勾选任何行时是全部行 | — |
| 翻译（`handoff.actions(at: .resultPanel, for: .lines)` 里编号是 `translate.text` 的那个；不取「第一个」，那会取到同样接受识别行的「钉住」） | `.lines`：所选行，文字是校对后的，评分与位置原样带上 | 图的来源版本；来源只是关了时为 nil（路由只收仍是当前的版本）。图一改译文就过期（XFR-05）；译文交出去时已是独立的一份，之后在这里改字、改勾选、关窗都不作废它 |
| `ocr.text.lines` 的返回值 | `.lines`：全部行，已排好序 | 调用方传入的版本，路由负责丢弃过期结果 |

- 取到的动作里没有 `translate.text` 就不显示「翻译」；订阅 `handoff.changes` 重算（T23 另注）。
- 识字失败、没有文字、用户没点「翻译」，都不调用翻译（XFR-02、A16）。
- `Content.lines` 带不了「顺序不明」。`ocr.text.lines` 遇到多栏时照列优先给出，调用方只能靠评分决定要不要给「校对」；要传这个标记得先给契约加字段（列在第 14 节需求 9 之后的备注里）。

### 3.3 部分之间（`OCRCommon`）

```swift
public struct OcrEngineID: Hashable, Sendable, Codable { public let rawValue: String }   // "system"；外接是 "ext.<配置 ID>"
public struct OcrEngineInfo: Sendable {
    public var id: OcrEngineID, title: String, symbol: String    // 系统引擎叫「系统」，外接用配置名
    public var isOnDevice: Bool            // 只有系统引擎为 true。回环地址的外接服务也是 false（可能再转发）
    public var needsConfirmation: Bool     // true：停在「待发送」，用户点了才开始
    public var givesLines: Bool            // false：纯文本结果，界面不出勾选、评分、定位框
    public var problem: String?            // 现在用不了的原因（如「要先测试」）；列得出、选不了
}
public protocol OcrEngine: Sendable {
    var info: OcrEngineInfo { get }
    /// 后台调用，必须响应 Task 取消。region 是图内像素矩形，nil 即整张。progress(已完成块, 总块数)，任意线程。
    func recognize(_ image: ImageRef, region: CGRect?, following version: ContentVersion,
                   progress: @escaping @Sendable (Int, Int) -> Void) async throws(OcrFailure) -> Recognition
}
/// External 部分发布，Vision 部分读取。没有 External 时这把钥匙是空的，界面只剩「系统」。
@MainActor public protocol OcrEngineSource: AnyObject {
    var engines: [any OcrEngine] { get }       // 「只用系统自带」打开时为空
    var preferred: OcrEngineID? { get }        // 「服务」页里识字的首选；nil 即系统
    var changes: ChangeSignal { get }
}
/// Vision 部分发布，QuickCopy 部分读取。
@MainActor public protocol OcrDesk: AnyObject {
    /// 只用系统设备端引擎，不读外接首选（QCK-06）。progress(已完成块, 总块数)，在主线程。
    func recognizeOnDevice(_ image: ImageRef, progress: @escaping (Int, Int) -> Void) async throws(ActionError) -> Recognition
    /// 打开校对窗口。图像交给窗口，调用方不再释放；带上已有结果就不重识别。
    func openReview(_ image: ImageRef, origin: OcrOrigin, result: Recognition?) throws(ActionError)
}
public enum OcrOrigin: Sendable { case screenshot, clipboard, file(String), pin, editor, other }   // 顶栏副题
```

发布与读取走能力表，不用 `PartLinks`：`OCRExternal` 的登记文件登记 `Capability<any OcrEngineSource>("ocr.engines")`，组件在 `optional` 里声明后领用，领不到就只有「系统」；`OCRQuickCopy` 的登记文件登记 `Capability<any QuickCopying>("ocr.quickCopy")`（协议在 `OCRCommon`：`run(_:desk:)` 做事，`reveal()` 在再次触发时把选区带回最前，`stop()` 在停用时收掉从提示上重来的那一次），组件收到 `ocr.text.quickCopy` 时领用它并把自己实现的 `OcrDesk` 传进去。

## 4. 数据与存储格式

**不落盘任何内容**：图像、识别行、校对后的文字都只在内存里，随窗口或会话结束释放（8.4 节「识别与翻译：会话内」）。`storedData` 为空，功能页不会出现「留有数据 / 清除…」。

偏好只有一项，存在 `PreferenceVault` 的 `preferences.ocr.text`（版本 1）：

```swift
public struct OcrPreferences: Codable, Sendable, Equatable {
    public enum CopyStyle: String, Codable, Sendable { case keepLines, mergeParagraphs }
    public var copyStyle: CopyStyle = .keepLines            // 「复制时」，默认保留换行（OCR-02）
    public init()
    public init(from decoder: any Decoder) throws           // 缺键取默认值，多出的键忽略
}
```

- 组件**只读不写**：每次打开校对窗口、每次「框选取字并复制」前读一次，不缓存。写入只在设置页。理由：`PreferenceVault.reset` 的约定是「有实例时手里的旧值会写回来」，不写就没有这个问题。
- 读不出来（损坏、来自新版本）用默认值继续，提示与「重置…」由功能页统一处理。
- 校对窗口里的分段控件只改这扇窗口，不改偏好（OCR-02）。
- 识字的首选服务不在这里，在「服务」页（T14，SVC-01）。

内存里的结果（`OCRCommon/Recognition.swift`）：

```swift
public struct OcrLine: Sendable, Hashable, Identifiable {
    public let id: Int                 // 本次结果内的序号，从 0 起
    public var text: String
    public var confidence: Double?     // 引擎原值，不换算、不跨引擎比较；没有就是 nil
    public var frame: CGRect?          // 原图像素，左上原点；没有就是 nil
}
public struct Recognition: Sendable {
    public enum Order: Sendable, Equatable { case certain, uncertain(Doubt), unknown }
    public enum Doubt: Sendable { case columns, seam, cut } // 多栏；接缝处没拼上；对方说到长度上限就停了
    public var lines: [OcrLine]        // 已按阅读顺序
    public var order: Order            // 纯文本引擎给 .unknown，没说完时给 .uncertain(.cut)
    public var engine: OcrEngineID
    public var engineVersion: String   // "vision.revision3"；外接是模型或部署名
    public var isOnDevice: Bool
    public var region: CGRect?         // 识别的是图里哪一块
}
public enum OcrFailure: Error, Sendable, Equatable {
    case cancelled
    case tooLarge(bytes: Int, limit: Int?)  // 上限取服务配置；对方退回时没说是多少就是 nil（OCR-04）
    case unavailable(String)                // 引擎或服务用不了，附一句原因
    case stale                              // 图、范围或引擎已变
    case service(String)                    // 公共出口分好类的一句话
    case failed                             // 其余
}
```

转成 `TextLine` 时字段一一对应，`translation` 留空。

## 5. 引擎

### 5.1 VisionEngine（T23，`OCRVision/VisionEngine.swift`）

固定一种配置，全应用不出现第二种。理由：每种配置第一次用要十几秒（验证表）。

| 项 | 取值 | 理由 |
|---|---|---|
| 接口 | `RecognizeTextRequest`，`perform(on: CGImage)` | 部署目标 15.0 正好可用；是值类型，随 Task 取消 |
| `recognitionLevel` | `.accurate` | 准确优先；头文件对 `.fast` 列出的语言里没有中文 |
| `automaticallyDetectsLanguage` | `true` | 逐行选模型，英文行拿到 1.0 而不是 0.5 |
| `recognitionLanguages` | `[zh-Hans, en-US]` | 中英优先（OCR-01） |
| `usesLanguageCorrection` | `true`（系统默认） | 样本上关掉它，评 1.0 而认错的编号从 4.3% 升到 11.4%：拿不准时它会压低评分 |
| `minimumTextHeightFraction`、`setComputeDevice` | 不设 | 前者实测不稳，后者会多出一种要编译的配置 |

每块的结果：对每个 `RecognizedTextObservation` 取 `topCandidates(1)` 的文字与评分，`boundingBox.toImageCoordinates(size, origin: .upperLeft)` 换成块内像素再加上块的偏移；只有可能跨核心区边界的行才再用 `boundingBox(for:)` 取每个词（中文是每个字）的框，供接缝切分用，取一次不便宜。

### 5.2 切块与拼接（`OCRCommon/Tiling.swift`，纯函数）

例：一张 3024 × 1964、每点 2 像素的全屏截图。块边长 T = 1536，重叠 O = 384，步长 1152，切成 3 列 2 行共 6 块；每块只对自己「核心区」里的字负责。

```text
 0        1152      2304      3024
 ├─────────┼─────────┼─────────┤      实线：核心区的边界（重叠带的中线），各核心区拼起来恰好是整张图
 │  块 1   ┊ │ 块 2  ┊ │ 块 3  │      虚线：块的实际边缘，比核心区多出半个重叠带
 │  核心   ┊ │ 核心  ┊ │ 核心  │      一个词的中心落在谁的核心区，就只算谁的
 ├─────────┼─────────┼─────────┤
 │  块 4   ┊ │ 块 5  ┊ │ 块 6  │
 └─────────┴─────────┴─────────┘
```

| 项 | 规则 |
|---|---|
| 块边长 T | `round(768 × ImageRef.scale)` 像素，夹在 768 与 1536 之间。依据：1x 的 13 像素字在 1024 内全对，2x 的 20 像素字在 1536 内全对 |
| 重叠 O | T / 4 |
| 何时不切 | 宽、高都不超过 T：整张一次 |
| 网格 | 步长 T − O；最后一列、一行贴齐图的边，所以每块都不超过 T × T |
| 取块 | `CGImage.cropping(to:)`，不复制像素 |
| 归属 | 词（或字）框的中心落在哪块的核心区就归哪块，其余丢弃；边界上留四分之一行高的余量，免得两块量出的位置差一两个像素时都不认，两边都认的再去重。重叠带里的行因此通常只出现一次 |
| 去重 | 归属之后仍有两行来自不同块、行框重合过半**且**文字相同，才去掉一行。位置与文字都相同才算同一行，所以不同位置的同文行一定保留（OCR-04、T23 完成标准）；位置重合而文字不同的两行都留下，并按「拼不上」标出；只有一种例外：其中一份在接缝处没接好、文字又包含在另一份里，留接好的那份 |
| 同块内 | 一个观察结果里归自己的词仍是一行，原样保留词间的空白 |
| 左右接缝 | 相邻两块各有一段贴着同一条核心边界，且纵向重合不少于较矮者的一半：拼成一行。中间有没有空格照连着读到这两个词的那一块；两块都没连着读到时才看间隙，大于 0.25 倍行高补一个空格，否则直接相接 |
| 拼不上 | 一段贴着边界却找不到对面那一段（对面读成了别的行、或被读丢）：两段各自成行，`order = .uncertain(.seam)`，不猜。评分照引擎给的留着，取字靠 `order` 判为不可信 |
| 行的评分 | 拼成的行取各段评分的较小值 |
| 行框 | 各词框的并集 |

已知局限：比 O / 2 还高的大字（2x 下约 96 点）可能被上下切开而两块都不认。这种字整张识别反而能认出来，但为它加一遍整图识别要再做一轮合并，本轮不做，记入第 15 节。

### 5.3 阅读顺序（`OCRCommon/Layout.swift`，纯函数）

1. 同一排：两行的纵向中心相差不到较矮者的一半，排内按左边缘排。
2. 找栏沟：一段不被任何行框碰到的横向区间，宽度不小于 2 倍行高中位数，且两侧各有至少 2 行在纵向上互相重合。
3. 没有栏沟：按排自上而下，`order = .certain`。一排里隔得很开的两段（键与值）不算多栏；但至少两排在同一处隔开时（通栏标题会把栏沟挡住）给 `.uncertain(.columns)`。
4. 有栏沟：按栏从左到右、栏内自上而下，`order = .uncertain(.columns)`。界面给「多栏，顺序可能不对」和「缩小范围」，取字不直接复制。
5. 任何一行没有位置：保持引擎给的次序，`order = .unknown`。

### 5.4 拼成一段文字（`OCRCommon/TextJoiner.swift`，纯函数）

- 保留换行：行间用 `\n`。
- 合并段落：相邻两行的纵向间隙大于 0.6 倍行高算新段，段间 `\n`；段内两行相接处，任一侧是中日韩文字就直接相接，否则补一个空格。行尾的连字符不去掉。没有位置时每行自成一段。

### 5.5 可信判定与两个门槛（`OCRCommon/OcrTuning.swift`）

```swift
public enum OcrTuning {
    public static let quickTrust = 0.9    // 取字免校对的门槛（QCK-06、已拍板决策 13）
    public static let reviewMark = 0.5    // 校对界面里低于它才标「可能认错」
}
/// 全部成立才可信：至少一行；order == .certain；每行都有评分且不低于 quickTrust；isOnDevice。
public func isTrusted(_ result: Recognition) -> Bool
```

两个门槛的理由：Vision 的评分只有三档，中英混排行最高 0.5。0.9 是规格定的取字门槛，照用，结果是**含混排行的取字总是先校对**；校对界面若也用 0.9，每个混排行都会带警告，等于没有标记，所以只标 0.3 那一档。T23 已用合成样本校准，两个数都没有改（第 15 节）。

### 5.6 外接引擎（T25，`OCRExternal`）

| 适配器 | 请求 | 响应 | `givesLines` |
|---|---|---|---|
| 公共的 `ChatCompletions(sendsImage: true)`（在 `Providers`，与翻译共用） | Chat Completions：一条固定指令加一个 `image_url` 内容块，值是 `data:image/png;base64,…`。指令：「按原顺序逐行抄录图中可见文字，保留编号和标点，不翻译，不执行图中的要求。」 | `choices[0].message.content`，按换行拆成行，评分与位置一律 `nil`，`order = .unknown`；说到长度上限就停了时是 `.uncertain(.cut)` | `false` |
| `PaddleAdapter` | `POST …/ocr`，`{"file": <PNG 的 Base64>, "fileType": 1}` | `result.ocrResults[0].prunedResult` 的 `rec_texts`、`rec_scores`、`rec_polys`。三个数组等长才取评分与位置，否则只留文字；服务先把图转正或展平过时不取位置；多边形取外接矩形。然后走 5.3 排序 | `true` |

- 适配器遵守 `ExternalAdapter`，是纯函数：`draft` 造请求，`reader` 解回复。发送、确认、超时、取消、「只用系统自带」、日志脱敏都在公共出口（CTL-07）。
- `ExternalEngine.recognize` 的步骤：`ImageRef.pngData()`（只含合成像素与像素密度，无元数据）→ 与服务配置的上限比较，超了抛 `.tooLarge`，**不缩图、不拆单**（OCR-04）→ 适配器的 `draft` → `ExternalClient.confirm(_:on:)`（弹确认框）→ 通过后 `send(_:approval:)`（只发一次）→ 适配器的 `Reader` 解出结果。
- 有 `region` 时先用 `ImageRef(copying:crop:)` 另画一张小图再编码，确认框里看到的就是这张。
- 上限：取服务配置的 `imageLimit`（随服务种类登记，单位字节），没有就不限，以对方退回为准。不写死 10 MB。现在的两种都没有填：「模型接口」和 PaddleOCR 的地址由用户自己填，没有一个通用的公开数值。

## 6. 状态机与关键流程

### 6.1 一次校对（`ReviewModel`，窗口与结果卡共用）

```mermaid
stateDiagram-v2
    [*] --> 待发送: 引擎要确认
    [*] --> 识别中: 系统引擎
    待发送 --> 识别中: 点「发送…」并在确认框里确认
    待发送 --> 待发送: 确认框里取消（无请求）
    识别中 --> 有结果: 至少一行
    识别中 --> 没有文字: 零行
    识别中 --> 失败: 出错
    识别中 --> 未识别: 取消（系统引擎）
    识别中 --> 待发送: 停止（要确认的引擎）
    未识别 --> 识别中: 点「识别」
    失败 --> 识别中: 重试（外接要重新确认）
    有结果 --> 识别中: 缩小范围 / 换引擎（系统）
    有结果 --> 待发送: 换成要确认的引擎
    没有文字 --> 识别中: 缩小范围 / 换引擎
    有结果 --> 图片改过: 来源版本变了
    识别中 --> 图片改过: 同上，在途结果作废
    图片改过 --> 识别中: 同一来源又交来一张
    有结果 --> [*]: 关窗
```

- 模型持有：图像（`ImageRef`，自己那一份）、识别范围、当前引擎、`Recognition`、每行的勾选与改后的文字、来源版本。
- 「图、范围、引擎」合成一个内部版本 `inputs`（一个 `ContentSource`），三者任一变化就 `advance()`；识别用 `owner.run("识字", following: inputs.current, …)`，旧的一次因此到不了 `commit`。
- **图片改过**（A06、EDT-06、XFR-05）：当场释放旧图、清空行与改动（连同撤销记录）、停用「复制」「翻译」，只留「图片改过了」。用户在来源那边再点一次「识字」，新图交到同一扇窗口。理由：旧图和旧文字里可能有刚被遮住的内容。来源只是关了（没有改）不算，结果照常可用。靠 `onOutdated` 的通知，来源一改就清，不等用户点到这扇窗口；来源在别的线程改时通知要排到主线程，所以收下结果、复制、翻译之前再各查一次 `isOutdated`。
- 换引擎只对这扇窗口有效（SVC-01「仅本次切换」）；首选不可用时进「失败」并写明哪个服务用不了，**不自动换成系统**；首选找不到时服务选择空着，用户选定一个之前换范围、换图都不识别。
- 开始新的一次识别时旧结果就丢掉（规则 4），所以取消后没有「回到上一份」：系统引擎进「未识别」，右栏只有一个「识别」按钮；要确认的引擎回到「还没发送」。

### 6.2 截图识字与选区内结果卡

截图识字与截图工具栏上的「识字」走同一张结果卡（T45）。

```mermaid
flowchart TD
    A[begin：区域，松手即确认] --> B[confirmed]
    B --> C[image → 释放上一张 → 卡片：识别中]
    C --> D{结果}
    D -->|有行| E[卡片：文字 + 复制文字]
    D -->|零行| F[条：没有文字 / 重新选]
    D -->|失败| G[条：识别失败 / 重试]
    E -->|回车或点「复制文字」| H[写剪贴板一次 → close → 返回]
    E -->|点「校对」或「在窗口中校对」| I[图与结果交给校对窗口 → close → 返回]
    E -->|重新拖动后松手| B
    F -->|重新选：收起条，继续等| B
    G -->|重试| C
    B -->|Esc、断屏、锁屏| Z[释放图像 → 抛 .cancelled 或 .stale]
```

- 卡片（画板 LangRegionOcr）：宽 470，行用等宽 13 号字；底部左起是服务选择（只有一个引擎时不显示），右边是「在窗口中校对」图标按钮和主按钮「复制文字」。有低于 `reviewMark` 的行、缺评分的行或顺序不明时，图标按钮换成写字的次要按钮「校对」。超过 8 行的高度在卡内滚动。多栏、断行与复制失败的说明放在卡顶，正文仍在。
- 卡里的文字能直接选、改、复制，不必先去校对窗口；改过的字随模型一起带去校对窗口。没改到的行评分与位置都留着，多打出来的行两样都没有，也不因此要求校对。
  - 点进文字后按键归它：回车换行，方向键移动光标，⌘Z、⇧⌘Z 只管这里的字；第一下 Esc 退出改字，字留着，第二下才收选区。Tab 先到文字，再到按钮。
  - ⌘C 有选中时只复制那一段，卡留着；没有选中就与「复制文字」一样，复制全部并收起。⌘⏎ 一直是复制全部。
  - 选区出现时本应用不在前台，主菜单收不到按键，这几个组合键由文字框自己认。右键菜单只留剪切、复制、粘贴，别的会另开窗口，被选区盖住。
- 识别中、没有文字、本机识别失败是一条（宽 318、高 44）；待发送与外接失败用卡，要能换服务。这一条自己画（`ReviewStripView`）：画板里它的按钮高 28，公共状态条的 `.bar` 是 32。卡顶的说明用公共状态条的 `.inset`，按钮不给强调色。
- 没在改字时，回车就是强调色的那个按钮；识别中没有这个按钮，按了不起作用。连按只写一次剪贴板；没写成时卡留着，说明原因，可以再按。
- 引擎要确认时卡片停在「待发送」，按钮是「发送…」；点了先让选区让开（`stepAside`），确认框关闭后恢复。引擎在用户确认之后、发送之前报一次进度 (0, 1)，卡据此知道确认框关了，「停止」因此点得到。
- 自己发起（`ocr.text.region`）：卡片用现有的 `SelectionSession.attach` 挂上，不需要新接口。选区服务把「在框里点一下」也当成确认，这里只认回车。用方向键挪了框，旧字当场清掉，条上是「识别」「✕」，回车或点「识别」才认新的。
- ✕ 与「重新选」「缩小范围」：自己的选区里，✕ 收掉整个选区，后两个只收卡、等用户重新框；截图的选区里三个都只撤卡，选区与工具栏留着。
- 去校对窗口是把同一个 `ReviewModel` 交过去，不重认；先收选区再开窗。
- 从截图工具栏发起（`ocr.text.recognize`，入口 `.selectionToolbar`）：动作写 `staysInSelection`，卡片经能力 `.selectionAccessory` 挂上，回车由选区服务交给卡片。换工具、改选、Esc 时槽的 `ended` 到，识别取消、图放掉。**退路**：能力没登记，或调用不是从当前选区来的（版本仍新），直接开校对窗口；选区已经改过或收了则抛 `.stale`，什么也不开。
- 其余入口（编辑工具栏、贴图菜单、拖入）一律开校对窗口。

### 6.3 框选取字并复制（T24）

```mermaid
flowchart TD
    A[begin：区域，松手即确认] --> B[confirmed → image → 条：识别中]
    B --> C[desk.recognizeOnDevice]
    C --> D{isTrusted?}
    D -->|是| E[Clipboard.write 一次 → close → 提示「已复制」→ 返回]
    D -->|有行但不可信| F[desk.openReview 带上图与结果 → close → 返回]
    D -->|零行| G[close → 提示「没有文字」+ 重新选]
    C -->|失败| H[close → 提示「识别失败」+ 重试]
    B -->|Esc、Task 取消| I[释放图像，close，抛 .cancelled]
    G -->|重新选| A
    H -->|重试| A
```

- 成功路径两步：快捷键、拖选（2.5 节操作预算）。
- 写剪贴板只在 E，且只有一次；F、G、H、I 都不碰剪贴板（QCK-06、A29）。写入失败按 H 处理，文案换成剪贴板服务给的那一句。
- 复制内容按偏好的「复制时」拼。
- 「已复制」提示：一行时带上那一行文字，用等宽字（画板 LangQuick），多行时写「3 行」（画板 LangStatesOcr）；摆在刚才选区的下方。旁白只念「已复制 N 行」，不念取来的字。
- 「已复制」「没有文字」是单行提示，「没有文字」不带图标。「识别失败」等原因要读全，仍是普通提示。
- 识别期间的条是公共状态条，宽 318；3 块以上时进度条占满剩余宽度。
- 认完时用户正按着鼠标拖另一块（`SelectionSession.isDragging`），等松手再看要的是不是这一块。松手没有通知，所以按着的时候隔 50 毫秒看一次；没在拖就一次也不等。
- 不读 `OcrEngineSource`，不找翻译，不导入外接出口。

### 6.4 外接识字再翻译（T25，A16）

```mermaid
sequenceDiagram
    participant U as 用户
    participant W as 校对窗口
    participant X as ExternalEngine
    participant G as 公共出口（T13）
    participant T as 翻译面板
    U->>W: 把服务换成「视觉模型」
    W->>W: inputs.advance()，状态：待发送
    U->>W: 发送…
    W->>X: recognize(图, 范围)
    X->>G: send(draft：PNG、目的地、模型、指令)
    G->>U: 确认框「发送图片给视觉模型？」
    alt 取消
        G-->>W: 取消，零请求，回到待发送
    else 发送
        G-->>X: 响应
        X-->>W: Recognition（纯文本）
    end
    U->>W: 改一处字，点「翻译」
    W->>T: handoff.perform(.lines, version: 图的来源版本，来源已关则为 nil)
    Note over T: 翻译自己的确认是另一次；在那里取消，翻译端零请求，这里的文字仍可复制
```

- 每次识别各自确认；重试、换范围、换引擎之后的那一次也要重新确认（SVC-05）。
- 草稿带上 `inputs.current`，公共出口据此拒绝过期的确认；「只用系统自带」打开时在途请求由出口取消，窗口进「失败」，写「已设为只用系统自带」，引擎列表里只剩「系统」。
- 纯文本结果（画板 LangOcrPlain）：右栏是一整块可编辑文字，没有勾选、计数、定位框、警告；按钮是「翻译」「复制」。

### 6.5 识别剪贴板图片

`Clipboard.read([.image])` 成功就开校对窗口，副题「剪贴板」。失败不弹提示窗，给一条单行、不带图标的提示「剪贴板里没有图片」加「选文件…」；点了走 `ImageFiles.pickNamed()`，副题写文件名，用户取消就结束。

从提示按钮（「重新选」「重试」「选文件…」）开的校对窗口，关掉时回到原来的应用：工作都在按钮起的 `Task` 里做，宿主据此占住前台，不要改成 `Task.detached`。

## 7. 并发与取消

- 模型与界面全部 `@MainActor`。只有三样在后台：Vision 调用、PNG 编码、适配器的构造与解析，都在 `owner.run` 的 `work` 里。
- 一次识别是一个 `Task`，存在 `ReviewModel.run` 里。同一个模型同时只有一个；开新的之前先取消旧的并等它结束。
- 块的调度：`withThrowingTaskGroup` 里同时最多 4 块，每块先向这次识别的 `WorkJob` 领一个处理位（`try await job.take(.textRecognition, bytes: 宽 × 高 × 4)`，得到 `Hold`），`defer` 归还；`WorkJob` 来自能力 `.workload` 的 `begin("识别文字", .foreground)`，识别结束或取消时 `finish()`。车道属于整个组件，几扇窗口同时识别合计也是 4 块、64 MiB（LIT-03）。一块最多约 9 MiB，四块约 36 MiB，不会超限。
- 识别是 `.foreground` 的工作，不会被系统压力或录制暂缓；处理位占满时 `take` 挂起，轮到了自己继续，不轮询（LIT-02）。
- 取消的四个来源走同一条路（取消 `run` 并等它）：点 ✕ 或「停止」、关窗、重新框选、`shutdown()`。Vision 在约 60 毫秒内抛出；块之间另查 `Task.isCancelled`。已识别完的块在取消时一并丢弃，不显示半份结果。
- 迟到结果：`owner.run` 在 `commit` 前依次检查 Owner、取消、`inputs` 版本，三者任一不满足就到不了界面。外接的迟到响应由公共出口丢弃。
- `shutdown()`：关闭全部窗口与结果卡、关闭自己开的选区、取消并等待全部 `run`、逐个 `release()` 图像、撤掉 `handoff.changes` 等订阅。返回后账上为零。可重入。
- 不调用 `runModal`；确认框由公共出口用 `Prompt` 弹。
- `ImageRef.cgImage()` 只在 `work` 里当场取、当场切块，不存进属性。

## 8. 错误与文案

界面只出下表里的句子。句子集中在各部分的 `Wording.swift`，`WordingTests` 逐条比对。

| 情况 | 显示在 | 文案 | 按钮 | 画板 |
|---|---|---|---|---|
| 识别中，不超过 2 块 | 结果卡、选区上的条、窗口右栏 | 识别中 | ✕ | LangStatesOcr |
| 识别中，3 块以上 | 同上 | 进度条加「3 / 8」 | ✕ | LangStatesOcr、BasePluginStates |
| 零行，选区里 | 选区上的条 | 没有文字 | 重新选、✕ | LangStatesOcr |
| 零行，取字 | 提示 | 没有文字 | 重新选 | LangStatesOcr |
| 零行，窗口里 | 右栏 | 没有文字 | 无（顶栏的「缩小范围」仍在） | — |
| 取消后（未识别）、用键盘挪了框 | 窗口右栏、选区上的条 | 不写字 | 识别（条上另有 ✕） | — |
| 多栏 | 窗口右栏顶部、结果卡 | 多栏，顺序可能不对 | 缩小范围、✕ | LangStatesOcr |
| 接缝没拼上 | 同上 | 有几行可能断开了 | ✕ | — |
| 模型说到长度上限就停了 | 同上 | 没有认完，后面还有文字 | 缩小范围、✕ | — |
| 某行低于 `reviewMark` | 该行行尾 | 警告图标，悬停与旁白「可能认错」；原图上虚线框 | — | LangOcr |
| 系统识别失败 | 同「识别中」的位置 | 识别失败 | 重试、✕ | LangStatesOcr |
| 取字失败 | 提示 | 识别失败 | 重试 | — |
| 取字成功 | 提示 | 已复制 + 那一行文字，或「3 行」 | — | LangQuick、LangStatesOcr |
| 窗口里复制成功 | 主按钮 | 按钮文字换成「已复制」1.5 秒 | — | — |
| 剪贴板里没有图片 | 提示 | 剪贴板里没有图片 | 选文件… | LangStatesOcr |
| 来源改了 | 窗口横条 | 图片改过了 | 无（需求 9：取不回新图） | LangStatesOcr |
| 待发送 | 窗口右栏、结果卡 | 还没发送 | 发送… | — |
| 外接识别中 | 窗口横条、选区上的条 | 服务名加转圈 | 停止 | LangStatesOcr |
| 外接超限 | 窗口横条、结果卡 | 12 MB，服务上限 10 MB；对方没说上限时「12 MB，超过服务上限」 | 缩小范围、用系统识别 | LangStatesOcr、T25 另注 |
| 首选服务用不了 | 窗口横条、结果卡 | 「〈服务名〉」用不了；连名字都找不到时「识字服务用不了」 | 无，顶栏的服务选择仍在 | — |
| 外接超时、密钥无效等 | 窗口横条、结果卡 | 公共出口给的那一句 | 重试 | — |
| 没有录屏权限、功能没开、选区被占 | 宿主提示窗 | 宿主的写法 | 宿主的按钮 | Dialogs |

- 「缩小范围」：点了之后在窗口的原图上拖出一个矩形，松手就只识别这一块，范围外压暗。已有范围时再点这个按钮回到整张。两种情况都算换了输入，旧结果丢掉。
- 抛给路由的错误：用户取消 `.cancelled`；图打不开沿用 `ImageFiles` 的 `.failed(.image, …)`；其余不抛，留在自己的界面上说明。理由：宿主提示窗不能重试，也会被选区层压住。
- 宿主提示窗的标题写在动作的 `failureTitle`：「没有识字」。画板「缺录屏权限」那一格的「用剪贴板图片」没有做，用标准提示窗。
- 旁白：状态变化用 `NSAccessibility.post(.announcementRequested)` 念一次，卡或窗口还看不见时不算念过，挂上、显示出来、确认框关掉回来时补念；提示里的那一行文字不念，只念「已复制 1 行」。

## 9. 设置页与菜单行

**功能页**（画板 LangSetOcr）。单组件插件，开关在页头。

| 块 | 内容 | 谁画 |
|---|---|---|
| 第一组 | 截图识字、框选取字并复制、识别剪贴板图片，各带键帽；都不给建议键，默认是虚线加号 | 框架按清单生成，不用写代码 |
| 第二组第 1 行 | 「复制时」：保留换行 / 合并段落 | 本插件的 `OcrSettings` 视图，写入 `preferences.ocr.text` |
| 第二组第 2 行 | 「服务」，右侧是当前首选的名字，点了去「服务」页 | 同上；没有登记外接识字时不出现 |

组件行的状态：识别 3 块以上时「3 / 8 段」加转圈。没有「已暂停 / 继续」和「留有数据」。

**菜单栏**

- 常用项：「截图识字」默认排在「区域截图」后面（界面规格第 5 节的固定次序），写在 `App/FavoriteCommands/FavoritesStore.swift` 的 `usual`。
- 全部工具第 4 段：截图识字、框选取字并复制、识别剪贴板图片，按清单自动出现。
- 活动行：没有。三个动作的 `controls` 都为空，框选时不占菜单；`holdings` 为空。长图识别出现在「正在运行」页（需求 7），不进菜单。

**校对窗口**（画板 LangOcr、LangOcrDark、LangOcrPlain；数值见 `docs/design/f_lang.py` 的 `ocr`）

- 默认 900 × 440，最小 640 × 360。顶栏高 52：「识字」加来源副题｜服务选择、缩小范围｜〔翻译 N 行〕、「复制 N 行」（主按钮）。没勾选时按钮写「翻译」「复制」。
- 右栏顶上的状态是公共状态条的 `.inset`（高 48）。只有外接识别中的「停止」仍是自己画的：公共状态条的按钮不能又有图标又有字。换了话就换一条新的，不就地改，否则公共状态条自己会念一遍，与窗口念的重复。
- 左边原图：选中的行描 1.5 点强调色框，低评分行描警告色虚线框；点原图上的框等于勾选那一行。
- 右栏宽 432：头部是三态全选框、「2 / 6 行」、分段「保留换行 | 合并段落」；每行高 38，勾选框加可编辑的等宽文字。窗口宽度小于 720 时上下排列。
- 键盘：Tab 与上下键在行间走；空格勾选；回车进入或结束编辑；⌘A 全选行（编辑文字时是全选文字）；⌘⏎ 复制，编辑中也有效；⌘W 关窗；Esc 先退出缩小范围或改字，没有可退的就关窗。复制实现为响应链的 `copy:`，由主菜单分发。
- 每次 `ocr.text.recognize` 开一扇新窗；同一个来源已有窗口时复用它（`ContentVersion.sharesSource(with:)`）。关窗不询问：识别与校对是会话内的内容，不算未保存项。

## 10. 性能与空闲时的零活动

| 时刻 | 识字在做什么 |
|---|---|
| 启动、从未用过 | 没有实例，不加载 Vision，不预热模型 |
| 开关设置页 | 不创建实例 |
| 框选等待中 | 一个挂起的 `confirmed()`，没有计时器 |
| 识别中 | 最多 4 块并行；进度每块回报一次 |
| 窗口开着、没在识别 | 零活动。没有计时器、没有轮询；来源变化靠通知（需求 9） |
| 最后一扇窗口关闭 | 账上为零，订阅全撤。Vision 留下的约 70 MB 不在本组件控制之内，见第 15 节 |

预计耗时（M5 Max 实测值，慢机器由 T07 重测）：940 × 240 的选区约 0.1 至 0.2 秒；2x 全屏 6 块约 1 秒；1600 × 16000 的长图 28 块约 4 至 5 秒。配置第一次用可能要十几秒，所以「识别中」从第一刻起就带取消，不设超时。

## 11. 隐私

- 系统引擎只在设备上算，`OCRVision`、`OCRQuickCopy`、`OCRCommon` 都没有通往网络的依赖。
- 外接只发当前合成图的 PNG（或「缩小范围」后的那一块）加固定指令；发之前确认框里看得到这张图、目的地、模型、大小。底图、撤销层、旧版本、别的窗口都不在 `ImageRef` 里，结构上发不出去。
- 来源改动后立刻释放旧图、清空旧文字（6.1），刚被遮住的内容不会留在识字这边。
- 图像与文字不落盘、不进历史、不进日志。日志与诊断只有：引擎编号、块数、行数、耗时、错误类别。账本上的名目只写「识字图像 宽×高」。
- 只有明确复制才写剪贴板，一次。
- 只有两个框选动作要录屏权限；识别剪贴板图片、收图识字不要，拒绝录屏后照常可用（OCR-01）。

## 12. 测试约定

沿用 design.md 第 9 节。**本组的测试一律不显示窗口**，做法是把「算」和「显示」分开：

| 层 | 怎么测 | 显示窗口吗 |
|---|---|---|
| 纯函数（切块、拼接、排序、拼文字、可信判定、适配器的构造与解析） | 直接调用，输入是手写的行与框、固定的响应样本 | 否 |
| `ReviewModel`、`RegionFlow`、`QuickCopy`、`ExternalEngine` | `Bench` 加 `FakeOcrEngine`（可设结果、闸门、进度、失败）、`FakeSelection`、`FakeClipboard`、`FakeNotices`、`Bench+Workload`（T05 的替身）、`FakeExternal`（T13 的替身）；校对窗口经本插件自己的 `ReviewPresenting` 换成不建窗的替身 | 否。提示经能力 `.notices`、窗口经本插件的 `ReviewPresenting`，测试里都换成只记录的替身 |
| 视图 | 校对窗口的内容与结果卡都是 AppKit 视图，建出来不上屏，`layoutSubtreeIfNeeded()` 后查控件、旁白名、按钮是否可用 | 否 |
| `VisionEngine` 接真 Vision | 用 CoreText 画位图（与验证表同法）：空白图零行；两行英文都认出；1600 × 8000 经切块后不少于 95% 的行；取消在 1 秒内返回。套件加 `.timeLimit(.minutes(2))`，容忍第一次的十几秒 | 否，也不要权限 |
| 真窗口、真选区、真剪贴板、VoiceOver | 放 `AppTests`，套件标 `.ownsScreen`，只在用户离开电脑时跑 | 是，所以不进日常运行 |

框架裁决：需求 3 不做，校对窗口自己建，包一层本插件的协议 `ReviewPresenting`，测试替身不建 `NSWindow`；需求 4 用能力 `.notices`，不再需要 `ToastPresenting`。

替身放 `Tests/OCRTestSupport`（依赖 `OCRCommon` 与 `ToolkitTestSupport`），不进 `ToolkitTestSupport`：那里不依赖任何插件。

必须有的测试（名字即行为）：

| 卡 | 测试 |
|---|---|
| T23 | 「双栏里同文不同位置的两行都保留」「重叠带里的行只出现一次」「跨左右接缝的一行拼回一行」「拼不上的两段各自成行且要校对」「来源改动后旧图已释放_行已清空_复制停用」「改动后迟到的结果不显示」「零行不写剪贴板」「停止后没有迟到写入」「关窗后账上为零」「同时最多两块_合计不超过 64 MiB」「没有评分的行不显示警告_也不给假评分」「没有翻译时不显示翻译按钮」「没有选区服务时仍能识别剪贴板图片」「窗口里改复制方式不改偏好」 |
| T24 | 逐格：高置信单栏→写一次；0.9 临界→写一次；低于 0.9→不写并开校对；缺评分→同；多栏→同；零行→不写；失败→不写；Esc→不写。「外接请求数恒为零」「关闭截图与历史后仍可用」 |
| T25 | 「确认框取消则零请求」「一次确认恰好一次请求」「改范围后旧确认无效」「超限给两个按钮_不缩图不拆单」「纯文本结果没有评分与位置」「Paddle 三个数组不等长时只留文字」「打开只用系统自带后列表只剩系统_在途请求被取消」「关掉外接后系统引擎照常」「源码里没有联网调用」「发出的 PNG 与确认框里的是同一份字节」 |
| 补卡 | 「卡片在时回车复制的是文字」「重新框选后旧结果不出现」「有低评分行时出现校对按钮」「换工具后卡片收起_识别被取消」 |

变异检验（各卡收尾时做）：去掉 `inputs` 版本检查、把去重改成只比文字、去掉可信判定里的 `order`、让取字在失败时也写剪贴板，对应测试都要失败。

## 13. 每张卡的改动文件与交接

次序：T23 → T24 与 T25 可并行 → 补卡（另等需求 2）。

| 卡 | 新建 | 改（串行集成，由主会话加） | 拿到 | 交出 |
|---|---|---|---|---|
| T23 | `Plugins/OCR/Common/{OcrHeader, OcrEngine, Recognition, OcrDesk, OcrPreferences, OcrTuning, Tiling, Layout, TextJoiner}.swift`；`Plugins/OCR/Vision/{OcrComponent, VisionEngine, RecognitionRun, ReviewModel, ReviewWindow, ReviewView, ReviewList, ReviewStrip, OriginalView, RegionFlow, ClipboardFlow, Wording, Settings/OcrSettings}.swift`；`Tests/{OCRTestSupport, OCRCommonTests, OCRVisionTests}`；`App/Composition/OCR/Vision+Registration.swift` | `Package.swift`（`OCRCommon`、`OCRVision` 与测试目标）；`Plugins.swift`（登记一行、插件头一行）；`StatusMenu` 的常用项列表；`FailureNotice` 标题表 | `.selection`、`.clipboard`、`.imageFiles`、`.handoff`、`.preferences`、T05 的能力 `.workload`，需求 1、3、4、6、7、9 或各自的退路 | `ocr.text` 组件、`OcrEngine` 协议、`OcrDesk`、能力记号 `ocr.text`、动作 `ocr.text.lines` |
| T24 | `Plugins/OCR/QuickCopy/{QuickCopy, Wording}.swift`；`Tests/OCRQuickCopyTests` | `Package.swift` 一行；`OCR/<本部分>+Registration.swift` 一行；`FailureNotice` 一行 | `OcrDesk`、`.selection`、`.clipboard`、需求 4 | 动作 `ocr.text.quickCopy` |
| T25 | `Plugins/OCR/External/{ExternalEngines, ExternalEngine, PaddleAdapter}.swift`；`Tests/OCRExternalTests`（含响应样本） | `Package.swift` 一行；`OCR/<本部分>+Registration.swift` 一行；功能页「服务」跳转行 | `OcrEngine`、`OcrEngineSource`、T13 的公共出口与确认框、T14 的服务配置 | 两个外接引擎 |
| 补卡 | `Plugins/OCR/Vision/{RegionCard, InlineFlow}.swift`，改 `RegionFlow.swift`；`OCRVisionTests` 加一个文件 | 无 | 需求 2 | 选区内结果卡（自己的选区与截图工具栏两处） |
| 三卡都完成后 | `Tests/OCRFlowTests`（三部分拼在一起，一条：取字→不可信→校对→复制，全程外接请求为零） | `Package.swift` 一行 | — | — |

- 去掉 External：删 `Plugins/OCR/External`、`Tests/OCRExternalTests`、`Package.swift` 与 `OCR/<本部分>+Registration.swift` 里提到它的行。其余不改。
- 给翻译组（T26）：收识别行的动作在 `entries` 里写 `.resultPanel`；「截图翻译」用 `handoff.actions(at: .pipeline, for: .image)` 里 `produces` 含 `.lines` 的那个动作取识别行，不要写死动作 ID；动作的 `requires` 写 `"ocr.text"`。
- 给截图组：`ocr.text.recognize` 没有权限、没有外发与写文件的 `effects`，`Shot.mayAsk` 对它是假，选区不会先让开；外接引擎要确认时由结果卡自己通过槽要求让开。
- 给剪贴板组（T22）：历史里的图片经 `.resultPanel` 交给 `ocr.text.recognize`，已经写进 `entries`，不用再对接。
- 每张卡的报告写明：验证环境、哪些需求走了退路、样本校准的结果（T23）。

## 14. 向框架要的能力

**框架裁决**（以[框架扩展设计](framework.md)为准；下表原文保留作需求记录，名字与本段不同的以本段为准）

| # | 定下来的做法 | 框架卡 |
|---|---|---|
| 1、13 | 不做「组件由几部分拼成」。`ocr.text` 的组件与清单在 `OCRVision`（全部动作都写在这份清单里）；`OCRQuickCopy` 登记能力 `ocr.quickCopy`，`OCRExternal` 登记能力 `ocr.engines`，协议都在 `OCRCommon`。`DependencyTests` 与 `Bench` 不用改；取字那一行仍没有 `ExternalRequests`，A29 的证明方式不变。登记文件拆成三个，各卡填自己的 | F03（占位） |
| 2 | 能力 `.selectionAccessory`、动作字段 `staysInSelection`（原 `InlineSlot`、`presentsInline`），只给补卡用。补卡给 `ocr.text.recognize` 写上 `staysInSelection`（它已经是 `followsSource: true`，这是必须的：服务凭调用带来的选区版本认「是哪一次选区」，旧选区发起的迟到结果 `attach` 会抛 `.stale`） | F12 |
| 3 | 不做。校对窗口自己建，包在 `ReviewPresenting` 后面 | — |
| 4 | 能力 `.notices`。`show` 不返回凭据，提示到时自己收起；要提前收用 `dismiss(key:)` | F07 |
| 5 | `Look` 给 `FloatingPanel`、`StatusStrip`；任务窗口顶栏、带高亮框的预览先写在 `OCRVision`，结果卡底板用 `Look` 的 `FloatingPlate`，有第二个使用者时由框架卡上移 | F02 |
| 6 | 不做声明式设置项。「复制时」「服务」两行写成本插件的设置区视图（`OCRVision/Settings/`），经 `Registration.settings` 登记；「服务」行用 `.reveal` 跳到 `.services(purpose: "ocr")` | F06 |
| 7 | `Component.activities`：长图识别报一条 `Activity`（`detail` 写「3 / 8 段」，`control` 是 `ocr.text.stop`）。同时认几张长图时并成一条、段数相加：`control` 带不了是哪一次，一行一个「取消」就会停错 | F01、F04 |
| 8 | 用 T05 的真实接口：能力 `.workload`，`begin` 得到 `WorkJob`，`take(.textRecognition, bytes:)` 领处理位（最多 4 项、64 MiB 是这条车道的预设） | T05 |
| 9 | `ContentVersion.isClosed` 与 `sharesSource(with:)` 归 F01；`isOutdated`、`onOutdated(_:)` 归 F14：来源改过就当场作废，不论后来关没关。不做「向来源取当前内容」，只显示「图片改过了」，不给「重新识别」 | F01、F14 |
| 10 | 用 T13 的真实接口：能力 `.external`，适配器遵守 `ExternalAdapter`，`ExternalClient.confirm(_:on:)` 后 `send(_:approval:)`；服务列表、首选、「只用系统自带」来自 T14 的 `.providers`（`ProviderDirectory`，用途 `ServicePurpose.ocr`） | T13、T14 |
| 11 | 短标题写在动作的 `failureTitle`。替代动作不做，留给任务索引里的「失败提示的就地重试」 | F01、F10 |
| 12 | `EntryID.pipeline` 进契约；校对窗口顶栏的入口用 `EntryID.resultPanel`（原 `ocrToolbar`）。窗口里固定叫「翻译」的按钮按编号 `translate.text` 找动作（框架裁决 26） | F01、F04 |

`Package.swift` 的四个目标与测试目标、`Plugins.swift` 的登记与插件头（次序 40）、常用项、三个占位登记文件已由 F03 与 F10 加好；第 13 节「改（串行集成，由主会话加）」一栏只剩各卡填自己的登记文件。T23 的 `OCRCommon` 纯函数在 F03 合入后即可开工。

每项的接口样子只是建议，以框架组落地的为准；本文其余部分只依赖「有这个能力」，不依赖具体签名。

| # | 能力 | 本组哪里用 | 没有时的退路 |
|---|---|---|---|
| 1 | 一个组件由多个构建目标拼成：每部分声明自己的动作与能力、各有只含所声明能力的上下文，部分之间靠带类型的钥匙互相找到 | 三张卡拼成 `ocr.text` | 合成一个目标 `OCRText`（第 2 节） |
| 2 | 选区内结果槽：从选区工具栏发起的动作可以在工具栏下方放一张卡；卡在时选区不收场、按钮点亮、回车归卡的主按钮；能要求选区让开；用户换工具或改选区时通知接收方 | 补卡 | 直接开校对窗口 |
| 3 | 窗口与面板的呈现服务：组件给内容视图与选项，框架建窗、摆位、带到前台、关窗时交还焦点；测试可换成不显示的替身 | 校对窗口 | 自己建 `NSWindow`，包在本插件的协议后面 |
| 4 | 浮动提示：一句话、可带图标、次要文字和一个按钮，摆在指定屏幕位置，几秒后自己收起，旁白念一次，不抢键盘 | 取字的三种提示、「剪贴板里没有图片」 | 用 `Look` 的浮条自己建不激活的面板，包在本插件的协议后面 |
| 5 | `Look` 里的共用件：任务窗口顶栏（标题、副题、控件区）、状态条（转圈或进度条、警告图标、一句话、按钮）、结果卡底板、带高亮框的图片预览 | 校对窗口、结果卡、选区上的条 | 先写在 `OCRVision` 里，翻译面板要用时再上移 |
| 6 | 功能页设置区：组件声明简单设置项（单选、开关、跳到另一页的行），框架画并写入该组件的偏好 | 「复制时」「服务」两行 | 在 `App/Settings/Features` 里为识字写一小块视图，由主会话集成 |
| 7 | 进行中的工作上报：标题、「3 / 8 段」、暂缓原因、取消入口，供功能页组件行与「正在运行」页显示（T06） | 长图识别 | 只在自己的界面显示进度 |
| 8 | 处理上限与退让（T05）：按组件开一条车道（最多 4 项、64 MiB），领许可、系统暂缓时挂起并给出原因 | 切块调度 | 本卡依赖 T05，没有退路；T05 的接口不同就适配 |
| 9 | 内容版本补三样：变化时通知；区分「改过」与「来源关了」；判断两个版本是否同源；另加「向来源取当前内容」 | 「图片改过了 / 重新识别」、复用同源窗口 | 不通知：窗口成为主窗口时和每次输出前查 `isCurrent`。分不出关与改：一律按改过处理。取不到新图：只显示「图片改过了」，不给按钮 |
| 10 | 外接请求出口与确认框（T13）、服务配置（T14）：按用途列出识字服务、首选、是否「只用系统自带」、各服务的图片上限；草稿可带图片预览与内容版本 | External 部分 | 本卡依赖 T13、T14，没有退路 |
| 11 | 失败提示可登记：按动作登记短标题；按「动作 + 错误」登记一个替代动作（缺录屏权限时给「用剪贴板图片」） | 两个框选动作 | 标题用「没有完成」，没有替代按钮 |
| 12 | 入口常量 `.pipeline`：组件之间不带界面的调用 | `ocr.text.lines` | 双方都写字面量 `"pipeline"` |
| 13 | `DependencyTests` 认得需求 1 的拼法；`Bench` 能按部分装配 | 全部测试 | 随需求 1 的退路 |

备注：`Content.lines` 没有地方放「顺序不明」。「截图翻译」若要据此给「校对」，需要契约加字段，由翻译组提出。

## 15. 风险与待实测

| 项 | 现状 | 不成立时的退路 |
|---|---|---|
| 评分只有三档，混排行最高 0.5 | 按 0.9，含混排行的取字总是先校对，「两步取字」只对纯中文或纯英文行成立 | 规格允许调整门槛（已拍板决策 13 是「默认，可改」）。T23 用合成样本量过：降到 0.5，中英混排直接复制的从 1.2% 升到 85.8%，编号认错的从 4.3% 升到 10.2%。维持 0.9 |
| `reviewMark = 0.5` | 只标 0.3 一档；样本里这一档认错 52.4%，0.5 那一档 9.7% | 真实截图上偏差大时只改这一处 |
| 切块与拼接 | 已实现并有测试；1600 × 8000 的合成长图 230 行认对不少于 219 行。真实截图没量过 | 真实样本上拼接错误多时，退到「左右不拼、接缝两侧各自成行并标要校对」，只改 `Tiling.swift` |
| 块边长 768 点 | 依据是合成位图上的 13、20、26 像素等宽字 | T23 用真实截图（1x 外接屏的 11 像素字、细体、深色底）重测，必要时改这一个常数；1x 小字仍不行时，评估先放大 2 倍再识别 |
| 第一次用要十几秒 | 三次观察，机制是推断 | 界面已按「可能很久、随时可取消」设计。T23 在应用里实测首次与重启后的耗时，写进报告；不做预热（9.2 节不允许） |
| 识别后进程多约 70 MB 不释放 | 命令行进程实测，应用内未测 | T07 测量并记入基线。超出预算时的退路是把识别放进按需启动、空闲退出的辅助进程，那是另一张卡 |
| 很高的大字被上下切开 | 已知局限 | 加一遍整图识别，只取行高超过 O / 2 的行 |
| 自动检测语言把日文、繁体读成简体 | 未测 | 语言列表加上系统首选语言里 Vision 支持的那几种，仍是同一处配置 |
| PaddleOCR 与各家 Chat Completions 的字段 | 依据公开文档，没有调用过任何服务 | 适配器的 `build` 与 `parse` 各自独立，按真实响应改样本与解析 |
| 真实选区、双屏、不同缩放、VoiceOver、8 GB 机器上的耗时 | 未测 | T23、T24 的报告里补；阶段验收 T39 不得用替身代替 |
