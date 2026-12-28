# 用词表

状态：已定。用户 2026-12-25 看过需要拿主意的 12 个名字，全部按推荐定；其余照规格草案与苹果的说法。看过中英对照页后，用户 2026-12-26 又定了三处：微软翻译、命令的「固定」、Esc 取消。以后要改先问用户。

规格第 8 节的用词从这里取。写英文之前先查这张表：表里有的整条照抄，没有的照文末「写法」自己写，不另起叫法。

例：要给截图工具栏的「钉住」配英文，在第 1 节「截图与贴图」里找到「钉住 → Pin」，照抄；顺带看到别名 `stick, keep on top…`，填进同一个动作的 `synonyms`。

## 怎样读这张表

给人和给检查（T02）都是同一套规矩：

- 表头同时有「中文」和「英文」两列的才是词条；别的表只给人看。列按表头的名字找，不按第几列。
- 第 1、2 节里一个中文只出现一次，中文原文就是键。第 3 节「同字不同义」有「键名」列，用 `tr(key:)`；「用在哪」里列出的位置照第 3 节，同一个中文在别处仍用第 1、2 节的英文。
- `%@`、`%lld` 是占位，与翻译表里的写法相同。` ／ ` 两边是单数和复数。
- 英文别名用 `, ` 隔开。`—` 是没有。
- 「来源」是这个词在哪条分支的代码里：`main` 是 `4ee0a51`，其余还没合入。
- 禁用词（plugin、enable 等）只查「英文」「英文别名」两列，说明文字里会提到它们。

## 1 功能、组件、动作

「宽」是英文在 13 号系统字体下的点数。写了 **超宽** 的，按那个位置真正的字号算：

| 位置 | 可用 | 依据 |
|---|---|---|
| 首次打开的用途（功能名，中粗） | 62 | `PurposeView.swift:70` |
| 设置侧栏（功能名，13 号） | 106，已扣掉警告三角 | 规格第 11 节 |
| 布局设置的格子（12 号） | 80；窗口缩到最窄时 54 | `LayoutTab.fitting`，最多 7 列，放不下时减列 |
| 应用预设表（12 号，3 列） | 约 76；键帽多一个修饰键时约 64 | `ShortcutsPage.swift:274、287`，由常量推算 |
| 搜索的动作列表（13 号） | 136 | 规格第 11 节 |

布局格子在窗口缩到最窄（54）时，英文只有 Center、Restore、Maximize、Left Half、Top Half、Top Left 放得下；中文的「左三分之二」那时也放不下。两种语言都是放不下就减列，默认宽度下仍是 7 列。

菜单跟着字变宽；搜索结果行、功能页和快捷键页的动作行按常量估算都放得下最长的一条；截图、编辑、贴图的工具条只有图标，名称在悬停提示里。所以这几处不标。

只有动作有别名，功能和组件没有。搜不到的动作（内部用、只在设置里出现）也不配。

「用在哪」里的「短名」是同一个动作在某个入口里换的叫法，`@` 后面是入口。

### 宿主与搜索面板

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| Popdo | Popdo | 组件 `host` | — | 39 | main | 产品名，不翻译 |
| 搜索 | Search | 功能 `search`；动作 `host.search` | find, command palette, launcher, spotlight | 43 | main | — |
| 设置… | Settings… | 动作 `host.settings` | preferences, options, open settings | 61 | main | — |
| 管理功能… | Manage Features… | 动作 `host.plugins` | features, extensions, add-ons | 115 | main | 中文别名「插件中心」不对译，英文不出现 plugin |
| 首次设置… | Set Up Popdo… | 动作 `host.welcome` | setup, welcome, getting started, onboarding | 94 | main | “First-Time Setup…” 不像命令 |
| 退出 | Quit | 动作 `host.quit`；固定键 `host.window.quit`、`host.search.quitApp` | exit, close app | 26 | main | 退出应用一律 Quit；「退出当前一步」用 Back Out |
| 深色 | Dark | 动作 `host.appearance.dark` | night, dark mode, dark theme | 29 | feat/search-navigation | 和「外观」选项里的「深色」同一个词 |
| 浅色 | Light | 动作 `host.appearance.light` | day, light mode, light theme | 31 | feat/search-navigation | 和「外观」选项里的「浅色」同一个词 |
| 外观跟随系统 | Match System Appearance | 动作 `host.appearance.system` | auto appearance, system theme | 163 | feat/search-navigation | 「跟随系统」见第 2 节 |
| 更换主题… | Change Theme… | 动作 `host.appearance.theme` | theme, appearance, skin, colors, dark, light | 103 | feat/search-navigation | — |
| 打开图片… | Open Image… | 动作 `intake.open` | choose image, pick image | 84 | main | — |
| 使用剪贴板图片 | Use Clipboard Image | 动作 `intake.clipboard` | paste image | 127 | main | — |
| 选择 | Select | 固定键 `host.search.up`、`host.search.down`；工具 `capture.editor.select` | previous, next, move | 39 | main | 编辑工具「选择」也用它 |
| 执行 | Run | 固定键 `host.search.run` | open, launch | 24 | main | — |
| 更多动作 | More Actions | 固定键 `host.search.actions`、`clipboard.history.key.more` | actions menu | 80 | main | 动作一律 Action |
| 返回 | Back | 固定键 `host.search.back` | cancel, close search | 30 | main | — |
| 预览 | Preview | 固定键 `host.search.look`、`host.search.lookInActions` | Quick Look | 48 | main | 苹果的说法是 Quick Look，留作别名；实时采集里的「预览」也用这个词，Quick Look 说不通 |
| 在访达中显示 | Show in Finder | 固定键 `host.search.showInFinder` | reveal in Finder, open enclosing folder | 90 | main | 系统同名命令 |
| 复制路径 | Copy Path | 固定键 `host.search.copyPath` | file path, copy as pathname | 63 | main | — |
| 撤销 | Undo | 固定键 `host.window.undo`、`capture.editor.key.undo`、`host.search.undo` | — | 33 | main | 系统同名命令 |
| 重做 | Redo | 固定键 `host.window.redo`、`capture.editor.key.redo` | — | 32 | main | 系统同名命令 |
| 剪切 | Cut | 固定键 `host.window.cut` | — | 22 | main | 系统同名命令 |
| 复制 | Copy | 固定键 `host.window.copy`、`capture.editor.key.copy`、`capture.pin.key.copy` 等 7 处 | — | 32 | main | 系统同名命令 |
| 粘贴 | Paste | 固定键 `host.window.paste` | — | 34 | main | 系统同名命令 |
| 全选 | Select All | 固定键 `host.window.all` | — | 57 | main | 系统同名命令 |
| 查找 | Find | 固定键 `host.window.find` | search | 26 | main | 本页内找东西用 Find，搜索面板用 Search；也是快捷键页的组名 |
| 关闭窗口 | Close Window | 固定键 `host.window.close` | — | 87 | main | 系统同名命令 |
| 打开方式 | Open With | 固定键 `host.search.openWith` | other app, choose app | 65 | feat/search-navigation | 系统同名命令 |
| 在终端打开 | Open in Terminal | 固定键 `host.search.terminal` | command line, shell | 102 | feat/search-navigation | — |
| 显示简介 | Get Info | 固定键 `host.search.info` | file info | 49 | feat/search-navigation | 系统同名命令 |
| 复制文件 | Copy File | 固定键 `host.search.copyFile` | — | 57 | feat/search-navigation | — |
| 移到废纸篓 | Move to Trash | 固定键 `host.search.trash` | delete file | 86 | feat/search-navigation | 系统同名命令 |
| 进入 | Go Into Folder | 固定键 `host.search.enter`、`host.search.enterDown` | open folder, enter folder | 86 | feat/search-navigation | 不用 Open：同一个列表里已有「打开」，那是用访达打开 |
| 回上一级 | Enclosing Folder | 固定键 `host.search.parent`、`host.search.parentUp`、`host.search.parentDelete` | parent folder, up one level | 101 | feat/search-navigation | 访达「前往」菜单的说法 |
| 换模式 | Switch Mode | 固定键 `host.search.nextMode`、`host.search.previousMode` | next category, previous category | 93 | main | 原为「换类别」，由[搜索模式](../search-modes/spec.md)改 |
| 换一组 | Switch Group | 固定键 `host.search.groupUp`、`host.search.groupDown` | next group, previous group | 82 | feat/search-navigation | 上下两个键共用，不写 Next |
| 执行第 %lld 条 | Run Result %lld | 固定键 `host.search.pick*` | — | 95 | feat/search-navigation | ⌘1 到 ⌘9；数字是序号，不要千分位 |

### 截图与贴图

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| 截图 | Screenshot | 功能 `capture`；组件 `capture.shot` | — | 69 | main | 功能名；动作一律用 Capture 开头，见下。**超宽**：首次打开的用途 71，可用 62，超 9 |
| 区域截图 | Capture Area | 动作 `capture.shot.region` | screenshot, screen capture, snip, screen shot, grab | 80 | main | 只有它带单独的 screenshot 作别名，保证搜它时排第一 |
| 窗口截图 | Capture Window | 动作 `capture.shot.window` | window screenshot, snip window | 101 | main | — |
| 全屏截图 | Capture Screen | 动作 `capture.shot.display` | full screen screenshot, whole screen, entire screen | 95 | main | — |
| 3 秒后区域截图 | Capture Area in 3 Seconds | 动作 `capture.shot.region.after3` | delayed screenshot, timer, countdown | 162 | main | — |
| 5 秒后区域截图 | Capture Area in 5 Seconds | 动作 `capture.shot.region.after5` | delayed screenshot, timer, countdown | 162 | main | — |
| 从中央开始 | Start from Center | 固定键 `capture.shot.key.center` | — | 106 | main | — |
| 换屏 | Switch Display | 固定键 `capture.shot.key.switchScreen` | — | 89 | main | 屏幕设备一律 Display；屏幕内容用 Screen |
| 移动 1 像素 | Move 1 Pixel | 固定键 `capture.shot.key.move.up`、`capture.shot.key.move.down`、`capture.shot.key.move.left`、`capture.shot.key.move.right` | — | 75 | main | 四个方向键共用 |
| 取消 | Cancel | 固定键 `capture.shot.cancel`；短名 `ocr.text.stop@settings` | — | 42 | main | — |
| 保存 | Save | 固定键 `capture.editor.key.save`、`capture.scroll.save`、`capture.shot.key.save` 等 5 处 | — | 30 | main | 另一个意思「保存多久」见第 3 节 |
| 长截图 | Scrolling Capture | 组件 `capture.scroll`；动作 `capture.scroll.start` | scrolling screenshot, long screenshot, full page capture | 105 | main | 组件与动作同名 |
| 关闭 | Close | 固定键 `capture.pin.key.close`、`capture.scroll.close`、`capture.scroll.escape` 等 7 处 | — | 35 | main | 关窗、关提示、关贴图。关掉功能见第 3 节 |
| 贴图 | Pin | 组件 `capture.pin` | — | 19 | main | 东西的名字；复数 Pins |
| 钉住 | Pin | 动作 `capture.pin.pin` | stick, keep on top, always on top, float | 19 | main | 动作的名字。没有搜索入口，搜不到它本身 |
| 从剪贴板钉住 | Pin from Clipboard | 动作 `capture.pin.fromClipboard` | pin, pin clipboard, stick, keep on top | 113 | main | 只有它带单独的 pin 作别名，保证搜它时排第一 |
| 隐藏全部贴图 | Hide All Pins | 动作 `capture.pin.hideAll` | hide pins | 76 | main | — |
| 显示隐藏的贴图 | Show Hidden Pins | 动作 `capture.pin.restoreAll` | show pins, restore pins, unhide | 110 | main | — |
| 显示 | Show | 短名 `capture.pin.restoreAll@settings` | — | 34 | main | 「显示隐藏的贴图」在「正在运行」页的短名 |
| 用键盘操作贴图 | Control Pins with Keyboard | 动作 `capture.pin.focus` | select pin, switch pins, focus pins | 164 | main | — |
| 取消鼠标穿透 | Turn Off Click-Through | 动作 `capture.pin.cancelThrough` | click-through, make pins clickable, pins not clickable | 139 | main | 穿透一律 Click-Through |
| 关闭全部贴图… | Close All Pins… | 动作 `capture.pin.closeAll` | close pins, remove pins | 93 | main | — |
| 全部关闭… | Close All… | 短名 `capture.pin.closeAll@settings` | — | 64 | main | 「关闭全部贴图…」在「正在运行」页的短名 |
| 拖放架 | Shelf | 组件 `capture.shelf` | — | 31 | feat/capture-shelf | 功能页、菜单栏那一行、旁白的名称 |
| 放上拖放架 | Add to Shelf | 动作 `capture.shelf.add` | drop shelf, screenshot shelf, drag and drop, clothesline | 74 | feat/capture-shelf | — |
| 显示或隐藏拖放架 | Show or Hide Shelf | 动作 `capture.shelf.toggle` | drop shelf, screenshot shelf, drag and drop, clothesline | 115 | feat/capture-shelf | — |
| 用键盘操作拖放架 | Control Shelf with Keyboard | 动作 `capture.shelf.focus` | — | 169 | feat/capture-shelf | — |
| 清空拖放架 | Clear Shelf | 动作 `capture.shelf.clear` | — | 66 | feat/capture-shelf | — |
| 清理拖放架的临时图片 | Clean Up Temporary Shelf Images | 动作 `capture.shelf.sweep`（内部，不显示） | — | 206 | feat/capture-shelf | — |

### 编辑

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| 编辑 | Markup | 组件 `capture.editor`；动作 `capture.editor.open`；固定键 `clipboard.history.key.edit` | annotate, edit image, crop, pixelate, redact | 46 | main | 苹果的「标记」就叫 Markup，既当功能名也当按钮。菜单栏的「编辑」见第 3 节 |
| 编辑剪贴板图片 | Mark Up Clipboard Image | 动作 `capture.editor.openClipboard` | annotate clipboard, edit clipboard image, crop, pixelate, redact | 154 | main | 动词分写 Mark Up |
| 打开图片编辑… | Mark Up Image… | 动作 `capture.editor.openFile` | annotate image, edit image, open image, crop, pixelate, redact | 103 | main | 中文说「打开」，英文动词 Mark Up 加 … 已经说明会先选图 |
| 画笔 | Pen | 动作 `capture.editor.pen` | — | 23 | main | — |
| 荧光笔 | Highlighter | 动作 `capture.editor.highlight` | — | 67 | main | — |
| 马赛克 | Pixelate | 动作 `capture.editor.mosaic` | — | 48 | main | 不用 Mosaic：英文里更像拼图 |
| 遮挡 | Redact | 动作 `capture.editor.redact` | — | 43 | main | 涂成实色、不可还原；与 Pixelate 分清 |
| 直线 | Line | 动作 `capture.editor.line` | — | 26 | main | — |
| 箭头 | Arrow | 动作 `capture.editor.arrow` | — | 36 | main | — |
| 矩形 | Rectangle | 动作 `capture.editor.rectangle` | — | 61 | main | — |
| 椭圆 | Ellipse | 动作 `capture.editor.ellipse` | — | 40 | main | — |
| 文字 | Text | 动作 `capture.editor.text` | — | 26 | main | — |
| 编号 | Number | 动作 `capture.editor.number` | — | 49 | main | — |
| 裁剪 | Crop | 动作 `capture.editor.crop` | — | 30 | main | — |
| 水印 | Watermark | 动作 `capture.editor.watermark` | — | 66 | feat/capture-shelf | 编辑工具 |
| 在窗口中编辑 | Mark Up in Window | 短名 `capture.editor.open@pinMenu` | — | 117 | feat/capture-shelf | 贴图菜单里另开编辑窗口 |
| 选用「%@」 | Use “%@” | 固定键 `capture.editor.key.tool.*` | — | 64 | main | %@ 是上面的工具名 |
| 选图片 | Choose Image | 固定键 `capture.editor.key.pickImage` | — | 87 | main | — |
| 复制并关闭 | Copy and Close | 固定键 `capture.editor.key.copyAndClose` | — | 96 | main | — |
| 删除选中的标注 | Delete Selected Markup | 固定键 `capture.editor.key.delete` | — | 146 | main | — |
| 确认裁剪，或修改选中的文字 | Apply Crop, or Edit Selected Text | 固定键 `capture.editor.key.crop` | — | 201 | main | — |
| 退出当前一步，或关闭 | Back Out One Step, or Close | 固定键 `capture.editor.key.escape` | — | 173 | main | — |
| 实际大小 | Actual Size | 固定键 `capture.editor.key.actualSize` | — | 68 | main | 系统同名命令 |
| 适合窗口 | Zoom to Fit | 固定键 `capture.editor.key.fit` | — | 70 | main | — |
| 向左移动标注或裁剪范围（加 ⇧ 移 10 像素） | Move Markup or Crop Area Left (Hold ⇧ for 10 Pixels) | 固定键 `capture.editor.key.move.left` | — | 325 | main | 代码里拼「向%@」，T12 拆成四个整句，照这里写 |
| 向右移动标注或裁剪范围（加 ⇧ 移 10 像素） | Move Markup or Crop Area Right (Hold ⇧ for 10 Pixels) | 固定键 `capture.editor.key.move.right` | — | 333 | main | 代码里拼「向%@」，T12 拆成四个整句，照这里写 |
| 向下移动标注或裁剪范围（加 ⇧ 移 10 像素） | Move Markup or Crop Area Down (Hold ⇧ for 10 Pixels) | 固定键 `capture.editor.key.move.down` | — | 335 | main | 代码里拼「向%@」，T12 拆成四个整句，照这里写 |
| 向上移动标注或裁剪范围（加 ⇧ 移 10 像素） | Move Markup or Crop Area Up (Hold ⇧ for 10 Pixels) | 固定键 `capture.editor.key.move.up` | — | 318 | main | 代码里拼「向%@」，T12 拆成四个整句，照这里写 |
| 裁剪时把右下角向左移 | Move Lower-Right Crop Corner Left | 固定键 `capture.editor.key.resize.left` | — | 216 | main | 同上 |
| 裁剪时把右下角向右移 | Move Lower-Right Crop Corner Right | 固定键 `capture.editor.key.resize.right` | — | 224 | main | 同上 |
| 裁剪时把右下角向下移 | Move Lower-Right Crop Corner Down | 固定键 `capture.editor.key.resize.down` | — | 226 | main | 同上 |
| 裁剪时把右下角向上移 | Move Lower-Right Crop Corner Up | 固定键 `capture.editor.key.resize.up` | — | 209 | main | 同上 |

### 剪贴板

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| 剪贴板 | Clipboard | 功能 `clipboard` | — | 59 | main | 功能名 |
| 历史 | History | 组件 `clipboard.history` | — | 44 | main | 「剪贴板」页里的组件名 |
| 剪贴板历史 | Clipboard History | 动作 `clipboard.history.open` | copy history, paste history, clipboard manager, copied items | 106 | main | 也是固定按键页的界面名 |
| 暂停记录 | Pause Clipboard History | 动作 `clipboard.history.pause` | stop recording clipboard | 146 | main | 不写 Pause Recording：会读成暂停录屏 |
| 继续记录 | Resume Clipboard History | 动作 `clipboard.history.resume` | restart clipboard history | 158 | main | — |
| 暂停或继续记录 | Pause or Resume Clipboard History | 动作 `clipboard.history.toggle` | — | 214 | main | 只在快捷键页出现 |
| 开始记录 | Start Clipboard History | 动作 `clipboard.history.watch` | — | 139 | main | 同时是开启确认里的按钮 |
| 清除剪贴板历史 | Clear Clipboard History | 动作 `clipboard.history.clear` | — | 142 | main | 只在设置里出现，搜不到 |
| 复制为纯文本 | Copy as Plain Text | 固定键 `clipboard.history.key.copyPlain` | — | 111 | main | — |
| 收藏 | Star | 固定键 `clipboard.history.key.favorite` | — | 25 | main | 图标就是星；Favorites 已给「常用」。表示状态时见第 3 节 |
| 删除 | Delete | 固定键 `clipboard.history.key.delete` | — | 40 | main | 也是 ⌫ 键念出来的名字 |

### OCR 与翻译

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| OCR | OCR | 功能 `ocr`；组件 `ocr.text`；动作 `ocr.text.recognize` | — | 28 | main | 功能名与各处按钮共用，见第 3 节下面的说明 |
| 截图 OCR | Recognize Text in Area | 动作 `ocr.text.region` | OCR, extract text, text recognition, live text, read text, QR code, scan code | 138 | main | — |
| 框选取字并复制 | Copy Text from Area | 动作 `ocr.text.quickCopy` | grab text, quick OCR, OCR to clipboard | 124 | main | — |
| 框选公式转 LaTeX | Copy Formula as LaTeX | 动作 `ocr.text.formula` | formula recognition, math formula | — | main | 与「框选取字并复制」一个句式 |
| 识别公式 | Recognize Formula | 任务名 | — | — | main | 只出现在诊断里 |
| 识别剪贴板图片 | Recognize Clipboard Image | 动作 `ocr.text.clipboard` | OCR clipboard, clipboard text | 166 | main | — |
| 校对 | Review Text | 动作 `ocr.text.review` | — | 72 | main | 看着原图核对文字；不用 Proofread，那是改文章 |
| 识别文字 | Recognize Text | 动作 `ocr.text.lines` | — | 92 | main | OCR 的内部一步，也是任务名 |
| 取消 OCR | Cancel OCR | 动作 `ocr.text.stop` | — | 72 | main | 只在「正在运行」页，按钮只写「取消」 |
| 翻译 | Translate | 功能 `translate`；组件 `translate.panel`；动作 `translate.image`；固定键 `translate.key.run` | — | 56 | main | 功能名、组件名、按钮共用。草案的 Translation 不能当按钮；苹果自己的应用也叫 Translate |
| 文字翻译 | Translate Text | 动作 `translate.text` | translation, translate selection, translate selected text | 85 | main | — |
| 作为原文翻译 | Translate as Source Text | 短名 `translate.text@intake` | — | 149 | main | 「文字翻译」在拖入列表里的叫法 |
| 翻译所选文字 | Translate Selected Text | 短名 `translate.text@service` | — | 142 | main | 「文字翻译」在系统服务里的叫法，与第 4 节相同 |
| 截图翻译 | Translate Text in Area | 动作 `translate.shot` | translate screenshot, screen translation, translate image | 131 | main | 与「截图 OCR」一个句式 |
| 系统翻译 | System Translation | 组件 `translate.system` | — | 116 | main | 指 macOS 自带的翻译 |
| 模型翻译 | AI Translation | 组件 `translate.model` | — | 83 | main | 用大模型翻译。Model Translation 英文读不通 |
| 翻译接口 | Translation API | 组件 `translate.api` | — | 91 | main | 各家翻译服务的接口 |

### 语音输入

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| 语音输入 | Dictation | 功能 `speech` | — | 55 | main | 功能名 |
| 听写 | Dictation | 组件 `speech.dictation`；动作 `speech.dictation.start` | voice typing, speech to text, voice input, hold to talk | 55 | main | 组件与动作。和「语音输入」说的是同一件事 |
| 复制或插入 | Copy or Insert | 固定键 `speech.dictation.key.deliver` | — | 86 | main | — |
| 放弃 | Discard | 固定键 `speech.dictation.key.discard` | — | 47 | main | — |
| 外接转写 | External Transcription | 组件 `speech.transcription` | — | 133 | main | 没有自己的开关，界面上看不到 |

### 录制

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| 录制 | Recording | 功能 `record` | — | 62 | main | 功能名、快捷键页的组名、录制条的旁白名。**超宽**：首次打开的用途 64，可用 62，超 2 |
| 视频 | Video | 组件 `record.video`；短名 `record.video.start@livePrep` | — | 35 | main | 组件名，也是准备条上「录屏」的短名 |
| 录屏 | Record Screen | 动作 `record.video.start` | record, screen recording, record video, capture video | 89 | main | 只有它带单独的 record 作别名。作权限名、作录下的内容的名字时见第 3 节 |
| 恢复没录完的视频… | Recover Unfinished Recordings… | 动作 `record.video.recover` | recover recording, restore recording | 200 | main | — |
| 动图 | GIF | 组件 `record.gif`；短名 `record.gif.start@livePrep` | — | 21 | main | 组件名，也是准备条上「录动图」的短名 |
| 录动图 | Record GIF | 动作 `record.gif.start` | GIF, animated GIF, screen to GIF | 67 | main | 作还没保存的内容的名字时见第 3 节 |
| 转成动图 | Convert to GIF | 动作 `record.gif.convert` | — | 88 | main | — |
| 视频转成动图… | Convert Video to GIF… | 动作 `record.gif.openFile` | video to GIF, make GIF | 136 | main | — |
| 打开视频… | Open Video… | 短名 `record.gif.openFile@livePrep` | — | 82 | main | 「视频转成动图…」在准备条上的短名 |
| 录制控制 | Recording Controls | 组件 `record.controls` | — | 117 | main | 公共部分，没有自己的开关 |
| 暂停或继续 | Pause or Resume | 动作 `record.pause` | pause recording, resume recording | 105 | main | — |
| 停止 | Stop | 动作 `record.stop` | stop recording, end recording, finish recording | 29 | main | — |
| 播放或暂停 | Play or Pause | 固定键 `record.gif.play`、`record.video.play` | — | 82 | main | — |

### 窗口

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| 窗口 | Windows | 功能 `windows` | — | 55 | main | 功能名、快捷键页的组名。菜单栏和单独一扇窗见第 3 节 |
| 窗口布局 | Window Layout | 组件 `windows.layout`；动作 `windows.sync` | — | 93 | main | 组件名 |
| 左半屏 | Left Half | 动作 `windows.leftHalf` | window left, snap left, tile left, split left | 52 | main | — |
| 右半屏 | Right Half | 动作 `windows.rightHalf` | window right, snap right, tile right, split right | 60 | main | — |
| 上半屏 | Top Half | 动作 `windows.topHalf` | window top, snap top, tile top | 51 | main | — |
| 下半屏 | Bottom Half | 动作 `windows.bottomHalf` | window bottom, snap bottom, tile bottom | 73 | main | — |
| 居中 | Center | 动作 `windows.center` | center window | 41 | main | — |
| 最大化 | Maximize | 动作 `windows.maximize` | fill screen, zoom window | 57 | main | 不用苹果的 Fill：别的窗口工具都叫 Maximize，也好搜 |
| 最大高度 | Maximize Height | 动作 `windows.maxHeight` | full height, stretch vertically | 101 | main | **超宽**：布局格子 94（12 号），可用 80，超 14 |
| 左上角 | Top Left | 动作 `windows.topLeft` | top left quarter, upper left | 50 | main | — |
| 右上角 | Top Right | 动作 `windows.topRight` | top right quarter, upper right | 58 | main | — |
| 左下角 | Bottom Left | 动作 `windows.bottomLeft` | bottom left quarter, lower left | 72 | main | — |
| 右下角 | Bottom Right | 动作 `windows.bottomRight` | bottom right quarter, lower right | 80 | main | — |
| 放大 | Make Larger | 动作 `windows.larger` | bigger window, grow window | 76 | main | 改窗口大小。看图时的放大、系统快捷键的「放大」见第 3 节 |
| 缩小 | Make Smaller | 动作 `windows.smaller` | smaller window, shrink window | 82 | main | 改窗口大小。看图时的缩小、系统快捷键的「缩小」见第 3 节 |
| 还原 | Restore | 动作 `windows.restore` | restore window, undo layout, original size | 47 | main | 窗口还原到排之前 |
| 左三分之一 | Left Third | 动作 `windows.firstThird` | first third | 59 | main | — |
| 中三分之一 | Center Third | 动作 `windows.centerThird` | middle third | 76 | main | — |
| 右三分之一 | Right Third | 动作 `windows.lastThird` | last third | 67 | main | — |
| 左三分之二 | Left Two Thirds | 动作 `windows.firstTwoThirds` | first two thirds | 94 | main | **超宽**：布局格子 88（12 号），可用 80，超 8。**超宽**：应用预设表 88（12 号），可用约 76，超 12 |
| 右三分之二 | Right Two Thirds | 动作 `windows.lastTwoThirds` | last two thirds | 102 | main | **超宽**：布局格子 95（12 号），可用 80，超 15。**超宽**：应用预设表 95（12 号），可用约 76，超 19 |
| 上三分之一 | Top Third | 竖屏 `windows.firstThird` | — | 58 | main | 竖屏上的叫法，也作查找别名 |
| 下三分之一 | Bottom Third | 竖屏 `windows.lastThird` | — | 80 | main | 同上 |
| 上三分之二 | Top Two Thirds | 竖屏 `windows.firstTwoThirds` | — | 93 | main | 同上 |
| 下三分之二 | Bottom Two Thirds | 竖屏 `windows.lastTwoThirds` | — | 115 | main | 同上 |
| 上一屏 | Previous Display | 动作 `windows.previousDisplay` | move to previous display, other monitor | 100 | main | **超宽**：布局格子 94（12 号），可用 80，超 14。**超宽**：应用预设表 94（12 号），可用约 64，超 30 |
| 下一屏 | Next Display | 动作 `windows.nextDisplay` | move to next display, other monitor | 76 | main | **超宽**：应用预设表 71（12 号），可用约 64，超 7 |
| 拖动吸附 | Drag to Snap | 动作 `windows.snapToggle` | window snapping, snap to edge, edge snapping | 80 | main | — |
| 布局面板 | Layout Panel | 动作 `windows.panel` | window layout, layout grid, tile windows | 78 | main | — |

### 搜索组件

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| 文件 | Files | 组件 `search.files` | — | 28 | main | 组件名、结果的分类名。单个文件见第 3 节 |
| 添加搜索目录… | Add Search Folder… | 动作 `search.files.addFolder` | add folder, index folder | 122 | main | 用户选的「目录」一律 Folder |
| 核对搜索目录 | Check Search Folders | 动作 `search.files.sync` | — | 133 | main | 启动后自动做，不进菜单和搜索 |
| 刷新搜索目录 | Refresh Search Folder | 动作 `search.files.refresh` | — | 135 | main | 只在设置里 |
| 重建目录索引 | Rebuild Folder Index | 动作 `search.files.rebuild` | — | 124 | main | 只在设置里 |
| 暂停目录索引 | Pause Folder Indexing | 动作 `search.files.pauseIndex` | pause indexing | 134 | main | — |
| 继续目录索引 | Resume Folder Indexing | 动作 `search.files.resumeIndex` | resume indexing | 146 | main | — |
| 清除目录索引 | Clear Folder Index | 动作 `search.files.clearIndex` | — | 110 | main | 只在设置里 |
| 应用 | Apps | 组件 `search.apps` | — | 32 | main | 组件名、结果的分类名。单个应用见第 3 节 |
| 刷新应用列表 | Refresh App List | 动作 `search.apps.refresh` | reload apps, rescan apps | 100 | main | — |
| 管理应用别名… | Manage App Aliases… | 动作 `search.apps.aliases` | alias, nickname, app nicknames | 134 | main | — |

### 常用短语

功能名与组名用复数 Snippets，行尾的小标签单指一条，见第 3 节。用户 2026-12-28 定。

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| 常用短语 | Snippets | 功能 `phrases`；组件 `phrases.list` | — | 53 | feat/phrases | 功能名与组件同名 |
| 短语 | Snippets | 搜索来源 `phrases`、设置页的组名 | — | 53 | feat/phrases | — |
| 新建短语… | New Snippet… | 动作 `phrases.list.new` | phrase, canned text, text snippet | 87 | feat/phrases | 中文别名「片段、常用语、快捷短语、模板」 |
| 准备短语 | Prepare Snippets | 动作 `phrases.list.prepare` | — | 104 | feat/phrases | 只给设置页用，搜不到 |

### 查快捷键

| 中文 | 英文 | 用在哪 | 英文别名 | 宽 | 来源 | 备注 |
|---|---|---|---|---|---|---|
| 查快捷键 | Shortcut Lookup | 功能 `shortcuts`；组件 `shortcuts.map` | — | 101 | main | 功能名。不用 Shortcut Finder，会当成访达。**超宽**：首次打开的用途 103，可用 62，超 41 |
| 全部快捷键 | All Shortcuts | 动作 `shortcuts.map.show` | keyboard shortcuts, hotkeys, key bindings, shortcut conflicts, cheat sheet | 78 | main | 也是面板的界面名 |
| 重试 | Try Again | 固定键 `shortcuts.map.key.retry` | — | 57 | main | — |

## 2 按钮、菜单、状态

收的是代码里 3 处以上整条相同的字，加上规格草案里的词。大小写分两种：按钮、菜单、标题每个实词首字母大写；状态、原因、提示只大写句首。

「用在哪」只列照抄这个英文的位置，处数也只数它们：第 3 节另列的、半句里的、只当中文别名的都不算，所以可能少于 3。

### 按钮与菜单

| 中文 | 英文 | 用在哪 | 来源 | 备注 |
|---|---|---|---|---|
| 保存… | Save… | `PluginCenterDialogs.swift:41`、`UnsavedSheet.swift:126`、`EditorBars.swift:186` 等（11 处） | main | — |
| 不保存 | Don’t Save | `PluginCenterDialogs.swift:36、43`、`EditorWindow.swift:450`、`LongResult.swift:221` 等（6 处） | main | 系统提示窗的说法 |
| 换个位置… | Save Elsewhere… | `UnsavedSheet.swift:126`、`EditorBars.swift:542`、`LongResult.swift:149` 等（7 处） | main | 存不进原来的文件夹时 |
| 完成 | Done | `StatusMenu.swift:74`、`PinBar.swift:46`、`PinPanel.swift:271` 等（12 处） | main | — |
| 继续 | Resume | `ActivitySnapshot.swift:66、89`、`HistoryPanelView.swift:79`、`HistorySettingsSection.swift:136` 等（8 处） | main | 接着做暂停了的事。下一步见第 3 节 |
| 暂停 | Pause | `ActivitySnapshot.swift:68、86`、`HistorySettingsSection.swift:135`、`PlaybackBar.swift:87` 等（7 处） | main | — |
| 播放 | Play | `PlaybackBar.swift:86`、`GIFPanel.swift:192`（2 处） | main | 另一个意思「循环还是放一遍」见第 3 节 |
| 恢复 | Recover | `VideoComponent.swift:162`（1 处） | main | 找回没录完的视频。快捷键页的「恢复后生效」是半句，见第 3 节 |
| 打开 | Open | `IntakeModel.swift:148`、`FeatureSource.swift:71`、`ActivitySnapshot.swift:31` 等（6 处） | main | 打开功能见第 3 节 |
| 查看 | View | `LongResult.swift:213`、`GIFResult.swift:218`、`VideoResult.swift:102`（3 处） | main | — |
| 移除 | Remove | `IntakeView.swift:50`、`FoldersModel.swift:112`、`ExcludedTab.swift:41`（3 处） | main | 从列表里去掉，东西还在；与 Delete 分清 |
| 清除 | Clear | `PluginCenterDialogs.swift:50`、`SidebarView.swift:55`、`ShortcutModel.swift:393` 等（6 处） | main | — |
| 清除… | Clear… | `StorageSection.swift:19、21`、`StorageSnapshot.swift:56、57`、`HistorySettingsSection.swift:186`（5 处） | main | — |
| 清除历史… | Clear History… | `HistoryComponent.swift:305`、`HistoryPanelView.swift:94`、`HistorySettingsSection.swift:138`（3 处） | main | — |
| 更多 | More | `FeatureParts.swift:141、142、149`、`ShortcutsPage.swift:73`、`EditorBars.swift:84` 等（10 处） | main | — |
| 刷新 | Refresh | `KeyCapture.swift:262`、`AppFoldersSheet.swift:24`、`FoldersSection.swift:88`（3 处） | main | — |
| 筛选 | Filter | `SidebarView.swift:207、208、223`（3 处） | main | — |
| 收起 | Dismiss | `EditorBars.swift:547`、`LongResult.swift:111`、`ShotToolbar.swift:244`（3 处） | main | 收掉一条提示 |
| 开始 | Start | `FirstRunView.swift:26`、`LiveCapture.swift:98`（2 处） | main | — |
| 按住 | Hold | `ShortcutModel.swift:387`、`SnapTab.swift:24、25`、`TriggerPicker.swift:19`（4 处） | main | 与 Press（按一下）成对 |
| 开启 | Turn On | `IntakeModel.swift`（句子里） | main | 现在没有单独用到，只出现在句子里 |
| 去开启 | Turn On | `IntakeView.swift:88、97`、`FeatureSource.swift:74、75`、`FeaturePage.swift:236` 等（9 处） | main | 不译出「去」 |
| 开启%@ | Turn On %@ | `FeaturePage.swift:117、186`、`FeaturesPage.swift:51`、`FirstRunView.swift:79`（4 处） | main | 开关的旁白名 |
| 去允许 | Allow | `FeaturePage.swift:221`、`PermissionsDataPage.swift:44`、`HistoryPanelView.swift:80` 等（10 处） | main | 不译出「去」 |
| 打开系统设置 | Open System Settings | `LoginRow.swift:42`、`FailureNotice.swift:77`、`SystemPermissions.swift:120` 等（5 处） | main | 系统同名命令 |
| 重新选 | Select Again | `ShotToolbar.swift:226`、`Wording.swift:7、12`、`FramingView.swift:83`（4 处） | main | — |
| 重录 | Record Again | `ReviewView.swift:23`、`Wording.swift:56、61`、`ExternalTranscription.swift:54`（4 处） | main | — |
| 选图片… | Choose Image… | `IntakeView.swift:107`、`EditorBars.swift:188、543`（3 处） | main | — |
| 识别 | Recognize | `Wording.swift:11`（1 处） | main | OCR 的按钮。听写设置里的那一行见第 3 节 |
| 发送… | Send… | `Wording.swift:11、62`、`PanelCopy.swift:14`（3 处） | main | — |
| 服务设置… | Service Settings… | `Wording.swift:14、60`、`SettingsView.swift:21`、`PanelControls.swift:167` 等（5 处） | main | — |
| 添加服务… | Add Service… | `Wording.swift:59`、`AddServiceAccessory.swift:23、21`（3 处） | main | — |
| 添加应用 | Add App | `HistorySettingsSection.swift:214、216`、`ExcludedTab.swift:14、21`（4 处） | main | — |
| 添加常用项 | Add Favorite | `FavoritesSection.swift:126、127、135`（4 处） | main | — |
| 取消固定「%@」 | Remove “%@” from Favorites | `FavoritesSection.swift:59`（1 处） | main | 旁白；%@ 是命令的名称。其余「固定」见第 3 节 |
| 添加排除项 | Add Exclusion | `ExcludeEditor.swift:19`、`ExcludeSection.swift:18`（3 处） | main | — |
| 取消穿透 | Turn Off Click-Through | `PinComponent.swift:139`、`PinMarks.swift:49`（2 处） | main | 「取消鼠标穿透」的短写 |
| 不录麦克风 | Don’t Record Microphone | `PrepBar.swift:92`、`LivePreparing.swift:23、24、26`（4 处） | main | — |
| 只用系统自带 | Use Built-In Services Only | `ServicesPage.swift:27、28`、`RequestReviewSheet.swift:64`（3 处） | main | 不外发，只用 macOS 自带的 |
| Esc 取消 | Esc to cancel | `KeyCapture.swift:125`、`MapView.swift:21`、`ActiveSelection.swift:38、40、41`（5 处） | main | 是提示不是按钮，只大写句首；放在别的提示后面也这样写 |

### 水印与拖放架

两块新界面的词放在一起；已在别处收过的（复制、保存…、移除、更多、不透明度、完成等）照原条目。

| 中文 | 英文 | 用在哪 | 来源 | 备注 |
|---|---|---|---|---|
| 平铺 | Tiled | 水印样式条 | feat/capture-shelf | 排法：铺满整张图 |
| 单条 | Single | 水印样式条 | feat/capture-shelf | 排法：居中一条 |
| 排法 | Arrangement | 水印样式条 | feat/capture-shelf | — |
| 描边 | Outline | 水印样式条 | feat/capture-shelf | 字外加一圈反差色 |
| 疏密 | Spacing | 水印样式条 | feat/capture-shelf | 平铺时的间隔 |
| 疏 | Wide | 水印样式条 | feat/capture-shelf | 旁白念的 |
| 密 | Tight | 水印样式条 | feat/capture-shelf | 旁白念的 |
| 显示水印 | Show Watermark | 水印样式条 | feat/capture-shelf | — |
| 水印文字 | Watermark Text | 水印文字框 | feat/capture-shelf | 悬停提示与旁白 |
| 输入水印文字 | Text | 水印文字框 | feat/capture-shelf | 占位字 |
| 编辑中 | Editing | 贴图上直接编辑时的未保存清单 | feat/capture-shelf | — |
| 样式 | Style | 拖放架设置 | feat/capture-shelf | — |
| 卡片 | Cards | 拖放架设置 | feat/capture-shelf | 样式 |
| 把手 | Tab | 拖放架设置 | feat/capture-shelf | 样式 |
| 晾衣绳 | Clothesline | 拖放架设置 | feat/capture-shelf | 样式 |
| 位置 | Position | 拖放架设置 | feat/capture-shelf | — |
| 左上 | Top Left | 拖放架设置 | feat/capture-shelf | 位置；窗口布局另叫「左上角」 |
| 右上 | Top Right | 拖放架设置 | feat/capture-shelf | — |
| 左下 | Bottom Left | 拖放架设置 | feat/capture-shelf | — |
| 右下 | Bottom Right | 拖放架设置 | feat/capture-shelf | — |
| 自动收起 | Auto-Collapse | 拖放架设置 | feat/capture-shelf | — |
| 5 秒 | 5 Seconds | 拖放架设置 | feat/capture-shelf | — |
| 10 秒 | 10 Seconds | 拖放架设置 | feat/capture-shelf | — |
| 30 秒 | 30 Seconds | 拖放架设置 | feat/capture-shelf | — |
| 不收起 | Never | 拖放架设置 | feat/capture-shelf | — |
| 指针停在屏幕顶边时显示 | Show When Pointer Rests at Top Edge | 拖放架设置 | feat/capture-shelf | 只在晾衣绳样式出现 |
| 复制为文件 | Copy as File | 缩略图菜单 | feat/capture-shelf | — |
| 交还键盘 | Return Keyboard to App | 拖放架的固定键 | feat/capture-shelf | — |
| 拖放架的图片 | Shelf image | 缩略图的旁白与任务名 | feat/capture-shelf | — |
| 拖放架的缩略图 | Shelf thumbnail | 记账名称 | feat/capture-shelf | — |
| 拖出时的临时图片 | Temporary images for dragging | 权限与数据 | feat/capture-shelf | — |
| 写临时图片 | Writing temporary image | 任务名 | feat/capture-shelf | — |
| 整理拖放架的图片 | Preparing shelf image | 任务名 | feat/capture-shelf | — |
| 读取拖放架的图片 | Reading shelf image | 任务名 | feat/capture-shelf | — |
| 拖放架，%lld 张 | Shelf, %lld image ／ Shelf, %lld images | 把手的旁白 | feat/capture-shelf | 单数 ／ 复数 |
| 已放上拖放架 | Added to shelf | 旁白 | feat/capture-shelf | — |
| 已移出拖放架 | Removed from shelf | 旁白 | feat/capture-shelf | — |
| 已清空拖放架 | Shelf cleared | 旁白 | feat/capture-shelf | — |
| 拖放架满了，移出最旧的 %lld 张 | Shelf full. Removed %lld oldest image. ／ Shelf full. Removed %lld oldest images. | 旁白 | feat/capture-shelf | 单数 ／ 复数 |
| 没有放上拖放架 | Couldn’t Add to Shelf | 主动上架失败的标题 | feat/capture-shelf | — |
| 图太大，放不上拖放架 | This image is too large for the shelf | 失败原因 | feat/capture-shelf | — |
| 图片读不出来 | Couldn’t read the image | 失败原因 | feat/capture-shelf | — |
| 没有写成临时图片 | Couldn’t write the temporary image | 失败原因 | feat/capture-shelf | — |
| 磁盘空间不足，没有写成临时图片 | Not enough disk space to write the temporary image | 失败原因 | feat/capture-shelf | — |
| 没有地方存临时图片，不能拖出 | Can’t drag this out because there’s nowhere to store temporary images | 缩略图悬停提示 | feat/capture-shelf | — |

### 页面、分组与设置项

| 中文 | 英文 | 用在哪 | 来源 | 备注 |
|---|---|---|---|---|
| 通用 | General | `GeneralPage.swift:14、38`（2 处） | main | — |
| 快捷键 | Keyboard Shortcuts | `Composition.swift:179`、`FirstRunView.swift:52`、`ShortcutsPage.swift:54、98` 等（6 处） | main | 不单写 Shortcuts：那是苹果的「快捷指令」。侧栏可用 106，它要 120，超 14，由 T21 处理。单说一个组合键见第 3 节 |
| 服务 | Services | `Services+Registration.swift:6`、`ServicesPage.swift:21` 等（3 处） | main | 单说一家服务见第 3 节 |
| 微软翻译 | Azure Translator | `ProviderKind.swift:90`（1 处） | main | 不写 Microsoft Translator。没改过名的服务靠这个译名认，英文发布以后别再改 |
| 权限与数据 | Permissions & Data | `Composition.swift:180`、`PermissionsDataPage.swift:14`（2 处） | main | 侧栏超 12，规格第 11 节已列 |
| 正在运行 | Running | `RunningPage.swift:15`、`Running+Registration.swift:6`（2 处） | main | — |
| 功能 | Features | `FeaturesPage.swift:14、19、119`（3 处） | main | — |
| 设置 | Settings | `FeatureSource.swift:45、53、70`、`PopdoSettingsWindow.swift:62`（4 处） | main | — |
| 菜单栏常用项 | Menu Bar Favorites | `FavoritesSection.swift:9`、`GeneralPage.swift:42`（2 处） | main | — |
| 图片 | Images | `Categories.swift:5`、`HistoryPanelModel.swift:10`（2 处） | main | 分组名。单张图片、访达的「图片」文件夹见第 3 节 |
| 语言 | Language | `Categories.swift:5`、`SettingsView.swift:24`、`TranscriptionAdapters.swift:36` 等（5 处） | main | — |
| 其他 | Other | `Categories.swift:5`（1 处） | main | — |
| 命令 | Commands | `CommandSource.swift:6`（1 处） | main | — |
| 外观 | Appearance | `AppearanceRows.swift:12、23、47`（4 处） | main | 系统同名设置 |
| 主题 | Theme | `AppearanceRows.swift:16、24、89`（3 处） | main | — |
| 跟随系统 | Match System | `AppearanceCenter.swift:11`、`SettingsModel.swift:63`、`TranslateDefaultsCard.swift:23`（3 处） | main | — |
| 系统 | System | `Wording.swift:14`、`AppFolders.swift:44`、`MapList.swift:134` 等（5 处） | main | — |
| 全部 | All | `SidebarModel.swift:13`、`HistoryPanelModel.swift:10`（2 处） | main | — |
| 默认 | Default | `Themes.swift:4`（1 处） | main | — |
| 固定按键 | Fixed Keys | `ShortcutsPage.swift:62、181`、`MapList.swift:134`（3 处） | main | 界面里写死、不能改的 |
| 冲突 | Conflicts | `FeaturesPage.swift:34`、`MapList.swift:77、134`（3 处） | main | 用在分组标题，草案是单数 Conflict |
| 译成 | Translate To | `TranslateDefaultsCard.swift:21、22`（2 处） | main | — |
| 自动检测 | Detect Language | `VendorAdapter.swift:22`、`PanelControls.swift:125`、`PanelCopy.swift:95`（3 处） | main | 苹果翻译的说法 |
| 倒计时 | Countdown | `RecordControls.swift:38、39、40`（3 处） | main | — |
| 不透明度 | Opacity | `PinBar.swift:107、108`、`PinComponent.swift:350、397`（4 处） | main | — |
| 中 | Medium | `Document.swift:150、151、153、154`（4 处） | main | 编辑工具的粗细和大小三档，旁白念的 |
| 别名 | Aliases | `AliasSheet.swift:12`、`AppsSection.swift:14`（2 处） | main | — |
| 标注 | Markup | `ShotToolbar.swift:176、177`（2 处） | main | 截图「更多」里的工具组 |
| 目录 | Folders | `FoldersSection.swift:13`（1 处） | main | 单说一个见第 3 节 |
| 目录索引 | Folder Index | `FilesComponent.swift:24、136`、`DirectoryIndex.swift:244`、`IdleIndex.swift:28`（4 处） | main | — |
| 不查找 | Excluded | `ExcludeSection.swift:13`、`AddFolderSheet.swift:15`（2 处） | main | 分组名，也是搜索结果上的标签 |
| 隐藏文件夹 | Hidden Folders | `ExcludeEditor.swift:12`、`ExcludeRule.swift:40`（2 处） | main | — |
| 常用的在前 | Frequently Used First | `OpenCounts.swift`（3 处） | feat/search-navigation | — |
| 模式 | Mode | `SearchParts.swift`（3 处） | main | 输入行左侧那一排的旁白名称 |
| 搜索模式 | Search Modes | `SearchModesSection.swift` | main | 设置里的组名 |
| 含文件夹 | Includes folders | `SearchModesSection.swift` | main | 「文件」那一行的小字 |
| 打开时先看它 | Shown first | `SearchModesSection.swift` | main | 首个模式那一行的小字 |
| 搜索应用 | Search Apps | `SearchModes.swift` | main | 占位文字 |
| 搜索文件 | Search Files | `SearchModes.swift` | main | 占位文字 |
| 搜索文件夹 | Search Folders | `SearchModes.swift` | main | 占位文字 |
| 搜索命令 | Search Commands | `SearchModes.swift` | main | 占位文字 |
| 个人 | Home | `FileQuery.swift:188`（1 处） | main | 搜索范围里的个人文件夹 |
| 名称 | Name | `ProviderFormModel.swift:52`、`ProviderKind.swift:61`（2 处） | main | — |
| 类型 | Type | `KindPickerSheet.swift:26`、`HistoryPanelView.swift:60`（2 处） | main | — |
| 地址 | Address | `RequestSummary.swift:52`、`ProviderKind.swift:61、64、67`（4 处） | main | — |
| 密钥 | API Key | `ProviderKind.swift:54、61、64`（3 处） | main | — |
| 模型 | Model | `TranscriptionAdapters.swift:43`、`RequestSummary.swift:53`、`ProviderKind.swift:61`（3 处） | main | — |
| 大小 | Size | `EditorBars.swift:402`、`HistoryPanelView.swift:230`、`GIFPanel.swift:40` 等（5 处） | main | — |
| 尺寸 | Dimensions | `HistoryPanelView.swift:230`、`GIFPanel.swift:18、38`（3 处） | main | 宽 × 高，与 Size 分清 |
| 文本 | Text | `HistoryPanelModel.swift:10`、`HistoryPanelView.swift:172`（2 处） | main | — |
| 网址 | Links | `HistoryPanelModel.swift:10`、`HistoryPanelView.swift:173`（2 处） | main | — |
| 复制于 | Date Copied | `HistoryPanelView.swift:229`（1 处） | main | — |
| 不限 | No Limit | `CleanupSheet.swift`、`HistorySettingsSection.swift`（7 处） | feat/clipboard-unlimited | — |
| 录制结果 | Recording Result | `ResultWindow.swift:43`、`GIFComponent.swift:28`、`VideoComponent.swift:27`（3 处） | main | 固定按键页的界面名 |
| 没录完的视频 | Unfinished Recordings | `UnfinishedRow.swift:24`、`VideoComponent.swift:26、27`（3 处） | main | — |
| 动作或按键 | Action or keys | `ShortcutSearchField.swift:16`、`MapPanel.swift:19`、`MapView.swift:16`（3 处） | main | 输入框里的提示 |
| 空格 | Space | `KeyCombo+Text.swift:27`、`PlaybackBar.swift:86、87`、`GIFPanel.swift:192、193`（5 处） | main | 键名 |
| 还没有短语 | No Snippets | `PhrasesSection.swift` | feat/phrases | 设置页里一条也没有时 |

### 状态

| 中文 | 英文 | 用在哪 | 来源 | 备注 |
|---|---|---|---|---|
| 已开启 | On | `SidebarModel.swift:13`（1 处） | main | — |
| 已关闭 | Off | `SidebarView.swift:119`（1 处） | main | — |
| 已暂停 | Paused | `ShortcutModel.swift:231`、`ActivitySnapshot.swift:59、88`、`HistoryComponent.swift:130` 等（5 处） | main | — |
| 已保存 | Saved | `ProviderFormModel.swift:75`、`UnsavedSheet.swift:119`、`EditorWindow.swift:270` 等（7 处） | main | — |
| 已复制 | Copied | `EditorWindow.swift:233`、`PinComponent.swift:414`、`LongResult.swift:77` 等（6 处） | main | — |
| 已处理 | Resolved | `UnsavedModel.swift:30`（1 处） | main | — |
| 未设置 | Not Set | `KeyCapture.swift:141`、`ShortcutsPage.swift:231`（2 处） | main | — |
| 需要处理 | Needs Attention | `SidebarModel.swift:13`、`SidebarView.swift:119`（2 处） | main | — |
| 运行中 | Running | `SidebarModel.swift:13`（1 处） | main | — |
| 进行中 | In Progress | `RunningPage.swift:40、69`、`PanelViews.swift:459`、`Settings.swift:171`（4 处） | main | 旁白念的 |
| 出错 | Error | `PluginCenterDialogs.swift:69`、`SystemPrompts.swift:58`（2 处） | main | 旁白念的 |
| 正在保存 | Saving… | `LongResult.swift:164、178`、`Shot.swift:264`（3 处） | main | 进行中的状态照苹果的习惯带 … |
| 正在听 | Listening… | `DictationSession.swift:162`、`PanelWindow.swift:44`、`Wording.swift:124`（3 处） | main | — |
| 正在转写 | Transcribing… | `DictationSession.swift:183、288`、`PanelWindow.swift:45`、`StripView.swift:70`（4 处） | main | — |
| 正在生成视频 | Creating video… | `RecordBar.swift:133`、`GIFTake.swift:100`、`Take.swift:93`（3 处） | main | — |
| 识别中 | Recognizing… | `Wording.swift:5、8`、`RegionFlow.swift:166`（3 处） | main | — |
| 已展开 | Expanded | `MapView.swift:113`（1 处） | main | 旁白念的 |
| 已收起 | Collapsed | `MapView.swift:113`（1 处） | main | 旁白念的 |
| 昨天 | Yesterday | `RowText.swift:9、17`（2 处） | main | — |
| 被盖住 | Overridden | `MapList.swift:146`（1 处） | main | 按键被另一处抢走 |
| 已被占用 | Already in use | `ShortcutModel.swift:458`、`KeySnapshot.swift:192、195`（3 处） | main | 按键或名称 |
| 组合键不可用 | Shortcut not available | `FirstRunModel.swift:140`、`FirstRunView.swift:76`、`ShortcutModel.swift:450` 等（4 处） | main | — |
| 用不了 | Unavailable | `Wording.swift:14`（1 处） | main | — |
| 要先测试 | Needs testing | `ExternalEngine.swift:86`、`ExternalTranscription.swift:36`、`APIEngine.swift:23` 等（5 处） | main | — |
| 密钥无效 | Invalid API key | `ProviderDialogs.swift:23`、`ServicesPage.swift:99`、`ProviderCenter.swift:90`（3 处） | main | — |
| 服务已删除 | Service was deleted | `ExternalError.swift:52`、`ProviderCenter.swift:97、208`（3 处） | main | — |
| 已设为只用系统自带 | Set to use built-in services only | `ProviderFormModel.swift:118`、`ProviderFormSheet.swift:38`、`PanelCopy.swift:54` 等（5 处） | main | — |
| 已暂停记录 | Clipboard history paused | `HistoryComponent.swift:238`、`HistoryPanelView.swift:76`、`HistorySettingsSection.swift:136`（3 处） | main | — |
| 没有在记录：磁盘已满 | Not recording: The disk is full | `HistorySettingsSection.swift:139`（1 处） | main | — |
| 没有结果 | No Results | `SidebarView.swift:54`、`SearchView.swift:86`、`ShortcutsPage.swift:34` 等（4 处） | main | — |
| 没有文字 | No text | `Wording.swift:6、8`、`PanelComponent.swift:89`、`RegionFlow.swift:172`（4 处） | main | — |
| 剪贴板里没有图片 | No image on the clipboard | `IntakeItem.swift:40`、`EditorComponent.swift:76`、`EditorWindow.swift:363、364` 等（5 处） | main | — |
| 磁盘未连接 | Disk not connected | `FilesComponent.swift:142`、`FoldersSection.swift:46`（2 处） | main | — |
| 功能未开启 | This feature is off | `EditorWindow.swift:333`、`LongResult.swift:107`、`Shot.swift:272` 等（4 处） | main | — |
| %@未开启 | “%@” is off | `IntakeModel.swift:160`、`ShortcutModel.swift:238`、`KeySnapshot.swift:200`（3 处） | main | %@ 是功能名 |
| 缺少它需要的功能 | A feature it needs is missing | `FailureNotice.swift:25`、`ShortcutModel.swift:241`、`KeySnapshot.swift:201`（3 处） | main | — |
| 需要「%@」权限 | “%@” permission is needed | `FailureNotice.swift:27`、`SearchView.swift:176`、`HistoryComponent.swift:483`（3 处） | main | %@ 是权限名；「录屏」用短名，见第 3 节 |
| 现在不能这样做 | Can’t do that right now | `EditorWindow.swift:335`、`LongResult.swift:109`、`Shot.swift:276` 等（5 处） | main | — |
| 先结束正在进行的任务 | Finish the current task first | `EditorWindow.swift:332`、`LongResult.swift:106`、`Shot.swift:275` 等（5 处） | main | — |
| 内容或目标变了 | The content or target changed | `FailureNotice.swift:31`、`EditorWindow.swift:331`、`Shot.swift:277` 等（4 处） | main | — |
| 图片改过了 | The image changed | `Wording.swift:8`、`PanelCopy.swift:53`、`RegionFlow.swift:164`（3 处） | main | — |
| %lld 秒 | %lld sec | `Shot.swift:231`、`LiveCapture.swift:109`、`RequestReviewView.swift:98`（3 处） | main | 带单位的短写，不分单复数 |
| %lld 个目录 | %lld folder ／ %lld folders | `FilesComponent.swift:136、138`、`FoldersModel.swift:101`（3 处） | main | 单数 ／ 复数 |
| %lld 项 | %lld item ／ %lld items | `FoldersModel.swift:101`、`FoldersSection.swift:99`（2 处） | main | 单数 ／ 复数 |

### 失败与提示

| 中文 | 英文 | 用在哪 | 来源 | 备注 |
|---|---|---|---|---|
| 没有完成 | Couldn’t Finish | `ProviderDialogs.swift:28、32`、`FailureNotice.swift:15`、`SearchPanel.swift:237` 等（6 处） | main | 「没有…」的标题一律 Couldn’t 加动词 |
| 没有保存 | Couldn’t Save | `EditorWindow.swift:313`、`LongResult.swift:146、148`、`Shot.swift:264` 等（8 处） | main | 只表示「还没保存」时见第 3 节 |
| 没有复制 | Couldn’t Copy | `EditorWindow.swift:233`、`LongResult.swift:78`、`Shot.swift:263` 等（6 处） | main | — |
| 没有打开 | Couldn’t Open | `FailureNotice.swift:11`、`AppsComponent.swift:94、95`、`FilesComponent.swift:268、274、275`（7 处） | main | — |
| 没有退出 | Couldn’t Quit | `AppDelegate.swift:72`（1 处） | main | — |
| 没有添加 | Couldn’t Add | `HistorySettingsSection.swift:94`、`AppsSettingsModel.swift:72`（2 处） | main | — |
| 没有清理 | Couldn’t Clean Up | `HistorySettingsSection.swift`（3 处） | feat/clipboard-unlimited | — |
| 没有识别 | Couldn’t Recognize Text | `OcrComponent.swift:13、16、18、20`（4 处） | main | — |
| 没有翻译 | Couldn’t Translate | `PanelComponent.swift:14、18、21`（3 处） | main | — |
| 没有截到画面 | Nothing Was Captured | `ScrollComponent.swift:94`、`ScrollRun.swift:246`、`ScrollTake.swift:135`（3 处） | main | — |
| 没有录到画面 | Nothing Was Recorded | `ClipWriter.swift:274`、`GIFComponent.swift:139`、`GIFTake.swift:208` 等（5 处） | main | — |
| 录制出错 | Recording failed | `ClipLibrary.swift:60`、`ClipWriter.swift:311`、`GIFComponent.swift:97、138` 等（10 处） | main | — |
| 处理不过来 | Your Mac couldn’t keep up | `ClipWriter.swift:309`、`GIFComponent.swift:138`、`GIFTake.swift:22` 等（5 处） | main | — |
| 开始后马上就停止了。 | It stopped right after it started. | `ScrollComponent.swift:94`、`GIFComponent.swift:139`、`VideoComponent.swift:113`（3 处） | main | — |
| 内存不足 | Not enough memory | `ChunkStore.swift:27`、`LongPNG.swift:23`、`ScrollTake.swift:166、219`（4 处） | main | — |
| 磁盘已满 | The disk is full | `EditorWindow.swift:329`、`ChunkStore.swift:155`、`ScrollRun.swift:143` 等（13 处） | main | — |
| 存不到这里，换个文件夹 | Can’t save here. Choose another folder. | `SystemFiles.swift:61`、`SystemImageFiles.swift:61`、`ClipLibrary.swift:110`（3 处） | main | 两句，中间的句号要留 |
| 图像合成失败 | Couldn’t build the image | `ImageRef.swift:39、40`、`ScrollTake.swift:174、223`（4 处） | main | — |
| 无法编码 PNG | Couldn’t create the PNG | `ImageRef.swift:82、86`、`ChunkStore.swift:99、101`、`LongPNG.swift:54、74、87`（7 处） | main | — |
| 打不开「%@」 | Couldn’t open “%@” | `SystemFiles.swift:67`、`EditorWindow.swift:353`（2 处） | main | 是原因和提示。作提示窗标题的见第 3 节 |
| 「%@」不在了 | “%@” is gone | `SystemFileWork.swift`（3 处） | feat/search-navigation | — |
| 文件不在原处了 | The file has moved | `SystemFiles.swift:66`、`FileRows.swift:8`（2 处） | main | — |
| 没有权限读取「%@」 | No permission to read “%@” | `SystemFileWork.swift`（4 处） | feat/search-navigation | — |
| 屏幕已锁定 | The screen was locked | `ScrollRun.swift:14`、`GIFTake.swift:18`、`Take.swift:18`（3 处） | main | — |
| 电脑睡眠 | Your Mac went to sleep | `ScrollRun.swift:15`、`GIFTake.swift:19`、`Take.swift:19`（3 处） | main | — |
| 显示器断开 | The display was disconnected | `ScrollRun.swift:16`、`GIFTake.swift:21`、`Take.swift:22`（3 处） | main | — |
| 窗口关闭 | The window was closed | `ScrollRun.swift:17`、`GIFTake.swift:17`、`Take.swift:17`（3 处） | main | — |
| 窗口大小变了 | The window size changed | `GIFTake.swift:172`、`Take.swift:154`、`ActiveLive.swift:86`（3 处） | main | — |
| 录屏权限被关闭 | Screen recording permission was turned off | `ScrollRun.swift:18`、`GIFTake.swift:20`、`Take.swift:21`（3 处） | main | — |
| 放弃这段录制？ | Discard This Recording? | `GIFResult.swift:225`、`GIFTake.swift:155`、`Take.swift:137` 等（4 处） | main | — |
| 已录 %@，放弃后无法找回。 | %@ recorded. You can’t get it back after discarding. | `GIFResult.swift:225`、`GIFTake.swift:155`、`Take.swift:137` 等（4 处） | main | %@ 是时长 |
| 不保存就会丢失。 | It will be lost if you don’t save it. | `PluginCenterDialogs.swift:40`、`EditorWindow.swift:448`、`LongResult.swift:220` 等（5 处） | main | — |
| 不含刚才的标注和遮挡 | Your markup and redactions aren’t included | `ScrollComponent.swift:55`、`GIFComponent.swift:126`、`VideoComponent.swift:101`（3 处） | main | — |
| 短语读不出来 | Can’t Read Snippets | 搜索面板的提示、`PhrasesSection.swift` | feat/phrases | — |

### 权限名（跟系统语言）

| 中文 | 英文 | 用在哪 | 来源 | 备注 |
|---|---|---|---|---|
| 麦克风 | Microphone | `PermissionsDataModel.swift:45`、`FailureNotice.swift:117`、`HistoryComponent.swift:548` 等（6 处） | main | 已在本机系统设置的对照表里核对 |
| 辅助功能 | Accessibility | `PermissionsDataModel.swift:44`、`FailureNotice.swift:119`、`HistoryComponent.swift:550` 等（4 处） | main | 已核对。macOS 26 及更早的叫法 |
| 无障碍 | Accessibility | T06 新加 | — | 已核对。macOS 27 起的叫法，与上一行是同一项 |
| 语音识别 | Speech Recognition | `PermissionsDataModel.swift:46`、`FailureNotice.swift:118`、`HistoryComponent.swift:549`（3 处） | main | 已核对 |
| 录屏与系统录音 | Screen & System Audio Recording | `FailureNotice.swift:123`（1 处） | main | 已核对。只在指路时用全名，平时用短名，见第 3 节 |

### 系统里的叫法与路径（跟系统语言）

| 中文 | 英文 | 用在哪 | 来源 | 备注 |
|---|---|---|---|---|
| 系统设置 | System Settings | `LoginRow.swift`（句子里） | main | 已核对 |
| 隐私与安全性 | Privacy & Security | `EditorWindow.swift`（句子里） | main | 已核对。macOS 26 及更早的叫法 |
| 隐私与安全 | Privacy & Security | T06 新加 | — | 已核对。macOS 27 起的叫法，与上一行是同一项 |
| 系统设置 › 隐私与安全性 | System Settings › Privacy & Security | `EditorWindow.swift`（句子里） | main | macOS 26 及更早。由上面两个拼成，› 两边各一个空格 |
| 系统设置 › 隐私与安全 | System Settings › Privacy & Security | T06 新加 | — | macOS 27 起 |

## 3 易混的

先查「同字不同义」：整条中文一样、英文不一样的，写代码时另起键名。

### 同字不同义

| 中文 | 英文 | 键名 | 用在哪 | 备注 |
|---|---|---|---|---|
| 关闭 | Turn Off | `feature.off` | `ActivitySnapshot.swift:86、93` | 关掉一项功能的按钮。照第 8 节草案；规格第 1 节举例写的是 Off，但这两处是按钮，要动词 |
| 关闭 | Off | `state.off` | `SnapTab.swift:20` | 选项「关闭 / 直接拖动 / 按住按键」，说的是状态 |
| 打开 | Turn On | `feature.on` | `ChooseComponentsView.swift:30` | 首次打开功能时勾完组件的按钮；中文虽写「打开」，做的是开启 |
| 保存 | Keep | `history.keep` | `HistoryConsent.swift:30、32`、`feat/clipboard-unlimited` 的 `HistoryConsent.swift:78、83` | 开启确认里：保存多久、保存多少条 |
| 继续 | Continue | `step.continue` | `KindPickerSheet.swift:30`、`SystemPermissions.swift:120` | 进入下一步 |
| 编辑 | Edit | `menu.edit` | `MainMenu.swift:15` | 菜单栏的「编辑」菜单 |
| 放大 | Zoom In | `view.zoomIn` | `EditorBars.swift:495`、`EditorComponent.swift:26`、`PinComponent.swift:401`（固定键 `capture.editor.key.zoomIn`） | 看图时放大 |
| 缩小 | Zoom Out | `view.zoomOut` | `EditorBars.swift:494`、`EditorComponent.swift:27`、`PinComponent.swift:401`（固定键 `capture.editor.key.zoomOut`） | 看图时缩小 |
| 收起 | Collapse | `shelf.collapse` | 拖放架的收起按钮与固定键 | 卡片收成把手，晾衣绳整条收走；收掉一条提示仍是第 2 节的 Dismiss |
| 窗口 | Window | `window.one` | `MainMenu.swift:20`、`PanelView.swift:27`、`PrepBar.swift:55`、`LiveTargets.swift:66` | 菜单栏的「窗口」菜单，或单独一扇窗 |
| 文件 | File | `file.one` | `HistoryPanelView.swift:174` | 单个文件 |
| 网址 | Link | `link.one` | `HistoryPanelView.swift` | 单条网址的旁白 |
| 图片 | Image | `image.one` | `IntakeDrop.swift:19`、`HistoryPanelView.swift:181`、`RequestSummary.swift:48、55` | 单张图片 |
| 图片 | Pictures | `folder.pictures` | `FileQuery.swift:180` | 访达里的「图片」文件夹 |
| 应用 | App | `app.one` | `AppDirectory.swift:29` | 取不到名字的应用 |
| 服务 | Service | `service.one` | `TranslateDefaultsCard.swift:29`、`Vision/Wording.swift`（OCR 设置） | 选哪一家服务 |
| 区域 | Region | `service.region` | `Services/Providers`（微软翻译那一格） | 云服务所在的地区，如 eastasia；与截图、录制框出的 Area 不同 |
| 目录 | Folder | `folder.one` | `AddFolderSheet.swift:13、38` | 一个目录 |
| 识别 | Recognition | `dictation.recognition` | `SettingsView.swift:19、20`（听写） | 听写用哪一家识别 |
| 播放 | Playback | `gif.playback` | `GIFPanel.swift:38` | 动图循环还是只放一遍 |
| 收藏 | Starred | `clip.starred` | `HistoryPanel.swift:77`、`HistoryPanelView.swift:162`；`feat/clipboard-unlimited` 的 `CleanupSheet.swift:69` | 表示这一条已收藏 |
| 固定 | Add to Favorites | `favorites.add` | `CommandSource.swift:53` | 把命令放进菜单栏的常用项。文件、应用的「固定」仍是 Pin，键名 `pin.add` |
| 取消固定 | Remove from Favorites | `favorites.remove` | `FavoritesSection.swift:9`，`CommandSource.swift:51` 也用它 | 同上，移出常用项。文件、应用的仍是 Unpin |
| 已固定 | In Favorites | `favorites.on` | `CommandSource.swift:44` | 旁白：这条命令已在常用项里。文件、应用的仍是 Pinned |
| 没有保存 | Not Saved | `state.unsaved` | `ActivitySnapshot.swift:30` | 「正在运行」页里还没保存的东西 |
| 录屏 | Screen Recording | `permission.screen` | `PermissionsDataModel.swift:43`、`FailureNotice.swift:116`、`HistoryComponent.swift:547` | 权限的短名，跟界面语言，照 T06 用 `tr(key:)`；T06 给一份，T22、T25 把三处换成引用 |
| 录屏 | Screen Recording | `recording.screen` | `VideoComponent.swift:100、178、181`、`Take.swift:66`、`DictationSession.swift:107` | 录下的内容，或正在进行的那件事：未保存列表、「录屏正在用麦克风」「回到录屏」。不是命令 |
| 录动图 | GIF Recording | `recording.gif` | `GIFComponent.swift:125、214`、`GIFTake.swift:74` | 同上，还没录完时的名字；录完的那一处写「动图」，照第 1 节的 GIF |
| 视频 | Screen Recording | `busy.video` | `FailureNotice.swift` | 「先结束正在进行的「视频」」，说的是正在录的屏 |
| 动图 | GIF Recording | `busy.gif` | 同上 | 同上，正在录的动图 |
| 录屏 | Couldn’t Record Screen | `record.video.failed` | `VideoComponent.swift` | 没录成时提示的标题 |
| 录动图 | Couldn’t Record GIF | `record.gif.failed` | `GIFComponent.swift` | 同上 |
| 长截图 | Couldn’t Capture | `capture.scroll.failed` | `ScrollComponent.swift` | 没截成时提示的标题 |
| 打不开「%1$@」 | Couldn’t Open “%1$@” | `gif.unopened` | `GIFComponent.swift` | 提示窗的标题，每个实词大写 |
| %1$@正在用麦克风 | %1$@ Is Using the Microphone | `microphone.busy` | `LivePreparing.swift` | 同上；听写浮条里的那一句仍只大写句首 |
| 原来的屏幕已断开 | The Original Display Was Disconnected | `display.gone` | `LayoutNotice.swift` | 同上；没动成时的提示仍只大写句首 |
| 录制出错。 | Screen capture failed. | `scroll.failed` | `ScrollComponent.swift` | 长截图没截到的原因 |
| 没有保存：%1$@ | %1$@ | `save.failed.file` | `VideoResult.swift`、`GIFResult.swift` | 原因自己就说没存成，英文不再说一遍 |
| 不保存就会丢失。 | Your changes will be lost if you don’t save them. | `editor.unsaved.detail` | `EditorWindow.swift` | 丢的是修改，不是图片 |
| 保存 | History Limits | `history.limits` | `HistorySettingsSection.swift` | 分组标题：保存时间、最多条数、最大容量 |
| 不限 | Any | `cleanup.any` | `CleanupSheet.swift` | 清理的条件：什么时间、多大都算 |
| 清除 | None | `shortcut.none` | `ShortcutsPage.swift` | 批量改键的新值：改完就没有快捷键了 |
| 读不了「文件」 | Can’t read the file | `intake.unreadableFile` | `IntakeItem.swift` | 不知道文件名时 |
| 翻译 | Translation | `translate.task` | 翻译的四处占用名 | 正在译的这件事 |
| 没有复制 | Couldn’t copy the translation | `translate.copyFailed` | `PanelModel.swift` | 译文下面的一句原因，不是标题 |
| 没有钉住 | Couldn’t pin the translation | `translate.pinFailed` | `PanelModel.swift` | 同上 |
| 密钥 | app secret | `secret.app` | `ExternalError.swift`、`PanelCopy.swift` | 有道那一格叫 App Secret；放在句子里小写 |
| 密钥无效 | Invalid app secret | `secret.app.invalid` | 服务页、服务菜单、提示窗 | 同上 |
| 改密钥… | Change App Secret… | `secret.app.change` | `ProviderDialogs.swift`、`PanelCopy.swift` | 同上，按钮 |
| 去申请 | Installation Guide | `service.install` | `ProviderFormSheet.swift` | LibreTranslate 要自己装，点开的是安装说明 |
| 快捷键 | Shortcut | `shortcut.one` | `CommandSource.swift:32` | 搜索结果详情里单个组合键的标签：快捷键 ⌃⌘S |
| 短语 | Snippet | `phrase.tag` | `PhrasesComponent.swift` | 搜索结果行尾的小标签，单指这一条 |
| 去设置 | Open Settings | `notice.settings` | `PhrasesComponent.swift` | 搜索面板里「短语读不出来」那一行的按钮；「去」不译，但单写 Settings 不像按钮 |

规格第 1 节点名的五个字，`关闭`、`打开`、`保存` 在上面。另外两个现在不用另起键名：整条就是「录制」的四处都是名词 Recording；整条就是「中」的四处都是中等 Medium，「居中」是另一个词。

功能名中英文都叫 OCR（用户 2026-12-28 定，原来叫「识字」、Text Recognition），功能页名和工具栏按钮共用。写成句子的动作仍用动词 Recognize Text，如「截图 OCR」是 Recognize Text in Area。搜「识字」照样找得到。

权限短名「录屏」是我们自己的叫法，照 T06 用 `tr(key: "permission.screen")`，跟界面语言；系统设置里的全名「录屏与系统录音」才用 `systemName`。

### 系统快捷键名（跟系统语言）

照系统设置里的叫法抄，用 `systemName`，由 T19 搬。这两条与别处同字，要另起键名，而规格第 1 节的 `systemName` 还没有带键名的写法，T19 之前要补。已在本机 macOS 27.3 的 `DefaultShortcutsTable.loctable` 里核对：放大是 Zoom in，缩小是 Zoom out。

`SystemKeyTable` 里与第 1 节同字的另有「窗口」「居中」，系统也写 Windows、Center，照第 1 节。其余系统快捷键名不收，由 T19 逐条从系统对照表抄。

| 中文 | 英文 | 键名 | 用在哪 | 备注 |
|---|---|---|---|---|
| 放大 | Zoom in | `system.zoomIn` | `SystemKeyTable.swift:137` | 系统的叫法只大写第一个词，与上面的 Zoom In 不是一条 |
| 缩小 | Zoom out | `system.zoomOut` | `SystemKeyTable.swift:136` | 同上 |

### 半句里的字

下面这些位置只取一个词拼进句子，不照第 1、2 节的英文抄。由各卡改成整句再译。

| 中文 | 用在哪 | 拼出来的样子 | 归谁 |
|---|---|---|---|
| 恢复 | `ShortcutModel.swift:371` | ……，恢复后生效 | T20 |
| 打开 | `ShortcutModel.swift:371` | ……，打开后生效 | T20 |
| 未设置 | `ShortcutsPage.swift:239` | ……，从 未设置 改为 ⌘A | T20 |
| 清除 | `ShortcutsPage.swift:239` | ……，从 ⌘A 改为 清除 | T20 |
| 清除 | `PluginCenterModel.swift:358、369` | 正在清理到期内容，稍后再清除 | T22 |
| 开启 | `PluginCenterModel.swift:288、301` | 正在清理到期内容，稍后再开启 | T22 |
| 停止 | `FailureNotice.swift:66` | 停止后才能截图 | T22 |
| 截图 | `FailureNotice.swift:56` | 停止后才能截图 | T22 |
| 停止 | `StatusMenu.swift:181` | 停止录屏 | T22 |
| 图片 | `SystemClipboard.swift:54` | 剪贴板里没有图片或文字 | T22 |
| 文字 | `SystemClipboard.swift:54` | 同上 | T22 |
| 视频 | `SystemClipboard.swift:54` | 同上 | T22 |
| 文件 | `SystemClipboard.swift:54` | 同上 | T22 |
| 退出 | `UnsavedModel.swift:12` | 退出前，处理 3 项未保存内容 | T21 |
| 快捷键 | `Wording.swift:46` | 重新按住快捷键说话 | T17 |
| 已展开 | `MapPanel.swift:143` | 窗口，已展开 | T19 |
| 已收起 | `MapPanel.swift:143` | 窗口，已收起 | T19 |
| 出错 | `PanelCopy.swift:78` | DeepL 出错（500） | T24 |
| 用不了 | `PanelCopy.swift:60、84` | DeepL 用不了 | T24 |
| 自动检测 | `PanelCopy.swift:99` | 自动检测 → 英文 | T24 |

### 一个概念只用一个词

| 概念 | 只用 | 不写 | 说明 |
|---|---|---|---|
| 钉在屏幕最前的图文 | Pin | Sticker、Float | 东西叫「贴图」，动作叫「钉住」，英文都是 Pin |
| 关掉一项功能 | Turn Off | disable、Close、Deactivate | 中文用「关闭」，不用旧词 |
| 打开一项功能 | Turn On | enable、Activate | 中文「开启」「去开启」都是它 |
| 整块能力 | Feature | plugin、Module、Extension | — |
| 一条命令 | Action | Command（只用于搜索的分类名） | — |
| 截一次图 | Capture | Snip、Grab、Shoot | 功能名是 Screenshot；Snip 只作别名 |
| 认出图里的字 | OCR、Recognize Text | Text Recognition | 功能名用 OCR，动作句用 Recognize Text。text recognition 只作别名 |
| 按键组合 | Shortcut | Hotkey、Key Binding | 页名写全称 Keyboard Shortcuts |
| 用户选的文件夹 | Folder | Directory | 中文「目录」「文件夹」都是它 |
| 屏幕设备 / 屏幕内容 | Display / Screen | Monitor | Previous Display、Capture Screen |
| 菜单里固定的命令 | Favorites、Add to Favorites、Remove from Favorites | Pin、Unpin、Pinned | 中文「常用」「固定」。Pin 留给贴图，和固定在搜索里的文件、应用 |
| 剪贴板里收藏的 | Star、Starred | Favorite、Pinned | 与上一行分开 |
| 从列表去掉 / 删掉东西 / 丢掉没保存的 | Remove / Delete / Discard | Erase | — |
| 接着做 / 下一步 / 再来一次 | Resume / Continue / Try Again | Retry | — |
| 改窗口大小 / 看图缩放 | Make Larger / Zoom In | Enlarge | Make Smaller / Zoom Out 同理 |
| 纯色盖住 / 打成色块 | Redact / Pixelate | Cover、Mosaic、Blur | — |

### 几个中文共用一个英文

| 共用的词 | 对应 | 为什么可以共用 |
|---|---|---|
| Pin | 贴图、钉住 | 同一件事的名词与动词，英文同形 |
| Turn Off Click-Through | 取消鼠标穿透、取消穿透 | 长短两种写法，同一个动作 |
| Markup | 编辑、标注 | 「编辑」是组件，「标注」是截图「更多」里打开同一组工具的菜单 |
| Text | 文字、文本 | 「文字」是编辑工具，「文本」是剪贴板的一类内容，英文没有两个词，两处不会同时出现 |
| Dictation | 语音输入、听写 | 「语音输入」是功能，「听写」是它唯一的组件和动作，说的是同一件事 |
| Turn On | 开启、去开启、打开 | 做的是同一件事，英文不分 |
| Running | 正在运行、运行中 | 「正在运行」是页名，「运行中」是筛选项，同一个意思 |
| Off | 已关闭、关闭 | 「已关闭」与选项「关闭」都表示没开着 |

## 4 由系统显示的几条

T29 只照抄这张表。中文是 `Config/App.xcconfig` 与 `Config/App-Info.plist` 现有的，一字未改。

| 中文 | 英文 | 用在哪 | 现在写在 | T29 写进 | 备注 |
|---|---|---|---|---|---|
| Popdo | Popdo | 应用名 | `INFOPLIST_KEY_CFBundleDisplayName` | `InfoPlist.xcstrings` 的 `CFBundleDisplayName` | 中英文同名 |
| 听写和录屏时才收音。 | Popdo uses the microphone only while you dictate or record your screen. | 授权窗里麦克风的用途 | `INFOPLIST_KEY_NSMicrophoneUsageDescription` | `InfoPlist.xcstrings` 的 `NSMicrophoneUsageDescription` | 系统授权窗单独显示它，所以带主语 |
| 在这台电脑上把你说的话转成文字，不会上传。 | Popdo turns your speech into text on this Mac. Nothing is uploaded. | 授权窗里语音识别的用途 | `INFOPLIST_KEY_NSSpeechRecognitionUsageDescription` | `InfoPlist.xcstrings` 的 `NSSpeechRecognitionUsageDescription` | 同上 |
| 翻译所选文字 | Translate Selected Text | 系统「服务」菜单 | `App-Info.plist` 的 `NSServices`，`translateSelection` | `ServicesMenu.xcstrings` | 键就是中文原文，`default` 不改 |
| 钉住所选文字 | Pin Selected Text | 系统「服务」菜单 | `App-Info.plist` 的 `NSServices`，`pinSelection` | `ServicesMenu.xcstrings` | 键就是中文原文，`default` 不改 |
| 在 Popdo 里搜索 | Search in Popdo | 访达里选中文件夹时的「服务」菜单 | `App-Info.plist` 的 `NSServices`，`searchFolder` | `ServicesMenu.xcstrings` | 搜索合进来后加的，T29 补 |
| 用 Popdo 处理… | Use Popdo… | 访达里选中一个文件时的「服务」菜单 | `App-Info.plist` 的 `NSServices`，`handleFile` | `ServicesMenu.xcstrings` | 键就是中文原文，`default` 不改 |
| 用 Popdo 编辑 | Edit with Popdo | 访达里选中一个图片时的「服务」菜单 | `App-Info.plist` 的 `NSServices`，`editImage` | `ServicesMenu.xcstrings` | 键就是中文原文，`default` 不改 |
| 用 Popdo 提取文字 | Extract Text with Popdo | 访达里选中一个图片时的「服务」菜单 | `App-Info.plist` 的 `NSServices`，`readImageText` | `ServicesMenu.xcstrings` | 键就是中文原文，`default` 不改 |
| 用 Popdo 钉住 | Pin with Popdo | 访达里选中一个图片时的「服务」菜单 | `App-Info.plist` 的 `NSServices`，`pinImage` | `ServicesMenu.xcstrings` | 键就是中文原文，`default` 不改 |
| 用 Popdo 转成动图 | Convert to GIF with Popdo | 访达里选中一个视频时的「服务」菜单 | `App-Info.plist` 的 `NSServices`，`convertVideo` | `ServicesMenu.xcstrings` | 键就是中文原文，`default` 不改 |
| 列出你打开的文件夹里有什么，不上传。 | Popdo lists what’s in the folders you open. Nothing is uploaded. | 授权窗里访问桌面、文稿、下载、外置磁盘、网络磁盘的用途 | `INFOPLIST_KEY_NS…UsageDescription` 五条 | `InfoPlist.xcstrings` 的五个同名键 | 同上，五处同一句 |

## 5 与规格草案不同的地方

| 中文 | 草案 | 现在 | 原因 |
|---|---|---|---|
| 翻译（功能） | Translation | Translate | 同一个中文也是按钮，按钮要动词；苹果的应用也叫 Translate |
| 冲突 | Conflict | Conflicts | 用在分组标题，下面不止一条 |

其余照草案。「关闭（功能）」草案写 Turn Off，规格第 1 节的举例写 Off：按钮用 Turn Off，选项用 Off，见第 3 节。

## 6 写法

规格第 8 节的规则照旧，这里只补定下来的几条：

- 「没有……」作标题，写 Couldn’t 加动词：没有复制 → Couldn’t Copy。不写 Failed to。
- 「正在……」作状态，写 -ing 加 …：正在保存 → Saving…
- 「去……」的「去」不译：去开启 → Turn On。
- 撇号、引号用弯的：Don’t、“Screenshot”。
- 屏幕内容 Screen，屏幕设备 Display。
- 别名里不放单独的 `screenshot`、`record`、`pin`，它们各归一个动作：区域截图、录屏、从剪贴板钉住。

## 7 核对到哪一步

- 权限名和路径的英文，在本机 macOS 27.3 系统设置自带的对照表里逐条查过，都对。备注写「系统同名命令」的，取自访达、预览、AppKit 的对照表。
- 两个中文名从 macOS 27 起变了：「辅助功能」改叫「无障碍」，「隐私与安全性」改叫「隐私与安全」。用户 2026-12-25 定跟着系统版本写，见规格决策 14。查过苹果手册的 15、26、27 三版和本机 27.3 的对照表；录屏与系统录音、麦克风、语音识别没有变。
- 没验证：macOS 15、26 真机上的显示；英文在真实界面里的样子；「服务」菜单和授权窗实际显示哪种语言。
