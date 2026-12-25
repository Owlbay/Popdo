# E13 打错字也找得到应用

指派：opus　　依赖：E01、E11、E12

背景：`wecaht` 找不到 WeChat。

范围：

- 要改：`Plugins/Search/Apps/{AppCatalog,AppsComponent}.swift`；`App/Shell/Search/SearchModel.swift` 只加「可能是」一组；对应测试。
- 不许碰：`Files`、`Index`、`Core/Contracts`。
- 画板：SearchExtraStates 的「打错了」。

要点：

- 照规格第 5 节的字数与处数。比全名、每个单词、拼音全拼，以及它们同样长的开头。缩写与别名不容错，太短。
- 只在应用自己没有正常命中时才算，结果填 `isGuess`，至多 3 个，按差几处、再按常用排。
- 面板在命令与应用有正常命中时不画它们；画的时候放在所有组后面。
- 全部来源答完、别的都没有时，才默认选中第一个猜的，免得回车太快开错应用。
- 有猜的，就不写「没有结果」。
- 选中「应用」一类时同样有。选「文件」「文件夹」「命令」时没有。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchAppsTests|ContractsTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索分组` 通过
- [ ] 300 个应用时算一次 ≤ 5 ms
- [ ] 三个字母的词不容错；文件晚到时，已选中的不变
