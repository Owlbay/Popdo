# E02 系统搜索关着时的上手

指派：opus　　依赖：E01、T13、T14、T15

背景：系统搜索关着又没加目录时，什么文件也找不到；而选目录卡要打了字才出现，刚打开面板看不到。选项也只有桌面、文稿、下载。

范围：

- 要改：`Plugins/Search/Files/{FilesComponent,FileSource,Spotlight,SystemSpotlight}.swift`；`App/Shell/Search/{SearchModel,SearchView}.swift` 只改空输入问谁、卡放在哪、勾选项换行与卡的高度；`App/Shell/Search/SearchPanel.swift` 只加等授权时不收起；`SearchFilesTests`、`SearchFlowTests`、`AppTests/{SearchTests,SearchSourceTests,SearchPluginTests}.swift`。
- 不许碰：`Index`、`Apps`、`Core/Contracts`、首次设置窗口。
- 排在后面的原因：`FilesComponent` 由 T11、T13、T20 改，`SearchModel` 由 T19、T20 改，`SearchPanel` 由 T15 改。
- 可参照：现有的 `setup(_:)`、`addPicks()` 与 T20 加的那句话。
- 画板：SearchSetup、SearchExtraStates 的「不要整个个人文件夹」「开始以后」。

要点：

- 照规格第 1 节。文件来源填 `answersBlank`；空输入时只看偏好与系统搜索开没开，不开索引、不列目录。确定要画卡时，才在后台问有哪些盘、iCloud 云盘在不在；答得慢就先画别的选项。
- 系统搜索开没开，第一次要探测。探测放在后台，先给空的一批、不算答完；晚到时卡片加在上面，选中不变。
- 上次的答案另存一份，只决定刚打开那一刻先画什么。每次打开都在后台重问，变了就补上或撤掉卡。它不进查询用的 `indexed`：那份「没有的不记」，「重试」靠它才会再问。
- 卡放最上面，刚打开时默认选中的是第一条结果，不是卡里的按钮；T19「没有可执行的行时回车归第一个按钮」不变。面板高度仍不超过现在的上限，放不下就滚。
- 选项：整个个人文件夹、iCloud 云盘、插着的外接盘。取消第一项，后面多出桌面、文稿、下载，三个都勾着。勾选的状态收起面板后还记得，退出后不记。
- 勾选项放不下就换行。`SearchLayout.card` 现在只按一行（`cardOptions`）算高，改成按实际行数算，画的与算的用同一份分行。
- **等授权**：「开始」标上 `asksSystem`。它先在后台把选中范围里要授权的几处（桌面、文稿、下载、外接盘等）各打开一次，全部答完再加进目录清单、开始扫描。答「不允许」的照样加。
- 等的时候，失去键盘、鼠标没按着、也没换到别的普通应用（`activationPolicy` 是 `.regular`），就是授权窗冒出来了：面板留着，词留着，可以反复失去、拿回；全部答完后拿回键盘。鼠标按着点走的、换到别的普通应用的，照常收起，选好的照样加完。等的时候再按「开始」不重复做。
- iCloud 云盘是 `~/Library/Mobile Documents/com~apple~CloudDocs`，只看它在不在，不列里面。显示名写「iCloud 云盘」。
- 个人文件夹存成现有的 `RootRecord`，显示名「个人」。索引已能处理一个目录套着另一个，不另写。
- 一处加不上，别的照加，加不上的写「「归档盘」读不了」。
- 「添加到搜索目录」两种任一成立就给：只因内置规则才被略过的，不论在不在已加目录里（照 T11 的 `run.cached`）；不在任何已加目录里、也没被「不查找」挡下的。
- 面板里的「添加目录…」改成就地选：标 `opensWindow` 与 `staysOpen`，选好就加上，照原词重查，与卡上「选其他…」走同一段。选文件夹窗口的说明文字写「会收录 Spotlight 里排除的位置」。选了要授权的文件夹，同样照「等授权」办。设置里的「添加目录」不变。
- 资源库带隐藏标志，由「隐藏文件夹」规则挡下。补一条测试：加整个个人文件夹时，资源库之下 0 行。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchFilesTests|SearchFlowTests|SearchIndexTests|ContractsTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/搜索面板的动作 -only-testing:AppTests/组件的搜索来源 -only-testing:AppTests/搜索接进应用` 通过
- [ ] 没点「开始」前，没有列过任何目录，回车执行的是命令
- [ ] 开关面板的测试各一条：先关后开系统搜索，再打开时卡没了；等授权时连着失去、拿回键盘三次，面板与词都在；点到别的应用就收起，目录照样加上
- [ ] 六个选项加两块名字很长的盘：没有截字，面板高度与画出来的一致
- [ ] 个人文件夹已加，里面被略过的 `build` 仍有「添加到搜索目录」，普通文件夹没有
- [ ] 没有结果时点「添加目录…」，选好后原来的词当场出结果
- [ ] 旧偏好里已经有目录、或点过「不用」的，刚打开时没有卡
- [ ] 真机：等用户点头后，加整个个人文件夹，把项数、用时、大小、查询快慢写进汇报，请用户再确认一次默认勾哪些；不记录任何文件名
- [ ] 真机：三个授权窗点完，面板还开着、词还在。这一条只照代码推过，没有试过
