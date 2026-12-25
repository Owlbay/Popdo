# E12 应用的英文缩写

指派：sonnet　　依赖：T13

背景：`vsc`、`gc`、`fcp` 都找不到对应的应用：名称全是英文的不生成首字母。

范围：

- 要改：`Plugins/Search/Apps/AppCatalog.swift`；`SearchAppsTests`。
- 不许碰：`Common/Names.swift`（改了它，索引库就要重扫）、面板。

要点：

- 在读应用时建名称键的地方加。按空格、连字符、下划线分词，小写接大写也算分开：GitHub Desktop 有 `gd` 与 `ghd`。
- 两种：各词首字母；前几个词的首字母加最后一个词（`vscode`、`gchrome`）。至少两个词、两个字母才有。
- 数字整个留下：`Final Cut Pro 11` 是 `fcp11`，打 `fcp` 也算开头相同。
- 与拼音首字母同一级。完全同名、开头相同仍在前面。
- 中文名的应用用它的英文名也生成一份。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^SearchAppsTests\.'` 通过
- [ ] `vsc`、`vscode`、`gc`、`fcp`、`ghd` 各一条；`Names.swift` 没有改动
