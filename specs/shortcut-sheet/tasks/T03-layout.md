# T03 分栏

指派：sonnet　　依赖：无

背景：整表放多大、分几栏，全由一个纯函数算（规格第 4 节）。先单独做好、测透，T04 再拿它画。

范围：

- 要改：新建 `Packages/Toolkit/Sources/Plugins/Shortcuts/Map/SheetLayout.swift` 与 `Packages/Toolkit/Tests/ShortcutsMapTests/LayoutTests.swift`。
- 不许碰：同目录其他文件。
- 可参照：`docs/design/f_sheet.py` 的 `fill` 与 `plan`，是同一套规则的 Python 写法；差别是它没有逐档试，也不处理固定按键与系统。

要点：

- 只用 `CoreGraphics` 与 `Foundation`，不导入 SwiftUI，不认识 `KeyEntry`：输入是组的编号、标题、每行的编号与高度。冲突行的高度是「行高 × 2 − 6」，由调用方按档位给，所以行高要能按档位取。
- 规则照规格第 4 节 1–5 条，尺寸表照抄。
- 空输入、一组比一栏还高、可用区比一栏还窄（按一栏排，不崩）都要有结果。
- 估算表的用例：Popdo 一组 7 行，当前应用各组的行数如下；可用区是「屏宽 − 48（最多 2000）− 32」×「屏高 − 30 − 48 − 40 − 32」。

  | 规模 | 各组行数 |
  |---|---|
  | 32 条 | 2 4 3 2 1 1 1 1 4 2 2 1 1 1 1 1 1 1 1 1 |
  | 88 条 | 5 14 11 5 4 2 4 2 14 8 5 1 2 2 1 1 1 1 4 1 |
  | 176 条 | 88 条那一行每组乘 2 |
  | 264 条 | 88 条那一行每组乘 3 |

完成标准：

- [ ] `swift test --package-path Packages/Toolkit --filter ShortcutsMapTests` 通过，新用例包含：规格第 4 节估算表 20 格的档位与要不要滚；不拆组优先；拆组时标题后至少两行、下一栏重复标题；固定按键与系统补满空栏；三种边界输入；同样的输入得到同样的结果
