from ui import *
I['alpha']='<circle cx="12" cy="12" r="8"/><path d="M12 4a8 8 0 0 1 0 16z" fill="currentColor" stroke="none"/>'
def desk(w,h,dim=False):
    """一个中性桌面：两个应用窗口，内容是合成的。"""
    def ln(x,c='#33363B',z=13,s=''): return f'<div style="font:400 {z}px/1.7 ui-monospace,Menlo,monospace;color:{c};white-space:nowrap;{s}">{x}</div>'
    a=''.join(ln(x,c) for x,c in [('$ deploy --env staging','#33363B'),('连接 10.0.0.12 …','#6A6E75'),('登录失败：密码不正确','#B3261E'),('账号 test-9527@example.invalid','#33363B'),('error 401  request 8f2c-11','#B3261E'),('重试 1/3 …','#6A6E75'),('重试 2/3 …','#6A6E75'),('已放弃','#33363B')])
    b=''.join(f'<div style="height:10px;border-radius:3px;background:#DDE1E6;width:{x}%"></div>' for x in (72,90,84,60,88,40,76,92,55))
    win=lambda x,y,ww,hh,ti,c:f'<div style="position:absolute;left:{x}px;top:{y}px;width:{ww}px;height:{hh}px;background:#fff;border-radius:11px;box-shadow:0 14px 40px rgba(10,20,40,.25);overflow:hidden"><div style="height:34px;background:#F0F1F3;display:flex;align-items:center;padding:0 12px;gap:12px">{lights(L)}<span style="font-size:12px;color:#55595F">{ti}</span></div><div style="padding:16px 20px">{c}</div></div>'
    return f'<div data-clip="1" style="position:absolute;inset:0;background:#7F95A8">{win(int(w*.07),int(h*.12),430,360,"方案.md",col(b,gap=16) if False else "<div style=display:flex;flex-direction:column;gap:16px>"+b+"</div>")}{win(int(w*.36),int(h*.2),620,380,"终端",a)}</div>'
def tool(T,n,aria,on=False,s=18,w=36): return f'<button aria-label="{aria}" title="{aria}" {"aria-pressed=true" if on else ""} style="flex:none;width:{w}px;height:32px;border:0;border-radius:8px;display:inline-flex;align-items:center;justify-content:center;{"background:"+T["acc"]+";color:"+T["onacc"] if on else "background:transparent;color:"+T["tx"]}">{ic(n,s)}</button>'
def vr(T): return f'<span style="width:1px;height:20px;background:{T["sep"]};margin:0 4px"></span>'
def badge(x,T,s=''): return f'<span style="display:inline-flex;align-items:center;gap:8px;height:26px;padding:0 10px;border-radius:7px;background:{T["glass"]};color:{T["tx"]};font-size:12px;font-variant-numeric:tabular-nums;box-shadow:0 2px 10px rgba(0,0,0,.25);{s}">{x}</span>'
def bar(T,inner,s=''): return f'<div role="toolbar" aria-label="截图" style="display:flex;align-items:center;gap:2px;height:44px;padding:0 6px;box-sizing:border-box;border-radius:12px;background:{T["glass"]};color:{T["tx"]};box-shadow:0 8px 28px rgba(0,0,0,.35);{s}">{inner}</div>'
# 角标整个画在选区外，不盖要截的像素
CORN=lambda c,w=4,l=22:''.join(f'<span style="position:absolute;{a}:-{w}px;{b}:-{w}px;width:{l}px;height:{l}px;border-{a}:{w}px solid {c};border-{b}:{w}px solid {c};border-{a}-{b}-radius:6px"></span>' for a in('top','bottom') for b in('left','right'))
def CROSS(x,y): return f'<svg aria-hidden="true" style="position:absolute;left:{x}px;top:{y}px" width="28" height="28" viewBox="0 0 28 28"><path d="M14 3v22M3 14h22" stroke="#fff" stroke-width="3.400"/><path d="M14 4v20M4 14h20" stroke="#111" stroke-width="1.400"/></svg>' # 系统十字光标
# 直线、椭圆与录制的图标在 f_long 里，出图前它总已载入
SHOT_TOOLS=[[('pen','画笔'),('hl','荧光笔'),('mosaic','马赛克'),('redact','遮挡'),('arrow','箭头'),('longLine','直线'),('rect','矩形'),('longOval','椭圆'),('text','文字'),('num','编号'),('crop','裁剪')],
 [('ocr','识字'),('trans','翻译'),('pin','钉住')],[('long','长截图'),('longCam','录屏'),('longGif','录动图')],[('save','保存…'),(3,'3 秒后重拍'),(5,'5 秒后重拍')]]
def tools(T,n=99):
    """截图工具栏。n：摆得下几个，其余收进「更多」。"""
    one=lambda i,a:tool(T,i,a) if isinstance(i,str) else btn(f'{i} 秒',T,'plain',aria=a,s='height:32px;padding:0 9px;border-radius:8px')
    out=[]
    for g in SHOT_TOOLS:
        if g[:n]: out.append(''.join(one(*x) for x in g[:n]))
        if n<len(g): out[-1]+=tool(T,'more','更多'); break
        n-=len(g)
    return vr(T).join(out)+vr(T)+tool(T,'x','取消')+btn('复制 ⏎',T,'p',s='height:32px;margin-left:4px')
def sel_box(x,y,w,h,inner=''):
    return f'<div style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;box-shadow:0 0 0 1.5px {BR},0 0 0 2.500px rgba(27,26,23,.55),0 0 0 4000px rgba(12,14,18,.5);border-radius:2px">{CORN(BR)}{inner}</div>'
def capture(T,file,title):
    w,h=1200,720; x,y,ww,hh=438,212,470,120
    page(file,title,w,h,desk(w,h)+f'<div data-clip="1" style="position:absolute;inset:0;overflow:hidden">{sel_box(x,y,ww,hh)}</div><div style="position:absolute;left:{x}px;top:{y-38}px">{badge("940 × 240",T)}</div><div style="position:absolute;right:10px;top:{y+hh+14}px">{bar(T,tools(T))}</div>','#7F95A8')
def capture0(T,file,title):
    w,h=1200,720
    # 放大镜：11×9 格，每格 12 点就是一个像素，黄框正好框住中心格
    cell=''.join(f'<path d="{d}" stroke="#DADDE1" stroke-width="1"/>' for d in [f'M{x*12} 0v108' for x in range(1,11)]+[f'M0 {y*12}h132' for y in range(1,9)])
    lp=f'<div style="position:absolute;left:640px;top:330px;width:132px;border-radius:12px;overflow:hidden;background:{T["glass"]};box-shadow:0 8px 28px rgba(0,0,0,.35)"><svg aria-hidden="true" width="132" height="108" viewBox="0 0 132 108" style="display:block;background:#fff">{cell}<rect x="58.500" y="46.500" width="15" height="15" fill="none" stroke="{INK}" stroke-width="1"/><rect x="59" y="47" width="14" height="14" fill="none" stroke="{BR}" stroke-width="2"/></svg><div style="height:26px;display:flex;align-items:center;justify-content:center;font-size:12px;color:{T["tx"]};font-variant-numeric:tabular-nums">1240, 612</div></div>{CROSS(606,296)}'
    page(file,title,w,h,desk(w,h)+f'<div style="position:absolute;inset:0;background:rgba(12,14,18,.5)"></div>{lp}<div style="position:absolute;left:0;right:0;top:28px;display:flex;justify-content:center">{badge("拖动框选 <span style=color:"+T["t2"]+">Esc 取消</span>",T,"height:30px;font-size:13px")}</div>','#7F95A8')
def shot_img(edit=True):
    a=[('登录失败：密码不正确',"background:linear-gradient(transparent 12%,rgba(255,214,0,.5) 12% 88%,transparent 88%)" if edit else ''),]
    red=f'<span style="display:inline-block;width:252px;height:24px;background:#111;vertical-align:middle"></span>' if edit else 'test-9527@example.invalid'
    return f'<div style="position:absolute;inset:0;background:#fff;padding:30px 34px;box-sizing:border-box;font:400 19px/2.1 ui-monospace,Menlo,monospace;color:#33363B;white-space:nowrap"><div><span style="color:#B3261E;{a[0][1]}">登录失败：密码不正确</span></div><div>账号 {red}</div><div>error 401 request 8f2c-11</div><div style="color:#6A6E75">重试 1/3 …</div></div>'
def editor(T,file,title,mode='ok'):
    cols=['#E5352B','#F28C18','#F5C400','#22A352','#1F6FE5','#8A3FD1','#111111','#FFFFFF']
    sw_=row(*[f'<button aria-label="{n}" style="flex:none;width:22px;height:22px;border-radius:50%;border:1px solid {T["t3"]};padding:0;background:{c};{"box-shadow:0 0 0 2px "+T["win"]+",0 0 0 4px "+T["acc"] if i==0 else ""}"></button>' for i,(c,n) in enumerate(zip(cols,'红 橙 黄 绿 蓝 紫 黑 白'.split()))],gap=9)
    width=row(*[f'<button aria-label="{n}" style="flex:none;width:30px;height:28px;border:0;border-radius:7px;display:flex;align-items:center;justify-content:center;background:{T["ctl2"] if i==1 else "transparent"}"><span style="width:16px;height:{z}px;border-radius:3px;background:{T["tx"]}"></span></button>' for i,(z,n) in enumerate([(2,'细'),(4,'中'),(7,'粗')])],gap=2)
    top=f'<div role="toolbar" aria-label="工具" style="height:52px;flex:none;background:{T["bar"]};border-bottom:1px solid {T["sep"]};display:flex;align-items:center;gap:2px;padding:0 12px 0 16px;box-sizing:border-box">{lights(T)}<span style="width:14px"></span>'+''.join(tool(T,i,n,n=='箭头') for i,n in [('ptr','选择'),('pen','画笔'),('hl','荧光笔'),('mosaic','马赛克'),('redact','遮挡'),('arrow','箭头'),('longLine','直线'),('rect','矩形'),('longOval','椭圆'),('text','文字'),('num','编号'),('crop','裁剪')])+SP+tool(T,'undo','撤销')+tool(T,'redo','重做')+vr(T)+tool(T,'ocr','识字')+tool(T,'trans','翻译')+tool(T,'pin','钉住')+tool(T,'save','保存')+tool(T,'more','更多')+(btn('复制',T,'p',s='height:32px;margin-left:6px') if mode!='busy' else btn('复制中',T,'',s='height:32px;margin-left:6px;opacity:.6'))+'</div>'
    st=f'<div style="position:absolute;left:50%;top:14px;transform:translateX(-50%);display:flex;align-items:center;gap:18px;height:42px;padding:0 14px;border-radius:12px;background:{T["glass"]};box-shadow:0 4px 18px rgba(0,0,0,.18),0 0 0 1px {T["sep"]}">{sw_}<span style="width:1px;height:20px;background:{T["sep"]}"></span>{width}</div>'
    arrow='<svg aria-hidden="true" style="position:absolute;left:400px;top:70px" width="230" height="110" viewBox="0 0 230 110"><path d="M212 96L26 18" stroke="#E5352B" stroke-width="4" stroke-linecap="round"/><path d="M10 11l34 0-13 28z" fill="#E5352B" stroke="#E5352B" stroke-width="3" stroke-linejoin="round"/><circle cx="212" cy="96" r="6" fill="#fff" stroke="#1F6FE5" stroke-width="2.5"/><circle cx="14" cy="13" r="6" fill="#fff" stroke="#1F6FE5" stroke-width="2.5"/></svg>'
    zoom=f'<div style="position:absolute;right:14px;bottom:14px;display:flex;align-items:center;height:32px;border-radius:9px;background:{T["glass"]};box-shadow:0 2px 10px rgba(0,0,0,.16),0 0 0 1px {T["sep"]};color:{T["tx"]}">{tool(T,"minus","缩小",s=14,w=30)}<span style="font-size:12px;width:40px;text-align:center;font-variant-numeric:tabular-nums">100%</span>{tool(T,"plus","放大",s=14,w=30)}</div>'
    note={'ok':'','done':f'<div role="status" style="position:absolute;left:50%;bottom:14px;transform:translateX(-50%)">{badge(ic("check",15,T["ok"],2.4)+"已复制",T,"height:32px;font-size:13px")}</div>','bad':f'<div role="alert" style="position:absolute;left:50%;bottom:14px;transform:translateX(-50%);display:flex;align-items:center;gap:10px;height:40px;padding:0 6px 0 12px;border-radius:10px;background:{T["glass"]};box-shadow:0 4px 18px rgba(0,0,0,.25);font-size:13px;color:{T["tx"]}">{ic("warn",17,T["bad"])}没有保存：磁盘已满{btn("换个位置…",T)}{btn("重试",T)}</div>'}[mode]
    inner=f'<div style="display:flex;flex-direction:column;width:100%">{top}<div style="flex:1 1 0;position:relative;background:{T["canvas"]}"><div style="position:absolute;left:127px;top:92px;width:660px;height:240px;box-shadow:0 2px 14px rgba(0,0,0,.2)">{shot_img()}{arrow}</div>{st}{zoom}{note}</div></div>'
    page(file,title,980,600,window(T,inner,914,500,33,44),'#C9CDD3' if T is L else '#0E0F12')
def pins(T,file,title):
    a=f'<div style="position:absolute;left:60px;top:70px;width:470px;height:172px;box-shadow:0 14px 40px rgba(0,0,0,.35);border-radius:8px;overflow:hidden"><div style="transform:scale(.712);transform-origin:0 0;position:absolute;width:660px;height:242px" data-clip="1">{shot_img()}</div></div><div style="position:absolute;left:60px;top:250px;display:flex">{bar(T,tool(T,"alpha","不透明度")+vr(T)+tool(T,"edit","编辑")+tool(T,"copy","复制")+tool(T,"more","更多")+vr(T)+tool(T,"x","关闭"))}</div>'
    b=f'<div style="position:absolute;left:580px;top:120px;width:270px;box-sizing:border-box;padding:18px 20px;border-radius:8px;background:{T["win"]};color:{T["tx"]};box-shadow:0 14px 40px rgba(0,0,0,.35);font-size:15px;line-height:1.6">Login failed: incorrect password<div style="color:{T["t2"]};margin-top:6px">登录失败：密码不正确</div></div>'
    page(file,title,900,360,f'{a}{b}','#7F95A8' if T is L else '#26313B')
def alert(T,icon,h,txt,bs,w=380,extra=''):
    return f'<div role="alertdialog" aria-label="{h}" style="width:{w}px;box-sizing:border-box;padding:22px;border-radius:16px;background:{T["glass"]};color:{T["tx"]};box-shadow:{T["shadow"]};display:flex;flex-direction:column;gap:14px">{row(icon,col(t(h,15,"",600),t(txt,13,T["t2"]) if txt else "",gap=4,s="flex:1 1 0;min-width:0"),gap=14,al="flex-start")}{extra}{row(SP,*bs)}</div>'
def dialogs(T,file,title):
    demo=f'<div role="img" aria-label="在系统设置里打开 {NAME} 的开关" style="border-radius:10px;background:{T["ctl"]};height:52px;padding:0 14px;display:flex;align-items:center;gap:11px">{APPICON(28,T)}{t(NAME,13,"",500)}{SP}{sw(1,T,"示意",small=True)}</div>'
    a1=alert(T,APPICON(44,T),'允许录屏','截图时才读取屏幕。<br>在「录屏与系统录音」里打开。',[btn('以后',T),btn('打开系统设置',T,'p')],extra=demo)
    a2=alert(T,APPICON(44,T),'保存这张贴图？','不保存就会丢失。',[btn('不保存',T,'bad'),btn('取消',T),btn('保存…',T,'p')])
    a3=alert(T,APPICON(44,T),'清除剪贴板历史？','共 128 条，其中 6 条收藏。删除后无法找回。',[btn('取消',T),btn('全部删除',T,'bad'),btn('只删未收藏的',T,'bad')])
    a4=alert(T,ic('warn',40,T['bad'],1.5),'没截到图','显示器断开或屏幕已锁定。',[btn('关闭',T,'p')])
    g=f'<div style="padding:40px;display:grid;grid-template-columns:repeat(2,380px);gap:36px;align-items:start">{col(a1,a4,gap=36)}{col(a2,a3,gap=36)}</div>'
    page(file,title,876,460,g,'#C9CDD3' if T is L else '#0E0F12')
def states(T,file,title):
    def cell(n,x): return f'<div style="display:flex;flex-direction:column;gap:10px"><span style="font-size:12px;color:#55585E">{n}</span>{x}</div>'
    r=lambda *a:f'<div style="background:{T["win"]};border-radius:10px;height:48px;padding:0 14px;display:flex;align-items:center;gap:10px;color:{T["tx"]}">{"".join(a)}</div>'
    spin=f'<svg role="img" aria-label="进行中" width="16" height="16" viewBox="0 0 16 16" style="flex:none"><circle cx="8" cy="8" r="6" fill="none" stroke="{T["ctl2"]}" stroke-width="2"/><path d="M8 2a6 6 0 0 1 6 6" fill="none" stroke="{T["t2"]}" stroke-width="2" stroke-linecap="round"/></svg>'
    nm=lambda i,n,off=0:ic(i,17,T['t3'] if off else T['tx'])+t(n,13,T['t2'] if off else T['tx'],500)
    ps=[cell('正常',r(nm('shot','截图'),SP,sw(1,T,'截图',small=True))),
        cell('关闭',r(nm('shot','截图',1),SP,sw(0,T,'截图',small=True))),
        cell('正在停止',r(nm('shot','截图'),SP,t('正在停止',12,T['t2']),spin,sw(0,T,'截图',True,True))),
        cell('缺权限',r(nm('shot','截图'),SP,ic('warn',16,T['warn']),btn('去允许',T,'p'),sw(1,T,'截图',small=True))),
        cell('出错',r(nm('shot','截图'),t('没有停干净',12,T['bad']),SP,btn('重试',T))),
        cell('设置损坏',r(nm('shot','截图'),t('设置读不出来',12,T['bad']),SP,btn('重置…',T),sw(1,T,'截图',small=True)))]
    ps+=[cell('选区：正在复制',bar(T,f'<span style="padding:0 8px;display:flex;gap:9px;align-items:center;font-size:13px">{spin}正在复制</span>{SP}{tool(T,"x","取消")}')),
        cell('选区：复制失败，出现在工具栏下方',bar(T,f'<span style="padding:0 8px;display:flex;gap:9px;align-items:center;font-size:13px">{ic("warn",17,T["bad"])}没有复制</span>{SP}{btn("重试",T,"p")}{tool(T,"x","收起")}')),
        cell('选区：窗口关闭，自动回到选择',f'<div style="display:flex">{badge("窗口已关闭 <span style=color:"+T["t2"]+">点按窗口重选</span>",T,"height:30px;font-size:13px")}</div>'),
        cell('选区：重复触发',bar(T,f'<span style="padding:0 8px;font-size:13px">先完成这次截图</span>{SP}{tool(T,"x","取消")}')),
        cell('快捷键被占用',r(ic('shot',17,T['t2'])+t('区域截图',13),SP,ic('warn',16,T['warn']),t('已被占用',12,T['warn'],500),cap('⌃⌘S',T))),
        cell('倒计时',f'<div style="align-self:flex-start;display:flex;align-items:center;gap:6px;height:56px;padding:0 10px 0 8px;border-radius:28px;background:{T["glass"]};color:{T["tx"]};box-shadow:0 8px 28px rgba(0,0,0,.3)"><svg role="img" aria-label="3 秒后截图" width="42" height="42" viewBox="0 0 42 42"><circle cx="21" cy="21" r="18" fill="none" stroke="{T["ctl2"]}" stroke-width="4"/><path d="M21 3a18 18 0 1 1-15.600 27" fill="none" stroke="{BR}" stroke-width="4" stroke-linecap="round"/><text x="21" y="27" text-anchor="middle" font-size="18" font-weight="600" fill="{T["tx"]}">3</text></svg>{tool(T,"x","取消")}</div>'),
        cell('搜索：没有结果',f'<div style="background:{T["glass"]};border-radius:12px;height:86px;color:{T["t2"]};display:flex;align-items:center;justify-content:center;gap:12px;font-size:14px">没有结果{btn("搜索范围…",T)}</div>'),
        cell('恢复模式',f'<div style="background:{T["warnbg"]};border-radius:10px;min-height:48px;padding:0 8px 0 14px;display:flex;align-items:center;gap:10px;color:{T["warn"]}">{ic("warn",18)}{t("恢复模式，功能都没有运行",13,T["tx"],500)}{SP}{btn("正常启动",T,"p")}</div>')]
    page(file,title,1100,620,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:30px 32px;align-items:start">{"".join(ps)}</div>','#D3D6DA' if T is L else '#B9BDC4')
