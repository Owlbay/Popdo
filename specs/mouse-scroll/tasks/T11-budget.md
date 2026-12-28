# T11 性能、裁剪组合与说明

指派：sonnet　　依赖：T10

背景：它默认关，推荐配置的例行检查测不到它，要单列一个组合；再把对外的说明补上。

范围：

- 要改
  - `Verification/StageReports/combos.json`：加固定组合 `load.mouse`「推荐加鼠标滚动」，启用推荐配置加 `mouse.scroll`，步骤要人操作：先测一次空闲；反转与平滑都开、不滚，再测；连续滚 60 秒记 CPU 与回调的 P99、最长；关掉后 120 秒再测，核对活动归属、残留任务与本进程的拦截器数。`load.scroll` 是长截图的，不动。
  - `Packages/Toolkit/Tests/ReleaseMatrix/MatrixTests.swift`：加一条断言，`load.mouse` 的说明是「要人照步骤操作」，照现有 `load.scroll` 那一行；`Verification/StageReports/README.md`「固定组合」一段的重负载一行。
  - `README.md`：「首版之后另加了」补「鼠标」与链接；写一句滚不动时的三个办法。应用里没有帮助页，设置页与 README 就是说明所在，不新建帮助页。
  - `Services/ScrollEvents`：若还没有，给回调耗时的直方图一个内部读取口，供「正在运行」页的诊断与验收读数。只有次数与耗时，不含应用。
- 不许碰：已有组合的步骤与旧报告；预算数字本身（超了就报告，不放宽）。
- 可参照：`combos.json` 里 `load.gif` 的写法。

要点：

- 不跑真机测量。T12 不派，第 11 节要真机才有的数写「没有验证」。这里只保证工具认得组合、测得出数。
- 微基准用替身端口喂 10 万格：判定加改写的耗时 P99 在规格上限的一半以内。结果打印出来，不把具体毫秒写成会随机器波动的断言，只断言上限。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(ReleaseMatrix|ScrollEventsTests)\.'` 通过，输出里有微基准的数
- [ ] `swift run --package-path Packages/Toolkit stagecheck list` 列出 `load.mouse`，写着「要人照步骤操作」，不是「未交付」
- [ ] `cut --combo build.dictation --into <目录>` 与 `cut --without MouseScroll --into <目录>` 各能编译一份，两份里都没有 `MouseScroll`。`load.mouse` 不用单独构建，拿它去裁会报错，这是对的
- [ ] README 的链接点得开，文字没有禁用词
