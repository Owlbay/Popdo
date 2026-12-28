# 任务卡总览

先读[规格](../spec.md)。状态不是「已定稿」就不开工。

| 卡 | 做什么 | 依赖 | 指派 |
|---|---|---|---|
| T01 | [一次问几类](T01-scope.md) | 无 | opus |
| T02 | [面板按模式查，Tab 切换](T02-modes.md) | T01 | opus |
| T03 | [模式放进输入行](T03-input-row.md) | T02 | sonnet |
| T04 | [设置里选用哪些、排次序](T04-settings.md) | T02 | sonnet |
| T05 | [条款、译名与设计稿](T05-docs.md) | T03、T04 | sonnet |

T03 与 T04 可以同时做，文件不重叠；两张都要往 `Localizable.xcstrings` 加字，后合的重新并表。

`App/Shell/HostComponent.swift` 在 `feat/about-update` 里也改了，合并时留意。
