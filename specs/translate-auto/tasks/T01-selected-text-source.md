# T01 取词服务与两个新契约
指派：opus　　依赖：无

背景：整件事的地基。宿主提供「读前台应用里选中的文字」和「剪贴板正被借用」两个能力，T02、T05 只认契约。规格第 1 节、决策 2、4 至 9、20。

开工前：按开放问题 3 查 nspasteboard.org 原文，确认有没有专给「还原」用的标记类型；有就在还原时加，没有就不加任何标记。查到的结论写进规格的开放问题 3。

范围：
- 改：`Packages/Toolkit/Sources/Core/Contracts/HostServices.swift`（只增 `SelectedTextSource`、`ClipboardBorrow` 与两个能力）；`App/Shell/System/` 新增实现；`App/Composition/Composition.swift` 登记；`Packages/Toolkit/Sources/TestSupport/` 加两个替身；`AppTests/` 新增套件「取词测试」。
- 不许碰：`Packages/Toolkit/Sources/Plugins/` 下任何文件；`SystemClipboard` 的现有行为；路由。
- 参照：`Plugins/Speech/Insert/TextTargetProbe.swift`（后台读辅助功能、0.25 秒耐心、私有事件源发按键、安全输入判断），只照写法，不导入、不搬动。
- 辅助功能、发按键、粘贴板、时钟都做成可替换的；测试用带名字的私有粘贴板，不发真按键。

完成标准：
- [ ] `make app-test S=取词测试` 通过且测试数不为 0，覆盖规格验收标准里列的各条
- [ ] `make check` 通过
- [ ] `make build` 成功
