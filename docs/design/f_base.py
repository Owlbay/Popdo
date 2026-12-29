from ui2 import *
I.update({
'base_srv':'<rect x="4" y="4.500" width="16" height="6" rx="1.800"/><rect x="4" y="13.500" width="16" height="6" rx="1.800"/><path d="M7.500 7.500h.01M7.500 16.500h.01M11 7.500h5.500M11 16.500h5.500"/>',
'base_lock':'<rect x="5.500" y="10.500" width="13" height="9.500" rx="2"/><path d="M8.500 10.500V8a3.500 3.500 0 0 1 7 0v2.500M12 14v2.500"/>',
'base_run':'<path d="M3 12.500h4l2.500-7 4.500 13 2.500-6H21"/>',
'base_drag':'<path d="M5 9h14M5 15h14"/>',
'base_pause':'<path d="M9 6v12M15 6v12"/>','base_play':'<path d="M8 5.500l10 6.500-10 6.500z"/>',
'base_app':'<rect x="4" y="4" width="16" height="16" rx="4"/><path d="M8.500 15.500L12 8.500l3.500 7M9.600 13.300h4.800"/>',
'base_img':'<rect x="3.500" y="5" width="17" height="14" rx="2"/><circle cx="8.500" cy="9.800" r="1.500"/><path d="M4 17l5-4.500 3.500 3 3-2.500 4.500 4"/>',
'base_film':'<rect x="3.500" y="5" width="17" height="14" rx="2"/><path d="M10 9l5 3-5 3z"/>',
'base_eye':'<path d="M3 12c1.500-3 4.500-6 9-6s7.500 3 9 6c-1.500 3-4.500 6-9 6s-7.500-3-9-6z"/><circle cx="12" cy="12" r="2.600"/>',
'base_finder':'<path d="M3.500 7.500a2 2 0 0 1 2-2H9l2 2.500h7.500a2 2 0 0 1 2 2v2M3.500 7.500v9.500a2 2 0 0 0 2 2H10"/><circle cx="15.500" cy="16" r="3"/><path d="M17.700 18.200L20 20.500"/>',
'base_tag':'<path d="M4 5.500A1.500 1.500 0 0 1 5.500 4H12l8 8-7 7.500-9-8.500z"/><path d="M8 8h.01"/>',
'base_disk':'<rect x="3.500" y="6" width="17" height="12" rx="2.200"/><path d="M3.500 14h17M16.500 16h.01"/>',
'base_ud':'<path d="M8 10l4-4 4 4M8 14l4 4 4-4"/>','base_trash':'<path d="M5 7h14M9.500 7V4.500h5V7M7 7l.8 12.500h8.400L17 7M10.500 10.500v5.500M13.500 10.500v5.500"/>',
'base_cloud':'<path d="M7.500 18a4 4 0 0 1-.6-7.950 5.500 5.500 0 0 1 10.500 1.200A3.500 3.500 0 0 1 17 18z"/>','base_left':'<path d="M14.500 6l-6 6 6 6"/>','base_info':'<circle cx="12" cy="12" r="8"/><path d="M12 11v5M12 8h.01"/>','base_move':'<path d="M3.500 7.500a2 2 0 0 1 2-2H9l2 2.500h7.500a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2zM8.500 13.500h6.500M12.500 11l2.500 2.500-2.500 2.500"/>','base_term':'<rect x="3.500" y="5" width="17" height="14" rx="2"/><path d="M7 9.500l3 2.500-3 2.500M12 15h4.500"/>','base_share':'<path d="M12 14V3.500M8.500 7L12 3.500 15.500 7M8 10.500H6v9.500h12v-9.500h-2"/>',
'base_wave':'<path d="M4 10.500v3M8 7.500v9M12 4.500v15M16 8.500v7M20 10.500v3"/>','base_pinned':'<path d="M9 4h6l-.8 6 2.800 3.200H7L9.800 10zM12 13.200V20" fill="currentColor"/>',
})
I['base_tog']='<rect x="3.500" y="7" width="17" height="10" rx="5"/><circle cx="15.500" cy="12" r="2.400"/>'
import ui2, lib as _l
def ic(n,s=16,c='currentColor',w=1.7): # 填充部分也跟随描边颜色
    x=_l.ic(n,s,c,w); return x if c=='currentColor' else x.replace('style="','style="color:'+c+';',1)
SOLID=lambda T:'#F8F8F7' if T is L else '#2C2C2F'
def alert(T,*a,**k): return ui2.alert({**T,'glass':SOLID(T)},*a,**k)
BG=lambda T:'#C9CDD3' if T is L else '#0E0F12'
SB=lambda T:'#8FA3B4' if T is L else '#1A2229'
CB=lambda T:'#D3D6DA' if T is L else '#B9BDC4'
# ---- 小组件
def spin(T,s=16,aria='进行中'): return f'<svg role="img" aria-label="{aria}" width="{s}" height="{s}" viewBox="0 0 16 16" style="flex:none"><circle cx="8" cy="8" r="6" fill="none" stroke="{T["ctl2"]}" stroke-width="2"/><path d="M8 2a6 6 0 0 1 6 6" fill="none" stroke="{T["t2"]}" stroke-width="2" stroke-linecap="round"/></svg>'
def ib(T,n,aria,s=16,w=28): return tool(T,n,aria,s=s,w=w).replace('height:32px','height:28px')
def pop(T,x,w=0,aria=''): return f'<button aria-haspopup="listbox" {"aria-label="+chr(34)+aria+chr(34) if aria else ""} style="flex:none;{f"width:{w}px;" if w else ""}height:28px;padding:0 6px 0 11px;border:0;border-radius:7px;display:inline-flex;align-items:center;gap:8px;background:{T["ctl"]};color:{T["tx"]};font:400 13px {FONT};white-space:nowrap">{x}{SP if w else ""}{ic("base_ud",14,T["t2"])}</button>'
def fld(T,v,w=0,foc=False,ghost=False,bad=False,aria=''):
    b=f'2px solid {T["acc"]}' if foc else f'{2 if bad else 1}px solid {T["bad"] if bad else T["ctl2"]}'
    cur=f'<span style="width:1.500px;height:16px;background:{T["acc"]};margin-left:1px"></span>' if foc else ''
    return f'<div role="textbox" aria-label="{aria}" style="{f"flex:none;width:{w}px" if w else "flex:1 1 0;min-width:0"};height:28px;box-sizing:border-box;padding:0 9px;border-radius:7px;border:{b};background:{T["win"]};color:{T["t3"] if ghost else T["tx"]};font-size:13px;display:flex;align-items:center;white-space:nowrap;overflow:hidden">{v}{cur}</div>'
def radio(T,on,aria,dis=False): return f'<button role="radio" aria-checked="{str(on).lower()}" aria-label="{aria}" style="flex:none;width:16px;height:16px;padding:0;box-sizing:border-box;border-radius:50%;background:{T["win"]};border:{"5px solid "+T["acc"] if on else "1.500px solid "+T["t3"]};{"opacity:.45" if dis else ""}"></button>'
def chk(T,on,aria): return f'<button role="checkbox" aria-checked="{str(on).lower()}" aria-label="{aria}" style="flex:none;width:16px;height:16px;padding:0;box-sizing:border-box;border-radius:4px;display:flex;align-items:center;justify-content:center;{"border:0;background:"+T["acc"]+";color:"+T["onacc"] if on else "border:1.500px solid "+T["t3"]+";background:"+T["win"]}">{ic("check",12,"currentColor",3) if on else ""}</button>'
def okm(T,x): return row(ic('check',14,T['ok'],2.2),t(x,12,T['ok'],500),gap=4,s='flex:none')
def wm(T,x,c='warn'): return row(ic('warn',15,T[c]),t(x,12,T[c],500,'white-space:nowrap'),gap=5,s='flex:none')
def prog(T,p,w=90,aria='进度'): return f'<div role="progressbar" aria-label="{aria}" aria-valuenow="{p}" style="flex:none;width:{w}px;height:5px;border-radius:3px;background:{T["ctl2"]}"><div style="width:{p}%;height:5px;border-radius:3px;background:{T["t2"]}"></div></div>'
def popm(T,items,w=230,s='',aria='动作'):
    o=''
    for it in items:
        if it is None: o+=f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'; continue
        i,n,k,*z=it; hot='hot' in z; bad='bad' in z; dis='dis' in z
        c='#fff' if hot else T['bad'] if bad else T['t3'] if dis else T['tx']
        o+=f'<div role="menuitem" {"aria-disabled=true" if dis else ""} style="height:28px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:9px;{"background:"+T["sel"]+";" if hot else ""}color:{c}">{ic(i,16) if i else "<span style=width:16px;flex:none></span>"}{t(n,13,"",400,"white-space:nowrap")}{SP}{t(k,12,"#fff" if hot else T["t2"],400,"letter-spacing:1px")}</div>'
    return f'<div role="menu" aria-label="{aria}" style="width:{w}px;box-sizing:border-box;padding:6px;border-radius:12px;background:{SOLID(T)};box-shadow:{T["shadow"]};color:{T["tx"]};{s}">{o}</div>'
def chip(T,i,x): return f'<span style="flex:none;display:inline-flex;align-items:center;gap:6px;height:26px;padding:0 6px 0 10px;border-radius:7px;background:{T["ctl"]};font-size:13px;white-space:nowrap">{ic(i,14) if i else ""}{x}<button aria-label="去掉「{x}」" style="border:0;background:transparent;color:{T["t2"]};padding:2px;display:flex">{ic("x",11)}</button></span>'
def two(a,b,T,z=13): return f'<span style="display:flex;flex-direction:column;min-width:0;white-space:nowrap">{t(a,z)}{t(b,12,T["t2"])}</span>'
def over(T,x): return f'<div style="position:absolute;inset:0;background:rgba(10,12,16,{.28 if T is L else .5});display:flex;align-items:center;justify-content:center">{x}</div>'
def sheet_(T,ti,body,foot,w=460): return f'<div role="dialog" aria-label="{ti}" style="width:{w}px;box-sizing:border-box;padding:20px;border-radius:14px;background:{T["win"]};color:{T["tx"]};box-shadow:{T["shadow"]};display:flex;flex-direction:column;gap:16px">{t(ti,15,"",600)}{body}{row(*foot)}</div>'
def cells(T,file,title,items,cols=3,w=1100,h=600):
    c=''.join(f'<div style="display:flex;flex-direction:column;gap:10px;min-width:0"><span style="font-size:12px;color:{"#55585E" if T is L else "#33363B"}">{n}</span>{x}</div>' for n,x in items)
    page(file,title,w,h,f'<div style="padding:40px;display:grid;grid-template-columns:repeat({cols},minmax(0,1fr));gap:30px 32px;align-items:start">{c}</div>',CB(T))
def rr(T,*a,h=48): return f'<div style="background:{T["win"]};border-radius:10px;min-height:{h}px;box-sizing:border-box;padding:6px 14px;display:flex;align-items:center;gap:10px;color:{T["tx"]}">{"".join(a)}</div>'
# ---- 扩展左侧栏
G1=[('gear','通用'),('key','快捷键'),('base_srv','服务'),('base_lock','权限与数据'),('base_run','正在运行')]
def side2(T,cur,badge=(),only=None,q='',flt='',on=None,ph='查找',feat=False):
    def it(i,n,o=1):
        c=n==cur
        a=f'background:{T["sel"]};color:#fff' if c else f'color:{T["tx"] if o else T["t3"]}'
        b=f'<span role="img" aria-label="需要处理" style="margin-left:auto;display:flex">{ic("warn",14,"#fff" if c else T["warn"],2)}</span>' if n in badge else ''
        return f'<button {"aria-current=page" if c else ""} style="border:0;background:transparent;font:400 13px {FONT};height:30px;flex:none;padding:0 10px;border-radius:7px;display:flex;align-items:center;gap:9px;text-align:left;white-space:nowrap;{a}">{ic(i,17)}<span>{n}</span>{b}</button>'
    x=t(q or ph,13,T['tx'] if q else T['t2'])+(f'<span style="width:1.500px;height:15px;background:{T["acc"]};margin-left:-5px"></span>' if q else '')
    fb=f'<button aria-label="筛选{"："+flt if flt else ""}" aria-pressed="{str(bool(flt)).lower()}" style="border:0;border-radius:5px;background:{T["acc"] if flt else "transparent"};color:{T["onacc"] if flt else T["t2"]};padding:3px;margin-right:-3px;display:flex">{ic("filter",14)}</button>'
    f=f'<div style="height:28px;flex:none;box-sizing:border-box;border-radius:7px;background:{T["ctl"]};{"box-shadow:0 0 0 2px "+T["acc"]+";" if q else ""}display:flex;align-items:center;gap:7px;padding:0 9px;margin:0 0 8px;color:{T["t2"]}">{ic("search",14)}{x}{SP}{fb}</div>'
    fl=[(i,n,(n in on) if on is not None else o) for i,n,o in F if only is None or n in only]
    top=''.join(it(i,n) for i,n in [('base_tog','功能')]*feat+G1)+f'<div style="height:1px;flex:none;background:{T["sep"]};margin:8px"></div>' if only is None else ''
    head=f'<div style="display:flex;align-items:center;padding:0 4px 4px 10px;color:{T["t2"]}">{t(flt,12,"",500)}{SP}<button aria-label="取消筛选" style="border:0;background:transparent;color:{T["t2"]};padding:4px;display:flex">{ic("x",12)}</button></div>' if flt else ''
    return f'<nav aria-label="设置" style="width:184px;flex:none;box-sizing:border-box;background:{T["side"]};border-right:1px solid {T["sep"]};padding:16px 12px;display:flex;flex-direction:column;gap:2px"><div style="padding:0 6px 14px">{lights(T)}</div>{f}{head}{top}{"".join(it(*z) for z in fl)}</nav>'
def setw(T,file,title,cur,head,body,ov='',h=560,**k):
    page(file,title,900,h+80,window(T,side2(T,cur,**k)+pane(T,head,body)+ov,820,h,40,40),BG(T))
# ==== 搜索面板
def sp(T,file,title,head,body,h,foot='',ov='',left='',hint=True,bg=None,bd=''):
    ft=f'<div style="height:38px;padding:0 16px;display:flex;align-items:center;gap:8px;border-top:1px solid {T["sep"]};color:{T["t2"]}">{left}{SP}{(cap("⌘K",T,False,11)+t("更多动作",12)) if hint else foot}</div>' if hint or left or foot else ''
    page(file,title,760,h,f'<div style="position:absolute;left:40px;top:40px;width:680px;border-radius:16px;overflow:hidden;background:{T["glass"]};box-shadow:{T["shadow"]}{bd};color:{T["tx"]}">{head}{body}{ft}</div>{ov}',SB(T))
# 模式在输入行左侧，代替放大镜（specs/search-modes）。默认只开「应用」「文件」；别的几张按五个全开画。进了文件夹不画。
def modes(T,cur,one=False): # one：放不下全部时只留选中的一个
    b=''.join(f'<button aria-pressed="{str(n==cur).lower()}" style="flex:none;height:24px;padding:0 10px;border:0;border-radius:6px;white-space:nowrap;font:{500 if n==cur else 400} 13px {FONT};{("display:none;" if n!=cur else "display:inline-flex;align-items:center;gap:4px;") if one else ""}background:{T["ctl2"] if n==cur else "transparent"};color:{T["tx"] if n==cur else T["t2"]}">{n}{ic("down",9) if one else ""}</button>' for n in (('应用','文件') if cur in ('应用','文件') else ('应用','文件','文件夹','命令','全部')))
    return f'<div style="flex:none;display:flex;align-items:center;gap:10px"><div role="group" aria-label="模式" style="display:flex;gap:2px">{b}</div><span style="width:1px;height:20px;background:{T["sep"]}"></span></div>'
def qh(T,v,chips='',right='',ghost=False,cat='',one=False):
    cur=f'<span style="width:2px;height:26px;background:{T["acc"]};margin-left:-9px;flex:none"></span>'
    x=f'{cur.replace("-9px","0")}<span style="font-size:22px;color:{T["t3"]};margin-left:-9px">{v}</span>' if ghost else f'<span style="font-size:22px;white-space:nowrap">{v}</span>{cur}' if v or not cat else cur.replace('-9px','0')
    return f'<div style="height:60px;box-sizing:border-box;padding:0 20px;display:flex;align-items:center;gap:13px;border-bottom:1px solid {T["sep"]}">{modes(T,cat,one) if cat and 'aria-label="所在文件夹"' not in chips else ic("search",22,T["t2"])}{chips}{x}{SP if right else ""}{right}</div>'
def ri(T,i,n,sub='',right='',hot=False,h=44,two_=False,dis=False):
    c='#fff' if hot else T['t2']; ico=i if i.startswith('<') else ic(i,19)
    mid=f'<span style="display:flex;flex-direction:column;min-width:0;white-space:nowrap">{t(n,14)}{t(sub,12,c)}</span>' if two_ else t(n,15,'',400,'white-space:nowrap')+(t(sub,13,c) if sub else '')
    rt=t(right,13,c,400,'letter-spacing:1px') if right and not right.startswith('<') else right
    return f'<div role="option" aria-selected="{str(hot).lower()}" {"aria-disabled=true" if dis else ""} style="height:{h}px;box-sizing:border-box;padding:0 12px;border-radius:9px;display:flex;align-items:center;gap:12px;{"background:"+T["sel"]+";color:#fff" if hot else "color:"+T["t3"] if dis else ""}">{ico}{mid}{SP}{rt}</div>'
LB=lambda x:f'<div role="listbox" style="padding:8px">{x}</div>'
def hr_(T): return f'<div style="height:1px;background:{T["sep"]};margin:6px 12px"></div>'
def app(s,ch,c,z=26): return f'<span aria-hidden="true" style="flex:none;width:{z}px;height:{z}px;border-radius:{z*.23:.0f}px;background:{c};color:#fff;display:flex;align-items:center;justify-content:center;font-size:{z*.5:.0f}px;font-weight:600;box-shadow:0 0 0 1px rgba(255,255,255,.35)">{ch}</span>'
def s_empty(T,file,title): # 刚打开：停在「应用」，列全部应用，交入的几行在后面
    sb(T,file,title,qh(T,'搜索应用',ghost=True,cat='应用'),body(T,*APPS(T,0),cm(T,'base_img','打开图片…'),cm(T,'clip','使用剪贴板图片')))
def APPS(T,hot=None):
    a=(('备忘录','记','#B58A1E'),('报价助手','价','#7A5A1E'),('量时照','量','#6B4FA0'),('听写本','听','#B5532A'),('纸上谈','纸','#7B8087'))
    return [fo(T,n,'应用程序',k==hot,ico=app(T,c,col_)) for k,(n,c,col_) in enumerate(a)]
def frow(T,n,sub,hot=False,right='',ico=None): return ri(T,ico or ('doc' if '.' in n else 'folder'),n,sub,right,hot,50,True)
def bodybtn(T,on=True,x='正文'): return f'<button aria-pressed="{str(on).lower()}" style="flex:none;height:26px;padding:0 10px;border-radius:7px;display:inline-flex;align-items:center;gap:6px;font:500 12px {FONT};{"border:0;background:"+T["acc"]+";color:"+T["onacc"] if on else "border:1px solid "+T["ctl2"]+";background:transparent;color:"+T["t2"]}">{ic("check",12,"currentColor",2.6) if on else ""}{x}</button>'
def tagb(T,x,hot=False): return f'<span style="flex:none;height:20px;padding:0 7px;border-radius:5px;border:1px solid {"rgba(255,255,255,.7)" if hot else T["ctl2"]};display:inline-flex;align-items:center;font-size:12px;color:{"#fff" if hot else T["t2"]}">{x}</span>'
def note(T,i,x,b,c='warn'): return f'<div role="status" style="height:44px;box-sizing:border-box;padding:0 8px 0 14px;margin:4px 0 0;border-radius:9px;background:{T["warnbg"]};display:flex;align-items:center;gap:10px;color:{T["tx"]}">{ic(i,17,T[c])}{t(x)}{SP}{b}</div>'
def thumb(w,h,z=.16): return f'<span role="img" aria-label="缩略图" data-clip="1" style="flex:none;position:relative;width:{w}px;height:{h}px;border-radius:5px;overflow:hidden;background:#fff;box-shadow:0 0 0 1px rgba(0,0,0,.18);display:block"><span data-clip="1" style="position:absolute;left:0;top:0;width:{w/z:.0f}px;height:{h/z:.0f}px;transform:scale({z});transform-origin:0 0;display:block">{shot_img()}</span></span>'
def dhead(T,th,n,sub): return f'<div style="height:76px;box-sizing:border-box;padding:0 14px 0 20px;display:flex;align-items:center;gap:14px;border-bottom:1px solid {T["sep"]}">{th}{two(n,sub,T,16)}{SP}{tool(T,"x","移除")}</div>'
def s_drop(T,file,title):
    sp(T,file,title,dhead(T,thumb(84,48),'登录报错.png','1320 × 480'),LB(ri(T,'edit','编辑','','⏎',True)+ri(T,'pin','钉住')+ri(T,'ocr','识字')),310,hint=False)
def PN(T,x): return f'<div style="border-radius:14px;overflow:hidden;background:{T["glass"]};box-shadow:0 10px 30px rgba(0,0,0,.25);color:{T["tx"]}">{x}</div>'
def s_dropst(T,file,title):
    pn=lambda x:PN(T,x)
    r=lambda *a,**k:ri(T,*a,**k)
    fi=lambda n:f'<span style="width:44px;height:44px;border-radius:9px;background:{T["ctl"]};display:flex;align-items:center;justify-content:center;flex:none">{ic(n,24)}</span>'
    er=lambda x,b='':f'<div role="alert" style="height:76px;box-sizing:border-box;padding:0 14px 0 20px;display:flex;align-items:center;gap:12px">{ic("warn",20,T["bad"])}{t(x,14)}{SP}{b}{tool(T,"x","关闭")}</div>'
    drag=f'<div style="height:120px;box-sizing:border-box;margin:8px;border:2px dashed {T["acc"]};border-radius:9px;display:flex;align-items:center;justify-content:center;gap:10px;font-size:15px">{ic("save",20)}松手放入</div>'
    cells(T,file,title,[
     ('拖到面板上',pn(drag)),
     ('视频',pn(dhead(T,fi('base_film'),'操作演示.mp4','00:18')+LB(r('base_film','转成动图','','⏎',hot=True)+r('base_finder','在访达中显示')))),
     ('其他文件',pn(dhead(T,fi('doc'),'报价单-定稿.pdf','1.2 MB')+LB(r('doc','打开','','⏎',hot=True)+r('base_eye','预览')))),
     ('粘贴文字',pn(qh(T,'incorrect password',cat='应用')+LB(fo(T,'日志查看','应用程序',True,ico=app(T,'日','#4C6F9E'))[0]+r(B26(ic('trans',19)),'作为原文翻译')))),
     ('多个文件',pn(er('一次只能放一个',btn('选图片…',T)))),
     ('不支持的格式',pn(er('打不开 .psd 文件',btn('选图片…',T)))),
     ('剪贴板里没有图片',pn(er('剪贴板里没有图片',btn('选图片…',T)))),
     ('没有能处理的功能',pn(dhead(T,fi('base_film'),'操作演示.mp4','00:18')+f'<div style="height:56px;padding:0 14px 0 20px;display:flex;align-items:center;gap:10px">{t("动图未开启",13,T["t2"])}{SP}{btn("去开启",T,"p")}</div>')),
     ('结果失效',pn(LB(ri(T,app(T,'流','#8A8F96'),'流水账','应用已移走',btn('重新关联…',T),dis=True,h=50,two_=True)))),
     ('功能未开启',pn(qh(T,'录屏',cat='全部',one=True)+LB(ri(T,'rec','录屏','',btn('去开启',T),dis=True)))),
     ('只写了目录',pn(qh(T,'合同/',cat='文件')+LB(fo(T,'合同','',True,into=1)[0]+fo(T,'合同备份',into=1)[0]))),
     ('文件夹',pn(dhead(T,fi('folder'),'合同','工作')+LB(r('folder','打开','','⏎',hot=True)+r('search','在这里搜索')))),
    ],3,1180,988)
def s_serv(T,file,title):
    w,h=720,400
    sel='<span style="background:#B4D5FE">incorrect password</span>'
    doc=f'<div style="position:absolute;left:50px;top:50px;width:470px;height:300px;background:#fff;border-radius:11px;box-shadow:0 14px 40px rgba(10,20,40,.25);overflow:hidden;color:#33363B"><div style="height:34px;background:#F0F1F3;display:flex;align-items:center;padding:0 12px">{lights(L)}</div><div style="padding:22px 26px;font-size:16px;line-height:2">Login failed: {sel}<br>Retry in 30 seconds.</div></div>'
    m1=popm(T,[('','拷贝',''),('','查询',''),None,('','服务','›','hot')],180,'position:absolute;left:230px;top:140px')
    m2=popm(T,[('trans','翻译所选文字',''),('pin','钉住所选文字','')],200,'position:absolute;left:414px;top:213px','服务')
    page(file,title,w,h,doc+m1+m2,'#7F95A8' if T is L else '#26313B')
# ==== 搜索：分组、逐层浏览、动作层
# 每一块都带着自己的高，内容区由它们加出来，最高 368，超过就滚：组名 28，文件与应用 50，命令与这一层的 44，组末一行 36。
MAXC=368
B26=lambda x:f'<span style="width:26px;flex:none;display:flex;justify-content:center">{x}</span>'
def tail(T,n,hot=False,right='',tag='',cloud=0,run=0,num=0,into=0):
    c='#fff' if hot else T['t2']
    x=(t(right,12,c) if right else '')+(tagb(T,tag,hot) if tag else '')
    x+=f'<span role="img" aria-label="还在云端" style="display:flex">{ic("base_cloud",15,c)}</span>' if cloud else ''
    x+=f'<span role="img" aria-label="正在运行" style="flex:none;width:6px;height:6px;border-radius:50%;background:{c}"></span>' if run else ''
    x+=cap(f'⌘{num}',T,False,11) if num else ''
    x+=f'<button aria-label="进入「{n}」" style="flex:none;width:20px;height:28px;padding:0;margin-right:-4px;border:0;background:transparent;color:{c};display:flex;align-items:center;justify-content:center">{ic("right",14)}</button>' if into else ''
    return row(x,gap=12) if x else ''
def fo(T,n,sub='',hot=False,right='',ico='',**k): # 一个文件、文件夹或应用；没有 sub 的就在这一层
    r=tail(T,n,hot,right,**k); i=ico or B26(ic('doc' if '.' in n else 'folder',20))
    return ri(T,i,n,sub,r,hot,50 if sub else 44,bool(sub)),50 if sub else 44
def cm(T,i,n,k='',hot=False): return ri(T,B26(ic(i,19)),n,'',k,hot),44
def gh_(T,x): return f'<div role="heading" aria-level="2" style="height:28px;box-sizing:border-box;padding:4px 12px 0;display:flex;align-items:center">{t(x,12,T["t2"],500)}</div>',28
def allof(T,x,n): return f'<div role="option" aria-selected="false" style="height:36px;box-sizing:border-box;padding:0 12px 0 50px;border-radius:9px;display:flex;align-items:center;gap:10px">{t(x)}{t(n,13,T["t2"])}</div>',36
def deep(T): return hr_(T),13
def nt(T,*a): return note(T,*a),48
def body(T,*it,mn=0):
    n=sum(z for _,z in it)+16; v=min(max(n,mn),MAXC); x=LB(''.join(i for i,_ in it))
    bar=f'<div style="position:absolute;right:2px;top:4px;width:5px;height:{MAXC*(MAXC-8)//n}px;border-radius:3px;background:{T["t3"]};opacity:.55"></div>' if n>MAXC else ''
    return f'<div {"data-clip=1" if n>MAXC else ""} style="position:relative;height:{v}px;overflow:hidden">{x}{bar}</div>',v
def sb(T,file,title,head,bd,ov='',**k): # 画板高跟着内容走
    x,v=bd; ft=39 if k.get('hint',True) or k.get('left') else 0
    sp(T,file,title,head,x,80+60+v+ft,ov=ov,**k)
def split(T,bd,thumb_): # 右侧预览栏宽 250
    x,v=bd; return f'<div style="display:flex;height:{v}px"><div style="flex:1 1 0;min-width:0">{x}</div><div style="width:250px;flex:none;box-sizing:border-box;border-left:1px solid {T["sep"]};padding:20px;display:flex;flex-direction:column;align-items:center;gap:20px">{thumb_}</div></div>',v
def paper(T,*facts):
    p='<div style="width:112px;height:144px;flex:none;background:#fff;box-shadow:0 2px 10px rgba(0,0,0,.2);padding:14px 12px;box-sizing:border-box;display:flex;flex-direction:column;gap:7px"><div style="height:7px;width:60%;background:#3B3F45"></div>'+''.join(f'<div style="height:4px;width:{x}%;background:#CDD2D8"></div>' for x in(100,92,97,70,100,60))+'</div>'
    return p+f'<div style="width:100%;display:flex;flex-direction:column;gap:7px">'+''.join(f'<div style="display:flex;justify-content:space-between;font-size:12px"><span style="color:{T["t2"]}">{a}</span><span>{b}</span></div>' for a,b in facts)+'</div>'
def path(T,*segs): # 点前面的回到那一层，点叉回到进入前的搜索；… 是收起的中间几层
    sep=f'<span style="display:flex;color:{T["t3"]}">{ic("right",10)}</span>'
    b=lambda n,last:t(n) if last or n=='…' else f'<button aria-label="回到「{n}」" style="border:0;padding:0;background:transparent;color:{T["t2"]};font:400 13px {FONT};line-height:1.4">{n}</button>'
    x=sep.join(b(n,i==len(segs)-1) for i,n in enumerate(segs))
    return f'<span role="group" aria-label="所在文件夹" style="flex:none;display:inline-flex;align-items:center;gap:6px;height:26px;padding:0 6px 0 10px;border-radius:7px;background:{T["ctl"]};white-space:nowrap">{ic("folder",14)}{x}<button aria-label="回到进入前的搜索" style="border:0;background:transparent;color:{T["t2"]};padding:2px;display:flex">{ic("x",11)}</button></span>'
HERE_=('个人','工作','合同')
A1=lambda T:app(T,'流','#2F6F5E'); A2=lambda T:app(T,'量','#6B4FA0'); A3=lambda T:app(T,'听','#B5532A')
# ---- 整个面板
def find(T,file,title):
    sb(T,file,title,qh(T,'截图',cat='全部'),body(T,gh_(T,'命令'),cm(T,'shot','区域截图','⌃⌘S',True),cm(T,'win','窗口截图'),cm(T,'screen','全屏截图'),cm(T,'timer','3 秒后区域截图'),allof(T,'全部命令','7'),gh_(T,'文件'),fo(T,'截图规范.pdf','工作目录 / 设计',right='12月18日')))
def findfile(T,file,title):
    l=body(T,gh_(T,'文件夹'),fo(T,'报价单归档',into=1),gh_(T,'文件'),fo(T,'报价单模板.numbers'),deep(T),fo(T,'报价单-定稿.pdf','2026',True),fo(T,'报价单-二期.pdf','2026'),mn=300)
    sb(T,file,title,qh(T,'报价单 -草稿',path(T,*HERE_),bodybtn(T,False,'只看这一层'),cat='全部'),split(T,l,paper(T,('修改','12月18日'),('大小','1.2 MB'))))
def s_all(T,file,title):
    sb(T,file,title,qh(T,'听写',cat='全部'),body(T,gh_(T,'命令'),cm(T,'mic','听写','',True),gh_(T,'应用'),fo(T,'听写本','应用程序',ico=A3(T),run=1),gh_(T,'文件夹'),fo(T,'听写录音','工作 / 会议',into=1),gh_(T,'文件'),fo(T,'听写稿.md','工作 / 会议',right='12月20日'),fo(T,'听写稿-二期.docx','工作 / 会议',right='12月18日'),fo(T,'听写练习.m4a','下载',right='11月2日'),fo(T,'听写模板.md','文稿',right='8月3日'),allof(T,'全部文件','26')))
def s_files(T,file,title):
    r=[fo(T,'报价单.md','工作 / 合同',True,'12月20日'),fo(T,'报价单-定稿.pdf','工作 / 合同 / 2026',right='12月18日'),fo(T,'报价单-二期.pdf','工作 / 合同 / 2026',right='12月12日'),fo(T,'报价单模板.numbers','工作 / 合同',right='11月2日'),fo(T,'报价单-旧版.docx','云盘 / 归档',right='8月3日',cloud=1),fo(T,'客户报价单.xlsx','下载',right='7月16日'),fo(T,'供应商报价单.pdf','下载',right='7月1日'),fo(T,'年度报价单.xlsx','文稿',right='2025年12月8日')]
    sb(T,file,title,qh(T,'报价单',cat='文件'),body(T,*r))
def s_nums(T,file,title):
    sb(T,file,title,qh(T,'报价单',cat='全部'),body(T,gh_(T,'文件夹'),fo(T,'报价单归档','工作 / 合同',True,num=1,into=1),gh_(T,'文件'),fo(T,'报价单.md','工作 / 合同',right='12月20日',num=2),fo(T,'报价单-定稿.pdf','工作 / 合同 / 2026',right='12月18日',num=3),fo(T,'报价单-二期.pdf','工作 / 合同 / 2026',right='12月12日',num=4),fo(T,'报价单模板.numbers','工作 / 合同',right='11月2日',num=5),allof(T,'全部文件','200+')))
LSZ=lambda T:(gh_(T,'应用'),fo(T,'流水账','应用程序',True,'2.4.1',A1(T),tag='lsz',run=1),fo(T,'流水账','个人 / 应用程序',right='1.9.0',ico=A1(T)),fo(T,'量时照','应用程序',right='3.0',ico=A2(T)),gh_(T,'文件夹'),fo(T,'流水账备份','工作目录',into=1))
def s_app(T,file,title): sb(T,file,title,qh(T,'lsz',cat='全部'),body(T,*LSZ(T)))
def s_browse(T,file,title):
    sb(T,file,title,qh(T,'',path(T,*HERE_),bodybtn(T,False,'按时间'),cat='全部'),body(T,gh_(T,'文件夹'),fo(T,'2026','',True,'12月20日',into=1),fo(T,'build',right='12月19日',tag='不查找',into=1),fo(T,'归档',right='8月3日',into=1),gh_(T,'文件'),fo(T,'报价单.md',right='12月20日'),fo(T,'报价单模板.numbers',right='11月2日'),fo(T,'合作条款.docx',right='11月2日'),fo(T,'框架合同.pdf',right='9月14日'),fo(T,'盖章页.jpg',right='9月14日')))
def s_bfind(T,file,title):
    sb(T,file,title,qh(T,'2026',path(T,*HERE_),bodybtn(T,False,'只看这一层'),cat='全部'),body(T,gh_(T,'文件夹'),fo(T,'2026','',True,'12月20日',into=1),deep(T),fo(T,'2026 草稿','归档',right='8月3日',into=1),gh_(T,'文件'),fo(T,'2026 框架合同.docx',right='12月18日'),fo(T,'2026 报价单.xlsx',right='12月12日'),deep(T),fo(T,'付款计划 2026.md','归档 / 付款',right='7月16日')))
def s_skip(T,file,title):
    sb(T,file,title,qh(T,'build',cat='全部'),body(T,gh_(T,'文件夹'),nt(T,'eyeoff','略过了 3 个叫「build」的缓存文件夹',btn('列出来',T)),gh_(T,'文件'),fo(T,'build.gradle','工作目录 / 记账',True,'12月20日'),fo(T,'build-说明.md','工作目录 / 说明',right='11月2日')))
def s_undo(T,file,title):
    u=t('已移到废纸篓',12)+f'<button style="border:0;padding:4px;background:transparent;color:{T["acc"]};font:500 12px {FONT}">撤销</button>'
    sb(T,file,title,qh(T,'报价单',cat='文件'),body(T,fo(T,'报价单.md','工作 / 合同',True,tag='已处理'),fo(T,'报价单-定稿.pdf','工作 / 合同 / 2026',right='12月18日'),fo(T,'报价单-二期.pdf','工作 / 合同 / 2026',right='12月12日')),left=u,hint=False)
def s_first(T,file,title):
    c=lambda x:row(chk(T,1,x),t(x),gap=8)
    card=f'<div role="group" aria-label="选文件夹" style="height:156px;box-sizing:border-box;margin:4px 0 0;padding:14px;border-radius:9px;border:1px solid {T["sep"]};background:{T["win"]};display:flex;flex-direction:column;gap:12px">{t("选几个文件夹，就能按名称找文件",14,"",500)}{row(c("桌面"),c("文稿"),c("下载"),gap=22)}{t("会收录 Spotlight 里排除的位置。只记文件名，不记正文。开发缓存会自动略过。",12,T["t2"])}{SP}{row(btn("选其他…",T),SP,btn("不用",T),btn("开始",T,"p"))}</div>'
    sb(T,file,title,qh(T,'报价',cat='全部'),body(T,gh_(T,'应用'),fo(T,'报价助手','应用程序',True,ico=app(T,'价','#7A5A1E')),gh_(T,'文件'),(card,160)))
W_=lambda T,*b:t('没有结果',15,T['t2'])+f'<div style="display:flex;flex-direction:column;align-items:center;gap:2px">{t("查了：工作、个人",12,T["t2"])}{t("没查：隐藏文件夹、开发缓存",12,T["t2"])}</div>'+row(*b)
def mid(x,h=150,gap=16): return f'<div style="height:{h}px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:{gap}px">{x}</div>',h
def s_none(T,file,title): sb(T,file,title,qh(T,'报价单 -草稿',cat='全部'),mid(W_(T,btn('换个目录…',T,'p'),btn('看不查找的规则',T)),176),hint=False)
PAY=lambda T:(gh_(T,'文件'),fo(T,'付款方式.md','工作目录 / 说明',True,'12月20日'),fo(T,'付款方式-旧.md','工作目录 / 说明',right='8月3日'))
def s_busy(T,file,title): sb(T,file,title,qh(T,'付款方式','',spin(T,18,'正在查找')+bodybtn(T),cat='全部'),body(T,*PAY(T)),left=t('正在查正文',12))
def s_body(T,file,title):
    sb(T,file,title,qh(T,'付款方式','',bodybtn(T),cat='全部'),body(T,fo(T,'付款方式.md','工作目录 / 说明',True,'12月20日'),fo(T,'报价单-定稿.pdf','合同 / 2026',right='12月18日',tag='正文'),fo(T,'合作条款.docx','合同',right='11月2日',tag='正文')))
def s_fail(T,file,title): sb(T,file,title,qh(T,'付款方式','',bodybtn(T),cat='全部'),body(T,*PAY(T)[1:],nt(T,'warn','现在查不了正文，文件名仍可搜索',btn('重试',T)),nt(T,'base_disk','归档盘未连接',btn('搜索范围…',T))))
# ---- 动作层：宽 236，最高 262，多了就滚
def layer(T,x,h=0,off=0,full=0,s='',aria='动作'):
    bar=f'<div style="position:absolute;right:1px;top:{4+off*(h-8)//full}px;width:4px;height:{(h-8)*h//full}px;border-radius:3px;background:{T["t3"]};opacity:.55"></div>' if full else ''
    return f'<div role="menu" aria-label="{aria}" {"data-clip=1" if h else ""} style="{s or "position:relative"};width:236px;{f"height:{h}px;" if h else ""}box-sizing:border-box;overflow:hidden;border-radius:12px;background:{SOLID(T)};box-shadow:{T["shadow"]};color:{T["tx"]}"><div style="padding:6px;{f"margin-top:-{off}px" if off else ""}">{x}</div>{bar}</div>'
def acts(T,items): x=popm(T,items); return x[x.index('>')+1:-6]
def tall(items): return sum(28 if i else 11 for i in items)+12
def menu_(T,items,off=0,s=''): f=tall(items); return layer(T,acts(T,items),262,off,f,s) if f>262 else layer(T,acts(T,items),s=s)
MENU_AT='position:absolute;right:52px;bottom:87px'
def hot_(items,n): return [i and (*i,'hot') if i and i[1]==n else i for i in items]
APPACT=[('base_app','打开','⏎'),('base_finder','在访达中显示','⌘⏎'),('copy','复制路径','⌥⌘C'),('copy','复制名称',''),('folder','显示包内容',''),('base_info','显示简介',''),('base_tag','设置别名…',''),None,('eyeoff','隐藏',''),('power','退出','⇧⌘Q'),('x','强制退出…','','bad')]
FILEACT=[('doc','打开','⏎'),('base_eye','预览','空格'),('base_app','打开方式','⌘O ›'),('base_finder','在访达中显示','⌘⏎'),('base_term','在终端打开','⌥⌘T'),('base_info','显示简介','⌘I'),None,('copy','复制文件','⌘C'),('copy','复制路径','⌥⌘C'),('copy','复制名称',''),('base_share','分享…',''),None,('edit','改名…',''),('base_move','移动到…',''),('copy','复制到…',''),('base_trash','移到废纸篓','⌘⌫')]
def s_act(T,file,title): sb(T,file,title,qh(T,'lsz',cat='全部'),body(T,*LSZ(T),mn=MAXC),menu_(T,hot_(APPACT,'打开'),s=MENU_AT))
def s_fact(T,file,title):
    l=body(T,fo(T,'报价单-定稿.pdf','合同 / 2026',True),fo(T,'报价单-二期.pdf','合同 / 2026'),mn=MAXC)
    sb(T,file,title,qh(T,'报价单',cat='文件'),split(T,l,paper(T,('修改','12月18日'),('大小','1.2 MB'))),menu_(T,hot_(FILEACT,'预览'),s=MENU_AT))
def s_layer(T,file,title):
    top=lambda x,back=1:f'<div style="height:28px;padding:0 {4 if back else 10}px;display:flex;align-items:center;gap:5px">'+(f'<button aria-label="返回" style="flex:none;width:20px;height:24px;border:0;padding:0;background:transparent;color:{T["t2"]};display:flex;align-items:center;justify-content:center">{ic("base_left",13)}</button>' if back else '')+f'{t(x,12,T["t2"],500)}</div>'
    ask=lambda ti,x,*b:layer(T,top(ti,0)+f'<div style="padding:2px 10px 6px;display:flex;flex-direction:column;gap:12px">{x}{row(SP,*b)}</div>',aria=ti)
    sel=lambda a,b:f'<span style="background:{"#B4D5FE" if T is L else "#2B5C9E"}">{a}</span>{b}'
    find_=f'<div role="searchbox" aria-label="筛选动作" style="height:28px;padding:0 10px;display:flex;align-items:center;gap:9px">{ic("search",14,T["t2"])}{t("复制")}<span style="width:1.500px;height:15px;background:{T["acc"]};margin-left:-8px"></span></div><div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'
    a_=lambda ch,c,n,k='',hot=0:f'<div role="menuitem" style="height:28px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:9px;{"background:"+T["sel"]+";color:#fff" if hot else ""}">{app(T,ch,c,16)}{t(n)}{SP}{t(k,12,"#fff" if hot else T["t2"])}</div>'
    no=btn('取消',T); f_=tall(FILEACT)
    cells(T,file,title,[
     ('文件：滚到底',menu_(T,hot_(FILEACT,'移到废纸篓'),f_-262)),
     ('应用：滚到底',menu_(T,hot_(APPACT,'退出'),tall(APPACT)-262)),
     ('打字筛选',layer(T,find_+acts(T,hot_([i for i in FILEACT if i and '复制' in i[1]],'复制文件')))),
     ('打开方式',layer(T,top('打开方式')+a_('阅','#A33B3B','阅卷','默认',1)+a_('纸','#7B8087','纸上谈')+a_('览','#2C6AA0','览胜')+f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'+acts(T,[('more','选其他应用…','')]),aria='打开方式')),
     ('略过的文件夹',menu_(T,hot_([('folder','打开','⏎'),('right','进入','⌘↓')]+FILEACT[1:6]+[('plus','添加到搜索目录','')]+FILEACT[6:],'添加到搜索目录'))),
     ('改名',ask('改名',row(fld(T,sel('报价单-定稿','.pdf'),foc=True,aria='名称').replace('width:1.500px','width:0')),no,btn('改名',T,'p'))),
     ('改名：同名',ask('改名',col(row(fld(T,'报价单-二期.pdf',bad=True,aria='名称')),t('已有同名文件',12,T['bad']),gap=6),no,btn('改名',T,'p',s='opacity:.45'))),
     ('改名：换了后缀',ask('改名',t('后缀从 .pdf 改成 .txt？'),no,btn('改名',T,'p'))),
     ('强制退出',ask('强制退出',t('没保存的内容会丢失。'),no,btn('强制退出',T,'bad'))),
    ],5,1388,580)
# ---- 查找时的状态
def s_states(T,file,title):
    pn=lambda *a:PN(T,''.join(x if isinstance(x,str) else x[0] for x in a)); P=lambda v='',c='全部',*s:qh(T,v,path(T,*(s or HERE_)),cat=c)
    bad=lambda x,*b:pn(P(),mid(t(x,15,T['t2'])+row(*b),116)); up=btn('回上一级',T,'p')
    ft=lambda x,b='':PN(T,f'<div style="height:38px;padding:0 16px;display:flex;align-items:center;gap:8px;color:{T["t2"]}">{t(x,12)}{b}</div>')
    pl=lambda n,i='folder',hot=False:(ri(T,B26(ic(i,20)),n,'',tail(T,n,hot,into=1),hot),44)
    cells(T,file,title,[
     ('还在扫描',pn(qh(T,'报价',cat='文件'),body(T,fo(T,'报价单.md','工作 / 合同',True,'12月20日'),nt(T,'folder','已收录 12,400 项，还没扫完','')))),
     ('几个目录查不了',pn(qh(T,'报价',cat='文件'),body(T,fo(T,'报价单.md','工作 / 合同',True,'12月20日'),nt(T,'warn','3 个目录查不了',btn('搜索范围…',T))))),
     ('列出略过的',pn(qh(T,'build',cat='文件夹',one=True),body(T,fo(T,'build','工作目录 / 记账',True,tag='不查找',into=1),fo(T,'build','工作目录 / 官网',tag='不查找',into=1),fo(T,'build','工作目录 / 旧版',tag='不查找',into=1)))),
     ('没有结果，带着筛选',pn(qh(T,'报价单',chip(T,'','PDF'),cat='文件'),mid(W_(T,btn('清除筛选',T,'p'),btn('换个目录…',T),btn('看不查找的规则',T)),176))),
     ('应用没有结果',pn(qh(T,'记账',cat='应用'),mid(t('没有结果',15,T['t2'])+btn('添加应用文件夹…',T,'p'),116))),
     ('路径太长',pn(P('报价','全部','个人','…','合同'),body(T,fo(T,'报价单.md','',True,'12月20日')))),
     ('文件夹不在了',bad('文件夹不在了',up)),
     ('没有权限',bad('没有权限',up)),
     ('盘不在线',bad('磁盘未连接',up)),
     ('还在云端',bad('文件夹还在云端',btn('在访达中显示',T,'p'),btn('回上一级',T))),
     ('只看文件夹，没写字',pn(qh(T,'',cat='文件夹'),body(T,pl('个人','user',True),pl('桌面'),pl('文稿'),pl('下载'),pl('归档盘','base_disk'),pl('工作目录')))),
     ('只看文件，没打开过',pn(qh(T,'',cat='文件'),mid(t('输入文件名',15,T['t2']),116))),
     ('底栏左侧',col(ft('只列出前 2000 项'),ft('没找完'),ft('正在复制到「归档盘」',btn('取消',T,'plain',s='height:24px;font-size:12px')),gap=10)),
     ('做完以后',col(ft('已复制到「归档盘」，原件没能移走'),ft('放不回去，它还在废纸篓'),gap=10)),
    ],3,1180,1437)
# ==== 搜索设置
def sub(T,a,k,h=34): return f'<div style="min-height:{h}px;padding:0 14px 0 41px;display:flex;align-items:center;gap:10px">{t(a,13,T["t2"])}{SP}{k}</div>'
END='<div style="height:6px"></div>'
def cmp_(T,i,n,on): return line(ic(i,17,T['tx'] if on else T['t3']),t(n,13,T['tx'] if on else T['t2'],500),SP,sw(on,T,n,small=True))
def dirr(T,n,subt,*r,ico='folder'): return line(ic(ico,17,T['t2']),two(n,subt,T),SP,*r,ib(T,'more',f'「{n}」更多',16),h=50)
def add_label(T,x,aria,restore=False): # restore：与默认不同时，加号左边多一个「恢复默认…」
    b=lambda n,i:f'<button aria-label="{n}" style="flex:none;width:26px;height:22px;border:0;border-radius:6px;background:{T["ctl"]};color:{T["tx"]};display:flex;align-items:center;justify-content:center;padding:0">{ic(i,14)}</button>'
    return row(t(x,12,T['t2'],500),SP,b('恢复默认…','undo') if restore else '',b(aria,'plus'),s='padding:0 2px')
def lgroup(T,x,aria,*rows,restore=False): return col(add_label(T,x,aria,restore),group(T,*rows),gap=6)
EXC=lambda T,xs:f'<div style="padding:10px 14px;display:flex;flex-wrap:wrap;gap:8px">{"".join(chip(T,"",x) for x in xs)}</div>'
def often(T): return sub(T,'常用的在前',row(btn('清除',T),sw(1,T,'常用的在前',small=True),gap=10),36)
def set_modes(T): # 在组件卡之后、「目录」之前
    r=lambda n,on,sm='',right='':line(ic('base_drag',14,T['t2']),t(n),t(sm,12,T['t2']) if sm else '',SP,t(right,12,T['t2']) if right else '',sw(on,T,'开启'+n,small=True),h=44)
    return group(T,r('应用',1,right='打开时先看它'),r('文件',1,'含文件夹'),r('文件夹',0),r('命令',0),r('全部',0),label='搜索模式')
def set_search(T,file,title,ov=''):
    apps=cmp_(T,'base_app','应用',1)+sub(T,'应用文件夹',row(t('4 个',13,T['t2']),btn('管理…',T),gap=10),36)+sub(T,'别名',row(t('4 个',13,T['t2']),btn('管理…',T),gap=10),36)+often(T)+END
    files=cmp_(T,'doc','文件',1)+sub(T,'同时查正文',sw(0,T,'同时查正文',small=True),36)+often(T)+sub(T,'终端应用',pop(T,'终端',aria='终端应用'),36)+END
    dirs=lgroup(T,'目录','添加目录',dirr(T,'工作目录','21,400 / 36,900 项',prog(T,58,100,'正在重建'),ib(T,'base_pause','暂停重建')),dirr(T,'合同','1,286 项，0.4 MB',t('今天 9:20',12,T['t2'])),dirr(T,'归档盘','48,210 项，12 MB',wm(T,'磁盘未连接'),ico='base_disk'),restore=True)
    exc=lgroup(T,'不查找','添加排除项',EXC(T,['隐藏文件夹','.git','node_modules','.build','*.tmp','vendor']),line(two('开发缓存与构建产物','略过了 312 个文件夹',T),SP,btn('管理…',T),h=50),restore=True)
    setw(T,file,title,'搜索',h1('搜索')+SP+sw(1,T,'开启搜索'),group(T,apps,files)+set_modes(T)+dirs+exc,ov,h=1030,badge=('搜索',))
def caches(T,file,title):
    def r(n,k,on=1,sub_='',open_=''):
        head=line(f'<button aria-label="{n}的规则" aria-expanded="{str(bool(open_)).lower()}" style="flex:none;width:16px;height:28px;padding:0;border:0;background:transparent;color:{T["t2"]};display:flex;align-items:center">{ic("down" if open_ else "right",13)}</button>',two(n,sub_,T) if sub_ else t(n),SP,t(k,12,T['t2'],400,'font-variant-numeric:tabular-nums'),sw(on,T,n,small=True),h=50 if sub_ else 38)
        return head+(f'<div style="padding:0 14px 10px 40px;display:flex;flex-direction:column;gap:4px">{open_}</div>' if open_ else '')
    ru=t('target：旁边有 Cargo.toml，或里面有 .rustc_info.json',12,T['t2'])+t('~/.cargo/registry、~/.cargo/git、~/.rustup/toolchains',12,T['t2'])
    b=group(T,r('网页前端','148 个'),r('Python','36 个'),r('Rust','12 个',open_=ru),r('Go','',0,'你自己的规则也在挡它'),r('Java 与安卓','9 个'),r('苹果平台','71 个'),r('C 与 C++','6 个'),r('Flutter','8 个'),r('游戏引擎','2 个'),r('其他工具','20 个'))
    set_search(T,file,title,over(T,sheet_(T,'开发缓存与构建产物',b,[SP,btn('完成',T,'p')],460)))
def diradd(T,file,title,menu=False): # menu：「目录」那个菜单展开着。加过的目录不列
    c=lambda on,x:row(chk(T,on,x),t(x),gap=8,s='height:26px')
    lb=lambda x:t(x,13,T['t2'],400,'width:52px;flex:none')
    body=row(lb('目录'),pop(T,'工作目录 / 设计',356),gap=12)+row(lb('不查找'),col(c(1,'隐藏文件夹'),c(1,'.git、node_modules、.build'),c(1,'应用包内部'),row(fld(T,'目录名或 *.后缀',230,ghost=True,aria='排除项'),ib(T,'plus','添加排除项')),gap=2),gap=12,al='flex-start').replace('width:52px;flex:none','width:52px;flex:none;padding-top:4px')+t('「不查找」对所有目录生效。<br>会收录 Spotlight 里排除的位置。只记文件名，不记正文。<br>开发缓存会自动略过。',12,T['t2'])
    s=sheet_(T,'添加目录',col(body,gap=14),[SP,btn('取消',T),btn('添加并扫描',T,'p')],460)
    if menu: # 菜单盖在表单上，左缘与「目录」的弹出按钮对齐
        m=popm(T,[('',n,'') for n in('整个个人文件夹','iCloud 云盘','Dropbox','OneDrive-Personal','备份盘')]+[None,('','其他…','')],356,'position:absolute;left:84px;top:80px','目录')
        s=f'<div style="position:relative">{s}{m}</div>'
    set_search(T,file,title,over(T,s))
def diraddmenu(T,file,title): diradd(T,file,title,True)
def dirstates(T,file,title):
    d=lambda n,s_,*r,ico='folder':rr(T,ic(ico,17,T['t2']),two(n,s_,T),SP,*r,h=54)
    m=ib(T,'more','更多')
    mn=popm(T,[('retry','刷新',''),('base_finder','在访达中显示',''),('undo','重建…',''),None,('base_trash','移除…','','bad')],200)
    cells(T,file,title,[
     ('首次扫描',d('工作目录','21,400 项',spin(T),ib(T,'base_pause','暂停扫描'),m)),
     ('重建',d('工作目录','21,400 / 36,900 项',prog(T,58,80),ib(T,'base_pause','暂停重建'),m)),
     ('最新',d('合同','1,286 项，0.4 MB',t('今天 9:20',12,T['t2']),m)),
     ('手动暂停',d('工作目录','21,400 项，可能过期',btn('继续',T,'','base_play'),m)),
     ('系统暂缓',d('工作目录','21,400 项',t('录屏结束后继续',12,T['t2']),m)),
     ('无权访问',d('设计','结果已隐藏',wm(T,'无权访问'),btn('重新选择…',T))),
     ('磁盘离线',d('归档盘','48,210 项',wm(T,'磁盘未连接'),m,ico='base_disk')),
     ('读取失败',d('素材','8,020 项',wm(T,'有文件夹读不了','bad'),btn('重试',T))),
     ('重新连接后',d('归档盘','48,210 项',spin(T),t('正在核对改动',12,T['t2']),m,ico='base_disk')),
     ('刚开关过一组缓存规则',rr(T,two('开发缓存与构建产物','正在核对',T),SP,spin(T),btn('管理…',T),h=54)),
     ('更多',mn),
     ('移除',alert(T,APPICON(44,T),'移除「工作目录」？','删除它的索引，文件不受影响。「合同」单独添加过，继续保留。',[btn('取消',T),btn('移除',T,'bad')],w=345)),
     ('目录恢复默认',alert(T,APPICON(44,T),'目录恢复默认？','改为只查整个个人文件夹，会重新扫描。「工作目录」「合同」「归档盘」的索引会删除，文件不受影响。',[btn('取消',T),btn('恢复默认',T,'bad')],w=345)),
     ('「不查找」恢复默认',alert(T,APPICON(44,T),'「不查找」恢复默认？','去掉「*.tmp」「vendor」，加回「应用包内部」，打开全部开发缓存规则。',[btn('取消',T),btn('恢复默认',T,'bad')],w=345)),
    ],3,1180,800)
def alias(T,file,title):
    r=lambda ic_,n,s_,a,*e,foc=False:line(ic_,two(n,s_,T),SP,*e,fld(T,a,96,foc=foc,aria=n+'的别名'),ib(T,'x',f'清除「{n}」的别名',14),h=50)
    body=group(T,r(app(T,'流','#2F6F5E'),'流水账','应用程序','lsz'),r(app(T,'量','#6B4FA0'),'量时照','应用程序','sj',foc=True),r(app(T,'时','#8A4B2A'),'时间簿','应用程序','sj'),r(app(T,'纸','#7B8087'),'纸上谈','应用已移走','zst',btn('重新关联…',T)))
    body+=row(ic('warn',15,T['warn']),t('「时间簿」也用 sj，搜索时两个都会列出',12,T['tx']),gap=6)
    set_search(T,file,title,over(T,sheet_(T,'别名',body,[btn('添加应用…',T,'','plus'),SP,btn('完成',T,'p')],540)))
def appdirs(T,file,title):
    r=lambda n,s_,rm:line(ic('folder',17,T['t2']),two(n,s_,T),SP,ib(T,'minus',f'移除「{n}」',14) if rm else f'<span role="img" aria-label="固定，不能移除" style="width:28px;display:flex;justify-content:center">{ic("base_lock",14,T["t2"])}</span>',h=50)
    b=group(T,r('系统','62 个应用',0),r('应用程序','48 个应用',0),r('个人 / 应用程序','3 个应用',0),r('工作目录 / 工具','9 个应用',1))
    set_search(T,file,title,over(T,sheet_(T,'应用文件夹',b,[btn('添加…',T,'','plus'),btn('刷新',T,'','retry'),SP,btn('完成',T,'p')],460)))
# ==== 权限与数据
def data(T,file,title,ov=''):
    p=lambda i,n,u,x:line(ic(i,17),t(n),t(u,12,T['t2']),SP,x,h=42)
    pg=group(T,p('screen','录屏','截图、识字、录制',okm(T,'已允许')),p('win','辅助功能','窗口、语音输入',btn('去允许',T)),p('mic','麦克风','语音输入、录制',t('用到时询问',12,T['t2'])),p('base_wave','语音识别','语音输入',t('用到时询问',12,T['t2'])),label='权限')
    d=lambda i,n,u,z,b:line(ic(i,17),t(n),t(u,12,T['t2']),SP,t(z,12,T['t2'],400,'font-variant-numeric:tabular-nums'),b,h=44)
    dg=group(T,d('clip','剪贴板历史','128 条，6 条收藏','42 MB',btn('清除…',T,'bad')),d('folder','目录索引','70,896 项','18 MB',btn('清除…',T,'bad')),d('base_img','缩略图缓存','','9 MB',btn('清除',T,s='width:61px')),d('rec','没录完的视频','昨天 16:40，02:51','318 MB',btn('恢复…',T)),label='占用空间')
    setw(T,file,title,'权限与数据',h1('权限与数据'),pg+dg,ov)
def datadlg(T,file,title):
    a=alert(T,APPICON(44,T),'清除目录索引？','释放 18 MB。下次搜索要重新扫描 3 个目录，文件不受影响。',[btn('取消',T),btn('清除',T,'bad')])
    b=alert(T,APPICON(44,T),'重置「截图」的设置？','设置回到默认，它的窗口会关闭。快捷键不变。',[btn('取消',T),btn('重置',T,'bad')])
    d=alert(T,APPICON(44,T),'正在录屏','停止后才能截图。',[btn('取消',T),btn('回到录屏',T,'p')])
    e=alert(T,ic('warn',40,T['bad'],1.5),'空间不足','还差 240 MB，录制已停止并保留。',[btn('关闭',T),btn('换个位置…',T,'p')])
    f=alert(T,APPICON(44,T),'恢复没录完的视频？','昨天 16:40，可恢复 02:51。',[btn('删除',T,'bad'),btn('以后',T),btn('恢复',T,'p')])
    page(file,title,876,561,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(2,380px);gap:36px;align-items:start">{col(a,d,gap=36)}{col(b,e,f,gap=36)}</div>',BG(T))
# ==== 正在运行
def running(T,file,title,empty=False):
    r=lambda i,n,u,*b:line(ic(i,17),t(n),t(u,12,T['t2'],400,'font-variant-numeric:tabular-nums;white-space:nowrap'),SP,*b,h=44)
    dot=f'<span role="img" aria-label="录制中" style="width:9px;height:9px;border-radius:50%;background:{T["bad"]};flex:none;margin:0 4px"></span>'
    if empty: b=f'<div style="height:380px;display:flex;align-items:center;justify-content:center">{t("没有任务",14,T["t2"])}</div>'
    else: b=group(T,line(dot,t('录屏'),t('02:14',12,T['t2'],400,'font-variant-numeric:tabular-nums'),SP,btn('停止',T,'','stop')),r('folder','扫描「工作目录」','录屏结束后继续'),r('ocr','识字','3 / 8 段',spin(T),btn('取消',T)),label='进行中')+group(T,r('clip','记录剪贴板','复制时',btn('暂停',T,'','base_pause')),r('grid','拖动吸附','拖窗口时',btn('关闭',T)),r('folder','检查「合同」的改动','文件变化时',btn('暂停',T,'','base_pause')),label='一直开着')+group(T,r('pin','3 张贴图','1 张隐藏',btn('显示',T),btn('全部关闭…',T)),r('edit','登录报错.png','没有保存',btn('打开',T)),label='留着的内容')
    setw(T,file,title,'正在运行',h1('正在运行'),b,on=None if empty else ('搜索','截图','剪贴板','识字','翻译','录制','窗口'))
# ==== 通用
def gen2(T,file,title,blocked=False):
    log=line(t('登录时启动'),SP,*( [wm(T,'系统未允许'),btn('打开系统设置',T,'p')] if blocked else []),sw(1 if blocked else 0,T,'登录时启动'))
    def r(i,n,k,hot=False): return line(f'<span role="img" aria-label="拖动排序" style="color:{T["t3"]};display:flex">{ic("base_drag",16)}</span>',ic(i,17),t(n),SP,t(k,12,T['t2'],400,'letter-spacing:1px'),ib(T,'minus',f'取消固定「{n}」',14),h=40,s=f'background:{T["win"]};border-radius:9px;box-shadow:0 6px 18px rgba(0,0,0,.25),0 0 0 1px {T["sep"]};margin:0 -4px;transform:translateY(7px);position:relative' if hot else '')
    lst=group(T,*[r('search','搜索','⌃⌘J'),r('shot','区域截图','⌃⌘S')]+([r('ocr','截图识字',''),r('trans','文字翻译','')] if blocked else [r('trans','文字翻译','',True),r('ocr','截图识字','')]))
    lb=row(t('菜单栏常用项',12,T['t2'],500),SP,t('4 / 4',12,T['t2'],400,'font-variant-numeric:tabular-nums'),s='padding:0 2px')
    setw(T,file,title,'通用',h1('通用')+SP+t('0.1.0',12,T['t2']),group(T,log)+col(lb,lst,gap=6))
def genadd(T,file,title):
    r=lambda i,n,k:line(f'<span role="img" aria-label="拖动排序" style="color:{T["t3"]};display:flex">{ic("base_drag",16)}</span>',ic(i,17),t(n),SP,t(k,12,T['t2'],400,'letter-spacing:1px'),ib(T,'minus',f'取消固定「{n}」',14),h=40)
    lb=row(t('菜单栏常用项',12,T['t2'],500),SP,t('3 / 4',12,T['t2'],400,'font-variant-numeric:tabular-nums'),f'<button aria-label="添加常用项" aria-expanded="true" style="flex:none;width:26px;height:22px;border:0;border-radius:6px;background:{T["ctl2"]};color:{T["tx"]};display:flex;align-items:center;justify-content:center;padding:0">{ic("plus",14)}</button>',s='padding:0 2px',gap=10)
    m=popm(T,[('win','窗口截图',''),('screen','全屏截图',''),('ocr','截图识字','','hot'),('pin','从剪贴板钉住',''),('edit','编辑剪贴板图片','')],210,'position:absolute;right:24px;top:158px')
    setw(T,file,title,'通用',h1('通用')+SP+t('0.1.0',12,T['t2']),group(T,line(t('登录时启动'),SP,sw(0,T,'登录时启动')))+col(lb,group(T,r('search','搜索','⌃⌘J'),r('shot','区域截图','⌃⌘S'),r('trans','文字翻译','')),gap=6),m)
# ==== 左侧筛选
def winpane(T): # 与 WinSetNoPerm 同一页
    import f_win as w
    warn=f'<div style="background:{T["warnbg"]};border-radius:10px;min-height:48px;padding:6px 8px 6px 14px;box-sizing:border-box;display:flex;align-items:center;gap:10px">{ic("warn",18,T["warn"])}{t("移动窗口需要「辅助功能」权限",13,T["tx"],500)}{SP}{btn("去允许",T,"p")}</div>'
    return h1('窗口')+SP+sw(1,T,'开启窗口'),row(w.seg(T,w.TABS,'布局','窗口设置'),s='justify-content:center')+warn+w.layoutbody(T,False,0,False)
def filt(T,file,title):
    a,b=winpane(T); setw(T,file,title,'窗口',a,b,badge=('搜索','翻译','窗口'),only=('搜索','翻译','窗口'),flt='需要处理',on=('搜索','翻译','窗口'),h=650)
def filtmenu(T,file,title):
    m=popm(T,[('check','全部',''),('','已开启','6'),('','运行中','2'),('warn','需要处理','3','hot')],170,'position:absolute;left:158px;top:76px','筛选')
    a,b=winpane(T); setw(T,file,title,'窗口',a,b,m,badge=('搜索','翻译','窗口'),h=650,on=('搜索','截图','剪贴板','识字','翻译','窗口'))
def filtfind(T,file,title):
    # 按常用叫法找动作
    n=side2(T,'截图',q='钉图',only=('截图',))
    n=n.replace('</nav>',f'<button style="border:0;background:transparent;color:{T["tx"]};font:400 13px {FONT};height:28px;padding:0 10px 0 36px;text-align:left;white-space:nowrap">贴图</button><button style="border:0;background:transparent;color:{T["tx"]};font:400 13px {FONT};height:28px;padding:0 10px 0 36px;text-align:left;white-space:nowrap">从剪贴板钉住</button></nav>')
    add=lambda n:f'<button aria-label="为「{n}」设置快捷键" style="flex:none;height:22px;width:34px;border-radius:6px;border:1px dashed {T["t3"]};background:transparent;color:{T["t2"]};display:inline-flex;align-items:center;justify-content:center;padding:0">{ic("plus",13)}</button>'
    hit=f'<div style="border-radius:10px;box-shadow:inset 0 0 0 2px {T["acc"]}">{cmp_(T,"pin","贴图",1)}{sub(T,"从剪贴板钉住",add("从剪贴板钉住"))}{END}</div>'
    b=group(T,cmp_(T,'shot','截图',1)+sub(T,'区域截图',cap('⌃⌘S',T))+sub(T,'窗口截图',add('窗口截图'))+sub(T,'全屏截图',add('全屏截图'))+END,cmp_(T,'edit','编辑',1)+sub(T,'编辑剪贴板图片',add('编辑剪贴板图片'))+END,hit,cmp_(T,'long','长截图',0))
    page(file,title,900,640,window(T,n+pane(T,h1('截图')+SP+sw(1,T,'开启截图'),b),820,560,40,40),BG(T))
# ==== 菜单
def mbar(T): return f'<div style="position:absolute;left:0;right:0;top:0;height:30px;background:{T["glass"]};display:flex;align-items:center;justify-content:flex-end;gap:18px;padding:0 18px;color:{T["tx"]}"><span style="width:30px;height:24px;border-radius:6px;background:{T["ctl2"]};display:flex;align-items:center;justify-content:center">{lib.MARK(17,T["tx"])}</span>{ic("search",15)}{t("9:41",13)}</div>'
MB=lambda T:'#7F95A8' if T is L else '#26313B'
def menuall(T,file,title):
    a=popm(T,[('search','搜索','⌃⌘J'),('shot','区域截图','⌃⌘S'),('ocr','截图识字',''),('trans','文字翻译',''),None,('more','全部工具','›','hot'),('gear','设置…',''),('power','退出','')],258,'position:absolute;right:74px;top:36px','菜单')
    b=popm(T,[('search','搜索','⌃⌘J'),('clip','剪贴板历史',''),None,('shot','区域截图','⌃⌘S'),('win','窗口截图',''),('screen','全屏截图',''),('long','长截图',''),('timer','3 秒后区域截图',''),('timer','5 秒后区域截图',''),None,('edit','编辑剪贴板图片',''),('folder','打开图片编辑…',''),('pin','从剪贴板钉住',''),('eyeoff','隐藏全部贴图',''),('key','用键盘操作贴图',''),None,('ocr','截图识字',''),('copy','框选取字并复制',''),('clip','识别剪贴板图片',''),('trans','文字翻译',''),('trans','截图翻译',''),('mic','听写',''),None,('rec','录屏',''),('base_img','录动图',''),('grid','窗口布局','›'),None,('base_tog','管理功能…','')],240,'position:absolute;right:334px;top:158px','全部工具')
    page(file,title,620,901,mbar(T)+a+b,MB(T))
def menus2(T,file,title):
    ls=mstat(T,'rec','录屏','02:14',('base_pause','暂停录屏'),('stop','停止录屏'))+hr_(T).replace('6px 12px','5px 10px')+mstat(T,'clip','剪贴板历史','正在记录',('base_pause','暂停记录'))+hr_(T).replace('6px 12px','5px 10px')+mact(T,'eyeoff','显示隐藏的贴图','3')
    x=popm(T,[None,('search','搜索','⌃⌘J'),('shot','区域截图','⌃⌘S','dis'),('ocr','截图识字','','dis'),('trans','文字翻译',''),None,('more','全部工具','›'),('gear','设置…',''),('power','退出','')],270).replace('color:'+T['tx']+';">','color:'+T['tx']+';">'+ls,1)
    y=popm(T,[('search','搜索',''),('base_tog','管理功能…',''),None,('gear','设置…',''),('power','退出','')],230)
    z=popm(T,[('warn','恢复模式','','dis'),None,('retry','正常启动',''),('gear','设置…',''),('power','退出','')],230)
    cells(T,file,title,[('有任务在进行',x),('全部功能关闭',y),('恢复模式',z)],3,960,540)
# ==== 首次打开
CO=[('search','搜索',[('应用',1),('文件',1)]),('shot','截图',[('截图',1),('编辑',1),('贴图',1),('长截图',0)]),('clip','剪贴板',[('历史',0)]),('ocr','识字',[('识字',1)]),('trans','翻译',[('系统翻译',1),('模型翻译',0),('翻译接口',0)]),('mic','语音输入',[('听写',0)]),('rec','录制',[('视频',0),('动图',0)]),('grid','窗口',[('窗口布局',0)])]
def fhead(T,cur):
    seg=''.join(f'<button aria-pressed="{str(n==cur).lower()}" style="flex:1 1 0;height:28px;border:0;border-radius:6px;font:{500 if n==cur else 400} 13px {FONT};color:{T["tx"]};background:{T["win"] if n==cur else "transparent"};{"box-shadow:0 1px 3px rgba(0,0,0,.18)" if n==cur else ""}">{n}</button>' for n in ['推荐','只用搜索','截图与标注','自选'])
    where=f'<div role="img" aria-label="图标在菜单栏右侧" style="height:30px;border-radius:8px;background:{T["ctl"]};display:flex;align-items:center;justify-content:flex-end;gap:14px;padding:0 12px;color:{T["t2"]};width:190px;box-sizing:border-box"><span style="width:26px;height:22px;border-radius:6px;background:{BR};display:flex;align-items:center;justify-content:center">{lib.MARK(16,INK)}</span>{ic("search",14)}{t("9:41",12)}</div>'
    return row(APPICON(48,T),h1(NAME),SP,where,gap=14),f'<div role="group" aria-label="用途" style="display:flex;gap:2px;padding:3px;border-radius:9px;background:{T["ctl"]}">{seg}</div>'
def fk(T,n,c,on=1): return line(t(n,13,T['tx'] if on else T['t2']),SP,cap(c,T),sw(on,T,f'开启 {c}',small=True),h=42)
START=lambda T:row(SP,btn('开始',T,'p',s='height:34px;padding:0 26px;font-size:14px'))
def firstc(T,file,title,ov='',his=0):
    a,b=fhead(T,'自选')
    def r(i,n,cs):
        one=len(cs)==1; on=any(o for _,o in cs)
        cb=''.join(f'<span style="display:inline-flex;align-items:center;gap:7px;white-space:nowrap">{chk(T,o,n+"："+c)}{t(c,13,T["tx"] if o else T["t2"])}</span>' for c,o in cs)
        return line(ic(i,17,T['tx'] if on else T['t3']),t(n,13,T['tx'] if on else T['t2'],500,'width:62px;flex:none'),f'<div style="display:flex;gap:18px">{cb}</div>',h=38)
    inner=col(a,col(b,group(T,*[r(i,n,[('历史',1)] if his and n=='剪贴板' else c) for i,n,c in CO]),gap=12),group(T,fk(T,'搜索','⌃⌘J'),fk(T,'区域截图','⌃⌘S')),START(T),gap=20,s='padding:28px;width:100%;box-sizing:border-box')
    page(file,title,600,730,window(T,inner+ov,520,642,40,44),BG(T))
def firstp(T,file,title,cur,on,ks):
    a,b=fhead(T,cur)
    tile=lambda i,n:f'<button aria-pressed="{str(n in on).lower()}" style="height:74px;border-radius:10px;font:400 12px {FONT};display:flex;flex-direction:column;align-items:center;justify-content:center;gap:7px;{"border:2px solid "+T["acc"]+";background:"+T["win"]+";color:"+T["tx"] if n in on else "border:1px solid "+T["sep"]+";background:"+T["card"]+";color:"+T["t2"]}">{ic(i,21)}{n}</button>'
    g=f'<div style="display:grid;grid-template-columns:repeat(4,1fr);gap:8px">{"".join(tile(i,n) for i,n,_ in F)}</div>'
    inner=col(a,col(b,g,gap=12),group(T,*[fk(T,*k) for k in ks]),START(T),gap=20,s='padding:28px;width:100%;box-sizing:border-box')
    h=442+42*(len(ks)-1); page(file,title,600,h+90,window(T,inner,520,h,40,44),BG(T))
def firsth(T,file,title):
    import f_clip; firstc(T,file,title,over(T,f_clip.firstask(T)),1) # 与 ClipFirst 同一个确认窗
# ==== 关闭时有未保存
def thumb2(T): return '<span role="img" aria-label="缩略图" style="flex:none;width:56px;height:36px;border-radius:5px;background:#fff;box-shadow:0 0 0 1px rgba(0,0,0,.18);box-sizing:border-box;padding:7px;display:flex;flex-direction:column;gap:4px">'+''.join(f'<span style="height:3px;width:{x}%;background:#AEB4BB"></span>' for x in (90,62,78,40))+'</span>'
def stopun(T,file,title):
    it=lambda th,n,s_,*b:line(th,two(n,s_,T),SP,*b,h=58)
    l=group(T,it(thumb(56,36,.11),'登录报错.png','编辑中',btn('放弃',T,'bad'),btn('保存…',T)),it(thumb2(T),'贴图 2','磁盘已满，没有保存',btn('放弃',T,'bad'),btn('换个位置…',T)).replace(f'color:{T["t2"]};font-weight:400;">磁盘已满',f'color:{T["bad"]};font-weight:500;">磁盘已满'),it(thumb2(T),'贴图 3','桌面 / 贴图 3.png',okm(T,'已保存')),it(f'<span style="opacity:.45;display:flex">{thumb2(T)}</span>',f'<span style="color:{T["t2"]}">贴图 4</span>','已标记放弃',btn('撤销',T,'','undo')))
    s=sheet_(T,'关闭截图前，处理 2 项未保存内容',l,[btn('全部放弃',T,'bad'),btn('全部保存…',T),SP,btn('取消',T),btn('关闭截图',T,'p',s='opacity:.45')],520)
    comp=lambda i,n,on:cmp_(T,i,n,on)
    setw(T,file,title,'截图',h1('截图')+SP+sw(1,T,'开启截图'),group(T,comp('shot','截图',1),comp('edit','编辑',1),comp('pin','贴图',1),comp('long','长截图',0)),over(T,s))
# ==== 恢复模式
def recov(T,file,title):
    ban=f'<div role="status" style="background:{T["warnbg"]};border-radius:10px;min-height:48px;padding:0 8px 0 14px;display:flex;align-items:center;gap:10px">{ic("warn",18,T["warn"])}{t("恢复模式，功能都没有运行",13,T["tx"],500)}{SP}{btn("正常启动",T,"p")}</div>'
    err={'截图':('上次启动时出错',),'翻译':('设置读不出来',)}
    r=lambda i,n,o:line(ic(i,17,T['tx'] if o else T['t3']),t(n,13,T['tx'] if o else T['t2'],500),*( [wm(T,err[n][0],'bad')] if n in err else []),SP,*( [btn('重置…',T)] if n=='翻译' else []),sw(o,T,n,small=True),h=42)
    setw(T,file,title,'功能',h1('功能'),ban+group(T,*[r(i,n,o) for i,n,o in F]),badge=('截图','翻译'),feat=True)
# ==== 快捷键
def addk(T,n): return f'<button aria-label="为「{n}」录入快捷键" style="flex:none;height:22px;width:34px;border-radius:6px;border:1px dashed {T["t3"]};background:transparent;color:{T["t2"]};display:inline-flex;align-items:center;justify-content:center;padding:0">{ic("plus",13)}</button>'
def kr(T,i,n,*c): return line(ic(i,16,T['t2']),t(n),SP,*c,h=38)
def kpage(T,file,title,body,ov='',h=560,on=('搜索','截图','剪贴板','识字','翻译')):
    f=f'<div role="searchbox" style="width:190px;height:28px;box-sizing:border-box;border-radius:7px;background:{T["ctl"]};display:flex;align-items:center;gap:7px;padding:0 9px;color:{T["t2"]}">{ic("search",14)}{t("动作或按键",13)}</div>'
    setw(T,file,title,'快捷键',h1('快捷键')+SP+f+ib(T,'more','更多'),body,ov,h=h,on=on)
def kconf(T,file,title):
    rec=lambda k,c:f'<span style="flex:none;height:26px;padding:0 9px;border-radius:7px;border:2px solid {T[c]};display:inline-flex;align-items:center;font-size:12px;letter-spacing:1px;box-sizing:border-box">{k}</span>'
    b=group(T,kr(T,'search','搜索',cap('⌃⌘J',T)),kr(T,'clip','剪贴板历史',wm(T,'已被占用'),cap('⌃⌘V',T)),label='查找')
    b+=group(T,kr(T,'shot','区域截图',cap('⌃⌘S',T)),kr(T,'win','窗口截图',wm(T,'「区域截图」在用','bad'),rec('⌃⌘S','bad')),kr(T,'screen','全屏截图',addk(T,'全屏截图')),kr(T,'pin','从剪贴板钉住',addk(T,'从剪贴板钉住')),label='图片')
    b+=group(T,kr(T,'ocr','截图识字',addk(T,'截图识字')),kr(T,'trans','截图翻译',t('翻译未开启',12,T['t2']),btn('去开启',T,s='height:24px;font-size:12px;padding:0 9px'),f'<span style="opacity:.55;display:flex">{cap("⌃⌘T",T)}</span>'),label='语言')
    kpage(T,file,title,b,on=('搜索','截图','剪贴板','识字'))
KB=lambda T,a='⌃⌘J',b='⌃⌘S',c='⇧⌘2':group(T,kr(T,'search','搜索',cap(a,T)),kr(T,'clip','剪贴板历史',cap('⌥⌘V',T)),label='查找')+group(T,kr(T,'shot','区域截图',cap(b,T)),kr(T,'win','窗口截图',cap(c,T)),kr(T,'screen','全屏截图',addk(T,'全屏截图')),kr(T,'timer','3 秒后区域截图',addk(T,'3 秒后区域截图')),kr(T,'pin','从剪贴板钉住',addk(T,'从剪贴板钉住')),kr(T,'eyeoff','隐藏全部贴图',addk(T,'隐藏全部贴图')),label='图片')
def kmore(T,file,title):
    m=popm(T,[('key','固定按键',''),None,('undo','恢复一项功能的默认','›'),('undo','全部恢复默认…','','hot')],210,'position:absolute;right:24px;top:48px','更多')
    kpage(T,file,title,KB(T),m)
def kreset(T,file,title):
    r=lambda n,a,z,ok=1:line(t(n,13,'',400,'width:96px;flex:none'),f'<span style="width:72px;flex:none;display:flex">{cap(a,T)}</span>',ic('right',14,T['t2']),cap(z,T) if z else t('清除',12,T['t2']),SP,*( [] if ok else [wm(T,'被占用，保留原键')]),h=42)
    s=sheet_(T,'恢复默认快捷键',group(T,r('搜索','⌥空格','⌃⌘J'),r('区域截图','⇧⌘2','⌃⌘S',0),r('窗口截图','⇧⌘3','')),[SP,btn('取消',T),btn('恢复 2 项',T,'p')],500)
    kpage(T,file,title,KB(T,'⌥空格','⇧⌘2','⇧⌘3'),over(T,s))
def kfixed(T,file,title):
    r=lambda n,*k:line(t(n),SP,*[cap(x,T) for x in k],h=34)
    g=lambda n,*a:group(T,*a,label=n)
    a=g('搜索',r('选择','↑','↓'),r('执行','⏎'),r('更多动作','⌘K'),r('返回','Esc'))+g('贴图',r('关闭','⌘W'),r('复制','⌘C'))
    b=g('截图选区',r('复制','⏎'),r('保存','⌘S'),r('从中央开始','空格'),r('换屏','Tab'),r('移动 1 像素','↑','↓','←','→'),r('取消','Esc'))+g('编辑',r('撤销','⌘Z'),r('重做','⇧⌘Z'),r('复制','⌘C'),r('保存','⌘S'))
    back=f'<button aria-label="返回快捷键" style="border:0;background:transparent;color:{T["tx"]};padding:4px;margin-left:-8px;display:flex;transform:scaleX(-1)">{ic("right",20)}</button>'
    setw(T,file,title,'快捷键',back+h1('固定按键'),f'<div style="display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:20px;align-items:start">{col(a,gap=18)}{col(b,gap=18)}</div>')
def krec(T,file,title):
    rec=lambda x,c='acc':f'<span style="flex:none;height:26px;padding:0 10px;border-radius:7px;border:2px solid {T[c]};display:inline-flex;align-items:center;gap:10px;font-size:12px;box-sizing:border-box;white-space:nowrap">{x}</span>'
    r=lambda n,*x:rr(T,ic('trans' if n=='截图翻译' else 'win',16,T['t2']),t(n,13,'',400,'white-space:nowrap'),SP,*x)
    bt=lambda x,k='':btn(x,T,k,s='height:24px;font-size:12px;padding:0 9px')
    cells(T,file,title,[
     ('没有设置',r('窗口截图',addk(T,'窗口截图'))),
     ('录入中',r('窗口截图',rec(f'按下组合键 <span style="color:{T["t2"]}">Esc 取消</span>'))),
     ('少了修饰键',r('窗口截图',wm(T,'要带 ⌃、⌥ 或 ⌘','bad'),rec('S','bad'))),
     ('自己的动作在用',r('窗口截图',wm(T,'「区域截图」在用','bad'),rec('⌃⌘S','bad'))),
     ('录入的键用不了',r('窗口截图',wm(T,'组合键不可用','bad'),rec('⌘空格','bad'))),
     ('重新打开后被占用',r('窗口截图',wm(T,'已被占用'),cap('⇧⌘2',T))),
     ('功能关闭',r('截图翻译',t('翻译未开启',12,T['t2']),bt('去开启'))),
     ('按按键查找',rr(T,ic('search',15,T['t2']),t('⌃⌘S',13,'',400,'letter-spacing:1px'),ic('right',14,T['t2']),t('区域截图'))),
     ('点已有的快捷键',popm(T,[('edit','重新录入',''),('undo','恢复默认',''),None,('x','清除','')],170)),
    ],3,1180,430)
# ==== 功能状态
def plgstates(T,file,title):
    nm=lambda i,n,off=0:ic(i,17,T['t3'] if off else T['tx'])+t(n,13,T['t2'] if off else T['tx'],500,'white-space:nowrap')
    s=lambda on,n,b=False:sw(on,T,n,b,True)
    cells(T,file,title,[
     ('待命',rr(T,nm('ocr','识字'),SP,s(1,'识字'))),
     ('运行中',rr(T,nm('ocr','识字'),SP,spin(T),t('3 / 8 段',12,T['t2']),s(1,'识字'))),
     ('暂停',rr(T,nm('clip','剪贴板'),SP,ic('base_pause',14,T['t2']),t('已暂停',12,T['t2']),btn('继续',T),s(1,'剪贴板'))),
     ('要先配置',rr(T,nm('trans','翻译接口'),SP,btn('添加服务…',T,'p'),s(1,'翻译接口'))),
     ('正在停止',rr(T,nm('ocr','识字'),SP,t('正在停止',12,T['t2']),spin(T),s(0,'识字',True))),
     ('没有停干净',rr(T,nm('rec','录制'),wm(T,'麦克风没有释放','bad'),SP,btn('重试',T))),
     ('版本不兼容',rr(T,nm('shot','截图'),wm(T,'设置来自新版本','bad'),SP,btn('重置…',T))),
     ('功能冲突',rr(T,nm('grid','窗口'),wm(T,'重复登记，已关闭','bad'),SP,btn('诊断信息…',T))),
     ('资源紧张',rr(T,nm('folder','目录扫描'),SP,ic('base_pause',14,T['t2']),t('内存紧张，稍后继续',12,T['t2']))),
     ('搭配的功能',rr(T,nm('trans','截图翻译',1),SP,t('需要识字',12,T['t2']),btn('去开启',T))),
     ('关闭但有数据',rr(T,nm('clip','剪贴板',1),SP,t('留有 128 条',12,T['t2']),btn('清除…',T,'bad'),s(0,'剪贴板'))),
     ('权限被收回',rr(T,nm('shot','截图'),SP,wm(T,'录屏权限已关闭'),btn('去允许',T,'p'))),
    ],3,1180,470)
def quitd(T,file,title):
    a=alert(T,APPICON(44,T),'退出前保存？','1 张编辑中的图片、2 张贴图没有保存。',[btn('不保存',T,'bad'),btn('取消',T),btn('逐项保存…',T,'p')])
    b=alert(T,APPICON(44,T),'停止录屏并退出？','已录 02:14。',[btn('取消',T),btn('停止并保存…',T,'p')])
    page(file,title,876,216,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(2,380px);gap:36px;align-items:start">{a}{b}</div>',BG(T))
f=lambda fn,T,file,title,*a:(lambda:fn(T,file,title,*a))
ROWS=[
[f(s_empty,L,'BaseSearchEmpty','搜索'),f(s_all,L,'BaseSearchAll','搜索 · 全部'),f(s_files,L,'BaseSearchFiles','搜索 · 只看文件'),f(s_nums,L,'BaseSearchNumbers','搜索 · 按住 ⌘')],
[f(s_app,L,'BaseSearchApp','搜索应用'),f(s_browse,L,'BaseSearchBrowse','搜索 · 浏览'),f(s_bfind,L,'BaseSearchBrowseFind','搜索 · 在文件夹里找'),f(s_skip,L,'BaseSearchSkipped','搜索 · 略过的缓存文件夹')],
[f(s_act,L,'BaseSearchActions','应用的更多动作'),f(s_fact,L,'BaseSearchFileActions','文件的更多动作'),f(s_undo,L,'BaseSearchUndo','搜索 · 做完后撤销'),f(s_first,L,'BaseSearchFirst','搜索 · 首次选目录')],
[f(s_layer,L,'BaseSearchActionStates','动作层的状态')],
[f(s_drop,L,'BaseDrop','拖入图片'),f(s_body,L,'BaseSearchBody','搜索正文'),f(s_serv,L,'BaseServicesMenu','选中文字的服务菜单')],
[f(s_busy,L,'BaseSearchBusy','搜索 · 正在查找'),f(s_none,L,'BaseSearchNone','搜索 · 没有结果'),f(s_fail,L,'BaseSearchFail','搜索 · 一处来源失败')],
[f(s_states,L,'BaseSearchStates','查找时的状态')],
[f(s_dropst,L,'BaseDropStates','搜索面板的状态')],
[f(set_search,L,'BaseSettingsSearch','设置 · 搜索'),f(diradd,L,'BaseFolderAdd','添加目录'),f(diraddmenu,L,'BaseFolderAddMenu','添加目录 · 菜单展开'),f(alias,L,'BaseAlias','别名'),f(appdirs,L,'BaseAppFolders','应用文件夹'),f(caches,L,'BaseSettingsCaches','开发缓存与构建产物')],
[f(dirstates,L,'BaseFolderStates','目录的状态')],
[f(data,L,'BaseData','设置 · 权限与数据'),f(running,L,'BaseRunning','设置 · 正在运行'),f(running,L,'BaseRunningEmpty','正在运行 · 空',True)],
[f(gen2,L,'BaseGeneral','设置 · 通用'),f(genadd,L,'BaseGeneralAdd','添加菜单栏常用项'),f(gen2,L,'BaseGeneralBlocked','登录时启动被拦下',True)],
[f(filt,L,'BaseFilter','只看需要处理的'),f(filtmenu,L,'BaseFilterMenu','筛选功能'),f(filtfind,L,'BaseFilterFind','查找功能')],
[f(kconf,L,'BaseKeysConflict','快捷键 · 冲突'),f(kmore,L,'BaseKeysMore','快捷键 · 更多'),f(kreset,L,'BaseKeysReset','恢复默认快捷键'),f(kfixed,L,'BaseKeysFixed','固定按键')],
[f(krec,L,'BaseKeysStates','快捷键的状态')],
[f(menuall,L,'BaseMenuAll','全部工具'),f(menus2,L,'BaseMenuStates','菜单的状态')],
[f(firstc,L,'BaseFirstCustom','首次打开 · 自选'),f(firsth,L,'BaseFirstHistory','首次打开 · 确认剪贴板历史'),f(firstp,L,'BaseFirstSearch','首次打开 · 只用搜索','只用搜索',('搜索',),[('搜索','⌃⌘J')]),f(firstp,L,'BaseFirstShot','首次打开 · 截图与标注','截图与标注',('截图',),[('区域截图','⌃⌘S')])],
[f(stopun,L,'BaseStopUnsaved','关闭功能前保存'),f(recov,L,'BaseRecovery','恢复模式'),f(quitd,L,'BaseQuit','退出')],
[f(datadlg,L,'BaseDialogs','清除、重置与中断'),f(plgstates,L,'BasePluginStates','功能的状态')],
[f(s_empty,D,'BaseSearchEmptyDark','搜索'),f(s_all,D,'BaseSearchAllDark','搜索 · 全部'),f(s_browse,D,'BaseSearchBrowseDark','搜索 · 浏览'),f(s_bfind,D,'BaseSearchBrowseFindDark','搜索 · 在文件夹里找')],
[f(s_act,D,'BaseSearchActionsDark','应用的更多动作'),f(s_fact,D,'BaseSearchFileActionsDark','文件的更多动作'),f(s_drop,D,'BaseDropDark','拖入图片')],
[f(s_layer,D,'BaseSearchActionStatesDark','动作层的状态')],
[f(set_search,D,'BaseSettingsSearchDark','设置 · 搜索')],
[f(data,D,'BaseDataDark','设置 · 权限与数据'),f(running,D,'BaseRunningDark','设置 · 正在运行'),f(filt,D,'BaseFilterDark','只看需要处理的')],
[f(kconf,D,'BaseKeysConflictDark','快捷键 · 冲突'),f(menuall,D,'BaseMenuAllDark','全部工具'),f(firstc,D,'BaseFirstCustomDark','首次打开 · 自选')],
[f(stopun,D,'BaseStopUnsavedDark','关闭功能前保存'),f(recov,D,'BaseRecoveryDark','恢复模式')],
]
