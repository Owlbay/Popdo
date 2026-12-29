# T03 应用改用下载的模型

指派：opus　　依赖：T02

背景：规格第 1、5、6 节。权重离开应用，与询问、下载、提示必须在同一个提交里，否则中间状态的公式用不了。

范围：

- `OCR/Common/OcrHeader.swift`：能力 `ocr.formula` 改为 `any FormulaReading`，新增动作编号 `ocr.text.formula.stop`。
- `OCR/Vision/`：询问、提示、进行中的一项、取消、停用时收尾；`OcrComponent` 声明 `.cache` 数据「公式模型」。新的流程放单独的文件，不写进 `OcrComponent.swift`。
- `App/Composition/OCR/OCRFormula+Registration.swift`、`App/Composition/Composition.swift`、`App/Shell/AppDelegate.swift`、`AppTests/Support.swift`：传入网络出口。没有默认值，漏了要编译不过。
- 两个 `weights/weight.bin` 用 `git mv` 移到 `Packages/Toolkit/Tests/OCRFormulaTests/Weights/`，改名 `encoder.bin`、`decoder.bin`；`Package.swift` 加测试资源。
- 测试：`OCRFormulaTests`、`OCRFlowTests/QuickCopyFlowTests.swift` 的「公式」一组、`AppTests/` 里相关的套件。
- 各模块的翻译表：按 `scripts/languages/README.md` 同步并补英文。
- 不许碰：`OCR/QuickCopy/`；`Services/Updates/`。
- 可参照：`OcrID.stop` 与 `OcrRuns.activities`；`Translate/System` 缺语言包时停下等用户的写法。

完成标准：

- [ ] `make test T='OCRFormulaTests|OCRFlowTests|OCRVisionTests'` 通过，覆盖规格 A3、A4。`OCRVisionTests` 会建窗口，只在没人用电脑时跑
- [ ] `make app-test` 跑改到的套件，覆盖规格 A6
- [ ] `make check` 通过
- [ ] `make build` 后满足规格 A1
