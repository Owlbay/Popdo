# K03 当前应用菜单来源

指派：opus　　依赖：无　　状态：已写好

写好的接口：协议 `MenuKeySource` 的 `read(app:within:) async -> MenuReading`（`.loaded([MenuKey], partial:)`、`.needsPermission`、`.unreadable`），正式实现 `SystemMenuKeys()`；单次调用最多等 0.5 秒。`MenuKey` 四样：`title`、`menu`、`combo`、`usesGlobe`。`KeyLayout.swift` 后续由 K05 并到契约。

背景：新面板的「当前应用」一组要列出前台应用菜单里带快捷键的项，并据此判断哪些键被盖住（规格第 5、8、11 节，第 9 节键 3）。读别的应用的菜单要「辅助功能」权限，耗时没有实测过，还会让对方刷新菜单，所以单独一张卡，规则只写在这一处。

范围：

- 要改：新建 `Packages/Toolkit/Sources/Services/MenuKeys/` 与 `Packages/Toolkit/Tests/MenuKeysTests/`。
- 主会话先在 `Package.swift` 加好：`service("MenuKeys")`，产品里加 `"MenuKeys"`，`tests("MenuKeysTests", ["MenuKeys"])`。
- 不许碰：别的目标、应用层。
- 可参照：`Packages/Toolkit/Sources/Services/Selection/` 的目标写法。

要点：

- 一个入口：给进程号和总预算，异步返回三种结果之一：读到了（菜单项列表，另标明是不是只读到一部分）、需要权限、读不了。
- 每个菜单项只留四样：名称、所在的顶层菜单名、键（`KeyCombo`）、带不带地球仪键（`usesGlobe`）。不保留对方的元素引用。
- 没有权限时直接返回「需要权限」。**只查不问**：不调用任何会弹系统授权窗的接口。
- 修饰键换算：菜单项的修饰键位是 1=⇧、2=⌥、4=⌃、8=不带 ⌘、16=地球仪。前四位进 `KeyCombo`，位 16 进 `usesGlobe`（例：位 24 是不带 ⌘ 的 🌐F）。有键码用键码；只有字符时按当前键盘布局反查键码，「?」「{」这类要补上 ⇧；特殊键（回车、删除、方向键、功能键）走符号表。
- 跳过苹果菜单：它的项是系统的，不属于这个应用。
- 只留带快捷键的项，其余当场丢掉。
- 不在主线程上读。单次调用设超时，整次读取不超过总预算（默认值由调用方传，规格暂定 1.5 秒）；超了就停，返回已读到的并标明不完整。支持任务取消。
- 读子菜单会让对方应用刷新菜单，所以：不重试、不轮询、不订阅对方的通知、不缓存。读几次由调用方决定。
- 结果不写日志、不进诊断。诊断只许记数量和耗时。
- 读取藏在一个可替换的口后面。测试用假的菜单树（含很慢的节点、读失败的节点、字符型和键码型的项），**不读真机，不要权限**。真机上的耗时归 K14。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `pkgtest.sh <工作目录> --filter MenuKeysTests` 通过，至少包含：五个修饰键位各一例，其中位 16 的那一例 `usesGlobe` 为真、`KeyCombo` 里没有多出修饰键；「?」类按布局反查并补 ⇧；苹果菜单被跳过；没有键的项不出现；慢节点导致超预算时返回部分结果并标明；任务取消后尽快返回；没有权限返回「需要权限」
- [ ] `pkgtest.sh <工作目录> --filter ContractsTests` 通过（含依赖方向）
- [ ] `grep -rn "AXIsProcessTrustedWithOptions\|NSLog\|print(\|Logger" Packages/Toolkit/Sources/Services/MenuKeys` 没有输出
