# F12 选区附属卡

归属：框架　　指派：opus　　依赖：F01、F03

照哪些画板：LangRegionOcr、LangRegionTrans

另注：只为补卡「选区内识字与翻译结果」服务，不挡别的卡。组件自己开的选区仍用现有的 `SelectionSession.attach`。包测试用 `FakeSelection`，不显示选区层。

背景：从截图工具栏点「识字」「翻译」后，结果要留在选区里：卡在的时候选区不收场、按钮点亮、回车归卡的主按钮，改选或换工具时卡撤掉（[框架扩展设计](../design/framework.md) E11）。

范围：`Sources/Services/Selection/SelectionAccessory.swift`（新）与选区层的相应改动（`SelectionSession` 新增 `version`，`ActiveSelection` 实现它）、`Sources/Plugins/Capture/Shot/` 里工具栏的交接处、`Sources/TestSupport/FakeSelection.swift` 的增补、`App/Composition/Selection+Registration.swift` 里登记 `.selectionAccessory` 的一行及相应测试。声明照[框架扩展设计](../design/framework.md)附录 B。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：CAP-05、XFR-02、XFR-05、OCR-01、TRN-01。

完成标准（[功能需求文档](../spec.md) A06 A16）

- [ ] 每次选区一个内容来源：`SelectionSession.version` 在改选后过期、选区关闭后关闭。从选区工具栏交接给 `staysInSelection` 的动作时带上这个版本，截图组件不收场；对方 `attach` 之后那个按钮点亮，卡撤掉后熄灭；没有这个字段的动作行为不变（交接仍不带版本）。
- [ ] 目录里凡是 `staysInSelection` 的动作都 `followsSource`：一条遍历 `Catalog` 的测试，不满足即失败。
- [ ] 卡在的时候回车触发卡的主按钮而不是截图的确认；Esc 先撤卡，再按才关选区。
- [ ] 改选、换工具、选区关闭、锁屏、断屏时 `ended` 发出且卡已撤；接收方组件停用时卡自动撤掉（服务订阅 `owner.onRevoke`，测试里接收方故意不 `detach`）。
- [ ] `stepAside()` 期间选区层让开、确认框可点，恢复后选区与卡都在原处；`closeSelection()` 后截图组件按取消收场、账上为零。
- [ ] `attach` 只认当前选区发起的调用：不是从选区工具栏来的、没带版本、版本与当前选区不同源、版本已过期，都抛 `.stale`，屏上不留东西。两条专门的测试：旧选区发起的调用在它关闭、新选区开着之后才 `attach`，抛 `.stale`，新选区上没有卡；同一个选区改选之后才 `attach`，抛 `.stale`。
- [ ] `.selectionAccessory` 登记后，清单里声明了它的组件领得到，没声明的领不到。
- [ ] 截图现有的选区与流程测试不改而通过。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
