from ui2 import *
import f_base as b
SETUP=[[lambda:first(L,'First','首次打开'),lambda:menu(L,'Menu','菜单栏'),lambda:b.find(L,'Search','搜索命令'),lambda:b.findfile(L,'SearchFile','搜索文件')],
 [lambda:plugin(L,'SettingsShot','设置 · 截图'),lambda:keys(L,'SettingsKeys','设置 · 快捷键')]]
SETUP_S=[[lambda:states(L,'States','各种状态'),lambda:dialogs(L,'Dialogs','需要你决定时'),lambda:plugin(L,'NoPermission','缺少权限',True)]]
SETUP_D=[[lambda:first(D,'FirstDark','深色 · 首次打开'),lambda:menu(D,'MenuDark','深色 · 菜单栏'),lambda:b.findfile(D,'SearchFileDark','深色 · 搜索文件'),lambda:dialogs(D,'DialogsDark','深色 · 需要你决定时')],
 [lambda:plugin(D,'SettingsShotDark','深色 · 设置 · 截图'),lambda:keys(D,'SettingsKeysDark','深色 · 设置 · 快捷键')]]
SHOT=[[lambda:capture0(L,'CaptureStart','截图 · 开始'),lambda:capture(L,'Capture','截图 · 已选定')],[lambda:editor(L,'Editor','编辑'),lambda:pins(L,'Pins','贴图'),lambda:editor(L,'EditorBad','编辑 · 保存失败','bad')]]
SHOT_D=[[lambda:capture(D,'CaptureDark','深色 · 截图 · 已选定'),lambda:editor(D,'EditorDark','深色 · 编辑','done')]]
