# K01 键帽文字搬进包内，加地球仪键

由 [F01](../../native-toolkit/tasks/F01-contracts.md) 完成；F01 不含的两项（带地球仪位的键、查找词解析）归 [K05](K05-key-directory.md)，快捷键页改用它归 [K12](K12-shortcuts-page.md)。本卡不单独派。

对照：

| 原来要求 | 归谁 | 说明 |
|---|---|---|
| 显示文字、念法、主键文字、查找叫法搬进包内并公开，行为不变 | F01 | 放契约 `Contracts/KeyCombo+Text.swift`，五个成员（含 `isNamedKey`）都公开。不另建 `KeyText` 目标 |
| 删除 `App/Shell/KeyComboText.swift` | F01 | 应用层本来就导入契约，不用改导入 |
| `Keystroke`：键加「带不带地球仪键」，带与不带不相等；显示「🌐⌃F」、念「地球仪 Control F」 | K05 | 放 `KeyDirectory` 目标 |
| 查找词拆成修饰键、地球仪位、主键，能说出「写全了没有」 | K05 | `KeyQuery`，同上 |
| 地球仪键认「fn」「globe」「地球仪」「🌐」四种写法 | K05 | |
| `ShortcutModel.swift` 末尾的 `matches` 改用同一份解析，结果逐例不变 | K12 | F01 不动它，还在应用层 |
| `KeyCombo` 不加位 | F01、K05 | 两边都没有动它的定义 |
