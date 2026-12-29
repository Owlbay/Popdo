# T06 关于页

指派：sonnet　　依赖：T02、T04

背景：用户看版本、检查更新的地方。

范围：新建 `App/Settings/About/`；改 `App/Settings/General/GeneralPage.swift`（去掉版本号）、`App/Composition/Composition.swift`（登记一页）、对应测试与 `AppWords` 翻译表。写法照 `App/Settings/PermissionsData/`。

做什么：规格第 1、7 节，照画板。每种状态由模型给，页面不判断。旁白读得出状态变化与进度；键盘走得到每个按钮。

完成标准：
- [ ] 覆盖验收 A6
- [ ] 「通用」页不再有版本号，搜设置能找到「关于」「版本」「更新」
- [ ] `ContractsTests` 通过
