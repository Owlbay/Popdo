# T02 面板按模式查，Tab 切换

指派：opus　　依赖：T01

背景：把面板从「选中一个类别」改成「停在一个模式」。这张做完，新默认和 Tab 就生效；模式先画在原来类别条的位置。

范围：

- 要改：`App/Shell/Search/{SearchModel,SearchPanel,SearchView}.swift`；新建 `App/Shell/Search/SearchModes.swift`（模式、偏好、首个模式怎么定）；`App/Composition/Composition.swift` 接线；`App/Shell/HostComponent.swift` 的固定按键；`AppTests` 里的搜索与固定按键测试，新建套件「搜索模式」。
- 不许碰：`Plugins`、`Core/Contracts`、`App/Settings`。
- 参照：偏好的读写照 `App/Shell/Search/WebSource.swift` 的 `WebSearch`，偏好名用 `host.search.modes`。

要点：

- 照规格第 2 至 5 节与第 7 节。现在凡是用「类别为空」表示「刚打开」「全部」「能不能给搜网页」的地方，逐处分清是「全部」还是「首个模式」。
- 不归类的行（算式、网址、交入与粘贴）现在选了类别就被滤掉，在首个模式里要留着。
- 「文件」含文件夹时不分组、不收成 4 条。
- 首个模式是「应用」时，固定的先画，应用清单晚到，默认选中第一个固定的，不被抢走。
- 模式在面板打开时读一次，开着时不变；来源中途被关掉，照「用不了」处理。
- 按键、底栏提示、行尾 › 的悬停、旁白照规格第 4 节。

完成标准：

- [ ] 应用测试 `-only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索分组 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/搜索面板的动作 -only-testing:AppTests/固定按键 -only-testing:AppTests/组件的搜索来源 -only-testing:AppTests/搜索模式` 通过
- [ ] 「搜索模式」里各有测试：新默认；Tab 与 ⇧Tab 绕一圈；文件夹并进与分出；首个模式的四样东西；来源关掉后退到「全部」；进出文件夹后回到原模式；标签让模式答不了时换过去；「全部文件 200+」的两种去处；偏好里有不认识的编号
- [ ] 改到的旧断言在汇报里逐条列出，对应规格哪一节
