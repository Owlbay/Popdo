# T17 听写

指派：sonnet　　依赖：T02、T03、T06、T07、T08

范围：`Plugins/Speech/Dictation`，100 处；`Speech/Common`、`Speech/Insert` 没有字，只从清单里删掉。`Speech/External` 归 T23。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 浮条宽 340 或 420（`StripView.swift:90`），右侧约 90；`Release to Stop` 要 97。先缩短英文，再考虑按内容变宽；录音时宽度不能跳。
- 语言选单里的语言名跟界面语言，默认语言跟系统（T06 已分开）。
- `Wording.swift:109`、`Settings/SettingsView.swift:31-32` 的「辅助功能」引用 T06 给的写法，不自己写。
- 识别出来的文字、拼字规则（`SpokenText.swift`）不动。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^SpeechDictationTests\.'` 通过或记待补，其中有英文下浮条每种状态不截断的用例
