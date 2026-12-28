# 搜索补充：上手、筛选、固定、找不到时的说法等（specs/search-extras）
from f_base import *
def sf(T,file,title,head,bd,*keys,left='',ov='',h=0): # 底栏可以写几个按键；画板高跟着内容走，h 给浮层留地方
    x,v=bd; k=row(*[row(cap(a,T,False,11),t(b,12),gap=8,s='flex:none') for a,b in keys],gap=24)
    sp(T,file,title,head,x,max(80+60+36+v+(39 if keys or left else 0),h),k,ov,left,hint=False)
K_=('⌘K','更多动作'); IN=('Tab','进入'); UP=('⇧Tab','上一级')
def inside(x): j=x.index('>命令</button>'); return x[:x.rindex('<button',0,j)]+x[j+12:] # 在文件夹里没有「命令」
PICS=lambda T:app(T,'图','#4C6F9E')
def fbtn(T,on=False): return f'<button aria-haspopup="menu" aria-expanded="{str(on).lower()}" style="flex:none;height:26px;padding:0 10px;border-radius:7px;display:inline-flex;align-items:center;gap:6px;font:500 12px {FONT};border:1px solid {T["ctl2"]};background:{T["ctl2"] if on else "transparent"};color:{T["tx"] if on else T["t2"]}">{ic("filter",13)}筛选</button>'
def chips(T,*x): return row(*[chip(T,'',i) for i in x],gap=6,s='flex:none')
def pick(T,home=1,h=152): # 选目录卡
    c=lambda on,x:row(chk(T,on,x),t(x),gap=8)
    a=[c(1,'整个个人文件夹')] if home else [c(0,'整个个人文件夹'),c(1,'桌面'),c(1,'文稿'),c(1,'下载')]
    x=f'<div role="group" aria-label="选文件夹" style="height:{h-4}px;box-sizing:border-box;margin:0 0 4px;padding:14px;border-radius:9px;border:1px solid {T["sep"]};background:{T["win"]};display:flex;flex-direction:column;gap:10px">{t("选几个文件夹，就能按名称找文件",14,"",500)}<div style="display:flex;flex-wrap:wrap;gap:8px 22px">{"".join(a)}{c(0,"iCloud 云盘")}{c(0,"归档盘")}</div>{t("只记文件名，不记正文。开发缓存会自动略过。会收录 Spotlight 里排除的位置。",12,T["t2"],400,"white-space:normal")}{SP}{row(btn("选其他…",T),SP,btn("不用",T),btn("开始",T,"p"))}</div>'
    return x,h
PINC=lambda T:(cm(T,'shot','区域截图',PK(T,'⌃⌘S')),cm(T,'ocr','截图识字',PK(T,'')),cm(T,'win','窗口截图'))
def PK(T,k,hot=0): return row(t(k,13,'#fff' if hot else T['t2'],400,'letter-spacing:1px') if k else '',pinned(T,hot),gap=12)
def pinned(T,hot=0): return f'<span role="img" aria-label="已固定" style="display:flex">{ic("base_pinned",14,"#fff" if hot else T["t2"])}</span>'
def fp(T,n,sub='',hot=False,ico='',into=0): # 「固定」一组里的一行，组名说了，不再画图钉
    c='#fff' if hot else T['t2']
    more=f'<button aria-label="进入「{n}」" style="flex:none;width:20px;height:28px;padding:0;margin-right:-4px;border:0;background:transparent;color:{c};display:flex;align-items:center;justify-content:center">{ic("right",14)}</button>' if into else ''
    return ri(T,ico or B26(ic('doc' if '.' in n else 'folder',20)),n,sub,more,hot,50 if sub else 44,bool(sub)),50 if sub else 44
# ---- 整个面板
def e_setup(T,file,title):
    h=cm(T,'shot','区域截图',PK(T,'⌃⌘S',1),True); sf(T,file,title,qh(T,'应用、文件、命令',ghost=True,cat='全部'),body(T,pick(T),h,*PINC(T)[1:],cm(T,'base_img','打开图片…')),K_)
def e_pins(T,file,title):
    sf(T,file,title,qh(T,'应用、文件、命令',ghost=True,cat='全部'),body(T,gh_(T,'固定'),fp(T,'流水账',ico=A1(T),hot=True),fp(T,'合同','工作',into=1),fp(T,'付款方式.md','工作目录 / 说明'),gh_(T,'命令'),*PINC(T)),K_)
FILT=lambda T:[('','种类','›'),('','时间','›'),('','大小','›'),None,('','正文','')]
def e_filter(T,file,title):
    r=[fo(T,'盖章页.jpg','工作 / 合同',True,'今天'),fo(T,'门头照片.heic','下载',right='昨天'),fo(T,'logo 定稿.png','工作 / 官网',right='12月23日'),fo(T,'发票扫描.png','文稿',right='12月22日'),fo(T,'样机.psd','工作 / 官网',right='12月20日'),fo(T,'海报.jpg','下载',right='12月19日')]
    top=f'<div style="height:28px;padding:0 4px;display:flex;align-items:center;gap:5px"><button aria-label="返回" style="flex:none;width:20px;height:24px;border:0;padding:0;background:transparent;color:{T["t2"]};display:flex;align-items:center;justify-content:center">{ic("base_left",13)}</button>{t("时间",12,T["t2"],500)}</div>'
    m=layer(T,top+acts(T,[('','今天',''),('','昨天',''),('check','最近 7 天','','hot'),('','本月',''),('','今年','')]),s='position:absolute;right:60px;top:92px',aria='时间')
    sf(T,file,title,qh(T,'',chips(T,'图片','最近 7 天'),fbtn(T,True),cat='文件'),body(T,*r),K_,ov=m)
def e_image(T,file,title):
    a=[('doc','打开','⏎'),('base_eye','预览','空格'),('edit','编辑',''),('ocr','识字',''),('pin','钉住',''),None,('base_app','打开方式','⌘O ›'),('base_finder','在访达中显示','⌘⏎'),('folder','看所在的文件夹','⌘↑'),('base_pinned','固定','')]
    ph=f'<span role="img" aria-label="缩略图" style="width:190px;height:142px;flex:none;border-radius:6px;background:linear-gradient(160deg,#8FB3CF,#D9C7A3 62%,#7C6A50);box-shadow:0 2px 10px rgba(0,0,0,.2)"></span><div style="width:100%;display:flex;flex-direction:column;gap:7px">'+''.join(f'<div style="display:flex;justify-content:space-between;font-size:12px"><span style="color:{T["t2"]}">{x}</span><span>{y}</span></div>' for x,y in(('修改','12月23日'),('大小','2.4 MB')))+'</div>'
    l=body(T,fo(T,'门头照片.heic','下载',True),fo(T,'门头照片-夜景.heic','下载'),fo(T,'门头方案.pdf','工作 / 装修'),mn=MAXC)
    sf(T,file,title,qh(T,'门头','',fbtn(T),cat='文件'),split(T,l,ph),K_,ov=menu_(T,hot_(a,'编辑'),s=MENU_AT))
# ---- 各处的状态
def e_states(T,file,title):
    P=lambda *a:PN(T,''.join(x if isinstance(x,str) else x[0] for x in a)); Q=lambda v,c='全部',ch='',r='':qh(T,v,ch,r,cat=c)
    ft=lambda *ks,left='':f'<div style="height:38px;padding:0 16px;display:flex;align-items:center;gap:24px;border-top:1px solid {T["sep"]};color:{T["t2"]}">{t(left,12) if left else ""}{SP}{"".join(row(cap(a,T,False,11),t(b,12),gap=8,s="flex:none") for a,b in ks)}</div>'
    no=lambda sm,*b:mid(t('没有结果',15,T['t2'])+f'<div style="display:flex;flex-direction:column;align-items:center;gap:2px">{"".join(t(x,12,T["t2"]) for x in sm)}</div>'+row(*b),150+18*len(sm)-18)
    top=lambda x,back=1:f'<div style="height:28px;padding:0 {4 if back else 10}px;display:flex;align-items:center;gap:5px">'+(f'<button aria-label="返回" style="flex:none;width:20px;height:24px;border:0;padding:0;background:transparent;color:{T["t2"]};display:flex;align-items:center;justify-content:center">{ic("base_left",13)}</button>' if back else '')+f'{t(x,12,T["t2"],500)}</div>'
    side=lambda *a:row(*a,gap=16,al='flex-start'); quiet=lambda x,b='':(f'<div role="status" style="height:44px;box-sizing:border-box;padding:0 8px 0 14px;display:flex;align-items:center;gap:10px;color:{T["t2"]}">{t(x)}{SP}{b}</div>',44)
    cells(T,file,title,[
     ('不要整个个人文件夹',P(Q('报价'),body(T,pick(T,0,200)))),
     ('开始以后',P(Q('报价'),body(T,fo(T,'报价单.md','文稿 / 合同',True,'12月20日'),nt(T,'folder','已收录 12,400 项，还没扫完','')),ft(K_))),
     ('选中文件夹、进入以后',P(Q('合同'),body(T,fo(T,'合同','工作',True,'12月20日',into=1)),ft(IN,K_),inside(qh(T,'',path(T,'个人','工作','合同'),fbtn(T),cat='全部')),body(T,fo(T,'报价单.md','',True,'12月20日')),ft(UP,K_))),
     ('筛选',layer(T,acts(T,hot_(FILT(T),'种类')),aria='筛选')),
     ('筛选 · 种类',layer(T,top('种类')+acts(T,[('check' if n=='图片' else '',n,'') for n in('图片','影片','音频','文稿','压缩包','代码')]),aria='种类')),
     ('筛选 · 大小',layer(T,top('大小')+acts(T,[('','大于 10 MB',''),('','大于 100 MB','','hot'),('','大于 1 GB','')]),aria='大小')),
     ('没查个人文件夹',P(Q('流水'),body(T,gh_(T,'应用'),fo(T,'流水账','应用程序',True,ico=A1(T)),gh_(T,'文件'),quiet('没找到文件，个人文件夹没查',btn('添加目录…',T))),ft(K_))),
     ('没有结果',P(Q('报价单','文件',r=fbtn(T)),no(['查了：工作目录','没查：个人、iCloud 云盘、归档盘等'],btn('换个目录…',T,'p'),btn('添加目录…',T)))),
     ('用拼音找，目录没添加',P(Q('bjd','文件',r=fbtn(T)),no(['查了：个人','拼音只能在添加过的目录里用'],btn('添加目录…',T,'p'),btn('换个目录…',T)))),
     ('打错了',P(Q('ledegr'),body(T,gh_(T,'可能是'),fo(T,'Ledger','应用程序',True,ico=app(T,'L','#3E8E57'))),ft(K_))),
     ('固定多于 4 个',P(qh(T,'应用、文件、命令',ghost=True,cat='全部'),body(T,gh_(T,'固定'),fp(T,'流水账',ico=A1(T),hot=True),fp(T,'合同','工作',into=1),fp(T,'Ledger',ico=app(T,'L','#3E8E57')),fp(T,'付款方式.md','工作目录 / 说明'),allof(T,'全部固定','9'),gh_(T,'命令'),cm(T,'shot','区域截图',PK(T,'⌃⌘S'))),ft(K_))),
     ('换深浅色',P(Q('深色'),body(T,cm(T,'base_tog','深色','',True),cm(T,'base_tog','更换主题…')))),
     ('文件夹别名',side(layer(T,top('设置别名',0)+f'<div style="padding:2px 10px 6px;display:flex;flex-direction:column;gap:12px">{row(fld(T,"ht",foc=True,aria="「合同」的别名"))}{row(SP,btn("取消",T),btn("完成",T,"p"))}</div>',aria='设置别名'))),
     ('输别名',P(Q('ht'),body(T,fo(T,'合同','工作',True,'12月20日',tag='ht',into=1)),ft(IN,K_))),
     ('设置',col(rr(T,ic('folder',17,T['t2']),two('个人','86,300 项',T),SP,wm(T,'「桌面」读不了','bad'),btn('去允许',T),ib(T,'more','更多'),h=54),rr(T,ic('folder',17,T['t2']),two('素材','8,020 项',T),SP,wm(T,'3 个文件夹读不了','bad'),btn('重试',T),ib(T,'more','更多'),h=54),rr(T,t('别名',13,T['t2']),SP,t('2 个',13,T['t2']),btn('管理…',T),h=44),gap=10)),
    ],3,1180,1907)
def e_maybe(T,file,title): # 算数与网页
    P=lambda *a:PN(T,''.join(x if isinstance(x,str) else x[0] for x in a)); Q=lambda v,c='全部':qh(T,v,cat=c)
    ft=lambda a,b:f'<div style="height:38px;padding:0 16px;display:flex;align-items:center;border-top:1px solid {T["sep"]};color:{T["t2"]}">{SP}{row(cap(a,T,False,11),t(b,12),gap=8,s="flex:none")}</div>'
    ans=lambda a,b:(f'<div role="option" aria-selected="true" style="height:56px;box-sizing:border-box;padding:0 12px;border-radius:9px;display:flex;align-items:center;gap:12px;background:{T["sel"]};color:#fff">{t(a,20,"",500)}{SP}{t(b,12,"#fff")}</div>',56)
    cells(T,file,title,[
     ('算数',P(Q('1280*0.85'),body(T,ans('1,088','⏎ 复制')),ft(*K_))),
     ('网址',P(Q('example.com/help'),body(T,cm(T,'arrow','打开 example.com/help','',True)))),
     ('没有结果时搜网页',P(Q('防水涂料对比'),mid(t('没有结果',15,T['t2'])+f'<div style="display:flex;flex-direction:column;align-items:center;gap:2px">{t("查了：个人",12,T["t2"])}{t("没查：隐藏文件夹、开发缓存",12,T["t2"])}</div>'+row(btn('换个目录…',T,'p'),btn('搜网页',T)),168))),
    ],3,1180,369)
ROWS=[
[f(e_setup,L,'SearchSetup','搜索 · 刚打开，还没选目录'),f(e_pins,L,'SearchPinned','搜索 · 固定的东西')],
[f(e_filter,L,'SearchFilter','搜索 · 筛选'),f(e_image,L,'SearchImage','搜索 · 图片的更多动作')],
[f(e_states,L,'SearchExtraStates','搜索补充的状态')],
[f(e_maybe,L,'SearchMaybe','搜索 · 算数与网页')],
[f(e_setup,D,'SearchSetupDark','搜索 · 刚打开，还没选目录'),f(e_pins,D,'SearchPinnedDark','搜索 · 固定的东西')],
[f(e_filter,D,'SearchFilterDark','搜索 · 筛选'),f(e_image,D,'SearchImageDark','搜索 · 图片的更多动作')],
[f(e_states,D,'SearchExtraStatesDark','搜索补充的状态')],
[f(e_maybe,D,'SearchMaybeDark','搜索 · 算数与网页')],
]
