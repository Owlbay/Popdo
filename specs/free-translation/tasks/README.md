# 任务卡总览

规格见 [../spec.md](../spec.md)。测试怎么跑、什么算通过，照 [shortcut-map 的约定](../../shortcut-map/tasks/README.md)：脚本由主会话给，不联网，不弹窗。

| 编号 | 标题 | 指派 | 依赖 |
|---|---|---|---|
| T01 | [厂商接口与错误通道](T01-vendor-gaps.md) | opus | 无 |
| T02 | [画板](T02-boards.md) | opus | 无 |
| T03 | [谷歌翻译](T03-google.md) | opus | T01 |
| T04 | [微软翻译](T04-azure.md) | sonnet | T01 |
| T05 | [小牛翻译](T05-niutrans.md) | opus | T01 |
| T06 | [LibreTranslate](T06-libretranslate.md) | opus | T01 |
| T07 | [表单说明与译文出处](T07-form-and-credit.md) | opus | T01、T02 |
| T08 | [登记、DeepL 说法、上级规格](T08-wire-up.md) | sonnet | T03–T07 |

T03 至 T06 互不相干，可同时做。派 T03 前由主会话一次加好：`Package.swift` 里四个目标、四个测试目标、产品清单里的四个名字，源目标照 `TranslateDeepL`，测试目标照 `TranslateYoudaoTests`（多一个 `TranslatePanel`，验收要看面板上的文字）；同时给四个源目录、四个测试目录各放一个占位文件，否则少一家的文件，整个包都编译不了。占位文件必须叫 `Placeholder.swift`，`ReleaseMatrix` 认这个名字；T03 至 T06 写完各自删掉。从删掉到 T08 登记之间，`ReleaseMatrix` 不通过是预期的。

加完以后，依赖 `TranslatePanel` 的测试目标有 9 个，超过测试脚本挑目标的上限 8 个，T07 的命令会被当成「没有改到」。主会话要同时放宽脚本里这一处。
