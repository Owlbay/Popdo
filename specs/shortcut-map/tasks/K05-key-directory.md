# K05 快捷键目录：合并、判冲突、反查

指派：opus　　依赖：F01、F03、K02、K03

背景：「这个键归谁、算不算冲突」的规则只能有一份（规格决策 2）。这张卡把 Popdo 自己的键、系统的键、当前应用的菜单键合成一份条目，按规格第 5 节判出冲突与盖住，给出行上的原因，按第 4 节做按键反查（规格第 9 节键 4）。快捷键页和新面板都用它。它是纯逻辑，最值得测。

动手前先把键盘布局收成一处：`SystemKeys`、`MenuKeys` 各有一份 `KeyLayout`，契约的键帽文字里还有第三段。先做掉，目录就不会再添第四份。

分两个提交，各自能单独回退：先「键盘布局收成一处」，再「快捷键目录」。

## 第一步 键盘布局收成一处

范围：

- 新建 `Packages/Toolkit/Sources/Core/Contracts/KeyLayout.swift`；改 `Contracts/KeyCombo+Text.swift` 里私有的 `layoutText`，别的成员不动。契约目录平时只归 F01（框架扩展设计第 6 节），这两个文件由主会话在派卡时放行。
- 删 `Services/SystemKeys/KeyLayout.swift`、`Services/MenuKeys/KeyLayout.swift`；改这两个目标里用到它的地方。
- 测试：两边针对真实布局的用例（`SystemKeysTests` 的「字符换回键码」、`MenuKeysTests` 的「真实布局反查」）移到新建的 `Tests/ContractsTests/KeyLayoutTests.swift`；其余用例只改造假布局的写法，期望值一个都不改。

要点：

- **为什么在契约**：契约的键帽文字自己就要读布局，而契约不能导入本仓库任何目标；服务可以导入契约。放别处只能并掉两份（规格第 9 节末尾）。
- 访问级别一律 `package`，不写 `public`：它不是给组件的契约，`contractVersion` 不动，应用层看不到。
- 一份 `KeyLayout` 管四件事：取当前布局（中文输入法取它背后的拉丁布局）；键码换成字符；字符换回键码与要不要 ⇧；与布局无关的特殊字符表（回车、删除、方向键、功能键那些）。
- 字符反查的次序以 `MenuKeys` 那份为准：先主键区，再其余；同一区里不加 ⇧ 的优先；不分大小写。`SystemKeys` 那份是「小键盘不算」，两种写法在现有用例上结果相同。键盘型号仍可由测试指定。
- 特殊字符表取两份的并集。
- 键帽文字只翻译那一个键，不为它建整张表：一屏有几十个键帽。
- 不属于布局的留在原处：「@~^$#」的写法归 `SystemKeys`，菜单的符号编号表归 `MenuKeys`。
- 行为不变：键帽、菜单、搜索、两个来源的结果都与之前相同。

## 第二步 快捷键目录

范围：

- 要改：新建 `Packages/Toolkit/Sources/Services/KeyDirectory/` 与 `Packages/Toolkit/Tests/KeyDirectoryTests/`。
- 主会话先在 `Package.swift` 加好（与 K09 的目标一次加入，见 [README](README.md)）：`service("KeyDirectory", ["SystemKeys", "MenuKeys"])`，产品里加 `"KeyDirectory"`，`tests("KeyDirectoryTests", ["KeyDirectory", "SystemKeys", "MenuKeys"])`。
- 不许碰：`SystemKeys`、`MenuKeys` 的公开接口（缺什么写进报告）、`Core/Hotkeys`、应用层。
- 可参照：`Packages/Toolkit/Sources/Services/Selection/Selection.swift`（协议加能力钥匙的写法）；规格第 9 节的接口；`SystemKeyReader`（公开的构造器不带参数、测试用的在目标内）；`App/ShortcutSettings/ShortcutModel.swift` 里 `text(for:of:)` 现在怎么写原因，末尾 `matches` 现在怎么拆查找词。

要点：

- 对外就是规格第 9 节那几样，命名可以微调，含义不改。能力钥匙 `.keyDirectory`，编号 `service.keyDirectory`。公开接口里不能露出 `SystemKeys`、`MenuKeys` 的类型：组件只导入 `KeyDirectory`。
- 两个来源经目标内可见的构造器替换：系统是一个返回 `SystemKeyList` 的异步闭包，默认 `SystemKeyReader().read()`；菜单是 `any MenuKeySource`，默认 `SystemMenuKeys()`；预算默认 1.5 秒；打开系统设置也是闭包，默认 `SystemKeySettings`。测试不碰真机。
- 这个目标不能导入 `Hotkeys`（服务层不许导入底座核心）。Popdo 自己的键由宿主喂进来（`OwnKeys`），「重新核对」是一个回调。
- **键一律用 `Keystroke`**，由两个来源的 `combo` 加 `usesGlobe` 合成。只有 `SystemKeyList.reserved` 例外：它是 `Set<KeyCombo>`，没有 `usesGlobe`，合成时地球仪位取否。带地球仪键的与不带的不相等：🌐⌃↓ 不是 ⌃↓ 的主人，🌐F 不盖住 F。Popdo 自己的键地球仪位恒为否。显示文字把地球仪键写在最前（「🌐⌃F」），念「地球仪 Control F」，其余直接用契约的 `displayText`、`spokenText`。
- **查找词解析 `KeyQuery`**，规则照 `ShortcutModel.swift` 末尾现有的 `matches`：
  - `matches(_:)` 给筛选用，没写地球仪键时与现有结果逐例相同（写「⌘S」时 ⌃⌘S 也算）。
  - `stroke` 给反查用，写全了才有：有主键，并且带了修饰键，或主键本身是有名字的键（回车、F5、←）。只写「⌃⌘」不算，单个字母不算。
  - 主键的叫法对得上几个键时：「delete」是 ⌫，「enter」是 ⏎，数字与符号取主键区；「方向键」指四个键，不算写全，按筛选处理。对不上任何键的（「⌘ 截图」）也不算写全。
  - 地球仪键认四种写法：「fn」「globe」「地球仪」「🌐」。
- **来源分七种**（`KeyEntry.Source`）。系统快捷键、服务、全局的 App 快捷键不能并成一种：只有系统快捷键才会让 Popdo 的键成冲突；Popdo 的键与服务或 App 快捷键同键，是对方被盖住。
- **判定照规格第 5 节的两张表，一行一个分支，不多不少。** 占用者是谁由这里比对出来：
  - 「与自己的另一个动作同键」快捷键中心不给，它只说「被占用」。要比对喂进来的全部绑定。
  - 「不合规」（`.reserved`）先查固定按键，再查有名称的系统快捷键，再查没有名称的保留键，都对不上写「组合键不可用」。第一步还没有系统数据时，除固定按键外先写「系统快捷键在用」。
  - 「系统拒绝」写「系统不接受」，不是「已被占用」。
  - 生效的键与没有名称的保留键同键，只写「系统可能在用」，不计冲突。
  - 撤下有三种说法：功能没开启、需要某功能、缺少它需要的功能。别的撤下原因（`OwnKey.State.idle`，含按组件整体暂停）照常列出，`trouble` 记作 `.idle`，`reason(for:)` 给 nil，不计冲突。不能让 `trouble` 为空：面板靠它把键帽画成半透明，为空就和「生效、正常」分不开了。
  - 第二张表里「已启用的系统快捷键」只指有名称的。没有名称的保留键不给任何一行写「被系统盖住」。
  - 当前应用的菜单项与系统快捷键名称相同（去掉首尾空白后一字不差）、键也相同（连地球仪键一起比）时，不写「被系统盖住」，`trouble` 为空（决策 31）。只对菜单项这一类放开；服务、App 快捷键、固定按键不看名称。
- 行上的原因由这里给（`reason(for:)`），一字不差照表里那一列。快捷键页和面板拿到的是同一句。能确认占用者才给名称（KEY-02）。
- 反查返回全部归属，次序照规格第 4 节：系统快捷键（没有名称的保留键接在它们后面），Popdo 的全局键，当前应用的菜单键与全局的 App 快捷键（同一层），服务；固定按键在最后，不算盖住。`isCovered` 为真 = 排在前面的归属里至少有一个真的会先收到这个键。下面三种照列，但不算：与这个菜单项同名同键的系统快捷键（决策 31，只对这一行不算）；没有名称的保留键（决策 23，是否真的拦键没有验证）；没在生效的 Popdo 全局键（没注册上、撤下）。
- **分三步**（规格第 13 节时序图）：
  1. `ownSnapshot()`：同步，只用喂进来的内存数据。不读系统，不调用「重新核对」。
  2. `addingSystem(to:)`：先在后台读 `SystemKeys`，再回主线程调用一次「重新核对」并重取自己的状态，然后并入、判出冲突。次序不能反：核对时快捷键中心要在主线程读一次保留键，首次要几十毫秒，先在后台读过一遍，后一次就只要约 2 毫秒。
  3. `adding(app:named:to:)`：可取消、可能不完整。`pid` 是本应用自己时不读，原样返回。
- `refreshingOwn(in:)` 给快捷键页用：页面开着时用户改了键，要重判，但不该再读一遍系统。
- 后一步只在前一步上**增加**条目或把原因写得更具体，不改条目的编号（面板靠编号让选中行不跳）。编号带上来源：系统项用系统给的编号，服务与 App 快捷键用来源里的 `id`；应用菜单项没有编号，用菜单名、标题与键拼，重复的补序号。
- `openSystemSettings(for:)`：服务那一类开「服务」，其余开「快捷键」。
- 不存任何东西。快照是值，调用方丢掉就没了。

完成标准（「通过」的定义与脚本见 [README](README.md)）：

第一步：

- [ ] `grep -rln "UCKeyTranslate" Packages/Toolkit/Sources App` 只有 `Packages/Toolkit/Sources/Core/Contracts/KeyLayout.swift`
- [ ] `pkgtest.sh <工作目录> --filter ContractsTests` 通过，新增：美式、法语、日式键盘的反查（原来两边的例子都在）；特殊字符表两边原有的字符各一例；键帽文字原有的例子不变
- [ ] `pkgtest.sh <工作目录> --filter SystemKeysTests`、`--filter MenuKeysTests` 通过，期望值与之前相同
- [ ] `apptest.sh <工作目录> -only-testing:AppTests/搜索规则` 编译并通过

第二步：

- [ ] `pkgtest.sh <工作目录> --filter KeyDirectoryTests` 通过。测试数据全部虚构，至少包含：
  - 🌐⌃↓ 与 ⌃↓ 不相等，🌐F 与 F 不相等；🌐⌃F 显示成「🌐⌃F」；「fn f」「globe f」「地球仪 f」「🌐F」都认作 🌐F，且不认作 F
  - 「cmd f」是 ⌘F，「cmd f5」是 ⌘F5；「ctrl d」是 ⌃D，「ctrl delete」是 ⌃⌫；「⌃⌘」「f」「⌘ 截图」「方向键」都不算写全；写「⌘S」时 `stroke` 与 ⌃⌘S 不相等，而 `matches` 认 ⌃⌘S
  - 规格第 5 节第一张表 1–13 行各一例，逐例核对级别、原因的原文、对方是谁；`.idle` 一例：照常列出、`trouble` 是 `.idle`（与「生效、正常」的条目不相等）、没有原因、不计冲突
  - 第二张表 5 行各一例，其中 Popdo 的全局键与某个服务同键、与某个全局的 App 快捷键同键各一例：Popdo 这一行正常，对方写「被……盖住」，冲突数为 0
  - Popdo 的固定按键与已启用的系统快捷键同键：固定按键这一行写「被系统盖住」
  - 「不报的」8 条各一例
  - 同名同键：系统与菜单都叫「最小化」、都是 ⌘M，菜单项没有原因，反查时两行都在、都不变灰；名称不同、键相同的写「被系统盖住」；名称相同、只差地球仪键的是两个键，互不相干；另有同键的 Popdo 全局键已生效时，同名的菜单项照样算被它盖住
  - 地球仪键：🌐⌃↓ 与 ⌃↓ 的系统项同时存在，Popdo 的 ⌃↓ 只与后者成冲突；应用菜单的 🌐F 不被 Popdo 的 F 类键盖住；反查 ⌃↓ 不返回 🌐⌃↓ 的主人
  - 反查次序一例，App 快捷键与应用菜单键排在同一层、都在 Popdo 之后
  - 反查里谁算盖住：已生效的 ⌃⌘S 与没有名称的保留键同键，两行都在，Popdo 那一行 `isCovered` 为假、原因是「系统可能在用」；再加一个同键的应用菜单项，它因为 Popdo 那一行算盖住；把 Popdo 的键换成没注册上，菜单项就不算盖住；只有保留键与菜单项同键时，菜单项的 `trouble` 为空、不算盖住
  - `ownSnapshot()`、`refreshingOwn(in:)` 不调用系统读取、不调用「重新核对」；`addingSystem` 恰好调用一次「重新核对」，并且在读完系统之后
  - 第二步之后，第一步里已有的条目编号都还在
  - 「菜单只读到一部分」「没有权限」「读不了」「前台是自己」各一例
- [ ] `pkgtest.sh <工作目录> --filter ContractsTests` 通过（含依赖方向与用词）
- [ ] `grep -rnE '"[^"]*(没有冲突|一切正常|全部正常|未被占用)[^"]*"' Packages/Toolkit/Sources/Services/KeyDirectory` 没有输出
