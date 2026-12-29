# T07 快捷键页的「访达右键菜单」

指派：sonnet　　依赖：T06

背景：服务的键只能在系统设置里设，多数人找不到那一处。照规格第 6 节。

范围：

- 要改：`App/ShortcutSettings/ShortcutsPage.swift`，新文件 `App/ShortcutSettings/FinderMenuRow.swift`，装配处；测试 `AppTests/ShortcutTests.swift`。
- 不许碰：`HotkeyCenter`、`SystemKeySource` 的读法、`KeyCapture.swift`。
- 可参照：快捷键页怎么拿系统键查冲突；`SystemKeySettings.services.open()`。

要点：

- 按 `DeclaredService.id` 的规则认自己这一项：应用编号 - `用 Popdo 处理…` - `handleFile`。不按标题认，标题会翻译。
- 测试版与正式版的应用编号不同，编号取自运行中的应用，不写死。
- 键在后台读，读到以前不写「未设置」。

完成标准：

- [ ] 测试（喂虚构的系统键）：设了、没设、读取中三种样子；页内查找「访达」「服务」「处理」找得到；英文下写英文标题
- [ ] `apptest -only-testing:AppTests/<这一行的新套件>` 与 `swift test --filter '^ContractsTests\.'` 通过
