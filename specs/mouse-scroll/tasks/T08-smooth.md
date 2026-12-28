# T08 平滑与长截图保护

指派：opus　　依赖：T07

背景：把平滑真正打开。长截图靠用户自己滚、等画面停稳再拼，平滑的拖尾会让它一直等，所以两件事在同一张卡，不能有「有平滑、没保护」的中间版本。

范围：

- 要改：`Plugins/Mouse/Scroll/`（曲线、判定、首次询问、活动）；`Tests/MouseScrollTests/`；`App/Composition/Mouse/MouseScroll+Registration.swift`（正在长截图吗、开启前询问）；`AppTests/MouseScrollTests.swift`。
- 不许碰：`Services/ScrollEvents`；`Plugins/Capture/Scroll`；`App/Composition/Capture/Scroll+Registration.swift`。
- 可参照：`App/Composition/Windows/Layout+Registration.swift` 里判断采集的那一段与它的变化来源；`LayoutConsent` 的单选询问。

要点：

- 曲线照规格第 3 节的式子，写成不依赖系统的纯值类型。`v` 是剩余距离的变化率，走动时与 `x` 反号。整数像素按累计位置取，差额留账，最后一帧补齐。范围在构造时再夹一次。
- 「一格最少」只给主轴、行位移不为零的那一格，并按与上一格的间隔打折，见第 3 节。间隔用事件自己的时间，不读时钟。
- 判定照第 2 节的次序表。它在滚动线程上跑，只读传进来的样本与随规则一起换的快照，不取锁、不查系统。
- 设置一变就整份换规则，余量清掉。
- 长截图只认 `capture.scroll`，录视频、录动图、截图照常平滑。进行中：反转保留，活动用现有的「长截图结束后继续」；用户没开平滑时不显示这一行。
- 直通的四种原因照第 9 节活动表显示，常驻那一条照旧，菜单仍打勾。
- 首次打开的单选照第 9 节与画板 MouseAsk，只在没问过时出现。T06 时就在用反转的人算已经选过。
- 设置区加「平滑」一行开关，速度与顺滑程度先用默认值，T09 给滑块。
- 小步的行、定点由服务写（T07），曲线只给像素。Shift 不换轴，见第 3 节。
- 「收不到小步」的内置名单现在是空的，只留接口；用例自己放一个标识进去，验证第 8 条只反转、不平滑。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^MouseScrollTests\.'` 通过，含规格验收「平滑」里点名 `MouseScrollTests` 的每一条、次序表逐行一条，以及第 3 节前六帧的 `x`、`v`、像素
- [ ] `apptest.sh <目录> -only-testing:AppTests/鼠标滚动接入` 通过。新用例：长截图开始时余量清掉、结束后恢复平滑；长截图中反转仍在；录视频时照常；首次询问三个选项各落到对应设置，点「取消」不打开；T06 留下的旧数据不出询问、保持只反转
- [ ] 曲线用例的输出里打印 60、120、144 Hz 的总位移与用时，与规格第 3 节的表一致
- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|ReleaseMatrix)\.'` 通过
