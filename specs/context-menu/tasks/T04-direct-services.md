# T04 访达里的四个直达项

指派：opus　　依赖：T03

背景：选中图片或视频，右键一步到编辑、提取文字、钉住、转成动图。照规格第 4 节。

范围：

- 要改：`Config/App-Info.plist`；`App/Resources/ServicesMenu.xcstrings`；`App/SelectedTextService/SelectedTextService.swift`；`App/Composition/Translate/Panel+Registration.swift`（只改处理者的装配）；从 `App/ContentIntake/IntakeModel.swift` 的 `perform` 提出「由文件拼出动作要的输入」共用，行为不变；测试 `AppTests/SelectedTextServiceTests.swift`、`IntakeTests.swift`，新增「访达交来的文件」。
- 不许碰：现有三个服务的 `default` 与方法名、`CommandRouter`、搜索面板。
- 可参照：`searchFolder` 怎么取文件地址、怎么把按编号写的地址换成路径；`FileActions.hand` 怎么交文件与放掉图片。

要点：

- 服务方法是同步的，粘贴板只在这次调用里有效：先在里面把地址取完，再去做慢的事。
- 次序是 数个数 → 问能不能用 → 看文件 → 交。功能关着时文件一眼也不看。
- 读图期间再点一次，两次各做各的；应用退出时没做完的取消。
- 提示走 `center.onFailure`，不另弹窗。

完成标准：

- [ ] 测试覆盖规格第 4 节「说不清的几种」每一行、功能关着时读取次数为 0、读图期间功能关掉、图片在成功与失败时都放掉
- [ ] 「菜单项与处理的方法一一对应」「服务菜单每一项都有中英两份」改成 7 项并通过
- [ ] `apptest -only-testing:AppTests/系统选词 -only-testing:AppTests/访达交来的文件夹 -only-testing:AppTests/访达交来的文件 -only-testing:AppTests/交入后能做什么` 通过
