from ui2 import *
I.update({
'rec_area':'<path d="M4 8.500V6.500A1.500 1.500 0 0 1 5.500 5H8M11 5h2.500M16 5h2.500A1.500 1.500 0 0 1 20 6.500v2M20 11.500v1M20 15.500v2a1.500 1.500 0 0 1-1.500 1.500H16M13.500 19H11M8 19H5.500A1.500 1.500 0 0 1 4 17.500v-2M4 12.500v-1"/>',
'rec_cam':'<rect x="3" y="6.500" width="12.500" height="11" rx="2.200"/><path d="M15.500 11l5-3v8l-5-3"/>',
'rec_gif':'<rect x="3.500" y="8" width="13" height="11.500" rx="2"/><path d="M7 4.500h11.500a2 2 0 0 1 2 2V16M8.500 11.500l4 2.300-4 2.300z"/>',
'rec_spk':'<path d="M4 9.500h3.500L12 5.500v13l-4.500-4H4zM15 9.500a3.500 3.500 0 0 1 0 5M17.500 7a7 7 0 0 1 0 10"/>',
'rec_spkoff':'<path d="M4 9.500h3.500L12 5.500v13l-4.500-4H4zM15.500 9.500l5 5M20.500 9.500l-5 5"/>',
'rec_micoff':'<path d="M9 9v2.500a3 3 0 0 0 4.800 2.400M15 11V6.500a3 3 0 0 0-5.800-1M5.500 11.500a6.500 6.500 0 0 0 10.500 5.100M18.500 11.500a6.500 6.500 0 0 1-.6 2.700M12 18v3M4 4l16 16"/>',
'rec_pause':'<path d="M9 6.500v11M15 6.500v11" stroke-width="3"/>',
'rec_play':'<path d="M8 5.500l10.500 6.500L8 18.500z" fill="currentColor"/>',
'rec_trash':'<path d="M4.500 7h15M9 7V4.500h6V7M6.500 7l.9 12.500h9.200L17.500 7M10.500 10.500v5.500M13.500 10.500v5.500"/>',
'rec_ud':'<path d="M8.500 10L12 6.500l3.500 3.500M8.500 14l3.500 3.500 3.500-3.500"/>',
'rec_film':'<rect x="3.500" y="5" width="17" height="14" rx="2"/><path d="M8 5v14M16 5v14M3.500 9.700H8M3.500 14.300H8M16 9.700h4.500M16 14.300h4.500"/>',
})
NUM='font-variant-numeric:tabular-nums'
BGW=lambda T:'#C9CDD3' if T is L else '#0E0F12'
W,H=1200,720
TERM=(432,144,620,380); AREA=(404,128,676,412); GIFA=(432,188,480,270)

# ---- 小组件
def spin(T,s=16): return f'<svg role="img" aria-label="进行中" width="{s}" height="{s}" viewBox="0 0 16 16" style="flex:none"><circle cx="8" cy="8" r="6" fill="none" stroke="{T["ctl2"]}" stroke-width="2"/><path d="M8 2a6 6 0 0 1 6 6" fill="none" stroke="{T["t2"]}" stroke-width="2" stroke-linecap="round"/></svg>'
def seg(T,items,cur,aria,h=32,pad=12,s=''):
    x=''.join(f'<button aria-pressed="{str(n==cur).lower()}" style="flex:1 0 auto;height:{h-4}px;padding:0 {pad}px;border:0;border-radius:6px;white-space:nowrap;font:{500 if n==cur else 400} 13px {FONT};color:{T["tx"]};background:{(T["win"] if T is L else T["off"]) if n==cur else "transparent"};{"box-shadow:0 1px 3px rgba(0,0,0,.2)" if n==cur else ""}">{n}</button>' for n in items)
    return f'<div role="group" aria-label="{aria}" style="flex:none;display:flex;gap:2px;padding:2px;border-radius:8px;background:{T["ctl"]};{s}">{x}</div>'
def pop(T,x,aria,s=''): return f'<button aria-label="{aria}：{x}" style="flex:none;height:26px;padding:0 6px 0 10px;border:0;border-radius:7px;display:inline-flex;align-items:center;gap:6px;white-space:nowrap;font:400 13px {FONT};{NUM};background:{T["ctl"]};color:{T["tx"]};{s}">{x}{ic("rec_ud",14)}</button>'
def pick(T,n,aria,on): return tool(T,n,aria).replace('background:transparent',f'background:{T["ctl2"]}').replace('<button ','<button aria-pressed="true" ',1) if on else tool(T,n,aria)
def snd(T,kind,txt=''):
    n,i,o={'sys':('系统声音','rec_spk','rec_spkoff'),'mic':('麦克风','mic','rec_micoff')}[kind]
    if not txt: return tool(T,o,n+'：关')
    return f'<button aria-label="{n}：{txt}" aria-pressed="true" style="flex:none;height:32px;padding:0 6px 0 9px;border:0;border-radius:8px;display:inline-flex;align-items:center;gap:6px;white-space:nowrap;font:400 13px {FONT};background:{T["ctl2"]};color:{T["tx"]}">{ic(i,18)}{txt}{ic("rec_ud",14)}</button>'
def rbar(T,inner,s=''): return bar(T,inner,s).replace('aria-label="截图"','aria-label="录制"')
def dot(T,s=9): return f'<span style="flex:none;width:{s}px;height:{s}px;border-radius:50%;background:{T["bad"]}"></span>'
def level(T): return f'<span role="img" aria-label="麦克风音量" style="display:flex;align-items:center;gap:2px;height:18px">'+''.join(f'<span style="width:3px;height:{h}px;border-radius:2px;background:{T["tx"]}"></span>' for h in(6,12,16,9,5))+'</span>'
def at(x,y,c): return f'<div style="position:absolute;left:{x}px;top:{y}px">{c}</div>'
def mid(y,c): return f'<div style="position:absolute;left:0;right:0;top:{y}px;display:flex;justify-content:center">{c}</div>'
def dim(c): return f'<div data-clip="1" style="position:absolute;inset:0;overflow:hidden">{c}</div>'
def winbox(x,y,w,h): return f'<div style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;border-radius:11px;box-shadow:0 0 0 4px {BR},0 0 0 5px rgba(27,26,23,.55),0 0 0 4000px rgba(12,14,18,.5)"></div>'
def frame(b,dash=False):
    x,y,w,h=b; rx=13 if b==TERM else 6
    return f'<svg aria-hidden="true" style="position:absolute;left:{x-6}px;top:{y-6}px" width="{w+12}" height="{h+12}"><rect x="3" y="3" width="{w+6}" height="{h+6}" rx="{rx}" fill="none" stroke="rgba(27,26,23,{.4 if dash else .6})" stroke-width="5"/><rect x="3" y="3" width="{w+6}" height="{h+6}" rx="{rx}" fill="none" stroke="{BR}" stroke-width="3" {"stroke-dasharray=\"12 8\"" if dash else ""}/></svg>'
def mbar(T,rec=''): return f'<div style="position:absolute;left:0;right:0;top:0;height:30px;background:{T["glass"]};display:flex;align-items:center;justify-content:flex-end;gap:16px;padding:0 18px;color:{T["tx"]}">{rec or lib.MARK(17,T["tx"])}{ic("search",15)}{t("9:41",13)}</div>'

# ---- 录制准备
def dis(x,T): return x.replace('<button ','<button disabled ',1).replace(f'background:{T["acc"]};color:{T["onacc"]}',f'background:{T["ctl2"]};color:{T["t2"]}')
def prepbar(T,mode='视频',target='区域',sys='',mic='',ready=True):
    tg=''.join(pick(T,i,n,n==target) for i,n in [('screen','全屏'),('win','窗口'),('rec_area','区域')])
    so=vr(T)+snd(T,'sys',sys)+'<span style="width:2px"></span>'+snd(T,'mic',mic) if mode=='视频' else ''
    op=vr(T)+btn('打开视频…',T,'plain','rec_film',s='height:32px;padding:0 8px') if mode=='动图' else ''
    go=btn('开始',T,'p',s='height:32px;margin-left:4px;padding:0 16px')
    if not ready: go=dis(go,T)
    return rbar(T,seg(T,['视频','动图'],mode,'输出')+vr(T)+tg+so+vr(T)+pop(T,'3 秒','倒计时','background:transparent;height:32px').replace('>3 秒',f'>{ic("timer",17)}3 秒')+op+tool(T,'x','取消')+go)
def warnbadge(T): return badge(ic('warn',14,T['warn'])+'通知和新窗口也会录进去',T)
def prep(T,file,title,kind):
    if kind=='pick':
        cross=CROSS(606,296)
        b='<div style="position:absolute;inset:0;background:rgba(12,14,18,.5)"></div>'+cross+mid(50,badge('拖动框选',T,'height:30px;font-size:13px'))+mid(620,prepbar(T,ready=False))
    elif kind=='screen':
        b=mid(50,row(f'<button aria-label="屏幕：内建显示器" aria-haspopup="menu" style="border:0;padding:0;background:none;font-family:{FONT}">'+badge('内建显示器'+ic('rec_ud',14)+f'<span style="color:{T["t2"]}">3024 × 1964</span>',T)+'</button>',warnbadge(T)))+mid(620,prepbar(T,target='全屏',sys='全部应用'))
    else:
        x,y,w,h=r={'area':AREA,'win':TERM,'gif':GIFA}[kind]
        size={'area':'1352 × 824','win':f'终端<span style="color:{T["t2"]}">1240 × 760</span>','gif':'960 × 540'}[kind]
        tb={'area':prepbar(T),'win':prepbar(T,target='窗口',sys='终端',mic='内建麦克风'),'gif':prepbar(T,'动图')}[kind]
        b=dim(winbox(*r) if kind=='win' else sel_box(*r))+at(x,y-40,row(*([warnbadge(T),badge(size,T)] if kind=='gif' else [badge(size,T),'' if kind=='win' else warnbadge(T)])))+at(x,y+h+16,tb)
    page(file,title,W,H,desk(W,H)+b+mbar(T)+(frame((6,6,W-12,H-12)) if kind=='screen' else ''),'#7F95A8')
def countpill(T): return f'<div style="display:flex;align-items:center;gap:6px;height:56px;padding:0 10px 0 8px;border-radius:28px;background:{T["glass"]};color:{T["tx"]};box-shadow:0 8px 28px rgba(0,0,0,.35)"><svg role="img" aria-label="3 秒后录制" width="42" height="42" viewBox="0 0 42 42"><circle cx="21" cy="21" r="18" fill="none" stroke="{T["ctl2"]}" stroke-width="4"/><path d="M21 3a18 18 0 1 1-15.600 27" fill="none" stroke="{BR}" stroke-width="4" stroke-linecap="round"/><text x="21" y="27" text-anchor="middle" font-size="18" font-weight="600" fill="{T["tx"]}">3</text></svg>{btn("立即开始",T,s="margin-left:6px")}{tool(T,"x","取消")}</div>'
def count(T,file,title):
    x,y,w,h=TERM
    page(file,title,W,H,desk(W,H)+dim(winbox(*TERM))+f'<div style="position:absolute;left:{x}px;width:{w}px;top:{y+h//2-28}px;display:flex;justify-content:center">{countpill(T)}</div>'+mbar(T),'#7F95A8')
def recbar(T,time='00:42',paused=False,sound=True):
    head=f'<span style="display:flex;align-items:center;gap:9px;padding:0 8px;font-size:14px;font-weight:500;{NUM}">'+(f'{time}<span style="font-size:13px;font-weight:400;color:{T["t2"]}">已暂停</span>' if paused else f'<span role="img" aria-label="正在录制" style="display:flex">{dot(T,10)}</span>{time}')+'</span>'
    src=vr(T)+f'<span style="display:flex;align-items:center;gap:10px;padding:0 8px"><span role="img" aria-label="系统声音：终端" style="display:flex">{ic("rec_spk",17)}</span>{ic("mic",17)}{level(T)}</span>' if sound and not paused else ''
    act=(tool(T,'rec_trash','放弃')+btn('停止',T,'','stop',s='height:32px;margin-left:4px')+btn('继续',T,'p','rec_play',s='height:32px;margin-left:6px')) if paused else (tool(T,'rec_pause','暂停')+tool(T,'rec_trash','放弃')+btn('停止',T,'p','stop',s='height:32px;margin-left:4px'))
    return rbar(T,head+src+vr(T)+act)
def rec(T,file,title,paused=False):
    x,y,w,h=TERM
    page(file,title,W,H,desk(W,H)+frame(TERM,paused)+at(x,y+h+20,recbar(T,paused=paused))+mbar(T,recicon(T,'00:42','录屏已暂停' if paused else '正在录屏',paused)),'#7F95A8')

# ---- 菜单栏
def rmenu(T,file,title,paused=False):
    def m(i,n,k='',off=False): 
        c=T['t3'] if off else T['tx']
        return f'<div role="menuitem" {"aria-disabled=true" if off else ""} style="height:28px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:9px;color:{c};{"opacity:.6" if off else ""}">{ic(i,16)}{t(n)}{SP}{t(k,12,"" if off else T["t2"],400,"letter-spacing:1px")}</div>'
    hr=f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'
    top=mstat(T,'rec_cam','录屏','02:14，已暂停' if paused else '02:14',('rec_play','继续录屏') if paused else ('rec_pause','暂停录屏'),('stop','停止录屏'))
    body=f'<div role="menu" style="position:absolute;right:74px;top:36px;width:258px;box-sizing:border-box;padding:6px;border-radius:12px;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{top}{hr}{m("search","搜索","⌃⌘J")}{m("shot","区域截图","⌃⌘S",True)}{m("ocr","截图识字","",True)}{m("trans","文字翻译")}{hr}{m("more","全部工具","›")}{m("gear","设置…")}{m("power","退出")}</div>'
    page(file,title,440,400,mbar(T,recicon(T,'02:14','录屏已暂停' if paused else '正在录屏',paused,True))+body,'#7F95A8' if T is L else '#26313B')

# ---- 预览与导出
def scene(b,w):
    x,y,bw,bh=b; k=w/bw
    return f'<div data-clip="1" role="img" aria-label="录到的画面" style="position:relative;overflow:hidden;flex:none;width:{w}px;height:{round(bh*k)}px;border-radius:{11*k if b==TERM else 0:.1f}px;box-shadow:0 2px 14px rgba(0,0,0,.22)"><div data-clip="1" style="position:absolute;left:0;top:0;width:{W}px;height:{H}px;transform-origin:0 0;transform:scale({k:.4f}) translate({-x}px,{-y}px)">{desk(W,H)}</div></div>'
def strip(n=12):
    cs=['#33363B','#8B8F95','#C4483E','#33363B','#C4483E','#8B8F95']; ws=[60,44,56,78,62,30]
    return '<div style="position:absolute;inset:0;display:flex;border-radius:5px;overflow:hidden;box-shadow:0 0 0 1px #C9CDD3">'+''.join('<div style="flex:1 1 0;min-width:0;box-sizing:border-box;background:#fff;border-right:1px solid #E1E4E8;padding:7px 5px;display:flex;flex-direction:column;gap:3px">'+''.join(f'<span style="height:3px;width:{ws[j]}%;background:{cs[j]}"></span>' for j in range(min(6,1+k*6//n)))+'</div>' for k in range(n))+'</div>'
def trim(T,a,b,ph):
    """a、b 是选中片段的起止百分比，ph 是播放头。"""
    shade=lambda s:f'<div style="position:absolute;top:0;bottom:0;{s};background:{T["win"]};opacity:.72"></div>'
    grip=lambda side,n:f'<span role="slider" aria-label="{n}" style="position:absolute;top:-3px;bottom:-3px;{side}:-13px;width:13px;background:{BR};border-radius:{"6px 0 0 6px" if side=="left" else "0 6px 6px 0"};display:flex;align-items:center;justify-content:center"><span style="width:2px;height:14px;border-radius:1px;background:{INK}"></span></span>'
    return f'<div style="flex:1 1 0;position:relative;height:42px;margin:0 13px">{strip()}{shade(f"left:0;width:{a}%") if a else ""}{shade(f"right:0;width:{100-b}%") if b<100 else ""}<div style="position:absolute;top:0;bottom:0;left:{a}%;width:{b-a}%;box-shadow:0 -3px 0 {BR},0 3px 0 {BR}">{grip("left","起点")}{grip("right","终点")}</div><span role="slider" aria-label="播放位置" style="position:absolute;top:-7px;bottom:-7px;left:{ph}%;width:3px;border-radius:2px;background:{T["tx"]};box-shadow:0 0 0 1px {T["win"]}"></span></div>'
def note(T,i,c,x,b='',role='status'): return f'<div role="{role}" style="position:absolute;left:50%;bottom:12px;transform:translateX(-50%);display:flex;align-items:center;gap:10px;height:40px;padding:0 {6 if b else 14}px 0 12px;border-radius:10px;background:{T["glass"]};box-shadow:0 4px 18px rgba(0,0,0,.25);font-size:13px;color:{T["tx"]};white-space:nowrap">{ic(i,17,c,2)}{x}{b}</div>'
def head(T,name,sub,right): return f'<div role="toolbar" aria-label="录制结果" style="height:52px;flex:none;background:{T["bar"]};border-bottom:1px solid {T["sep"]};display:flex;align-items:center;gap:4px;padding:0 12px 0 16px;box-sizing:border-box">{lights(T)}<span style="width:12px"></span>{t(name,13,"",600)}<span style="width:6px"></span>{t(sub,12,T["t2"],400,NUM)}{SP}{right}</div>'
def result(T,file,title,kind='gif',mode='ok'):
    big='height:32px;margin-left:6px'
    note_={'ok':'','busy':'','done':note(T,'check',T['ok'],'已保存',btn('在访达中显示',T)),'bad':note(T,'warn',T['bad'],'没有保存：磁盘已满',btn('换个位置…',T),'alert'),'limit':note(T,'timer',T['t2'],'到 30 秒，自动停止')}[mode]
    dis='opacity:.45;pointer-events:none;' if mode=='busy' else ''
    save=btn('重试' if mode=='bad' else '保存…',T,'p',s=big)
    trash=tool(T,'rec_trash','放弃')
    if mode=='busy': right=f'<span role="progressbar" aria-label="正在导出" aria-valuenow="46" style="width:150px;height:6px;border-radius:3px;background:{T["ctl2"]};display:flex"><span style="width:46%;border-radius:3px;background:{T["acc"]}"></span></span><span style="font-size:12px;{NUM};width:38px;text-align:right">46%</span>'+btn('取消',T,s=big)
    elif kind=='video': right=('' if mode=='done' else trash)+btn('转成动图',T,'','rec_gif',s=big)+save
    elif kind=='conv' or mode=='done': right=save
    else: right=trash+save
    play=tool(T,'rec_play','播放')
    if kind=='video':
        stage=scene(TERM,600); panel=''
        foot=play+t('00:12',12,'',400,NUM)+f'<div role="slider" aria-label="播放位置" style="flex:1 1 0;height:4px;border-radius:2px;background:{T["ctl2"]};position:relative;margin:0 6px"><span style="position:absolute;left:0;top:0;bottom:0;width:14%;border-radius:2px;background:{T["t2"]}"></span><span style="position:absolute;left:14%;top:-6px;margin-left:-8px;width:16px;height:16px;border-radius:50%;background:#fff;box-shadow:0 0 0 1px rgba(0,0,0,.18),0 1px 3px rgba(0,0,0,.3)"></span></div>'+t('01:26',12,T['t2'],400,NUM)+tool(T,'rec_spk','音量'); fh=52
        hd=head(T,'视频','1240 × 760，18.4 MB',right)
    else:
        conv=kind=='conv'; stage=scene(TERM,560) if conv else scene(GIFA,620)
        dim_='960 × 588' if conv else '960 × 540'
        size={'done':'3.4 MB'}.get(mode,'约 3.2 MB'); a,b,ph,sec=(24,38,29,'12.0 秒') if conv else (0,100,41,'30.0 秒') if mode=='limit' else (16,84,41,'5.0 秒')
        if conv: size='约 7.9 MB'
        if mode=='limit': size='约 18.6 MB'
        f=lambda n,c:f'<div style="display:flex;align-items:center;justify-content:space-between;min-height:28px">{t(n,13,T["t2"])}{c}</div>'
        panel=f'<div style="width:216px;flex:none;box-sizing:border-box;border-left:1px solid {T["sep"]};padding:18px 16px;display:flex;flex-direction:column;gap:12px;background:{T["win"]}"><div style="display:flex;flex-direction:column;gap:12px;{dis}">{f("尺寸",pop(T,dim_,"尺寸"))}{f("每秒",pop(T,"10 帧","帧率"))}{f("播放",seg(T,["循环","一次"],"循环","播放",h=28,pad=10))}</div>{SP}<div style="height:1px;background:{T["sep"]}"></div>{f("大小",t(size,15,"",600,NUM))}</div>'
        foot=f'<div style="flex:1 1 0;display:flex;align-items:center;gap:8px;{dis}">{play}{trim(T,a,b,ph)}<span style="width:{84 if conv else 56}px;text-align:right;font-size:13px;{NUM};white-space:nowrap;display:flex;flex-direction:column">{sec}{t("最长 30 秒",12,T["t2"]) if conv else ""}</span></div>'; fh=76
        hd=head(T,'演示.mp4' if conv else '动图','01:26' if conv else '',right)
    inner=f'<div style="display:flex;flex-direction:column;width:100%">{hd}<div style="flex:1 1 0;min-height:0;display:flex"><div style="flex:1 1 0;min-width:0;position:relative;background:{T["canvas"]};display:flex;align-items:center;justify-content:center">{stage}{note_}</div>{panel}</div><div style="height:{fh}px;flex:none;box-sizing:border-box;border-top:1px solid {T["sep"]};background:{T["bar"]};display:flex;align-items:center;gap:8px;padding:0 16px 0 10px">{foot}</div></div>'
    page(file,title,980,620,window(T,inner,900,530,40,42),BGW(T))

# ---- 设置
def settings(T,file,title,mode='on'):
    add=lambda n:f'<button aria-label="为「{n}」设置快捷键" style="flex:none;height:22px;width:34px;border-radius:6px;border:1px dashed {T["t3"]};background:transparent;color:{T["t2"]};display:inline-flex;align-items:center;justify-content:center;padding:0">{ic("plus",13)}</button>'
    on=mode!='first'
    def comp(i,n,ks): return line(ic(i,17,T['tx'] if on else T['t3']),t(n,13,T['tx'] if on else T['t2'],500),SP,sw(on,T,n,small=True))+(''.join(f'<div style="height:34px;padding:0 14px 0 41px;display:flex;align-items:center;gap:10px">{t(a,13,T["t2"])}{SP}{add(a)}</div>' for a in ks)+'<div style="height:6px"></div>' if on else '')
    body=group(T,comp('rec_cam','视频',['录屏']),comp('rec_gif','动图',['录动图','视频转成动图']))
    if on: body+=group(T,line(t('倒计时'),SP,pop(T,'3 秒','倒计时'),h=40),line(t('暂停或继续'),SP,add('暂停或继续'),h=40),line(t('停止'),SP,add('停止'),h=40))
    if mode=='on': body+=group(T,line(t('没录完的视频'),t('1 个，86 MB',12,T['t2']),SP,btn('恢复…',T)))
    if mode=='perm': body=f'<div style="background:{T["warnbg"]};border-radius:10px;min-height:48px;padding:6px 8px 6px 14px;box-sizing:border-box;display:flex;align-items:center;gap:10px;color:{T["warn"]}">{ic("warn",18)}{t("录制需要「录屏」权限",13,T["tx"],500)}{SP}{btn("去允许",T,"p")}</div>'+body
    over=''
    if mode=='first':
        ck=lambda i,n,d,o:f'<button role="checkbox" aria-checked="{str(o).lower()}" style="border:0;background:transparent;width:100%;height:48px;padding:0 14px;display:flex;align-items:center;gap:11px;color:{T["tx"]};font-family:{FONT};text-align:left"><span style="flex:none;width:18px;height:18px;box-sizing:border-box;border-radius:5px;display:flex;align-items:center;justify-content:center;{"background:"+T["acc"] if o else "border:1.5px solid "+T["t3"]}">{ic("check",13,T["onacc"],3) if o else ""}</span>{ic(i,18)}{t(n,13,"",500)}{SP}{t(d,12,T["t2"])}</button>'
        box=f'<div style="border-radius:10px;background:{T["ctl"]}">{ck("rec_cam","视频","可录声音",False)}<div style="height:1px;background:{T["sep"]};margin:0 14px"></div>{ck("rec_gif","动图","无声，最长 30 秒",False)}</div>'
        over=f'<div style="position:absolute;left:40px;top:40px;width:820px;height:560px;border-radius:14px;background:rgba(0,0,0,.28);display:flex;align-items:center;justify-content:center"><div role="dialog" aria-label="打开录制" style="width:380px;box-sizing:border-box;padding:22px;border-radius:16px;background:{T["win"] if T is L else T["bar"]};color:{T["tx"]};box-shadow:{T["shadow"]};display:flex;flex-direction:column;gap:16px">{t("打开录制",15,"",600)}{box}{row(SP,btn("取消",T),dis(btn("打开",T,"p"),T))}</div></div>'
    s=side(T,'录制',('录制',) if mode=='perm' else ())
    page(file,title,900,640,window(T,s+pane(T,h1('录制')+SP+sw(on,T,'开启录制'),body),820,560,40,40)+over,BGW(T))

# ---- 提示
def grid(T,file,title,h,left,right): page(file,title,876,h,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(2,380px);gap:36px;align-items:start">{col(*left,gap=36)}{col(*right,gap=36)}</div>',BGW(T))
def al1(T,icon,h,bs): return alert(T,icon,h,'',bs).replace('align-items:flex-start','align-items:center',1)
BAD=lambda T:ic('warn',40,T['bad'],1.5)
def ask(T,file,title):
    demo=f'<div role="img" aria-label="在系统设置里打开 {NAME} 的开关" style="border-radius:10px;background:{T["ctl"]};height:52px;padding:0 14px;display:flex;align-items:center;gap:11px">{APPICON(28,T)}{t(NAME,13,"",500)}{SP}{sw(1,T,"示意",small=True)}</div>'
    g=lambda i:ic(i,40,T['t2'],1.4)
    grid(T,file,title,500,
     [alert(T,APPICON(44,T),'允许录屏','录制时才读取屏幕。<br>在「录屏与系统录音」里打开。',[btn('以后',T),btn('打开系统设置',T,'p')],extra=demo),
      al1(T,g('rec_spkoff'),'系统声音无法录制',[btn('不录系统声音',T),btn('重试',T,'p')])],
     [al1(T,g('rec_micoff'),'麦克风没有权限',[btn('不录麦克风',T),btn('打开系统设置',T,'p')]),
      al1(T,g('mic'),'听写正在用麦克风',[btn('取消',T),btn('不录麦克风',T,'p')])])
def broke(T,file,title):
    see=[btn('放弃',T,'bad'),btn('查看',T,'p')]
    grid(T,file,title,882,
     [alert(T,BAD(T),'窗口关闭，录制停了','前 03:26 已保留。',see),
      alert(T,BAD(T),'屏幕已锁定，录制停了','前 01:52 已保留。',see),
      alert(T,BAD(T),'麦克风断开，录制停了','前 04:17 已保留。',see),
      alert(T,BAD(T),'处理不过来，录制停了','前 00:48 已保留。缩小范围可避免。',see),
      alert(T,APPICON(44,T),'恢复没录完的视频？','意外退出前录了 06:40，最后几秒可能缺失。',[btn('删除',T,'bad'),btn('以后',T),btn('恢复',T,'p')])],
     [alert(T,BAD(T),'磁盘已满，录制停了','前 08:12 已保留。',[btn('放弃',T,'bad'),btn('换个位置…',T,'p')]),
      alert(T,BAD(T),'录屏权限被关闭，录制停了','前 02:05 已保留。',see),
      alert(T,BAD(T),'显示器断开，录制停了','前 05:33 已保留。',see),
      alert(T,BAD(T),'没有录到画面','开始后马上就停止了。',[btn('关闭',T),btn('重新录',T,'p')]),
      alert(T,BAD(T),'没录完的视频无法恢复','文件没有写完。',[btn('以后',T),btn('删除',T,'bad')])])
def unsaved(T,file,title):
    grid(T,file,title,380,
     [alert(T,APPICON(44,T),'放弃这段录制？','已录 01:26，放弃后无法找回。',[btn('放弃',T,'bad'),btn('继续录制',T,'p')]),
      alert(T,APPICON(44,T),'保存这段录制？','不保存就会丢失。',[btn('不保存',T,'bad'),btn('取消',T),btn('保存…',T,'p')])],
     [alert(T,APPICON(44,T),'停止录屏？','已录 02:14。',[btn('放弃',T,'bad'),btn('取消',T),btn('停止并保存…',T,'p')]),
      alert(T,BAD(T),'打不开「演示.mov」','文件损坏或格式不支持。',[btn('取消',T),btn('换一个视频…',T,'p')])])
def bars(T,file,title):
    cell=lambda n,x:f'<div style="display:flex;flex-direction:column;gap:10px"><span style="font-size:12px;color:#55585E">{n}</span>{x}</div>'
    tx=lambda *a:f'<span style="display:flex;align-items:center;gap:9px;padding:0 8px;font-size:13px;white-space:nowrap;{NUM}">{"".join(a)}</span>'
    w=ic('warn',17,T['warn']); e=ic('warn',17,T['bad']); X=tool(T,'x','取消'); b=lambda *a:rbar(T,''.join(a))
    time=lambda x:f'<span role="img" aria-label="正在录制" style="display:flex">{dot(T,10)}</span><span style="font-weight:500;font-size:14px">{x}</span>'
    stop=btn('停止',T,'p','stop',s='height:32px;margin-left:4px')
    ring=f'<svg role="img" aria-label="已录 12 秒，最长 30 秒" width="18" height="18" viewBox="0 0 18 18" style="flex:none"><circle cx="9" cy="9" r="7" fill="none" stroke="{T["ctl2"]}" stroke-width="3"/><path d="M9 2a7 7 0 0 1 4.100 12.700" fill="none" stroke="{T["bad"]}" stroke-width="3"/></svg>'
    cs=[('动图录制中',b(tx(ring,'<span style="font-weight:500;font-size:14px">12 / 30 秒</span>'),SP,tool(T,'rec_pause','暂停'),tool(T,'rec_trash','放弃'),stop)),
        ('空间快满',b(tx(time('08:12')),tx(w,'还能录约 2 分钟'),SP,tool(T,'rec_pause','暂停'),stop)),
        ('停止后',b(tx(spin(T),'正在生成视频'),SP)),
        ('窗口大小变了',b(tx(w,'窗口大小变了，已暂停'),SP,btn('停止',T,s='height:32px'),btn('重新预览',T,'p',s='height:32px;margin-left:6px'))),
        ('继续时目标不见了',b(tx(e,'窗口已关闭'),SP,btn('查看已录部分',T,'p',s='height:32px'))),
        ('开始前目标不见了',b(tx(e,'窗口已关闭'),SP,btn('重新选',T,'p',s='height:32px'),X)),
        ('录制中又要录动图',b(tx(ic('rec_cam',17),'正在录屏'),SP,btn('回到录屏',T,'p',s='height:32px'),X)),
        ('录制中要听写',b(tx(ic('mic',17),'录屏正在用麦克风'),SP,btn('回到录屏',T,'p',s='height:32px'),X)),
        ('从加过遮挡的截图转来',b(tx(w,'不含刚才的标注和遮挡'),SP,btn('返回',T,s='height:32px'),btn('预览',T,'p',s='height:32px;margin-left:6px')))]
    page(file,title,1200,360,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:32px 28px;align-items:start">{"".join(cell(*c) for c in cs)}</div>','#D3D6DA' if T is L else '#B9BDC4')

ROWS=[
 [lambda:prep(L,'RecPick','录制 · 框选','pick'),lambda:prep(L,'RecPrep','录制 · 视频，区域','area'),lambda:prep(L,'RecPrepWindow','录制 · 视频，窗口，打开两路声音后','win'),lambda:prep(L,'RecPrepScreen','录制 · 视频，全屏，打开系统声音后','screen'),lambda:prep(L,'RecPrepGif','录制 · 动图','gif')],
 [lambda:count(L,'RecCount','录制 · 倒计时'),lambda:rec(L,'RecLive','录制中'),lambda:rec(L,'RecPaused','录制 · 已暂停',True),lambda:rmenu(L,'RecMenu','菜单栏 · 录制中'),lambda:rmenu(L,'RecMenuPaused','菜单栏 · 已暂停',True)],
 [lambda:result(L,'RecVideo','录制结果 · 视频','video'),lambda:result(L,'RecGif','录制结果 · 动图'),lambda:result(L,'RecConvert','视频转成动图','conv')],
 [lambda:settings(L,'RecSettingsFirst','设置 · 录制，首次开启','first'),lambda:settings(L,'RecSettings','设置 · 录制')],
 [lambda:bars(L,'RecBars','录制 · 各种状态'),lambda:ask(L,'RecAsk','录制 · 权限和声音'),lambda:broke(L,'RecBroke','录制 · 中断与恢复'),lambda:unsaved(L,'RecUnsaved','录制 · 未保存')],
 [lambda:result(L,'RecVideoDone','录制结果 · 视频已保存','video','done'),lambda:result(L,'RecVideoBad','录制结果 · 视频没有保存','video','bad')],
 [lambda:result(L,'RecGifLimit','动图 · 到时限','gif','limit'),lambda:result(L,'RecGifBusy','动图 · 导出中','gif','busy'),lambda:result(L,'RecGifDone','动图 · 已保存','gif','done'),lambda:result(L,'RecGifBad','动图 · 导出失败','gif','bad'),lambda:settings(L,'RecSettingsPerm','设置 · 录制，缺少权限','perm')],
 [lambda:prep(D,'RecPrepWindowDark','录制 · 视频，窗口，打开两路声音后','win'),lambda:rec(D,'RecLiveDark','录制中'),lambda:rmenu(D,'RecMenuDark','菜单栏 · 录制中')],
 [lambda:result(D,'RecVideoDark','录制结果 · 视频','video'),lambda:result(D,'RecGifDark','录制结果 · 动图'),lambda:settings(D,'RecSettingsDark','设置 · 录制'),lambda:broke(D,'RecBrokeDark','录制 · 中断与恢复')],
]
