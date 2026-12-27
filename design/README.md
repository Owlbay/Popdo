# 界面设计稿

Popdo（画板里还写着旧名「一下 Tap」）全部界面的设计源文件，2026-12-23 由用户选定。开发照这里的图做，规格以 [specs/interface/spec.md](../specs/interface/spec.md) 为准。

```bash
python3 design/run.py
```

生成到 `build/design/`（不入库）：`png/all/<名称>.png` 是每张画板，`project/` 是画布用的网页。脚本会检查文字截断、超出画板和标签配对，有问题会列出来。只看一组时用 `python3 design/show.py f_clip`。

| 文件 | 内容 |
|---|---|
| [boards.md](boards.md) | 画板清单，由脚本生成 |
| `lib.py` | 配色、图标、按钮、开关等基础控件 |
| `brand.py`、`simple.py`、`marks.py`、`names.py` | 名称、logo、应用图标、菜单栏图标 |
| `ui.py`、`ui2.py`、`base1.py`、`f_base.py` | 设置、搜索、菜单、首次打开、截图、编辑、贴图 |
| `f_search.py` | 搜索补充：选目录、筛选、固定、找不到时的说法（[规格](../specs/search-extras/spec.md)，草稿） |
| `f_long.py` `f_clip.py` `f_lang.py` `f_mic.py` `f_rec.py` `f_win.py` `f_keys.py` | 长截图、剪贴板、识字与翻译、语音输入、录制、窗口布局、全部快捷键 |
| `f_mouse.py` | 鼠标滚动：设置页、出错的样子、首次打开、菜单 |
| `copy-audit.json` | 改版前 635 条界面文字的盘点：留、缩、删，以及改后写法 |
| `run.py`、`show.py`、`tools.py`、`snap.swift`、`sheet.swift` | 生成与渲染 |

画板里的人名、文件名、网址和账号都是虚构的。
