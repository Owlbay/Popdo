# 多语言的检查与脚本

规格见 `specs/multilingual/spec.md` 第 12 节，每张卡怎样搬见 `specs/multilingual/tasks/README.md`。

| 文件 | 做什么 |
|---|---|
| `unmoved.txt` | 还没搬的目录 |
| `sync.sh <模块>` | 把代码里取字的句子并进那个模块的翻译表 |
| `review.py` | 生成中英对照的网页，给人通审 |

检查本身是包测试「界面多语言」（`Packages/Toolkit/Tests/ContractsTests/LanguageTests.swift`），不启动应用，随时能跑。

例：把「贴图」搬完。代码里改成 `tr(…)` 等写法 → 编译 → `sync.sh CapturePin` → 在表里写英文，状态写 `needs_review` → 从 `unmoved.txt` 删掉 `Packages/Toolkit/Sources/Plugins/Capture/Pin` 这一行 → 跑「界面多语言」。

## unmoved.txt

- 一行一个目录或文件，从仓库根写起，末尾不带斜杠，不写注释。行的路径不存在、重复，测试都失败。
- 列了上级就包括它下面的全部，以后新建的子目录也算。`Plugins/Translate`、`Plugins/Search`、`Plugins/Clipboard` 按上级列，就是为了还没合入的分支。
- 上级目录里有几个文件归另一张卡时，那几个单列一行：删掉上级那行后它们仍算没搬，如 `Look/SearchParts.swift`。
- 只减不加，规格第 10 节说的分支新目录除外。空了以后把这条机制一起删掉。

清单只管写死的字和格式。用了 `tr` 等写法的句子、每份翻译表，不管搬没搬都查。

## 不该译的

行尾写 `// 不译：原因`，只有这一种写法，一行一个；多行字面量写在收尾的引号那一行。没写原因算错。跟系统走的格式（如只取地区的 `Locale.current.region`）也用它。

## sync.sh

- 模块名与 `Package.swift` 相同；App 的字用 `sync.sh App`，并进 `AppWords`。
- 先编译。文件改过还没编译，它会停下并列出来，不会拿旧的去并。包测试编译的、应用编译的都认，取新的。
- 只收 `tr`、`name`、`synonyms`、`systemName` 里的句子。没搬的 `Text("…")` 编译器也会抽出来，不收。
- 代码里不用了的：没译过的直接去掉，译过的标成 `stale`，由人删；没删时测试失败。
- 只改了插值的类型也要重新编译、跑一遍，如 `\(n)` 改成 `\(String(n))`：键从「共 %lld 项」变成「共 %@ 项」，英文要搬到新的那条，再删旧的。测试只看源码，分不出类型；忘了跑时它不报，英文界面会冒中文。
- 不要用 `xcodebuild -exportLocalizations`，它会自己改源码里的表。

## 应用里的表可能是旧的

`xcodebuild` 增量编译时，改过的翻译表有时要到下一次编译才拷进应用包：编译成功，跑起来却还是旧字。测试里见过一次。

- 打正式包一律用新的 `-derivedDataPath` 从头编译。
- 打完核对：`Build/Products/<配置>/Toolkit_*.bundle` 与应用包里 `Contents/Resources` 下同名的逐个 `diff -rq`，应当没有差别。

## review.py

`python3 Verification/Languages/review.py`，生成 `build/languages/review.html`。宽度按 13 号系统字体估算，界面里用的字号不同时只作参考。

有出图时，读 `build/languages/<语言>-<深浅>-<主题>/<界面名>.png`，中英并排，优先用浅色的。再有一份 `build/languages/screens.json`（`{"界面名": ["目录", …]}`），字就排在它那个界面的图下面；没有时按模块列。
