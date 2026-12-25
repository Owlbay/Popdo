# T07 表单说明与译文出处

指派：opus　　依赖：T01、T02

背景：两处都与具体厂商无关：表单照 `ProviderKind` 画，面板照 `RouteInfo` 画，以后再加服务不用改界面。

范围：

- 要改：`App/ProviderSettings/ProviderFormSheet.swift`（说明、「去申请」、「免责声明」）；`Plugins/Translate/Panel/{PanelModel,PanelViews,PanelLayout,RegionCard,RegionFlow}.swift`（出处）；对应测试。
- 不许碰：四家厂商的目标、公共出口、贴图。
- 照画板：T02 出的几格。

要点：

- 没有 `note`、`signUp` 的类型，表单与现在一模一样。
- 出处的 `mustStay` 为真时没有「钉住」，换成别的服务就回来。
- 出处跟着译文走：正在等、出错、没有译文时不显示；流式翻译（模型）没有出处，不留空位。
- 出处算进面板高度，长译文滚动时它不跟着滚走。
- 复制译文不带出处。对调语言后那段字成了原文，不再显示出处；改了原文、旧译文划着线时照旧显示。各一条测试。
- 「说清原因」的错误照它带的按钮画：「服务设置…」或「换服务」。
- 图读不到时退回文字，不留空框。
- 链接只在用户点了才打开浏览器。选区卡里点出处，与「服务设置…」一样先转进窗口、收起选区，再打开网页，否则浏览器被选区层盖住。补一条测试。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过（用词、颜色、按钮名称）
- [ ] `pkgtest.sh <目录> --filter '^(TranslatePanelTests|TranslatePanelComponentTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/服务表单` 通过
- [ ] 与画板逐格对过，浅色、深色都看
