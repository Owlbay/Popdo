# T01 底座：取字与翻译表

指派：opus　　依赖：无

背景：包里没有任何本地化设施。做法已在 `i18n-spec/Mac`、`i18n-spec/Pkg` 试过，规格第 1 至 3 节。

范围：

- 要改
  - 新建 `Packages/Toolkit/Sources/Shared/Words/`、`Packages/Toolkit/Sources/Shared/AppWords/`、`Packages/Toolkit/Tests/WordsTests/`。
  - `Packages/Toolkit/Package.swift`：`defaultLocalization: "zh-Hans"`；两个新目标与测试目标；`core`、`service`、`component` 三个写法函数，以及直接写 `.target` 的 `Look`、`RequestReview`，加上对 `Words` 的依赖；产品里加两个名字。
  - `Packages/Toolkit/Tests/StageCheck/ImportRule.swift`、`Packages/Toolkit/Tests/ContractsTests/DependencyTests.swift`：规格第 2 节的两条。
  - 样板：`Packages/Toolkit/Sources/Services/LoginItem`（2 处）按新写法搬完，带翻译表与英文。
- 不许碰：App 目录、其他模块的文字、`Config`、工程文件。

要点：

- `Words` 只导入 Foundation，并把它再导出：调用处没导入 Foundation 时会报「没有 `bundle` 这个宏」（试验）。
- `tr`、`tr(key:)`、`name`、`synonyms`、`systemName` 五个写法见规格第 1 节，名字可微调，含义不变。不要给 `tr` 再加一个直接收 `LocalizedStringResource` 的无标签重载：字面量会选中它，插值就丢了（试验里出现过 `%#@value@`）。
- 中文不查表。英文按模块找 `en.lproj`，取字时**同时传英文的地区**，否则单复数会错。查不到时回到中文。
- `systemName` 按 `Words.systemLanguages` 的第一项取：中文简体或英文就用那一种，别的（日文、繁体…）用界面语言。中文界面里也可能要查英文表，不能套用「中文不查表」。拉长版里它也带方括号，否则会被当成漏的。
- 把语言值对到「简体中文／英文／都不是」的写法只放一处，按语言加文字比、不看地区（`zh-Hans-JP`、`zh-CN` 是简体，`en-GB` 是英文，`zh-Hant` 都不是），T28 也用它。可用 `Locale.Language` 的 `languageCode` 与 `script`（试验 `i18n-fix/a.swift`）。
- 当前语言、`Words.locale`、`Words.systemLanguages` 见规格第 3、5 节。`locale` 从 `Locale.current` 改语言部分得到，不从零造，否则丢掉用户的 24 小时制。`systemLanguages` 读全局域。
- `POPDO_LANGUAGE` 只在 Debug 认，取值 `zh-Hans`、`en`、`long`。
- App 用的取字函数放 `AppWords` 里，默认到自己的表里找；App 只导入 `AppWords`，不直接用 `Words` 的那一个，免得去主程序包里找。
- `name`、`synonyms` 里其他语言的字用到时才读表。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(WordsTests|LoginItemTests)\.'`：默认中文；指定英文时普通句、带名字的句子、0/1/2/1,234 的单复数、同字不同义都对；缺译回到中文；拉长版带方括号；`systemLanguages` 不受 `AppleLanguages` 参数影响（读法由参数注入，不改真的偏好）；`systemName` 在「系统英文、界面中文」「系统中文、界面英文」「系统日文」三种下各一条
- [ ] `POPDO_LANGUAGE=en swift test --filter WordsTests`（经排队脚本）里只在英文进程才跑的那几条有条数且通过
- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过；`ReleaseMatrix` 由主会话补跑（builder 的脚本不收，见总览「每张卡都要满足」）
- [ ] 应用目标编译通过：`apptest.sh <目录> -only-testing:AppTests/通用页的常规项`
- [ ] 产物的 `.app` 里主程序包没有 `en.lproj`
