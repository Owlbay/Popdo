# 任务卡总览

先读[规格](../spec.md)。状态不是「已定稿」就不开工。

| 卡 | 做什么 | 依赖 | 指派 |
|---|---|---|---|
| T01 | [契约](T01-contracts.md) | 无 | opus |
| T02 | [画板](T02-boards.md) | 无 | opus |
| T03 | [面板：分组与类别](T03-panel-groups.md) | T01、T02 | opus |
| T04 | [面板：逐层浏览与按键](T04-panel-browse.md) | T03 | opus |
| T05 | [面板：动作层、复核与撤销](T05-panel-actions.md) | T04 | opus |
| T06 | [宿主的文件能力](T06-file-work.md) | T01 | opus |
| T07 | [内置规则的判断](T07-cache-rules.md) | 无 | opus |
| T08 | [索引照规则略过](T08-index-skips.md) | T07 | opus |
| T09 | [筛选与路径写法](T09-query.md) | T01、T08 | opus |
| T10 | [文件来源：分类与浏览](T10-files-browse.md) | T05、T09 | opus |
| T11 | [文件与文件夹的操作](T11-file-actions.md) | T06、T10 | opus |
| T12 | [应用的分类与操作](T12-app-actions.md) | T11 | sonnet |
| T13 | [常用的在前](T13-frequent.md) | T12 | opus |
| T14 | [设置：开发缓存与终端](T14-settings.md) | T13 | sonnet |
| T15 | [从访达过来](T15-from-finder.md) | T14 | opus |
| T17 | [面板：选好文件夹后放手](T17-panel-errands.md) | T05 | opus |
| T18 | [种类的补充清单](T18-type-supplement.md) | T09 | opus |
| T19 | [面板：只用键盘也走得通](T19-panel-keyboard.md) | T05 | opus |
| T20 | [文件来源：补上没接通的几处](T20-files-loose-ends.md) | T10、T19 | opus |
| T21 | [编辑过的文件仍算同一个常用文件](T21-same-place.md) | T13，排在 E02 之后 | opus |
| T22 | [产品名改 Popdo，拆开拼接的文字](T22-names-and-sentences.md) | T11、T15、T21 | opus |
| T23 | [限时的测试量得准](T23-steady-timing-tests.md) | T21、E04 | opus |
| T16 | [条款、设计文档与验收](T16-docs-and-audit.md) | 全部 | opus |

```mermaid
flowchart LR
    T01[T01 契约] --> T03[T03 分组]
    T02[T02 画板] --> T03
    T03 --> T04[T04 浏览] --> T05[T05 动作层]
    T07[T07 规则] --> T08[T08 索引] --> T09[T09 写法]
    T01 --> T09
    T01 --> T06[T06 文件能力]
    T05 & T09 --> T10[T10 文件来源]
    T05 --> T17[T17 放手]
    T09 --> T18[T18 种类补充] --> T16
    T05 --> T19[T19 键盘] --> T20[T20 补漏] --> T16
    T13 --> T21[T21 认位置] --> T22[T22 名称与整句] --> T23[T23 限时测试] --> T16
    T10 & T06 & T17 --> T11[T11 文件操作] --> T12[T12 应用] --> T13[T13 常用] --> T14[T14 设置] --> T15[T15 访达] --> T16[T16 验收]
```

- 前半段三条线并行：面板（T03 至 T05）、索引（T07 至 T09）、文件能力（T06）。唯一的重叠是 T03 与 T08 都碰 `FilesComponent.swift`，各只改一处，叠入时核对。
- T10 起一张接一张：它们都改 `FilesComponent.swift` 与 `AppTests/SearchPluginTests.swift`。
- T11、T12 必须在 T05 之后：「只在动作层里有效」和「再确认一次」是 T05 做的。先接上动作，⌘⌫ 会在打字时删掉文件。
- **最先有用的一段是 T07、T08**：做完这两张，开发缓存就已经不进索引了。

每张卡都要满足：

- 只跑改到的功能的测试。多个目标写成 `'^(SearchCommonTests|SearchFilesTests)\.'`，每个名字写全，脚本才认得出。
- 会开窗口的应用测试带 `.serialized, .ownsScreen`。退出码 75 表示要等用户离开电脑，不算通过也不算失败。
- 改了界面文字的，加跑 `pkgtest.sh <目录> --filter '^ContractsTests\.'`，里面有用词检查。它扫 `App` 与包里的源码。只改了 `App` 的卡（T06、T15），脚本会写「没有改到」并退出 0，一条没跑，**不算通过**：由主会话叠入后在 `search-navigation` 里跑。
- 测试只动自己建的临时目录，不碰用户的文件、剪贴板、偏好与废纸篓里原有的东西。
