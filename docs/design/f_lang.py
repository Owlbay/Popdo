from ui2 import *
import f_base
def side(T,cur,badge=()): return f_base.side2(T,cur,badge=badge) # 与其余设置页共用左侧栏
I.update({
'langswap':'<path d="M4 8.500h15M15.500 5l3.500 3.500-3.500 3.500M20 15.500H5M8.500 12L5 15.500 8.500 19"/>',
'langud':'<path d="M8 9.500l4-4 4 4M8 14.500l4 4 4-4"/>',
'langsrv':'<rect x="4" y="4.500" width="16" height="6.500" rx="1.800"/><rect x="4" y="13" width="16" height="6.500" rx="1.800"/><path d="M7.500 7.750h.01M7.500 16.250h.01"/>',
'langcube':'<path d="M12 3.500l7.500 4.200v8.600L12 20.500l-7.500-4.200V7.700zM4.500 7.700L12 12l7.500-4.300M12 12v8.500"/>',
'langopen':'<path d="M13.500 4.500h6v6M19.500 4.500L12.500 11.500M10 5.500H6.500a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V14"/>',
})
BGL,BGD='#C9CDD3','#0E0F12'
bgw=lambda T:BGL if T is L else BGD
MONO='ui-monospace,Menlo,monospace'
SRC=['Login failed: incorrect password','Permission denied (publickey)']
DST=['登录失败：密码不正确','权限不足（公钥）']
# ---- 小组件
def pop(x,T,aria,w=0,icon='',off=False):
    return f'<button aria-label="{aria}" aria-haspopup="menu" style="flex:none;height:28px;padding:0 6px 0 {8 if icon else 11}px;border:0;border-radius:7px;display:inline-flex;align-items:center;gap:6px;font:400 13px {FONT};white-space:nowrap;background:{T["ctl"]};color:{T["t2"] if off else T["tx"]};{f"width:{w}px;" if w else ""}box-sizing:border-box">{ic(icon,15) if icon else ""}<span>{x}</span>{SP if w else ""}{ic("langud",15,T["t2"])}</button>'
def spin(T,s=16): return f'<svg role="img" aria-label="进行中" width="{s}" height="{s}" viewBox="0 0 16 16" style="flex:none"><circle cx="8" cy="8" r="6" fill="none" stroke="{T["ctl2"]}" stroke-width="2"/><path d="M8 2a6 6 0 0 1 6 6" fill="none" stroke="{T["t2"]}" stroke-width="2" stroke-linecap="round"/></svg>'
def chk(T,on,label=''):
    c=f'background:{T["acc"]};color:{T["onacc"]}' if on else f'border:1.5px solid {T["t3"]};background:{T["win"]}'
    m=ic('minus',12,w=3) if on=='mix' else ic('check',12,w=3) if on else ''
    return f'<span role="checkbox" aria-label="{label}" aria-checked="{"mixed" if on=="mix" else "true" if on else "false"}" style="flex:none;width:16px;height:16px;border-radius:4px;box-sizing:border-box;display:flex;align-items:center;justify-content:center;{c}">{m}</span>'
def seg(T,xs,i,label):
    b=''.join(f'<button aria-pressed="{str(k==i).lower()}" style="flex:1 0 auto;height:24px;padding:0 10px;border:0;border-radius:5px;white-space:nowrap;font:{500 if k==i else 400} 12px {FONT};color:{T["tx"]};background:{(T["win"] if T is L else T["off"]) if k==i else "transparent"};{"box-shadow:0 1px 2px rgba(0,0,0,.18)" if k==i else ""}">{x}</button>' for k,x in enumerate(xs))
    return f'<div role="group" aria-label="{label}" style="flex:none;display:flex;gap:2px;padding:2px;border-radius:7px;background:{T["ctl"]}">{b}</div>'
def add(T,n): return f'<button aria-label="为「{n}」设置快捷键" style="flex:none;height:22px;width:34px;border-radius:6px;border:1px dashed {T["t3"]};background:transparent;color:{T["t2"]};display:inline-flex;align-items:center;justify-content:center;padding:0">{ic("plus",13)}</button>'
def vline(T): return f'<div style="flex:none;width:1px;background:{T["sep"]}"></div>'
def status(T,k):
    i,c,x={'ok':('check',T['ok'],'已验证'),'old':('',T['t2'],'要重新测试'),'un':('',T['t2'],'未测试'),'no':('x',T['bad'],'不兼容'),'bad':('warn',T['bad'],'密钥无效')}[k]
    return row(ic(i,14,c,2.2) if i else '',t(x,12,c,500),gap=4,s='flex:none')
def top(T,*a): return f'<div role="toolbar" aria-label="工具" style="height:52px;flex:none;background:{T["bar"]};border-bottom:1px solid {T["sep"]};display:flex;align-items:center;gap:8px;padding:0 12px 0 16px;box-sizing:border-box">{lights(T)}<span style="width:4px"></span>{"".join(a)}</div>'
# ---- 识字
OL=['$ deploy --env staging','Connecting to 10.0.0.12 …','Login failed: incorrect password','','Permission denied (publickey)','request 8f2c-1l','Retry 1/3 …']
def img(T,sel=(),low=(),w=400,fs=13,lh=28):
    out=''
    for i,x in enumerate(OL):
        y=22+i*lh; c='#B3261E' if i in(2,4) else '#6A6E75' if i in(1,6) else '#33363B'
        if i==3: body=f'Account <span role="img" aria-label="已遮挡" style="display:inline-block;width:190px;height:18px;background:#111;vertical-align:middle"></span>'
        else: body=x
        b=f'box-shadow:0 0 0 1.5px #0A66E0;background:rgba(10,102,224,.1);' if i in sel else ''
        b+=f'outline:1.5px dashed #9A5B00;outline-offset:1px;background:#FFF3DC;' if i in low else ''
        out+=f'<span style="position:absolute;left:22px;top:{y}px;height:22px;line-height:22px;padding:0 4px;border-radius:3px;font-family:{MONO};font-size:{fs}px;color:{c};white-space:nowrap;{b}">{body}</span>'
    return f'<div style="position:relative;flex:none;width:{w}px;height:{44+len(OL)*lh-6}px;background:#fff;box-shadow:0 2px 14px rgba(0,0,0,.2)">{out}</div>'
def ocr(T,file,title,plain=False):
    rows=[(0,0,0),(1,0,0),(2,1,0),(4,1,0),(5,0,1),(6,0,0)]
    def r(i,on,low):
        x=OL[i]
        if low: x=x[:-2]+f'<span style="border-bottom:2px dashed {T["warn"]}">{x[-2:]}</span><span style="display:inline-block;width:2px;height:17px;background:{T["acc"]};vertical-align:-3px;margin-left:1px"></span>'
        box=f'box-shadow:0 0 0 2px {T["acc"]};background:{T["win"]}' if low else f'background:{T["card"]}' if on else ''
        return f'<div style="height:38px;padding:0 10px;border-radius:8px;display:flex;align-items:center;gap:11px;{box}">{chk(T,on,"选这一行")}<span contenteditable="true" style="flex:1 1 0;min-width:0;font:400 13px/1.4 {MONO};white-space:nowrap">{x}</span>{f"<span role=img aria-label=可能认错 title=可能认错 style=display:flex;color:"+T["warn"]+">"+ic("warn",16)+"</span>" if low else ""}</div>'
    if plain:
        rt=f'<div contenteditable="true" style="padding:10px;font:400 13px/2 {MONO};white-space:nowrap">{"<br>".join(OL[i] for i,_,_ in rows)}</div>'
        hd=SP
    else:
        rt=col(*[r(*a) for a in rows],gap=4)
        hd=chk(T,'mix','全选')+t('2 / 6 行',12,T['t2'],400,'font-variant-numeric:tabular-nums')+SP
    head=f'<div style="height:44px;flex:none;padding:0 10px;display:flex;align-items:center;gap:11px">{hd}{seg(T,["保留换行","合并段落"],0,"复制时")}</div>'
    bar_=top(T,t('识字',14,'',600),t('截图',12,T['t2']),SP,pop('视觉模型' if plain else '系统',T,'识别服务',icon='langcube' if plain else 'screen'),tool(T,'crop','缩小范围重新识别'),vr(T),btn('翻译' if plain else '翻译 2 行',T,'','trans',s='height:32px'),btn('复制' if plain else '复制 2 行',T,'p',s='height:32px'))
    body=f'<div style="flex:1 1 0;min-height:0;display:flex"><div style="flex:1 1 0;display:flex;align-items:center;justify-content:center;background:{T["canvas"]}">{img(T,() if plain else (2,4),() if plain else (5,))}</div>{vline(T)}<div style="width:432px;box-sizing:border-box;padding:4px 14px 14px;display:flex;flex-direction:column;gap:4px">{head}{rt}</div></div>'
    page(file,title,980,540,window(T,f'<div style="display:flex;flex-direction:column;width:100%">{bar_}{body}</div>',900,440,40,44),bgw(T))
# ---- 翻译
def errbox(T,msg,*b,icon='warn',c=None): return f'<div role="alert" style="display:flex;flex-direction:column;align-items:flex-start;gap:12px"><div style="display:flex;align-items:center;gap:8px;font-size:14px">{ic(icon,18,c or T["bad"])}{msg}</div>{row(*b)}</div>'
def langs(T,a='英语（自动）',b='简体中文'): return row(pop(a,T,'源语言'),tool(T,'langswap','对调',s=17,w=30),pop(b,T,'目标语言'),gap=4)
def trans(T,file,title,mode='ok'):
    ty='font-size:17px;line-height:1.75'
    src=''.join(f'<div>{x}</div>' for x in SRC)
    eng={'ok':('系统翻译','screen'),'busy':('本机模型','langcube'),'bad':('DeepL','langsrv'),'menu':('系统翻译','screen'),'google':('谷歌翻译','langsrv')}[mode]
    dst={'ok':f'<div style="{ty}">{"".join(f"<div>{x}</div>" for x in DST)}</div>',
         'busy':f'<div aria-busy="true" style="{ty}"><div>{DST[0]}</div><div>权限不<span style="display:inline-block;width:8px;height:18px;background:{T["t3"]};vertical-align:-3px;margin-left:3px"></span></div></div>',
         'bad':errbox(T,'DeepL 不接受这个密钥',btn('改密钥…',T,'p'))}[mode if mode not in('menu','google') else 'ok']+(credit(T,'google','margin-top:10px') if mode=='google' else '')
    act=btn('停止',T,'','stop',s='height:32px') if mode=='busy' else btn('复制',T,'' if mode=='bad' else 'p',s='height:32px;'+('opacity:.45' if mode=='bad' else ''))
    bar_=top(T,row(ic('ocr',15,T['t2']),t('2 行',12,T['t2']),gap=5,s='flex:none'),SP,langs(T),SP,pop(eng[0],T,'这次用的翻译服务',icon=eng[1]),(tool(T,'pin','钉住译文') if mode=='ok' else ''),act)
    p=lambda x,l,bg:f'<section aria-label="{l}" style="flex:1 1 0;min-width:0;padding:20px 24px;box-sizing:border-box;display:flex;flex-direction:column;background:{bg}">{x}</section>'
    body=f'<div style="flex:1 1 0;display:flex">{p(f"<div contenteditable=true style={chr(34)}{ty}{chr(34)}>{src}</div>","原文",T["win"])}{vline(T)}{p(dst,"译文",T["card"])}</div>'
    page(file,title,900,400,window(T,f'<div style="display:flex;flex-direction:column;width:100%">{bar_}{body}</div>',820,300,40,44),bgw(T))
def narrow(T,file,title):
    ty='font-size:16px;line-height:1.7'
    def w(x,src,dst,a,act,pin,chip=''):
        tb=top(T,chip,SP,pop('系统翻译',T,'这次用的翻译服务',icon='screen'),pin,act)
        lg=f'<div style="flex:none;height:48px;padding:0 16px;display:flex;align-items:center;justify-content:center;gap:6px;border-bottom:1px solid {T["sep"]}">{langs(T,a)}</div>'
        b=f'<div style="flex:1 1 0;padding:18px 20px;{ty}">{src}</div><div style="flex:none;height:1px;background:{T["sep"]}"></div><div style="flex:1 1 0;padding:18px 20px;background:{T["card"]};{ty}">{dst}</div>'
        return window(T,f'<div style="display:flex;flex-direction:column;width:100%">{tb}{lg}{b}</div>',400,420,x,44)
    caret=f'<span style="display:inline-block;width:2px;height:20px;background:{T["acc"]};vertical-align:-4px;margin-right:2px"></span>'
    d='height:32px;opacity:.45'
    a=w(40,f'{caret}<span style="color:{T["t3"]}">输入文字</span>','','自动检测',btn('翻译',T,'',s=d),'')
    b=w(500,'The build is still running. Do not close this window.','构建仍在进行，请不要关闭此窗口。','英语（自动）',btn('复制',T,'p',s='height:32px'),tool(T,'pin','钉住译文'))
    page(file,title,940,520,a+b,bgw(T))
# ---- 菜单
def mcard(T,w,inner,label): return f'<div role="menu" aria-label="{label}" style="width:{w}px;box-sizing:border-box;padding:6px;border-radius:11px;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{inner}</div>'
def mi(T,n,on=False,hot=False,off=False,right='',icon='',sub=''):
    c='#fff' if hot else T['t2'] if off else T['tx']; c2='#fff' if hot else T['t2']
    ck=f'<span style="flex:none;width:14px;display:flex">{ic("check",14,w=2.4) if on else ""}</span>'
    return f'<div role="menuitemradio" aria-checked="{str(bool(on)).lower()}" {"aria-disabled=true" if off else ""} style="min-height:28px;padding:0 9px 0 7px;border-radius:6px;display:flex;align-items:center;gap:7px;white-space:nowrap;color:{c};{"background:"+T["sel"] if hot else ""}">{ck}{ic(icon,15) if icon else ""}{t(n)}{t(sub,12,c2) if sub else ""}{SP}{right}</div>'
def mhr(T): return f'<div style="height:1px;background:{T["sep"]};margin:5px 9px"></div>'
def mh(T,x): return f'<div style="padding:4px 9px 3px 28px;font-size:12px;color:{T["t2"]}">{x}</div>'
def langmenu(T):
    dl=f'<span role="img" aria-label="需要下载语言包" style="display:flex">{ic("save",14)}</span>'
    return mcard(T,196,mi(T,'自动检测',on=True)+mhr(T)+mi(T,'简体中文')+mi(T,'英语',hot=True)+mi(T,'日语',right=f'<span style="color:{T["t2"]}">{dl}</span>')+mi(T,'法语',right=f'<span style="color:{T["t2"]}">{dl}</span>')+mi(T,'德语',right=f'<span style="color:{T["t2"]}">{dl}</span>'),'源语言')
def engmenu(T):
    return mcard(T,236,mh(T,'仅这次')+mi(T,'系统翻译',on=True,icon='screen')+mi(T,'DeepL',icon='langsrv',hot=True)+mi(T,'有道',off=True,icon='langsrv',right=t('密钥无效',12,T['bad']))+mi(T,'本机模型',icon='langcube')+mhr(T)+mi(T,'服务设置…'),'这次用的翻译服务')
def modmenu(T):
    s=lambda x:t(x,12,T['t2'])
    return mcard(T,276,mi(T,'demo-vision-7b',on=True,right=row(ic('check',13,T['ok'],2.4),t('已验证',12,T['ok'],500),gap=3))+mi(T,'demo-vision-mini',right=s('厂商称支持'))+mi(T,'demo-chat-13b',right=s('未测试'))+mi(T,'demo-text-3b',off=True,right=s('不收图片'))+mhr(T)+mi(T,'手动填写…'),'模型')
def menus(T,file,title):
    c=lambda n,x:col(t(n,12,'#44474C'),x,gap=10,s='align-items:flex-start')
    page(file,title,900,300,f'<div style="padding:36px 40px;display:flex;gap:48px;align-items:flex-start">{c("语言",langmenu(T))}{c("翻译服务",engmenu(T))}{c("模型",modmenu(T))}</div>','#D3D6DA')
# ---- 桌面与选区
def edesk(w,h):
    ln=lambda x,c:f'<div style="font:400 13px/22px {MONO};color:{c};white-space:nowrap">{x}</div>'
    a=''.join(ln(x,c) for x,c in [(OL[0],'#33363B'),(OL[1],'#6A6E75'),(SRC[0],'#B3261E'),(SRC[1],'#B3261E'),('Retry 1/3 …','#6A6E75'),('Retry 2/3 …','#6A6E75'),('Aborted','#33363B')])
    b='<div style="display:flex;flex-direction:column;gap:16px">'+''.join(f'<div style="height:10px;border-radius:3px;background:#DDE1E6;width:{x}%"></div>' for x in (72,90,84,60,88,40,76,92,55))+'</div>'
    win=lambda x,y,ww,hh,ti,c:f'<div style="position:absolute;left:{x}px;top:{y}px;width:{ww}px;height:{hh}px;background:#fff;border-radius:11px;box-shadow:0 14px 40px rgba(10,20,40,.25);overflow:hidden"><div style="height:34px;background:#F0F1F3;display:flex;align-items:center;padding:0 12px;gap:12px">{lights(L)}<span style="font-size:12px;color:#55595F">{ti}</span></div><div style="padding:16px 20px">{c}</div></div>'
    return f'<div data-clip="1" style="position:absolute;inset:0;background:#7F95A8">{win(int(w*.05),int(h*.1),400,360,"方案.md",b)}{win(400,130,600,390,"终端",a)}</div>'
SX,SY,SW,SH=408,222,470,50
def rtools(T,on,pr=False):
    return tool(T,'pen','画笔')+tool(T,'hl','荧光笔')+tool(T,'mosaic','马赛克')+tool(T,'redact','遮挡')+vr(T)+tool(T,'ocr','识字',on=='ocr')+tool(T,'trans','翻译',on=='trans')+tool(T,'pin','钉住')+tool(T,'more','更多')+SP+vr(T)+tool(T,'x','取消')+btn('复制图片',T,'',s='height:32px;margin-left:4px')
def region(T,file,title,kind,eng='系统翻译',by=''):
    w,h=1100,600
    if kind=='trans':
        rows=''.join(f'<div style="display:flex;flex-direction:column;gap:1px"><span style="font-size:15px;line-height:1.5">{b}</span><span style="font-size:12px;line-height:1.5;color:{T["t2"]}">{a}</span></div>' for a,b in zip(SRC,DST))
        ft=pop('英语 → 简体中文',T,'翻译方向')+pop(eng,T,'这次用的翻译服务',icon='langsrv' if by else 'screen')+SP+tool(T,'pin','钉住译文',w=32)+tool(T,'langopen','在窗口中打开',w=32)+btn('复制译文',T,'p',s='height:32px')
    else:
        rows=''.join(f'<div style="font:400 13px/1.6 {MONO}">{a}</div>' for a in SRC)
        ft=pop('系统',T,'识别服务',icon='screen')+SP+tool(T,'langopen','在窗口中校对',w=32)+btn('复制文字',T,'p',s='height:32px')
    card=f'<div role="status" style="width:470px;box-sizing:border-box;padding:16px 10px 10px 18px;border-radius:12px;background:{T["glass"]};color:{T["tx"]};box-shadow:0 8px 28px rgba(0,0,0,.35);display:flex;flex-direction:column;gap:14px"><div style="display:flex;flex-direction:column;gap:9px">{rows}</div>{credit(T,by) if by else ""}<div style="display:flex;align-items:center;gap:6px;margin-left:-8px">{ft}</div></div>'
    page(file,title,w,h,edesk(w,h)+f'<div data-clip="1" style="position:absolute;inset:0;overflow:hidden">{sel_box(SX,SY,SW,SH).replace('width:22px;height:22px','width:15px;height:15px')}</div><div style="position:absolute;left:{SX}px;top:{SY+SH+14}px">{bar(T,rtools(T,kind),'width:470px')}</div><div style="position:absolute;left:{SX}px;top:{SY+SH+68}px">{card}</div>','#7F95A8')
def quick(T,file,title):
    w,h=1100,600; y=SY+22
    toast=f'<div role="status" style="display:inline-flex;align-items:center;gap:10px;height:40px;padding:0 14px 0 12px;border-radius:11px;background:{T["win"]};color:{T["tx"]};box-shadow:0 8px 28px rgba(0,0,0,.35);white-space:nowrap">{ic("check",17,T["ok"],2.4)}{t("已复制",13,"",500)}<span style="font:400 13px {MONO};color:{T["t2"]}">{SRC[1]}</span></div>'
    fr=f'<div style="position:absolute;left:{SX}px;top:{y}px;width:260px;height:28px">{CORN(BR,3,10)}</div>'
    page(file,title,w,h,edesk(w,h)+fr+f'<div style="position:absolute;left:{SX}px;top:{y+42}px">{toast}</div>','#7F95A8')
# ---- 发送前确认
def kv(T,xs): return f'<dl style="margin:0;display:grid;grid-template-columns:auto 1fr;gap:7px 14px;font-size:13px;line-height:1.45">{"".join(f"<dt style=color:{T[chr(116)+chr(50)]}>{a}</dt><dd style=margin:0>{b}</dd>" for a,b in xs)}</dl>'
def pay(T,x,mono=False): return f'<div style="border-radius:9px;background:{T["ctl"]};padding:11px 14px;font-size:14px;line-height:1.6;{"font-family:"+MONO if mono else ""}">{x}</div>'
def confirm(T,file,title):
    n=len('\n'.join(SRC)); two='<br>'.join(SRC); I44=lambda i:f'<span style="flex:none;width:44px;height:44px;border-radius:10px;background:{T["ctl"]};display:flex;align-items:center;justify-content:center">{ic(i,24)}</span>'
    hd=lambda i,h,p,rows,ok:alert(T,I44(i),h,'',[btn('取消',T),btn(ok,T,'p')],w=400,extra=col(p,kv(T,rows),gap=14)).replace('align-items:flex-start','align-items:center',1)
    pic=f'<div style="border-radius:9px;background:{T["ctl"]};padding:14px;display:flex;justify-content:center"><div role="img" aria-label="将发送的图片，账号已遮挡" style="width:290px;box-sizing:border-box;background:#fff;padding:10px 14px;font:400 12px/20px {MONO};color:#33363B;white-space:nowrap"><div style="color:#B3261E">{SRC[0]}</div><div>Account <span style="display:inline-block;width:150px;height:14px;background:#111;vertical-align:middle"></span></div><div style="color:#B3261E">{SRC[1]}</div></div></div>'
    a=hd('langsrv','发送给 DeepL？',pay(T,two),[('地址','api-free.deepl.com'),('语言','英语 → 简体中文'),('费用',f'{n} 字符，计入免费额度')],'发送')
    b=hd('langcube','发送给本机模型？',pay(T,two),[('地址','127.0.0.1:11434，可能再转发到别处'),('模型','demo-text-3b'),('指令','译成简体中文，保留代码和数字'),('费用','由服务决定')],'发送')
    c=hd('langcube','发送图片给视觉模型？',pic,[('地址','vision.example.invalid'),('模型','demo-vision-7b'),('图片','940 × 240，86 KB'),('指令','识别全部文字'),('费用','按用量计费')],'发送')
    d=hd('langsrv','测试 DeepL？',pay(T,'Hello, world.'),[('地址','api-free.deepl.com'),('费用','13 字符，计入免费额度')],'测试')
    e=hd('langsrv','发送给谷歌翻译？',pay(T,two),[('地址','translation.googleapis.com'),('语言','英语 → 简体中文'),('费用',f'{n} 字符，每月超出 50 万会扣费')],'发送')
    page(file,title,1352,752,f'<div style="padding:40px;display:flex;gap:36px;align-items:flex-start">{col(a,b,gap=36)}{col(c,d,gap=36)}{e}</div>',bgw(T))
# ---- 设置
def setwin(T,cur,head,body,over='',h=560): return window(T,side(T,cur)+pane(T,head,body)+over,820,h,40,40)
def nav(T,n,v): return f'<button style="width:100%;border:0;background:transparent;color:{T["tx"]};min-height:44px;padding:6px 10px 6px 14px;display:flex;align-items:center;gap:8px;font:400 13px {FONT};text-align:left;box-sizing:border-box">{t(n)}{SP}{t(v,13,T["t2"])}{ic("right",14,T["t2"])}</button>'
def ocrset(T,file,title):
    body=group(T,line(t('截图识字'),SP,add(T,'截图识字')),line(t('框选取字并复制'),SP,add(T,'框选取字并复制')),line(t('识别剪贴板图片'),SP,add(T,'识别剪贴板图片')))+group(T,line(t('复制时'),SP,pop('保留换行',T,'复制时')),nav(T,'服务','系统'))
    page(file,title,900,640,setwin(T,'识字',h1('识字')+SP+sw(1,T,'开启识字'),body),bgw(T))
def transset(T,file,title):
    e=lambda i,n,on:line(ic(i,17,T['tx'] if on else T['t3']),t(n,13,T['tx'] if on else T['t2'],500),SP,sw(on,T,n,small=True))
    lp=f'<div style="height:34px;margin-top:-4px;padding:0 14px 6px 41px;display:flex;align-items:center;gap:10px">{t("语言包",13,T["t2"])}{SP}{btn("管理…",T,s="height:26px")}</div>'
    body=group(T,line(t('文字翻译'),SP,add(T,'文字翻译')),line(t('截图翻译'),SP,add(T,'截图翻译')))+group(T,e('screen','系统翻译',1)+lp,e('langcube','模型翻译',0),e('langsrv','翻译接口',0))+group(T,line(t('译成'),SP,pop('简体中文',T,'译成')),nav(T,'服务','系统翻译'))
    page(file,title,900,640,setwin(T,'翻译',h1('翻译')+SP+sw(1,T,'开启翻译'),body),bgw(T))
def svcbody(T,local=False,adding=False):
    u=lambda *x:row(*[f'<span role="img" aria-label="用于{ {"ocr":"识字","trans":"翻译","mic":"语音输入"}[k]}" style="display:flex">{ic(k,15,T["t2"])}</span>' for k in x],gap=6,s='flex:none;width:58px')
    def s(i,n,h,uses,st): return f'<button style="width:100%;border:0;background:transparent;color:{T["tx"]};height:44px;padding:0 10px 0 14px;display:flex;align-items:center;gap:10px;font:400 13px {FONT};text-align:left;box-sizing:border-box">{ic(i,17)}{t(n,13,"",500)}{t(h,12,T["t2"])}{SP}{u(*uses)}<span style="flex:none;width:76px;display:flex">{status(T,st)}</span>{ic("right",14,T["t2"])}</button>'
    p=lambda i,n,v,ic_:line(ic(i,17),t(n),SP,pop('系统翻译' if local and i=='trans' else v,T,n+'首选服务',icon='screen' if local else ic_),h=42)
    return group(T,line(t('只用系统自带'),t('识字、翻译、语音输入',12,T['t2']),SP,sw(local,T,'只用系统自带')))+group(T,p('ocr','识字','系统','screen'),p('trans','翻译','DeepL','langsrv'),p('mic','语音输入','系统','screen'),label='首选')+group(T,s('langsrv','DeepL','api-free.deepl.com',['trans'],'ok'),s('langsrv','有道','openapi.youdao.com',['trans'],'bad'),s('langcube','本机模型','127.0.0.1:11434',['trans'],'old'),*([] if adding else [s('langcube','视觉模型','vision.example.invalid',['ocr'],'ok')]),s('langcube','whisper.cpp','127.0.0.1:8080',['mic'],'ok'),s('langcube','云端转写','asr.example.invalid',['mic'],'un'),label='已添加')
def svchead(T): return h1('服务')+SP+btn('添加…',T,'','plus')
def services(T,file,title,local=False): page(file,title,900,720,setwin(T,'服务',svchead(T),svcbody(T,local),h=640),bgw(T))
# ---- 添加服务
def fld(T,l,x,foc=False,err='',ph=False,extra='',mono=False):
    b=f'box-shadow:0 0 0 2px {T["bad"]}' if err else f'box-shadow:0 0 0 2px {T["acc"]}' if foc else f'box-shadow:0 0 0 1px {T["ctl2"]}'
    car=f'<span style="width:2px;height:16px;background:{T["acc"]};margin-left:1px"></span>' if foc else ''
    e=f'<span role="alert" style="display:flex;align-items:center;gap:5px;font-size:12px;color:{T["bad"]};padding-top:6px">{ic("warn",13)}{err}</span>' if err else ''
    return lab(T,l,f'<div style="display:flex;align-items:center;gap:6px"><div role="textbox" aria-label="{l}" style="flex:1 1 0;min-width:0;height:28px;box-sizing:border-box;padding:0 9px;border-radius:6px;background:{T["win"]};{b};display:flex;align-items:center;font-size:13px;white-space:nowrap;color:{T["t3"] if ph else T["tx"]}">{x}{car}</div>{extra}</div>{e}')
def lab(T,l,x): return f'<div style="display:grid;grid-template-columns:60px 1fr;gap:12px;align-items:start"><span style="font-size:13px;line-height:28px;text-align:right;color:{T["t2"]}">{l}</span><div style="min-width:0">{x}</div></div>'
def rd(T,on,n): return row(f_base.radio(T,on,n),t(n),gap=6,s='flex:none') # 一份配置只管一种用途
def sheet(T,title,body,foot,w=350,x=''): return f'<div role="dialog" aria-label="{title}" style="width:{w}px;box-sizing:border-box;padding:20px;border-radius:14px;background:{T["side"]};color:{T["tx"]};box-shadow:{T["shadow"]};display:flex;flex-direction:column;gap:16px;{x}">{t(title,15,"",600)}{col(*body,gap=12)}<div style="display:flex;align-items:center;gap:8px;padding-top:2px">{foot}</div></div>'
DOT='••••••••••••'
def modelsheet(T,w=440):
    return sheet(T,'模型接口',[fld(T,'名称','视觉模型'),fld(T,'地址','https://vision.example.invalid/v1',foc=True),fld(T,'密钥',DOT),
        lab(T,'模型',col(row(pop('demo-vision-7b',T,'模型',w=250),btn('',T,'','retry','获取模型列表'),gap=8),t('列表更新于 14:20',12,T['t2']),gap=5)),
        lab(T,'用于',row(rd(T,1,'识字'),rd(T,0,'翻译'),rd(T,0,'语音输入'),gap=18,s='height:28px'))],
        btn('测试连接…',T)+SP+btn('取消',T)+btn('添加',T,'p'),w)
def addmodel(T,file,title):
    over=f'<div style="position:absolute;inset:0;background:rgba(0,0,0,{.18 if T is L else .45})"></div><div style="position:absolute;left:190px;top:136px">{modelsheet(T)}</div>'
    page(file,title,900,720,setwin(T,'服务',svchead(T),svcbody(T,adding=True),over,640),bgw(T))
def forms(T,file,title):
    c=lambda n,x:col(t(n,12,'#44474C' if T is L else '#A9A9AF'),x,gap=10)
    def r(i,n,uses,hot=False):
        us=''.join(ic(k,15,'#fff' if hot else T['t2']) for k in uses); lb='、'.join({'ocr':'识字','trans':'翻译','mic':'语音输入'}[k] for k in uses)
        return f'<div role="option" aria-selected="{str(hot).lower()}" style="height:40px;padding:0 12px;border-radius:8px;display:flex;align-items:center;gap:10px;{"background:"+T["sel"]+";color:#fff" if hot else ""}">{ic(i,18)}{t(n,13,"",500)}{SP}<span role="img" aria-label="用于{lb}" style="display:flex;gap:7px">{us}</span></div>'
    pick=sheet(T,'添加服务',[f'<div role="listbox" style="margin:0 -8px;display:flex;flex-direction:column;gap:2px">{r("langsrv","DeepL",["trans"],True)}{r("langsrv","有道",["trans"])}{"".join(r("langsrv",x,["trans"]) for x in("谷歌翻译","微软翻译","小牛翻译","LibreTranslate"))}{r("langcube","模型接口",["ocr","trans","mic"])}{r("ocr","PaddleOCR",["ocr"])}{r("mic","whisper.cpp",["mic"])}</div>'],SP+btn('取消',T)+btn('继续',T,'p'))
    deepl=sheet(T,'DeepL',[lab(T,'套餐',row(seg(T,['Free','Pro'],0,'套餐'),t('api-free.deepl.com',12,T['t2']),gap=10,s='height:28px')),fld(T,'密钥',DOT),note(T,NOTE['deepl'])],row(ic('check',15,T['ok'],2.4),t('已验证',12,T['ok'],500),gap=4)+SP+btn('取消',T)+btn('添加',T,'p'),440)
    yd=sheet(T,'有道',[fld(T,'应用 ID','demo-app'),fld(T,'应用密钥',DOT,err='有道不接受这个密钥'),note(T,'')],btn('重新测试…',T)+SP+btn('取消',T)+btn('添加',T,'p'))
    pd=sheet(T,'PaddleOCR',[fld(T,'地址','http://ocr.example.invalid/ocr',err='不是本机地址，要用 https'),fld(T,'密钥','可不填',ph=True)],btn('测试连接…',T,s='opacity:.45')+SP+btn('取消',T)+btn('添加',T,'p',s='opacity:.45'))
    ts=sheet(T,'模型接口',[fld(T,'名称','本机模型'),fld(T,'地址','http://127.0.0.1:11434'),fld(T,'密钥','可不填',ph=True),fld(T,'模型','demo-text-3b',extra=btn('',T,'','retry','获取模型列表')),lab(T,'用于',row(rd(T,0,'识字'),rd(T,1,'翻译'),rd(T,0,'语音输入'),gap=14,s='height:28px'))],row(spin(T),t('测试中',12,T['t2']),btn('停止',T),gap=8)+SP+btn('添加',T,'p',s='opacity:.45'))
    off=lambda x:x.replace('<button ','<button disabled ',1).replace('style="','style="opacity:.45;',1)
    lo=sheet(T,'视觉模型',[fld(T,'名称','视觉模型'),lab(T,'模型',col(row(pop('demo-vision-7b',T,'模型',w=190),off(btn('',T,'','retry','获取模型列表')),gap=8),t('已设为只用系统自带',12,T['t2']),gap=5))],btn('删除…',T,'bad')+off(btn('测试连接…',T))+SP+btn('取消',T)+btn('保存',T,'p'))
    ed=sheet(T,'视觉模型',[fld(T,'名称','视觉模型'),fld(T,'地址','https://vision.example.invalid/v1'),fld(T,'密钥',DOT),lab(T,'模型',col(row(pop('demo-vision-7b',T,'模型',w=190),btn('',T,'','retry','获取模型列表'),gap=8),row(ic('warn',13,T['bad']),t('没连上，列表是昨天 18:20 的',12,T['bad']),gap=5),gap=6)),lab(T,'用于',row(rd(T,1,'识字'),rd(T,0,'翻译'),rd(T,0,'语音输入'),gap=14,s='height:28px'))],btn('删除…',T,'bad')+SP+btn('取消',T)+btn('保存',T,'p'))
    g=lambda *a:col(*a,gap=30,s='width:350px;flex:none')
    k=lambda *a:col(*a,gap=30,s='width:440px;flex:none')
    f=freeforms(T); o='padding:36px 40px;display:flex;gap:30px;align-items:flex-start'
    page(file,title,1570,1436,f'<div style="{o}">{g(c("选择类型",pick))}{g(c("测试中",ts),c("只用系统自带时",lo))}{g(c("编辑，列表刷新失败",ed))}{g(c("密钥无效",yd),c("地址不安全",pd))}</div><div style="{o};padding-top:0">{k(c("谷歌翻译",f["google"]),c("微软翻译",f["azure"]))}{k(c("谷歌翻译，免责声明展开。灰条代表其余原文，逐字取自谷歌的署名页",f["legal"]),c("DeepL，测试通过",deepl))}{k(c("小牛翻译",f["niu"]),c("LibreTranslate",f["libre"]))}</div>','#D3D6DA' if T is L else BGD)
# ---- 免费额度的服务：说明、免责声明、译文出处（specs/free-translation）
NOTE={'google':'要绑卡。每月前 50 万字符免费，超出会扣费。可在谷歌云把每日上限调到约 1.6 万，但不保证完全不扣费',
'azure':'要绑卡。选 F0 档每月 200 万字符免费，用完即停；试用 30 天后要转成即付即用',
'niu':'每天 20 万字符免费。原文会在它的服务器上保留约 3 个月',
'libre':'填自己装好的地址，如 http://localhost:5001。Mac 的 5000 端口常被隔空播放占用，启动时换一个',
'deepl':'免费档会保存原文和译文，别翻译隐私内容。提示密钥无效时，换另一个套餐再测'}
def lk(T,x,extra='',more=''): return f'<button {extra} style="border:0;background:transparent;padding:0;display:inline-flex;align-items:center;gap:2px;font:500 12px/18px {FONT};color:{T["acc"]}">{x}{more}</button>'
# 有说明的表单宽 440，与有模型一栏的一样；链接跟在说明末尾，放不下就一起换到下一行
def note(T,x,legal=None,keys=True):
    a=lk(T,'去申请')+(lk(T,'查看密钥') if keys else ''); b=''
    if legal is not None: a+=lk(T,'免责声明',f'aria-expanded="{str(legal).lower()}"',ic('down' if legal else 'right',12,w=2))
    if legal:
        bars=''.join(f'<span style="display:block;height:8px;margin:10px 0;border-radius:2px;background:{T["ctl2"]};width:{w}%"></span>' for w in(96,100,93,98,95,44))
        b=f'<div style="margin-top:8px;padding:9px 12px;border-radius:7px;background:{T["ctl"]};font-size:12px;line-height:18px;color:{T["t2"]}"><div lang="en">THIS SERVICE MAY CONTAIN TRANSLATIONS POWERED BY GOOGLE.</div><div aria-hidden="true">{bars}</div></div>'
    return lab(T,'',f'<div style="font-size:12px;line-height:18px;color:{T["t2"]}">{x}{'<span style="word-spacing:7px"> </span>' if x else ''}<span style="display:inline-flex;gap:14px;vertical-align:bottom;white-space:nowrap">{a}</span></div>{b}')
def freeforms(T):
    dim='opacity:.45'; new=btn('测试连接…',T,s=dim)+SP+btn('取消',T)+btn('添加',T,'p',s=dim); full=btn('测试连接…',T)+SP+btn('取消',T)+btn('添加',T,'p')
    return dict(google=sheet(T,'谷歌翻译',[fld(T,'密钥','',foc=True),note(T,NOTE['google'],False)],new,440),
        legal=sheet(T,'谷歌翻译',[fld(T,'密钥',DOT),note(T,NOTE['google'],True)],full,440),
        azure=sheet(T,'微软翻译',[fld(T,'密钥',DOT),fld(T,'区域','可不填',ph=True),note(T,NOTE['azure'],keys=False)],full,440),
        niu=sheet(T,'小牛翻译',[fld(T,'应用 ID','demo-app'),fld(T,'密钥',DOT),note(T,NOTE['niu'])],full,440),
        libre=sheet(T,'LibreTranslate',[fld(T,'地址','http://localhost:5001'),fld(T,'密钥','可不填',ph=True),note(T,NOTE['libre'],keys=False)],full,440))
# 紧跟在译文下面；译文长到要滚动时停在底边，不跟着滚走。没有译文时不画。
# 谷歌的图没拿到，尺寸也没查到，先占位：高 16，拿到后按原图比例定宽，不改颜色；其余是一行小字
def credit(T,by,s=''):
    if by=='google': return f'<button aria-label="由 Google 翻译提供支持" style="align-self:flex-start;flex:none;width:136px;height:16px;padding:0;box-sizing:border-box;border:1px dashed {T["t3"]};background:transparent;font:400 10px/14px {FONT};color:{T["t2"]};{s}">用谷歌提供的原图</button>'
    return f'<button style="align-self:flex-start;flex:none;height:16px;padding:0;border:0;background:transparent;font:400 12px/16px {FONT};color:{T["t2"]};{s}">{by}</button>'
NIU=('小牛翻译','由小牛翻译提供技术支持')
# ---- 状态
def cell(n,x): return f'<div style="display:flex;flex-direction:column;gap:10px;min-width:0"><span style="font-size:12px;color:#44474C">{n}</span>{x}</div>'
def box(T,*a): return f'<div style="background:{T["win"]};border-radius:10px;min-height:48px;padding:0 10px 0 14px;display:flex;align-items:center;gap:9px;color:{T["tx"]};white-space:nowrap;box-sizing:border-box">{"".join(a)}</div>'
def grid(ps,g='28px 32px'): return f'<div style="padding:36px 40px;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:{g};align-items:start">{"".join(ps)}</div>'
def ocrstates(T,file,title):
    W=lambda c='bad':ic('warn',17,T[c]); b=lambda *a:bar(T,'<span style="width:6px"></span>'+''.join(a).replace('@G','<span style="width:7px"></span>')); X=tool(T,'x','取消'); m=lambda x:t(x,13)
    q=lambda *a:f'<div role="status" style="align-self:flex-start;display:inline-flex;align-items:center;gap:10px;height:40px;padding:0 {6 if "<button" in "".join(a) else 14}px 0 12px;border-radius:11px;background:{T["glass"]};color:{T["tx"]};box-shadow:0 8px 28px rgba(0,0,0,.3);white-space:nowrap">{"".join(a)}</div>'
    prog=f'<span role="progressbar" aria-label="识别进度" aria-valuenow="38" style="flex:1 1 0;height:4px;border-radius:2px;background:{T["ctl2"]};margin:0 10px"><span style="display:block;width:38%;height:4px;border-radius:2px;background:{T["t2"]}"></span></span>'
    ps=[cell('识别中',b(spin(T),'@G',m('识别中'),SP,X)),cell('识别长图',b(ic('long',17),prog,m('3 / 8'),X)),cell('没有文字',b(m('没有文字'),SP,btn('重新选',T,'p'),X)),
        cell('多栏顺序不明',b(W('warn'),'@G',m('多栏，顺序可能不对'),SP,btn('缩小范围',T,'p'),X)),cell('识别失败',b(W(),'@G',m('识别失败'),SP,btn('重试',T,'p'),X)),cell('缺录屏权限',b(W('warn'),'@G',m('缺录屏权限'),SP,btn('用剪贴板图片',T),'<span style="width:6px"></span>',btn('去允许',T,'p'))),
        cell('取字：已复制',q(ic('check',17,T['ok'],2.4),t('已复制',13,'',500),t('3 行',13,T['t2']))),cell('取字：没有文字',q(m('没有文字'),btn('重新选',T))),cell('剪贴板里没有图片',q(m('剪贴板里没有图片'),btn('选文件…',T))),
        cell('窗口：图片改过',box(T,W('warn'),m('图片改过了'),SP,btn('重新识别',T,'p'))),cell('窗口：图片太大',box(T,W(),m('12 MB，服务上限 10 MB'),SP,btn('用系统识别',T,'p'))),cell('窗口：外接识别中',box(T,spin(T),m('视觉模型'),SP,btn('停止',T,'','stop')))]
    page(file,title,1100,440,grid(ps),'#D3D6DA' if T is L else '#B9BDC4')
def transstates(T,file,title):
    W=lambda c='bad':ic('warn',17,T[c]); m=lambda x:t(x,13); B=lambda *a:box(T,*a)
    big=lambda x,ft:f'<div style="background:{T["win"]};border-radius:10px;padding:14px 10px 10px 14px;color:{T["tx"]};display:flex;flex-direction:column;gap:10px"><div style="font-size:15px;line-height:1.6;padding-right:4px">{x}</div>{row(*ft,gap=8)}</div>'
    re=lambda k='p':btn('重试…',T,k); chg=lambda k='p':btn('换服务',T,k)
    ps=[cell('语言不明',B(m('认不出语言'),SP,pop('选择语言',T,'源语言'))),cell('缺语言包',B(ic('save',17),m('缺日语语言包'),SP,chg(''),btn('下载…',T,'p'))),cell('下载语言包',B(spin(T),m('正在下载日语语言包'))),
        cell('不支持这种语言',B(W(),m('系统翻译不支持藏语'),SP,chg())),cell('待发送',B(ic('langsrv',17),m('DeepL'),SP,btn('发送…',T,'p'))),cell('发送中',B(spin(T),m('DeepL'),SP,btn('取消',T))),
        cell('密钥无效',B(W(),m('DeepL 不接受这个密钥'),SP,btn('改密钥…',T,'p'))),cell('没有权限',B(W(),m('账户没开通文本翻译'),SP,chg())),cell('请求太频繁',B(W(),m('DeepL 请求太频繁'),SP,re())),
        cell('余额不足',B(W(),m('DeepL 额度用完了'),SP,chg())),cell('断网',B(W(),m('没有网络'),SP,re())),cell('服务出错',B(W(),m('DeepL 出错（503）'),SP,re())),
        cell('超时，收费的服务',B(W(),m('没收到结果，可能已计费'),SP,re())),cell('超出长度',B(W(),m('5,312 / 5,000 字符'),SP,btn('选一段',T,'p'))),cell('地址连不上',B(W(),m('本机模型连不上'),SP,chg())),
        cell('没有开启翻译',B(m('翻译方式全关了'),SP,btn('去开启',T,'p'))),cell('只用系统自带时',B(m('已设为只用系统自带'),SP,btn('用系统翻译',T,'p'))),cell('还没添加服务',B(ic('langsrv',17),t('翻译接口',13,'',500),SP,btn('添加服务…',T),sw(1,T,'翻译接口',small=True))),
        cell('中途断开',big('登录失败：密码不',[W(),t('未完成',12,T['bad'],500),SP,btn('复制',T),re()])),cell('改过原文',big(f'<span style="color:{T["t3"]};text-decoration:line-through">登录失败：密码不正确</span>',[t('原文已改',12,T['t2']),SP,btn('翻译',T,'p')])),cell('没有开启贴图',big('登录失败：密码不正确',[SP,btn('复制',T,'p')]))]
    page(file,title,1100,790,grid(ps),'#D3D6DA' if T is L else '#B9BDC4')
def dlg(T,file,title):
    i=lambda n,c=None:ic(n,40,c or T['tx'],1.5)
    b=alert(T,APPICON(44,T),'删除「视觉模型」？','密钥和测试结果一起删除。',[btn('取消',T),btn('删除',T,'bad')])
    c=alert(T,APPICON(44,T),'只用系统自带？','停止正在进行的 1 个外接请求。发出的内容无法撤回。',[btn('取消',T),btn('只用系统自带',T,'p')])
    d=alert(T,ic('warn',40,T['bad'],1.5),'「有道」没有通过测试','密钥无效。',[btn('关闭',T),btn('改密钥…',T,'p')])
    page(file,title,876,400,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(2,380px);gap:36px;align-items:start">{c}{d}{b}</div>',bgw(T))
ROWS=[
[lambda:ocr(L,'LangOcr','识字校对'),lambda:trans(L,'LangTrans','翻译'),lambda:narrow(L,'LangTransNarrow','翻译：窄窗口')],
[lambda:region(L,'LangRegionOcr','选区识字','ocr'),lambda:region(L,'LangRegionTrans','选区翻译','trans'),lambda:quick(L,'LangQuick','框选取字并复制')],
[lambda:confirm(L,'LangConfirm','发送前确认'),lambda:ocr(L,'LangOcrPlain','识字：外接结果',True),lambda:trans(L,'LangTransBusy','翻译：接收中','busy'),lambda:trans(L,'LangTransBad','翻译：密钥无效','bad')],
[lambda:ocrset(L,'LangSetOcr','设置：识字'),lambda:transset(L,'LangSetTrans','设置：翻译'),lambda:services(L,'LangServices','设置：服务'),lambda:services(L,'LangServicesLocal','服务：只用系统自带',True)],
[lambda:addmodel(L,'LangAddModel','添加服务：模型接口'),lambda:forms(L,'LangAddForms','添加服务：各种类型')],
[lambda:ocrstates(L,'LangStatesOcr','识字状态'),lambda:transstates(L,'LangStatesTrans','翻译状态'),lambda:menus(L,'LangMenus','语言、服务与模型菜单'),lambda:dlg(L,'LangDialogs','服务的确认')],
[lambda:ocr(D,'LangOcrDark','识字校对（深色）'),lambda:trans(D,'LangTransDark','翻译（深色）'),lambda:region(D,'LangRegionTransDark','选区翻译（深色）','trans'),lambda:confirm(D,'LangConfirmDark','发送前确认（深色）')],
[lambda:transset(D,'LangSetTransDark','设置：翻译（深色）'),lambda:services(D,'LangServicesDark','设置：服务（深色）'),lambda:addmodel(D,'LangAddModelDark','添加服务：模型接口（深色）'),lambda:transstates(D,'LangStatesTransDark','翻译状态（深色）')],
[lambda:trans(L,'LangTransCredit','翻译：谷歌的出处','google'),lambda:trans(D,'LangTransCreditDark','翻译：谷歌的出处（深色）','google'),lambda:region(L,'LangRegionCredit','选区翻译：小牛的出处','trans',*NIU),lambda:region(D,'LangRegionCreditDark','选区翻译：小牛的出处（深色）','trans',*NIU),lambda:forms(D,'LangAddFormsDark','添加服务：各种类型（深色）')],
]
