# F29 单独构建与逐个去掉组件

归属：底座　　指派：opus　　依赖：F26、F27

规格 A32、9.3 与 MOD 一节要求组件能单独构建、能逐个去掉。`stagecheck cut` 实跑：`build.translate-youdao` 通过；`build.dictation` 与 `build.translate-model` 编不过。

- 已知原因：`Cutout.apply` 看到登记文件还导入别的插件目标，就按「几家共用」只删几行；`…/Common` 也被算进去，于是 `SpeechExternal+Registration.swift`、`Vendors+Registration.swift` 剩下半截。只剩 Common 的登记文件应整份去掉。先在 `ReleaseMatrix` 里写出会失败的用例，再改。
- 五个单独构建组合（听写、系统翻译、模型翻译、DeepL、有道）都实跑 `cut` 通过；听写那份里没有录屏与实时采集的目标。
- 逐个去掉：`combos.json` 里每个组件各实跑一次 `cut --without <它的 modules>`，都能构建。编不过的，是裁剪规则的问题就改规则，是别处越界依赖就按 design.md 第 2 节改依赖。越界要动到设计的写进报告，不自己拍板。
- 在裁剪后的拷贝里跑留下的包测试：听写、有道、模型三份各跑自己的目标，证明不带别家也能走完模拟流程。拷贝里跑不了的，说明原因。
- 加一条便宜的常驻用例：对全部组合与每个组件，裁剪后没有半截登记文件、`Plugins.swift` 里没有悬空的名字。不能每次都真的构建。

## 完成标准

- [ ] 五个组合与逐个去掉的结果逐条写进报告，附退出码。
- [ ] 常驻用例在改回旧规则时会失败。
- [ ] 完整应用的登记与行为不变。
