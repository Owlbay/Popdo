# K04 快捷键中心重新核对

指派：opus　　依赖：无

背景：`HotkeyCenter` 对已经注册成功、或已经记了失败的绑定不再核对（`align` 里 `if registered[id] == binding || failures[id] != nil { continue }`）。记了失败的键只试一次：占着键的那个应用退出了、用户在系统设置里把那一项关了，这边还一直写着「已被占用」。这张卡加一个重新核对的入口（规格第 5 节末尾、F5、决策 22），快捷键页出现时和新面板打开时调用。

范围：

- 要改：`Packages/Toolkit/Sources/Core/Hotkeys/HotkeyCenter.swift`、`Packages/Toolkit/Tests/HotkeysTests/HotkeyTests.swift`（套件「快捷键」）；测试替身不够用时改 `Packages/Toolkit/Sources/TestSupport/FakeRegistrar.swift`。
- 不许碰：`CarbonHotkeys.swift` 的注册方式、`CarbonTests.swift`（套件「系统注册」会向系统注册真实的键）、`Contracts`、应用层、保存绑定的格式、`BindingState` 的定义。
- 可参照：同文件里的 `align`、`refusal`、`refresh`。

要点：

- 新增一个公开的重新核对方法，只做一件事：**记了失败的绑定，各再试一次**，规则与启动时相同（先查合不合规，再向系统注册）。成功就变为生效；仍不行就保持原来的失败原因。
- **已注册成功的绑定一律不动。** 不注销，不重新注册，也不因为它的键现在落在系统保留键里而撤下。面板是只读的，打开它不能让一个原本能用的键变得不能用；没有名称的保留键是否真的拦键也还没有验证。它与系统的键是否相同，由快捷键目录（K05）去比，不归这里。
- 一次核对里系统保留键最多读一次（现在每查一个绑定就读一次，首次读要几十毫秒）。
- **不动保存的绑定**。用户设的键原样留着，只改「现在生效不生效」。
- 正在录入（`isRecording`）时不核对。
- 结果没有变化时不发变化通知；有变化时走现有的通知，界面照常刷新。
- 启动时的规则（保存过的键不合规就不注册、记为 `.reserved`）是现状，这张卡不改。没有名称的保留键该不该拦是开放问题 5。
- 新增的测试都用测试替身里的假注册器，不向系统注册真实的键。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `swift test --package-path Packages/Toolkit --filter 'HotkeysTests\.快捷键/'` 通过（只跑用假注册器的套件），新增至少五例：已注册的键后来落进保留键，核对后**仍在注册**、状态仍是生效、假注册器没有收到注销；因被占用失败的键对方放开后，核对后变为生效；因不合规失败的键，保留键里不再有它之后，核对后变为生效；什么都没变时不发通知；录入期间调用不做任何事
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' build-for-testing` 成功
- [ ] 统一跑（主会话，用户离开时）：`swift test --package-path Packages/Toolkit --filter HotkeysTests` 与 `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/快捷键设置 -only-testing:AppTests/固定按键` 通过（原有行为没变）
