# T19 系统快捷键名与查快捷键

指派：opus　　依赖：T02、T03、T05、T06、T07、T08

范围：`Services/SystemKeys`、`Services/KeyDirectory`、`Plugins/Shortcuts/Map`，190 处，其中 111 处是照抄系统设置的名称。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 系统快捷键名跟**系统语言**，用 `systemName`。英文照系统里的叫法抄，开发时从系统自带的对照表核对，运行时不读它（快捷键规格决策 10）。对不上的逐条列出。
- `KeySnapshot.swift:217` 判断「系统快捷键」与「前台应用菜单里那一项」是同一件事：系统键的中英两个名字，任一个与菜单标题相同就算。按代码推断，现在英文系统上已经会误报「被系统盖住」，补一条用例。
- `Map/PermissionSection.swift:12、16`、`Map/MapList.swift:105` 的「辅助功能」引用 T06 给的写法，不自己写。
- 查找时系统键也认另一种语言的名字，规则同 T07。
- 列表一行里标题、原因、键帽挤在一起（`MapView.swift:121-135`），英文原因从 97 变 169：标题优先，原因可换到第二行或收进悬停。
- 应用自己作来源名时用产品名 Popdo（`MapList.swift:176`）。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^(SystemKeysTests|KeyDirectoryTests|ShortcutsMapTests)\.'` 通过
- [ ] 新用例：界面英文、系统中文、前台应用菜单是中文「最小化」时，不报「被系统盖住」；三种语言组合各一条
