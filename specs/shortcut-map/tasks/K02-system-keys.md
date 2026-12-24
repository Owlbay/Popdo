# K02 系统快捷键来源

指派：opus　　依赖：无　　状态：已写好

写好的接口：`SystemKeyReader().read() async -> SystemKeyList`（`shortcuts`、`reserved`、`services`、`appShortcuts`），`SystemKeySettings.shortcuts`、`.services` 的 `open()`。测试用的读取口 `SystemKeySource` 只在目标内可见。两处后续改动不在本卡：`KeyLayout.swift` 由 K05 并到契约，地址是否有效由 K14 核对。

背景：现在底座只有一个「系统保留键」的集合，没有名称，所以快捷键页只能说「系统快捷键在用」，说不出是哪一项。这张卡做一个只读的来源，给出系统设置「键盘快捷键」里各项的名称、分类、键和是否启用（规格第 9 节键 2、第 10 节）。快捷键页（KEY-02）和新面板都从它取。

范围：

- 要改：新建 `Packages/Toolkit/Sources/Services/SystemKeys/` 与 `Packages/Toolkit/Tests/SystemKeysTests/`。
- 主会话先在 `Package.swift` 加好：`service("SystemKeys")`，产品里加 `"SystemKeys"`，`tests("SystemKeysTests", ["SystemKeys", "Hotkeys"])`。
- 不许碰：`Core/Hotkeys`（只在测试里拿它的换算结果来对照）、`Core/Contracts`（`KeyCombo` 不加位）、应用层。
- 可参照：`Packages/Toolkit/Sources/Core/Hotkeys/CarbonHotkeys.swift` 里读系统保留键并换算成 `KeyCombo` 的写法（`combos(in:)`，地球仪键、方向键有特殊规则）。

要点：

- 给出四样东西，**分成四类，不混在一起**（它们的优先级不同，规格第 4、5 节）：
  1. **有名称的系统快捷键**：编号、名称、分类（系统设置左栏的那一组）、键、是否启用。
  2. **没有名称的保留键**：只有键。
  3. **服务**：各应用声明的服务及其键，叠加用户在系统设置里的改动。
  4. **全局的 App 快捷键**：用户为「所有应用」加的菜单标题和键。只读全局域，**不读各应用自己的域和沙盒容器**。
- 除没有名称的保留键外，每个键是「`KeyCombo` 加一个 `usesGlobe`」；保留键只有 `KeyCombo`，都不带地球仪键。带地球仪位的键由快捷键目录（K05）合成。
- **地球仪键**（规格第 10 节）。系统设置里的窗口平铺、填充、居中、快速备忘录都带它，丢掉这一位会把 🌐⌃F 写成 ⌃F，还会把 🌐⌃↓ 配成 ⌃↓ 的主人。
  - 字母、数字这类键：数据里有 fn 位就是带。
  - 方向键、功能键、翻页键：数据里总带 fn 位，分不出。带不带看内置名称表里这个编号的默认值（表里要为每个编号记这一位）。核对「启用没有」时这类键不比 fn 位。
  - 带地球仪键的项**照常列出**，不跳过。
  - 没有名称的保留键：换算规则与 `CarbonHotkeys.combos(in:)` 完全相同，结果是不带地球仪位的 `KeyCombo` 集合。
- 名称表随产品内置（编号 → 名称、分类、默认键、默认带不带地球仪键），覆盖系统设置里看得到的那些编号。运行时不读系统的私有文件（规格决策 10）。
- 键怎么算：内置默认值，被用户偏好里的改动覆盖，再和系统当前启用的键对一遍；对得上才算启用并列出，系统那边有而名单对不上的归到「没有名称的保留键」。
- 读系统的三处（启用的键、用户偏好、服务与 App 快捷键）都藏在一个可替换的读取口后面。测试只喂虚构数据，**不读真机**。
- 另给一个「打开系统设置键盘快捷键面板」的入口，地址集中写在这一处。地址没有验证过（规格「没有验证的事」），留给 K14。
- 不缓存到盘，不写日志。每次调用现读，调用方决定什么时候读。
- 首次读系统启用的键加扫服务要 45–60 ms。读取的入口是异步的，**不在主线程上读**；不提供同步的读取入口。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `pkgtest.sh <工作目录> --filter SystemKeysTests` 通过，至少包含：默认值被偏好覆盖；偏好里关掉的项不出现；系统那边有、名单里没有的归为没有名称；服务的键被用户改动覆盖；App 快捷键的「@~^$」写法换算正确；服务、App 快捷键各自成类，不出现在系统快捷键里；字母键带 fn 位的项 `usesGlobe` 为真并被列出（例：🌐⌃F）；同一个方向键上带与不带地球仪键的两项（例：🌐⌃↓ 与 ⌃↓）各自列出、名称不混；没有名称的保留键与 `CarbonHotkeys.combos(in:)` 对同一批样例相等
- [ ] `pkgtest.sh <工作目录> --filter ContractsTests` 通过（含依赖方向）
- [ ] `grep -rn "NSLog\|print(\|Logger" Packages/Toolkit/Sources/Services/SystemKeys` 没有输出
