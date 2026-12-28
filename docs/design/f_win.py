from ui2 import *
I.update({
'winUpDown':'<path d="M8.500 10L12 6.500l3.500 3.500M8.500 14l3.500 3.500 3.500-3.500"/>',
'winTerm':'<path d="M6 8l4 4-4 4M12.500 16.500H18"/>',
'winCam':'<rect x="3.500" y="7" width="11.500" height="10" rx="2.200"/><path d="M15 11l5.500-3v8L15 13"/>',
})
BG=lambda T:'#C9CDD3' if T is L else '#0E0F12'
WALL=lambda T:'#7F95A8' if T is L else '#26313B'
a13,a23=1/3,2/3
# 动作：键 -> (名称, 落点比例, 预设键)
ACT={
'l':('左半屏',(0,0,.5,1),'⌃⌥←'),'r':('右半屏',(.5,0,.5,1),'⌃⌥→'),'t':('上半屏',(0,0,1,.5),'⌃⌥↑'),'b':('下半屏',(0,.5,1,.5),'⌃⌥↓'),
'lt':('左上角',(0,0,.5,.5),'⌃⌥1'),'rt':('右上角',(.5,0,.5,.5),'⌃⌥2'),'lb':('左下角',(0,.5,.5,.5),'⌃⌥3'),'rb':('右下角',(.5,.5,.5,.5),'⌃⌥4'),
'h1':('左三分之一',(0,0,a13,1),'⌃⌥D'),'h2':('中三分之一',(a13,0,a13,1),'⌃⌥F'),'h3':('右三分之一',(a23,0,a13,1),'⌃⌥G'),
'g1':('左三分之二',(0,0,a23,1),'⌃⌥E'),'g2':('右三分之二',(a13,0,a23,1),'⌃⌥T'),
'c':('居中',(.22,.2,.56,.6),'⌃⌥C'),'m':('最大化',(0,0,1,1),'⌃⌥⏎'),'mh':('最大高度',(.3,0,.4,1),''),
'big':('放大',(.14,.1,.72,.8),''),'sml':('缩小',(.24,.2,.52,.6),''),'u':('还原',None,'⌃⌥⌫'),
'prev':('上一屏',None,'⌃⌥⇧←'),'next':('下一屏',None,'⌃⌥⇧→')}
GRID=['l','r','t','b','c','m','mh','lt','rt','lb','rb','big','sml','u','h1','h2','h3','g1','g2','prev','next']
def scr(T,k,w=46,h=30,fg=None,bd=None,hole=None,box=None):
    """小屏幕示意图：外框是屏幕，实心块是窗口落点。"""
    fg=fg or T['t2']; bd=bd or T['t3']; hole=hole or T['win']
    P=lambda d,c,sw=1.8:f'<path d="{d}" fill="none" stroke="{c}" stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round"/>'
    fr=lambda x,y,ww,hh,ex='':f'<rect x="{x}" y="{y}" width="{ww}" height="{hh}" rx="3.500" fill="none" stroke="{bd}" stroke-width="1.300" {ex}/>'
    X,Y=w/2,h/2
    if k in('prev','next'):
        ww=(w-4)/2; hh=h*.72; y=(h-hh)/2; b=fr(.7,y,ww-.7,hh)+fr(w-ww,y,ww-.7,hh); x=.7 if k=='prev' else w-ww
        cx=x+(ww-.7)/2; d=-1 if k=='prev' else 1
        b+=f'<rect x="{x+2.2:.2f}" y="{y+2.2:.2f}" width="{ww-5.1:.2f}" height="{hh-4.4:.2f}" rx="1.500" fill="{fg}"/>'+P(f'M{cx-1.5*d:.2f} {Y-3}l{3*d} 3l{-3*d} 3',hole)
    elif k=='u': b=fr(.7,.7,w-1.4,h-1.4,'stroke-dasharray="3 2.500"')+P(f'M{X-3} {Y-7}l-4 4l4 4M{X-7} {Y-3}h9a4.500 4.500 0 0 1 0 9h-4',fg)
    elif k=='none': b=fr(.7,.7,w-1.4,h-1.4,'stroke-dasharray="3 2.500"')+P(f'M{X-4} {Y-4}l8 8M{X+4} {Y-4}l-8 8',fg,1.6)
    else:
        x,y,ww,hh=box or ACT[k][1]; p=3; W,H=w-2*p,h-2*p; g=.6
        b=fr(.7,.7,w-1.4,h-1.4)+f'<rect x="{p+x*W+(g if x else 0):.2f}" y="{p+y*H+(g if y else 0):.2f}" width="{ww*W-(g if ww<1 else 0):.2f}" height="{hh*H-(g if hh<1 else 0):.2f}" rx="1.800" fill="{fg}"/>'
        if k=='big': b+=P(f'M{X-4} {Y}h8M{X} {Y-4}v8',hole)
        if k=='sml': b+=P(f'M{X-4} {Y}h8',hole)
        if k=='mh': b+=P(f'M{X-3} {Y-4.500}l3-3l3 3M{X-3} {Y+4.500}l3 3l3-3M{X} {Y-6.500}v13',hole,1.6)
    return f'<svg aria-hidden="true" width="{w}" height="{h}" viewBox="0 0 {w} {h}" style="flex:none;display:block">{b}</svg>'
def mi(T,k,w=24,h=16,hot=False):
    """小尺寸：画不清楚的几项换成图标。"""
    g={'u':'undo','mh':'winUpDown','big':'plus','sml':'minus','prev':'win_prev','next':'win_next','none':'x'}
    if k in g: return f'<span style="flex:none;width:{w}px;height:{h}px;display:flex;align-items:center;justify-content:center;color:{"#fff" if hot else T["t2"]}">{ic(g[k],16)}</span>'
    return scr(T,k,w,h,*(('#fff','#fff',T['sel']) if hot else ()))
def appic(i,c,s=18): return f'<span style="flex:none;width:{s}px;height:{s}px;border-radius:{s*.24:.0f}px;background:{c};color:#fff;display:flex;align-items:center;justify-content:center">{ic(i,int(s*.72),"#fff",2)}</span>'
TERM=('winTerm','#4A5160'); DRAW=('pen','#7A3FC4'); MEET=('winCam','#1B7A4B'); OTHER='窗格助手'
# ---- 桌面
WA=(0,30,1200,622)   # 可用区：菜单栏以下、程序坞以上
def bars(T,xs,c=None): return ''.join(f'<div style="height:10px;border-radius:3px;background:{c or T["ctl"]};width:{x}%"></div>' for x in xs)
def awin(T,x,y,w,h,ti='',on=True,s='',n=9):
    return f'<div style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;background:{T["win"]};border-radius:11px;box-shadow:0 14px 40px rgba(10,20,40,.28),0 0 0 1px rgba(0,0,0,.1);overflow:hidden;{s}"><div style="height:34px;background:{T["side"]};display:flex;align-items:center;padding:0 12px;gap:12px">{lights(T,on)}<span style="font-size:12px;color:{T["t2"]}">{ti}</span></div><div style="padding:18px 20px;display:flex;flex-direction:column;gap:16px">{bars(T,(72,90,84,60,88,40,76,92,55)[:n])}</div></div>'
def mbar(T,plain=False,hot=True):
    r='' if plain else f'<span style="width:30px;height:24px;border-radius:6px;background:{T["ctl2"] if hot else "transparent"};display:flex;align-items:center;justify-content:center">{lib.MARK(17,T["tx"])}</span>{ic("search",15)}{t("9:41",13)}'
    return f'<div style="position:absolute;left:0;right:0;top:0;height:30px;background:{T["glass"]};display:flex;align-items:center;justify-content:flex-end;gap:18px;padding:0 18px;color:{T["tx"]}">{r}</div>'
def dock(T,w,h): return f'<div role="img" aria-label="程序坞" style="position:absolute;left:{w/2-170}px;top:{h-62}px;width:340px;height:54px;border-radius:16px;box-sizing:border-box;background:{T["glass"]};display:flex;align-items:center;justify-content:center;gap:12px">'+''.join(f'<span style="width:34px;height:34px;border-radius:9px;background:{c}"></span>' for c in('#4A5160','#7A3FC4','#1B7A4B','#B5533C','#2F6DA8','#8A8F98'))+'</div>'
def land(x,y,w,h,r=12,s=''):
    """窗口落点：品牌黄框 + 半透明填充。"""
    return f'<div role="img" aria-label="窗口落点" style="position:absolute;left:{x+5}px;top:{y+5}px;width:{w-10}px;height:{h-10}px;box-sizing:border-box;border:4px solid {BR};border-radius:{r}px;background:rgba(255,181,31,.18);box-shadow:0 0 0 1px rgba(27,26,23,.55),inset 0 0 0 1px rgba(27,26,23,.35);{s}"></div>'
def at(k,wa=WA):
    x,y,w,h=wa; a,b,c,d=ACT[k][1]; return land(x+a*w,y+b*h,c*w,d*h)
def cur(x,y,s=30): return f'<svg aria-hidden="true" style="position:absolute;left:{x}px;top:{y}px" width="{s}" height="{s*1.3:.0f}" viewBox="0 0 20 26"><path d="M2 1.500v18.300l4.500-4.200 3 7 3.400-1.500-3-6.800h6.300z" fill="#111" stroke="#fff" stroke-width="1.600" stroke-linejoin="round"/></svg>'
def desktop(T,inner,w=1200,h=720,plain=False,hot=False,top=''): return f'<div data-clip="1" style="position:absolute;left:0;top:0;width:{w}px;height:{h}px;overflow:hidden;background:{WALL(T)}">{inner}{dock(T,w,h)}{mbar(T,plain,hot)}{top}</div>'
# ---- 布局面板
def panel(T,hot='',keys=True,off=(),alloff=False,head=None,port=False):
    def tile(k):
        sk,sz=(PORT.get(k,k),(46,30) if k in('prev','next') else (25,32)) if port else (k,(46,30)); n,key=ACT[sk][0],ACT[k][2]; d=alloff or k in off; h=k==hot
        st=f'background:{T["sel"]};color:#fff' if h else f'background:transparent;color:{T["t2"]}'
        kk=f'<span style="font-size:12px;line-height:16px;height:16px;letter-spacing:1px">{key if keys and not d else ""}</span>' if keys else ''
        return f'<button aria-label="{n}{"，"+key if keys and key else ""}" title="{n}" {"disabled" if d else ""} style="border:0;padding:0;border-radius:9px;height:{66 if keys else 48}px;font-family:inherit;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:6px;{st}">{f"<span style=opacity:.38>" if d else ""}{scr(T,sk,*sz,*(("#fff","rgba(255,255,255,.8)",T["sel"]) if h else ()),box=PBOX.get(k) if port else None)}{"</span>" if d else ""}{kk}</button>'
    hd=head or row(appic(*TERM,22),t('终端',14,'',600),SP,t(ACT[hot][0] if hot else '',13,T['t2']),tool(T,'gear','窗口设置',s=16,w=30),gap=9,s='height:32px')
    return f'<div role="dialog" aria-label="窗口布局" style="width:540px;box-sizing:border-box;padding:10px 14px 14px;border-radius:14px;background:{T["glass"]};color:{T["tx"]};box-shadow:{T["shadow"]};display:flex;flex-direction:column;gap:8px"><div style="padding:0 0 0 4px">{hd}</div><div style="display:grid;grid-template-columns:repeat(7,1fr);gap:4px">{"".join(tile(k) for k in GRID)}</div></div>'
PORT={'h1':'v1','h2':'v2','h3':'v3','g1':'v4','g2':'v5'}
PBOX={'c':(.15,.28,.7,.44),'mh':(.18,0,.64,1),'big':(.05,.12,.9,.76),'sml':(.12,.25,.76,.5)}
def panelscene(T,file):
    b=awin(T,90,96,470,380,'方案.md',False)+awin(T,300,230,560,340,'终端',n=7)+at('l')+f'<div style="position:absolute;left:640px;top:38px">{panel(T,"l")}</div>'
    page(file,'窗口布局',1200,720,desktop(T,b,hot=True),WALL(T))
def cell(n,x): return f'<div style="display:flex;flex-direction:column;gap:10px;min-width:0"><span style="font-size:12px;color:#3F4247">{n}</span>{x}</div>'
def panelstates(T,file):
    H=lambda *a:row(*a,gap=9,s='height:32px')
    sett=tool(T,'gear','窗口设置',s=16,w=30)
    c=[cell('没设快捷键，一块屏幕',panel(T,'',False,('prev','next','u'))),
       cell('没有可用窗口',panel(T,'',False,alloff=True,head=H(ic('win',20,T['t2']),t('没有可移动的窗口',14,'',600),SP,sett))),
       cell('缺权限',panel(T,'',False,alloff=True,head=H(ic('warn',19,T['warn']),t('移动窗口需要「辅助功能」权限',14,'',600),SP,btn('去允许',T,'p')))),
       cell('窗口大小固定',panel(T,'',False,[k for k in GRID if k not in('c','prev','next')],head=H(appic(*DRAW,22),t('画板',14,'',600),t('窗口大小固定',12,T['t2']),SP,sett))),
       cell('应用已排除',panel(T,'',False,alloff=True,head=H(appic(*MEET,22),t('会议',14,'',600),t('已排除',12,T['t2']),SP,btn('取消排除',T)))),
       cell('窗口在竖屏上',panel(T,'',False,port=True)),
    ]
    page(file,'窗口布局：状态',1200,880,f'<div style="padding:40px;display:grid;grid-template-columns:540px 540px;gap:32px 40px;align-items:start">{"".join(c)}</div>','#D3D6DA' if T is L else '#B9BDC4')
# ---- 菜单栏子菜单
def submenu(T,file):
    def m(i,n,k='',hot=False,off=False,h=26,iw=24):
        c='#fff' if hot else T['t3'] if off else T['tx']
        return f'<div role="menuitem" {"aria-disabled=true" if off else ""} style="height:{h}px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:10px;color:{c};{"background:"+T["sel"] if hot else ""}"><span style="flex:none;display:flex;width:{iw}px;justify-content:center;{"opacity:.45" if off else ""}">{i}</span>{t(n)}{SP}{t(k,12,"#fff" if hot else T["t3"] if off else T["t2"],400,"letter-spacing:1px")}</div>'
    hr=f'<div style="height:1px;background:{T["sep"]};margin:4px 10px"></div>'
    s=lambda k,hot=False,off=False:m(mi(T,k,hot=hot),ACT[k][0],ACT[k][2],hot,off)
    g=lambda *k:''.join(s(x,x=='r') for x in k)
    box=lambda x,y,w,c:f'<div role="menu" style="position:absolute;left:{x}px;top:{y}px;width:{w}px;box-sizing:border-box;padding:6px;border-radius:12px;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{c}</div>'
    M=lambda i,n,k='',hot=False:m(ic(i,16),n,k,hot,h=28,iw=16)
    HR=f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'
    main=box(286,36,240,M('search','搜索','⌃⌘J')+M('shot','区域截图','⌃⌘S')+M('ocr','截图识字')+M('grid','窗口布局','›',True)+HR+M('more','全部工具','›')+M('gear','设置…')+M('power','退出'))
    sub=box(40,120,240,g('l','r','t','b')+hr+g('lt','rt','lb','rb')+hr+g('h1','h2','h3','g1','g2')+hr+g('c','m','mh','big','sml')+hr+s('prev')+s('next')+hr+s('u')+hr+m(ic('check',15,'currentColor',2.2),'拖动吸附')+m(ic('grid',16),'布局面板'))
    page(file,'菜单栏：窗口布局',600,840,mbar(T)+main+sub,WALL(T))
I['win_prev']='<rect x="10" y="7" width="11" height="10" rx="1.800"/><path d="M7 12H2.500M5 9.500L2.500 12 5 14.500"/>'
I['win_next']='<rect x="3" y="7" width="11" height="10" rx="1.800"/><path d="M17 12h4.500M19 9.500l2.500 2.500-2.500 2.500"/>'
# ---- 搜索里选动作
def search(T,file):
    def r(k,hot=False):
        c='#fff' if hot else T['t2']
        return f'<div role="option" aria-selected="{str(hot).lower()}" style="height:44px;padding:0 12px;border-radius:9px;display:flex;align-items:center;gap:12px;{"background:"+T["sel"]+";color:#fff" if hot else ""}">{scr(T,k,30,20,*(("#fff","#fff",T["sel"]) if hot else ()))}{t(ACT[k][0],15)}{SP}{t(ACT[k][2],13,c,400,"letter-spacing:1px")}</div>'
    b=f'<div style="height:60px;padding:0 20px;display:flex;align-items:center;gap:13px;border-bottom:1px solid {T["sep"]}">{ic("search",22,T["t2"])}<span style="font-size:22px">右</span><span style="width:2px;height:26px;background:{T["acc"]};margin-left:-9px"></span>{SP}{appic(*TERM,20)}{t("终端",13,T["t2"])}</div><div role="listbox" style="padding:8px">{r("r",True)}{r("rt")}{r("rb")}{r("h3")}{r("g2")}</div>'
    page(file,'搜索：窗口动作',760,382,f'<div style="position:absolute;left:40px;top:40px;width:680px;border-radius:16px;overflow:hidden;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{b}</div>','#8FA3B4' if T is L else '#1A2229')
# ---- 拖动吸附
def dragscene(T,k,wx,wy,cx,cy,plain=False,bx=630):
    ti=lambda x:'' if plain else x
    return desktop(T,awin(T,bx,110,480,400,ti('方案.md'),False,'box-shadow:0 0 0 2px rgba(0,0,0,.14)' if plain else '')+at(k)+awin(T,wx,wy,560,330,ti('终端'),s='box-shadow:0 0 0 2px rgba(0,0,0,.14)' if plain else '',n=7),plain=plain,top=cur(cx,cy,44 if plain else 28))
def snap(T,file): page(file,'拖动吸附',1200,720,dragscene(T,'l',-190,286,3,298),WALL(T))
def zones(T,file):
    z=.45
    mini=lambda *a,**k:f'<div style="width:540px;height:324px;border-radius:12px;overflow:hidden;position:relative;box-shadow:0 0 0 1px rgba(0,0,0,.25)"><div data-clip="1" style="width:1200px;height:720px;transform:scale({z});transform-origin:0 0;position:absolute;left:0;top:0">{dragscene(T,*a,plain=True,**k)}</div></div>'
    c=[cell('左上角',mini('lt',-150,30,4,5)),cell('上边',mini('m',330,30,640,5,bx=660)),cell('右边',mini('r',880,280,1158,292,bx=80)),cell('下边左段',mini('h1',20,650,330,660))]
    page(file,'拖动吸附：角和边',1200,820,f'<div style="padding:40px;display:grid;grid-template-columns:540px 540px;gap:32px 40px">{"".join(c)}</div>','#D3D6DA' if T is L else '#B9BDC4')
# ---- 多屏
def disp(T,x,y,w,h,inner,main=True):
    b=f'<div style="position:absolute;left:0;top:0;right:0;height:16px;background:{T["glass"]}"></div>'
    d=f'<div style="position:absolute;left:{w/2-60}px;bottom:5px;width:120px;height:20px;border-radius:7px;background:{T["glass"]}"></div>' if main else ''
    return f'<div data-clip="1" style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;border-radius:12px;overflow:hidden;background:{WALL(T)};box-shadow:0 0 0 7px #1B1C1F,0 14px 34px rgba(0,0,0,.35)">{inner}{b}{d}</div>'
def screens(T,file):
    A=(60,170,700,438); B=(774,60,366,600); lw=round(A[2]/3); hh=round((600-16)/3); y=232
    a=disp(T,*A,awin(T,270,124,390,260,on=False,n=7)+f'<div style="position:absolute;left:5px;top:21px;width:{lw-10}px;height:{438-16-30-10}px;box-sizing:border-box;border:2px dashed #fff;border-radius:10px"></div>')
    b=disp(T,*B,awin(T,40,250,280,280,on=False,n=8)+awin(T,9,25,348,hh-18,on=True,s='border-radius:7px',n=4)+land(0,16,366,hh,11,'background:transparent'),False)
    x0,x1=60+lw+122,B[0]-24
    p=f'M{x0} {y}H{x1}M{x1-12} {y-11}l12 11-12 11'
    arr=f'<svg aria-hidden="true" style="position:absolute;left:0;top:0" width="1200" height="720" fill="none" stroke-linecap="round" stroke-linejoin="round"><path d="{p}" stroke="{INK}" stroke-width="7"/><path d="{p}" stroke="#fff" stroke-width="3.500"/></svg>'
    key=f'<div style="position:absolute;left:{60+lw+18}px;top:{y-17}px">{badge("⌃⌥⇧→",T,"height:34px;font-size:15px;letter-spacing:2px")}</div>'
    page(file,'移到下一屏',1200,720,a+b+arr+key,BG(T))
def seam(T,file):
    def two(on):
        A=(7,60,270,190); B=(291,7,242,300)
        a=disp(T,*A,awin(T,20,40,150,110,on=False,n=2)+(land(135,16,135,144,9,'border-width:3px') if on else ''))
        b=disp(T,*B,awin(T,56,196,160,88,on=False,n=1),False)
        w=awin(T,184,112,160,96,n=1)
        return f'<div style="position:relative;width:540px;height:314px">{a}{b}{w}{cur(270,120,22)}</div>'
    c=[cell('默认：拖过接缝不吸附',two(False)),cell('打开接缝吸附：停一下出现落点',two(True))]
    page(file,'两屏接缝',1200,440,f'<div style="padding:40px;display:grid;grid-template-columns:540px 540px;gap:40px">{"".join(c)}</div>','#D3D6DA' if T is L else '#B9BDC4')
# ---- 设置
def seg(T,items,cur,label,full=False):
    return f'<div role="group" aria-label="{label}" style="display:flex;flex:none;gap:2px;padding:2px;border-radius:8px;background:{T["ctl"]}">'+''.join(f'<button aria-pressed="{str(n==cur).lower()}" style="{"flex:1 1 0;" if full else ""}white-space:nowrap;height:26px;padding:0 14px;border:0;border-radius:6px;font:{500 if n==cur else 400} 13px {FONT};color:{T["tx"]};background:{(T["win"] if T is L else T["off"]) if n==cur else "transparent"};{"box-shadow:0 1px 3px rgba(0,0,0,.18)" if n==cur else ""}">{n}</button>' for n in items)+'</div>'
def pop(T,x,label): return f'<button aria-label="{label}" aria-haspopup="menu" style="flex:none;height:26px;padding:0 6px 0 10px;border:0;border-radius:7px;background:{T["ctl"]};color:{T["tx"]};display:inline-flex;align-items:center;gap:6px;font:400 13px {FONT}">{x}{ic("winUpDown",14)}</button>'
def step(T,v,label,bad=False):
    bt=lambda i,n:f'<button aria-label="{label}{n}" style="border:0;background:transparent;color:{T["tx"]};width:26px;height:24px;padding:0;display:flex;align-items:center;justify-content:center">{ic(i,13)}</button>'
    return f'<span style="flex:none;display:inline-flex;align-items:center;border-radius:7px;background:{T["ctl"]};{"box-shadow:0 0 0 2px "+T["bad"] if bad else ""}">{bt("minus","减小")}<span style="min-width:44px;text-align:center;font-size:13px;font-variant-numeric:tabular-nums">{v} 点</span>{bt("plus","增大")}</span>'
def addkey(T,n): return f'<button aria-label="为「{n}」录入快捷键" style="flex:none;height:22px;width:34px;border-radius:6px;border:1px dashed {T["t3"]};background:transparent;color:{T["t2"]};display:inline-flex;align-items:center;justify-content:center;padding:0">{ic("plus",13)}</button>'
TABS=['布局','拖动吸附','排除的应用']
def setpage(T,file,title,tab,body,h=560,warn=False,over='',tabs=True):
    perm=f'<div style="background:{T["warnbg"]};border-radius:10px;min-height:48px;padding:6px 8px 6px 14px;box-sizing:border-box;display:flex;align-items:center;gap:10px;color:{T["warn"]}">{ic("warn",18)}{t("移动窗口需要「辅助功能」权限",13,T["tx"],500)}{SP}{btn("去允许",T,"p")}</div>' if warn else ''
    p=pane(T,h1('窗口')+SP+sw(1,T,'开启窗口'),row(seg(T,TABS,tab,'窗口设置'),s='justify-content:center')+perm+body)
    page(file,title,900,h+80,window(T,side(T,'窗口',('窗口',) if warn else ())+p+over,820,h,40,40),BG(T))
def laygrid(T,keys,bad=''):
    def c(k):
        n,_,key=ACT[k]
        key=('⌃⌘←' if k=='l' else '') if keys=='old' else key; kk='' if not keys else cap(key,T) if key else addkey(T,n)
        return f'<div style="display:flex;flex-direction:column;align-items:center;gap:6px;padding:6px 0">{scr(T,k,50,33,None,None,T["card"])}{t(n,12,T["tx"],400,"white-space:nowrap")}{kk}</div>'
    return f'<div style="padding:4px 8px 12px;display:grid;grid-template-columns:repeat(7,1fr);gap:8px 2px">{"".join(c(k) for k in GRID)}</div>'
def layoutbody(T,keys=True,gap=0,cyc=False):
    cy=row(*[scr(T,k,30,20,None,None,T['card']) for k in('l','g1','h1')],gap=5)
    return group(T,line(t('快捷键',13,'',500),SP,btn('应用预设…',T),sw(bool(keys),T,'窗口快捷键',small=True))+laygrid(T,keys))+group(T,line(t('连按切换大小'),cy,SP,sw(cyc,T,'连按切换大小',small=True)),line(t('屏幕边距'),SP,step(T,gap,'屏幕边距')),line(t('窗口间距'),SP,step(T,gap,'窗口间距')))
def setlayout(T,file): setpage(T,file,'设置：窗口布局','布局',layoutbody(T),660)
def setdefault(T,file): setpage(T,file,'设置：刚打开窗口','布局',layoutbody(T,False,0,False),580)
def setnoperm(T,file): setpage(T,file,'设置：缺辅助功能权限','布局',layoutbody(T,False,0,False),650,True)
def preset(T,file):
    def bad(k,why,res): return f'<div style="min-height:40px;display:flex;align-items:center;gap:10px;padding:0 12px">{scr(T,k,30,20,None,None,T["card"])}{t(ACT[k][0],13)}{cap(ACT[k][2],T)}{t(why,12,T["warn"],500)}{SP}{res}</div>'
    B={'l','m'}
    ok=''.join(f'<div style="height:28px;display:flex;align-items:center;gap:8px;min-width:0">{mi(T,k)}{t(ACT[k][0],12,"",400,"white-space:nowrap")}{SP}{t(ACT[k][2],12,T["t2"],400,"letter-spacing:1px")}</div>' for k in GRID if ACT[k][2] and k not in B)
    hd=lambda i,c,x:row(ic(i,16,c,2),t(x,12,T['t2'],500),gap=6,s='padding:0 2px')
    card=lambda x,s='':f'<div style="background:{T["card"]};border-radius:10px;{s}">{x}</div>'
    keep=row(t('保持',12,T['t2']),cap('⌃⌘←',T),gap=6)
    sh=col(t('应用预设快捷键',15,'',600),
        col(hd('warn',T['warn'],'2 个被占用'),card(bad('l','组合键不可用',keep)+f'<div style="height:1px;background:{T["sep"]};margin:0 12px"></div>'+bad('m','「截图识字」在用',t('留空',12,T['t2']))),gap=6),
        col(hd('check',T['ok'],'16 个可用'),card(ok,'padding:6px 12px;display:grid;grid-template-columns:repeat(3,1fr);gap:0 22px'),gap=6),
        row(SP,btn('取消',T),btn('应用 16 个',T,'p')),gap=16,s=f'width:600px;box-sizing:border-box;padding:22px;border-radius:14px;background:{T["win"]};color:{T["tx"]};box-shadow:{T["shadow"]}')
    over=f'<div style="position:absolute;inset:0;background:rgba(10,12,16,.36);display:flex;align-items:center;justify-content:center"><div role="dialog" aria-label="应用预设快捷键">{sh}</div></div>'
    setpage(T,file,'设置：应用预设快捷键','布局',layoutbody(T,'old',0,False),660,over=over)
ZN=[('lt','左上角',10,10),('t_','上边',0,10),('rt','右上角',1,10),('l','左边',10,0),('r','右边',1,0),('lb','左下角',10,1),('h1','下边左段',.3,1),('h2','下边中段',.5,1),('h3','下边右段',.7,1),('rb','右下角',1,1)]
def zonemap(T,pick='',off=()):
    W,H,bw,bh=520,262,66,46
    def z(k,n,x,y):
        lay={'t_':'m'}.get(k,k); lx={10:8,0:(W-bw)/2,1:W-bw-8}.get(x) if x in(10,0,1) else W*x-bw/2
        ty={10:8,0:(H-bh)/2,1:H-bh-8}[y]; on=k==pick; lay='none' if k in off else lay
        return f'<button aria-label="{n}：{"不吸附" if lay=="none" else ACT[lay][0]}" aria-haspopup="menu" style="position:absolute;left:{lx:.0f}px;top:{ty:.0f}px;width:{bw}px;height:{bh}px;box-sizing:border-box;padding:0;border-radius:8px;border:{"2px solid "+T["acc"] if on else "1px solid "+T["ctl2"]};background:{T["win"] if T is L else T["ctl"]};display:flex;align-items:center;justify-content:center">{scr(T,lay,42,28,None,None,T["win"] if T is L else T["ctl"])}</button>'
    m=''
    if pick:
        it=lambda k,n,c=False,hot=False:f'<div role="menuitemradio" aria-checked="{str(c).lower()}" style="height:28px;padding:0 10px 0 6px;border-radius:6px;display:flex;align-items:center;gap:8px;{"background:"+T["sel"]+";color:#fff" if hot else ""}"><span style="width:14px;flex:none">{ic("check",14,"currentColor",2.4) if c else ""}</span>{mi(T,k,hot=hot)}{t(n)}</div>'
        m=f'<div role="menu" aria-label="下边中段" style="position:absolute;left:{W*.5-33:.0f}px;bottom:58px;width:172px;box-sizing:border-box;padding:5px;border-radius:10px;background:{T["glass"]};box-shadow:{T["shadow"]};z-index:2">{it("h2","中三分之一",True)}{it("b","下半屏",hot=True)}<div style="height:28px;padding:0 10px 0 28px;display:flex;align-items:center">{t("其他布局")}{SP}{t("›",13,T["t2"])}</div><div style="height:1px;background:{T["sep"]};margin:4px 8px"></div>{it("none","不吸附")}</div>'
    return f'<div style="padding:16px 0 18px;display:flex;justify-content:center"><div role="group" aria-label="屏幕的角和边" style="position:relative;width:{W}px;height:{H}px;border-radius:12px;background:{T["ctl"] if T is L else T["win"]};box-shadow:inset 0 0 0 1px {T["ctl2"]}">{"".join(z(*x) for x in ZN)}{m}</div></div>'
def setsnap(T,file,pick='',title='设置：拖动吸附'):
    b=group(T,line(t('拖动吸附',13,'',500),SP,seg(T,['关闭','直接拖动','按住按键'],'直接拖动' if pick else '关闭','拖动吸附')),zonemap(T,pick,('rb',)) if pick else f'<div style="opacity:.45">{zonemap(T)}</div>')+group(T,line(t('两屏接缝也吸附'),SP,sw(0,T,'两屏接缝也吸附',small=True)))
    setpage(T,file,title,'拖动吸附',b)
def setapps(T,file):
    r=lambda a,n:line(appic(*a,26),t(n),SP,tool(T,'minus','移除「'+n+'」',s=15,w=30))
    setpage(T,file,'设置：排除的应用','排除的应用',group(T,r(DRAW,'画板'),r(MEET,'会议'),r(('screen','#2F6DA8'),'远程桌面'),line(f'<button style="border:0;padding:0;background:none;display:flex;align-items:center;gap:11px;color:{T["tx"]};font-family:{FONT}">{ic("plus",15)}{t("添加应用")}</button>')))
# ---- 提示
def limit(T,file):
    w,h=1200,720; W=round(1200/3)
    b=awin(T,640,110,480,400,'方案.md',False)+awin(T,0,30,560,622,'画板')+at('h1').replace('rgba(255,181,31,.18)','transparent')
    toast=f'<div style="position:absolute;left:{W/2-170}px;top:560px;width:340px;display:flex;justify-content:center">{note(T,"已达到窗口尺寸限制",btn("还原",T))}</div>'
    page(file,'达到窗口尺寸限制',w,h,desktop(T,b+toast),WALL(T))
def note(T,x,b='',i='warn',c=None): return f'<div role="status" style="align-self:flex-start;display:inline-flex;align-items:center;gap:10px;height:40px;padding:0 {6 if b else 14}px 0 12px;box-sizing:border-box;border-radius:10px;background:{T["glass"]};box-shadow:0 4px 18px rgba(0,0,0,.25);font-size:13px;color:{T["tx"]};white-space:nowrap">{ic(i,17,c or T["warn"])}{x}{b}</div>'
def windialogs(T,file):
    demo=f'<div role="img" aria-label="在系统设置里打开 {NAME} 的开关" style="border-radius:10px;background:{T["ctl"]};height:52px;padding:0 14px;display:flex;align-items:center;gap:11px">{APPICON(28,T)}{t(NAME,13,"",500)}{SP}{sw(1,T,"示意",small=True)}</div>'
    def rd(n,on=False):
        d=f'<span style="flex:none;width:16px;height:16px;border-radius:50%;box-sizing:border-box;border:{"5px solid "+T["acc"] if on else "1.5px solid "+T["t3"]};background:{"#fff" if on else "transparent"}"></span>'
        return f'<div role="radio" aria-checked="{str(on).lower()}" style="height:38px;padding:0 12px;display:flex;align-items:center;gap:10px">{d}{t(n)}</div>'
    opt=f'<div role="radiogroup" aria-label="怎样使用" style="border-radius:10px;background:{T["ctl"]}">'+rd('只用菜单',True)+rd('菜单和快捷键')+rd('菜单、快捷键和拖动吸附')+'</div>'
    a1=alert(T,APPICON(44,T),'允许辅助功能','用来移动窗口，不读取屏幕。',[btn('以后',T),btn('打开系统设置',T,'p')],extra=demo)
    a2=alert(T,ic('screen',40,T['t2'],1.5),'原来的屏幕已断开','',[btn('取消',T),btn('还原到这块屏幕',T,'p')]).replace('align-items:flex-start','align-items:center')
    a3=alert(T,ic('warn',40,T['warn'],1.5),f'「{OTHER}」也在管理窗口','同时使用会重复响应。',[btn('取消',T),btn('打开',T,'p')],extra=opt)
    a4=alert(T,ic('key',40,T['t2'],1.5),'⌘⏎ 常用来发送','设成「最大化」后，其他应用收不到它。',[btn('仍然使用',T),btn('换一个',T,'p')])
    page(file,'窗口：提示',876,510,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(2,380px);gap:36px;align-items:start">{col(a1,a2,gap=36)}{col(a3,a4,gap=36)}</div>',BG(T))
def winstates(T,file):
    r=lambda *a:f'<div style="background:{T["win"]};border-radius:10px;height:48px;padding:0 14px;display:flex;align-items:center;gap:10px;color:{T["tx"]};white-space:nowrap">{"".join(a)}</div>'
    S=lambda k:scr(T,k,30,20)
    rec=f'<span style="flex:none;height:26px;padding:0 10px;border-radius:7px;border:2px solid {T["acc"]};display:inline-flex;align-items:center;gap:10px;font-size:12px;box-sizing:border-box">按下组合键 <span style="color:{T["t2"]}">Esc 取消</span></span>'
    c=[cell('达到窗口尺寸限制',note(T,'已达到窗口尺寸限制',btn('还原',T))),
       cell('应用不支持',note(T,'「画板」的窗口不能移动',btn('排除',T))),
       cell('没有可用窗口',note(T,'没有可移动的窗口','','win',T['t2'])),
       cell('没有完全还原',note(T,'只还原了位置',btn('重试',T))),
       cell('快捷键被占用',r(S('m'),t('最大化'),SP,ic('warn',16,T['warn']),t('已被占用',12,T['warn'],500),cap('⌃⌥⏎',T))),
       cell('录入快捷键',r(S('big'),t('放大'),SP,rec)),
       cell('边距超过这块屏幕能容纳的最大值',r(t('屏幕边距'),SP,t('最多 120 点',12,T['bad'],500),step(T,160,'屏幕边距',True))),
       cell('吸附：关闭（默认）',r(t('拖动吸附'),SP,seg(T,['关闭','直接拖动','按住按键'],'关闭','拖动吸附'))),
       cell('吸附：按住按键才触发',r(t('按住'),SP,pop(T,'⌥ Option','吸附时按住的键'))),
       cell('其他工具也在响应拖动',f'<div style="background:{T["warnbg"]};border-radius:10px;height:48px;box-sizing:border-box;padding:0 8px 0 14px;display:flex;align-items:center;gap:10px;color:{T["warn"]};white-space:nowrap">{ic("warn",18)}{t("「"+OTHER+"」也在吸附",13,T["tx"],500)}{SP}{btn("关闭吸附",T)}</div>'),
       cell('截图、录制时',f'<div style="background:{T["glass"]};border-radius:10px;height:40px;padding:0 14px;display:flex;align-items:center;gap:10px;color:{T["t3"]};box-shadow:0 8px 28px rgba(0,0,0,.3)">{ic("check",15,"currentColor",2.2)}{t("拖动吸附")}{SP}{t("录制时暂停",12)}</div>'),
       cell('没有排除的应用',r(t('排除的应用'),SP,btn('添加应用',T,'','plus')))]
    page(file,'窗口：状态',1200,460,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:30px 32px;align-items:start">{"".join(c)}</div>','#D3D6DA' if T is L else '#B9BDC4')
ACT.update({'v1':('上三分之一',(0,0,1,a13),''),'v2':('中三分之一',(0,a13,1,a13),''),'v3':('下三分之一',(0,a23,1,a13),'')})
ACT.update({'v4':('上三分之二',(0,0,1,a23),''),'v5':('下三分之二',(0,a13,1,a23),'')})
ROWS=[
 [lambda:panelscene(L,'WinPanel'),lambda:snap(L,'WinSnap'),lambda:screens(L,'WinScreens')],
 [lambda:setlayout(L,'WinSetLayout'),lambda:setsnap(L,'WinSetSnap'),lambda:setapps(L,'WinSetApps'),lambda:submenu(L,'WinMenu'),lambda:search(L,'WinSearch')],
 [lambda:setdefault(L,'WinSetDefault'),lambda:preset(L,'WinSetPreset'),lambda:setsnap(L,'WinSetSnapPick','h2','设置：改一条边的布局'),lambda:setnoperm(L,'WinSetNoPerm')],
 [lambda:panelstates(L,'WinPanelStates'),lambda:zones(L,'WinZones'),lambda:seam(L,'WinSeam')],
 [lambda:limit(L,'WinLimit'),lambda:windialogs(L,'WinDialogs'),lambda:winstates(L,'WinStates')],
 [lambda:panelscene(D,'WinPanelDark'),lambda:snap(D,'WinSnapDark'),lambda:screens(D,'WinScreensDark'),lambda:setlayout(D,'WinSetLayoutDark'),lambda:setsnap(D,'WinSetSnapDark'),lambda:submenu(D,'WinMenuDark')],
 [lambda:preset(D,'WinSetPresetDark'),lambda:windialogs(D,'WinDialogsDark'),lambda:winstates(D,'WinStatesDark')],
]
