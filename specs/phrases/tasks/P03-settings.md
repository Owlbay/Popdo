# P03 设置页与表单

指派：sonnet　　依赖：P02

背景：新建、修改、删除都在这里。做完还没登记。

范围：

- 新建：`Plugins/Phrases/List/Settings/{PhrasesSection,PhraseSheet,PhrasesSettingsModel}.swift`；测试放 `PhrasesListTests`。
- 要改：`PhrasesComponent.swift` 只加设置页要调用的读写方法；`Localizable.xcstrings`。
- 不许碰：`App`、`Core`、`Shared/Look`、别的插件。
- 参照：`Plugins/Search/Apps/Settings`（列表、`takeArgument()`、`liveInstance()`）；表单用 `Look` 的 `FormSheet`、`FieldRow`、`FieldFailure`；卡片用 `CardGroup`、`CardGroupAddButton`；询问用 `SettingsContext.prompts`。

要点：

- 照规格第 4 节，每一句文字照抄。
- 写入一律经组件实例：没有实例时先 `context.perform("phrases.list.prepare")`。关着时自己只读一次，不写。
- 模型与视图分开，测试只测模型，不建窗口。
- 图标按钮要有名称；行能用键盘选、能用回车打开。

完成标准：

- [ ] `cd Packages/Toolkit && swift test --filter '^(PhrasesListTests|ContractsTests|LookTests)\.'` 通过
- [ ] 各有测试：新建、编辑、删除前先问；空白不能存；超出时那句与不截断；改过才问「不保存」；没存成时字还在；`new`、`edit:<编号>`、编号找不到、表单开着且改过时又跳来；关着时只读；读不出来时的两个按钮
- [ ] 离屏出图：有内容、空、关着、读不出来、表单，浅色深色各一次
