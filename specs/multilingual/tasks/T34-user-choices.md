# T34 通审后用户定的四件

指派：opus　　依赖：T30、T33。先于 T31

背景：用户看过中英对照页，2026-12-26 回「都按建议定」。四件都已拍板，不再改设计。

## 一、译文旁的出处

- **谷歌**：换成它给的官方标志图。代码早留好了位置（`VendorCredit.image`、`CreditButton`），缺的只是资源 `GoogleTranslateCredit`。
  - 浅色用 `color-regular`，深色用 `white-regular`，1x、2x 原文件，一个字节都不改，不加圆角、底色、透明度，不改比例。
  - 放进新建的 `App/Resources/Assets.xcassets/GoogleTranslateCredit.imageset`。资源夹随目录自动进工程；先确认不影响现有的 `AppIcon.icon`。
  - 署名页要求：紧挨**任何**译文、完整可见、不能遮住或改动。最窄的窗口、选区卡、译文很长要滚动时都看一遍图，看不全就算没做成。
  - 旁白念的仍是现在那句；读不到图时仍显示字。
  - 中英文界面同一张图：署名页没有允许翻译徽章。
- **微软**：去掉那一行（中英文都去），`credit` 用协议的默认值。没用到的翻译表条目一起删。
- **小牛**：不动。
- `specs/free-translation/spec.md` 的「译文旁的出处」、出处链接表照改，写明微软为什么不写：条款不强制，写了就要配它的标志。

## 二、微软翻译的英文名

`微软翻译` 的英文改成 Azure Translator；中文不变。凡是界面里说这家服务的英文都一致。搜 microsoft、微软 仍找得到它。查清服务的默认名存不存盘、按什么认出「没改过名」，换英文名以后中文用户的旧配置照样读得出、名称照旧。

## 三、菜单栏常用命令的「固定」

只有**命令**进「常用」（Favorites）的这一套改叫法，文件、应用、剪贴板、贴图的不动：

| 中文 | 英文 | 用在哪 |
|---|---|---|
| 固定 | Add to Favorites | `CommandSource.swift` 的动作 |
| 取消固定 | Remove from Favorites | `CommandSource.swift`、`FavoritesSection.swift` |
| 取消固定「%@」 | Remove “%@” from Favorites | `FavoritesSection.swift` 的旁白 |
| 已固定 | In Favorites | `CommandSource.swift` 的标记旁白，仅命令那一处 |

要另起键名。中文一个字不变。别的地方若有同一件事的英文还说 Pin / Unpin / Pinned，一起改并列出来。

## 四、Esc 取消

英文都写 Esc to cancel：`AppWords`、`Shortcuts/Map`、`Selection`（单独一句和「滚轮…」那一句里），连同 `HintTests` 的那条例外（以后不再是例外）。

## 都要做的

- `glossary.md` 跟着改，状态与位置照实。
- 不许碰：`Popdo.xcodeproj`、`Config/`、`InfoPlist` 与 `ServicesMenu` 翻译表（T29 正在另一条线上改）。工程确实要改才装得进资源的话，写进 decisions，不自己改。

完成标准：

- [ ] 四件各有用例；产物里 `Assets.car` 有 `GoogleTranslateCredit` 的浅深两张，在应用进程里按名字读得到
- [ ] 中文图与留底相同，例外只有出处那一行，逐处列明；英文、深色、最窄的看过，标志完整清楚
- [ ] `ContractsTests` 与改到的目标通过
