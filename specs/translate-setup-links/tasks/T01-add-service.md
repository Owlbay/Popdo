# T01 从翻译页直达添加表单

指派：opus　　依赖：无

背景：这是应用里的那段跳转。跨契约、设置路由、「服务」页和翻译插件，表单又不能丢用户填了一半的内容。

范围：

- 要改：`Core/Contracts/HostPlaces.swift`；`App/PluginCenter/PluginCenterModel.swift`（只加 `SettingsLanding` 的一项）；`App/Shell/System/SettingsReveal.swift`；`App/ProviderSettings/{ProviderSettingsModel,KindPickerSheet,ServicesPage}.swift`；`Plugins/Translate/{API,Model}/AddServiceAccessory.swift`；对应测试。
- 不许碰：`ProviderKind.swift`、`ProviderFormSheet.swift`、`ProviderFormTests.swift`（归 T02）；识字与语音输入的设置；翻译窗。
- 可参照：`.feature(…, argument:)` 怎样从 `SettingsRouter` 走到页面；`ServicesPage.land()`；`ProviderSettingsModel.edit` 不换掉已开着的表单。

要点：

- 五种情况照规格「服务页收到 `adding` 时」那张表，每行一条测试。
- 「服务」页自己的「添加…」列出的类型、默认用途都与现在一样，补一条测试。
- 设置窗还没打开时跳过来，页面刚出现就要弹表单；页面已经开着时也要弹。两种都测。
- 两个 `AddServiceAccessory` 的注释与现有测试写着「没有配置时才有」，一并改。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|TranslateAPITests|TranslateModelTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/服务页` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/设置定位` 通过
