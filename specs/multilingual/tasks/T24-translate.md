# T24 翻译

指派：opus　　依赖：T07、T23

范围：`Plugins/Translate` 全部目录（含新接的四家），合入前数过 137 处，合入后重数。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- `PanelCopy.swift:47-91` 是名字加谓语拼的，整份改成每种情形一整句，去掉写死的 `en_US`。
- 厂商署名用厂商给的英文原文，不自译，写明来源；找不到官方英文的保留原文，列进报告。
- 指令固定中文（`ModelEngine.swift:107`），注明「不译：发给模型」。确认框里照实显示它。
- 语言菜单的次序跟界面语言排。
- 清单里的名称与别名用 `name`、`synonyms`，补上英文搜索（T07 只做了插件头，没做这几个动作）。
- 附属卡宽 318（`Panel/RegionCard.swift:146`），底部按钮加署名，看拉长版。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^(TranslateCommonTests|TranslatePanelTests|TranslateSystemTests|TranslateModelTests|TranslateAPITests|TranslateDeepLTests|TranslateYoudaoTests)\.'` 与新接四家的目标通过
- [ ] 界面切成英文后，发出去的请求正文与中文界面时逐字节相同
