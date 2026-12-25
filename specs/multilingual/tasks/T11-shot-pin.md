# T11 截图与贴图

指派：sonnet　　依赖：T02、T03、T04、T06、T07、T08

范围：`Plugins/Capture/Shot`、`Plugins/Capture/Pin`、`Plugins/Capture/Common`，共 129 处。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 保存的文件名（`Shot.swift:258`、`PinComponent.swift:175`）跟界面语言：`Screenshot 2026-05-29 04.26.10.png`。日期部分不变。先确认没有代码按中文前缀找文件。
- `Shot.swift:97` 用「：」拼的、贴图尺寸 `×` 两边的数，照规格第 5 节处理，不出现千分位。
- `Shot.swift:273` 的「系统设置 › 隐私与安全性」用 T06 给的路径写法，跟系统语言。
- 「贴图」是东西、「钉住」是动作，英文都是 Pin；数量写 `3 pins`。
- 贴图右键菜单（`PinComponent.swift` 386 行起）宽度由系统定，不用管；悬停工具条要看拉长版。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^PinOffscreenTests\.'` 通过；`CaptureShotTests`、`CapturePinTests` 要屏幕，记待补
- [ ] 新用例：中英两种界面下默认文件名各一例
