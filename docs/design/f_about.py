from f_base import *
# 关于页与升级。规格见 specs/about-update/spec.md 第 1、2、3、5、7 节。版本号、大小与时间都是示意。
NEW='0.3.0'; CUR='0.2.0'
PERM='更新后可能要重新允许权限'
EN={'关于':'About','查找':'Find','通用':'General','快捷键':'Keyboard Shortcuts','服务':'Services','权限与数据':'Permissions & Data','正在运行':'Running',
    '搜索':'Search','截图':'Screenshot','剪贴板':'Clipboard','识字':'Text Recognition','翻译':'Translate','语音输入':'Dictation','录制':'Recording','窗口':'Windows'}
def out(T,c='currentColor'): return ic('arrow',12,c)
def side_(T):
    """设置左侧栏：「通用」一组的最后一页是「关于」。"""
    b=f'<button aria-current="page" style="border:0;background:{T["sel"]};color:#fff;font:400 13px {FONT};height:30px;flex:none;padding:0 10px;border-radius:7px;display:flex;align-items:center;gap:9px;text-align:left;white-space:nowrap">{ic("base_info",17)}<span>关于</span></button>'
    d='<div style="height:1px;flex:none;'
    return side2(T,'关于').replace(d,b+d,1)
# ---- 页顶：图标、名称、版本、状态行与按钮
def status(T,x,c='t2'): return t(x,12,T[c],400,'font-variant-numeric:tabular-nums')
def warn(T,x): return row(ic('warn',15,T['warn']),t(x,12,T['warn'],500),gap=5)
def link(T,x): return f'<a style="display:inline-flex;align-items:center;gap:3px;color:{T["acc"]};font-size:12px;white-space:nowrap">{x}{out(T)}</a>'
def found(T,x=f'有新版本 {NEW} · 9.6 MB',more='更新内容'): return row(status(T,x,'tx'),link(T,more),gap=12)
def dim(x,T,kind=''): return btn(x,T,kind,s='opacity:.45').replace('<button ','<button aria-disabled="true" ',1)
def hero(T,line_='',button='',note=''):
    n=t(note,12,T['t2'],400,'text-align:right;max-width:200px') if note else ''
    left=col(t('Popdo',20,'',600),t(CUR,13,T['t2'],400,'user-select:text;font-variant-numeric:tabular-nums'),line_,gap=2,s='min-width:0')
    return row(appicon(64,T is D),left,SP,col(button,n,gap=6,s='align-items:flex-end;flex:none'),gap=16,s='min-height:72px')
def new(T): return hero(T,found(T),btn('更新',T,'p'),PERM)
# ---- 设置页
def aboutbody(T,head,auto,links):
    a=lambda x:line(t(x),SP,f'<span style="display:flex;color:{T["t2"]}">{out(T)}</span>')
    return head+group(T,line(t(auto),SP,sw(1,T,auto,small=True)))+group(T,*[a(x) for x in links])
def setpage(T,file,title):
    body=aboutbody(T,new(T),'自动检查更新',('更新记录','反馈问题'))
    page(file,title,900,640,window(T,side_(T)+pane(T,h1('关于'),body),820,560,40,40),BG(T))
def seten(T,file,title):
    head=hero(T,found(T,f'Version {NEW} available · 9.6 MB',"What’s New"),btn('Update',T,'p'),'You may need to grant permissions again after updating')
    body=aboutbody(T,head,'Check for updates automatically',('Release Notes','Report a Problem'))
    n=side_(T)
    for z,e in EN.items(): n=n.replace(f'<span>{z}</span>',f'<span>{e}</span>')
    n=n.replace('>查找<','>Find<').replace('aria-label="设置"','aria-label="Settings"')
    page(file,title,900,640,window(T,n+pane(T,h1('About'),body),820,560,40,40),BG(T))
# ---- 状态与错误：宽度与设置页里相同
def card(T,x): return f'<div style="background:{T["win"]};color:{T["tx"]};border-radius:10px;padding:12px">{x}</div>'
def states(T,file,title):
    chk_=btn('检查更新',T)
    bar=row(prog(T,42,180,'下载进度'),status(T,'42%'),gap=8,s='min-height:18px')
    S=[('没查过',hero(T,'',chk_)),
       ('正在查',hero(T,row(spin(T,13,'正在检查'),status(T,'正在检查…'),gap=6),dim('检查更新',T))),
       ('已是最新',hero(T,status(T,'已是最新 · 今天 09:12'),chk_)),
       ('有新版本',new(T)),
       ('正在下载',hero(T,bar,btn('取消',T))),
       ('已下载好（重新打开被拦下时）',hero(T,status(T,f'{NEW} 已下载','tx'),btn('重新打开并更新',T,'p'),PERM)),
       ('正在替换',hero(T,row(spin(T,13,'正在更新'),status(T,'正在更新…'),gap=6),dim('更新',T,'p'))),
       ('不能替换：目录写不进、从磁盘映像运行、改过包名、没有公钥',hero(T,found(T),btn('打开下载页',T,'p'),PERM))]
    cells(T,file,title,[(n,card(T,x)) for n,x in S],2,1288,656)
def errors(T,file,title):
    page_=lambda:btn('打开下载页',T); again=lambda:btn('再试一次',T)
    E=[('没有网络','没有网络',again()),
       ('限额用完','GitHub 限制了检查次数，1 小时后再试',''),
       ('读不到、格式不认得','读不到版本信息',page_()),
       ('验签或核对不过',f'{NEW} 没有通过核对，没有安装',page_()),
       ('磁盘不够','磁盘空间不够，要留出 40 MB',again()),
       ('系统太旧',f'{NEW} 需要 macOS 27',''),
       ('不让替换','系统不让 Popdo 替换自己',btn('在访达中显示新版本',T)),
       ('新版打不开',f'{NEW} 打不开，已退回 {CUR}',page_())]
    cells(T,file,title,[(n,card(T,hero(T,warn(T,x),b))) for n,x,b in E],2,1288,656)
# ---- 菜单：有新版本时「设置…」上面多一行
def menu(T,file,title):
    a=popm(T,[('search','搜索','⌃⌘J'),('shot','区域截图','⌃⌘S'),('ocr','截图识字',''),('trans','文字翻译',''),None,('more','全部工具','›'),('save',f'更新到 {NEW}',''),('gear','设置…',''),('power','退出','')],258,'position:absolute;right:74px;top:36px','菜单')
    page(file,title,440,340,mbar(T)+a,MB(T))
# ---- 首次打开：「开始」那一行多出「自动检查更新」，默认勾着
def first(T,file,title):
    a,b=fhead(T,'推荐')
    g=''.join(f'<button aria-pressed="{str(bool(o)).lower()}" style="height:74px;border-radius:10px;font:400 12px {FONT};display:flex;flex-direction:column;align-items:center;justify-content:center;gap:7px;{"border:2px solid "+T["acc"]+";background:"+T["win"]+";color:"+T["tx"] if o else "border:1px solid "+T["sep"]+";background:"+T["card"]+";color:"+T["t2"]}">{ic(i,21)}{n}</button>' for i,n,o in F)
    g=f'<div style="display:grid;grid-template-columns:repeat(4,1fr);gap:8px">{g}</div>'
    go=row(chk(T,True,'自动检查更新'),t('自动检查更新'),SP,btn('开始',T,'p',s='height:34px;padding:0 26px;font-size:14px'))
    inner=col(a,col(b,g,gap=12),group(T,fk(T,'搜索','⌃⌘J'),fk(T,'区域截图','⌃⌘S')),go,gap=20,s='padding:28px;width:100%;box-sizing:border-box')
    page(file,title,600,574,window(T,inner,520,484,40,44),BG(T))
def rows_(T,s): return [f(setpage,T,'AboutSet'+s,'设置 · 关于')]+([f(seten,T,'AboutSetEn','设置 · 关于 · 英文')] if not s else []),[f(states,T,'AboutStates'+s,'关于页的状态'),f(errors,T,'AboutErrors'+s,'检查与更新出错时')],[f(menu,T,'AboutMenu'+s,'菜单里的更新一行'),f(first,T,'AboutFirst'+s,'首次打开 · 自动检查更新')]
def f(fn,T,n,ti): return lambda:fn(T,n,ti)
ROWS=[*rows_(L,''),*rows_(D,'Dark')]
