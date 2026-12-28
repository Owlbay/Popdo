from f_base import *
import f_win as W, f_long as G, f_keys as K
# 鼠标（组件「滚动」）。规格见 specs/mouse-scroll/spec.md 第 9、10 节。
# 应用名与图标都是虚构的，不画真实的同类工具。
I['mouse']='<rect x="6.500" y="3.500" width="11" height="17" rx="5.500"/><path d="M12 7v3.500"/>'
FEAT='鼠标'; ACT_='调整鼠标滚动'; RIVAL='滚轮助手'
# 用词已定（2026-12-28）：(名称, 小的一端, 大的一端)
SPEED=('速度','慢','快'); EASE=('顺滑程度','干脆','柔和')
TICK=''   # 默认位置只有一道短线，下面不加字
def pct(v,lo,hi): return round((v-lo)/(hi-lo)*100,1)
# ---- 设置
def sideM(T,**k):
    """设置左侧栏：「窗口」之后多出「鼠标」一行，次序 85，在「查快捷键」之前。"""
    b=f'<button aria-current="page" style="border:0;background:{T["sel"]};color:#fff;font:400 13px {FONT};height:30px;flex:none;padding:0 10px;border-radius:7px;display:flex;align-items:center;gap:9px;text-align:left;white-space:nowrap">{ic("mouse",17)}<span>{FEAT}</span></button>'
    a,z=K.sidek(T,FEAT,**k).rsplit('<button ',1); return a+b+'<button '+z
def slide(T,w,v,lo,hi,std,say,off=False):
    n,a,b=w; p=pct(std,lo,hi)
    x=t(TICK,12,T['t2'],400,f'position:absolute;left:{p}%;top:25px;transform:translateX(-50%);white-space:nowrap') if TICK else ''
    s=f'<span style="position:relative;flex:none;display:flex">{G.slider(T,pct(v,lo,hi),210,n+"，"+say,v)}<span title="默认" style="position:absolute;left:calc({p}% - 1px);top:21px;width:2px;height:5px;border-radius:1px;background:{T["t3"]}"></span>{x}</span>'
    e=lambda x,al:t(x,12,T['t2'],400,f'flex:none;min-width:26px;text-align:{al};white-space:nowrap')
    return line(t(n),SP,e(a,'right'),s,e(b,'left'),h=76 if TICK else 44,s='opacity:.45' if off else '')
def speed(T,v=1.5,off=False): return slide(T,SPEED,v,.5,4,1.5,f'{v:g} 倍',off)
def ease(T,v=.4,off=False): return slide(T,EASE,v,.15,.8,.4,f'{v:g} 秒',off)
def main(T,smooth=True,v=1.5,d=.4):
    return group(T,line(t('反转方向'),t('触控板不变',12,T['t2']),SP,sw(1,T,'反转方向',small=True)),line(t('平滑'),SP,sw(smooth,T,'平滑',small=True)),speed(T,v,not smooth),ease(T,d,not smooth))
def excl(T,apps):
    r=lambda a,n:line(W.appic(*a,26),t(n),SP,tool(T,'minus','移除「'+n+'」',s=15,w=30))
    add=line(f'<button style="border:0;padding:0;background:none;display:flex;align-items:center;gap:11px;color:{T["tx"]};font-family:{FONT}">{ic("plus",15)}{t("添加应用")}</button>')
    return group(T,*[r(*a) for a in apps],add,label='不调整的应用')
def foot(T): return col(t('触控板、妙控鼠标和自带平滑的鼠标保持原样。',12,T['t2']),t(f'滚不动时，从菜单栏关掉「{ACT_}」，或退出 {NAME}；还不行，按住 Shift 重新打开它。',12,T['t2']),gap=4,s='padding:0 2px')
def bar_(T,x,b=''): return f'<div role="status" style="background:{T["warnbg"]};border-radius:10px;min-height:48px;padding:6px 8px 6px 14px;box-sizing:border-box;display:flex;align-items:center;gap:10px;color:{T["warn"]}">{ic("warn",18)}{t(x,13,T["tx"],500)}{SP}{btn(b,T,"p") if b else ""}</div>'
APPS2=[(W.DRAW,'画板'),(('screen','#2F6DA8'),'远程桌面')]
def setm(T,file,title,h,top='',apps=(),**k):
    b=top+main(T,**k)+group(T,kr(T,'mouse',ACT_,addk(T,ACT_)))+excl(T,apps)+foot(T)
    page(file,title,900,h+80,window(T,sideM(T)+pane(T,h1(FEAT)+SP+sw(1,T,'开启'+FEAT),b),820,h,40,40),BG(T))
def setok(T,file,title): setm(T,file,title,600,apps=APPS2,v=2.2,d=.3)
def setplain(T,file,title): setm(T,file,title,600,smooth=False)
def setrival(T,file,title): setm(T,file,title,660,top=bar_(T,f'「{RIVAL}」可能也在改滚动。方向或手感不对时，先关掉其中一个。'),apps=APPS2,v=2.2,d=.3)
# ---- 页顶那一行：同时只有一行，宽度与设置页里相同
def issue(T,file,title):
    card=lambda *a:group(T,line(*a,s=f'color:{T["tx"]}'))   # 画板底上没有页面的文字色，要自己带
    cells(T,file,title,[
     ('没授权',bar_(T,f'{FEAT}需要「辅助功能」权限','去允许')),
     ('授权了，系统仍没有放行',bar_(T,f'系统没有放行，在系统设置里把 {NAME} 关掉再打开','打开系统设置')),
     ('只放行了部分应用',bar_(T,f'要对全部应用放行，在系统设置里允许 {NAME} 控制全部应用','打开系统设置')),
     ('平滑停了：屏幕时钟或事件标记出问题',bar_(T,'平滑停了，方向不受影响','重新开始')),
     ('平滑停了：不许投递',bar_(T,'平滑停了，系统没有放行','打开系统设置')),
     ('出错太多',bar_(T,'出错太多，已停止调整','重新开始')),
     ('连续两次没有正常退出',bar_(T,'连续两次没有正常退出，先不调整滚动','继续')),
     ('用户暂停',card(ic('base_pause',17,T['warn']),t('已暂停',13,'',500),SP,btn('继续',T,'p'))),
     ('两项都关',card(t('反转和平滑都关着，滚轮保持原样'))),
     ('同类工具不止一个（单独一条，接在页顶那一行下面）',bar_(T,f'「{RIVAL}」等 2 个应用可能也在改滚动。方向或手感不对时，先关掉其中一个。')),
    ],2,1288,565)
# ---- 首次打开
def ask(T,file,title):
    rd=lambda n,on=False:f'<div style="height:38px;padding:0 12px;display:flex;align-items:center;gap:10px">{radio(T,on,n)}{t(n)}</div>'
    opt=f'<div role="radiogroup" aria-label="滚轮怎么变" style="border-radius:10px;background:{T["ctl"]}">{rd("只平滑",True)}{rd("只反转方向")}{rd("平滑和反转")}</div>'
    a=alert(T,APPICON(44,T),'想让鼠标滚轮怎么变？','触控板不受影响，之后可以在设置里改。',[btn('取消',T),btn('打开',T,'p')],extra=opt)
    page(file,title,460,338,f'<div style="padding:40px">{a}</div>',BG(T))
# ---- 菜单「全部工具」
def tools_(T,on,long_=False):
    """打勾的一项在图标前面多一列勾，整张菜单跟着让出这一列，由系统菜单自己排。"""
    def it(i,n,k='',mark=False):
        c=f'<span {"role=img aria-label=已打勾" if mark else ""} style="flex:none;width:14px;display:flex">{ic("check",14,"currentColor",2.4) if mark else ""}</span>' if on else ''
        return f'<div role="menuitem{"checkbox" if i=="mouse" else ""}" {f"aria-checked={str(on).lower()}" if i=="mouse" else ""} style="height:28px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:9px;color:{T["tx"]}">{c}{ic(i,16)}{t(n,13,"",400,"white-space:nowrap")}{SP}{k and t(k,12,T["t2"],400,"white-space:nowrap" if i=="mouse" else "letter-spacing:1px")}</div>'
    S=[[('search','搜索','⌃⌘J'),('clip','剪贴板历史'),('keysCmd','全部快捷键')],
       [('shot','区域截图','⌃⌘S'),('win','窗口截图'),('screen','全屏截图')]+[('long','长截图')]*(not long_),   # 正在进行的已在首层，这里不重复
       [('edit','编辑剪贴板图片'),('pin','从剪贴板钉住')],
       [('ocr','截图识字'),('trans','文字翻译')],
       [('rec','录屏'),('grid','窗口布局','›')],
       [('mouse',ACT_,'长截图结束后继续' if long_ else '',on)],
       [('base_tog','管理功能…')]]
    hr=f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'
    return f'<div role="menu" aria-label="全部工具" style="width:300px;box-sizing:border-box;padding:6px;border-radius:12px;background:{SOLID(T)};box-shadow:{T["shadow"]};color:{T["tx"]}">{hr.join("".join(it(*x) for x in s) for s in S)}</div>'
def menu(T,file,title):
    cells(T,file,title,[('正在处理',tools_(T,True)),('没有在处理：暂停、没授权或停了',tools_(T,False)),('正在长截图，平滑暂缓',tools_(T,True,True))],3,1044,624)
def rows_(T,s): return [f(setok,T,'MouseSet'+s,'设置 · 鼠标'),f(setplain,T,'MouseSetPlainOff'+s,'设置 · 平滑关着'),f(setrival,T,'MouseSetRival'+s,'设置 · 有同类工具')],[f(issue,T,'MouseSetIssue'+s,'页顶那一行的各种样子')],[f(ask,T,'MouseAsk'+s,'首次打开鼠标'),f(menu,T,'MouseMenu'+s,'全部工具 · 调整鼠标滚动')]
ROWS=[*rows_(L,''),*rows_(D,'Dark')]
