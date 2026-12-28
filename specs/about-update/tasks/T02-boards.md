# T02 画板：关于页、菜单一行、首次窗口一行

指派：sonnet　　依赖：无

背景：界面照画板做。

范围：新建 `docs/design/f_about.py`，在 `docs/design/run.py` 登记，更新 `docs/design/README.md`；`boards.md` 由脚本生成。不动别的画板。照 `docs/design/f_mouse.py` 的写法。

画什么：规格第 1 节八种状态、第 7 节各条错误、不能替换时的样子、「更新后要重新允许权限」那一行；菜单多出「更新到 0.3.0」；首次窗口多出「自动检查更新」。深浅各一份，关于页另画一张英文。

完成标准：
- [ ] `python3 docs/design/run.py` 没有「超界」与标签错误
- [ ] 文字与规格第 1、2、7 节一致
