# T06 「用 Popdo 处理…」

指派：opus　　依赖：T01、T04、T05

背景：把访达交来的文件接到面板上，动作列表直接展开。照规格第 4、5 节。

范围：

- 要改：`Config/App-Info.plist`、`App/Resources/ServicesMenu.xcstrings`、`App/SelectedTextService/SelectedTextService.swift`、`App/Composition/Translate/Panel+Registration.swift`、`App/ContentIntake/ExternalEntry.swift`；`App/Shell/HostComponent.swift`、`AppDelegate.swift` 只加带文件标签的打开；`App/Shell/Search/SearchPanel.swift`、`SearchModel.swift`；测试 `AppTests/Support.swift`（补 `Shell` 替身）、`SelectedTextServiceTests.swift`、`IntakeTests.swift`、`SearchActionTests.swift`。
- 不许碰：`SearchView.swift` 的行与动作列表画法、`IntakeModel` 列什么、`FileActions.swift`。
- 可参照：`SearchPanel.present(in:)`、`SearchModel.rewrite` 与 `leave()` 对「换上的标签」的处理。

要点：

- 自动展开只在这一行第一次到达时做一次；重查、复核、动作做完回来都不再弹。行还没到用户就按了键或打了字，也不再弹。
- Esc 照规格第 5 节的表。「这次才打开的」要在打开那一刻记下，不能事后推断。
- 文件组件关着时走 `IntakeModel.take`，由它显示，不经过搜索。
- 键盘归还给访达，写法照面板现有的焦点归还。

完成标准：

- [ ] 测试覆盖规格第 5 节 Esc 表每一行、自动展开只一次、收起后打字变成普通搜索、面板正看着拖入内容时换过来、文件组件关着时的退路、选了两个
- [ ] 服务菜单的几条断言改成 8 项
- [ ] `apptest -only-testing:AppTests/系统选词 -only-testing:AppTests/访达交来的文件 -only-testing:AppTests/访达交来的文件夹 -only-testing:AppTests/搜索面板的动作 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/面板里交入` 通过
- [ ] 真窗口截图：图片、普通文件各一张，浅色深色、中英文。只在用户离开电脑时取
