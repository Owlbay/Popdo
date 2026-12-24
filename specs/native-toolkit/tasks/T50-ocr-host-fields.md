# T50 识字用上框架新补的样子

归属：识字　　指派：opus　　依赖：T44、T45、F16

背景：F16 补了提示、状态条、选图和选区的几个字段，识字里原来绕着写或缺的地方换成它们。功能不增加，只换掉绕法、补齐画板的样子。

## 范围

只改 `Packages/Toolkit/Sources/Plugins/OCR/`、识字的测试、`specs/native-toolkit/design/ocr.md`。字段的含义与用法见 `design/framework.md`「F16 补的字段」。不碰 `Look/`、契约、`App/`、别的插件；登记服务种类的 `App/Composition/OCR/` 只在第 5 项需要时改自己的行。

| # | 哪里 | 改成 |
|---|---|---|
| 1 | `QuickCopy/QuickCopy.swift` 的「已复制」「没有文字」，`Vision/ClipboardFlow.swift` 的「剪贴板里没有图片」 | 单行提示；复制的预览用等宽字；「没有文字」「剪贴板里没有图片」不带图标；复制成功另给旁白「已复制 N 行」 |
| 2 | `QuickCopy.swift` 的长图浮条 | 进度条占满剩余宽度，建浮条时给宽度 |
| 3 | `QuickCopy.swift` 靠工具栏藏没藏来猜「正在拖动」的循环 | 现读 `isDragging`；空闲时仍不许有常驻轮询 |
| 4 | `Vision/ReviewStrip.swift` 自己画的状态条 | 换成公共状态条贴在窗口里的样子。「停止」按钮带方块图标公共件还没有：换过去会丢图标的那一种状态保留现状，写进报告，不改 `Look/` |
| 5 | `External/ExternalEngines.swift` | 把服务的图片上限传进去；种类登记处查不到服务商公开的数值就不填，不编数 |
| 6 | `Vision/ClipboardFlow.swift` 的选图 | 用带文件名的那个，文件名作窗口副题 |

照哪些画板：LangQuick、LangStatesOcr、LangOcr。

## 完成标准

- [ ] 六项各有不显示窗口的测试；换掉的旧写法删干净。
- [ ] 点提示上的「重新选」「选文件…」后开的校对窗口，关掉时回到原来的应用（框架已支持，用替身核对一遍）。
- [ ] 浅色、深色各离屏渲染一遍，与画板的出入写进报告。
- [ ] 识字原有测试全过；两套测试不显示窗口的部分没有新增失败。
