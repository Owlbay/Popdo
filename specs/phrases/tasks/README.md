# 任务卡总览

先读[规格](../spec.md)。状态不是「已定稿」就不开工。

| 卡 | 做什么 | 依赖 | 指派 |
|---|---|---|---|
| P01 | [短语的存取](P01-store.md) | 无 | opus |
| P02 | [组件与搜索来源](P02-component.md) | P01 | opus |
| P03 | [设置页与表单](P03-settings.md) | P02 | sonnet |
| P04 | [接进应用](P04-wiring.md) | P03 | sonnet |
| P05 | [排在文件夹与文件前面](P05-order.md) | P04、搜索模式 T02 已合入 `main` | opus |
| P06 | [条款、译名与设计稿](P06-docs.md) | P04 | sonnet |

```mermaid
flowchart LR
    P01[P01 存取] --> P02[P02 组件] --> P03[P03 设置页] --> P04[P04 接进应用] --> P05[P05 先后]
    P04 --> P06[P06 文档]
    M[搜索模式 T02] --> P05
```

- 做完 P04 就能用：短语搜得到、能复制，只是排在文件后面。P05 把它提到前面。
- P01 至 P03 只在包里，没有登记，应用里看不到。
- 搜索模式迟迟没合入时，P05 等着，不抢先改 `SearchModel.swift`。

**别的分支也在改的文件**：`Package.swift`、`App/Composition/Plugins.swift`、`AppWords/Localizable.xcstrings`、`Core/Contracts/SearchSource.swift`。每张卡开工前先跟上 `main`；翻译表有冲突的重新并表，不手工拼。

测试照[全部快捷键的任务卡总览](../../shortcut-map/tasks/README.md)里「不打扰用户」一节跑。
