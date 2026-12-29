from f_base import *
import f_win as W
# 全部快捷键（功能名「查快捷键」）的入口与跳转落点。规格见 specs/shortcut-map/spec.md。
# 面板本身的画板在 f_sheet.py（specs/shortcut-sheet/spec.md），它复用本文件的常量与函数。
I['keysCmd']='<path d="M9 9h6v6H9zM9 9V6.500A2.500 2.500 0 1 0 6.500 9H9M15 9V6.500A2.500 2.500 0 1 1 17.500 9H15M9 15v2.500A2.500 2.500 0 1 1 6.500 15H9M15 15v2.500A2.500 2.500 0 1 0 17.500 15H15"/>'
APP='画板'   # 虚构的当前应用
FEAT='查快捷键'   # 功能名；动作和面板叫「全部快捷键」
appi=lambda s=16:W.appic(*W.DRAW,s)
# 地球仪键。画成图形，不用彩色字符。
GLB='<svg role="img" aria-label="地球仪键" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" style="flex:none;display:block;margin-right:2px"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 2.500 4.500 5.500 4.500 9s-1.500 6.500-4.500 9c-3-2.500-4.500-5.500-4.500-9S9 5.500 12 3"/></svg>'
AREA='⌃⌘A'    # 「区域截图」在本文件里的例子键。⌃⌘S 只留给「系统保留」那两格
def go(T,x):
    """底栏右边：选中行的去处。全面板只有这一处写去处，能点。"""
    return f'<button style="flex:none;border:0;background:transparent;padding:0;display:flex;align-items:center;gap:8px;font:inherit;color:{T["t2"]}">{cap("⏎",T,False,11)}{t(x,12,T["t2"],400,"white-space:nowrap")}</button>'
# ---- 设置与跳转
def sidek(T,cur,**k):
    """设置左侧栏：功能列表多出「查快捷键」一行。"""
    c=cur==FEAT; a=f'background:{T["sel"]};color:#fff' if c else f'color:{T["tx"]}'
    b=f'<button {"aria-current=page" if c else ""} style="border:0;background:transparent;font:400 13px {FONT};height:30px;flex:none;padding:0 10px;border-radius:7px;display:flex;align-items:center;gap:9px;text-align:left;white-space:nowrap;{a}">{ic("keysCmd",17)}<span>{FEAT}</span></button>'
    return side2(T,cur,**k).replace('</nav>',b+'</nav>')
ON=('搜索','截图','剪贴板','识字')
def setk(T,file,title,cur,hd,body,ov='',h=560,**k): page(file,title,900,h+80,window(T,sidek(T,cur,**k)+pane(T,hd,body)+ov,820,h,40,40),BG(T))
FB=lambda T:f'<div role="searchbox" style="width:190px;height:28px;box-sizing:border-box;border-radius:7px;background:{T["ctl"]};display:flex;align-items:center;gap:7px;padding:0 9px;color:{T["t2"]}">{ic("search",14)}{t("动作或按键",13)}</div>'
def keyrows(T,sel=False):
    # 快捷键页。sel：「剪贴板历史」那一行被选中，样子与在页里点选它完全相同（页里现有的 16% 强调色底，圆角 8，四边缩进 2）
    tint='rgba(10,102,224,.16)' if T is L else 'rgba(59,139,255,.22)'
    clipr=line(ic('clip',16,T['t2']),t('剪贴板历史'),SP,wm(T,'已被占用'),cap('⌃⌘V',T),h=34,s=f'margin:2px;padding:4px 12px;border-radius:8px;background:{tint}') if sel else kr(T,'clip','剪贴板历史',cap('⌥⌘V',T))
    if sel: clipr=clipr.replace('<div ','<div aria-selected="true" ',1)
    b=group(T,kr(T,'search','搜索',cap('⌃⌘J',T)),clipr,kr(T,'keysCmd','全部快捷键',addk(T,'全部快捷键')),label='查找')
    b+=group(T,kr(T,'shot','区域截图',cap(AREA,T)),kr(T,'win','窗口截图',*([wm(T,'「应用程序窗口」在用'),cap('⌃↓',T)] if sel else [cap('⇧⌘2',T)])),kr(T,'screen','全屏截图',addk(T,'全屏截图')),kr(T,'pin','从剪贴板钉住',cap('⌃⌘P',T)),label='图片')
    b+=group(T,kr(T,'ocr','截图识字',cap('⌃⌘O',T)),kr(T,'trans','截图翻译',t('翻译未开启',12,T['t2']),btn('去开启',T,s='height:24px;font-size:12px;padding:0 9px'),f'<span style="opacity:.55;display:flex">{cap("⌃⌘T",T)}</span>'),label='语言')
    return b
def jumpset(T,file,title):
    # 跳过来之后：查找框是空的，不在「固定按键」子页，那一行被选中并滚到，没有进入录入
    setk(T,file,title,'快捷键',h1('快捷键')+SP+FB(T)+ib(T,'more','更多'),keyrows(T,True),badge=('快捷键',),on=ON)
def more(T,file,title):
    # 快捷键页「更多」菜单多一项，直达面板
    m=popm(T,[('key','固定按键',''),('keysCmd','全部快捷键','','hot'),None,('undo','恢复一项功能的默认','›'),('undo','全部恢复默认…','')],210,'position:absolute;right:24px;top:48px','更多')
    setk(T,file,title,'快捷键',h1('快捷键')+SP+FB(T)+ib(T,'more','更多'),keyrows(T),m,on=ON)
# ---- 入口
def menu(T,file,title):
    a=popm(T,[('search','搜索','⌃⌘J'),('shot','区域截图',AREA),('ocr','截图识字',''),('trans','文字翻译',''),None,('more','全部工具','›','hot'),('gear','设置…',''),('power','退出','')],258,'position:absolute;right:74px;top:36px','菜单')
    b=popm(T,[('search','搜索','⌃⌘J'),('clip','剪贴板历史','⌥⌘V'),('keysCmd','全部快捷键','','hot'),None,('shot','区域截图',AREA),('win','窗口截图','⇧⌘2'),('screen','全屏截图',''),None,('edit','编辑剪贴板图片',''),('pin','从剪贴板钉住','⌃⌘P'),None,('ocr','截图识字','⌃⌘O'),('trans','文字翻译',''),None,('base_tog','管理功能…','')],240,'position:absolute;right:334px;top:158px','全部工具')
    page(file,title,620,560,mbar(T)+a+b,MB(T))
def search(T,file,title):
    sp(T,file,title,qh(T,'查快捷键',cat='全部'),LB(ri(T,'keysCmd','全部快捷键','','⏎',True)+frow(T,'快捷键速查.md','工作目录 / 说明')),288)
ROWS=[
[f(jumpset,L,'KeysJumpSettings','去修改之后 · 快捷键页的那一行')],
[f(menu,L,'KeysMenu','菜单里的入口'),f(search,L,'KeysSearch','搜索里的入口'),f(more,L,'KeysMore','快捷键页里的入口')],
]
