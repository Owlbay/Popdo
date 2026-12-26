# 多语言的检查与脚本

规格见 `specs/multilingual/spec.md` 第 12 节，每张卡怎样搬见 `specs/multilingual/tasks/README.md`。

| 文件 | 做什么 |
|---|---|
| `unmoved.txt` | 还没搬的目录 |
| `sync.sh <模块>` | 把代码里取字的句子并进那个模块的翻译表 |
| `review.py` | 生成中英对照的网页，给人通审 |
| `shots.sh` | 把界面离屏画成图，两套逐像素比；拉长版还列出没取字的 |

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

## shots.sh

不启动应用、不上屏，用户在用电脑时也能跑。照抄，把 `RUNNERS` 换成派卡时给的、放着 `apptest.sh` 与 `pkgtest.sh` 的目录：

```bash
export RUNNERS=/private/tmp/claude-501/s/611242121116/scratchpad
# 要加的界面先写进「各语言出图」，产品代码不动，再画留底，改完才有得比
Verification/Languages/shots.sh $PWD zh-Hans light default          # 改产品代码之前画一套
cp -Rc build/languages/zh-Hans-light-default build/languages/before            # 留底，再画会盖掉
# …改代码…
Verification/Languages/shots.sh $PWD zh-Hans light default
Verification/Languages/shots.sh compare build/languages/before build/languages/zh-Hans-light-default   # 中文应当 0 处不同
Verification/Languages/shots.sh $PWD en light default               # 看截断、换行
Verification/Languages/shots.sh $PWD long light default             # 看漏了哪些字、挤不挤
Verification/Languages/shots.sh $PWD en light default 设置-general   # 只画一个；写「设置」画全部设置页
```

- 五个参数依次是目录、语言（`zh-Hans`、`en`、`long`）、深浅（`light`、`dark`）、主题（`default`、`warm`、`cool`）、界面名（可不写）。
- 图在 `build/languages/<语言>-<深浅>-<主题>/<界面名>.png`，两倍大小。同名的 `.json` 是界面上的字，`diff -r` 两套能比出图上看不见的，如旁白念的名字、悬停说明。
- 耗时：全部 636 张约 17 分钟（多数时间在逐个跑包里的测试目标，别人也在编译时更久）；只画一个界面 15 到 20 秒。改过代码另加编译，头一次约 2 分钟。
- 比图：有不同就列出是哪张、几个像素、在哪一块（单位是点），退出码 1。系统画的输入框每次有几点颜色差 1 级，只另外说一声，不算不同。两次出图之间别插拔鼠标，滚动条的样子会变。
- 退出码 75 是有系统弹窗占着前台，没画，稍后再跑。

### 拉长版

每条取过字的都变成 `［文字文字］`。没有方括号的就是没取字，按界面列出来：

- 都搬完了，所以漏一条就失败并指出漏的字。界面的目录又列回 `unmoved.txt` 时，只列出，不算失败。
- 搬完一个目录、删掉它那一行以后，跑一遍 `long`。要先看删掉会怎样，抄一份清单改，用 `UNMOVED=<那份>` 传。
- 不经这个脚本、自己设 `POPDO_LANGUAGE=long` 而没有传清单时，整套显示为跳过。跳过不是通过。

没有方括号、又不是漏的，只有下面几种由程序自己放行（`Gallery.leaks`，只在应用的界面里），每一种都照来源认，不照字认：

| 是什么 | 怎样认 | 仍会报的 |
|---|---|---|
| 系统查找框自带的「搜索」「关闭」两个按钮 | 元素的上级是 `NSSearchFieldCell`，名字与新建的查找框相同 | 写死在别处的「搜索」；给那两个按钮另起的名字 |
| 旁白念的组合键，如 `Command O` | 整条与 `KeyCombo.spokenText` 算出来的相同 | `Command 回车`、`Command Palette`、单独的 `Tab` |
| 在换行处分成标题与小字的一句 | 两段拼回去正好是 `［同一句同一句］` | 有一段是写死的 |
| 测试的临时文件夹 | `PopdoTests-` 加一个 UUID | 后面跟着的字 |

日期与大小没有放行规则：在那个界面的 `made` 里用 `Words.date`、`Words.size` 算出它该有的那一个。

### 加一个界面

应用的写在 `AppTests/ThemeRenderTests.swift`（三套主题的检查也要）或 `AppTests/LanguageRenderTests.swift`（只出图），调 `check("界面名")`，再到 `Screen.all` 写明字来自哪几个目录、哪些字是测试造的（文件名、应用名、网址、键帽）。没写明的会失败。名字按「-」从后往前去掉一段找，「设置-general」没有就用「设置」。没有通用的白名单。

包里的照 `Tests/LookTests/LanguageRenderTests.swift` 写：套件叫「各语言出图」，界面名前面带测试目标的名字，脚本自己会找到。要屏幕的目标（如 `CaptureEditorTests`）不行，放进对应的离屏目标，如 `EditorOffscreenTests`。

### 画不出来的

到真机上看：

- 菜单：菜单栏菜单、主菜单、右键菜单、没打开的弹出菜单（各项的字在 `.json` 里，看不到样子）。
- 系统画的：打开和存储面板、系统授权窗、「服务」菜单、访达里的字。
- 会动的：转圈、浮层进出、定位圈、主题铺开。
- 要真窗口的：窗口标题栏的字、悬停说明的样子、盖在屏幕上的选区和放大镜。
- 旁白看不到的字（标了不念的、画进图里的）列不出来，只能看图。
