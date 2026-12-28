# T02 申请与查看密钥的链接

指派：sonnet　　依赖：无

背景：这是到浏览器的那段跳转。表单照 `ProviderKind` 画，不为某个厂商另写。

范围：

- 要改：`Services/Providers/ProviderKind.swift`；`App/ProviderSettings/ProviderFormSheet.swift` 的 `KindNote`；App 的翻译表（「查看密钥」，用 `scripts/languages/sync.sh App` 并进去）；`ProvidersTests/ProviderTests.swift`、`AppTests/ProviderFormTests.swift`。
- 不许碰：T01 列的文件；各家厂商的适配器；表单说明的文字。
- 可参照：`signUp` 从 `ProviderKind` 到 `KindNote` 的写法与测试「说明与去申请都在_点了才打开网页」。

要点：

- 网址逐字照规格的表。写之前打开一遍，打不开的写 `nil` 并报告，不留死链接，也不自己换一个。
- `linksWidth` 要算上新链接，否则最后一行会压到字。
- 有道没有 `note`，走的是只有链接的那一支。
- 没有 `signUp` 和 `keys` 的类型，表单与现在一模一样。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|ProvidersTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/服务表单` 通过
- [ ] 谷歌、有道的表单中英文各出一张图，链接不重叠、不截断
