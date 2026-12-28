# 语音输入与外接语音模型

在备忘录里按住语音快捷键，说「周三下午三点和小陈对一下 API 文档」，松开后核对人名和时间，点击「复制」。如果选择外接模型，松开后先试听本次录音，确认目的地再发送。期间切换到聊天窗口，转写结果只留在面板，避免把笔记误发给别人。

[返回总览](README.md) · [模型翻译](03-ocr-translation.md) · [录屏与麦克风](04-recording.md) · [插件管理](05-plugins.md) · [设计草案](../../specs/native-toolkit/spec.md)

## 1. 从按键到文字

语音输入插件的听写组件 `speech.dictation` 默认关闭。启用后只注册命令和用户指定的快捷键，待命时不打开麦克风、不加载模型、不探测服务。首版面向短句听写，不做后台唤醒、持续会议转写或语音执行系统命令。

```text
全局键或菜单 → 检查授权、可用性和麦克风占用 → 显示「正在听」
    ├─ Apple 设备端 → 实时文字草稿 → 停止收音 → 确认最终文本 ────────────┐
    └─ 外接模型 → 仅本机录音 → 停止收音 → 试听与确认 → 发送这段音频 → 转写 ┤
                                                                     ↓
                                      编辑文字 → 复制 ／ 授权后插入 ／ 丢弃
```

| 操作 | 正常行为 | 异常保护 |
|---|---|---|
| 按住说话 | 按下后启动，听到就绪提示或看到输入电平再说，松开立即停止收音 | 忽略系统连发。按键在授权或启动过程中已放开时不再开始录音，首次授权结束后请重新触发 |
| 按键切换 | 同一组合键短按开始，再按停止。菜单栏和浮窗都能停止 | 每次只用一种热键模式。系统无法可靠提供松键事件时，提示手动选择切换模式 |
| 取消 | Esc 或「放弃」停止录音、取消在途任务、清空本次结果 | 已发送给服务的音频无法撤回。服务返回的迟到结果不允许改写剪贴板或目标应用 |
| 超时与中断 | 暂定单次上限 45 秒，最后 5 秒倒计时，到限停止 | 锁屏、休眠、麦克风断开或被撤权时立即结束，禁止自动续录、上传或插入。丢失松键事件时仍有停止按钮与时间上限 |

使用 45 秒是为短句交互预留余量。[Apple 建议](https://developer.apple.com/documentation/speech/sfspeechrecognizer)按约一分钟的任务时长限制规划。录音与转写显示不同状态，等待模型返回期间已释放麦克风。

## 2. 引擎与接入边界

| 路径 | 输入和结果 | 选择依据与限制 |
|---|---|---|
| Apple Speech 设备端，默认 | 按所选语种提供音频缓冲，展示可能变化的中间结果，仅最终结果可交付 | 不随应用捆绑模型。具体 Mac、系统和语言组合需运行时验证，无法离线时明确停下 |
| 用户自备本机服务，例如 [whisper.cpp](https://github.com/ggml-org/whisper.cpp/blob/master/examples/server/README.md) | 经确认向回环地址的 `/inference` 提交 WAV 与语言等参数，请求 JSON 文本 | 模型和服务由用户独立管理。中文须选支持中文的模型。连接失败时提示检查服务地址、模型和端口，不启动外部进程 |
| 云端服务，例如 [OpenAI 文件转写](https://developers.openai.com/api/docs/guides/speech-to-text) | 经确认向 `/v1/audio/transcriptions` 提交文件与模型名，例如 `gpt-transcribe`，读取转写文本 | 支持 WAV。网络、计费、音频留存政策取决于服务商及账户，发送前说明目的地，失败时不自动重试 |

**设备端前提**　macOS 15 起采用 [SFSpeechAudioBufferRecognitionRequest](https://developer.apple.com/documentation/speech/sfspeechaudiobufferrecognitionrequest) 处理麦克风缓冲。依次检查[语言支持](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportedlocales%28%29)、识别器可用状态以及 [supportsOnDeviceRecognition](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition)。仅在满足条件时才创建识别任务，并强制 [requiresOnDeviceRecognition](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) 为真。单独设置该标志不足以保证离线。设备端不可用时提示改语言或主动选择外接服务，不能自动切到 Apple 在线识别或第三方云服务。

**首批外接协议示例**　两种服务均按上表链接中的官方示例，采用 `POST` 和 `multipart/form-data`。例如用户试听并确认一段 8 秒录音后，只执行所选的一个请求。

- 本机 whisper.cpp 以 `http://127.0.0.1:8080/inference` 为例。字段为 `file` 和 `response_format=json`，从响应中取转写文字。使用服务当前已加载模型，不调用模型装载接口。
- 云端 OpenAI 以 `https://api.openai.com/v1/audio/transcriptions` 为例。使用 Bearer 鉴权，字段为 `file` 和 `model=gpt-transcribe`，取响应的 `text`。型号仅用于说明，接入前再次核验可用性。鉴权失败、限流、无有效文字分别提示，不切换模型。
- `file` 来自本次内存缓冲，采用通用文件名，不包含用户路径或原始设备标识。首版不开放任意脚本或自定义请求模板。

**外接模型设置**　选择转写协议、地址、语言、模型和可选凭据。协议各自负责文件字段、语言代码和结果解析，普通文本聊天接口不能直接当作语音转写接口。回环服务只表示首个接收端在本机，服务本身可能再联网。局域网地址明确标为外部服务，非回环地址要求 HTTPS。拒绝自动跳转到其他地址。密钥单独存入钥匙串，禁止写入配置导出和错误日志。

**逐次发送**　录音中不传给任何外接模型。停止后显示可试听的片段、时长、大小、完整接收主机、模型和「仅发送本次音频」按钮。一次确认仅适用于当前片段和目的地，修改配置、换服务或重试均须再次确认。无声录音提示重录。未确认时关窗即丢弃。转写只含音频和必要的协议参数，不附带窗口标题、输入框上下文、截图、剪贴板或历史。需要翻译时由用户另选文字并走翻译插件的确认流程。

## 3. 权限、插入和回收

| 动作 | 权限与数据 | 失败退路 |
|---|---|---|
| 开始收音 | 请求[麦克风授权](https://developer.apple.com/documentation/avfoundation/requesting-authorization-to-capture-and-save-media)，说明用途。与启用麦克风的录屏互斥，含暂停预留 | 后启动者提示占用，不中断原任务。允许用户另选无麦录屏。GIF 不占用麦克风 |
| Apple 设备端识别 | 额外检查[语音识别授权](https://developer.apple.com/documentation/speech/sfspeechrecognizer/requestauthorization%28_%3A%29)。仅用外接转写时不调用 Apple Speech | 拒绝授权时停止对应操作，提供设置入口，不自动改引擎 |
| 复制，默认 | 只在用户确认后将校对过的文本复制到系统剪贴板，不依赖历史插件或辅助功能 | 提醒系统剪贴板可能被其他应用读取。复制失败时保留可选中的文字，不尝试插入 |
| 插入，可选 | 用户主动启用，检查[辅助功能授权](https://developer.apple.com/documentation/applicationservices/1459186-axisprocesstrustedwithoptions)与[事件投递权限](https://developer.apple.com/documentation/coregraphics/cgrequestposteventaccess%28%29)。开始时记录目标应用、窗口、控件和插入位置，交付前复核并让用户确认 | 焦点变化、非空选区、密码框、终端、无法判定的控件或权限不足时，只保留结果供手动复制。禁止自动发送消息或执行回车 |

插入仅对验证通过的普通可编辑文本控件开放。可评估[向目标进程投递事件](https://developer.apple.com/documentation/coregraphics/cgevent/posttopid%28_%3A%29)并携带 [Unicode 文字](https://developer.apple.com/documentation/coregraphics/cgevent/keyboardsetunicodestring%28stringlength%3Aunicodestring%3A%29)。部分应用会忽略 Unicode 内容，投递本身也不能证明已成功写入。遇到无法核对的结果提示用户检查，保留原文，禁止反复重发、覆盖整段内容或临时替换系统剪贴板。

**资源回收**　外接音频候选格式为 16 kHz、单声道、16 位线性 PCM。45 秒裸音频约 1.37 MiB，可用有界内存缓冲。默认不落盘、不建语音历史。完成转写后释放音频，失败时仅在当前面板保留供用户确认重试。停用时先处理未完成内容，可取消停用。确认停用后移除热键、放弃未交付内容、停止收音、取消请求并丢弃旧回调。日志仅记耗时、错误类别、音频长度等统计。

## 4. 延迟和验收

指标为提议，未实测。以已授权机器连续运行 30 条 5 秒短句，中文、英文和中英混排各 10 条。分别记录首次启动与后续 P50、P95，并人工核对人名、数字和英文缩写。外接服务单列模型、网络环境、是否已加载，排除用户试听和确认耗时。

| 指标 | 建议目标 |
|---|---|
| 已授权热启动按键至可收音 | P95 ≤ 350 毫秒，实测首音节有没有丢失 |
| 停止至麦克风释放 | P95 ≤ 300 毫秒，不等待云端响应 |
| 停止至设备端最终文本 | P95 ≤ 2 秒，中间结果另记，不能充当最终结果 |
| 确认发送至外接文本返回 | 单列本机及云端实测。超过 3 秒显示等待与取消入口，首版建议 30 秒超时，禁止自动重复计费请求 |

- [ ] 插件关闭及启用待命时均无收音、服务探测或模型预热。长按、切换、授权中松键、连续重复触发、丢失松键各测试一次。
- [ ] 断网验证可用设备语言能转写。模拟不支持本机识别的语种，出现明确说明且无网络请求。
- [ ] 分别用回环与外部测试端点核对请求计数。录音、试听、取消均为零次，确认后仅一次。超时、改地址和重试均不绕过逐次确认。
- [ ] 分别拒绝麦克风、语音识别、辅助功能授权。普通复制仍不依赖辅助功能。录音期间切换应用、移动光标或进入密码框，验证无误写。
- [ ] 先开有麦录屏再开听写，反向再试一次，后启动者均提示占用。锁屏、停用或取消后麦克风释放，迟到结果无法写入目标。
