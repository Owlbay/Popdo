from f_base import *
import f_win as W
# 全部快捷键（功能名「查快捷键」）。规格见 specs/shortcut-map/spec.md。
# 面板外形照搜索面板：宽 680、圆角 16、输入行 60、底栏 38；列表行高 36，面板最高 620。
# 行内没有按钮：去处只写在底栏右边。单击选中，双击或 ⏎ 前往。
I['keysCmd']='<path d="M9 9h6v6H9zM9 9V6.500A2.500 2.500 0 1 0 6.500 9H9M15 9V6.500A2.500 2.500 0 1 1 17.500 9H15M9 15v2.500A2.500 2.500 0 1 1 6.500 15H9M15 15v2.500A2.500 2.500 0 1 0 17.500 15H15"/>'
APP='画板'   # 虚构的当前应用
FEAT='查快捷键'   # 功能名；动作和面板叫「全部快捷键」
appi=lambda s=16:W.appic(*W.DRAW,s)
# 地球仪键。画成图形，不用彩色字符。
GLB='<svg role="img" aria-label="地球仪键" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" style="flex:none;display:block;margin-right:2px"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 2.500 4.500 5.500 4.500 9s-1.500 6.500-4.500 9c-3-2.500-4.500-5.500-4.500-9S9 5.500 12 3"/></svg>'
AREA='⌃⌘A'    # 「区域截图」在本文件里的例子键。⌃⌘S 只留给「系统保留」那两格
# ---- 行里的小部件
def kc(T,x,hot=False,dim=False):
    """键帽。选中行上换成半透明白底。"""
    if hot: return f'<span style="flex:none;display:inline-flex;align-items:center;height:22px;padding:0 8px;border-radius:6px;font-size:12px;letter-spacing:1px;box-sizing:border-box;border:1px solid rgba(255,255,255,.5);background:rgba(255,255,255,.18);color:#fff">{x}</span>'
    return f'<span style="opacity:.55;display:flex;flex:none">{cap(x,T)}</span>' if dim else cap(x,T)
def st(T,x,k='',hot=False):
    """行里的原因。k='warn' 是冲突，其余是次要说明。"""
    c='#fff' if hot else T['warn'] if k=='warn' else T['t2']
    return row(ic('warn',14,c) if k=='warn' else '',t(x,12,c,500 if k=='warn' else 400,'white-space:nowrap'),gap=5,s='flex:none')
NOI='<span style="width:16px;flex:none"></span>'
def er(T,i,n,sub='',right=(),hot=False,dim=False):
    """一条快捷键。返回（内容，高度）。"""
    c='#fff' if hot else T['t3'] if dim else T['tx']
    ico=NOI if not i else i if i.startswith('<') else ic(i,16,'#fff' if hot else T['t3'] if dim else T['t2'])
    s2=t(sub,12,'rgba(255,255,255,.82)' if hot else T['t2'],400,'white-space:nowrap') if sub else ''
    bg=f'background:{T["sel"]};' if hot else ''
    return f'<div role="option" aria-selected="{str(hot).lower()}" style="height:36px;box-sizing:border-box;padding:0 10px 0 12px;border-radius:9px;display:flex;align-items:center;gap:10px;{bg}color:{c}">{ico}{t(n,13,"",400,"white-space:nowrap")}{s2}{SP}{"".join(right)}</div>',36
def gh(T,n,num='',op=True,ico='',right='',warn=False):
    """组标题。warn 是「冲突」，不能收起。"""
    c=T['warn'] if warn else T['t2']
    lead=ic('warn',14,c) if warn else ic('down' if op else 'right',12,T['t2'],2)
    ex='' if warn else f'role="button" aria-expanded="{str(op).lower()}"'
    return f'<div {ex} style="height:28px;box-sizing:border-box;padding:0 10px 0 12px;display:flex;align-items:center;gap:10px;color:{c}"><span style="width:16px;flex:none;display:flex;justify-content:center">{lead}</span>{ico}{t(n,12,c,500,"white-space:nowrap")}{t(num,12,T["t2"],400,"font-variant-numeric:tabular-nums") if num else ""}{SP}{right}</div>',28
def cc(T,*rows):
    """一个键的冲突：争它的两方放在同一块里，两行各自能选中。"""
    return f'<div style="margin:0 0 4px;border-radius:9px;background:{T["warnbg"]}">{"".join(r[0] for r in rows)}</div>',sum(r[1] for r in rows)+4
def tail(T): return f'<div style="height:30px;box-sizing:border-box;padding:0 12px 0 38px;display:flex;align-items:center">{t("其他应用的全局快捷键查不到",12,T["t3"])}</div>',30
def msg(T,a,b='',h=96): return f'<div style="height:{h}px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:6px">{t(a,14,T["t2"])}{t(b,12,T["t3"]) if b else ""}</div>',h
def gap_(h=4): return f'<div style="height:{h}px"></div>',h
# ---- 输入行与底栏
def kbtn(T,on=False): return ib(T,'key','按键查找',18,34).replace('aria-label','aria-pressed="true" aria-label') .replace('background:transparent;color:'+T['tx'],'background:'+T['acc']+';color:'+T['onacc']) if on else ib(T,'key','按键查找',18,34)
def head(T,q='',keys=''):
    """查找框。q 是打的字，始终是文字；keys 是「按键查找」收到的键，才画成键块。"""
    if keys:
        c=f'<span style="flex:none;display:inline-flex;align-items:center;gap:8px;height:30px;padding:0 6px 0 11px;border-radius:8px;background:{T["ctl"]};font-size:17px;letter-spacing:2px;white-space:nowrap">{keys}<button aria-label="清除这个键" style="border:0;background:transparent;color:{T["t2"]};padding:2px;display:flex">{ic("x",12)}</button></span>'
        return qh(T,'',c,kbtn(T))
    return qh(T,q,'',kbtn(T)) if q else qh(T,'动作或按键','',kbtn(T),ghost=True)
def headrec(T): return f'<div style="height:60px;box-sizing:border-box;padding:0 20px;display:flex;align-items:center;gap:13px;border-bottom:1px solid {T["sep"]}">{ic("search",22,T["t2"])}<span style="font-size:22px;color:{T["t3"]};white-space:nowrap">按下组合键</span>{SP}{t("Esc 取消",13,T["t2"],400,"white-space:nowrap")}{kbtn(T,True)}</div>'
def go(T,x):
    """底栏右边：选中行的去处。全面板只有这一处写去处，能点。"""
    return f'<button style="flex:none;border:0;background:transparent;padding:0;display:flex;align-items:center;gap:8px;font:inherit;color:{T["t2"]}">{cap("⏎",T,False,11)}{t(x,12,T["t2"],400,"white-space:nowrap")}</button>'
def foot(T,left='',right=''): return f'<div style="height:38px;box-sizing:border-box;padding:0 16px;display:flex;align-items:center;gap:8px;border-top:1px solid {T["sep"]};color:{T["t2"]}">{left}{SP}{right}</div>'
def panel(T,hd,items,left='',right='',w=680,r=16,sh=None,clip=0):
    """返回（面板，高度）。items 是若干（内容，高度）。clip 是列表区的高度：到了面板最高 620 就滚动。"""
    b=''.join(x for x,_ in items); lh=clip or 16+sum(y for _,y in items)
    bar=f'<span aria-hidden="true" style="position:absolute;right:3px;top:6px;width:5px;height:{lh*lh//(16+sum(y for _,y in items))-12}px;border-radius:3px;background:{T["ctl2"]}"></span>' if clip else ''
    lst=f'<div role="listbox" {"data-clip=1" if clip else ""} style="padding:8px;box-sizing:border-box;position:relative;{f"height:{clip}px;overflow:hidden" if clip else ""}">{b}{bar}</div>'
    return f'<div role="dialog" aria-label="全部快捷键" style="width:{w}px;border-radius:{r}px;overflow:hidden;background:{T["glass"]};box-shadow:{sh or T["shadow"]};color:{T["tx"]}">{hd}{lst}{foot(T,left,right)}</div>',60+lh+38
def board(T,file,title,hd,items,left='',right='',clip=0):
    p,h=panel(T,hd,items,left,right,clip=clip)
    page(file,title,760,h+80,f'<div style="position:absolute;left:40px;top:40px">{p}</div>',SB(T))
# ---- 内容：全是虚构例子
def own(T,hot='',skip=(),off=True):
    """Popdo 的全局键。"""
    a=[('search','搜索','⌃⌘J'),('clip','剪贴板历史','⌥⌘V'),('shot','区域截图',AREA),('win','窗口截图','⇧⌘2'),('pin','从剪贴板钉住','⌃⌘P'),('ocr','截图识字','⌃⌘O')]
    r=[er(T,i,n,'',[kc(T,k,n==hot)],n==hot) for i,n,k in a if n not in skip]
    if off: r.append(er(T,'trans','截图翻译','',[st(T,'翻译未开启'),kc(T,'⌃⌘T',dim=True)],dim=True))
    return r
def closed(T,*names,sys='42'):
    # 固定按键与快捷键页「固定按键」是同一份：16 行
    d={'固定按键':gh(T,'固定按键','16',False),'应用':gh(T,APP,'',False,appi()),'系统':gh(T,'系统',sys,False),NAME:gh(T,NAME,'7',False)}
    return [d[n] for n in names]
def main(T,file,title):
    board(T,file,title,head(T),[gh(T,APP,'9',True,appi())]+approws(T,'新建')+[gh(T,NAME,'7')]+own(T)+closed(T,'固定按键','系统')+[tail(T)],clip=522)   # 当前应用在最前；到了最高 620，往下滚还有
def conflicts(T,hot):
    """两个键有冲突：一个查得出是系统的哪一项，一个查不出是谁。"""
    h=lambda n:n==hot
    a=cc(T,er(T,'win','窗口截图','',[st(T,'「应用程序窗口」在用','warn',h('窗口截图')),kc(T,'⌃↓',h('窗口截图'))],h('窗口截图')),
            er(T,'gear','应用程序窗口','系统 · 调度中心',[],h('应用程序窗口')))
    b=cc(T,er(T,'clip','剪贴板历史','',[st(T,'已被占用','warn',h('剪贴板历史')),kc(T,'⌃⌘V',h('剪贴板历史'))],h('剪贴板历史')))
    return [gh(T,'冲突','2',warn=True),a,b,gap_(2)]
def conflict(T,file,title,hot='窗口截图'):
    # 进了冲突组的行不在原组重复：Popdo 7 变 5，「系统」42 变 41
    dest='打开系统设置' if hot=='应用程序窗口' else '去修改'
    board(T,file,title,head(T),conflicts(T,hot)+closed(T,'应用')+[gh(T,NAME,'5')]+own(T,skip=('剪贴板历史','窗口截图'))+closed(T,'固定按键','系统',sys='41')+[tail(T)],right=go(T,dest))
def find(T,file,title):
    # 查「截」：按名称命中 Popdo 的 4 行，按所在界面命中「截图选区」的 6 行，按分类命中「截屏」的 3 行
    fx=lambda n,*k:er(T,'',n,'截图选区',[kc(T,x) for x in k])
    sy=lambda n,k:er(T,'gear',n,'截屏',[kc(T,k)])
    it=[gh(T,NAME,'4'),er(T,'shot','区域截图','',[kc(T,AREA,True)],True),er(T,'win','窗口截图','',[kc(T,'⇧⌘2')]),er(T,'ocr','截图识字','',[kc(T,'⌃⌘O')]),er(T,'trans','截图翻译','',[st(T,'翻译未开启'),kc(T,'⌃⌘T',dim=True)],dim=True)]
    it+=[gh(T,'固定按键','6'),fx('复制','⏎'),fx('保存','⌘S'),fx('从中央开始','空格'),fx('换屏','Tab'),fx('移动 1 像素','↑','↓','←','→'),fx('取消','Esc')]
    it+=[gh(T,'系统','3'),sy('将屏幕图片存储为文件','⇧⌘3'),sy('将所选区域的图片存储为文件','⇧⌘4'),sy('截屏和录制选项','⇧⌘5'),tail(T)]
    board(T,file,title,head(T,'截'),it,right=go(T,'去修改'),clip=522)   # 到了最高 620，往下滚还有
def lookup(T,file,title):
    # 打的字始终是文字。次序是能查到的里面谁先收到：系统、Popdo 的全局键、当前应用的菜单
    it=[er(T,'gear','应用程序窗口','系统 · 调度中心',[],True),
        er(T,'win','窗口截图',NAME,[st(T,'「应用程序窗口」在用','warn')]),
        er(T,appi(),'下移一层',APP+' · 排列',[st(T,'被盖住')],dim=True),tail(T)]
    board(T,file,title,head(T,'ctrl down'),it,right=go(T,'打开系统设置'))
def noperm(T,file,title):
    it=[gh(T,APP,'',True,appi()),er(T,'',f'需要「辅助功能」权限','',[],True)]+closed(T,NAME,'固定按键','系统')+[tail(T)]
    board(T,file,title,head(T),it,right=go(T,'去允许'))
APPROWS=[('新建','文件','⌘N',''),('导出…','文件','⇧⌘E',''),('撤销','编辑','⌘Z',''),('全选同类','编辑',AREA,'own'),('复制样式','编辑','⌥⌘C',''),('下移一层','排列','⌃↓','sys'),('放大','显示','⌘+',''),('适合窗口','显示','⌘0',''),('进入全屏幕','显示',GLB+'F','')]
def approws(T,hot='全选同类',n=9):
    o=[]
    for a,m,k,z in APPROWS[:n]:
        h=a==hot; x={'own':'被「区域截图」盖住','sys':'被系统盖住'}.get(z,'')
        o.append(er(T,'',a,m,([st(T,x,'',h)] if x else [])+[kc(T,k,h,dim=bool(x) and not h)],h,dim=bool(x) and not h))
    return o
def appscene(T,file,title):
    it=[gh(T,APP,'9',True,appi())]+approws(T)+closed(T,NAME,'固定按键','系统')+[tail(T)]
    p,h=panel({**T,'glass':SOLID(T)},head(T),it,right=go(T,'去修改'))   # 压在窗口上，用不透明的底
    menus=f'<div style="position:absolute;left:0;top:0;height:30px;display:flex;align-items:center;gap:20px;padding:0 18px;color:{T["tx"]};font-size:13px;white-space:nowrap"><span style="font-weight:600">{APP}</span>'+''.join(f'<span>{x}</span>' for x in('文件','编辑','排列','显示','窗口','帮助'))+'</div>'
    b=W.awin(T,56,64,560,470,'未命名.画板')+f'<div style="position:absolute;left:260px;top:60px">{p}</div>'
    page(file,title,1200,720,W.desktop(T,b,hot=False,top=menus),W.WALL(T))
def states(T,file,title):
    pn=lambda *x:f'<div style="border-radius:14px;overflow:hidden;background:{T["glass"]};box-shadow:0 10px 30px rgba(0,0,0,.25);color:{T["tx"]}">{"".join(x)}</div>'
    lb=lambda *it:f'<div role="listbox" style="padding:8px">{"".join(x for x,_ in it)}</div>'
    retry=row(ic('warn',15,T['warn']),t(f'没读完「{APP}」的菜单',12,T['tx'],400,'white-space:nowrap'),btn('重试',T,s='height:24px;font-size:12px;padding:0 9px;white-space:nowrap'),gap=8,s='flex:none')
    one=lambda i,n,why,k:pn(lb(gh(T,'冲突','1',warn=True),cc(T,er(T,i,n,'',[st(T,why,'warn'),kc(T,k)]))))
    cells(T,file,title,[
     ('按键查找：等按键',pn(headrec(T))),
     ('按键查到的键：整块显示，⌫ 清掉',pn(head(T,keys='⌃↓'),lb(er(T,'gear','应用程序窗口','系统 · 调度中心',[],True)),foot(T,'',go(T,'打开系统设置')))),
     ('打字反查，没有查到',pn(head(T,'opt cmd k'),lb(msg(T,'没查到','其他应用的全局快捷键查不到',88)))),
     ('按名称查没有结果',pn(head(T,'录音'),lb(msg(T,'没有结果',h=64)))),
     ('自己的两个动作同一个键',pn(lb(gh(T,'冲突','1',warn=True),cc(T,er(T,'win','窗口截图','',[st(T,'「区域截图」在用','warn'),kc(T,AREA)]),er(T,'shot','区域截图',NAME))))),
     ('撞上固定按键',one('win','窗口截图','「搜索」的固定按键','⌘K')),
     ('系统保留，没注册上',one('shot','区域截图','系统快捷键在用','⌃⌘S')),
     ('系统不接受',one('win','窗口截图','系统不接受','⌃⌥F')),
     ('不合规，对不上原因',one('win','窗口截图','组合键不可用','⇧2')),
     ('生效，但与系统保留键同键：不计冲突',pn(lb(gh(T,NAME,'1'),er(T,'shot','区域截图','',[st(T,'系统可能在用'),kc(T,'⌃⌘S')])))),
     ('功能没开启',pn(lb(er(T,'trans','截图翻译','',[st(T,'翻译未开启',hot=True),kc(T,'⌃⌘T',True)],True)),foot(T,'',go(T,'去开启')))),
     ('缺搭配',pn(lb(er(T,'ocr','截图识字','',[st(T,'需要识字',hot=True),kc(T,'⌃⌘O',True)],True)),foot(T,'',go(T,'去开启')))),
     ('固定按键被系统盖住',pn(lb(gh(T,'固定按键','16'),er(T,'','更多动作','搜索',[st(T,'被系统盖住',hot=True),kc(T,'⌘K',True)],True)),foot(T,'',go(T,'打开系统设置')))),
     (f'服务被 {NAME} 的键盖住：不是冲突',pn(lb(gh(T,'系统','42'),er(T,'gear','新建备忘录','服务',[st(T,'被「搜索」盖住'),kc(T,'⌃⌘J',dim=True)],dim=True)))),
     ('还没有设置全局键',pn(lb(gh(T,NAME,''),er(T,'','还没有设置快捷键','',[],True)),foot(T,'',go(T,'去设置')))),
     ('正在读菜单',pn(lb(gh(T,APP,'',True,appi(),spin(T,14,'正在读取'))))),
     ('没读完',pn(lb(gh(T,APP,'12',True,appi()),*approws(T,'',2)),foot(T,retry))),
     ('读不了',pn(lb(gh(T,APP,'',True,appi()),er(T,'',f'读不了「{APP}」的菜单','',[],dim=True)))),
     (f'前台是 {NAME} 自己，没有当前应用一组',pn(lb(*closed(T,NAME,'固定按键','系统'),tail(T)))),
     ('反查到没有名称的系统键',pn(lb(er(T,'gear','系统快捷键','系统设置里没有这一项')))),
    ],4,1840,980)
# ---- 跳转
def jump(T,file,title): conflict(T,file,title,'剪贴板历史')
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
# ---- 设置里的一页
def settings(T,file,title):
    # 单组件功能：没有组件行，动作直接占一格；可选权限没问过时只有文字，没有按钮
    p=line(ic('win',17),t('辅助功能'),t('列出当前应用的快捷键',12,T['t2']),SP,t('用到时询问',12,T['t2']),h=42)
    b=group(T,kr(T,'keysCmd','全部快捷键',addk(T,'全部快捷键')))+group(T,p,label='权限')
    setk(T,file,title,FEAT,h1(FEAT)+SP+sw(1,T,'开启'+FEAT),b,on=ON)
# ---- 入口
def menu(T,file,title):
    a=popm(T,[('search','搜索','⌃⌘J'),('shot','区域截图',AREA),('ocr','截图识字',''),('trans','文字翻译',''),None,('more','全部工具','›','hot'),('gear','设置…',''),('power','退出','')],258,'position:absolute;right:74px;top:36px','菜单')
    b=popm(T,[('search','搜索','⌃⌘J'),('clip','剪贴板历史','⌥⌘V'),('keysCmd','全部快捷键','','hot'),None,('shot','区域截图',AREA),('win','窗口截图','⇧⌘2'),('screen','全屏截图',''),None,('edit','编辑剪贴板图片',''),('pin','从剪贴板钉住','⌃⌘P'),None,('ocr','截图识字','⌃⌘O'),('trans','文字翻译',''),None,('base_tog','管理功能…','')],240,'position:absolute;right:334px;top:158px','全部工具')
    page(file,title,620,560,mbar(T)+a+b,MB(T))
def search(T,file,title):
    sp(T,file,title,qh(T,'查快捷键',cat='全部'),LB(ri(T,'keysCmd','全部快捷键','','⏎',True)+frow(T,'快捷键速查.md','工作目录 / 说明')),288)
ROWS=[
[f(main,L,'KeysPanel','全部快捷键'),f(conflict,L,'KeysConflict','全部快捷键 · 有冲突'),f(find,L,'KeysFind','按名称查找'),f(lookup,L,'KeysLookup','按键反查')],
[f(appscene,L,'KeysApp','当前应用一组'),f(noperm,L,'KeysNoPermission','当前应用 · 没有权限')],
[f(jump,L,'KeysJump','去修改之前'),f(jumpset,L,'KeysJumpSettings','去修改之后 · 快捷键页的那一行')],
[f(states,L,'KeysStates','全部快捷键的状态')],
[f(settings,L,'KeysSettings','设置 · 查快捷键'),f(menu,L,'KeysMenu','菜单里的入口'),f(search,L,'KeysSearch','搜索里的入口'),f(more,L,'KeysMore','快捷键页里的入口')],
[f(main,D,'KeysPanelDark','全部快捷键'),f(conflict,D,'KeysConflictDark','全部快捷键 · 有冲突','应用程序窗口'),f(appscene,D,'KeysAppDark','当前应用一组'),f(lookup,D,'KeysLookupDark','按键反查')],
]
