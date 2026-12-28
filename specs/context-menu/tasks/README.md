# 任务卡总览

先读[规格](../spec.md)。状态不是「已定稿」就不开工。

| 卡 | 做什么 | 依赖 | 指派 |
|---|---|---|---|
| T01 | [搜索右键写出快捷键](T01-search-menu-keys.md) | `feat/search-modes` 合入 | opus |
| T02 | [剪贴板历史加右键菜单](T02-clipboard-menu.md) | 无 | sonnet |
| T03 | [契约与路由收文件](T03-contracts-routing.md) | 无 | opus |
| T04 | [访达里的四个直达项](T04-direct-services.md) | T03 | opus |
| T05 | [文件来源只答一个文件](T05-single-file.md) | T03、`feat/search-modes` 合入 | opus |
| T06 | [「用 Popdo 处理…」](T06-handle-file.md) | T01、T04、T05 | opus |
| T07 | [快捷键页的「访达右键菜单」](T07-shortcut-row.md) | T06 | sonnet |
| T08 | [条款、译名与真机清单](T08-docs.md) | T02、T07 | sonnet |

```mermaid
flowchart LR
  M[feat/search-modes] --> T01 --> T06
  M --> T05 --> T06
  T03 --> T04 --> T06 --> T07 --> T08
  T03 --> T05
  T02 --> T08
```

- 第一步是 T01、T02，做完就能单独用；第二步是 T03 到 T07。
- T02、T03 现在就能同时做，文件不重叠。

**和别的分支撞在一起的文件**（2026-12-28 查过）

| 文件 | 还有谁在改 | 怎么办 |
|---|---|---|
| `App/Shell/Search/SearchModel.swift`、`SearchView.swift`、`SearchPanel.swift`、`Files/FileSource.swift` | `feat/search-modes`，已定稿 | 等它合入再做 T01、T05、T06 |
| `OcrComponent.swift`、`Localizable.xcstrings` | `refactor/ocr-name`，还没提交 | T03 只在入口清单里加一项，后合的重新合一次；翻译表后合的重新并表 |
| `Config/App-Info.plist`、`App/Shell/AppDelegate.swift`、`HostComponent.swift` | `feat/about-update` | 各加各的，合并时留意 |

每张卡都要满足：

- 只跑改到的功能的测试。会开窗口的应用测试带 `.serialized, .ownsScreen`，只在用户离开电脑时跑，不算通过也要写明。
- 改了界面文字的，加跑 `swift test --filter '^ContractsTests\.'`，里面有用词检查。
- 测试只动自己建的临时目录与具名粘贴板，不碰用户的文件、通用剪贴板、偏好与系统设置。
- 下文的 `apptest` 指 `xcodebuild -project Popdo.xcodeproj -scheme Popdo -destination 'platform=macOS,arch=arm64' test`，包测试在 `Packages/Toolkit` 下运行。
