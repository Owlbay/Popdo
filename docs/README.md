# 文档入口

## 现状与检查

| 文档 | 内容 |
|---|---|
| [能力测试清单](status/device-tests.md) | 真机上要测的 155 项，逐项写做法与结果 |
| [待办](status/backlog.md) | 想做但没排期的 |
| [分阶段检查](../scripts/stage-reports/README.md) | 体积、内存、CPU 与唤起耗时怎么测，附 [T07 报告](../scripts/stage-reports/T07.md) |
| [多语言的检查与脚本](../scripts/languages/README.md) | 界面句子怎样取字、并表、出图对比 |
| [发一版](../scripts/release/README.md) | 打包、签名、核对与发布的次序，更新签名钥匙的备份 |

## 设计

| 文档 | 内容 |
|---|---|
| [界面设计稿](design/README.md) | 全部画板的源文件与生成办法，含 logo 与应用图标 |
| [画板清单](design/boards.md) | 每张画板的名称，由脚本生成 |

## 规格

每份规格写目标、已拍板决策与验收标准，是那个功能的唯一依据。文中 T01、F05 这类编号是做完后删掉的任务卡，要看时用 `git show 28d62af:specs/<功能>/tasks/`。

| 规格 | 管什么 |
|---|---|
| [功能需求](../specs/native-toolkit/spec.md) | 首版全部功能；各模块设计在 [design/](../specs/native-toolkit/design/framework.md) |
| [界面改版](../specs/interface/spec.md) | 名称、图标、界面与用词 |
| [水印](../specs/watermark/spec.md) | 在图上铺一层自己的文字 |
| [贴图上直接编辑](../specs/pin-editing/spec.md) | 不另开窗口，在贴图上标注 |
| [多语言](../specs/multilingual/spec.md) | 中文与英文，[译名表](../specs/multilingual/glossary.md) |
| [搜索](../specs/search-navigation/spec.md)、[搜索补充](../specs/search-extras/spec.md) | 分类、逐层浏览、筛选、固定 |
| [搜索模式](../specs/search-modes/spec.md) | 应用、文件等模式，Tab 切换，设置里选用与排序 |
| [剪贴板历史](../specs/clipboard-unlimited/spec.md) | 不限保留、占用与清理 |
| [翻译服务](../specs/free-translation/spec.md) | 谷歌、微软、小牛、LibreTranslate |
| [翻译服务的配置跳转](../specs/translate-setup-links/spec.md) | 直达添加表单，申请与查看密钥的链接 |
| [翻译自动化](../specs/translate-auto/spec.md) | 快捷键带上选中的文字，停顿后自动翻译，外接服务记住确认 |
| [查快捷键](../specs/shortcut-map/spec.md)、[快捷键整表](../specs/shortcut-sheet/spec.md) | 列出全部快捷键与冲突；分栏整表、按住显示、长按 ⌘ |
| [公式转 LaTeX](../specs/ocr-formula/spec.md) | 框选公式转 LaTeX，模型的来历与准确率 |
| [公式模型用到时才下载](../specs/formula-model-download/spec.md) | 询问、下载、核对与存放 |
| [鼠标](../specs/mouse-scroll/spec.md) | 反转方向与平滑滚动，[真机试验记录](../specs/mouse-scroll/trial.md) |
| [常用短语](../specs/phrases/spec.md) | 存下常打的文字，在搜索面板里找到就复制 |
| [给 Agent 用的本机 MCP](../specs/agent-mcp/spec.md) | 查文件名、取字、管理搜索目录，权限与边界，[安装与工具](../scripts/mcp/README.md) |
| [关于页与升级](../specs/about-update/spec.md) | 检查、下载、核对、替换与退回 |
| [改名](../specs/rename-popdo/spec.md) | 从旧名改到 Popdo，与旧数据的搬法 |

## 调研

| 文档 | 内容 |
|---|---|
| [调研总览](research/README.md) | 同类产品比较、首版的取舍与优先级，2026-12-22 |
| [HapiGo](research/hapigo.md)、[PixPin](research/pixpin.md) | 两款重点参考产品的逐项分析 |
| [搜索与剪贴板](research/01-search-clipboard.md)、[文件索引实测](research/07-file-index.md) | 索引范围、剪贴板双向处理 |
| [截图与编辑](research/02-capture-editor.md)、[录屏与动图](research/04-recording.md) | 标注、长截图、系统音与编码 |
| [识字与翻译](research/03-ocr-translation.md)、[翻译 API](research/08-translation-apis.md)、[语音输入](research/09-voice-input.md)、[服务设置](research/10-service-routing.md) | 本机与外接服务的选择 |
| [插件开关](research/05-plugins.md)、[性能与隐私的检验](research/06-benchmarks.md) | 关掉后还能用什么，怎样算轻 |
| [窗口管理](research/11-window-management.md) | Rectangle 的功能与键位 |
