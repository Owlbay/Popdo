# T03 文档与画板

指派：sonnet　　依赖：T01、T02

背景：几处长期文档写着旧的行为，不改会误导后面的人。

范围：

- `specs/native-toolkit/spec.md` 的 PLG-02：「尚未配置时显示」改成翻译的两项开着就显示。
- `specs/native-toolkit/design/translate.md` 讲两个行尾按钮的那一行；`design/host.md` 讲「添加服务」两步的那一段；`design/providers.md` 按需要补 `keys`。
- `specs/free-translation/spec.md` 的「申请入口」表：改成新网址，注明以本规格为准。
- `docs/status/device-tests.md` 的「服1」：做法改成从「翻译」页点「添加服务…」，加上核对「查看密钥」。不改结果栏，不改总项数。
- `docs/design/f_lang.py`：`LangAddForms` 里有链接的几格补「查看密钥」，照 `docs/design/README.md` 重新生成。
- `docs/README.md` 的规格表加一行。
- 不许碰：代码。

注意：`feat/about-update` 也改了 `native-toolkit/spec.md`、`docs/status/device-tests.md`、`docs/README.md`，只改点名的几行，免得合并时冲突。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过
- [ ] `grep -n '尚未配置时显示「添加服务」' specs/native-toolkit/spec.md` 没有结果
- [ ] 画板与实际的表单图对过
