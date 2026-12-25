# E10 文件夹别名

指派：opus　　依赖：E09、T14

背景：应用能设别名，文件夹不能。

范围：

- 要改：`Plugins/Search/Common/FilesSettings.swift`、`Plugins/Search/Files/{FileActions,FileSource,FilesComponent}.swift`、`Plugins/Search/Files/Settings/*`（新的管理表单）；对应测试。
- 不许碰：`Apps`、`Index`、面板。
- 可参照：`Apps/Settings/AliasSheet.swift` 的样子与 32 个的上限。
- 画板：SearchExtraStates 的「文件夹别名」「输别名」「设置 · 文件夹别名」。

要点：

- 更多动作里「设置别名…」，用现有的就地改字（`SearchEdit`）。清空再点「完成」就是删掉。
- 匹配与应用别名一样：完全相同算第 0 级，开头相同算第 1 级；行尾画别名。应用与文件夹用了同一个别名，两个都列。
- 别名直接给出那一行，不问索引，所以没加进搜索目录的也找得到。系统搜索或索引也给了同一个文件夹，合成一行。
- 去掉首尾空格；不能含斜杠，不能与 `种类:` 这类写法相同。
- 位置怎样存、怎样找回，都用 E08 做好的那一份，不另写。
- 找不到那个文件夹时不列，设置的表单里写「不在了」，能清除。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchCommonTests|SearchFilesTests|SearchFlowTests|ContractsTests)\.'` 通过
- [ ] 没有索引、系统搜索也关着时，别名仍能找到文件夹
- [ ] 旧偏好读得出来；移动文件夹后别名跟着走
