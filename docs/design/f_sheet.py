from f_keys import *
import f_keys as K
# 快捷键整表：把「全部快捷键」从搜索列表改成铺满屏幕的多栏表。规格见 specs/shortcut-sheet/spec.md。
# 尺寸与分栏照规格第 3、4 节：先用最大的一档，放不下再换小一档，仍放不下就横向滚动。
TIER={'特大':(30,38,304,16,19),'大':(26,34,264,14,17),'中':(23,30,232,13,15),'小':(20,27,204,12,14)}   # 行高、组标题高、栏宽、行字号、标题字号
PAD,FOOT,GAP,FLOOR=16,40,8,320
# ---- 内容：全是虚构例子。一条是（键，名称，是否灰）
def g(n,*r): return (n,[(x.split(' ',1)[0],x.split(' ',1)[1].rstrip('-'),x.endswith('-')) for x in r])
APPG=[
 g(APP,'⌘, 设置…','⌘H 隐藏画板','⌥⌘H 隐藏其他','⌘Q 退出画板'),
 g('文件','⌘N 新建','⇧⌘N 从模板新建…','⌘O 打开…','⌘W 关闭','⌥⌘W 关闭全部','⌘S 保存','⇧⌘S 另存为…','⇧⌘E 导出…-','⌥⇧⌘E 导出所选…-','⌘P 打印…'),
 g('编辑','⌘Z 撤销-','⇧⌘Z 重做-','⌘X 剪切-','⌘C 拷贝-','⌥⌘C 复制样式-','⌘V 粘贴','⌥⌘V 粘贴样式-','⌘D 再制-','⌘A 全选','⌃⌘A 全选同类-'),
 g('查找','⌘F 查找…','⌘G 查找下一个-','⇧⌘G 查找上一个-','⌘E 用所选内容查找-'),
 g('插入','R 矩形','O 椭圆','L 直线','T 文字','P 钢笔','⇧⌘K 图片…'),
 g('文字','⌘B 粗体-','⌘I 斜体-','⌘U 下划线-','⇧⌘> 放大字号-','⇧⌘< 缩小字号-'),
 g('排列','⌘] 上移一层-','⌘[ 下移一层-','⌥⌘] 移到最前-','⌥⌘[ 移到最后-','⌘G 编组-','⇧⌘U 取消编组-','⌘L 锁定-'),
 g('对齐','⌥A 左对齐-','⌥D 右对齐-','⌥H 水平居中-','⌥W 顶对齐-','⌥S 底对齐-','⌥V 垂直居中-'),
 g('显示','⌘+ 放大','⌘- 缩小','⌘0 适合窗口','⌘1 实际大小','⌘\' 网格','⌘; 参考线','⌥⌘1 图层栏','⌥⌘2 属性栏','🌐F 进入全屏幕'),
 g('窗口','⌘M 最小化','⌥⌘M 全部最小化','⌃⇥ 下一个标签页-','⌃⇧⇥ 上一个标签页-'),
 g('帮助','⌘? 画板帮助'),
]
OWN=g(NAME,'⌃⌘J 搜索','⌥⌘V 剪贴板历史','⌃⌘A 区域截图','⇧⌘2 窗口截图','⌃⌘P 从剪贴板钉住','⌃⌘O 截图 OCR')
FIX=g('Popdo 固定按键','⏎ 复制 · 截图选区','⌘S 保存 · 截图选区','⇥ 换屏 · 截图选区','⌘K 更多动作 · 搜索','⌘W 关闭 · 贴图')
SYS=g('系统','⌃↑ 调度中心','⌃↓ 应用程序窗口','⌃← 向左移动一个空间','⌃→ 向右移动一个空间','⇧⌘3 存储屏幕图片','⇧⌘4 存储所选区域','⇧⌘5 截屏和录制选项','⌘空格 显示聚焦搜索')
CONF=('冲突',[('⌃↓','窗口截图','warn','「应用程序窗口」在用'),('⌃⌘V','剪贴板历史','warn','已被占用')])
tall=lambda r,row: row*2-6 if len(r)>3 else row   # 冲突行两行高：第二行写原因
def fill(gs,H,row,head,whole=True):
    """从上往下填，满了换栏。whole：一组尽量不拆；拆的时候标题后面至少跟两行，下一栏重复标题。"""
    cs,y=[[]],0
    for n,rs in gs:
        first=GAP if y else 0; need=head+sum(tall(r,row) for r in (rs if whole and head+sum(tall(r,row) for r in rs)<=H else rs[:2]))
        if y and y+first+need>H: cs.append([]); y=first=0
        cs[-1].append(('h',n,first)); y+=first+head
        for r in rs:
            if y+tall(r,row)>H: cs.append([('h',n,0)]); y=head
            cs[-1].append(('r',r)); y+=tall(r,row)
    return cs
def plan(gs,W,H,tier='大'):
    """同一档里栏数用满，再把高度压到刚好放得下，各栏长短相近。"""
    row,head,cw,*_=TIER[tier]; n=int((W-2*PAD)//cw); h=H
    whole=len(fill(gs,H,row,head))<=n
    while h>FLOOR and len(fill(gs,h-10,row,head,whole))<=n: h-=10
    return fill(gs,h,row,head,whole),h,n
def keyc(T,k,z,c):
    """键不画框：几十个框挤在一起反而看不清。修饰键与主键分两段，主键对齐成一列。"""
    m=''.join(x for x in k if x in '⌃⌥⇧⌘🌐') if len(k)>1 else ''; b=k[len(m):] if m else k
    mm=m.replace('🌐',''); glb=GLB if '🌐' in m else ''
    return f'<span style="width:{62 if z>12 else 54}px;flex:none;display:flex;justify-content:flex-end;align-items:center;font-size:{z}px;letter-spacing:1px;color:{c}">{glb}{mm}</span><span style="min-width:{24 if len(b)<2 else 30}px;flex:none;text-align:center;font-size:{z}px;font-weight:600;color:{c}">{b}</span>'
def more_(T): return f'<button style="border:0;background:transparent;padding:0;display:flex;align-items:center;gap:6px;font:inherit;color:{T["t2"]}">{t("固定按键、系统",12)}{ic("right",12,T["t2"],2)}</button>'
def sheet(T,gs,W,H,tier='大',hit=None,right='',left='',w=0,sel='',ask='',hold=False):
    row,head,cw,z,hz=TIER[tier]; cs,h,n=plan(gs,W,H,tier); o=''
    if ask: o=f'<div style="width:{cw*2}px;flex:none;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:12px">{ask}</div>'
    for i,c in enumerate(cs):
        x=''
        for it in c:
            if it[0]=='h':
                bad=it[1]=='冲突'; ico=appi(hz+3)+' ' if it[1]==APP else ''
                x+=f'<div role="heading" style="margin-top:{it[2]}px;height:{head}px;box-sizing:border-box;padding:0 8px 4px;display:flex;align-items:flex-end;gap:7px;color:{T["warn"] if bad else T["tx"]};border-bottom:1px solid {T["sep"]}">{ic("warn",hz-1,T["warn"]) if bad else ico}{t(it[1],hz,"",600,"white-space:nowrap")}</div>'
            else:
                k,nm,d,*why=it[1]; off=hit is not None and nm not in hit
                col=T['warn'] if d=='warn' else T['t3'] if d else T['tx']
                on=hit is not None and not off
                nmx=f'<span style="font-size:{z}px;color:{T["tx"] if d=="warn" else col};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{nm}</span>'
                body=f'<div style="flex:1 1 0;min-width:0;display:flex;flex-direction:column;gap:1px">{nmx}{t(why[0],z-2,T["warn"],500,"white-space:nowrap")}</div>' if why else f'<div style="flex:1 1 0;min-width:0;display:flex">{nmx}</div>'
                x+=f'<div style="height:{tall(it[1],row)}px;box-sizing:border-box;padding:{4 if why else 0}px 8px 0 0;display:flex;align-items:{"flex-start" if why else "center"};gap:8px;border-radius:6px;{"opacity:.22;" if off else ""}{"background:"+T["ctl"]+";" if on or (sel and nm==sel) else ""}">{keyc(T,k,z,T["tx"] if d=="warn" else col)}{body}</div>'
        o+=f'<div style="width:{cw}px;flex:none;box-sizing:border-box;padding:0 8px;{"border-left:1px solid "+T["sep"] if i or ask else ""}">{x}</div>'
    f=f'<div style="height:{FOOT}px;box-sizing:border-box;padding:0 18px;display:flex;align-items:center;gap:10px;border-top:1px solid {T["sep"]};color:{T["t2"]}">{left or t("打字查找",12,T["t3"])}{SP}{right or more_(T)}{"" if hold else ib(T,"key","按键查找",16,30)}</div>'
    pw=w or 2*PAD+cw*(len(cs)+(2 if ask else 0))
    return f'<div role="dialog" aria-label="全部快捷键" style="width:{pw}px;border-radius:16px;overflow:hidden;background:{SOLID(T)};box-shadow:{T["shadow"]};color:{T["tx"]}"><div style="padding:{PAD}px;height:{h+2*PAD}px;box-sizing:border-box;display:flex">{o}</div>{f}</div>',pw,h+2*PAD+FOOT
SW,SH=1440,900
def scene(T,file,title,gs,tier='大',**k):
    p,pw,ph=sheet(T,gs,SW-48,SH-30-48-FOOT-2*PAD,tier,**k)
    menus=f'<div style="position:absolute;left:0;top:0;height:30px;display:flex;align-items:center;gap:20px;padding:0 18px;color:{T["tx"]};font-size:13px;white-space:nowrap"><span style="font-weight:600">{APP}</span>'+''.join(f'<span>{x}</span>' for x in('文件','编辑','插入','文字','排列','显示','窗口','帮助'))+'</div>'
    b=W.awin(T,120,70,1200,700,'未命名.画板')+f'<div style="position:absolute;left:{(SW-pw)//2}px;top:{30+(SH-30-ph)//2}px">{p}</div>'
    page(file,title,SW,SH,W.desktop(T,b,SW,SH,hot=False,top=menus),W.WALL(T))
ALL=APPG+[OWN]
def full(T,file,title): scene(T,file,title,ALL)
def typing(T,file,title):
    hit={'放大字号','放大'}
    scene(T,file,title,ALL,hit=hit,left=f'<span style="display:inline-flex;align-items:center;gap:6px;height:24px;padding:0 9px;border-radius:7px;background:{T["ctl"]};color:{T["tx"]};font-size:13px">{ic("search",13,T["t2"])}放大<span style="width:1.500px;height:14px;background:{T["acc"]}"></span></span>'+t('2 项',12,T['t2']),right=t('Esc 清除',12,T['t2']))
def conf(T,file,title): scene(T,file,title,APPG+[CONF,(NAME,[r for r in OWN[1] if r[1] not in ('窗口截图','剪贴板历史')])],left=wm(T,'2 个快捷键没生效'),right=go(T,'去修改'),sel='窗口截图')
def end(T,file,title):
    # 向右滚到底：当前应用、Popdo 之后是固定按键与系统，最末一句查不到
    scene(T,file,title,APPG[8:]+[OWN,FIX,SYS],left=t('打字查找',12,T['t3']),right=t('其他应用的全局快捷键查不到',12,T['t3']))
def states(T,file,title):
    pn=lambda gs,H=360,**k: sheet(T,gs,900,H,'小',**k)[0]
    one=lambda x,h=150: f'<div style="width:420px;border-radius:16px;overflow:hidden;background:{SOLID(T)};box-shadow:{T["shadow"]};color:{T["tx"]}"><div style="height:{h}px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:12px">{x}</div></div>'
    cells(T,file,title,[
     ('读菜单超过 0.3 秒',one(spin(T,20,'正在读取')+t(f'正在读取「{APP}」的菜单',13,T['t2']))),
     (f'读不了「{APP}」的菜单',one(appi(28)+t(f'读不了「{APP}」的菜单',13,T['tx'])+btn('重试',T))),
     ('没有「辅助功能」权限：自己的键照常列',sheet(T,[OWN],300,320,'小',ask=appi(28)+t(f'列出「{APP}」的快捷键',13,T['tx'],500)+t('需要「辅助功能」权限',12,T['t2'])+btn('去允许',T))[0]),
     ('按住显示：底栏只有一句',sheet(T,APPG[:2],440,320,'小',left=t('松开收起',12,T['t3']),right=' ',hold=True)[0]),
    ],2,1400,760)
def settings(T,file,title):
    a=group(T,kr(T,'keysCmd','全部快捷键',addk(T,'全部快捷键')),line(ic('key',17),t('长按 ⌘ 显示'),t('按住不放出现，松开收起',12,T['t2']),SP,sw(0,T,'长按 ⌘ 显示'),h=42))
    p=line(ic('win',17),t('辅助功能'),t('列出当前应用的快捷键',12,T['t2']),SP,t('用到时询问',12,T['t2']),h=42)
    setk(T,file,title,FEAT,h1(FEAT)+SP+sw(1,T,'开启'+FEAT),a+group(T,p,label='权限'),on=ON)
ROWS=[
[f(full,L,'SheetPanel','快捷键整表'),f(full,D,'SheetPanelDark','快捷键整表')],
[f(typing,L,'SheetFind','打字查找'),f(conf,L,'SheetConflict','有冲突'),f(end,L,'SheetEnd','向右滚到底')],
[f(states,L,'SheetStates','快捷键整表的状态'),f(settings,L,'SheetSettings','设置 · 查快捷键')],
]
