from lib import *; import lib, brand
lib.MARK=brand.MARK; NAME=brand.NAME
F=[('search','搜索',1),('shot','截图',1),('clip','剪贴板',0),('ocr','识字',1),('trans','翻译',1),('mic','语音输入',0),('rec','录制',0),('grid','窗口',0)]
def window(T,inner,w,h,x=0,y=0,title=''):
    return f'<div style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;border-radius:14px;overflow:hidden;background:{T["win"]};color:{T["tx"]};box-shadow:{T["shadow"]};display:flex">{inner}</div>'
def side(T,cur,badge=()):
    def it(i,n,on=1,dot=''):
        c=n==cur
        a=f'background:{T["sel"]};color:#fff' if c else f'color:{T["tx"] if on else T["t3"]}'
        b=f'<span role="img" aria-label="需要处理" style="margin-left:auto;width:8px;height:8px;border-radius:50%;background:{"#fff" if c else T["warn"]}"></span>' if n in badge else ''
        return f'<button style="border:0;background:transparent;font:400 13px {FONT};height:30px;padding:0 10px;border-radius:7px;display:flex;align-items:center;gap:9px;text-align:left;{a}">{ic(i,17)}<span>{n}</span>{b}</button>'
    f=f'<div style="height:28px;border-radius:7px;background:{T["ctl"]};display:flex;align-items:center;gap:7px;padding:0 9px;margin:0 0 8px;color:{T["t2"]}">{ic("search",14)}{t("查找",13)}{SP}<button aria-label="筛选：已开启、运行中、需处理" style="border:0;background:transparent;color:{T["t2"]};padding:2px;display:flex">{ic("filter",14)}</button></div>'
    return f'<nav aria-label="设置" style="width:184px;flex:none;box-sizing:border-box;background:{T["side"]};border-right:1px solid {T["sep"]};padding:16px 12px;display:flex;flex-direction:column;gap:2px"><div style="padding:0 6px 14px">{lights(T)}</div>{f}{it("gear","通用")}{it("key","快捷键")}<div style="height:1px;background:{T["sep"]};margin:8px 8px"></div>{"".join(it(i,n,o) for i,n,o in F)}</nav>'
def pane(T,head,body): return f'<main style="flex:1 1 0;min-width:0;display:flex;flex-direction:column"><div style="height:60px;box-sizing:border-box;padding:0 24px;display:flex;align-items:center;gap:12px;flex:none">{head}</div><div style="padding:4px 24px 24px;display:flex;flex-direction:column;gap:18px">{body}</div></main>'
def group(T,*rows,label=''):
    b=f'<div style="height:1px;background:{T["sep"]};margin:0 14px"></div>'.join(rows)
    l=t(label,12,T['t2'],500,'padding:0 2px') if label else ''
    return f'<section style="display:flex;flex-direction:column;gap:6px">{l}<div style="background:{T["card"]};border-radius:10px">{b}</div></section>'
def line(*a,h=44,s=''): return f'<div style="min-height:{h}px;box-sizing:border-box;padding:6px 14px;display:flex;align-items:center;gap:10px;{s}">{"".join(a)}</div>'
def h1(x): return f'<h1 style="margin:0;font-size:20px;font-weight:600;line-height:1.3">{x}</h1>'

# ---- 菜单栏的活动状态：录制和听写同一种画法
def recicon(T,time,label,paused=False,opened=False):
    """菜单栏图标变红点，后面跟时长；暂停时点变回原色，加暂停符号。"""
    p='<svg aria-hidden="true" width="9" height="12" viewBox="0 0 9 12" style="flex:none"><path d="M2 1.500v9M7 1.500v9" stroke="currentColor" stroke-width="2.400" stroke-linecap="round"/></svg>' if paused else ''
    return f'<span role="img" aria-label="{label} {time}" style="flex:none;height:24px;padding:0 7px;border-radius:6px;{"background:"+T["ctl2"]+";" if opened else ""}display:flex;align-items:center;gap:6px">{lib.MARK(17,T["tx"],None if paused else "#E5352B" if T is L else "#FF6A5E")}{p}<span style="font-size:13px;font-variant-numeric:tabular-nums">{time}</span></span>'
def mact(T,i,n,num=''):
    """菜单里的一行：整行可点，num 是右侧数字徽章。"""
    b=f'<span style="flex:none;min-width:18px;height:18px;padding:0 6px;box-sizing:border-box;border-radius:9px;background:{T["ctl2"]};display:inline-flex;align-items:center;justify-content:center;font-size:12px;font-variant-numeric:tabular-nums">{num}</span>' if num else ''
    return f'<div role="menuitem" style="height:28px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:9px;color:{T["tx"]}">{ic(i,16)}{t(n,13,"",400,"white-space:nowrap")}{SP}{b}</div>'
def mstat(T,i,n,v,*ops):
    """状态行（不可点）加它的操作行。"""
    return f'<div role="menuitem" aria-disabled="true" style="height:28px;padding:0 10px;display:flex;align-items:center;gap:9px;color:{T["t2"]}">{ic(i,16)}{t(n,13,"",400,"white-space:nowrap")}{t(v,13,"",400,"font-variant-numeric:tabular-nums;white-space:nowrap")}</div>'+''.join(mact(T,*o) for o in ops)
# ---- 设置：截图
def plugin(T,file,title,warn=False):
    def comp(i,n,on,keys):
        r=[line(ic(i,17,T['tx'] if on else T['t3']),t(n,13,T['tx'] if on else T['t2'],500),SP,sw(on,T,n,small=True))]
        return r[0]+''.join(f'<div style="height:34px;padding:0 14px 0 41px;display:flex;align-items:center;gap:10px">{t(a,13,T["t2"])}{SP}{k}</div>' for a,k in keys)+('<div style="height:6px"></div>' if keys else '')
    add=lambda n:f'<button aria-label="为「{n}」设置快捷键" style="flex:none;height:22px;width:34px;border-radius:6px;border:1px dashed {T["t3"]};background:transparent;color:{T["t2"]};display:inline-flex;align-items:center;justify-content:center;padding:0">{ic("plus",13)}</button>'
    perm=f'<div style="background:{T["warnbg"]};border-radius:10px;min-height:48px;padding:6px 8px 6px 14px;box-sizing:border-box;display:flex;align-items:center;gap:10px;color:{T["warn"]}">{ic("warn",18)}{t("截图需要「录屏」权限",13,T["tx"],500)}{SP}{btn("去允许",T,"p")}</div>' if warn else ''
    body=perm+group(T,comp('shot','截图',1,[('区域截图',cap('⌃⌘S',T)),('窗口截图',add('窗口截图')),('全屏截图',add('全屏截图'))]),comp('edit','编辑',1,[('编辑剪贴板图片',add('编辑剪贴板图片'))]),comp('pin','贴图',1,[('从剪贴板钉住',add('从剪贴板钉住'))]),comp('long','长截图',0,[]))
    page(file,title,900,640,window(T,side(T,'截图',('截图',) if warn else ())+pane(T,h1('截图')+SP+sw(1,T,'开启截图'),body),820,560,40,40),'#C9CDD3' if T is L else '#0E0F12')
# ---- 快捷键
def keys(T,file,title):
    import f_base as b  # 与 BaseKeys* 同一页：查找框加分组
    rec=f'<span style="flex:none;height:26px;padding:0 10px;border-radius:7px;border:2px solid {T["acc"]};display:inline-flex;align-items:center;gap:10px;font-size:12px;box-sizing:border-box">按下组合键 <span style="color:{T["t2"]}">Esc 取消</span></span>'
    e=lambda i,n:b.kr(T,i,n,b.addk(T,n))
    body=group(T,b.kr(T,'search','搜索',cap('⌃⌘J',T)),label='查找')+group(T,b.kr(T,'shot','区域截图',cap('⌃⌘S',T)),b.kr(T,'win','窗口截图',rec),e('screen','全屏截图'),e('timer','3 秒后区域截图'),e('pin','从剪贴板钉住'),e('eyeoff','隐藏全部贴图'),e('edit','编辑剪贴板图片'),label='图片')
    b.kpage(T,file,title,body,on=None)
# ---- 通用
def general(T,file,title):
    okp=row(ic('check',15,T['ok'],2.2),t('已允许',13,T['ok'],500),gap=5)
    body=group(T,line(t('登录时启动'),SP,sw(0,T,'登录时启动')))+group(T,line(ic('screen',17),t('录屏'),t('截图、识字、录制',12,T['t2']),SP,okp),line(ic('win',17),t('辅助功能'),t('窗口、插入听写',12,T['t2']),SP,btn('去允许',T)),line(ic('mic',17),t('麦克风'),t('语音输入',12,T['t2']),SP,t('用到时询问',13,T['t2'])),label='权限')+group(T,line(t('剪贴板历史'),t('128 条，42 MB',12,T['t2']),SP,btn('清除…',T,'bad')),label='数据')
    page(file,title,900,640,window(T,side(T,'通用')+pane(T,h1('通用')+SP+t('0.1.0',12,T['t2']),body),820,560,40,40),'#C9CDD3' if T is L else '#0E0F12')
# ---- 首次打开
def first(T,file,title):
    seg=''.join(f'<button aria-pressed="{str(i==0).lower()}" style="flex:1 1 0;height:28px;border:0;border-radius:6px;font:{500 if i==0 else 400} 13px {FONT};color:{T["tx"]};background:{T["win"] if i==0 else "transparent"};{"box-shadow:0 1px 3px rgba(0,0,0,.18)" if i==0 else ""}">{n}</button>' for i,n in enumerate(['推荐','只用搜索','截图与标注','自选']))
    on={n for _,n,o in F if o}
    tile=lambda i,n:f'<button aria-pressed="{str(n in on).lower()}" style="position:relative;height:74px;border-radius:10px;font:400 12px {FONT};display:flex;flex-direction:column;align-items:center;justify-content:center;gap:7px;{"border:2px solid "+T["acc"]+";background:"+T["win"]+";color:"+T["tx"] if n in on else "border:1px solid "+T["sep"]+";background:"+T["card"]+";color:"+T["t2"]}">{ic(i,21)}{n}</button>'
    grid=f'<div style="display:grid;grid-template-columns:repeat(4,1fr);gap:8px">{"".join(tile(i,n) for i,n,_ in F)}</div>'
    k=lambda n,c:line(t(n),SP,cap(c,T),sw(1,T,f'开启 {c}',small=True),h=42)
    where=f'<div role="img" aria-label="图标在菜单栏右侧" style="height:30px;border-radius:8px;background:{T["ctl"]};display:flex;align-items:center;justify-content:flex-end;gap:14px;padding:0 12px;color:{T["t2"]};width:190px;box-sizing:border-box"><span style="width:26px;height:22px;border-radius:6px;background:{BR};display:flex;align-items:center;justify-content:center">{lib.MARK(16,INK)}</span>{ic("search",14)}{t("9:41",12)}</div>'
    inner=col(row(APPICON(48),h1(NAME),SP,where,gap=14),col(f'<div role="group" aria-label="用途" style="display:flex;gap:2px;padding:3px;border-radius:9px;background:{T["ctl"]}">{seg}</div>',grid,gap=12),group(T,k('搜索','⌃⌘J'),k('区域截图','⌃⌘S')),row(SP,btn('开始',T,'p',s='height:34px;padding:0 26px;font-size:14px')),gap=20,s='padding:28px;width:100%;box-sizing:border-box')
    page(file,title,600,560,window(T,inner,520,470,40,44),'#C9CDD3' if T is L else '#0E0F12')
def APPICON(s): return f'<span style="flex:none;width:{s}px;height:{s}px;border-radius:{s*.225:.0f}px;background:{BR};display:flex;align-items:center;justify-content:center;box-shadow:0 2px 6px rgba(0,0,0,.18)">{lib.MARK(int(s*.68),INK,'#FFFFFF')}</span>'
# ---- 菜单
def menu(T,file,title):
    def m(i,n,k='',hot=False,c=None): return f'<div style="height:28px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:9px;{"background:"+T["sel"]+";color:#fff" if hot else "color:"+(c or T["tx"])}">{ic(i,16)}{t(n)}{SP}{t(k,12,"#fff" if hot else T["t2"],400,"letter-spacing:1px")}</div>'
    hr=f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'
    bar=f'<div style="position:absolute;left:0;right:0;top:0;height:30px;background:{T["glass"]};display:flex;align-items:center;justify-content:flex-end;gap:18px;padding:0 18px;color:{T["tx"]}"><span style="width:30px;height:24px;border-radius:6px;background:{T["ctl2"]};display:flex;align-items:center;justify-content:center">{lib.MARK(17,T["tx"])}</span>{ic("search",15)}{t("9:41",13)}</div>'
    body=f'<div role="menu" style="position:absolute;right:74px;top:36px;width:258px;box-sizing:border-box;padding:6px;border-radius:12px;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{m("search","搜索","⌃⌘J")}{m("shot","区域截图","⌃⌘S",True)}{m("ocr","截图识字")}{m("trans","文字翻译")}{hr}{m("more","全部工具","›")}{m("gear","设置…")}{m("power","退出")}</div>'
    page(file,title,440,400,bar+body,'#7F95A8' if T is L else '#26313B')
# ---- 搜索
def find(T,file,title,q=1):
    def r(i,n,sub='',k='',hot=False): 
        c='#fff' if hot else T['t2']
        return f'<div role="option" aria-selected="{str(hot).lower()}" style="height:44px;padding:0 12px;border-radius:9px;display:flex;align-items:center;gap:12px;{"background:"+T["sel"]+";color:#fff" if hot else ""}">{ic(i,19)}{t(n,15)}{t(sub,13,c)}{SP}{t(k,13,c,400,"letter-spacing:1px")}</div>'
    box=lambda v,g:f'<div style="height:60px;padding:0 20px;display:flex;align-items:center;gap:13px;border-bottom:1px solid {T["sep"]}">{ic("search",22,T["t2"])}<span style="font-size:22px;{"color:"+T["t3"] if g else ""}">{v}</span><span style="width:2px;height:26px;background:{T["acc"]};margin-left:-9px"></span></div>'
    fr=f'<div role="option" aria-selected="false" style="height:50px;padding:0 12px;border-radius:9px;display:flex;align-items:center;gap:12px">{ic("doc",19)}<span style="display:flex;flex-direction:column;min-width:0">{t("截图规范.pdf",14)}{t("工作目录 / 设计",12,T["t2"])}</span></div>'
    lst=r('shot','区域截图','','⌃⌘S',True)+r('win','窗口截图')+r('screen','全屏截图')+r('timer','3 秒后区域截图')+fr
    page(file,title,760,408,f'<div style="position:absolute;left:40px;top:40px;width:680px;border-radius:16px;overflow:hidden;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{box("截图",0)}<div role="listbox" style="padding:8px">{lst}</div></div>','#8FA3B4' if T is L else '#1A2229')

def findfile(T,file,title):
    def r(n,sub,hot=False):
        c='#fff' if hot else T['t2']
        return f'<div role="option" aria-selected="{str(hot).lower()}" style="height:50px;padding:0 12px;border-radius:9px;display:flex;align-items:center;gap:12px;{"background:"+T["sel"]+";color:#fff" if hot else ""}">{ic("folder" if n.endswith("录") else "doc",20)}<span style="display:flex;flex-direction:column;min-width:0">{t(n,14)}{t(sub,12,c)}</span></div>'
    chip=f'<span style="flex:none;display:inline-flex;align-items:center;gap:6px;height:26px;padding:0 6px 0 10px;border-radius:7px;background:{T["ctl"]};font-size:13px">{ic("folder",14)}合同<button aria-label="去掉目录条件" style="border:0;background:transparent;color:{T["t2"]};padding:2px;display:flex">{ic("x",11)}</button></span>'
    paper='<div style="width:128px;height:164px;background:#fff;box-shadow:0 2px 10px rgba(0,0,0,.2);padding:16px 14px;box-sizing:border-box;display:flex;flex-direction:column;gap:8px"><div style="height:8px;width:60%;background:#3B3F45"></div>'+''.join(f'<div style="height:4px;width:{x}%;background:#CDD2D8"></div>' for x in(100,92,97,70,100,88,60))+'</div>'
    meta=lambda a,b:f'<div style="display:flex;justify-content:space-between;font-size:12px"><span style="color:{T["t2"]}">{a}</span><span>{b}</span></div>'
    body=f'<div style="display:flex;height:300px"><div role="listbox" style="flex:1 1 0;min-width:0;padding:8px">{r("报价单-定稿.pdf","合同 / 2026",True)}{r("报价单-二期.pdf","合同 / 2026")}{r("报价单模板.numbers","合同")}{r("报价记录","合同")}</div><div style="width:250px;box-sizing:border-box;border-left:1px solid {T["sep"]};padding:20px;display:flex;flex-direction:column;align-items:center;gap:20px">{paper}<div style="width:100%;display:flex;flex-direction:column;gap:7px">{meta("修改","12月18日")}{meta("大小","1.2 MB")}</div></div></div>'
    head=f'<div style="height:60px;padding:0 20px;display:flex;align-items:center;gap:12px;border-bottom:1px solid {T["sep"]}">{ic("search",22,T["t2"])}{chip}<span style="font-size:22px">报价单 -草稿</span><span style="width:2px;height:26px;background:{T["acc"]};margin-left:-8px"></span></div>'
    foot=f'<div style="height:38px;padding:0 16px;display:flex;align-items:center;gap:8px;border-top:1px solid {T["sep"]};color:{T["t2"]}">{SP}{cap("⌘K",T,False,11)}{t("更多动作",12)}</div>'
    page(file,title,760,480,f'<div style="position:absolute;left:40px;top:40px;width:680px;border-radius:16px;overflow:hidden;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{head}{body}{foot}</div>','#8FA3B4' if T is L else '#1A2229')

def side(T,cur,badge=()):  # 全部设置页共用一个左侧栏
    import f_base; return f_base.side2(T,cur,badge=badge)
