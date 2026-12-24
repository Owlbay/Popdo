# F04 入口面、公共部分与后台恢复

归属：框架　　指派：opus　　依赖：F01、F03

照哪些画板：LangSetTrans（公共部分的动作排在组件之前）、RecMenu（暂停或继续）

另注：现有六个宿主入口、三个交接入口的行为不变；截图组件只在「编辑」「钉住」的 `entries` 里各加一个 `.resultPanel`，「钉住」另加 `.service`（系统服务菜单的「钉住所选文字」，T26 要用）。

背景：组件自己的面板要能发起交接并重新发起自己的动作；翻译面板、录制的暂停与停止属于没有开关的插件公共部分；剪贴板历史、目录索引、窗口吸附、录屏恢复要在启动后与开启后恢复（[框架扩展设计](../design/framework.md) E1 至 E4、E10 的路由部分）。

范围：`Sources/Core/CommandRouting/CommandRouter.swift`、`Sources/Core/PluginRuntime/PluginRuntime.swift`、`Sources/Core/CapabilityAccess/CapabilityRegistry.swift`、`Sources/TestSupport/RouterBench.swift`、`App/Shell/ResumeDriver.swift`（新）、`Plugins/Capture/{Editor,Pin}` 清单里的两处 `entries`（共三个词）、`Composition.swift` 的接线（不超过五行）及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：MOD-01、CTL-04、CTL-05、CTL-08、XFR-01 至 XFR-05、PLG-02、SES-03。

完成标准（[功能需求文档](../spec.md) A30 A32 A38）

- [ ] 组件经交接以 `.resultPanel`、`.pipeline` 或自己清单 `surfaces` 里的入口取动作、发起动作成功；用别的组件的 `surfaces`、用 `.menu`、`.settings`、`.resume` 都被拒；`actions` 仍不含调用方自己的动作，`perform` 可以发起自己的动作。
- [ ] 没有声明的陌生入口仍按外部入口处理：空输入与带副作用的动作被拒（CTL-08 的原有测试不改而通过）。清单 `surfaces` 里写了 `.intake` 的组件，从 `.intake` 进来的空输入与带副作用的动作照样被拒（保留入口的剔除在 `Catalog`，这里只验路由读的是剔除后的集合）。
- [ ] 公共部分：同插件任一普通组件开着即可用，全关即不可用并走完整停用流程（账上为零）；`SwitchBook` 不记它；它的 `.control` 动作作用于同插件最近的会话，`.control(.pause)` 在会话已暂停时改发 `.resume`。
- [ ] 公共部分跟着停：关掉插件里最后一个开着的普通组件（单个关、整功能关、退出三条路）时，公共部分的未保存项一并被问到、它的 `shutdown()` 被调、账上为零；用户在未保存询问里留下了一个普通组件时按剩下的重算，公共部分不停。公共部分释放失败时，同插件的组件 `enable` 抛同一个错，`release(_:)` 成功后才能开。
- [ ] `PluginRuntime.stop(_:)`：只停实例、不动开关（等在途调用、`shutdown()`、查账），对公共部分与普通组件都可用；之后第一次调用照常重建实例。
- [ ] `CapabilityRegistry.service(_:for:)`：不查清单，记在传入的 Owner 名下，没登记返回 nil；组件从 `ComponentContext` 仍只能取到清单里声明的。
- [ ] 后台恢复：启动完成（非恢复模式）、组件被开启后、`stop(_:)` 之后由发起方要求时，对清单写了 `resume` 的组件先调 `wantsResume`（经 `ComponentHost.type(of:)` 取类型，不创建实例），为假时不创建实例，为真时以 `.resume` 入口发起；恢复模式不调；同一次启用只发一次。
- [ ] `.resume` 入口没有人在场：动作缺权限时不请求，按 `.needsPermission` 失败；动作的副作用里有采屏、录音、实时采集、联网或控制其他应用的 `.notAccepted`；只有 `readsClipboard` 的放行。
- [ ] resume 动作做完登记即返回：用一个在 resume 动作里开始常驻工作的测试组件，断言调用返回后 `center.sessions` 里没有它，前台没有被占着。
- [ ] `.settings`、`.resume` 进来的调用失败只走 `onUnattendedFailure`，不走 `onFailure`。
- [ ] `center.activities` 只问已存在的实例、按目录次序；搜索的 `searchSources`、`search`、`liftSearch`、`searchEnded` 落地：关着的组件不在来源里，首次查询才创建实例，`liftSearch` 不创建实例，Owner 作废后到达的批次被丢弃。
- [ ] 变异检验：去掉「只认调用方自己的 `surfaces`」、去掉 `wantsResume` 的判断、让公共部分在同插件全关后仍可用、去掉「公共部分跟着停」、去掉 `.resume` 入口对副作用的拦截，对应测试都失败。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
