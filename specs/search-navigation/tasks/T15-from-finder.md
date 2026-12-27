# T15 从访达过来

指派：opus　　依赖：T14

背景：人已经在访达里看着某个文件夹，不该再从头找一遍它。

范围：

- 要改：`App/ContentIntake/{IntakeItem,IntakeProbe,IntakeModel,ExternalEntry}.swift`；`App/SelectedTextService/SelectedTextService.swift`（系统服务全应用只有一个处理者，新方法加在它上面）；`App/Shell/Search/SearchPanel.swift`、`App/Shell/HostComponent.swift`、`App/Shell/AppDelegate.swift` 只加「带着标签打开搜索」；`Config/App-Info.plist`（服务菜单）；测试 `AppTests/Support.swift`（只补 `Shell` 的替身）、`IntakeTests.swift`、`SelectedTextServiceTests.swift`。
- 不许碰：面板的浏览逻辑、`Core/Contracts`、`Permission`。

要点：

- 照规格第 8 节。两个入口都把文件夹路径交给文件来源的 `liftSearch` 换成标签，应用层不自己拼。
- 文件功能没开时，两个入口都不出现，或说明要先开启，照现有「功能未开启」的做法。
- 保留无参数的 `openSearch()`，另加一个带标签的。
- 服务菜单只接文件夹；选了几个只用第一个，并说明。
- 不请求控制访达，不加新授权。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/交入的内容怎么认 -only-testing:AppTests/交入后能做什么 -only-testing:AppTests/面板里交入` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/系统选词` 通过；写死「只有两个服务、只收文字」的断言改成三个
- [ ] 真服务菜单一项写进待验清单
