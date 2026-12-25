# T13 长截图

指派：sonnet　　依赖：T02、T03、T06、T07、T08

范围：`Plugins/Capture/Scroll`，134 处。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 提示条宽 318（`ScrollHints.swift:23`），中文已写满。英文先缩短；`.reframed` 与 `.repeated` 两种仍放不下时，这两种变宽，其余不变。变宽后不能盖住选区，也不能出屏幕。
- 中断原因（`ScrollRun.swift:14-22`）现在是名词再拼一句，改成每种原因一整句。
- 像素数（`ScrollRun.swift:22、72、157`）不加千分位。
- 文件名同 T11。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^ScrollOffscreenTests\.'` 通过，其中有每种提示在英文下不截断的用例；`CaptureScrollTests` 要屏幕，记待补
