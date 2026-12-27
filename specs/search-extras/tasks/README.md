# 任务卡总览

先读[规格](../spec.md)。状态不是「已定稿」就不开工。T 开头的是[前一份规格的卡](../../search-navigation/tasks/README.md)。

| 卡 | 做什么 | 依赖 | 指派 |
|---|---|---|---|
| E01 | [契约](E01-contracts.md) | T20 | opus |
| E02 | [系统搜索关着时的上手](E02-setup.md) | E01、T13、T14、T15 | opus |
| E03 | [一直有类别条，按键写出来](E03-tabs-and-keys.md) | E02 | sonnet |
| E04 | [日常叫法，截图与截屏](E04-words.md) | E02 | sonnet |
| E05 | [筛选按钮](E05-filter.md) | E01、E03、E04 | opus |
| E06 | [只写条件时，最近改的在前](E06-recent-first.md) | E05 | opus |
| E07 | [图片、视频接着做](E07-media.md) | T11、E06 | opus |
| E08 | [固定应用、文件夹、文件](E08-pins.md) | E03、E05、E07、E12、T13 | opus |
| E09 | [看所在的文件夹](E09-parent.md) | E08 | sonnet |
| E10 | [文件夹别名](E10-folder-alias.md) | E09、T14 | opus |
| E11 | [没查的地方说清楚](E11-not-searched.md) | E01、E10 | opus |
| E12 | [应用的英文缩写](E12-app-initials.md) | T13 | sonnet |
| E13 | [打错字也找得到应用](E13-typos.md) | E01、E11、E12 | opus |
| E14 | [写出哪个文件夹读不了](E14-unreadable.md) | T14、T20 | opus |
| E15 | [命令也能分词找](E15-command-words.md) | E01 | sonnet |
| E16 | [搜索里换深浅色与主题](E16-appearance.md) | T15 | sonnet |
| E17 | [可选：算数](E17-math.md) | E13（用户选了做） | opus |
| E18 | [可选：打开网址，搜网页](E18-web.md) | E13、T14，E17（用户选了做） | sonnet |
| E19 | [可选：锁屏与睡眠](E19-lock-sleep.md) | 用户定：不做 | opus |
| E20 | [可选：给应用或文件夹绑全局快捷键](E20-target-hotkeys.md) | 用户定：这批不做，另写规格 | opus |
| E21 | [条款与验收](E21-docs-and-audit.md) | 全部选了要做的卡、T16 | opus |
| E22 | [撤销后那一行偶尔一直不能用](E22-undo-row-stuck.md)，后补 | 无 | opus |

```mermaid
flowchart LR
    T20 --> E01[E01 契约]
    T15[T11 到 T15] --> E02
    E01 --> E02[E02 上手] --> E03[E03 类别条与按键] --> E05[E05 筛选] --> E06[E06 按时间]
    E02 --> E04[E04 叫法] --> E05
    E06 --> E07[E07 图片视频] --> E08[E08 固定] --> E09[E09 所在文件夹] --> E10[E10 别名] --> E11[E11 没查] --> E13[E13 打错字]
    T13 --> E12[E12 缩写] --> E08
    T14 --> E14[E14 读不了]
    E01 --> E15[E15 命令分词]
    T15 --> E16[E16 深浅色]
    E13 -.可选.-> E17[E17 算数] -.可选.-> E18[E18 网页]
    E13 & E14 & E15 & E16 --> E21[E21 验收]
```

- **最先有用的是 E02**：做完它，系统搜索关着的电脑也能一开始就找到文件。
- E02 到 E13 基本是一条线，只有 E03 与 E04 能同时做。图里只画主要的先后，依赖以表为准。

**哪些能同时做**　两张表都要满足才能开工：依赖里的卡都做完了，要改的每个文件上也没有别的卡正在改。后做的先叠上前一张再动手。

| 文件 | 依次由谁改 |
|---|---|
| `Files/FilesComponent.swift` | T11、T13、T20 之后：E02、E06、E07、E08、E10、E11 |
| `Files/FileSource.swift` | T13、T20 之后：E02、E05、E06、E08、E09、E10、E11 |
| `Files/FileActions.swift` | T11 之后：E07、E08、E09、E10 |
| `Files/FileRows.swift` | T20 之后：E08、E09 |
| `Files/Merge.swift` | T13、T20 之后：E06、E08 |
| `Files/Spotlight.swift`、`SystemSpotlight.swift` | T20 之后：E02、E04、E08（`Spotlight.swift` 没有 E04） |
| `Common/FilesSettings.swift` | T11、T13 之后：E08、E10 |
| `App/Shell/Search/SearchModel.swift` | T19、T20 之后：E02、E03、E05、E08、E09、E11、E13，再到可选的 E17、E18 |
| `App/Shell/Search/SearchView.swift` | T19 之后：E02、E03、E05、E08、E11 |
| `App/Shell/Search/SearchPanel.swift` | T19、T15 之后：E02、E03、E05 |
| `App/Shell/HostComponent.swift` | T19、T15 之后：E03、E05，E16 插在哪里都行，再到可选的 E19 |
| `Apps/AppCatalog.swift`、`AppsComponent.swift` | T12、T13 之后：E12（只改前一个）、E08、E13 |
| `Index/IndexReader.swift` | T20 之后：E04、E06 |
| `Index/IndexStore.swift`、`Index/Settings`、`Common/FileIndex.swift` | T14、T20 之后：E14 |
| `Index/Volumes.swift` | E08 挪到 `Common` |
| `Core/Contracts` | E01（`SearchSource.swift`）、E15（`CommandSearch.swift`） |

- E12 要赶在 E08 之前。E14、E15 与别的卡不重叠，随时可以插空做。E16 只避开 E03、E05：都在 `HostComponent.swift` 加几行。
- T16 不等这批卡，先把前一份规格收尾。这批卡改到的条款由 E21 写。
- E17、E18 要做；E19、E20 用户定了这批不做，不算欠账。

每张卡都要满足：

- 只跑改到的功能的测试，写法与前一份相同：多个目标写成 `'^(SearchCommonTests|SearchFilesTests)\.'`，每个名字写全。
- 会开窗口的应用测试带 `.serialized, .ownsScreen`。退出码 75 表示要等用户离开电脑，不算通过也不算失败。
- 改了界面文字的，加跑 `pkgtest.sh <目录> --filter '^ContractsTests\.'`。只改了 `App` 的卡，脚本会写「没有改到」并退出 0，一条没跑，**不算通过**：由主会话叠入后再跑。
- 测试只动自己建的临时目录，不碰用户的文件、剪贴板、偏好与系统设置。
- 旧偏好的样本写死在测试里，不从本机读。
