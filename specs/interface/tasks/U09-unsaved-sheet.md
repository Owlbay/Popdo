# U09 逐项处理未保存内容的窗（先不接入）

指派：opus　　依赖：U02、U03

背景：关闭功能或退出时如果有多项没保存，现在是一个接一个弹系统提示，中途取消会留下半截结果。改成一扇窗里逐项处理：放弃可以撤销，全部处理完才真正丢弃，取消能回到原状。这张卡做窗和它的逻辑，接入归 U12。

## 范围

要改的文件：
- 新建 `App/Settings/Unsaved/`（模型与窗口）。
- 新建 `AppTests/UnsavedSheetTests.swift`，套件「逐项处理」。

不许碰：`Packages/Toolkit/Sources/Core/PluginRuntime/PluginRuntime.swift`（`askUnsaved` 的签名在第 70 行，不改）；`App/PluginCenter/PluginCenterDialogs.swift`；`App/Composition/`；`App/Shell/`；三个截图组件。

可参照：现有的逐项询问 `App/PluginCenter/PluginCenterDialogs.swift:11-32`；sheet 的显示方式 `App/Shell/System/Prompt.swift`；贴图让层的条件 `Packages/Toolkit/Sources/Plugins/Capture/Pin/PinComponent.swift:198-208`。

## 照哪些画板

BaseStopUnsaved、BaseStopUnsavedDark、BaseQuit（「逐项保存…」之后进入的就是这扇窗）。

## 要点

- 全部规则、流程图和例子见规格「7.6 逐项处理未保存内容」。
- 对外的形状要能直接接到 `runtime.askUnsaved` 上：输入是未保存项的列表和一个场合（关闭哪个功能，或退出），输出是每项的决定，或者取消。
- 窗里直接调 `UnsavedItem.save`。已保存的项在结果里怎么表示：运行时会因 `isUnsaved` 为假而跳过它（`PluginRuntime.swift:203-210`），所以不要让它被再存一次。
- 缩略图、说明、保存后的位置用 U02 加的字段；没有缩略图时用组件图标，没有位置时副行不显示位置。「保存后的位置」是个闭包，要在 `save` 成功之后再调用才有值。真实组件什么时候填这三项不归本卡（编辑归 U16，贴图归 U17），本卡用假的未保存项测。
- 行与按钮照画板：保存失败后「保存…」换成「换个位置…」；放弃的行副行「已标记放弃」，按钮只剩「撤销」。底部左边「全部放弃」「全部保存…」，右边「取消」和主按钮（「关闭截图」或「退出」）；主按钮一直在，没处理完时不可点。
- 「磁盘已满，没有保存」由错误码判断，不比对文字。
- 保存进行中不能点取消或关窗。
- 设置窗没开时居中独立显示，层级要让贴图让开。
- 称呼与量词（「1 张编辑中的图片」）在 App 层按组件 ID 映射。

## 要改的现有测试

无。新增「逐项处理」套件，用假的未保存项验证，内容见规格 B13。

## 完成标准

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过，含「逐项处理」。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `git diff --stat` 里没有已有文件的改动。
