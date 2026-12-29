# 公式识别

状态：已完成（2026-12-29），用户定合入 `main`。要真机操作的是[真机清单](../../docs/status/device-tests.md)的「译4」，还没测；下面标「默认」的由实现时选定，可改

上级规格是 [native-toolkit](../native-toolkit/spec.md) 的 OCR-01、QCK-06；二维码用系统自带的识别，已单独做完（OCR-05）。这里只写新增，没写的照上级。

## 目标

- 框住一条公式，直接得到 LaTeX，贴进论文、笔记就能排出来。

例：看 PDF 时按「框选公式转 LaTeX」的快捷键，框住求根公式，松手后提示「已复制 `x=\frac{-b\pm\sqrt{b^{2}-4ac}}{2a}`」。

## 非目标

- 不认含中文的公式：现有的小模型都不行，见「准确率」。
- 不从整页里自动找公式，一次只认框住的一条。
- 不显示排好的公式：要另带一套排版程序。拿不准时给原图对照。
- 识别不联网。模型权重要联网下载一次，见[公式模型用到时才下载](../formula-model-download/spec.md)。

## 设计

```mermaid
flowchart LR
  A[框选公式转 LaTeX] --> B[取字那条路：框选、取图]
  B --> C[FormulaEngine<br>白底黑字、裁边、384 见方]
  C --> D[CoreML 模型] --> E[收拾写法]
  E -->|评分够 0.9| F[复制，提示里写出来]
  E -->|不够| G[校对窗口：对着原图改]
```

- 动作 `ocr.text.formula`，默认没有快捷键，在菜单、搜索和「快捷键」页里都有。
- 框选、取消、提示、转校对都用「框选取字并复制」现成的（`QuickCopying`），只换引擎。
- 引擎和它的模型是一项能力 `ocr.formula`；没有登记时那个动作不可用。模型还没下载时，先问要不要下载。
- 评分取各个词里最低的那个。门槛与取字相同（0.9）。
- 模型在真要认时才读进来，OCR 组件空闲后一起放掉。

## 模型

| | |
|---|---|
| 原模型 | [breezedeus/pix2text-mfr-1.5](https://huggingface.co/breezedeus/pix2text-mfr-1.5)，MIT，BreezeDeus |
| 编码器权重取自 | [strangelab 的 fp16 版](https://huggingface.co/strangelab/pix2text-mfr-1.5-onnx-cache-fp16-storage)，MIT，版本 `928261a3` |
| 解码器权重取自 | 原模型，版本 `1cef9f0b` |
| 转换 | [convert.py](convert.py)：ONNX 权重 → CoreML，权重压成 8 位；再用 `xcrun coremlcompiler` 编译 |
| 大小 | 28 MB（编码器 22，解码器 6.5） |
| 存放 | 结构、词表和许可原文在 [`Model/`](../../Packages/Toolkit/Sources/Plugins/OCR/Formula/Model/)，随应用附带；两个权重在 [`Weights/`](../../Packages/Toolkit/Tests/OCRFormulaTests/Weights/)，只作测试资源，用户用时才下载 |

重做：`python convert.py <encoder_model.onnx> <decoder_model.onnx> <输出目录>`，用到 torch 2.7、coremltools 9.0、onnx；取 `encoder-q8`、`decoder-q8` 编译，把各自的 `weights/weight.bin` 移到 `Weights/`，改名 `encoder.bin`、`decoder.bin`，其余放进 `Model/`。`Model/` 里留着权重，下载会失败。

权重变了要用新标签（`model-formula-2`，已发布的附件不改不删），并改 [`FormulaSource.swift`](../../Packages/Toolkit/Sources/Plugins/OCR/Formula/FormulaSource.swift) 里的标签、大小和 SHA-256。

### 准确率

题目是自己排的 54 条公式，每条四种样子（浅色、深色、小字号、另一种字体），共 216 张，其中含中文 24 张。写法不同、排出来一样的算对。

| 模型 | 大小 | 不含中文的 192 张 | 含中文的 24 张 | 结论 |
|---|---|---|---|---|
| **pix2text 1.5，8 位 CoreML** | 28 MB | 172 张，约 90% | 全错，评分都不到 0.7 | 采用 |
| PP-FormulaNet_plus S | 65 MB | 约 77% | 全错 | 更大、更不准 |
| PP-FormulaNet_plus M | 591 MB | 没测 | 没测 | 用户嫌大 |
| TeXlet、hwip-formulanet | 20 MB 左右 | 没测 | 没测 | AGPL-3.0，会要求 Popdo 也按它开源 |

门槛 0.9 会直接复制其中 94 张，对 88 张；错的 6 张是对数多了粗体、行列式与方程组换了写法，数和字母都没错。含中文的没有一张到门槛，都会转校对。

速度：每张中位约 90 毫秒，最慢 0.3 秒；同一台机器第一次用另加一两秒（推断，待真机核对），系统要先准备模型。

## 已拍板决策

| # | 决策 | 理由 | |
|---|---|---|---|
| 1 | 做公式识别 | — | 用户 |
| 2 | 模型 100 MB 以下，能用系统的就用系统的 | — | 用户 |
| 3 | 公式单独一个动作 | 系统分不出框住的是字还是公式，自动判断会把普通文字交给公式模型 | 默认，可改 |
| 4 | 模型权重用到公式时才下载 | 见[公式模型用到时才下载](../formula-model-download/spec.md) | 用户，2026-12-29 |
| 5 | 拿不准就转校对，不直接复制 | 与取字一致；错的公式不容易看出来 | 默认，可改 |

## 验收标准

- [x] `swift test --package-path Packages/Toolkit --filter OCRFormulaTests` 通过：四张印刷公式逐字相同，空白图零行，能取消。
- [x] `--filter OCRFlowTests` 通过：公式认得准就复制，拿不准转校对且剪贴板不动；没有引擎时动作不可用。
- [x] `--filter ContractsTests` 与 `ReleaseMatrix` 里的「组合清单」「登记检查」「错误导入」通过；应用能编译。
- [ ] 换模型或改预处理后重跑整套题：`POPDO_FORMULAS=<图目录> POPDO_FORMULAS_OUT=<结果.json>` 加上第一条的命令，正确率不低于现在。
- [ ] 真机：[清单](../../docs/status/device-tests.md)的「译4」。
