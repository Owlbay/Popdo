# K11 按键查找

指派：opus　　依赖：K06、K10

背景：对应开放问题 3。用户不知道怎么打「⌃」时，最自然的做法是直接按一下那个组合键（规格第 4 节）。难点是「一下」自己的全局键：不先撤下来，按下去会直接触发那个动作。所以要一个宿主能力（F9），再在面板里加按钮。用户否掉开放问题 3 时，这张卡不做，清单里也就没有这个能力。

范围：

- 要改
  - `Packages/Toolkit/Sources/Core/Contracts/HostServices.swift`：末尾新增「暂停自己的全局键」的协议和能力钥匙 `host.keyPause`。领到一个占用，结束即恢复。
  - 新建 `App/Shell/System/KeyPause.swift`：用快捷键中心现有的「正在录入」开关实现；设置里的录入框也在用这个开关，两边要按占用计数，一边结束不能把另一边的也放开。
  - `Packages/Toolkit/Sources/Plugins/Shortcuts/Map/`：**组件清单的 `optional` 加上 `host.keyPause`**（K09 没有加，那时钥匙还不存在）；输入行右端的按钮、录入状态、把收到的键显示成键块并反查。
  - `Packages/Toolkit/Tests/ShortcutsMapTests/` 里补用例；新建 `AppTests/KeyPauseTests.swift`，套件名「暂停全局键」，**不带** `.ownsScreen`，只测占用计数。
- 主会话加：`App/Composition/Composition.swift` 里登记 `host.keyPause` 的那一行。
- 不许碰：`HotkeyCenter.swift`（只用它已经公开的开关）、`App/ShortcutSettings/KeyCapture.swift` 的行为。
- 可参照：`App/ShortcutSettings/ShortcutModel.swift` 里 `recorder.onRecording` 那一段。
- 照画板：KeysStates「按键查找」「按键查到的键」。

要点：

- 面板一打开是普通查找框。点了按钮才进入「按下组合键　Esc 取消」。
- 收键只在面板是键盘窗口时、用面板自己的按键事件做。**不许用任何全局监听**（设计文档第 6 节）。
- 收到一个带修饰键的组合就结束，在查找框里显示成一个带 × 的键块，下面是反查结果。键块是整块的：⌫、Esc 或点 × 把它整块清掉，回到空的查找框；键块在的时候再打字，先清掉键块再输入文字。打字得到的组合键**不**变成键块（规格第 4 节、决策 27）。
- 带地球仪键的组合收得到就认，显示成「🌐⌃F」。带不带看地球仪键本身是不是按着（面板自己收到的修饰键变化），不看按键事件上的 fn 位：方向键、功能键的事件总带那一位。这类键多半被系统先拿走、面板收不到，属于下面的已知局限；真机上收不收得到归 K14。
- Esc 取消录入；面板收起、失去键盘时立刻结束并恢复全局键。任何路径都不能把全局键留在暂停状态。
- 只有修饰键、没有主键时继续等。不带修饰键的单个键也收（要能查固定按键），Esc 除外。
- 收到的键只用来查，不保存、不写日志（KEY-04）。
- 没领到 `host.keyPause` 时不显示这个按钮，其余照常。
- 已知局限照规格写的接受：被系统或别的应用独占的键面板收不到。不为此加提示。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `swift test --package-path Packages/Toolkit --filter ShortcutsMapTests` 通过，新增：清单的可选搭配里有 `host.keyPause`；进入录入时领了占用，收到键、取消、收起三条路径都归还；没有这个能力时没有按钮；收到的键显示成键块并进入反查；⌫ 把键块整块清掉；键块在时打字先清掉它
- [ ] `swift test --package-path Packages/Toolkit --filter ContractsTests` 通过
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' build-for-testing` 成功
- [ ] 统一跑（主会话，用户离开时）：`xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/暂停全局键 -only-testing:AppTests/快捷键设置 -only-testing:AppTests/全部快捷键接入` 通过。套件「暂停全局键」里新增：面板和设置里的录入框同时占用，一边结束后全局键仍是暂停的，两边都结束才恢复
