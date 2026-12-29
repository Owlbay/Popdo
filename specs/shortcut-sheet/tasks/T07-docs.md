# T07 同步规格、画板与真机清单

指派：sonnet　　依赖：T04、T05、T06

背景：面板样子和呼出方式变了，旧规格、画板登记和真机清单要跟上，否则会照旧的做、照旧的测。

范围：

- 要改：
  - `specs/shortcut-map/spec.md`：开头写明哪些部分已由本规格取代；规格第 9 节那张表里的每一处加一句指向，决策原文不删，旁边注明取代它的决策。
  - `specs/interface/spec.md` 第 8.1 节：改成指向本规格，只留一句概括。
  - `specs/native-toolkit/spec.md`：组件表「全部快捷键」一行、权限表那一行（用途加上长按 ⌘）、KEY-04。
  - `specs/native-toolkit/design.md`：目标划分加 `CommandHold`；第 6 节「选型与核实结果」补那句例外。
  - `docs/design/run.py`：登记 `f_sheet`；`docs/design/README.md` 文件表加一行；`boards.md` 跑脚本生成。
  - `docs/design/f_keys.py`：去掉已被取代的面板画板（KeysPanel、KeysConflict、KeysFind、KeysLookup、KeysApp、KeysNoPermission、KeysJump、KeysStates 及深色的几张）与 KeysSettings；留下菜单、搜索、「更多」菜单、跳转落点几张。`f_sheet.py` 用到的函数与常量不能删。
  - `docs/status/device-tests.md`：键1–键6 按新界面改写；加「一屏放完」「长按 ⌘ 与误弹」「按住时直接按键」「读菜单耗时」四项；总数跟着改。`feat/about-update` 也改过这个文件，先看它合进来没有，冲突就停下报告。
  - `README.md`、`docs/README.md` 里提到「查快捷键」的一行。
- 不许碰：任何代码。

完成标准：

- [ ] `python3 docs/design/run.py` 没有逐张报出的问题，「超界」为空
- [ ] `python3 docs/design/show.py f_sheet` 七张都是「正常」
- [ ] `grep -c "Sheet" docs/design/boards.md` 不少于 7
- [ ] `grep -rn "shortcut-sheet" specs/shortcut-map/spec.md specs/interface/spec.md specs/native-toolkit/spec.md specs/native-toolkit/design.md` 每个文件至少一处
