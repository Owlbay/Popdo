# 后续卡各照哪些画板

[界面规格](spec.md)第 16 节的附件。native-toolkit 还没做的 33 张卡（T05–T09、T11–T14、T18–T41）和 3 张新卡各一行。U18 把每行抄进对应的卡。

画板图在 `build/design/png/all/<画板名>.png`。带「Dark」的深色画板随同名浅色画板一起对照，表里不重复列。「另注」是画板与规格不同时以谁为准。画板上的键是示例，没绑定就不显示；画板里灰掉的菜单常用项不照做，不可用就不列。

| 卡 | 画板 | 另注 |
|---|---|---|
| T05 后台退让 | 无自己的页面。短句参照 BasePluginStates「内存紧张，稍后继续」、BaseFolderStates、BaseRunning、LongStates、RecBars、RecBroke | 暂缓原因用固定枚举，界面映射成短句 |
| T06 活动与占用 | BaseRunning、BaseRunningEmpty、BaseData 下半 | 没交付或没数据的行不显示；补「没有停干净 / 重试」行；复用 U02 的 `holdings` |
| T07 检查方法 | 无 | 动作步数按新界面重算；基线加入新图标体积 |
| T08 首次配置与常用 | BaseFirstCustom、BaseFirstSearch、BaseFirstShot、BaseGeneral、BaseGeneralAdd、BaseGeneralBlocked；搜索里的 BaseDropStates「功能未开启」、BaseSearchActions 的「固定」；常用项所在的 Menu、BaseMenuAll | 在 U20 的窗口上加用途四格；接手菜单常用项定制；确认历史用 ClipFirst 的文案 |
| T09 拖入与粘贴 | BaseDrop、BaseDropStates、BaseServicesMenu、BaseSearchEmpty 的「打开图片…」「使用剪贴板图片」 | LongStates 末两格（剪贴板里没有图片、图片打不开）已由 U16 做好，沿用它的样子；.psd 这类按「其他文件」给打开、预览；先真机验证拖入时面板不会先收起 |
| T11 麦克风占用 | MicStates、RecBars、RecAsk、MicSettings 的麦克风选择 | 拒绝结果要带占用者，供「回到录屏」 |
| T12 实时采集 | RecPick、RecPrep、RecPrepWindow、RecPrepScreen、RecPrepGif、RecCount、RecLive、RecPaused、RecMenu、RecMenuPaused、RecBars、RecBroke、LongStates「正在录屏」 | 菜单栏显示以「图标变红点加时长」为准；RecMenu 里灰掉的常用项不照做；补反向的「正在长截图 / 回到长截图」 |
| T13 外接请求确认 | LangConfirm、MicSend、LangDialogs「只用系统自带？」 | 确认框做成共用组件 |
| T14 服务配置 | LangServices、LangServicesLocal、LangAddModel、LangAddForms、LangMenus、LangDialogs、LangConfirm「测试 DeepL？」 | 用途单选；类型加 whisper.cpp；只用系统自带时仍可查看、改名、删除 |
| T18 长截图 | LongStart、LongRun、LongFast、LongFoot、LongDone、LongSave、LongStates 长截图 9 格、LongAsk 其余三格、LongEditor | 连同编辑窗口的长图概览栏一起做；保存用系统面板；单张上限 16384 |
| T19 应用搜索 | BaseSearchApp、BaseSearchActions、BaseAlias、BaseAppFolders、BaseSettingsSearch 的应用部分 | 搜索面板骨架已留好双行与行尾附件 |
| T20 文件检索 | SearchFile、BaseSearchFileActions、BaseSearchBody、BaseSearchBusy、BaseSearchFail、BaseSearchNone、BaseSettingsSearch、BaseFolderAdd 的「不查找」 | 文件一律双行；「不查找」是全局的；预览栏由条目决定 |
| T21 目录索引 | BaseFolderAdd、BaseFolderStates、BaseData 的目录索引行、BaseDialogs「清除目录索引？」、BasePluginStates「已暂停 / 继续」 | 首次扫描不显示百分比；补重建确认 |
| T22 剪贴板历史 | 全部 Clip* 画板、BaseFirstHistory、Dialogs「清除剪贴板历史？」、BasePluginStates「留有 128 条 / 清除…」 | 确认用 ClipFirst；不做「锁屏，暂停记录」；档位见修订表；菜单行用 `holdings` |
| T23 本机识字 | LangOcr、LangSetOcr、LangStatesOcr、BasePluginStates「3 / 8 段」 | 没开翻译时不显示「翻译」；「复制时」默认保留换行 |
| T24 框选取字并复制 | LangQuick、LangStatesOcr 相关两格、LangSetOcr 的快捷键行 | 默认不绑键 |
| T25 外接识字 | LangOcrPlain、LangConfirm（图片）、LangStatesOcr 超限与视觉模型两格、LangAddForms | 超限同时给「缩小范围」「用系统识别」 |
| T26 翻译面板 | LangTrans、LangTransNarrow、LangMenus、LangSetTrans、LangStatesTrans | 外接停在待发送；「译成」默认跟随系统首选语言 |
| T27 系统翻译 | LangStatesTrans 的语言包几格、LangDialogs、LangSetTrans「语言包」 | 下载用系统弹窗，只转圈 |
| T28 模型翻译 | LangTransBusy、LangConfirm（本机模型）、LangStatesTrans、LangAddModel | 断流后已收文字标「未完成」 |
| T29 翻译接口与 DeepL | LangTransBad、LangConfirm（DeepL）、LangAddForms、LangStatesTrans | 超时文案按是否收费分两句 |
| T30 有道 | LangAddForms（有道）、LangStatesTrans 超长一格、LangDialogs | 时钟偏差单独提示 |
| T31 听写 | MicTap、MicHold、MicBusy、MicResultCopy、MicSettings、MicSettingsPerm、MicMenu、MicStates、MicResultStates | ⌃⌘M 是示例，默认不绑；默认按住说话 |
| T32 听写插入 | MicResultInsert、MicSettings「插入到其他应用」、MicSettingsPerm、MicResultStates | 插入开且目标有效时主按钮才是「插入」；终端单独一句 |
| T33 外接转写 | MicSend、MicSettingsEngine、MicStates 相关格 | 无声录音只提示重录 |
| T34 录视频 | RecPick、RecPrep、RecPrepWindow、RecPrepScreen、RecCount、RecLive、RecPaused、RecMenu、RecMenuPaused、RecVideo、RecVideoDone、RecVideoBad、RecBars、RecAsk、RecBroke、RecUnsaved、RecSettings、RecSettingsFirst、RecSettingsPerm、BaseQuit「停止录屏并退出？」、BaseDialogs 的「正在录屏」「空间不足」「恢复没录完的视频？」 | 两路声音默认关（以 RecPrep 为准）；视频本身不剪；首次两项都不勾；RecMenu 里灰掉的常用项不照做 |
| T35 录动图 | RecPrepGif、RecGif、RecGifLimit、RecGifBusy、RecGifDone、RecGifBad、RecConvert、RecBars「12 / 30 秒」、RecUnsaved、RecSettingsFirst | 帧率 5 / 10 / 15，长边 480 / 640 / 960；可以取其中一段，最长 30 秒，取段条用品牌黄 |
| T36 窗口布局 | WinMenu、WinSearch、WinSetLayout、WinSetDefault、WinSetPreset、WinSetApps、WinSetNoPerm、WinLimit、WinDialogs、WinStates | 默认值以 WinSetDefault 为准；21 个分区图自绘；WinPanel、WinPanelStates 归新卡「窗口布局面板」 |
| T37 拖动吸附 | WinSnap、WinZones、WinSetSnap、WinSetSnapPick、WinStates、WinDialogs | 默认「关闭」；落点框用品牌黄 |
| T38 多屏与受限窗口 | WinScreens、WinSeam、WinDialogs、WinLimit、WinStates | 竖屏叫上 / 中 / 下；面板在竖屏上的样子（WinPanelStates「窗口在竖屏上」）归新卡「窗口布局面板」 |
| T39 P0 验收 | 无新画板 | 加一条：P0 涉及的画板深浅逐张比对；未交付功能不出现 |
| T40 P1 验收 | 无新画板 | 加一条：Lang*、Mic* 画板比对；确认框每行与实际请求一致 |
| T41 P2 验收 | 无新画板 | 加一条：Long*、Rec* 画板比对；浮条、黄框、计时不进成片 |
| 新卡：选区内识字与翻译结果（随 T23、T26） | LangRegionOcr、LangRegionTrans | 系统翻译直接出译文；外接停在待发送并走确认；有低置信行时给「校对」 |
| 新卡：窗口布局面板（T36 之后） | WinPanel、WinPanelStates（含「窗口在竖屏上」一格） | 需求 WIN-15；依赖 T36，竖屏叫法依赖 T38 |
| 新卡：菜单栏活动状态（随 T12） | Tray 的「录制中」、BaseMenuStates、RecMenu、RecMenuPaused、MicMenu | 图标变红点加时长；状态行在上，操作行标题带任务名；听写只有「停止听写」 |
