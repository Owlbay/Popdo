# T09 设置页与排除名单

指派：sonnet　　依赖：T04、T08

背景：把两行开关换成完整的一页。

范围：

- 要改：`Plugins/Mouse/Scroll/Settings/`；`Tests/MouseScrollTests/`（含 `ThemeTests.swift`）；`App/Composition/Mouse/MouseScroll+Registration.swift` 的设置区登记；`AppTests/MouseScrollTests.swift`。
- 不许碰：`Shared/Look`（部件不够用就写进报告）；曲线、判定与服务。
- 可参照：`Plugins/Windows/Layout/Settings/` 的 `ExcludedTab.swift`（选应用、移除、按标识排除）、`LayoutSettingsModel.swift`（改设置后发 `sync`）、`Tests/WindowsLayoutTests/ThemeTests.swift`。
- 照画板：MouseSet、MouseSetPlainOff，以及 MouseSetIssue 里已有状态的几种，含「平滑停了」的两种（「连续两次没有正常退出」与同类提示留给 T10）。

要点：

- 内容、次序与文字以画板为准，规格第 10 节是底稿。页顶那一行同时只有一行，先后与样子照第 10 节：要处理的用警告条，「已暂停」「两项都关」用普通的一行。
- 滑块两端是「慢 / 快」「干脆 / 柔和」，默认位置只画一道短线，不加字。「触控板不变」与「反转方向」同一行。
- 「调整鼠标滚动」一行在滑块那张卡下面，键帽自己摆；设置区登记的 `actions` 里保留这个动作。
- 「添加应用」是名单的最后一行，名单空着时也在；移除是一个减号，悬停提示与旁白念「移除「某应用」」。
- 功能总开关关着时照现有功能页的通用写法，不另做。
- 拖滑块时边拖边生效，但写盘在松手时做一次。
- 停在默认位置附近吸过去；用键盘左右键调时每次一小步，不吸。
- 排除按 bundle ID；没有的按路径。同一个应用加两次只有一行。应用被删掉后那一行仍在，图标用通用的，可以移除。Dock 与 Popdo 自己不能加。
- 名单里正在走的余量：加进名单的那一刻清掉。
- 旁白念名称与数值，见第 10 节。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^MouseScrollTests\.'` 通过。新用例：速度与时长的坏值逐种读出来是范围内的数；拖动过程中写盘次数为 1；排除后那个应用的裁决是原样放行；从菜单暂停后页顶出现「已暂停」与「继续」，点了恢复，两个开关始终没变；两项都关时页顶写明滚轮保持原样；页面在浅色、深色与全部主题下 `themeFaults` 为空
- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过（用词）
- [ ] 离屏渲染的页面与画板逐张对过，差别写进报告
- [ ] `apptest.sh <目录> -only-testing:AppTests/各主题出图`：通过，或退出码 75 并写明待补
