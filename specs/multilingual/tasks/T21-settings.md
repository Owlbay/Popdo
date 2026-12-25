# T21 设置、首次打开、外观

指派：sonnet　　依赖：T02、T03、T04、T06、T07、T08

范围：`App/Settings`、`App/Onboarding`、`App/Appearance`，137 处，字进 `AppWords`。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 侧栏宽 184（`SidebarView.swift:7`），英文 `Permissions & Data` 要 118，只有约 106。先缩短英文（如 Permissions），仍不够再加宽，加宽时中文界面不变。
- 首次打开的用途名宽 62（`PurposeView.swift:70`）按最长的对齐；同行的勾选项英文放不下时换行。
- 逐项处理窗（`UnsavedSheet.swift`）宽 520、按钮不收缩，标题会被挤：看拉长版。
- 侧栏与页面的查找词别名用 `synonyms`；侧栏名称带其他语言的写法 T07 已做好。
- 权限行的名称（`PermissionsDataModel.swift:42-46`）引用 T06 给的写法，这时再删掉它自己那份。先看 `mouse-scroll` T03 是否正在改这个文件，正在改就最后做。
- 语言选项不在这里做（T28）。
- 侧栏的「快捷键」定为 Keyboard Shortcuts，要 120，也超过 106。名字是用户定的，不缩短，所以侧栏要加宽；中文界面不变。

完成标准（另加总览里那五条）：

- [ ] `apptest.sh <目录>` 跑「筛选菜单」「设置区」「设置定位」「用途选择」「首次设置的草稿」「外观设置」「通用页」「各主题出图」通过；「设置框架」「首次打开」「权限与数据」「逐项处理」要屏幕，记待补
