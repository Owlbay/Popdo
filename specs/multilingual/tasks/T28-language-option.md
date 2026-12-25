# T28 语言选项与重新打开

指派：opus　　依赖：T06、T21、T22（`AppDelegate.swift`、`App/Composition/Host/`）；`search-navigation` 也改 `AppDelegate.swift` 一行，等它合入

背景：规格第 4 节。总开关打开之前，应用只有一种语言，这一行不显示。

范围：

- 要改
  - 新建 `App/Appearance/LanguageCenter.swift`：现在用的、选了的、可选的；读写都由外面给。
  - `App/Settings/General/GeneralPage.swift`、`AppearanceRows.swift`：加「语言」一行与「重新打开后生效」。
  - 新建 `App/Shell/Relaunch.swift`：「重新打开」的次序；收尾、撤键、让锁、开新的一份、退出都由外面给，测试才走得到每条岔路。
  - `App/Shell/AppDelegate.swift`：真的偏好与真的打开只在这里接上（「正式值」检查）；`applicationShouldTerminate`；读启动参数。
  - `App/Composition/Composition.swift` 的 `openAtLaunch`、`App/Composition/Host/Appearance+Registration.swift`。
  - `Packages/Toolkit/Sources/Shared/AppWords/Localizable.xcstrings`：新写的字按[搬一块文字怎么做](README.md#搬一块文字怎么做)第 3、4 步，状态「待复核」，由 T30 审。
  - 测试：`AppTests/LanguageOptionTests.swift`（套件「语言选项」），`AppTests/AppearanceTests.swift`。
- 不许碰：恢复模式现有的 `restart()` 的行为。

要点：

- 可选的来自主程序包声明的语言，只有一种时整行不出现。
- 记在应用域的 `AppleLanguages`；「跟随系统」是删掉它。读的时候只看应用域，不看合并后的值。值对到选项用 T01 的写法，看第一个，按语言加文字、不看地区；对不上时显示「跟随系统」。
- 「重新打开后生效」比选项：启动时记下当时的选项，现在的不同才显示，选回去就消失。不要拿 `preferredLocalizations(from:forPreferences:)` 预测会变成哪种，它与真正启动的结果可能相反（规格第 4 节）。从「跟随系统」换到看起来一样的「简体中文」也会显示，这是对的：打开面板等可能不同。
- 行标题：中文界面「语言 Language」，英文界面 Language。不加图标：同一张卡片的外观、主题两行都没有，只有它有会对不齐。
- 重新打开，次序写死（规格第 4 节的图）：
  1. 点了只做两件事：记下「退完再开」，走现有的 `quit()`。已经在问退出时再点不算，记号不能挂到别的那一轮上；连点两次只做一次。
  2. `applicationShouldTerminate` 照旧收尾**一次**。取消、没保存成、有功能在关：去掉记号，回复不退出，其余照旧。
  3. 收尾成功且有记号：`hotkeys.pauseAll()` 撤下全部全局键并一直领着，让出单实例锁，带启动参数开新的一份（`OpenConfiguration.arguments`，非沙盒有效）。
  4. 开成了就回复可以退出。没开成就提示：标题「没有重新打开」，说明「请手动打开。」，关掉提示后**同样回复可以退出**。
  - 第 3 步以后不许再调 `prepareToQuit()`，也不许把锁拿回来继续用：运行时已停在 `.committed`，只会得到 `.busy`，用户连退出都退不了。
- 新的一份带着那个参数时直接打开「设置 › 通用」，不看首次打开和功能页的提醒；参数只管这一次。
- 选单用系统的弹出菜单。主题三套、深浅两种都要看得清；键盘、旁白可用，旁白念「语言 Language，跟随系统」。
- 菜单里的语言名不取字，注明「不译：语言自己的名字」。

完成标准：

- [ ] `apptest.sh <目录>` 跑「语言选项」「通用页」「通用页的常规项」「正式值与替身」通过。用例覆盖：
  - 只有一种语言时不显示；三种选择写进去的值；`zh-Hans-JP`、`en-GB`、`zh-Hant-TW`、`ja` 各显示哪个选项
  - 换了选项出现「重新打开后生效」，选回启动时的那个就消失
  - 开成了：只收尾一次，开之前全局键已撤、锁已让，最后回复可以退出
  - 没开成：提示一次，最后同样回复可以退出，没有第二次收尾
  - 取消、保存失败、有功能在关：没有开新的一份，记号去掉，之后普通退出不会又开一份；连点两次
  - 带参数启动停在「通用」页，不带时与现在相同
- [ ] 测试全程用替身：没有写真的 `AppleLanguages`，没有真的打开第二份
- [ ] 「通用」页在 3 主题 × 深浅各一张图，放 `build/languages/`
