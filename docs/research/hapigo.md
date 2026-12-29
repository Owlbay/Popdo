# HapiGo 功能与交互分析

以 [HapiGo 官网](https://hapigo.com/) 标示的 macOS 14 以上版本及 [v2.24.0 更新说明](https://updates-cn.hapigo.com/) 为界。依据官方资料整理，未做真机体验、性能对测或付费权益验证。

**产品判断**　HapiGo 已把启动器扩展到滚动截图、翻译和 GIF 录制。对本项目最有价值的验证是同一次截图能否反复使用，用户是否清楚原图存在哪里、哪些文字会发给翻译服务。

举例，处理英文报错时，HapiGo 支持框选识字、修改结果和截图翻译。下图是建议本项目打通的路径，跨步骤复用属于设计建议。

```text
框选报错 ─┬─ 本地识字 → 校正型号 → 选翻译服务 → 复制译文
          ├─ 桌面钉图 → 切回应用对照操作
          └─ 遮盖账号 → 箭头标注 → 复制成图 → 从历史再次打开
```

## 入口、索引与结果操作

[文件索引专项](07-file-index.md)对照了本机 Cometixy。HapiGo 的[常规文件搜索与正文搜索](https://docs-cn.hapigo.com/baisc/searchdocs)有两种来源，常规名称独立索引，全文依赖 Spotlight。

| 场景 | 官方资料确认的行为 | 本项目建议 |
|---|---|---|
| [全局唤起](https://docs-cn.hapigo.com/baisc/hotkey) | 菜单栏常驻，默认 ⌥空格，可修改组合键或双击修饰键 | 先保留主面板和截图两个易记入口，冲突时允许跳过，菜单栏始终可达 |
| [主面板](https://docs-cn.hapigo.com/baisc/ui) | 方向键选择、回车执行、右侧预览、底部动作支持数字键，也能拖放或置顶 | 应用默认打开，文件默认打开并提供定位和复制路径，图片默认预览并提供识字。结果刷新时保持选中对象 |
| [别名与快捷键](https://docs-cn.hapigo.com/baisc/alias_hotkey) | 常用项目可设置别名或快捷键 | 中文名、拼音、英文名指向同一应用。让用户覆盖常用词排序 |
| [文档搜索](https://docs-cn.hapigo.com/baisc/searchdocs) | 区分文件、全文和目录范围，可添加挂载盘和排除目录。[独立索引](https://updates-cn.hapigo.com/history/v260) 支持快速检索 | 应用清单与文件名索引独立，系统结果补充正文。展示搜索范围，外盘断开后隐藏失效项。全文匹配标记为「正文命中」，读取并核实文本前不显示摘要 |
| [文件导航](https://docs-cn.hapigo.com/baisc/filenavigation) | 可进入文件夹继续查找。官网另列移动、复制、隔空投送、终端定位与移入废纸篓 | 首期提供打开、定位、复制路径。文件管理写操作延后，降低误操作成本 |

官方帮助指出，文件超过 50 万时索引可能长时间占用 CPU。这个数字是厂商提示，不能直接用作性能阈值。建议分别测空闲、首次索引和大量文件变动期间的功耗与首条结果延迟，记录目录规模。官网宣传的约 10 毫秒检索时间缺少统一环境，不能当成本项目的实测值。

## 剪贴板、图片与翻译

| 模块 | 已确认能力 | 值得沿用或改进的细节 |
|---|---|---|
| [剪贴板](https://docs-cn.hapigo.com/clipboard/clipboard) | 列表与横向卡片、预览、搜索、拖动、忽略指定应用。另有[顺序粘贴](https://updates-cn.hapigo.com/history/2170)与[纯文本粘贴](https://updates-cn.hapigo.com/history/2193) | 文本密集用列表，图片用缩略图。先做一个混合列表。屏蔽来源的内容在写盘和识字前排除，删除时同步清除衍生内容 |
| [短语](https://docs-cn.hapigo.com/clipboard/snippet) | 缩写触发常用文本和动态模板 | 收藏与临时历史分开，模板和自动展开后置 |
| [截图、绘制与钉图](https://docs-cn.hapigo.com/extention/screenshot) | ⌥E 后可框选、截前窗或全屏、取色。工具栏可定制，R 画矩形、T 加字、备注气泡指向目标。P 钉图，滚轮缩放，⌘加滚轮调透明度，双击关闭。本项目的[水印](../../specs/watermark/spec.md)与[贴图上直接编辑](../../specs/pin-editing/spec.md)已做 | 工具键只在画布生效，编辑文字时禁用。让剪贴板图片直接进入同一画布，钉图提供可见关闭按钮 |
| 编辑与长图 | [滚动截图](https://updates-cn.hapigo.com/history/v2140-1)、[截图拖放架](https://updates-cn.hapigo.com/history/2180)、[荧光笔和多彩马赛克](https://updates-cn.hapigo.com/history/2200)、[去背景](https://updates-cn.hapigo.com/history/2221)、[荧光笔样式](https://updates-cn.hapigo.com/history/2230)。本项目的[截图拖放架](../../specs/capture-shelf/spec.md)已做，含晾衣绳样式 | 长图显示拼接边界，遇重复内容允许撤回一段。马赛克仅做视觉弱化，敏感信息用实色遮盖，导出后检查扁平图与附带文本 |
| [识字和二维码](https://docs-cn.hapigo.com/extention/ocr) | ⌥A 框选，本地快速或精准、在线多语种、离线二维码。可显示图文校正，也可静默复制后由通知返回编辑 | 识字优先本地。静默时隐藏通知中的原文，二维码地址只预览，避免自动跳转 |
| [翻译](https://docs-cn.hapigo.com/extention/translate) | 可对照多个服务，含 Apple、DeepL、百度、有道、腾讯、彩云、Google 和 ChatGPT，可[自定义模型提示词](https://docs-cn.hapigo.com/extention/translate/gpt_prompt)。[新版](https://updates-cn.hapigo.com/)支持文字和图片两种截图翻译模式及截图压缩设置 | 默认单服务，明确目标语言、服务商和发送内容。按需请求第二份译文，失败保留原文。图片模式具体排版与上传机制仍需实测 |
| [录屏与 GIF](https://updates-cn.hapigo.com/history/2220) | 官方列出屏幕录制、三种点击动画和 GIF 录制 | 共用选区，持续显示录制状态和停止入口。GIF 先估算时长与尺寸，长片优先建议视频。音轨、帧率、暂停和长录稳定性仍需实测 |

## 周边能力与取舍

[官网应用对接](https://hapigo.com/)覆盖 Apple 备忘录、Craft、Dash、FileMaker、Bear、1Password、DEVONthink、Zotero。各应用可用操作有别，例如文件可预览，笔记可复制深链，密码项可跳转。每新增一种数据源都增加授权、更新与失效处理，建议先验证应用、文件、剪贴板三类的搜索体验。

| 其他功能组 | HapiGo 覆盖范围 | 建议 |
|---|---|---|
| 浏览器 | [书签](https://docs-cn.hapigo.com/extention/bmsearch)、[已开标签](https://docs-cn.hapigo.com/extention/tabsearch)、[网页直达](https://docs-cn.hapigo.com/extention/directlink) | 后续按浏览器单独启用，网址搜索与本地搜索分开 |
| 自动化和开发 | 快捷指令、系统与终端命令、进程结束、JSON、IP、时间戳、[外部调用和 PopClip](https://docs-cn.hapigo.com/adv/urlscheme)、[Finder 菜单](https://updates-cn.hapigo.com/history/2210) | 首期聚焦可逆操作。执行命令、终止进程超出需求 |
| 辅助工具 | [计算与汇率](https://docs-cn.hapigo.com/extention/calculation)、[GPT 助手](https://docs-cn.hapigo.com/extention/gptai)、[DeepSeek 配置](https://docs-cn.hapigo.com/extention/deepseek)、主题、使用图表 | 模型能力先服务翻译，其余按真实使用反馈排序 |

## 原型对照测试

1. 在同名文件、拼音应用名、离线外盘三种条件下搜索，记录首条正确结果排名与打开前按键数。
2. 分别用刚截的图和从其他应用复制的图，完成标注、钉图、识字、翻译。记录需重新截图、另存和切换窗口的次数。
3. 遮盖账号后复制图片，检查历史、缩略图、全文命中和剪贴板的其他格式是否仍泄露账号。独立保存的原始文件另计。
4. 对含固定页头、重复列表和动态广告的页面拼接，核对漏行和重复行。录制相同区域的短 GIF 和视频，比较体积、文字清晰度与停止后恢复空闲所需时间。

以上是待执行的对照测试。官方资料未明确的能力，包括任意剪贴板图片直接编辑、截图识字结果跨历史检索及脱敏后的原图保留策略，均需真机核实。
