# F23 不带计时的会话也能从头再来

归属：框架　　指派：opus　　依赖：F19、F20

背景：路由退出收尾只认「停住的时钟又走起来」（F19）。长截图不报计时，「缩小选区」或「重新截」之后又截上的那一遍一直被当作收尾：菜单写「正在收尾」，菜单与快捷键的「完成」没有反应，别的截图被拦时的提示里没有「回到长截图」。只有预览面板上的「完成」正常。

## 范围

- `Packages/Toolkit/Sources/Core/Contracts/`：`SessionStatus` 新增一个默认为假的标记，组件用它说明「这一遍是从头再来的，不在收尾」。契约只增不改；名字与注释按现有风格定。
- `Core/CommandRouting/CommandRouter.swift`：收到这个标记就退出收尾，暂停、继续、结束重新有效。没带标记的仍只进不出，F19 的计时那条路不变。标记与 `isFinishing` 同时为真时按收尾算。
- `Plugins/Capture/Scroll/`：重来的那一遍真的开始时带上标记。先查清 F19 加的 `canFinish` 对长截图是否还需要。
- 录屏、录动图不改。
- 文档写成现状：`design/framework.md`、`design/record.md` 第 10 节。

不碰：`Plugins/Capture/Editor`、`Plugins/Record`、`App/Settings`、`App/Composition`、`App/Shell/AppDelegate.swift`（F22 在做）。

## 完成标准

- [ ] 「缩小选区」「重新截」之后的那一遍：菜单不写「正在收尾」，菜单与快捷键的「完成」送得到并且只完成一次；别的截图被拦时说「先结束正在进行的「长截图」」，有「回到长截图」。`ScrollOffscreenTests/RunTests` 与 `AppTests/LongCaptureTests` 里写着旧行为的两条断言改成新的。
- [ ] 真在拼接时，迟到的旧状态不会让「完成」又出现，重复按「完成」不会重复收尾，各有测试。
- [ ] `RecheckTests` 原有断言不放松。
