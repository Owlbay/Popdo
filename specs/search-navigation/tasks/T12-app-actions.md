# T12 应用的分类与操作

指派：sonnet　　依赖：T11

背景：应用现在只有打开、显示、复制路径、别名四项。

范围：

- 要改：`Plugins/Search/Apps/{AppsComponent,AppCatalog,AppLauncher}.swift`；`App/Composition/Search/Apps+Registration.swift`；`SearchAppsTests`、`SearchFlowTests`、`AppTests/SearchPluginTests.swift` 与 `AppTests/WholeBench.swift`（后三处有 `Workspace` 的替身）。
- 不许碰：`Files`、`Index`、`Common`、面板、`Core/Contracts`。

要点：

- 照规格第 4 节「应用」一表。「应用」类别空输入时列全部，按名称排。
- 每一行给 `verify` 与 `dragFile`；`verify` 用现有的复核，动作里原来那次去掉。
- 正在运行的行尾有圆点，旁白念「正在运行」。
- 同一应用开着几份时，只作用于所选路径那一份。
- 退出返回成功只表示请求送出了，要等它真的退出；它在问要不要保存时，不算失败。
- 强制退出要再确认一次。访达与 Popdo 自己不给这几项。
- 没有结果时给「添加应用文件夹…」。
- 每次给出截断之前的条数，填进 `counts`；选中「应用」一类时不设 20 条的上限，「全部」里照旧只画 4 条。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchAppsTests|SearchFlowTests|ContractsTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索接进应用` 通过
- [ ] 退出、隐藏用替身测，不动用户正在用的应用
