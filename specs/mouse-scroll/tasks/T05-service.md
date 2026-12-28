# T05 滚动事件服务：拦截、反转、断开

指派：opus　　依赖：T02

背景：这是我们第一个能影响全系统输入的部件。这张卡只做到「改好放行」，不吞任何事件；重点是断得开、不崩、卡死了也不拖住滚轮。做完没有组件用它，用户看不到变化。

范围：

- 要改
  - 新建 `Packages/Toolkit/Sources/Services/ScrollEvents/`、`Packages/Toolkit/Tests/ScrollEventsTests/`、`Packages/Toolkit/Sources/TestSupport/FakeScrollEvents.swift`。
  - `Packages/Toolkit/Package.swift`：服务、库、测试目标，`ToolkitTestSupport` 的依赖。
  - 新建 `App/Composition/ScrollEvents+Registration.swift`，只登记服务；`App/Composition/Plugins.swift` 的列表加一行。`AppTests/Support.swift` 里测试默认装配的那套替身加一份什么都不做的，做法同窗口布局的 `NoDesktop`；`AppTests/FormalValuesTests.swift` 核对它。
  - `Packages/Toolkit/Tests/ContractsTests/`：加一条文本检查，见规格第 1 节。现有的听写插入用着 `postToPid`，要列为允许。
- 不许碰：`Core/PluginRuntime`、`Core/Contracts` 里已有的东西；别的服务。
- 可参照：`Services/LiveCapture`（独占、随 `Owner` 作废收走、账本占用）、`Services/MicrophoneAccess`（同时只许一个）、`Packages/Toolkit/Sources/TestSupport/FakeLiveCapture.swift`。

要点：

- 公开面照规格第 1 节。`glide`、`animate` 现在就在接口里，但收到 `animate: true` 时先按「直通」处理并在注释里写明 T07 接上；能不能投递（规格第 8 节）也留给 T07，这张卡不问；`clear()` 可以是空的。
- 判定次序、改写与读回照第 2 节。样本交给组件判定之前，服务自己处理第 1 至 4 条。
- 系统的三样东西各藏在一个内部协议后面：端口（建、启用、查询、停用、失效，五个分开）、授权答复、当前时刻。替身要能模拟：建不成、建得慢、停用通知、某次调用耗时、查询时已失效，并记下每次调用来自哪个线程。
- 授权答复分两问：有没有授权（与宿主同一个问法）；是不是对全部应用（系统没有这一问时按「是」算）。第二问为否就报 `refused(partial)`，不去建，看护里也一样，见规格第 8 节。
- 当前时刻只有一个来源：休眠时停走的单调时钟。所有时长都从它来，不出现 `Date` 与 `ContinuousClock`。服务听宿主的唤醒事件，醒来后看护的第一次核对只重新起算。
- 建一代、断开、收尾、看护、重开限制**逐条**照第 7 节，次序不能换。两层标志不能合成一个：`cancel()` 置的会话级标志永不清，也不能因为旧的一代已经断开就提前返回。**建拦截器那一步不能持锁**，那时来的 `cancel()` 不等它，也不保证它已停用，见规格第 7 节「建一代」。停用谁都可以做，失效只由滚动线程做，断开时不连着失效。回调上下文的寿命：线程没退出就不释放。
- 滚动线程上的每一件事都进出打点，看护盯的是「有没有一件事超过 250 毫秒」，不只是回调。线程与看护的优先级照第 7 节的表。
- 看护的定时器、滚动线程、运行循环来源都记进 `Ledger`，名字写清楚，「正在运行」页看得懂。
- 回调里不分配大块内存，不取除端口锁以外的锁（端口锁也只在重新启用时取），不写日志，不碰主线程；规则换新用原子换引用或等价做法。状态变化投到主线程再告诉组件。
- 回调计时：单次耗时进一个固定大小的直方图，`slow` 的判断与性能验收都用它。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ScrollEventsTests\.'` 通过，含规格验收「只反转」里点名 `ScrollEventsTests` 的每一条
- [ ] 新用例：`begin` 还没建好时就 `cancel()`，`cancel()` 没有等它就返回，端口随后由建它的线程停用并失效，从没进过盒子，也没加入过运行循环，`finish()` 返回「完成」后存活的端口为 0；看护刚断开旧的一代、新线程正在起时 `cancel()`，之后不再有新的端口进盒子；`Owner` 作废等于 `cancel()`；重复 `cancel()`、重复 `finish()` 无害；第二个会话得到「正在使用」
- [ ] 新用例：授权答复变成没有，下一次看护后已断开、状态 `needsPermission`；答复一直是有但建不成，状态 `refused(blocked)`
- [ ] 新用例：宿主那一问为真、「全部应用」为假时，建拦截器的次数为 0，状态 `refused(partial)`；运行中从全部变成部分，下一次看护后已断开、状态相同；再变回全部后重新开始，状态 `running`
- [ ] 把「断开」里的锁去掉，对撞用例会失败（写进报告，不留在代码里）
- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过。`ReleaseMatrix` 这张卡没有改到插件，脚本不会选它，由主会话单独跑或并到 T06；在别处写一行 `tapCreate`，新的文本检查会失败
- [ ] `apptest.sh <目录> -only-testing:AppTests/登记骨架 -only-testing:AppTests/正式值与替身` 通过，测试宿主里取到的是什么都不做的那份
