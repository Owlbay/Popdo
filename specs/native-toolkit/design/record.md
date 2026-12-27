# 录制与长截图：实现设计

供 T12（实时采集服务）、T18（长截图）、T34（录屏）、T35（动图）与补卡「菜单栏活动状态」的实现者共同遵守。需求以 `specs/native-toolkit/spec.md`、`specs/interface/spec.md` 为准，框架规则以 `specs/native-toolkit/design.md` 为准，本文只规定这五张卡的代码怎么分、接口长什么样、数据怎么存。三者冲突时停下来问。

接口的完整声明以落地后的源码为准，本文只留结构、规则和取舍。要框架提供的东西汇总在第 14 节，契约里现在的形状以那里的「框架裁决」为准。

**验证状态**（2026-12-24，macOS 27.3，Apple M5 Max，部署目标 15.0）

设计阶段只读了 SDK 头文件、跑了三个没有界面的小程序（合成帧，不采屏、不要权限），源码在本机 `/private/tmp/claude-501/s/611242121116/scratchpad/design/record/`（`frag.swift`、`mix.swift`、`gif.swift`），不入库。

| 检查 | 结果 |
|---|---|
| `AVAssetWriter` 写 `.mp4` 并设 `movieFragmentInterval` = 2 秒，H.264 + AAC，写 7.33 秒后不收尾直接 `_exit` | 文件可读、可播放，读出 5.97 秒（到最近一个分片边界），`containsFragments` 为真。`.mov` 同样成立（读出 6.00 秒） |
| 同上，正常 `finishWriting` | `containsFragments` 为假：收尾后是普通 MP4，不必再转一遍 |
| 把上面崩溃留下的分片文件用 `AVAssetExportPresetPassthrough` 导出 MP4 | 成功，不重编码，6 秒素材用时 0.01 秒，导出结果不含分片 |
| 停止后混音：两条 AAC 轨经 `AVAssetReaderAudioMixOutput` 混成一条，视频直通 | 成功。1080p、10 分钟合成素材用时 4.1 秒。只作退路，见 6.3 |
| H.264 硬件编码的尺寸上限 | 3840×2160、5120×2880、6016×3384 都成功；HEVC 到 7680×4320 成功。**只在这一台机器上测过** |
| ImageIO 写动图（`CGImageDestination`，960×540） | 50 / 150 / 300 / 450 帧的内存峰值 278 / 823 / 1641 / 2458 MiB，约 5.5 MiB 一帧，全部发生在 `Finalize`。**不能用**，见 8.3 |
| ScreenCaptureKit 符号的最低系统 | 读头文件核对，见 4.4 |
| 真实采屏、系统声音、麦克风、窗口缩放、锁屏、撤权、断屏、双屏 | **未测**，需要授权和真机，列在第 13 节「待实测」，每条都有不成立时的退路 |

## 1. 全貌

先走一遍具体例子：用户按快捷键录屏，选了「终端」窗口，打开麦克风，录了一会儿暂停一次，再停止并保存。

```mermaid
sequenceDiagram
    participant R as CommandRouter
    participant V as RecordVideo (T34)
    participant L as LiveCapture (T12)
    participant M as MicrophoneAccess (T11)
    participant W as ClipWriter（后台）
    R->>V: perform(record.video.start)，录屏权限已由路由请求
    V->>L: prepare(plan) → 取得全应用唯一的实时席位
    Note over L: 取景层 + 准备条。用户点窗口、开麦克风、点「开始」
    L->>M: 请求麦克风权限并占用
    Note over L: 倒计时 3 秒，可「立即开始」或取消
    L-->>V: outcome() = .started(session)
    V->>W: 建暂存目录与写入器
    V->>L: session.start(delivering: writer) → 建流，首个完整帧送到才返回
    V->>R: call.report（带计时）＝「已经开始」，菜单栏变红点加时长
    L-)W: 帧与声音样本直接进后台队列，不过主线程
    Note over V,L: 用户点暂停
    V->>L: pause() → 停流，麦克风占用保留，计时冻结
    V->>L: resume() → 核对取景没变，新建流，时间轴扣掉暂停的这一段
    Note over V,L: 用户点「停止」
    V->>L: stop() → 先停流、放麦克风、放席位
    V->>W: finish() → 收尾成普通 MP4
    V->>V: 打开结果窗（持有未保存项），perform 返回 .empty
```

怎么看：`LiveCapture` 只管「看哪里、听什么、什么时候能看」，不认识文件；写文件、编码、拼接都在拿到会话的组件里。长截图和录动图走的是同一条线，只是 `plan` 不同、接帧的东西不同。

规则归纳：

1. **一个实时席位。** 准备、倒计时、录制、暂停都占着它，直到 `stop()` 或准备被取消。第二个想要的拿到 `.busy(占用组件, 会话编号)`，静态截图也一样（经 `SelectionCenter` 已留的 `liveSession` 接点）。
2. **帧不上主线程。** 采集队列直接调用组件给的 `LiveSink`；主线程只收状态变化。
3. **停止先放资源再收尾。** `stop()` 返回时流已停、麦克风已放、席位已放；之后才封装文件。
4. **暂存文件就是成品格式。** 录屏暂存即分片 MP4，停止时不需要额外的磁盘空间和转码时间，崩溃后也读得出来。
5. **被动结束不换目标、不续录。** 窗口关了、锁屏、撤权、断屏、麦克风没了，一律结束并保留已录的部分。

## 2. 目标划分与依赖方向

```mermaid
flowchart TD
    subgraph 组件
        Scroll[CaptureScroll<br/>T18]
        Video[RecordVideo<br/>T34]
        GIF[RecordGIF<br/>T35]
    end
    RC[RecordCommon<br/>T34 建，T35 共用]
    CC[CaptureCommon<br/>T18 建，编辑窗共用]
    Live[LiveCapture<br/>T12]
    Still[StillCapture]
    Mic[MicrophoneAccess<br/>T11]
    Look
    Contracts
    Scroll --> CC
    Scroll --> Live
    Video --> RC
    GIF --> RC
    RC --> Live
    Live --> Still
    Live --> Mic
    Live --> Look
    组件 --> Look
    组件 --> Contracts
    Live --> Contracts
```

```
Packages/Toolkit/Sources/
  Services/LiveCapture/                 T12  能力 .liveCapture
    LiveCapture.swift                     对外契约（协议与值类型）
    LiveCaptureCenter.swift               席位、记住的取景方式与倒计时、按使用者发门面
    LivePreparing.swift                   准备：倒计时、麦克风授权与占用、音源询问
    ActiveLive.swift                      一次会话的状态机、被动结束与唯一的收尾
    LivePipe.swift                        时间轴换算，扣住每段首帧，拦下取景变了的帧
    LiveSurface.swift、ScreenSurface.swift  屏幕上的东西：协议与正式实现，席位的放手次序
    Engine/LiveEngine.swift               采集引擎协议（测试替换点）
    Engine/SystemLiveEngine.swift         SCStream 实现，本目标里唯一导入 ScreenCaptureKit 的文件
    Framing/                              取景层、黄框、目标枚举与命中、贴边定位
    Bars/                                 准备条、倒计时
  Plugins/Capture/Common/               T18  CaptureCommon：长图概览栏（完成窗与编辑窗共用）
  Plugins/Capture/Scroll/               T18  CaptureScroll：拼接、分块、完成窗
  Plugins/Record/Common/                T34  RecordCommon：片段写入、混音、录制条、结果窗骨架、片段库
  Plugins/Record/Video/                 T34  RecordVideo
  Plugins/Record/GIF/                   T35  RecordGIF：动图编码、取段、动图窗
  TestSupport/FakeLiveCapture.swift     T12
  TestSupport/Bench+LiveCapture.swift   T12
App/
  Composition/LiveCapture+Registration.swift           T12
  Composition/Capture/Scroll+Registration.swift        T18
  Composition/Record/Common+Registration.swift         T34
  Composition/Record/Video+Registration.swift          T34
  Composition/Record/GIF+Registration.swift            T35
  Shell/StatusMenu.swift、Shell/StatusIcon.swift（新）   补卡
```

`Package.swift` 要加的行（串行集成文件，由主会话加入）：

```swift
service("LiveCapture", ["Look", "StillCapture", "MicrophoneAccess"]),
component("CaptureCommon", path: "Capture/Common", services: ["Look"]),
component("CaptureScroll", path: "Capture/Scroll", services: ["LiveCapture", "Look", "CaptureCommon"]),
component("RecordCommon", path: "Record/Common", services: ["LiveCapture", "Look"]),
component("RecordVideo", path: "Record/Video", services: ["LiveCapture", "Look", "RecordCommon"]),
component("RecordGIF", path: "Record/GIF", services: ["LiveCapture", "Look", "RecordCommon"]),
```

取舍：

- **编码不放进服务。** 服务只交帧。理由：三个使用者要的东西完全不同（H.264 文件、无声源片段、逐行拼接），放进服务就成了三份业务的合订本。
- **`RecordCommon` 用同插件公共目录。** `DependencyTests` 允许组件导入同插件的 `Common`。录屏关着时动图仍要用片段格式和结果窗骨架（XFR-04），所以这些不能放在 `RecordVideo` 里。
- **组件拿得到原始帧。** `DependencyTests` 不许组件导入 `StillCapture`，但 `LiveCapture` 的帧必须到组件手里才能编码。约束改由服务保证：帧只送给持有席位的那一个组件，会话结束即断。
- T11 没落地时 `MicrophoneAccess` 这一项依赖先不写，麦克风接点是注入的可选值（见 4.3），为空时准备条不显示麦克风按钮。T12 因此不被 T11 卡住。

## 3. 组件清单与动作

| 组件 | 插件 | 默认 | 说明 |
|---|---|---|---|
| `capture.scroll` 长截图 | `capture` | 关 | P2 |
| `record.video` 视频 | `record` | 关 | 简介「可录声音」 |
| `record.gif` 动图 | `record` | 关 | 简介「无声，最长 30 秒」，P2 |

`Plugins.swift` 加 `PluginManifest(id: "record", title: "录制", …)`。两个组件默认都关，`SwitchBook.selection(opening:)` 对这种情况已经返回空集，首次打开弹出勾选层、都不预勾，不用另写。

动作（标题就是菜单与活动行里的任务名，所以用「录屏」「录动图」「长截图」）：

| 动作 | 标题 | 角色与重复 | 控制 | 入口 | 副作用与权限 | 接受 / 产出 |
|---|---|---|---|---|---|---|
| `record.video.start` | 录屏 | `.start`，`.reveal` | reveal、pause、resume、finish | 菜单、搜索、快捷键、`.selectionToolbar`、`.livePrep` | `.capturesScreen`、`.recordsAudio`、`.startsLiveCapture`、`.writesFile`；`[.screenCapture]` | 带位置 / 无（成片留在结果窗） |
| `record.video.recover` | 恢复没录完的视频… | `.start` | 无 | 搜索、`.settings`、`.resume` | 无 | — |
| `record.gif.start` | 录动图 | `.start`，`.reveal` | reveal、pause、resume、finish | 同录屏 | `.capturesScreen`、`.startsLiveCapture`、`.writesFile`；`[.screenCapture]` | 带位置 / 无（留在动图窗） |
| `record.gif.convert` | 转成动图 | `.start`，`.startAnother` | 无 | `.resultPanel`、`.intake` | 无 | `.video`、`.file` |
| `record.gif.openFile` | 视频转成动图… | `.start`，`.startAnother` | 无 | 菜单、搜索、快捷键、`.livePrep` | `.writesFile` | — |
| `capture.scroll.start` | 长截图 | `.start`，`.reveal` | reveal、finish | 菜单、搜索、快捷键、`.selectionToolbar` | `.capturesScreen`、`.startsLiveCapture`；`[.screenCapture]` | 带位置 / 无（成图留在完成窗） |

- 「暂停或继续」「停止」两行可绑键的共用动作放在插件公共部分 `record.controls`（`RecordCommon` 里一个清单写 `isShared: true` 的组件）：`record.pause`（`.control(.pause)`，会话已暂停时路由改发 `.resume`）与 `record.stop`（`.control(.finish)`），见 14.1 的框架裁决。
- `.livePrep`、`.resultPanel` 是新的入口面（`.resultPanel` 是契约里的通用入口；`.livePrep` 只给本插件用，常量定义在 `LiveCapture`，两个录制组件在清单 `surfaces` 里声明它），见 14.6。准备条上的「视频｜动图」分段、「打开视频…」和结果窗的「转成动图」都是按入口面查出来的：对方组件关着就查不到，按钮自然不出现，符合「可见性是算出来的」。
- 麦克风是可选权限，不写进动作的 `permissions`，由 `LiveCapture` 在用户打开麦克风时请求。理由：写进动作就成了不开麦也要先授权。
- `record.gif.convert`、`record.gif.openFile` 不采屏、不占席位、不要录屏权限（GIF-02）。
- `record.gif.convert` 的 `effects` 为空，不写 `.writesFile`。理由：路由拒绝从外部入口进来的带副作用动作，写了它，拖入（`.intake`）一个视频就进不来。它只把片段转进自己的数据目录并打开结果窗；写到用户选的位置发生在结果窗的「保存…」，那一步经 `.files`。T35 有一条走真实路由的测试：从 `.intake` 带 `.file` 发起被接受。
- 录制条、取景层都不成为键盘窗口，所以没有固定键。结果窗的固定键登记在新范围 `ScopeID.recordResult`：⌘S 保存、空格 播放或暂停、⌘W 与 Esc 关闭。长截图完成窗用 `ScopeID.scrollResult`：⌘S 保存、⌘C 复制、⌘W 与 Esc 关闭。
- 快捷键页的类别：录屏、录动图归「录制」，长截图归「图片」。`ActionCategory.plugins` 已有 `"record": .record`，长截图随 `capture` 落在图片。
- 默认键照规格 2.2，本文不另定。

## 4. LiveCapture（T12）

### 4.1 对外契约

```swift
/// 能力 `.liveCapture`。登记时按 Owner 各发一份门面；全应用同时只有一个实时席位。不登记 `status`。
@MainActor public protocol LiveCaptureService: AnyObject {
    /// 取得席位并显示取景层与准备条。返回时取景层已在屏上。
    /// 席位被占抛 `.busy(占用组件, 会话编号)`；目标已不在抛 `.stale`；没有录屏权限抛 `.needsPermission`。抛错时屏幕上不留任何窗口。
    func prepare(_ plan: LivePlan, for call: Invocation) async throws(ActionError) -> any LivePreparation
    /// 用户上次选的倒计时，各使用者共用一份。设置页的「倒计时」一行读写它。
    var countdown: LiveCountdown { get set }
}

@MainActor public protocol LivePreparation: AnyObject {
    /// 等用户点「开始」并走完倒计时，或点了组件放在准备条上的项。Esc、× 或 Task 取消抛 `.cancelled`；锁屏、休眠、屏幕增减抛 `.stale`。
    /// 任何一种结束之后取景层与准备条都已收起；只有 `.started` 仍占着席位。
    func outcome() async throws(ActionError) -> LiveOutcome
    /// 取景层与准备条（或倒计时）正在屏上。已经结束、或让开给授权与询问的窗时为假。
    var canReveal: Bool { get }
    /// 把它们带回最前并拿回键盘，不激活本应用。`canReveal` 为假时什么也不做。
    func reveal()
}
public enum LiveOutcome {
    case started(any LiveSession)
    /// 用户点了 `LivePlan.items` 里的一项。席位已放。带上当时选定的位置，供交接。
    case left(item: String, target: ScreenTarget?)
}

@MainActor public protocol LiveSession: AnyObject {
    var target: ScreenTarget { get }
    var geometry: LiveGeometry { get }          // 输出像素宽高、缩放、帧率
    var audio: LiveAudio { get }                // 实际生效的音源：系统声音（范围名）、麦克风（设备名）
    var state: LiveState { get }                // .ready / .running / .paused(原因) / .ended(原因)
    var clock: SessionClock { get }             // 已录时长（扣掉暂停），可直接放进 `SessionStatus.clock`
    var changes: ChangeSignal { get }           // state 变化时发；不随帧发
    /// 建流并开始送帧。首个完整帧送到 sink 之后返回。只能调用一次。
    func start(delivering sink: any LiveSink) async throws(ActionError)
    /// 立即停采集与收音（停流）。席位与麦克风占用保留。
    func pause() async
    /// 核对取景没变后重新建流。变了抛 `.stale`，调用方走 `reconfirm()`。
    func resume() async throws(ActionError)
    /// 取景变化之后：把当前实际范围画出来让用户确认。同一目标且像素尺寸与原输出一致、用户点了「继续」
    /// 则恢复采集并返回 true；否则返回 false，调用方应 `stop()`。
    func reconfirm() async -> Bool
    /// 把控制条贴在目标外侧。面板归服务：不激活、不进成片、锁屏不可见。
    func attach(_ view: NSView, at anchor: LiveAnchor)   // .below（放不下就贴在目标内侧下缘）、.trailing（右侧放不下到左侧，再不行贴内侧右缘）
    func setFrame(_ style: LiveFrameStyle)               // .solid / .dashed / .corners（细框加四角，长截图用）/ .hidden
    /// 让控制条闪一下并回到最前（KEY-04）。
    func reveal()
    /// 停流、放麦克风、放席位、收起黄框与控制条。可重复调用，返回同一个结果。
    @discardableResult func stop() async -> LiveEnding
    /// 等到会话结束（主动或被动）。
    func ended() async -> LiveEnding
}

/// 依次调用，不会同时进来两次；每段的首帧在主线程上，其余在采集队列上。不得阻塞，也不得反过来等主线程。
public protocol LiveSink: Sendable {
    func video(_ frame: LiveFrame)
    func audio(_ samples: LiveSamples)
}
```

值类型：

| 类型 | 字段 | 说明 |
|---|---|---|
| `LivePlan` | `title`、`startTitle`、`modes`、`target`、`audio`、`countsDown`、`frame`、`items`、`note`、`refusal` | `title` 是任务名（「录屏」），麦克风被占时别处据此写「录屏正在用麦克风」；`modes` 是可选的取景方式，长截图只给 `[.region]`；`target` 是交接带来的位置；`audio` 是 `Set<LiveSource>`，空即不显示音源按钮（动图、长截图）；`countsDown` 为假即不倒计时也不显示下拉，秒数由服务记住；`note` 是一句固定说明（XFR-03「不含刚才的标注和遮挡」）；`refusal` 按选定范围的大小返回不能录的原因（「范围太大，缩小后再录」） |
| `LiveFrameSpec` | `fps`、`pixelFormat`（`.video420` / `.bgra`）、`showsCursor`、`maxLongEdge` | `maxLongEdge` 为 nil 即按原像素 |
| `LiveBarItem` | `.segment(label, options, selected)`、`.button(id, title, symbol)` | 组件放进准备条的项，由服务用 Look 画，点了即 `.left(item:)` |
| `LiveFrame` | `buffer: CVPixelBuffer?`（`.idle` 时为 nil）、`time: CMTime`、`status`（`.complete` / `.idle`）、`contentRect` | `time` 是会话时间轴，已扣掉暂停。`@unchecked Sendable` |
| `LiveSamples` | `buffer: CMSampleBuffer`、`time: CMTime`、`source`（`.system` / `.microphone`） | 同上 |
| `LiveEnding` | `reason`、`elapsed` | 见 5.2 |
| `SessionClock`（契约） | `elapsed: Duration`、`runningSince: ContinuousClock.Instant?` | 暂停时 `runningSince` 为 nil |

取舍：

- **准备条由服务画，组件只贡献项。** 目标方式、音源、倒计时、取消、开始对三个使用者是同一套，交给组件就要写三遍。组件要的只是「再放一个分段」「再放一个按钮」，所以用值类型而不是让组件塞视图。
- **`prepare` 与 `start` 分两步。** 倒计时走完到建流之间组件要建好写入器；`start` 返回即「采集已在进行」，组件此时才能首次 `call.report`（design.md 使用约定）。
- **不登记能力 `status`。** 和 `.selection` 同理：登记了占用状态，路由会在 `perform` 之前就拦住，再按一次同一个键就回不到已有的控制条。占用只由 `prepare` 抛 `.busy`。
- **取景层自己做，不借选区服务。** 选区会冻结画面，而录制要预览的是活的画面（VID-01「预览实际范围」）；而且从截图选区转来时原选区只是让开，没有关，再开一个选区会撞上「全应用一个选区」。取景层只画框、高亮窗口、接受拖动与点选，不采集。目标枚举用 `StillCapture.ScreenTargets`，窗口列表缺的方法由 T12 在同一个文件里补（`ScreenTargets.windows(on:)`，只读 `CGWindowListCopyWindowInfo` 的位置与所属应用，不读标题以外的内容）。

### 4.2 取景与准备条

- 方式：全屏（多屏时准备条上出现显示器选择，写名字与像素尺寸）、窗口（指针下的窗口高亮，点一下选定）、区域（拖动框选，可拖边微调）。尺寸徽章写像素（「1352 × 824」「终端 1240 × 760」）。
- 未选定时「开始」不可点；这是按钮自身的状态，不是菜单项。
- 区域与全屏显示徽章「通知和新窗口也会录进去」。
- 输出像素取目标的像素尺寸，宽高各向下取偶（H.264 4:2:0 需要），多出的一行一列从采集范围里去掉，不缩放。
- 记住上次的取景方式与倒计时（存在服务名下的宿主偏好 `service.liveCapture`）；**两路声音不记，每次都从关开始**。理由：VID-02 要求默认关，记住上次的选择会在用户不留意时开着麦。
- 停在准备条或倒计时上时，再按一次同一个键、菜单里的状态行、别处的「回到录屏」都发 `.reveal`：组件把它转给 `LivePreparation.reveal()`，取景层回到最前并拿回键盘，倒计时照走。
- 倒计时档位 关 / 3 / 5 / 10，默认 3。倒计时胶囊多一个「立即开始」，样式与截图倒计时相同（14.4）。倒计时期间黄框保留，准备条收起。

### 4.3 声音

| 情况 | 做法 |
|---|---|
| 系统声音的范围 | 全屏、区域：全部应用，本应用除外（`excludesCurrentProcessAudio`）。窗口：该窗口所属应用。按钮打开时旁边写范围名（「全部应用」「终端」） |
| 打开麦克风 | 此时才经 `PermissionAccess` 请求权限；通过后向 `MicrophoneAccess` 要占用。按钮旁写设备名 |
| 没有权限 | 「麦克风没有权限」[不录麦克风][打开系统设置]。选前者即关掉开关继续 |
| 听写占着 | 「听写正在用麦克风」[取消][不录麦克风] |
| 系统声音起不来（`SCStreamError` -3818） | 「系统声音无法录制」[不录系统声音][重试] |
| 麦克风起不来（-3820） | 同「麦克风没有权限」的式样，文案「麦克风用不了」[不录麦克风][重试] |
| 暂停 | 停流即停收音；麦克风占用保留（SES-02） |
| 录制中麦克风被拔 | 采集流报错或设备断开通知 → 放掉占用，会话结束，原因 `.microphoneLost`（T11 的占用没有「丢失」信号） |

音源不可用时一定是用户点了某个按钮才继续，不会悄悄少录一路（VID-02）。麦克风接点：

```swift
// T11 已落地（目标 MicrophoneAccess，能力 .microphone），直接用它的 MicrophoneService，不另造接点：
//   func acquire(as title: String, for session: InvocationID) throws(ActionError) -> Hold   同步；被占抛 .busy(占用组件, 会话)
//   var user: MicrophoneUser? { get }      func reveal(_ user: MicrophoneUser)      var devices: [MicrophoneDevice] { get }
// 装配处注入 (any MicrophoneService)?；为 nil 时准备条不显示麦克风按钮。
// 没有「丢失」信号：设备被拔由采集引擎从流的错误或设备断开通知得知，随即放掉 Hold 并以 .microphoneLost 结束。
```

### 4.4 采集选型与核实

| 符号 | 最低系统 | 用途 |
|---|---|---|
| `SCStream` + `SCStreamOutput`，类型 `.screen` / `.audio` / `.microphone` | 12.3 / 13.0 / 15.0 | 画面、系统声音、麦克风都从同一个流出，时间戳同源 |
| `SCContentFilter(display:excludingApplications:exceptingWindows:)` | 12.3 | 全屏与区域：把本应用整个排除，贴图、控制条、黄框、长截图预览都不进画面 |
| `SCContentFilter(desktopIndependentWindow:)` | 12.3 | 窗口目标，跟着窗口走 |
| `SCStreamConfiguration.sourceRect`（单位是点） | 12.3 | 区域 |
| `capturesAudio`、`excludesCurrentProcessAudio`、`sampleRate`、`channelCount` | 13.0 | 系统声音，48 kHz 双声道 |
| `captureMicrophone`、`microphoneCaptureDeviceID` | 15.0 | 麦克风，格式是设备原生格式 |
| `SCStreamFrameInfo.status`、`.contentRect`、`.contentScale` | 12.3 | 逐帧判断画面是否变化、取景是否变化 |
| `SCStreamDelegate.stream(_:didStopWithError:)` | 12.3 | 被动结束 |

不用的：

| 符号 | 原因 |
|---|---|
| `SCRecordingOutput` | 没有暂停；把系统声音与麦克风混成一路要 27.0（`mixesAudioWithMicrophone`）；拿不到帧，长截图和丢帧策略都做不了 |
| `SCStream.isCapturing`、`SCContentFilter.isMicrophoneEnabled`、`SCStreamError.insufficientStorage` | 27.0 才有 |
| `SCContentSharingPicker` | 系统选取窗，样式与画板不符，也不能预先带入交接来的位置 |

流的配置：

| 用途 | 帧率 | 像素格式 | 尺寸 | 指针 | 其他 |
|---|---|---|---|---|---|
| 录屏 | 30 | 420v | 原像素取偶 | 显示 | SDR，`queueDepth` 5 |
| 录动图 | 15 | 420v | 长边不超过 1920，等比 | 显示 | 成品上限 960，留 2 倍供缩小时取样 |
| 长截图 | 12 | BGRA | 原像素 | 不显示 | 流配置不写色彩空间，成图是不是广色域看首帧自带的 |

### 4.5 引擎接缝（测试替换点）

```swift
protocol LiveEngine: Sendable {
    /// 建流并开始。帧与样本在引擎自己的队列上送给 output；流被系统停掉时调用 stopped。
    /// `EngineFailure` 是内部类型，分得清是哪一路音源起不来。
    func start(_ target: ScreenTarget, _ config: EngineConfig, output: any EngineOutput) async throws(EngineFailure) -> any EngineStream
}
protocol EngineStream: Sendable { func stop() async }
```

`LiveCaptureCenter(engine:environment:surface:events:permissions:preferences:microphone:prompts:)` 全部可替换：`surface` 是屏幕上的东西（取景层、准备条、倒计时、贴边面板）的协议，测试给一个只记调用的替身并用它「点开始」；`environment` 是屏幕、窗口、指针与时钟的读取；`prompts` 是询问窗（14.5）。因此服务的全部状态机可以不开窗口测。

时间轴由服务统一换算（`LivePipe`），引擎只报宿主时钟：每段的首个完整帧接着上一段的已录时长走，`会话时间 = 之前各段的时长 + 样本时间 − 本段首帧时间`。继续后的首帧可能与暂停前最后一帧同一时刻，写入器要自己错开。暂停期间到达的帧与样本一律丢掉。组件拿到的时间是连续的，不知道暂停过。

## 5. 状态机

### 5.1 实时会话

```mermaid
stateDiagram-v2
    [*] --> 准备: prepare()，取得席位
    准备 --> 倒计时: 点「开始」
    准备 --> [*]: 取消 / 点了组件的项（放席位）
    倒计时 --> 就绪: 走完或「立即开始」
    倒计时 --> 准备: 窗口关了，或变得太大录不了
    倒计时 --> [*]: 取消（放麦克风、放席位）
    就绪 --> 录制: start(delivering:)，首帧送到
    录制 --> 暂停: pause()
    录制 --> 取景变了: 帧的范围或缩放与开始时不同
    暂停 --> 录制: resume()，取景没变
    暂停 --> 取景变了: resume() 时发现变了
    取景变了 --> 录制: reconfirm()，同一目标、尺寸一致、用户点「继续」
    取景变了 --> 结束: 不一致或用户点「停止」
    录制 --> 结束: stop() / 被动结束
    暂停 --> 结束: stop() / 被动结束
    结束 --> [*]: 流已停，麦克风与席位已放
```

- 「取景变了」是一种暂停：立刻停流（画面与收音都停），越界的那一帧不送给 sink（VID-01）。状态是 `.paused(.framingChanged)`，组件据此显示「窗口大小变了，已暂停」[停止][重新预览]。
- 判定「变了」：窗口目标比对每帧的 `contentRect` 尺寸与 `contentScale`；另外每 250 毫秒，以及收到 `.displaysChanged` 时，用 `ScreenTargets.isCurrent` 与此刻的大小、屏幕缩放核对一次目标。窗口只是挪了位置不算变。首帧之前就变了的没有可留的，会话直接结束。
- 「输出尺寸可保持」的含义：目标此刻的像素尺寸与会话的输出尺寸相等（窗口拖回了原大小、显示器缩放切回来了）。不相等就只能停止，不缩放凑数。理由：缩放或留黑边都等于悄悄改了成片的分辨率（LIT-03 禁止）。
- 暂停与恢复各新建一个流。理由：同一个 `SCStream` 停了再开是否可行头文件没写（待实测），新建一定成立；代价是恢复有一两百毫秒延迟，这段不计入时长。

### 5.2 被动结束

| 来源 | `LiveEnding.reason` | 之后 |
|---|---|---|
| 持有者调 `stop()`，或用户在系统的录屏指示里点停止 | `.stopped` | — |
| `SystemEvents.locked` | `.locked` | 解锁不续录（SES-03） |
| `SystemEvents.willSleep` | `.sleeping` | 同上 |
| `.displaysChanged` 且目标所在屏不在了 | `.displayRemoved` | 不换屏 |
| 窗口目标不在了（流停止，或每 250 毫秒一次的 `isCurrent` 核对） | `.targetClosed` | 不换窗口 |
| 流被停且再问一次权限为未授权；-3801 只在建流时直接采信 | `.permissionRevoked` | — |
| 所用的麦克风断开，或流报麦克风出错 | `.microphoneLost` | — |
| 流因其他错误停止 | `.failed(说明)` | — |
| 组件所在 Owner 停用 | `.ownerDeactivated` | — |

被动结束与 `stop()` 走同一段收尾代码，只执行一次；先到的原因生效。结束后 `ended()` 的全部等待者拿到同一个值。

### 5.3 录屏（组件一侧）

```mermaid
stateDiagram-v2
    [*] --> 准备中: perform
    准备中 --> [*]: 取消 → .cancelled / 切到动图 → 交接后返回
    准备中 --> 录制中: session.start 返回，首次 report
    录制中 --> 已暂停: 暂停
    已暂停 --> 录制中: 继续
    录制中 --> 收尾: 停止 / 被动结束 / 写入失败 / 磁盘不足 / 处理不过来
    已暂停 --> 收尾: 同上
    录制中 --> 丢弃: 点垃圾桶并确认
    已暂停 --> 丢弃: 同上
    丢弃 --> [*]: 删暂存目录 → .cancelled
    收尾 --> 结果窗: 有有效帧
    收尾 --> [*]: 零有效帧 → 删目录，「没有录到画面」[关闭][重新录]
    收尾 --> 准备中: 点「重新录」，仍是同一次调用
    结果窗 --> [*]: perform 已在打开结果窗时返回 .empty
```

`perform` 的骨架（录动图只换 `plan`、换结果窗，长截图把写入器换成拼接器）：

```swift
let prep = try await live.prepare(plan(for: call), for: call)
guard case .started(let session) = try await prep.outcome() else { return try await handOver(…) }   // 「视频｜动图」「打开视频…」
let id = try library.begin(session.geometry, session.target, hasAudio: …)                            // 建目录与清单
let writer = try await ClipWriter(url: library.movie(id), geometry: session.geometry, …)             // 这几步失败都先 stop、删目录再抛
try await session.start(delivering: writer)
call.report(.init(text: "", clock: session.clock))                                                   // 「已经开始」
let ending = await run(session, writer, call)      // 等 stop、被动结束或 writer 报失败；期间只在状态变化时 report
let summary = try await writer.finish(at: ending.elapsed)   // 此时 session 已 stop：资源先放，再封装
let clip = try await library.finish(id)                     // 改清单，时长与尺寸取文件里实际读出的
open(clip)                                                  // 被动结束的先问一句再开结果窗，见第 9 节
return .empty
```

- **重复停止只收尾一次。** 「停止」按钮、菜单、快捷键、被动结束可能同时到。`session.stop()` 可重入；`writer.finish()` 把第一次调用的 Task 存下来，后来的都等它。
- **旧的停止请求不结束新会话（CTL-05）。** `control(_:session:)` 先比对会话编号，不是当前这一个就忽略。
- **取消的含义分两段。** 首次 `report` 之前取消等于放弃（没有任何文件）。之后 Task 被取消（停用、退出时用户没选保存）：照常 `stop()` 与 `finish()`，片段留在片段库里当作「没录完的视频」，不开结果窗。理由：已经录下来的东西不因为一次取消丢掉。
- **控制面的顺序。** 停止与取消优先：`pause`、`resume` 正在等建流时来了 `stop`，直接结束，不等恢复完成。

## 6. 录屏（T34）

### 6.1 片段写入器 `ClipWriter`（RecordCommon）

`final class ClipWriter: LiveSink`，自己有一条串行队列。

| 项 | 取值 | 理由 |
|---|---|---|
| 容器 | `.mp4`，`movieFragmentInterval` 2 秒 | 实测 MP4 支持分片；崩溃最多丢 2 秒，对应文案「最后几秒可能缺失」。暂存盘是内置盘，不适用头文件里外置盘 10 秒的建议 |
| 视频 | H.264，码率 = 像素数 × 4 bit/s（1080p 约 8 Mbps），上限 40 Mbps；关键帧间隔 2 秒；不用 B 帧；标 709、SDR | 关键帧与分片对齐，每个分片能独立解码；屏幕内容以文字为主，码率宁高勿糊。数值待实测后微调 |
| 声音 | 有音源时一路 AAC，48 kHz 双声道 160 kbps；没有音源不建音轨 | VID-04「混合输出一路 AAC」 |
| 起点 | `startSession(atSourceTime: .zero)`，用会话时间轴 | 暂停已在服务里扣掉 |
| 静止画面 | 超过 1 秒没有新的完整帧时，把上一帧按当前时间再写一次 | 画面不动时系统不出新帧，不补就不会有新分片，崩溃恢复出来的时长会停在最后一次画面变化 |
| 终点 | `endSession(atSourceTime: 停止时刻)` | 让最后一帧延续到停止那一刻 |

积压与过载（LIT-03）：

- 等待编码的帧最多 3 张且不超过 96 MiB，经 T05 的 `WorkJob.offer(.videoFrames, bytes:)`（14.8）记账。帧到达时写入器没准备好或额度已满就**丢这一帧**；下一帧带着自己的时间戳照常写，时间轴不变。
- 声音样本不丢。音轨输入没准备好时排进自己的小队列（上限 2 秒）；超过上限判为无法继续，按「处理不过来」结束。理由：规格不许静默漏音。
- 「处理不过来」的判定：3 秒窗口里被丢的完整帧超过收到的一半，且这 3 秒至少收到帧率三分之一那么多帧（画面很少时一两帧说明不了什么）。此时结束并保留已录部分，文案「处理不过来，录制停了」。门槛待实测。
- 不降分辨率、不降帧率。

磁盘：

- 每 5 秒读一次暂存盘的可用空间（会话期间才读），按最近 30 秒的写入速度折算；不足 5 分钟时控制条显示「还能录约 N 分钟」。
- 可用空间低于 256 MiB，或写入器报错且原因是空间不足：结束并保留，「磁盘已满，录制停了」。留 256 MiB 是给收尾写索引用的。
- 写入器的其他错误：结束并保留，文案用通用的「录制出错，录制停了」。

`finish(at:)`：等编码器收下排着的，至多 5 秒 → 标记各输入结束 → `finishWriting`，至多等 10 秒。成功后文件是普通 MP4。失败（多半是盘满）或等过了头时，文件仍是可读的分片 MP4，照样交给结果窗，只是保存时走直通导出（6.4）；等过了头的先换成文件此刻的一份副本，迟到的封装改不到交出去的那份。零有效帧时 `cancelWriting` 并删目录，抛 `.failed(.capture, "没有录到画面")`，写入器说得出原因（盘满、处理不过来、录制出错）时抛那个原因。

结尾缺了东西要说（LIT-03、VID-07）：没封好的写「最后几秒可能缺失」；封好了、但结尾有 0.1 秒以上声音没写进去的写「结尾缺了一段声音」；同时成立只说前一句。由 `ClipWriter.Summary.gap(in:)` 判断，录屏与动图的结果窗都用。

### 6.2 片段库 `ClipLibrary`（RecordCommon）与存储格式

目录在组件的数据目录下（14.7）：

```
Data/record.video/recovery/<UUID>/
    clip.mp4            分片 MP4；正常收尾后是普通 MP4
    manifest.json
Data/record.gif/cache/<UUID>/clip.mp4        录动图的无声源片段，不恢复（`.dataFolder` 的 `.cache` 类）
Data/capture.scroll/cache/<UUID>/…           见 7.4，不恢复（同上）
```

`manifest.json`（版本 1）：

```json
{ "version": 1, "id": "UUID", "startedAt": "2026-12-24T09:41:00Z",
  "state": "recording", "width": 1240, "height": 760,
  "targetKind": "window", "hasAudio": true, "elapsed": 0 }
```

- `state`：`recording`（建目录时写）→ `finished`（封装完改写，同时写入 `elapsed`）→ `saved`（用户存走，不再当作没录完的）。存走的等结果窗关掉、用户放弃、结果窗不保存关闭：删整个目录；存走了却没来得及删的，下次扫描时删。
- 不存窗口标题、应用名、文件路径。理由：清单留在盘上，只放恢复弹窗要用的数。
- 清单用「写临时文件再改名」更新。读到不认识的版本或解析失败，按无法恢复处理。
- `record.gif` 与 `capture.scroll` 的暂存都放 `.cache` 类目录（`Data/<组件>/cache/`，不另起 `takes` 这一层：数据目录只有 `content`、`cache`、`recovery` 三类），在组件的实例建立时（开启后第一次用到，不论哪个动作）整个清空。理由：规格只要求恢复视频；动图最长 30 秒，长截图中断后没法接着拼。

### 6.3 两路声音混成一路

选实时混音：`AudioMixer` 在写入器的队列上工作，输出直接进 AAC 输入。

- 只有一路音源时也经混音器：样本值原样通过，只补齐缺口。理由：声音轨跟不上画面时，写入器的分片写不出去，成片也会短掉（已实测）。
- 两路都开：各自用 `AVAudioConverter` 转成 48 kHz 双声道 32 位浮点；按时间戳落到同一条时间轴上，缺的地方补静音；逐样本相加后限幅到 ±1；每 1024 帧出一块。
- 每一路都按自己的时间戳落位，平时首尾相接；与时间戳差过 10 毫秒时，在那一路补静音或丢掉重叠来对齐。某一路迟迟不来，等满 1 秒按静音算。

理由：停止即成片，不需要第二遍处理；磁盘满的时候不需要再占一份空间；崩溃留下的片段本身就是最终格式。

退路（实测音质不过关时，例如对齐处有可闻的杂音）：片段里存两条音轨，停止后用 `AVAssetReaderAudioMixOutput` 混成一路、视频直通。已验证可行，10 分钟素材 4 秒；代价是收尾时间随时长增长、临时多占一份空间、盘满时无法收尾，结果窗要多一个「正在生成视频」的阶段。换路线只动 `AudioMixer` 与 `finish()`，对外接口不变。

### 6.4 结果窗与保存

骨架 `ResultWindow` 在 RecordCommon：900×530，顶栏 52，画布、底部播放条、浮条提示。视频与动图各填自己的顶栏和侧栏。

- 视频窗：标题「视频」加「1240 × 760，18.4 MB」；[放弃][转成动图][保存…]。「转成动图」按入口面 `.resultPanel` 查到才显示，点了经 `handoff` 把 `.video(FileRef)` 交给 `record.gif.convert`。视频本身不剪（VID-06）。
- 预览用 `AVPlayerLayer` 加自绘播放条，不用 `AVPlayerView` 的自带控件。理由：播放条要与动图的取段条同一套样式。
- 保存：系统保存面板，默认名「录屏 12-24 09.41.mp4」。经 `.files`：先写到目标文件夹里的 `.partial`，成功后 `rename`，取消与失败都不留半成品。片段是普通 MP4 时用 `FileManager.copyItem`（同卷是克隆，不占空间）；是分片文件时用直通导出。
- 保存成功：浮条「已保存」[在访达中显示]，窗口留着，「放弃」与未保存项消失。失败：「没有保存：磁盘已满」[换个位置…]，主按钮变「重试」；片段仍在。
- 未保存项：窗口开着且没保存过时，组件的 `unsaved` 里有一项（标题「录屏」，说明「01:26，未保存」，`save` 即弹保存面板）。关窗口问「保存这段录制？」[不保存][取消][保存…]。
- 录制进行中也报一项未保存（说明「录制中，已录 02:14」，`save` 即停止并保存）。停用或退出时的询问因此由运行时统一出，对应画板「停止录屏？」。
- 自己停下的（被动结束、盘满、处理不过来），先用询问窗说明原因与保住了多少，点「查看」才打开结果窗，见第 9 节；窗口里不再重说。

### 6.5 录制条 `RecordBar`（RecordCommon）

一条浮条，经 `session.attach(_:at: .below)` 贴在目标下方；内容随状态换：

| 状态 | 内容 |
|---|---|
| 录制中 | 红点 + 时长；声音图标与麦克风电平；暂停、放弃、「停止」 |
| 已暂停 | 时长 +「已暂停」；放弃、「停止」、「继续」；黄框改虚线 |
| 录动图 | 圆环进度 +「12 / 30 秒」，其余同上，没有声音图标 |
| 空间告急 | 时长旁换成「还能录约 2 分钟」，不显示声音与「放弃」；暂停、「停止」 |
| 取景变了 | 「窗口大小变了，已暂停」[停止][重新预览]；录的是全屏或区域时写「分辨率变了，已暂停」 |
| 收尾中 | 控制条已随会话收起；0.3 秒还没做完，才在原处另显示「正在生成视频」，没有按钮 |

时长每秒刷一次，定时器只在录制中存在；暂停时停掉。电平取自混音前的麦克风样本峰值，每秒 10 次送到主线程，只在开了麦克风时有。

### 6.6 恢复没录完的视频

```mermaid
flowchart TD
    A[启动后，宿主问 wantsResume：<br/>Data/record.video/recovery 是否非空] -->|空| Z[什么都不做]
    A -->|非空且录屏组件开着| B[执行 record.video.recover]
    B --> C{逐个读清单与 clip.mp4}
    C -->|读得出时长| D[「恢复没录完的视频？」<br/>删除 / 以后 / 恢复]
    C -->|读不出| E[「没录完的视频无法恢复」<br/>以后 / 删除]
    D -->|恢复| F[打开结果窗，不自动保存、不续录]
    D -->|删除| G[删目录]
    D -->|以后| H[留着，设置页那一行还在]
```

- 只弹一个窗。有多个时正文写「有 3 个，共 14:20」，点「恢复」逐个打开结果窗。读不出的那些并进同一个窗的一句话里（「另有 1 个无法恢复，已可删除」），不另弹。
- 只列真的在盘上的片段（SES-05）；时长取文件里实际读出的，不取清单里的。
- 录屏组件关着时启动不弹窗；功能页「没录完的视频」一行仍在（组件自己的设置区按目录算出个数与大小），点「恢复…」先走开启。
- 正在录的，与开着结果窗的，不算。

## 7. 长截图（T18）

### 7.1 流程

```mermaid
flowchart TD
    S[perform：prepare，只许区域，按钮「开始长截图」] --> F[start：首个完整帧 = 固定首帧，整帧入图]
    F --> W{等下一个稳定帧}
    W -->|2 秒内一直有新帧、没有停下来| M[「画面一直在动」 缩小选区]
    W -->|稳定| C[与上一次接受的帧比对]
    C -->|没变| W
    C -->|向下滚了 d 行，重叠确认| A[追加新出现的 d 行，记一条接缝]
    C -->|向上滚了| U[「向下滚才会继续」 完成]
    C -->|找不到重叠| Q[「滚动过快，往回滚一点」，框变虚线]
    C -->|有多个同样好的位置| R[「内容重复」 完成 / 撤回末段]
    A --> L{到上限 / 盘满 / 两个分块都在处理？}
    L -->|否| W
    L -->|分块积压| P[「正在拼接，先别滚」，腾出后回到等待]
    L -->|上限| X[「到长度上限了」 完成]
    L -->|盘满| Y[「磁盘已满」 完成 / 重试]
    M --> W
    U --> W
    Q --> W
    R --> W
    P --> W
```

- 提示是一条单独的浮条，宽 318，贴在选区下方；只有「滚动过快，往回滚一点」画在选区里靠下，不接鼠标与滚轮。选区顶到屏幕底边时，浮条会压在选区里面，不进成图。还没接上第一段时写「向下滚动」，接上以后没有问题就不显示。
- 侧边预览面板经 `session.attach(_:at: .trailing)` 贴在选区右侧，宽 180：拼接缩略图底部对齐、接缝刻度、当前画面用黄框标出（有提示时虚线）、尺寸「1360 × 4300」、[撤回末段][×][完成]。
- 黄框、提示条与预览面板都是本应用的窗口，被采集过滤排除，不进成图；黄框不接收鼠标，提示条与面板平时在选区之外，所以都不拦滚轮。
- 面板不成为键盘窗口。理由：用户可能用空格或翻页键滚动，抢了键盘内容就不动了。完成靠面板按钮或菜单栏的「完成长截图」；再按一次长截图的键是回到面板（KEY-04），停在准备条上时是把准备条带回最前。

### 7.2 稳定帧

系统在画面没变时只报 `status = .idle`，不出新帧。「稳定」定义为：收到过完整帧之后，接着收到一次 `.idle`，或 170 毫秒（两个帧间隔）内没有新的完整帧。取最后那个完整帧去比对。理由：滚动过程中的帧带运动模糊和半截内容，比了也是错的；用系统自己的「没变」信号比自己逐帧算差异省电。

### 7.3 比对与追加（`Stitcher`，纯计算，不碰界面）

每个稳定帧先算**行签名**：每行像素取亮度、量化到 32 级，对中间一段（去掉左右各 5%，右边至少去掉 24 点以避开滚动条）求 64 位哈希。一帧只留一个签名数组，比对全程不再碰像素。

1. **固定栏。** 新帧与上一帧在相同行号上签名相等的顶部连续行数是顶栏高，底部同理。只有在中间确实滚动了（第 3 步成立）时才认。第一次成功追加时定下顶栏与底栏的高度，之后不再变。
2. **候选位移。** 在滚动带（去掉固定栏的中间部分）里，对新帧每个「有内容」的行（签名在本帧内出现不超过 3 次），到上一帧里找相同签名的行，给位移 `d = 上一帧行号 − 新帧行号` 投票。
3. **确认。** 票数最高的 `d` 要同时满足：重叠行数不少于 48 像素与滚动带高度的 15% 中较大者；重叠行里签名相等的不少于 98%；紧挨接缝的 8 行一行不差（底栏里有一行在变时，差错都在这里，占比却不到 2%）；有内容的行不少于 8 行。否则是「找不到重叠」。
4. **歧义。** 第二高的位移（与最高的相差超过 2 行）也对得上时判为「内容重复」，不追加；这里比第 3 步放得宽，重复的卡片里没有独特的行。每行都一样的列表也算「内容重复」，不算找不到重叠。
5. **追加。** `d > 0`：把新帧滚动带最下面的 `d` 行接到成图末尾，记一条接缝（成图里的行号）。`d < 0` 是向上滚，不追加。
6. **底栏。** 成图里不放底栏；每次接受新帧就把它的底栏行存成「待接底栏」，完成时接在最后（SCR：底栏取末帧）。顶栏只在首帧里出现一次。

撤回末段：每条接缝保存追加前的成图高度和那一帧的签名数组（一帧 2000 行约 16 KB）。撤回即把成图高度退回去、把比对基准换回上一帧的签名，不需要重新采集。

慢速重试：「滚动过快」时不做任何事，用户往回滚到与上一次接受的帧有重叠，下一次稳定帧自然接上。

阈值（48 像素、15%、98%、接缝 8 行、有内容的 8 行、3 次）集中在 `StitchTuning` 一个结构里，待实测后调。

### 7.4 分块暂存

- 成图按行追加到「当前分块」的内存缓冲（BGRA）。分块行数 = `min(2048, 24 MiB ÷ (宽 × 4))`，这样两个分块合计不超过 48 MiB，在 LIT-03 的 64 MiB 之内。
- 分块写满后在后台编码成 PNG 存盘（`chunk-0001.png` …），同时开下一个。处理中的分块（一个在写、一个在编码）最多两个；第三个要开时进入「正在拼接，先别滚」，新到的稳定帧不比对，等编码完再继续。已确认的行不丢。
- 用 PNG 而不是原始字节：完成窗的缩略图、分段绘制、保存都能直接用系统解码器；编码慢的部分由「正在拼接，先别滚」兜住。
- 不写清单：分块不恢复，宽、缩放、分块与有效行数、接缝行号、顶栏与底栏都只在内存里。撤回跨进已存盘的分块时只改那个分块的「有效行数」，文件不动；之后的追加另开新分块。
- 完成后是一个 `LongPicture`：画哪几行只解码相交的分块，`release()` 删目录。显示、概览与保存（`LongPNG` 分条编码）都不把整张放进内存；复制、编辑、钉住、识字要的是 `ImageRef`，用到时才把单张合成进内存，用完就放（单张 5120 × 16384 约 320 MiB）。
- 总长上限 `ScrollLimits.maxHeight` = 65536 像素（4 张 16384）；会超过上限的那一帧整帧不接。规格说按内存实测再定；分块之后内存与长度无关，这个数只受磁盘和保存耗时约束，待实测后改。

### 7.5 完成窗与保存

- 顶栏：尺寸、[编辑][钉住][识字][保存…][复制]。前三个按入口面查出来（14.6），对方组件关着就不出现。左侧 150 宽是整张概览（`LongOverview`：缩略图、黄框标当前可见位置、接缝刻度，点或拖即跳转），右侧是正文。
- `LongOverview` 放在 `CaptureCommon`。编辑窗口打开高度超过可视高度 3 倍的图时也显示它（不带接缝刻度），并按宽度放下、从顶上看起；这一处在 `EditorOverview.swift`，属于 T18 的改动文件。
- 保存：`.files` 的系统面板，默认名「长截图 12-24 09.41.png」。
- 高度超过 16384：保存前问「分成 3 张保存？」[取消][分段保存…]，按张数等分，文件名加「 (1)」「 (2)」。选一次文件夹，几张一起存；从不覆盖，有一张重名就整批换名，中途失败或取消时这一次写的都不留。
- 高度超过 16384 时**不显示**编辑、钉住、识字、复制，标题旁写「超过单张上限，只能分段保存」。理由：这些接收方都按单张图处理，单张上限是规格定的；不放点不了的按钮。
- 失败：写不进所选位置时「没有保存」加原因与「长图还在」[取消][换个位置…]；不是位置的缘故（读不出分块、内存不足）时只在完成窗上说「没有保存：原因」，不叫人换位置。
- 关窗口时没保存也没复制过：「放弃这张长截图？」[放弃][继续截] 用于拼接过程中点 × 或「缩小选区」，只有首帧时不问；完成窗关闭走未保存项，与录屏相同。

## 8. 动图（T35）

### 8.1 三个入口，一个窗口

```mermaid
flowchart LR
    A[录动图：实时录一段无声片段<br/>到 30 秒自动停] --> W[动图窗]
    B[视频结果窗点「转成动图」<br/>交接 .video] --> W
    C[打开本地视频…] --> W
    W --> E[取段、选参数、看预估大小] --> X[导出，可取消]
```

- 录动图就是录一段无声视频（`ClipWriter`，不建音轨），停止后进动图窗。理由：帧率、尺寸、取哪一段都是录完之后在窗口里选的（GIF-03），必须留着能重新取样的源。
- 录动图的 `plan`：`audio` 为空（不显示音源、不碰麦克风）；到 30 秒时组件自己调 `stop()`，进窗口后浮条「到 30 秒，自动停止」。可暂停，暂停不计入 30 秒。取景变化的处理与录屏相同。
- 后两个入口不采屏、不占席位，录屏进行中也能用。来源是文件时先核对有可解码的视频轨，否则「打不开「演示.mov」」[取消][换一个视频…]。忽略声音。源文件只读，任何情况都不删（GIF-04）。

### 8.2 动图窗

- 标题：录来的写「动图」，文件来的写文件名加总时长。右侧面板 216 宽：尺寸（长边 480 / 640 / 960，源比它小的档不列，不放大）、每秒 5 / 10 / 15 帧（默认 10）、播放「循环｜一次」、大小「约 3.2 MB」。
- 底部取段条：品牌黄把手与播放头，时长「5.0 秒」，旁注「最长 30 秒」。默认取开头，源不足 30 秒取全部；最短 0.5 秒；把手拖到超过 30 秒时另一端跟着走。
- 预估大小：参数或取段变化后等 300 毫秒，在后台用真实编码器编 8 对均匀抽取的相邻帧，按帧数外推。导出完成后改写成实际大小。
- 参数存进组件偏好（`.preferences`），下次沿用。
- 导出：保存面板（默认名「动图 12-24 09.41.gif」）→ 进度条、百分比、[取消]。同一时间只导一个（LIT-03），经 T05 的 `WorkJob.take(.gifExport, bytes:)` 的一项额度；第二个窗口点导出时排队并写「另一个动图正在导出」，等的时候可取消。

### 8.3 编码器 `GIFWriter`（自己写，不用 ImageIO）

ImageIO 实测每帧约占 5.5 MiB 并且全部堆到 `Finalize`（300 帧 1.6 GiB），其间不能取消、没有进度，所以不能用。自写的编码器逐帧落盘，内存只有两帧。

| 步骤 | 做法 |
|---|---|
| 取帧 | 头一帧用 `AVAssetImageGenerator` 单独取，后面用 `AVAssetReader` 按取段范围读，转正并缩画到目标尺寸的 BGRA 画布上；按目标帧率的时间点取不晚于它的最近一帧 |
| 调色板 | 全局 255 色加 1 个透明色。先均匀抽至多 16 帧，统计 15 位颜色直方图，中位切分。理由：全局调色板帧间不闪；逐帧调色板每帧多 768 字节 |
| 取色 | 15 位颜色到调色板下标的查找表（32768 项），不抖动。理由：屏幕内容多是平涂色块，抖动会让文件变大 |
| 帧间 | 与上一帧逐像素比，没变的写透明色，只写变化区域的外接矩形；处置方式「保留」 |
| 压缩 | 标准 LZW，码长可变 |
| 延时 | 以 1/100 秒为单位：5 / 10 / 15 帧对应 20 / 10 / 7（15 帧实际约 14.3 帧每秒，画面时长按取帧时间点累计校正，不漂移） |
| 循环 | `NETSCAPE2.0` 扩展：循环写 0；一次则不写这个扩展 |
| 落盘 | 写到目标文件夹里的 `.partial`，每帧追加；成功后 `rename` |
| 取消与失败 | 每帧之间查一次取消；取消、失败、停用都删掉 `.partial`（GIF-04） |

文件头写 `GIF89a`。整个编码器是纯函数式的两个类型（`GIFPalette`、`GIFWriter`），不依赖界面，输入是「一串 BGRA 帧」，所以测试不需要视频文件。

## 9. 错误与文案

提示出现在哪里：录制中的在录制条上；准备阶段的在取景层上；录制被动结束、零帧、放弃确认用询问窗（14.5）；结果窗里的保存结果与结尾缺失用窗内浮条。

| 情况 | 文案 | 按钮 |
|---|---|---|
| 没有录屏权限 | 路由统一处理：「允许录屏」 | [以后][打开系统设置] |
| 席位被占 | 「正在录屏」/「正在录动图」/「正在长截图」，停在准备条上时「正在准备录屏」（宿主出，见第 10 节） | [取消][回到录屏] |
| 麦克风被录屏占着（对听写） | 「录屏正在用麦克风」 | [回到录屏] × |
| 从带标注的选区转来 | 准备条上「不含刚才的标注和遮挡」 | [返回][预览] |
| 取景变了 | 「窗口大小变了，已暂停」，全屏与区域写「分辨率变了，已暂停」 | [停止][重新预览] |
| 结尾缺了东西 | 「最后几秒可能缺失」/「结尾缺了一段声音」，见 6.1 | — |
| 准备阶段窗口关了 | 「窗口已关闭」 | [重新选] × |
| 结束：`.targetClosed` | 「窗口关闭，录制停了」「前 03:26 已保留。」 | [放弃][查看] |
| `.locked` / `.sleeping` | 「屏幕已锁定，录制停了」/「电脑睡眠，录制停了」 | 同上 |
| `.microphoneLost` | 「麦克风断开，录制停了」 | 同上 |
| `.permissionRevoked` | 「录屏权限被关闭，录制停了」 | 同上 |
| `.displayRemoved` | 「显示器断开，录制停了」 | 同上 |
| 处理不过来 | 「处理不过来，录制停了」「前 00:48 已保留。缩小范围可避免。」 | 同上 |
| 盘满 | 「磁盘已满，录制停了」「前 08:12 已保留。」 | [放弃][换个位置…] |
| 写入器或流的其他错误 | 「录制出错，录制停了」 | [放弃][查看] |
| 零有效帧 | 「没有录到画面」「开始后马上就停止了。」 | [关闭][重新录] |
| 范围超过编码器能力 | 准备条上「范围太大，缩小后再录」，「开始」不可点 | — |
| 点垃圾桶 | 「放弃这段录制？」「已录 01:26，放弃后无法找回。」 | [放弃][继续录制] |
| 保存失败 | 「没有保存：磁盘已满」 | [换个位置…]，主按钮「重试」 |
| 动图源打不开 | 「打不开「演示.mov」」「文件损坏或格式不支持。」 | [取消][换一个视频…] |
| 长截图各提示 | 见 7.1 | — |

对应的 `ActionError`：准备阶段取消 `.cancelled`；席位 `.busy`；目标不在 `.stale`；零帧 `.failed(.capture, …)`；盘满 `.failed(.diskFull, …)`；编码失败 `.failed(.capture, …)`（框架裁决：不加 `FailureCode.encoding`）。首次 `report` 之后的失败按 design.md 归宿主，但本组三个持续动作都自己把结束原因说清楚，`perform` 正常返回 `.empty`，宿主不会再报一次。

「前 03:26」取 `LiveEnding.elapsed`。「查看」打开结果窗；「重新录」以原目标回到准备条，用的仍是同一次调用；第二遍开始后会话退出收尾（第 10 节）。

## 10. 菜单栏活动状态（补卡）

已由 F18 做完，下面是现状。

| 位置 | 现在 |
|---|---|
| 菜单栏图标 | 有带计时的会话时：字母照旧，右下角加红点（浅 `#E5352B`、深 `#FF6A5E`），后面跟时长。该会话暂停时：图形照旧，加双竖和冻结的时长。等宽数字；有时长时 `NSStatusItem.variableLength`，没有时仍是 `squareLength` |
| 与「需要处理」同时 | 图形让给录制，结束后三角再回来；旁白名两样都念 |
| 旁白名 | 「正在录屏，2 分 14 秒」「录屏已暂停，2 分 14 秒」；不发播报通知，焦点移上去才念 |
| 状态行 | 有计时时由菜单自己拼：「录屏 02:14」「录屏 02:14，已暂停」，菜单开着时与图标一起走；没有计时的照旧写 `status.text` |
| 操作行 | 都带任务名：「暂停录屏」「继续录屏」「停止录屏」。只列该会话声明了的控制，所以听写只有「停止听写」；不能停止、还没开始或正在收尾的给「取消录屏」 |
| 结束动词 | 查表 `MenuContent.finishVerbs`，默认「停止」；`capture.scroll.start` 是「完成」。「正在运行」页读同一张表 |
| 席位冲突提示 | `.busy(组件, 会话)` 且 `center.canReveal(会话)` 为真时：标题「正在录屏」，正文「停止后才能截图。」（几种截图合说成「截图」，其余用动作名），按钮「取消」「回到录屏」，后者即 `center.control(.reveal, session:)`（画板 BaseDialogs）。停在准备条或倒计时上的（长截图的准备条也算），标题「正在准备录屏」，正文「结束后才能截图。」。回不去的（正弹着授权询问、真的在收尾、已经结束、没声明 `.reveal`）仍是「先结束正在进行的「视频」」。提示窗排在取景层上面，否则盖着点不着 |

- 时长不靠组件每秒 `report`。理由：`center.changes` 每秒触发一次会把全部观察者（含快捷键对齐）每秒叫醒一次。`SessionStatus` 带一个时钟（14.3），组件只在开始、暂停、继续、收尾时各 `report` 一次，图标自己按时钟算。
- 定时器只在存在「带计时且没暂停」的会话时开着，每次定到下一个整秒，加在 `.common` 模式里（菜单打开时也走）；会话一结束或暂停就停。空闲时没有定时器。
- 多个带计时的会话同时存在：图标显示最早开始的那个。按开始计时的先后，不是按下的先后：先打开录屏准备条、再听写，显示的是听写；先后由 `StatusTicker` 记。
- 收尾中的会话不算在计时：采集已经停了，红点不该还亮着，也不该挡住另一个真在录的。菜单写「录屏 正在收尾」。判断是契约里的 `Session.isWindingUp`：`isFinishing`，或报来的时钟停着而没说暂停（`SessionClock` 只有这两种情况停着）。「正在运行」页用同一个判断。
- 收尾只进不出，例外是同一次调用里从头再来。录屏、录动图：没有录到画面时「重新录」用的是同一次调用，第二遍报来新起的计时，会话就退出收尾，红点、时长、「暂停」「停止」与快捷键重新有效。规则在路由，见 [framework.md](framework.md) E4。第二遍还停在准备条上时，菜单仍写「录屏 正在收尾」。第二遍点了「开始」、首帧还没到时会话仍算收尾，但按「停止」照样当场作罢：组件的 `canFinish` 此时为真，路由照送。
- 长截图「缩小选区」或「重新截」用的也是同一次调用。它没有计时，重来的那一遍首帧一到就报一次带 `SessionStatus.isRestart` 的状态，会话随即退出收尾，菜单、快捷键与冲突提示都和头一遍一样；点了「开始」、首帧还没到时同样靠 `canFinish`（F23）。
- 长截图不带计时，图标不变红点；它的状态行写「长截图 1360 × 4300」（`status.text` 给尺寸）。
- 画板 RecMenu 里灰掉的常用项不照做：录制期间菜单里只是多出活动行，正在进行的那个动作不再另列，其余项原样。
- `App/Shell/StatusIcon.swift`：`StatusIcon` 由「会话列表、要不要提醒、时刻」算出图形、时长与旁白名，是纯函数；`StatusTicker` 听会话变化并管那个定时器。图形出自 `Look` 的 `BrandMark.recording`、`BrandMark.paused`。都不用往菜单栏放图标就能测。

## 11. 设置页与菜单行

功能页由框架按清单生成，本组只提供数据：

| 行 | 来源 |
|---|---|
| 卡片：视频（录屏）、动图（录动图、视频转成动图） | 组件清单与动作，已有 |
| 倒计时「3 秒」下拉 | 插件公共部分 `record.controls` 登记的设置行（14.2），读写服务的 `countdown`，值存在 `service.liveCapture` |
| 暂停或继续、停止 两行可绑键 | 插件公共部分 `record.controls` 的两个动作（14.1） |
| 没录完的视频「1 个，86 MB」[恢复…] | `record.video` 贡献的设置行，数字由它自己按 `.recovery` 目录算，按钮执行 `record.video.recover` |
| 页顶「录制需要「录屏」权限」[去允许] | 动作的 `permissions`，框架已会算 |
| 首次开启的勾选层 | `SwitchBook`，已有 |

长截图在「截图」功能页里多一张组件卡，没有自己的设置行。

菜单：录屏、录动图、「视频转成动图…」、长截图在「全部工具」里各一行（各自组件开着才有）。实时会话进行中，这个动作改由首层的活动行表示，点状态行回到控制条。

## 12. 并发、取消、性能与隐私

### 并发

| 在哪里 | 什么 |
|---|---|
| `@MainActor` | 服务的状态机、席位、取景层与各种条、组件的 `perform` 与控制、结果窗模型 |
| 采集队列（引擎自己的串行队列） | 收帧与样本、换算时间轴、判取景是否变化、调用 `LiveSink` |
| 写入器队列 | `ClipWriter`、`AudioMixer` |
| actor `ScrollTake`、`ChunkStore` | 长截图的比对（`Stitcher` 是里面的值类型）与分块 |
| `owner.run` | 分块 PNG 编码、保存、直通导出、动图导出与预估、读视频文件 |

- `LiveSink` 的方法里只做「入队」；`ClipWriter`、`FrameFeed` 都是内部加锁或单队列的 `final class`，标 `@unchecked Sendable` 并在类型注释里写明靠什么保证。
- 从后台回主线程只传值（状态、时长、电平、拼接进度），不传像素缓冲。
- 每个组件的 `shutdown()`：先 `stop()` 当前会话并等 `finish()`，关全部窗口，取消并等待导出与预估的 Task，释放 `Ledger` 上的占用（暂存目录的字节数记在账上，`cleanup` 不删可恢复的片段，只把账清零）。

### 占用记账

| 占用 | 标签 | 何时释放 |
|---|---|---|
| 实时席位 | 「实时采集」 | `stop()` 或准备取消 |
| 麦克风 | 由 T11 记 | 同上 |
| 待编码帧 | 「处理中的内容」（工作额度统一记），最多 3 张 96 MiB | 写入后 |
| 长图分块 | 同上，最多 2 个 64 MiB | 编码落盘后 |
| 长图目录 | 「长截图暂存」 | 放弃或关窗 |
| 暂存片段 | 「未保存的录制」，字节数 | 保存、放弃或关窗 |
| 动图导出 | 「正在导出动图」，1 项 | 完成、取消、失败 |

### 空闲时的零活动

没有会话时：没有 `SCStream`、没有定时器、没有 `SystemEvents` 订阅（准备开始时才订、结束即退）、没有窗口。两个录制组件和长截图组件在第一次被调用之前不建实例。启动时的恢复检查是宿主对一个目录的一次读取。结果窗开着但没在播放时，播放器暂停、没有定时器。

### 隐私

- 帧与声音只送给持有席位的组件，会话结束即断；服务自己不留帧。
- 本应用的窗口整体排除在画面之外，本应用的声音排除在系统声音之外。
- 麦克风只在用户点开开关时申请和占用，每次默认关；暂停时真的停止收音（停流），不是录了再丢。
- 外部入口（服务菜单、文件拖入之外的自动化）不能启动录制与长截图：动作带 `.capturesScreen`、`.startsLiveCapture`，路由已拦。
- 暂存只在本应用的数据目录里；清单不含标题、应用名、路径；放弃即删。日志只记尺寸、时长、错误码。
- 恢复只在用户点「恢复」后打开预览，不自动保存、不自动续录。
- 区域与全屏录制前提醒「通知和新窗口也会录进去」。

## 13. 测试、风险与待实测

### 不显示窗口的测试

原则：屏幕上的东西都在协议后面，测试给替身；合成帧代替采屏。全部在 `swift test` 里跑，不采屏、不要权限、不弹窗。

| 对象 | 替身与做法 | 必须有的用例 |
|---|---|---|
| `LiveCaptureCenter` | `FakeEngine`（按脚本送帧、送 idle、模拟流被停）、`HeadlessSurface`（记录调用，脚本里「点开始」「选窗口」）、`FakeSystemEvents`、假麦克风闸 | 席位互斥与 `.busy` 带占用者；准备取消后屏上无残留；倒计时取消放麦克风；暂停后不再送帧、时间轴扣除暂停；取景变化拒收越界帧；每种被动结束只收尾一次且原因正确；`stop()` 可重入；Owner 停用即结束；静态截图在会话期间拿到 `.busy` |
| `ClipWriter` | 合成 420v 像素缓冲与正弦波样本，写进临时目录，用 `AVURLAsset` 读回 | 时长等于送入的时间轴；有音源一条音轨、无音源没有音轨；写入器没准备好时丢帧不丢时间；零帧不留文件；中途把文件拷出一份当作崩溃现场，能读到最近的分片；盘满用一个会报错的写入器替身 |
| `AudioMixer` | 两路不同频率的正弦波 | 输出含两个频率；一路缺口补静音；时间戳漂移被对齐；只有一路时原样通过 |
| `ClipLibrary` | 临时目录 | 清单各状态；坏清单按无法恢复；正在录的不列入；删除彻底 |
| `Stitcher` | 从一张合成的高图按位移切出帧，带固定顶栏与底栏 | 拼回原图逐像素相等；顶栏只出现一次、底栏取末帧；位移过大报找不到重叠；周期性内容报重复；向上滚不追加；撤回后再滚能接上 |
| 分块存储 | 临时目录 | 处理中分块不超过两个；撤回跨分块；画哪几行只解码相交的分块；`release()` 删目录 |
| `GIFWriter` | 合成帧，用 `CGImageSource` 读回 | 帧数、延时、循环标志正确；像素与调色板量化后的预期一致；300 帧导出期间内存增量小于 64 MiB；取消后没有 `.partial` |
| 组件 | `Bench` 加 `addLiveCapture()`（`FakeLiveCapture` 提供可脚本化的 `LiveSession`）；窗口工厂换成不显示的替身 | 首次 `report` 发生在 `start` 之后；停止先 `stop` 后 `finish`；重复停止只开一个结果窗；旧会话编号的控制被忽略；取消后片段进可恢复目录；动图到 30 秒自动停；录屏关着时 `record.gif.convert` 可用 |
| 菜单栏图标 | `StatusIcon` 的纯函数，给会话列表与假时钟 | 有计时显示红点与时长；暂停显示双竖且不走；没有计时会话时没有定时器 |

真机才能测的（授权、真实窗口缩放、锁屏、双屏、VoiceOver）按用户约定只在本人离开电脑时跑，一碰键鼠就停；这些用例放在应用测试目标里并默认跳过。

### 待实测（每条都有退路）

| 事项 | 设计里的假设 | 不成立时 |
|---|---|---|
| 窗口目标的系统声音只含该窗口所属应用 | 是 | 另开一个只取声音、按应用过滤的流；再不行，范围名改写「全部应用」 |
| 窗口关闭时流会带错误停止 | 是 | 已有每 250 毫秒一次的 `isCurrent` 核对兜底 |
| 窗口缩放后 `contentRect` 随之变化 | 是 | 已有每 250 毫秒核对窗口此刻大小兜底 |
| 撤权时的错误码 | 不依赖 | 流停止后一律再预检一次权限，按预检结果定原因 |
| 麦克风被拔时系统会发设备断开通知 | 是 | 流报麦克风出错或停止时同样结束 |
| 同一个 `SCStream` 停了能不能再开 | 不依赖 | 已按新建流设计 |
| 麦克风与系统声音时间戳同源、漂移可用丢补样本对齐 | 是 | 换 6.3 的退路 |
| H.264 在其他机型上的尺寸上限 | 拖框时用 `ClipWriter.takes(_:)` 判断（特别大或特别小的才试建一个编码会话），不行就禁止开始并提示 | — |
| 奇数宽高 | 已统一取偶，不依赖编码器行为 | — |
| 30 帧 6K 全屏录制的丢帧率与发热 | 可接受 | 「处理不过来」会结束并保留；必要时在准备条提示范围过大 |
| 行签名的各个阈值、长图总长上限 | 见 7.3、7.4 | 只改 `StitchTuning` 与 `ScrollLimits` |
| 自写动图编码的速度（30 秒、960、15 帧） | 几秒内 | 取色与比对改用 Accelerate；不影响接口 |
| 码率与关键帧间隔对文字清晰度够不够 | 够 | 调 6.1 的系数 |

### 风险

- **取景层与选区服务有重复的几何代码。** 接受：两者一个冻结一个不冻结，硬合并会让选区服务多出一种模式。真要合并时由框架把取景层抽成公共部件（14.10）。
- **分片 MP4 在少数播放器里不认。** 只有收尾失败或崩溃恢复的文件是分片的，保存时一律直通导出成普通 MP4，用户拿到的文件不含分片。
- **长截图遇到懒加载、视差、内嵌动图的页面会频繁提示。** 这是规格要的保守行为（不明确就停），不靠猜来拼。
- **录动图多录了一份源片段。** 最长 30 秒，窗口关闭即删。

## 14. 需要框架提供的

**框架裁决**（以[框架扩展设计](framework.md)为准；下表原文保留作需求记录，名字与本段不同的以本段为准）

| # | 定下来的做法 | 框架卡 |
|---|---|---|
| 1 | 插件公共部分（E2）：`RecordCommon` 里一个 `isShared: true` 的组件 `record.controls`，动作 `record.pause`（`.control(.pause)`）、`record.stop`（`.control(.finish)`）。路由把它们发给同插件最近的那个支持该控制的会话，会话已暂停时 `.pause` 改发 `.resume`。不加 `SessionControl.pauseOrResume`。登记写在 `Record/Common+Registration.swift` | F01、F04、F06 |
| 2 | `Registration.settings`：录制页的行写在 `RecordCommon/Settings/`。服务不单独登记设置：倒计时一行也由本插件登记，视图经 `context.service(.liveCapture)` 读写服务公开的倒计时属性，值仍存在 `service.liveCapture` | F06 |
| 3 | `SessionStatus.clock`（`SessionClock`：已累计时长与本段起点）；只在开始、暂停、继续、收尾各 `report` 一次 | F01；图标归补卡 |
| 4 | 不进 `Look`，倒计时胶囊由 `LiveCapture` 自带 | — |
| 5 | 询问用能力 `.prompts`（`LiveCaptureCenter` 的 `ask` 参数注入它，不再包 `Prompt.show`）；录制条上的提示用 `Look.StatusStrip` | F07、F02 |
| 6 | `.resultPanel` 进契约并并入交接入口（原 `.resultToolbar`）；`.livePrep` 留在本插件，写进 `record.video`、`record.gif` 的清单 `surfaces` 即可用于交接。编辑、钉住的 `entries` 加 `.resultPanel` 由 F04 做，识字由 T23 做 | F01、F04 |
| 7 | 能力 `.dataFolder`：片段放 `.recovery` 类（`Data/record.video/recovery/`），长图分块与录动图的源片段放 `.cache` 类。任何「清除」都不碰 `.recovery`（`DataVault` 里守，不靠约定）；丢弃片段只在本组件的恢复窗里、用户点了「删除」之后由本组件删。宿主不扫目录也不弹窗：清单写 `resume: "record.video.recover"`（`entries` 含 `.search`、`.settings`、`.resume`），`wantsResume` 在 `.recovery` 目录非空时为真，由组件自己汇总并只问一次；清单 `data` 的 `.recovery` 一项写 `recover: "record.video.recover"`，「权限与数据」页据此给「恢复…」 | F05、F04 |
| 8 | T05 已是这个形状。待编码帧 `offer(.videoFrames, …)`，动图导出 `take(.gifExport, …)`，长图分块 `take(.longImage, …)`，磁盘余量 `ensureSpace(_:at:)` | T05 |
| 9 | 能力 `.files`：`save(suggestedName:type:onChosen:write:)`、`pick(.file([…]))`、`reveal(_:)`。一次存多张不做：`pick(.folder)` 后自己逐个写 | F07 |
| 10 | `Look.FloatingPanel`（不激活、贴边定位、不进采集） | F02 |
| 11 | 用 T11 的真实接口（4.3 已改）：被占时的 `.busy` 带占用组件与会话，`user`、`reveal(_:)` 可用；没有丢失信号 | T11 |
| 12 | 不加 `FailureCode.encoding`，用 `.capture`。两个 `ScopeID` 留在本插件，界面名写进清单 `scopeTitles` | F01、F09 |

正文里的「14.N」指下表第 N 行。

| # | 要什么 | 谁用 | 没有时的退路 |
|---|---|---|---|
| 1 | 插件级的会话控制动作，加 `SessionControl.pauseOrResume` | 录制的「暂停或继续」「停止」两行 | 每个组件各声明两个 `.control` 动作，设置页是四行，同一组合键不能同时绑给两个 |
| 2 | 功能页的设置行扩展点（下拉、带按钮的状态行） | 倒计时、没录完的视频 | 宿主在录制页手写这两行 |
| 3 | `SessionStatus` 带时钟；菜单栏图标按它显示 | 录屏、录动图、听写 | 组件每秒 `report` 一次，状态行用 `text` |
| 4 | 倒计时胶囊进 Look，可带「立即开始」 | 录制、截图 | `LiveCapture` 自己抄一份 |
| 5 | 状态浮条与询问（一句话加至多三个按钮，没有所属窗口也能弹，响应取消） | 录制条的各种提示、放弃确认、音源询问 | 装配处把 `Prompt.show` 包成闭包注入 `LiveCapture`，组件经它转发 |
| 6 | 新入口面 `.livePrep`、`.resultPanel`，并入 `Handoff.surfaces`；编辑、钉住、识字的动作声明 `.resultPanel` | 准备条上的切换、「转成动图」、长截图完成窗 | 长截图完成窗借用 `.pinMenu`；「视频｜动图」分段不做，只能各按各的键 |
| 7 | 组件数据目录的能力钥匙；宿主在启动时看约定目录 `recovery/` 汇总待恢复项并只弹一次 | 片段库、长图分块 | 组件启用时自己扫；恢复弹窗要等组件第一次被用到 |
| 8 | 工作额度（按项数与字节）与磁盘余量，以**能力**形式给出 | 待编码帧、分块、动图导出 | 各自内部计数，账记在 `Ledger` |
| 9 | 文件面板扩展：保存视频与动图、打开本地视频、一次存多张图、在访达中显示 | 结果窗、动图窗、长截图分段保存 | 组件自己开面板（要另给一个不阻塞的开法，见 #5） |
| 10 | 不激活的浮动面板基类（贴边定位、排除于采集、锁屏不可见） | 取景层、录制条、长截图预览，以及已有的选区层与贴图 | `LiveCapture` 自带一份 |
| 11 | 麦克风占用的拒绝结果带占用者，占用带「丢失」信号 | 录屏、听写 | 见 4.3 的最小形状 |
| 12 | `FailureCode.encoding`、`ScopeID.recordResult`、`ScopeID.scrollResult` | 本组 | 用 `.capture`；固定键不登记范围名 |

第 8 条要特别说明：`DependencyTests` 不许服务与组件导入 `Core/` 下除契约以外的目标，所以 `Core/WorkBudget` 的类型它们用不到，必须是「协议在 Contracts、实现在 Core、经能力发放」。T05 落地的正是这个形状：协议 `Workload`、`WorkJob` 在 `Contracts/Workload.swift`，能力 `.workload`。

## 15. 每张卡的交接

框架裁决后，各卡「串行集成」一行里的 `Package.swift`、`Plugins.swift`（插件头 `record` 次序 70）、`FailureNotice.titles` 都不再需要：目标与占位登记（`LiveCapture`、`Capture/Scroll`、`Record/{Common,Video,GIF}`）已由框架卡 F03 加好，失败标题写在动作的 `failureTitle`。T12 也不用改 `Composition.swift` 与选区的登记：F03 在 `Composition` 上留了 `liveOccupancy`，选区的登记调用时才读它，T12 在自己的 `LiveCapture+Registration.swift` 里给它赋值即可。补卡「菜单栏活动状态」在框架卡 F10 之后改 `StatusMenu.swift`，再后面才是 T08。

### T12 实时采集服务

| | |
|---|---|
| 拿到 | `ScreenTargets`、`SystemEvents`、`PermissionAccess`、Look；T11 的麦克风闸（可空） |
| 交出 | 能力 `.liveCapture` 与 4.1 的全部类型；`FakeLiveCapture`、`Bench.addLiveCapture()` |
| 新建 | `Sources/Services/LiveCapture/**`、`Sources/TestSupport/{FakeLiveCapture,Bench+LiveCapture}.swift`、`Tests/LiveCaptureTests/**`、`App/Composition/LiveCapture+Registration.swift` |
| 改动 | `Sources/Services/StillCapture/ScreenTargets.swift`（加 `windows(on:)`） |
| 串行集成 | 无。`LiveCapture+Registration.swift`（F03 已建占位）里登记 `.liveCapture`，并写 `app.liveOccupancy = { live.occupancy.map { .busy($0.component, $0.invocation) } }` |
| 先交付 | 契约文件与 `FakeLiveCapture` 先合入，T18、T34 即可并行开工，引擎与界面随后 |

### T34 录屏

| | |
|---|---|
| 拿到 | `.liveCapture`、`.handoff`、`.preferences`、数据目录、文件面板 |
| 交出 | `RecordCommon`：`ClipWriter`、`AudioMixer`、`ClipLibrary`、`RecordBar`、`ResultWindow` 骨架、取段条与播放条 |
| 新建 | `Sources/Plugins/Record/Common/**`、`Sources/Plugins/Record/Video/**`、`Tests/RecordCommonTests/**`、`Tests/RecordVideoTests/**`、`App/Composition/Record/Video+Registration.swift` |
| 串行集成 | 无。目标、插件头与占位登记已由 F03 加好；失败标题写在动作的 `failureTitle: "录屏"` |

### T35 动图

| | |
|---|---|
| 拿到 | `RecordCommon`、`.liveCapture`（可缺：缺了只是没有「录动图」，文件转换照常） |
| 交出 | `record.gif.convert` 接受 `.video` 与 `.file` |
| 新建 | `Sources/Plugins/Record/GIF/**`、`Tests/RecordGIFTests/**`、`App/Composition/Record/GIF+Registration.swift` |
| 串行集成 | 无（同上） |
| 可提前 | `GIFPalette`、`GIFWriter` 与它们的测试不依赖任何别的卡，可以最先做 |

### T18 长截图

| | |
|---|---|
| 拿到 | `.liveCapture`、`.files`、`.clipboard`、`.handoff`、数据目录 |
| 交出 | `CaptureCommon.LongOverview`；完成窗里交接 `.image` |
| 新建 | `Sources/Plugins/Capture/Common/**`、`Sources/Plugins/Capture/Scroll/**`、`Tests/ScrollOffscreenTests/**`、`App/Composition/Capture/Scroll+Registration.swift` |
| 改动 | `Sources/Plugins/Capture/Editor/` 的 `EditorOverview.swift`（新）与 `EditorWindow`、`CanvasView`、`EditorBars`（高图时加概览栏，按宽度放下）；`Package.swift` 里 `CaptureEditor` 的 `services` 加 `"CaptureCommon"` |
| 串行集成 | 无（同上） |

### 补卡 菜单栏活动状态

| | |
|---|---|
| 拿到 | `SessionStatus` 的时钟（14.3） |
| 新建 | `App/Shell/StatusIcon.swift` 与它的测试 |
| 改动 | `App/Shell/StatusMenu.swift`（图标、状态行、操作行、结束动词表）、`App/Shell/FailureNotice.swift`（席位冲突改成「正在…」加「回到…」） |
| 不依赖 | 本组其他卡；用假会话即可测，可以最先做 |

测试起点：T12 从「席位互斥」与「暂停扣时」两条开始；T34 从 `ClipWriter` 的读回用例开始（`frag.swift` 可以直接改成测试）；T35 从 `GIFWriter` 开始（`gif.swift` 里的合成帧与内存测量可照搬）；T18 从 `Stitcher` 的「拼回原图」开始。
