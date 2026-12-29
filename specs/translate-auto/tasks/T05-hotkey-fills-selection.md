# T05 快捷键打开时带上选中的文字，设置里两个开关
指派：opus　　依赖：T01、T04

背景：把取词接到「文字翻译」的入口上，并给用户开关和缺权限时的提示。规格第 2 节、决策 1、3、8、21。

范围：
- 改：`Plugins/Translate/Panel/PanelComponent.swift`（清单的 `optional`、`permissions`；`perform` 里按来源取词）、`PanelPreferences.swift`（`fillsSelection`、`hidesAccessHint`）、`TranslateDefaultsCard.swift`（两行开关）、`PanelViews.swift`（缺权限的那一行）、`PanelModel.swift`（只加这一行提示要用的状态）、`Localizable.xcstrings`；`Tests/TranslatePanelComponentTests/`、`TranslatePanelTests/PanelManifestTests.swift`。
- 不许碰：`translate.text` 的 `effects`（保持为空）；路由；`App/SelectedTextService/`（服务菜单入口不变）；T04 写好的计时逻辑。
- 新字走 `tr(…)`，跑 `scripts/languages/sync.sh TranslatePanel` 并补英文，译名照用词表。
- 设置卡片与提示行要做出来看一眼：按 `ui-review` 的办法自查一次，不依赖真机权限的部分截图附在汇报里。

完成标准：
- [ ] `make test T=TranslatePanelComponentTests` 通过，覆盖规格验收标准里列的各条
- [ ] `make test T=TranslatePanelTests` 通过
- [ ] `make check` 通过
- [ ] `make build` 成功
