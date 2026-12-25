# T02 自动检查与脚本

指派：opus　　依赖：T01

背景：编译器不会提醒漏掉的字。规格第 12 节。

范围：

- 要改
  - 新建 `Packages/Toolkit/Tests/ContractsTests/LanguageTests.swift`（套件「界面多语言」）。
  - `Packages/Toolkit/Tests/ContractsTests/WordingTests.swift`：别名的认法支持 `synonyms(…)`；字面量扫描器给新套件共用。
  - 新建 `Verification/Languages/`：`unmoved.txt`（「还没搬的目录」清单）、`sync.sh`、`review.py`、`README.md`。
  - `Config/App.xcconfig`：加 `SWIFT_EMIT_LOC_STRINGS = YES`。
- 不许碰：产品源码。

要点：

- 逐条做规格第 12 节的表。用现有的手写扫描器，不引入 SwiftSyntax。插值先归一：代码里的 `\(…)` 与表里的 `%@`、`%lld`、`%1$@` 视为同一个占位。表里出现 `%lf` 是错误：小数没先格式化就放进了句子。
- 清单的规则见规格第 12 节：一行一个目录或文件，列了上级就包括下面全部。四条分支占着的按上级列（`Plugins/Translate`、`Plugins/Search`、`Plugins/Clipboard`…），分支里新建的子目录才不会在同步底座后报错；其余按各张卡的范围列，App 按子目录列。位置照 `WordingTests` 的办法从 `#filePath` 找。
- `tr(key:)` 的 `comment` 不另外放行，`WordingTests` 照样查里面的禁用词。
- 例外只有一种写法：行尾 `// 不译：原因`，没写原因算错。
- `sync.sh <模块>`：把构建产出的 `.stringsdata` 用 `xcrun xcstringstool sync` 并进那个模块的表。只收现在还有对应 `.swift` 的那些，已删文件的旧产物不算。App 的并进 `AppWords`。目标表的文件名必须是 `Localizable.xcstrings`，否则工具按另一张表处理，全部标成过期（试验里出现过）。
- 不用 `xcodebuild -exportLocalizations`：它会自己改源码树里的表。
- `review.py`：读全部翻译表，在 `build/languages/review.html` 生成中英对照，按界面分组，列出用在哪个文件、是否待复核、英文是不是宽一倍以上；有 T08 的图就放在一起。
- 新套件先只管 `Words`、`AppWords`、`LoginItem`，其余都在清单里。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过；套件里有样本用例，规格第 12 节每一行都有一个「该报错」和一个「不该报错」的例子
- [ ] 清单里的目录都真实存在；写错目录名时测试失败，不会空跑；样本用例：列了上级目录时，下面新建的子目录算还没搬
- [ ] `ButtonNamesTests` 对 `Button(tr("复制"))`、`Button { } label: { Text(tr("复制")) }` 都认得出有字，有样本用例
- [ ] 对 `LoginItem` 跑 `sync.sh`，表没有变化；临时加一句再跑，多出一条；报告附输出，改动还原
- [ ] 应用编译后，App 目标的中间产物里有它自己的 `.stringsdata`
