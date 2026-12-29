from f_base import *
import f_keys as K
# 常用短语（specs/phrases）。内容全部虚构。设置页与表单照做出来的样子画。
I['phr']='<path d="M5 5.500v3.500M8.500 5.500v3.500M13 7h7M13 12h7M4 17.500h16"/>'
FEAT='常用短语'
ADDR='虚构市样例路 88 号 3 栋 1201'; OLD='示例县测试镇 6 组'; REPLY='您好，已经收到您的反馈，我们会尽快处理，处理完再告诉您。'
# ---- 搜索面板
def tag_(T,key,hot): return row(tagb(T,'短语',hot),cap(key,T,False,11) if key.startswith('⌘') else t(key,13,'#fff' if hot else T['t2']),gap=12,s='flex:none')
def ph(T,n,sub='',hot=False,key='⌘2'):
    c='#fff' if hot else T['t2']; h=50 if sub else 44
    mid_=f'<span style="display:flex;flex-direction:column;min-width:0;flex:1 1 0;white-space:nowrap;overflow:hidden">{t(n,14)}{t(sub,12,c,400,"overflow:hidden;text-overflow:ellipsis")}</span>'
    return f'<div role="option" aria-selected="{str(hot).lower()}" style="height:{h}px;box-sizing:border-box;padding:0 12px;border-radius:9px;display:flex;align-items:center;gap:12px;{"background:"+T["sel"]+";color:#fff" if hot else ""}">{B26(ic("phr",19))}{mid_}{tag_(T,key,hot)}</div>',h
def foot(T,left=''): return f'<div style="height:38px;padding:0 16px;display:flex;align-items:center;gap:8px;border-top:1px solid {T["sep"]};color:{T["t2"]}">{t(left,12) if left else ""}{SP}{cap("⌘K",T,False,11)}{t("更多动作",12)}</div>'
def search(T,file,title):
    x,v=body(T,ph(T,'公司地址',ADDR,True,'⏎'),ph(T,'老家地址',OLD))
    sp(T,file,title,qh(T,'地址',cat='应用'),x,80+60+v+39)
def states(T,file,title):
    P=lambda *a:PN(T,''.join(a)); Q=lambda v:qh(T,v,cat='应用'); B=lambda *a:body(T,*a)[0]
    cells(T,file,title,[
     ('只有内容命中：第二行从命中处之前起',P(Q('处理完'),B(ph(T,'客服回复','…反馈，我们会尽快处理，处理完再告诉您。',True,'⏎')),foot(T))),
     ('没起标题的只有一行',P(Q('测试镇'),B(ph(T,OLD,'',True,'⏎')),foot(T))),
     ('命中多于 5 条',P(Q('样例'),B(*[ph(T,f'样例 {i}',f'第 {i} 条虚构的内容',i==1,'⏎' if i==1 else f'⌘{i}') for i in range(1,6)]),foot(T,'短语只列出前 5 条'))),
     ('标题与输入完全相同：排到应用前面',P(Q('sj'),B(ph(T,'sj','示例号码 000-0000-0000',True,'⏎'),fo(T,'手记','应用程序',ico=app(T,'记','#B58A1E'))),foot(T))),
     ('更多动作',layer(T,acts(T,[('copy','复制','⏎','hot'),('edit','编辑…','')]),aria='动作')),
     ('短语读不出来',P(Q('地址'),f'<div style="padding:8px">{note(T,"warn","短语读不出来",btn("去设置",T))}</div>')),
    ],2,1288,880)
# ---- 设置
def sideP(T):
    """设置左侧栏：「截图」之后是「常用短语」，次序 15，在「剪贴板」之前。"""
    b=f'<button aria-current="page" style="border:0;background:{T["sel"]};color:#fff;font:400 13px {FONT};height:30px;flex:none;padding:0 10px;border-radius:7px;display:flex;align-items:center;gap:9px;text-align:left;white-space:nowrap">{ic("phr",17)}<span>{FEAT}</span></button>'
    s=K.sidek(T,FEAT); i=s.index('<span>剪贴板</span>'); i=s.rindex('<button ',0,i); return s[:i]+b+s[i:]
def head_(T): return row(t('短语',12,T['t2'],500),SP,ib(T,'plus','新建短语',s=15),s='padding:0 2px;margin-bottom:-12px')
def item(T,n,sub=''): return line(t(n,13,'',500,'flex:none;white-space:nowrap'),f'<span style="flex:1 1 0;min-width:0;font-size:12px;color:{T["t2"]};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{sub}</span>',tool(T,'base_trash','删除「'+n+'」',s=15,w=30))
def lst(T): return group(T,item(T,'公司地址',ADDR),item(T,'客服回复',REPLY))
def empty(T): return group(T,line(t('还没有短语'),SP,btn('新建…',T)))
def broken(T,x='短语读不出来',again=True): return f'<div role="status" style="background:{T["warnbg"]};border-radius:10px;min-height:48px;padding:6px 8px 6px 14px;box-sizing:border-box;display:flex;align-items:center;gap:10px;color:{T["warn"]}">{ic("warn",18)}{t(x,13,T["tx"],500)}{SP}{btn("在访达中显示",T)}{btn("重新开始…",T) if again else ""}</div>'
def setp(T,file,title,*b):
    keys=group(T,kr(T,'phr','新建短语…',addk(T,'新建短语…')))
    page(file,title,900,640,window(T,sideP(T)+pane(T,h1(FEAT)+SP+sw(1,T,'开启'+FEAT),''.join(b)+keys),820,560,40,40),BG(T))
def setok(T,file,title): setp(T,file,title,head_(T),lst(T))
def setempty(T,file,title): setp(T,file,title,head_(T),empty(T))
def setbad(T,file,title): setp(T,file,title,broken(T))
# ---- 表单
def box(T,v,foc=False,ghost=False,bad=False):
    b=f'{2 if foc or bad else 1}px solid {T["bad"] if bad else T["acc"] if foc else T["ctl2"]}'
    return f'<div role="textbox" aria-multiline="true" aria-label="内容" style="height:128px;box-sizing:border-box;padding:6px 9px;border-radius:7px;border:{b};background:{T["win"]};font-size:13px;line-height:1.5;white-space:pre-wrap;overflow:hidden">{v}</div>'
def err(T,x): return row(ic('warn',14,T['bad']),t(x,12,T['bad'],500),gap=5)
def form(T,ti,title_,text,save=True,over_='',fail=''):
    lab=lambda x:t(x,13,T['t2'],400,'flex:none;width:36px;text-align:right;line-height:28px')
    a=fld(T,title_ or '用内容第一行',ghost=not title_,bad=bool(over_),aria='标题')
    a=f'<div data-clip="1" style="flex:1 1 0;min-width:0;display:flex">{a}</div>' # 超长的标题在框里裁掉
    g=col(row(lab('标题'),a,gap=10),row(lab(''),err(T,over_),gap=10) if over_ else '',row(lab('内容'),f'<div style="flex:1 1 0;min-width:0">{box(T,text)}</div>',gap=10,al='flex-start'),row(lab(''),err(T,fail),gap=10) if fail else '',gap=10)
    ok=btn('保存',T,'p') if save else btn('保存',T,s='opacity:.45')
    return sheet_(T,ti,g,[SP,btn('取消',T),ok],420)
def forms(T,file,title):
    cells(T,file,title,[
     ('新建：内容空着，不能保存',form(T,'新建短语','','',False)),
     ('编辑',form(T,'编辑短语','公司地址',ADDR)),
     ('超出上限，又没存成：字还在',form(T,'编辑短语','公司地址'*18,ADDR,False,'超出 12 个字','没有保存：磁盘已满')),
    ],3,1396,450)
def ask(T,file,title):
    # 关着：垫上窗口底色，字换成次要色。整块半透明直接压在画板灰底上会看不清
    dim=lambda n,sub:line(t(n,13,T['t2'],500,'flex:none;white-space:nowrap'),f'<span style="flex:1 1 0;min-width:0;font-size:12px;color:{T["t3"]};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{sub}</span>',tool({**T,'tx':T['t3']},'base_trash','删除「'+n+'」',s=15,w=30))
    off=f'<div style="background:{T["win"]};border-radius:10px;padding:10px;display:flex;flex-direction:column;gap:6px">{row(t("短语",12,T["t3"],500),SP,ib({**T,"tx":T["t3"]},"plus","新建短语",s=15),s="padding:0 2px")}{group(T,dim("公司地址",ADDR),dim("客服回复",REPLY))}</div>'
    a=lambda h,x,*b:alert(T,APPICON(44,T),h,x,list(b))
    cells(T,file,title,[
     ('功能关着：照样列出，不能改',off),
     ('新版 Popdo 存的：只能去看文件',broken(T,'这些短语是新版 Popdo 存的',False)),
     ('删除',a('删除「公司地址」？','删除后无法找回。',btn('取消',T),btn('删除',T,'bad'))),
     ('改过再取消',a('不保存这条短语？','',btn('继续编辑',T),btn('不保存',T,'bad'))),
     ('重新开始',a('重新开始？','读不出来的文件会改名留在原处，短语从零条开始。',btn('取消',T),btn('重新开始',T,'p'))),
    ],2,1100,660)
def rows_(T,s): return [f(search,T,'PhraseSearch'+s,'搜索 · 短语'),f(states,T,'PhraseSearchStates'+s,'短语在搜索里的状态')],[f(setok,T,'PhraseSet'+s,'设置 · 常用短语'),f(setempty,T,'PhraseSetEmpty'+s,'设置 · 还没有短语'),f(setbad,T,'PhraseSetBad'+s,'设置 · 短语读不出来')],[f(forms,T,'PhraseForm'+s,'新建与编辑短语')],[f(ask,T,'PhraseAsk'+s,'关着、新版存的与询问')]
ROWS=[*rows_(L,''),*rows_(D,'Dark')]
