# T02 长按 ⌘ 的监听服务

指派：opus　　依赖：无

背景：长按 ⌘ 呼出整表（规格第 8 节）。监听只有底座这一处，组件只收到「开始」「结束」。这张卡做服务与登记，还没有谁用它，所以装上也不监听。

范围：

- 要改：新建 `Packages/Toolkit/Sources/Services/CommandHold/`、`Packages/Toolkit/Tests/CommandHoldTests/`；`Packages/Toolkit/Package.swift` 加产品、目标、测试目标；新建 `App/Composition/CommandHold+Registration.swift` 并登记能力 `.commandHold`；`Tests/ContractsTests/DependencyTests.swift` 加一条检查。
- 不许碰：`Plugins/`、`Services/ScrollEvents`、`Core/Hotkeys`。
- 可参照：`Services/ScrollEvents` 与 `App/Composition/ScrollEvents+Registration.swift`（有人用才工作、跟着授权变化的服务）；`Plugins/Windows/Layout/System/PointerEvents.swift`（全局监听藏在可替换的协议后面）。

要点：

- 系统的三样都藏在可替换的读取口后面：装修饰键监听、现在按着哪些修饰键、距上次按键／点按／滚动多久。时钟也可替换，测试不真等。
- 监听的掩码只有 `.flagsChanged`。不许收 `.keyDown`、`.keyUp`，不许用 `CGEventTap`。
- 状态照规格第 8 节的图，一条线一个测试。开始与结束一定成对：撤销最后一个订阅、锁屏、休眠、权限被收回时，正在显示的都要补一个结束。
- 定时器只有两个：计时的 0.8 秒（只在 ⌘ 按着时有），显示期间每 0.5 秒核对一次。别的时候没有。
- 0.8 与 0.5 各是一个有名字的常数。
- 没有权限时不装监听，跟着宿主那一份授权变化信号，给了就装。
- `DependencyTests`：`addGlobalMonitorForEvents` 只许出现在本服务、`Windows/Layout/System/PointerEvents.swift`、`App/ContentIntake/PanelDismissal.swift`；本服务那个文件里不出现 `keyDown`、`keyUp`、`tapCreate`。照现有「系统事件只许出现在滚动事件服务里」的写法，也要防目录写错时空跑。

完成标准：

- [ ] `swift test --package-path Packages/Toolkit --filter CommandHoldTests` 通过，包含规格验收标准里这一项写的各条
- [ ] `swift test --package-path Packages/Toolkit --filter ContractsTests` 通过
- [ ] `xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' build` 成功
