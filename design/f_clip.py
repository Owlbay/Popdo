from ui2 import *
import f_base
def side(T,cur,badge=()): return f_base.side2(T,cur,badge=badge) # 与其余设置页共用左侧栏
_star='M12 4l2.500 5.100 5.600.8-4 4 .9 5.600-5-2.600-5 2.600.9-5.600-4-4 5.600-.8z'
I.update({
'clipstar':f'<path d="{_star}"/>','clipstarf':f'<path d="{_star}" fill="currentColor"/>',
'clipud':'<path d="M8 9.500l4-4 4 4M8 14.500l4 4 4-4"/>',
'cliplink':'<path d="M10 14a3.700 3.700 0 0 0 5.300 0l3-3A3.750 3.750 0 0 0 13 5.700l-1 1M14 10a3.700 3.700 0 0 0-5.300 0l-3 3a3.750 3.750 0 0 0 5.300 5.300l1-1"/>',
'clippause':'<path d="M9 6v12M15 6v12"/>','clipplay':'<path d="M8.500 5.500l10 6.500-10 6.500z"/>',
'cliplock':'<rect x="5.500" y="10.500" width="13" height="9.500" rx="2"/><path d="M8.500 10.500V8a3.500 3.500 0 0 1 7 0v2.500"/>',
'cliptrash':'<path d="M4.500 7h15M9.500 7V4.500h5V7M6.500 7l.8 12.500h9.400L17.500 7M10.300 10.500v5.500M13.700 10.500v5.500"/>',
'clipln':'<path d="M5 7h14M5 12h14M5 17h9"/>',
'clipimg':'<rect x="3.500" y="5" width="17" height="14" rx="2.200"/><circle cx="8.500" cy="9.800" r="1.500"/><path d="M4 17l5-4.500 3.500 3 3-2.700 5 4.200"/>',
'clipfiles':'<path d="M9 3.500h6l4 4V17H9zM15 3.500v4h4M9 7H5.500v13.500H15V17"/>',
})
WALL=lambda T:'#8FA3B4' if T is L else '#1A2229'
BACK=lambda T:'#C9CDD3' if T is L else '#0E0F12'
ell='overflow:hidden;text-overflow:ellipsis;white-space:nowrap;min-width:0;'

# ---- 示例内容
def pic(k,w,h):
    """合成的示例图片，铺满给定宽高。"""
    a={'err':'<rect width="160" height="100" fill="#fff"/><rect width="160" height="14" fill="#E4E7EB"/><circle cx="8" cy="7" r="2.200" fill="#A5ACB5"/><circle cx="15" cy="7" r="2.200" fill="#A5ACB5"/><rect x="14" y="28" width="86" height="7" rx="2" fill="#C4281C"/><rect x="14" y="43" width="112" height="6" rx="2" fill="#B9C0C8"/><rect x="14" y="56" width="70" height="6" rx="2" fill="#B9C0C8"/><rect x="14" y="76" width="34" height="12" rx="3" fill="#3B4350"/>',
     'bars':'<rect width="160" height="100" fill="#fff"/><path d="M18 14v68h128" stroke="#8A929C" stroke-width="2" fill="none"/>'+''.join(f'<rect x="{30+i*22}" y="{82-v}" width="13" height="{v}" fill="{"#2F6F8F" if i<4 else "#D9822B"}"/>' for i,v in enumerate((24,36,31,48,60))),
     'map':'<rect width="160" height="100" fill="#DDE7D8"/><path d="M-5 70C40 50 60 90 100 62S150 40 170 48V110H-5z" fill="#A9CBE0"/><path d="M20-5L66 60 58 105M66 60L170 18M-5 30L45 28" stroke="#fff" stroke-width="7" fill="none"/><circle cx="100" cy="42" r="7" fill="#C4281C"/><circle cx="100" cy="42" r="2.500" fill="#fff"/>'}[k]
    return f'<svg role="img" aria-label="图片" width="{w}" height="{h}" viewBox="0 0 160 100" preserveAspectRatio="xMidYMid slice" style="flex:none;display:block;border-radius:{4 if w<60 else 6}px;box-shadow:0 0 0 1px rgba(0,0,0,.16)">{a}</svg>'
# (类型, 第一行, 时间, 收藏, 附加)
A=[('clipln','周四前把二期报价发给采购，附上交付日期','9:32',0,''),
   ('cliplink','https://docs.example.invalid/spec/upload-limit','9:28',1,''),
   ('err','940 × 588','9:21',0,''),
   ('clipfiles','报价单-定稿.pdf 等 3 个','9:05',0,''),
   ('clipln','tar -czf backup.tar.gz ./docs','昨天',1,''),
   ('bars','1280 × 800','昨天',0,''),
   ('clipln','会议改到 3 号会议室，14:30 开始','昨天',0,'')]
def item(T,x,hot=False,q='',h=40):
    k,n,tm,st,extra=x; c='#fff' if hot else T['t2']
    im=k in('err','bars','map')
    lead=pic(k,44,28) if im else f'<span style="flex:none;width:44px;display:flex;justify-content:center">{ic(k,18)}</span>'
    if q: n=n.replace(q,f'<b style="font-weight:700;text-decoration:underline;text-underline-offset:3px">{q}</b>')
    s=f'<span role="img" aria-label="收藏" style="flex:none;display:flex;color:{c}">{ic("clipstarf",13)}</span>' if st else ''
    return f'<div role="option" aria-selected="{str(hot).lower()}" style="height:{h}px;padding:0 12px 0 6px;border-radius:9px;display:flex;align-items:center;gap:9px;{"background:"+T["sel"]+";color:#fff" if hot else ""}">{lead}<span style="flex:1 1 0;font-size:14px;line-height:1.4;{ell}">{n}</span>{extra}{s}<span style="flex:none;font-size:12px;color:{c};font-variant-numeric:tabular-nums">{tm}</span></div>'
def meta(T,*r): return col(*[f'<div style="display:flex;justify-content:space-between;gap:12px;font-size:12px;line-height:1.4"><span style="flex:none;color:{T["t2"]}">{a}</span><span style="{ell}">{b}</span></div>' for a,b in r],gap=6,s='width:100%')
def seg(T,cur,names): return f'<div role="group" aria-label="类型" style="display:flex;gap:2px;padding:2px;border-radius:8px;background:{T["ctl"]}">'+''.join(f'<button aria-pressed="{str(n==cur).lower()}" style="flex:none;height:24px;padding:0 13px;border:0;border-radius:6px;font:{500 if n==cur else 400} 12px {FONT};white-space:nowrap;color:{T["tx"]};background:{(T["win"] if T is L else T["off"]) if n==cur else "transparent"};{"box-shadow:0 1px 3px rgba(0,0,0,.18)" if n==cur else ""}">{n}</button>' for n in names)+'</div>'
TYPES=['全部','文本','网址','图片','文件']
def favbtn(T,on): return f'<button aria-label="只看收藏" title="只看收藏" aria-pressed="{str(on).lower()}" style="flex:none;width:34px;height:28px;border:0;border-radius:8px;display:flex;align-items:center;justify-content:center;{"background:"+T["acc"]+";color:"+T["onacc"] if on else "background:transparent;color:"+T["tx"]}">{ic("clipstarf" if on else "clipstar",17)}</button>'
def foot(T,open_=False): return f'<div style="height:38px;padding:0 16px;display:flex;align-items:center;gap:8px;border-top:1px solid {T["sep"]};color:{T["t2"]}">{SP}{cap("⏎",T,False,11)}{t("复制",12)}<span style="width:8px"></span>{cap("⌘K",T,False,11)}{t("更多动作",12)}</div>'
def acts(T,rows,right=12,bottom=46):
    def m(i,n,k='',hot=False,bad=False): return f'<div role="menuitem" style="height:30px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:9px;{"background:"+T["sel"]+";color:#fff" if hot else "color:"+(T["bad"] if bad else T["tx"])}">{ic(i,16)}{t(n)}{SP}{t(k,12,"#fff" if hot else T["t2"],400,"letter-spacing:1px")}</div>'
    hr=f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'
    return f'<div role="menu" aria-label="更多动作" style="position:absolute;right:{right}px;bottom:{bottom}px;width:240px;box-sizing:border-box;padding:6px;border-radius:12px;background:{T["bar"]};box-shadow:{T["shadow"]}">{"".join(hr if r is None else m(*r) for r in rows)}</div>'
TXTACT=[('copy','复制','⏎',True),('text','复制为纯文本','⇧⏎'),None,('clipstar','收藏','⌘D'),('cliptrash','删除','⌘⌫',False,True)]
IMGACT=[('copy','复制','⏎'),('edit','编辑','⌘E',True),('pin','钉住'),('ocr','识字'),None,('clipstar','收藏','⌘D'),('cliptrash','删除','⌘⌫',False,True)]
def hist(T,file,title,items,sel,pv,q='',cur='全部',fav=False,menu_=None,note='',ft=None,hit=''):
    chip=f'<h1 style="margin:0;flex:none;display:inline-flex;align-items:center;gap:7px;height:28px;padding:0 11px 0 9px;border-radius:7px;background:{T["ctl"]};font-size:13px;font-weight:500">{ic("clip",16)}剪贴板历史</h1>'
    cur_=f'<span style="width:2px;height:26px;background:{T["acc"]}"></span>'
    inp=f'<span style="font-size:20px">{q}</span><span style="margin-left:-8px;display:flex">{cur_}</span>{SP}{tool(T,"x","清除搜索",s=15,w=30)}' if q else f'{cur_}<span style="font-size:20px;color:{T["t3"]};margin-left:-8px">搜索</span>{SP}'
    head=f'<div style="height:60px;padding:0 14px 0 16px;display:flex;align-items:center;gap:12px">{chip}{inp}</div>'
    filt=f'<div style="height:42px;padding:0 12px 10px 16px;box-sizing:border-box;display:flex;align-items:center;gap:8px;border-bottom:1px solid {T["sep"]}">{seg(T,cur,TYPES)}{SP}{favbtn(T,fav)}</div>'
    lst=''.join(item(T,x,i==sel,hit) for i,x in enumerate(items))
    body=f'<div style="display:flex;height:304px"><div role="listbox" aria-label="记录" style="flex:1 1 0;min-width:0;padding:8px;box-sizing:border-box;display:flex;flex-direction:column;gap:1px">{lst}</div><div style="width:264px;flex:none;box-sizing:border-box;border-left:1px solid {T["sep"]};padding:18px;display:flex;flex-direction:column;gap:16px">{pv}</div></div>'
    h=60+42+305+39+(48 if note else 0)
    page(file,title,800,h+84,f'<div style="position:absolute;left:40px;top:40px;width:720px;border-radius:16px;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{head}{filt}{note}{body}{ft or foot(T)}{acts(T,menu_) if menu_ else ""}</div>',WALL(T))
def ptext(T,x,mono=False): return f'<div style="flex:1 1 0;min-height:0;overflow:hidden;font:400 13px/1.65 {"ui-monospace,Menlo,monospace" if mono else FONT};overflow-wrap:anywhere">{x}</div>'
PV0=lambda T:ptext(T,'周四前把二期报价发给采购，附上交付日期。<br><br>还要确认：<br>1. 安装费是否单列<br>2. 验收后多少天付尾款')+meta(T,('复制于','今天 9:32'),('字数','45'))
def pimg(T,k,size,z,tm='今天 9:21'): return f'<div style="flex:1 1 0;display:flex;align-items:center">{pic(k,227,142)}</div>'+meta(T,('复制于',tm),('尺寸',size),('大小',z))
def h_main(T,f): return lambda: hist(T,f,'剪贴板历史',A,0,PV0(T))
def h_act(T,f): return lambda: hist(T,f,'剪贴板历史：更多动作',A,0,PV0(T),menu_=TXTACT)
IM=[A[2],A[5],('map','1024 × 640','周一',1,'')]
def h_img(T,f,m=None): return lambda: hist(T,f,'剪贴板历史：图片'+('的更多动作' if m else ''),IM,0,pimg(T,'err','940 × 588','214 KB'),cur='图片',menu_=m)
def h_files(T,f):
    def r(n,p,bad=0): return f'<div style="display:flex;align-items:center;gap:9px">{ic("doc" if not bad else "warn",18,T["tx"] if not bad else T["warn"])}<span style="display:flex;flex-direction:column;min-width:0"><span style="font-size:13px;line-height:1.4;{ell}">{n}</span><span style="font-size:12px;line-height:1.4;color:{T["warn"] if bad else T["t2"]};{ell}">{p}</span></span></div>'
    pv=col(r('验收清单.pdf','二期 / 验收'),r('备件清单.numbers','二期 / 验收'),r('交付计划.numbers','找不到原文件',1),gap=13,s='flex:1 1 0')+meta(T,('复制于','昨天 17:12'))
    w=f'<span role="img" aria-label="有文件找不到" style="flex:none;display:flex">{ic("warn",14)}</span>'
    its=[A[3],('clipfiles','验收清单.pdf 等 3 个','昨天',0,w),('doc','会议纪要.md','周二',0,''),('clipfiles','现场照片-1.heic 等 2 个','周一',1,'')]
    return lambda: hist(T,f,'剪贴板历史：文件',its,1,pv,cur='文件')
def h_find(T,f):
    its=[A[0],A[3],('clipln','二期报价含税，不含运费','周二',0,''),('cliplink','https://wiki.example.invalid/报价/模板','周一',0,'')]
    pv=ptext(T,'二期<b style="text-decoration:underline;text-underline-offset:3px">报价</b>含税，不含运费')+meta(T,('复制于','周二 16:40'),('字数','11'))
    return lambda: hist(T,f,'剪贴板历史：搜索',its,2,pv,q='报价',hit='报价')
def h_fav(T,f):
    its=[A[1],A[4],IM[2],('clipfiles','现场照片-1.heic 等 2 个','周一',1,''),('clipln','发票抬头和税号请以合同附件为准','11月30日',1,'')]
    pv=ptext(T,'https://docs.example.invalid/spec/upload-limit')+meta(T,('复制于','今天 9:28'))
    return lambda: hist(T,f,'剪贴板历史：收藏',its,0,pv,fav=True,menu_=[TXTACT[0],TXTACT[1],None,('clipstarf','取消收藏','⌘D'),TXTACT[4]])
def strip(T,i,x,*b,c=None,r=0): return f'<div role="status" style="height:48px;box-sizing:border-box;padding:0 10px 0 18px;display:flex;align-items:center;gap:10px;background:{T["warnbg"]};border-radius:{r}px;color:{T["tx"]}">{ic(i,18,c or T["warn"])}{t(x,13,"",500)}{SP}{"".join(b)}</div>'
def h_pause(T,f): return lambda: hist(T,f,'剪贴板历史：已暂停',A,0,PV0(T),note=strip(T,'clippause','已暂停记录',btn('继续',T,'p')))

# ---- 设置
def popup(x,T,aria=''): return f'<button aria-label="{aria}：{x}" aria-haspopup="menu" style="flex:none;height:26px;min-width:92px;padding:0 5px 0 11px;border:0;border-radius:7px;background:{T["ctl"]};color:{T["tx"]};display:inline-flex;align-items:center;justify-content:space-between;gap:8px;font:400 13px {FONT};white-space:nowrap">{x}{ic("clipud",15,T["t2"],2)}</button>'
def addkey(n,T): return f'<button aria-label="为「{n}」设置快捷键" style="flex:none;height:22px;width:34px;border-radius:6px;border:1px dashed {T["t3"]};background:transparent;color:{T["t2"]};display:inline-flex;align-items:center;justify-content:center;padding:0">{ic("plus",13)}</button>'
def app(i,c,s=22): return f'<span style="flex:none;width:{s}px;height:{s}px;border-radius:{s*.24:.0f}px;background:{c};color:#fff;display:flex;align-items:center;justify-content:center">{ic(i,int(s*.66),"#fff",2)}</span>'
APPS=[('cliplock','密码','#4A5160'),('win','终端','#4B5563'),('doc','备忘录','#8A6A12'),('text','文本编辑','#2F6F8F'),('folder','访达','#20639B')]
def num(x,T,w,c=''): return f'<span style="flex:none;width:{w}px;text-align:right;font-size:12px;line-height:1.4;color:{c or T["t2"]};font-variant-numeric:tabular-nums;white-space:nowrap">{x}</span>'
# (名称, 条数, 大小, 占比)；没有记录的类型不出现
SMALL=([('文本','96 条','410 KB',1),('网址','14 条','24 KB',.2),('图片','15 条','41 MB',98),('文件','3 条','1 KB',.1)],'共 128 条，收藏 6 条','42 MB')
LARGE=([('文本','9,102 条','36 MB',.5),('网址','1,204 条','307 KB',.1),('图片','2,098 条','8.4 GB',98),('文件','76 条','21 KB',.1)],'共 12,480 条，收藏 42 条','8.6 GB')
def usage(T,d=SMALL,busy=''): # 合计在第一行：窗口默认高 560，放最后一行会落到窗口外
    rs,total,size=d
    r=lambda n,c,z,p:line(t(n,13,'',400,'flex:none;width:44px'),f'<div aria-hidden="true" style="flex:1 1 0;height:5px;border-radius:3px;background:{T["ctl2"]}"><div style="width:{p}%;min-width:3px;height:5px;border-radius:3px;background:{T["t2"]}"></div></div>',num(c,T,64),num(z,T,58,T['tx']),h=34)
    end=(num(busy,T,120),f_base.spin(T),btn('停止',T)) if busy else (num(size,T,58,T['tx']),btn('清理…',T,'bad'))
    return group(T,line(t(total,13,'',500),SP,*end),*[r(*x) for x in rs],label='占用空间')
def keepsub(T,n,v): return line(t(n,13,T['t2']),SP,popup(v,T,n+'保存时间'),h=36,s='padding-left:28px')
def setbody(T,paused=False,menu_='',keep=('7 天','500 条','200 MB'),kinds=None,use=SMALL,busy='',short=0):
    st=line(ic('clippause' if paused else 'clip',17,T['warn'] if paused else T['tx']),t('已暂停记录' if paused else '正在记录',13,'',500),SP,btn('继续',T,'p','clipplay') if paused else btn('暂停',T,'','clippause'))
    a=group(T,st,line(t('剪贴板历史'),SP,addkey('剪贴板历史',T),h=38),line(t('暂停或继续记录'),SP,addkey('暂停或继续记录',T),h=38))
    b=group(T,line(t('保存时间'),*([] if keep[0]=='不限' else [t('收藏除外',12,T['t2'])]),SP,popup('按类型' if kinds else keep[0],T,'保存时间'),h=42)+(''.join(keepsub(T,*x) for x in kinds)+'<div style="height:4px"></div>' if kinds else ''),line(t('最多条数'),SP,popup(keep[1],T,'最多条数'),h=42),line(t('最大容量'),SP,popup(keep[2],T,'最大容量'),h=42),label='保存')+usage(T,use,busy)
    if short: return a+b # 真实窗口高 560，再往下要滚动
    ex=[line(app(i,c),t(n),SP,f'<button aria-label="移除{n}" style="flex:none;width:28px;height:28px;border:0;border-radius:7px;background:transparent;color:{T["t2"]};display:flex;align-items:center;justify-content:center;padding:0">{ic("minus",15)}</button>',h=40) for i,n,c in APPS[:2]]
    add=line(f'<button style="height:26px;margin-left:-6px;padding:0 8px 0 6px;border:0;border-radius:7px;background:{T["ctl2"] if menu_ else "transparent"};color:{T["tx"]};display:inline-flex;align-items:center;gap:10px;font:400 13px {FONT}" aria-haspopup="menu">{ic("plus",15)}添加应用</button>',h=40)
    c=group(T,*ex,add,label='不记录')
    return a+b+c
def settings(T,f,title,paused=False,menu_=False,over='',on=1,body=None,H=836,**k):
    W=820
    m=''
    if menu_:
        r=lambda x,lead,hot=0:f'<div role="menuitem" style="height:29px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:10px;{"background:"+T["sel"]+";color:#fff" if hot else ""}">{lead}{t(x)}</div>'
        m=f'<div role="menu" aria-label="添加应用" style="position:absolute;left:256px;top:{H-82}px;width:200px;box-sizing:border-box;padding:6px;border-radius:12px;background:{T["bar"]};color:{T["tx"]};box-shadow:{T["shadow"]}">{"".join(r(n,app(i,c,20),j==0) for j,(i,n,c) in enumerate(APPS[2:]))}<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>{r("其他…",ic("more",20))}</div>'
    inner=side(T,'剪贴板')+pane(T,h1('剪贴板')+SP+sw(on,T,'开启剪贴板'),setbody(T,paused,menu_,**k) if body is None else body)
    page(f,title,900,H+80,window(T,inner,W,H,40,36)+m+over,BACK(T))
def s_off(T,f): return lambda: settings(T,f,'剪贴板设置：关闭',on=0,H=560,body=group(T,line(t('历史'),t('128 条，42 MB，到期删除',12,T['t2']),SP,btn('清理…',T,'bad'))))
# ---- 清理
def cleanup(T,kinds=(0,0,1,0),when='不限',size='不限',fav=0,n='2,056',free='8.2 GB'):
    lab=lambda x:t(x,13,T['t2'],400,'flex:none;width:52px')
    ks=row(*[row(f_base.chk(T,o,n_),t(n_),gap=6) for o,n_ in zip(kinds,('文本','网址','图片','文件'))],gap=16)
    # 条数只写在按钮上；没勾类型时没有要说的
    msg='' if not any(kinds) else t('没有符合的记录',13,T['t2']) if n=='0' else t(f'腾出 {free}，删除后无法找回',13,'',500)+(t('文件只删记录，不删原件',12,T['t2']) if kinds[3] else '')
    info=f'<div role="status" style="display:flex;flex-direction:column;gap:3px;min-height:40px;justify-content:center">{msg}</div>'
    body=col(row(lab('类型'),ks,gap=12,s='min-height:28px'),row(lab('复制于'),f_base.pop(T,when,150,'复制于'),gap=12),row(lab('大小'),f_base.pop(T,size,150,'大小'),gap=12),row(lab('收藏'),f_base.chk(T,fav,'收藏的也删除'),t('也删除'),gap=12,s='min-height:28px'),gap=12)
    off=n=='0' or not any(kinds)
    return f_base.sheet_(T,'清理剪贴板历史',body+info,[SP,btn('取消',T),btn('删除' if off else f'删除 {n} 条',T,'bad',s='opacity:.45' if off else '')],440)
BIG=dict(keep=('不限','不限','不限'),use=LARGE)
SHORT=dict(H=560,short=1,keep=BIG['keep'],use=(LARGE[0][:2],)+LARGE[1:])
def s_clean(T,f):
    sh=f'<div style="position:absolute;left:40px;top:36px;width:820px;height:560px;border-radius:14px;background:rgba(0,0,0,{.28 if T is L else .5})"></div><div style="position:absolute;left:322px;top:130px">{cleanup(T)}</div>'
    return lambda: settings(T,f,'剪贴板设置：清理',over=sh,**SHORT)
def s_cleanst(T,f):
    m=lambda cur,xs:f'<div role="menu" style="flex:1 1 0;padding:5px;border-radius:10px;background:{T["glass"]};color:{T["tx"]};box-shadow:0 8px 28px rgba(0,0,0,.25)">'+''.join('<div style="height:1px;background:'+T['sep']+';margin:4px 8px"></div>' if x is None else f'<div role="menuitemradio" aria-checked="{str(x==cur).lower()}" style="height:26px;padding:0 6px;border-radius:5px;display:flex;align-items:center;gap:5px;font-size:13px;white-space:nowrap;{"background:"+T["sel"]+";color:#fff" if x==cur else ""}"><span style="width:14px;flex:none">{ic("check",13,w=2.4) if x==cur else ""}</span>{x}</div>' for x in xs)+'</div>'
    KEEP=['1 天','7 天','30 天','90 天','1 年','不限']
    return lambda: f_base.cells(T,f,'剪贴板清理与档位',[
      ('刚打开',cleanup(T,(0,0,0,0))),
      ('只清大图',cleanup(T,(0,0,1,0),'不限','大于 10 MB',0,'214','4.9 GB')),
      ('含文件',cleanup(T,(0,0,0,1),'不限','不限',1,'76','21 KB')),
      ('没有符合的',cleanup(T,(0,1,0,0),'1 年以前','不限',0,'0')),
      ('正在清理',col(group(T,line(t('共 11,980 条，收藏 42 条',13,'',500),SP,num('已删 500 / 2,056',T,120),f_base.spin(T),btn('停止',T))),t('关着时',12,T['t2']),group(T,line(t('历史'),SP,num('已删 500 / 2,056',T,120),f_base.spin(T),btn('停止',T))),gap=8)),
      ('改短保存时间之后',group(T,line(t('共 11,980 条，收藏 42 条',13,'',500),SP,num('已删 500 / 1,092',T,120),f_base.spin(T)))),
      ('没有清理完',group(T,line(ic('warn',17,T['warn']),t('没有清理完：磁盘已满',13,'',500),SP,btn('清除…',T,'bad')))),
      ('保存时间、条数、容量',row(m('不限',KEEP+[None,'按类型']),m('不限',['100 条','500 条','1,000 条','5,000 条','1 万条','不限']),m('不限',['100 MB','200 MB','500 MB','1 GB','5 GB','20 GB','不限']),gap=8,al='flex-start')),
      ('清理：复制于、大小',row(m('不限',['不限','1 天以前','7 天以前','30 天以前','90 天以前','1 年以前']),m('不限',['不限','大于 1 MB','大于 10 MB','大于 50 MB']),gap=8,al='flex-start')),
    ],3,1420,1080)
def firstask(T,left='',keep_='7 天'):
    k=lambda i,n:f'<span style="display:inline-flex;align-items:center;gap:6px;white-space:nowrap">{ic(i,17)}{t(n)}</span>'
    ln=lambda a,b:f'<div style="display:flex;gap:16px;padding:12px 14px;align-items:flex-start"><span style="flex:none;width:44px;font-size:13px;line-height:1.55;color:{T["t2"]}">{a}</span><div style="flex:1 1 0;min-width:0;font-size:13px;line-height:1.55">{b}</div></div>'
    kinds=row(k('clipln','文本'),k('cliplink','网址'),k('clipimg','图片'),k('clipfiles','文件'),gap=18,s='min-height:20px')
    keep=t(left) if left else row(popup(keep_,T,'保存时间'),t('最多 500 条、200 MB',13,T['t2']),gap=10,s='margin:-3px 0')
    g=group(T,ln('记录',kinds),ln('跳过','标为机密、来源不明的内容'),ln('保存',keep),ln('注意','没标为机密的密码也会记下，复制前先暂停<br>连续快速复制可能漏记'))
    return f'<div role="dialog" aria-label="开启剪贴板历史" style="width:440px;box-sizing:border-box;padding:22px;border-radius:16px;background:{T["win"]};color:{T["tx"]};box-shadow:{T["shadow"]};display:flex;flex-direction:column;gap:18px">{t("从现在起记录复制的内容？",16,"",600)}{g}{row(SP,btn("取消",T),btn("开始记录",T,"p"))}</div>'
def s_first(T,f,left='',keep_='7 天'):
    sh=f'<div style="position:absolute;left:40px;top:36px;width:820px;height:560px;border-radius:14px;background:rgba(0,0,0,{.28 if T is L else .5})"></div><div style="position:absolute;left:232px;top:120px">{firstask(T,left,keep_)}</div>'
    return lambda: settings(T,f,'首次开启剪贴板' if not left else '留有历史时再次开启',on=0,body='',over=sh,H=560)

# ---- 菜单栏
def menubar(T,f,title,paused=False):
    def m(i,n,k=''): return f'<div role="menuitem" style="height:28px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:9px;color:{T["tx"]}">{ic(i,16)}{t(n)}{SP}{t(k,12,T["t2"],400,"letter-spacing:1px")}</div>'
    hr=f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'
    live=mstat(T,'clip','剪贴板历史','已暂停' if paused else '正在记录',('clipplay','继续记录') if paused else ('clippause','暂停记录'))
    bar_=f'<div style="position:absolute;left:0;right:0;top:0;height:30px;background:{T["glass"]};display:flex;align-items:center;justify-content:flex-end;gap:18px;padding:0 18px;color:{T["tx"]}"><span style="width:30px;height:24px;border-radius:6px;background:{T["ctl2"]};display:flex;align-items:center;justify-content:center">{lib.MARK(17,T["tx"])}</span>{ic("search",15)}{t("9:41",13)}</div>'
    body=f'<div role="menu" style="position:absolute;right:74px;top:36px;width:258px;box-sizing:border-box;padding:6px;border-radius:12px;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{live}{hr}{m("search","搜索","⌃⌘J")}{m("shot","区域截图","⌃⌘S")}{m("ocr","截图识字")}{m("trans","文字翻译")}{hr}{m("more","全部工具","›")}{m("gear","设置…")}{m("power","退出")}</div>'
    page(f,title,440,400,bar_+body,'#7F95A8' if T is L else '#26313B')

# ---- 对话框
def dlg(T,f):
    a=alert(T,APPICON(44,T),'清除剪贴板历史？','共 128 条，其中 6 条收藏。删除后无法找回。',[btn('取消',T),btn('全部删除',T,'bad'),btn('只删未收藏的',T,'bad')])
    b=alert(T,APPICON(44,T),'只保存 1 天？','会立即删除 96 条更早的记录，收藏不受影响。',[btn('取消',T),btn('删除并更改',T,'bad')])
    c=alert(T,APPICON(44,T),'图片只保存 30 天？','会立即删除 1,092 条更早的记录，收藏不受影响。',[btn('取消',T),btn('删除并更改',T,'bad')])
    d=alert(T,APPICON(44,T),'重置「历史」的设置？','设置回到默认，它的窗口会关闭。快捷键不变，已有历史的保存时间和上限不变。',[btn('取消',T),btn('重置',T,'bad')])
    page(f,'清除、缩短保存时间与重置',1292,440,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(3,380px);gap:36px;align-items:start">{a}{b}{c}{d}</div>',BACK(T))
# ---- 状态
def st(T,f):
    cell=lambda n,x,s='':f'<div style="display:flex;flex-direction:column;gap:10px;min-width:0;{s}"><span style="font-size:12px;color:#4C4F55">{n}</span>{x}</div>'
    r=lambda *a:f'<div style="background:{T["win"]};border-radius:10px;height:48px;padding:0 10px 0 14px;display:flex;align-items:center;gap:10px;color:{T["tx"]}">{"".join(a)}</div>'
    emp=lambda *a:f'<div style="background:{T["glass"]};border-radius:12px;height:96px;color:{T["t2"]};display:flex;align-items:center;justify-content:center;gap:12px;font-size:14px">{"".join(a)}</div>'
    toast=lambda ti,sub,b:f'<div role="status" style="border-radius:14px;background:{T["glass"]};color:{T["tx"]};box-shadow:0 8px 28px rgba(0,0,0,.25);padding:12px 8px 12px 14px;display:flex;align-items:center;gap:12px">{APPICON(32,T)}<span style="flex:1 1 0;min-width:0;display:flex;flex-direction:column">{t(ti,13,"",600)}{t(sub,12,T["t2"])}</span>{b}{tool(T,"x","关闭",s=14,w=28)}</div>'
    fail=f'<div style="border-radius:12px;background:{T["glass"]};color:{T["tx"]};padding:8px 0 0"><div style="padding:0 8px 8px">{item(T,("bars","1280 × 800","昨天",0,""),True)}</div><div role="alert" style="height:46px;padding:0 8px 0 14px;border-top:1px solid {T["sep"]};display:flex;align-items:center;gap:9px">{ic("warn",17,T["bad"])}{t("没有复制：图片读不出来")}{SP}{btn("删除这条",T,"bad")}</div></div>'
    ps=[cell('没有记录',emp('还没有记录')),
        cell('没有匹配',emp('没有匹配的记录',btn('清除筛选',T))),
        cell('无法还原',fail),
        cell('暂停',r(ic('clippause',17,T['warn']),t('已暂停记录',13,'',500),SP,btn('继续',T,'','clipplay'))),
        cell('系统不允许读取',r(ic('warn',17,T['warn']),t('没有读取剪贴板的权限',13,'',500),SP,btn('去允许',T))),
        cell('收藏占满',toast('已复制，但没有存进历史','收藏占满了 200 MB',btn('管理收藏',T))),
        cell('存储失败',toast('没有存进历史','磁盘已满',btn('清除历史…',T,'bad'))),
        cell('磁盘已满',r(ic('warn',17,T['warn']),t('没有在记录：磁盘已满',13,'',500),SP,btn('清除历史…',T,'bad'))),
        cell('磁盘快满之后',r(ic('warn',17,T['warn']),t('没有在记录：磁盘剩余不到 1 GB',13,'',500))),
        cell('磁盘快满',toast('没有存进历史','磁盘剩余不到 1 GB',btn('清理历史…',T,'bad')))]
    page(f,'剪贴板状态',1180,560,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:32px;align-items:start">{"".join(ps)}</div>','#D3D6DA' if T is L else '#B9BDC4')

ROWS=[[h_main(L,'ClipHistory'),h_act(L,'ClipHistoryActions'),h_find(L,'ClipHistorySearch'),h_img(L,'ClipHistoryImage'),h_img(L,'ClipHistoryImageActions',IMGACT),h_files(L,'ClipHistoryFiles'),h_fav(L,'ClipHistoryStarred')],
 [s_first(L,'ClipFirst'),lambda:settings(L,'ClipSettings','剪贴板设置'),lambda:settings(L,'ClipSettingsExclude','剪贴板设置：添加不记录的应用',menu_=True),lambda:settings(L,'ClipSettingsPaused','剪贴板设置：已暂停',paused=True),s_off(L,'ClipSettingsOff')],
 [lambda:settings(L,'ClipSettingsUnlimited','剪贴板设置：不限',**SHORT),lambda:settings(L,'ClipSettingsByKind','剪贴板设置：按类型保存',H=990,keep=('','不限','不限'),use=LARGE,kinds=[('文本','不限'),('网址','不限'),('图片','30 天'),('文件','90 天')]),s_clean(L,'ClipCleanup'),s_cleanst(L,'ClipCleanupStates'),s_first(L,'ClipFirstForever',keep_='不限时间'),s_first(L,'ClipFirstAgain','按类型，条数、容量不限，已有 12,480 条')],
 [h_pause(L,'ClipHistoryPaused'),lambda:menubar(L,'ClipMenu','菜单：暂停剪贴板历史'),lambda:menubar(L,'ClipMenuPaused','菜单：继续剪贴板历史',True),lambda:dlg(L,'ClipDialogs'),lambda:st(L,'ClipStates')],
 [h_main(D,'ClipHistoryDark'),h_act(D,'ClipHistoryActionsDark'),lambda:settings(D,'ClipSettingsDark','剪贴板设置'),lambda:settings(D,'ClipSettingsUnlimitedDark','剪贴板设置：不限',H=836,**BIG),s_clean(D,'ClipCleanupDark'),s_first(D,'ClipFirstDark'),lambda:menubar(D,'ClipMenuDark','菜单：继续剪贴板历史',True)]]
