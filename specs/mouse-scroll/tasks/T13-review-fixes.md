# T13 独立复查后的三处修改

指派：opus　　依赖：T11

背景：写完后做了一次独立复查，用户同意照建议改三处（决策 26、30、31）。

范围：

- 要改：`Services/ScrollEvents/`、`Plugins/Mouse/Scroll/MouseScrollComponent.swift`、`Tests/ScrollEventsTests/`、`Tests/MouseScrollTests/`；接口不够时可改 `AppTests/MouseScrollTests.swift`。
- 不许碰：断开次序、看护、宿主的权限代码（`App/Shell/System/PermissionGateway.swift`）、界面文字、服务的公开面。

要点：

- **投递核对用探针**，照规格第 8 节「能不能投递」与第 5 节的七个条件：核对通过之前不吞、不发小步；探针投给自己的进程，有自己的标记，拦截器收到总是吞掉；「不能投递」在宿主报变化而系统仍答「不能」时不变，只准许再核对一次。只开反转、没有想平滑的格时，从不发探针。
- **小步的 175 至 178 写成 0**，照第 4 节；写完再读回标记与六个位移，确认没有被带着改掉。反转的那一格不动它们。
- **授权迟到补看**，照第 8 节：等待可以换成测试用的，用例不真的等 6 秒；这几次等待归组件的 Owner，关掉后账本为空。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(ScrollEventsTests|MouseScrollTests)\.'` 通过，规格「平滑」一组里改过和新加的几条各有用例；旧的核对用例按新规则改，不删覆盖面
- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|ReleaseMatrix)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/鼠标滚动接入` 通过
- [ ] 三处各改坏一次，都有用例失败，改回后通过
