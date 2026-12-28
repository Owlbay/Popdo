from ui2 import *
import f_base
def side(T,cur,badge=()): return f_base.side2(T,cur,badge=badge) # 与其余设置页共用左侧栏
I.update({
'micud':'<path d="M8 9.500l4-4 4 4M8 14.500l4 4 4-4"/>',
'micplay':'<path d="M8 5.500v13l10.500-6.500z" fill="currentColor"/>',
'micoff':'<path d="M9 9.500V6.500a3 3 0 0 1 6 0v5M14 14.200a3 3 0 0 1-5-2.200M5.500 11.500a6.500 6.500 0 0 0 10.800 4.900M18.500 11.500c0 1-.2 1.900-.6 2.700M12 18v3M4 4l16 16"/>',
})
BG=lambda T:'#C9CDD3' if T is L else '#0E0F12'
DK=lambda T:'#7F95A8' if T is L else '#26313B'
NUM='font-variant-numeric:tabular-nums'
KEY='⌃⌘M'
def spin(T): return f'<svg role="img" aria-label="进行中" width="18" height="18" viewBox="0 0 16 16" style="flex:none"><circle cx="8" cy="8" r="6" fill="none" stroke="{T["ctl2"]}" stroke-width="2"/><path d="M8 2a6 6 0 0 1 6 6" fill="none" stroke="{T["t2"]}" stroke-width="2" stroke-linecap="round"/></svg>'
def live(T,s=28): return f'<span role="img" aria-label="正在收音" style="flex:none;width:{s}px;height:{s}px;border-radius:50%;background:#C4281C;color:#fff;display:inline-flex;align-items:center;justify-content:center">{ic("mic",int(s*.62),"#fff",1.9)}</span>'
WV=[5,9,14,8,18,22,12,16,7,10,20,24,15,9,6,12,19,23,17,10,14,21,13,8,16,11,18,9]
def wave(T,n=28,done=28,aria='音量',vals=WV,h=24):
    b=''.join(f'<rect x="{i*6}" y="{(h-v)/2}" width="3" height="{v}" rx="1.5" fill="{T["tx"] if i<done else T["ctl2"] if aria=="音量" else T["t3"]}"/>' for i,v in ((i,vals[i%len(vals)] if i<done or aria!="音量" else 3) for i in range(n)))
    return f'<svg role="img" aria-label="{aria}" width="{n*6-3}" height="{h}" viewBox="0 0 {n*6-3} {h}" style="flex:none">{b}</svg>'
def box(T,inner,w=420,s=''): return f'<div style="width:{w}px;box-sizing:border-box;border-radius:14px;background:{T["glass"]};color:{T["tx"]};box-shadow:0 10px 32px rgba(0,0,0,.32),0 0 0 1px {T["sep"]};{s}">{inner}</div>'
def ctl(*a): return f'<div style="height:48px;padding:0 8px 0 12px;display:flex;align-items:center;gap:10px">{"".join(a)}</div>'
def draft(T,x): return f'<div aria-live="polite" style="padding:13px 16px 5px;font-size:15px;line-height:1.5;color:{T["t2"]}">{x}</div>'
def strip(T,mode,time='00:08',text='周四下午三点交付，测试环境的账号',done=20,n=26,w=420):
    end={'tap':btn(f'停止 {KEY}',T,'p')+tool(T,'x','取消',w=30,s=16),
         'hold':t('松开停止',13,T['tx'],500)+tool(T,'stop','停止',w=30)+tool(T,'x','取消',w=30,s=16)}[mode]
    return box(T,(draft(T,text) if text else '')+ctl(live(T),wave(T,n,done),t(time,13,'',500,NUM),SP,end),w)
# 目标应用：一份普通文稿，光标停在要插入的位置
def doc(T,x=60,y=36,w=640,h=300):
    ink=T['tx']; caret=f'<span style="display:inline-block;width:2px;height:19px;background:{T["tx"]};vertical-align:-4px;margin-left:2px"></span>'
    p=lambda s:f'<div style="min-height:27px">{s}</div>'
    c=p('<b style="font-weight:600">交付说明</b>')+p('范围：登录页和账号设置。')+p('验收：两台设备各走一遍。')+p('时间：'+caret)
    return f'<div style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;border-radius:11px;overflow:hidden;background:{T["win"]};color:{ink};box-shadow:0 14px 40px rgba(10,20,40,.25),0 0 0 1px {T["sep"]}"><div style="height:34px;background:{T["bar"]};border-bottom:1px solid {T["sep"]};display:flex;align-items:center;padding:0 12px;gap:12px">{lights(T)}<span style="font-size:12px;color:{T["t2"]}">交付说明.txt</span></div><div style="padding:16px 24px;font-size:15px;line-height:27px">{c}</div></div>'
def over(T,file,title,x,y=230,w=420,h=440): page(file,title,760,h,doc(T)+f'<div style="position:absolute;left:{(760-w)//2}px;top:{y}px">{x}</div>',DK(T))
def listening(T,file,title,mode): over(T,file,title,strip(T,mode) if mode=='tap' else strip(T,mode,'00:04','周四下午',11),260)
def busybar(T,label='正在转写',text='周四下午三点交付，测试环境的账号今晚发出来。',w=420): return box(T,(draft(T,text) if text else '')+ctl(spin(T),t(label,13,'',500),SP,tool(T,'x','取消',w=30,s=16)),w)
def busy(T,file,title): over(T,file,title,busybar(T),260)
# ---- 结果确认
def result(T,btns,note='',w=460,fix=True,warn=True,extra='',tl=True,mh=96):
    hour=f'四<span style="display:inline-block;width:2px;height:20px;background:{T["acc"]};vertical-align:-4px;margin:0 -1px"></span>' if fix else '三'
    tx=f'<div style="display:flex;align-items:flex-start;gap:4px;padding:14px 8px 0 18px"><div role="textbox" aria-label="听写文字" aria-multiline="true" contenteditable="false" style="flex:1 1 0;min-width:0;min-height:{mh}px;padding-top:4px;font-size:16px;line-height:1.65">周四下午{hour}点交付，测试环境的账号今晚发出来。</div>{tool(T,"x","放弃",w=30,s=16)}</div>'
    n=f'<div role="alert" style="margin:10px 12px 12px;min-height:40px;box-sizing:border-box;padding:6px 6px 6px 12px;border-radius:9px;background:{T["warnbg"]};display:flex;align-items:center;gap:9px;font-size:13px;line-height:1.4">{ic("warn",17,T["warn"])}<span style="flex:1 1 0;min-width:0">{note}</span>{extra}</div>' if note else ''
    left=btn('翻译',T,'plain','trans')+btn('重录',T,'plain')
    return box(T,tx+n+f'<div style="height:52px;padding:0 12px 0 10px;border-top:1px solid {T["sep"]};display:flex;align-items:center;gap:8px"><span style="display:flex;gap:2px">{left}</span>{SP}{btns}</div>',w)
def res(T,file,title,ins=True):
    b=btn('复制',T)+btn('插入到「文本编辑」',T,'p') if ins else btn('复制',T,'p')
    over(T,file,title,result(T,b),226,460)
# ---- 外接转写确认
def sendbox(T,name,host,model,fee):
    m=lambda a,b:f'<div style="display:flex;gap:12px;font-size:13px;line-height:1.5"><span style="flex:none;width:44px;color:{T["t2"]}">{a}</span><span style="min-width:0">{b}</span></div>'
    play=f'<div style="height:52px;border-radius:10px;background:{T["ctl"]};display:flex;align-items:center;gap:12px;padding:0 14px 0 8px"><button aria-label="试听" style="flex:none;width:36px;height:36px;border:0;border-radius:50%;background:{T["win"]};color:{T["tx"]};display:flex;align-items:center;justify-content:center;padding:0">{ic("micplay",18)}</button>{wave(T,34,34,"录音波形")}{SP}{t("12 秒",13,"",500,NUM)}</div>'
    return f'<div role="dialog" aria-label="发送录音给{name}？" style="width:380px;box-sizing:border-box;padding:22px;border-radius:16px;background:{T["glass"]};color:{T["tx"]};box-shadow:{T["shadow"]};display:flex;flex-direction:column;gap:16px">{t(f"发送录音给{name}？",15,"",600)}{play}<div style="display:flex;flex-direction:column;gap:6px">{m("地址",host)}{m("模型",model)}{m("语言","中文（普通话）")}{m("大小","384 KB")}{m("费用",fee)}</div>{row(btn("重录",T),SP,btn("取消",T),btn("发送",T,"p"))}</div>'
def send(T,file,title):
    page(file,title,876,440,f'<div style="padding:40px;display:flex;gap:36px;align-items:flex-start">{sendbox(T,"云端转写","asr.example.invalid","transcribe-1","按用量计费")}{sendbox(T," whisper.cpp","127.0.0.1:8080，可能再转发到别处","whisper-small","由服务决定")}</div>',BG(T))
# ---- 设置
def pop(x,T,label,op=False): return f'<button aria-label="{label}：{x}" aria-haspopup="menu" aria-expanded="{str(op).lower()}" style="flex:none;height:28px;padding:0 6px 0 12px;border:0;border-radius:7px;background:{T["ctl2"] if op else T["ctl"]};color:{T["tx"]};font:400 13px {FONT};display:inline-flex;align-items:center;gap:6px">{x}{ic("micud",15,T["t2"])}</button>'
def seg(T,label,xs,cur): return f'<div role="group" aria-label="{label}" style="flex:none;display:flex;gap:2px;padding:2px;border-radius:8px;background:{T["ctl"]}">'+''.join(f'<button aria-pressed="{str(i==cur).lower()}" style="height:24px;padding:0 12px;border:0;border-radius:6px;white-space:nowrap;font:{500 if i==cur else 400} 13px {FONT};color:{T["tx"]};background:{(T["win"] if T is L else T["off"]) if i==cur else "transparent"};{"box-shadow:0 1px 3px rgba(0,0,0,.18)" if i==cur else ""}">{n}</button>' for i,n in enumerate(xs))+'</div>'
def settings(T,file,title,menu=False,nomic=False,ins=False):
    perm=f'<div role="alert" style="background:{T["warnbg"]};border-radius:10px;min-height:48px;padding:6px 8px 6px 14px;box-sizing:border-box;display:flex;align-items:center;gap:10px">{ic("micoff",18,T["warn"])}{t("语音输入需要「麦克风」权限",13,T["tx"],500)}{SP}{btn("去允许",T,"p")}</div>' if nomic else ''
    acc=ic('warn',16,T['warn'])+t('缺「辅助功能」权限',12,T['warn'])+btn('去允许',T) if nomic else ''
    body=perm+group(T,line(t('快捷键'),SP,cap(KEY,T)),line(t('按键方式'),SP,seg(T,'按键方式',['按住说话','点按开始和停止'],0)))+group(T,line(t('识别'),SP,pop('系统',T,'识别',menu)),line(t('语言'),SP,pop('中文（普通话）',T,'语言')),line(t('麦克风'),SP,pop('跟随系统',T,'麦克风')))+group(T,line(t('插入到其他应用'),SP,acc,sw(ins,T,'插入到其他应用',small=True)))
    pm=''
    if menu:
        def it(n,sub='',on=False,hot=False):
            return f'<div role="menuitemradio" aria-checked="{str(on).lower()}" style="min-height:{40 if sub else 28}px;padding:0 12px 0 8px;border-radius:6px;display:flex;align-items:center;gap:8px;{"background:"+T["sel"]+";color:#fff" if hot else ""}"><span style="width:15px;display:flex">{ic("check",14,w=2.2) if on else ""}</span>{col(t(n),t(sub,12,"#fff" if hot else T["t2"]) if sub else "",gap=0)}</div>'
        pm=f'<div role="menu" style="position:absolute;left:606px;top:249px;width:216px;box-sizing:border-box;padding:6px;border-radius:11px;background:{T["bar"]};color:{T["tx"]};box-shadow:{T["shadow"]}">{it("系统","不联网",on=True)}{it("whisper.cpp","127.0.0.1:8080",hot=True)}{it("云端转写","asr.example.invalid")}<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>{it("服务设置…")}</div>'
    page(file,title,900,640,window(T,side(T,'语音输入',('语音输入',) if nomic else ())+pane(T,h1('语音输入')+SP+sw(1,T,'开启语音输入'),body),820,560,40,40)+pm,BG(T))
# ---- 菜单栏
def micmenu(T,file,title):
    def m(i,n,k=''): return f'<div role="menuitem" style="height:28px;padding:0 10px;display:flex;align-items:center;gap:9px">{ic(i,16)}{t(n)}{SP}{t(k,12,T["t2"],400,"letter-spacing:1px")}</div>'
    hr=f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'
    now=mstat(T,'mic','听写','00:08',('stop','停止听写'))
    chip=recicon(T,'00:08','正在听写',opened=True)
    top=f'<div style="position:absolute;left:0;right:0;top:0;height:30px;background:{T["glass"]};display:flex;align-items:center;justify-content:flex-end;gap:18px;padding:0 18px;color:{T["tx"]}">{chip}{ic("search",15)}{t("9:41",13)}</div>'
    body=f'<div role="menu" style="position:absolute;right:74px;top:36px;width:258px;box-sizing:border-box;padding:6px;border-radius:12px;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{now}{hr}{m("search","搜索","⌃⌘J")}{m("shot","区域截图","⌃⌘S")}{m("ocr","截图识字")}{m("trans","文字翻译")}{hr}{m("more","全部工具","›")}{m("gear","设置…")}{m("power","退出")}</div>'
    page(file,title,440,400,top+body,DK(T))
# ---- 状态
def cell(T,n,x): return f'<div style="display:flex;flex-direction:column;gap:10px"><span style="font-size:12px;color:{"#4A4D53" if T is L else "#B4B7BD"}">{n}</span>{x}</div>'
def states_(T,file,title):
    W=340
    e=lambda i,x,b,c='warn':box(T,ctl(ic(i,18,T[c]),t(x,13,'',500),SP,b,tool(T,'x','关闭',w=30,s=16)),W)
    ps=[cell(T,'刚开始',box(T,ctl(live(T),wave(T,12,0),t('正在听',13,'',500),SP,btn('停止',T,'p','stop'),tool(T,'x','取消',w=30,s=16)),W)),
        cell(T,'最后 5 秒',box(T,ctl(live(T),wave(T,12,12),t('还剩 4 秒',13,T['bad'],600,NUM),SP,btn('停止',T,'p','stop'),tool(T,'x','取消',w=30,s=16)),W)),
        cell(T,'外接转写中',busybar(T,'正在转写','',W)),
        cell(T,'缺麦克风权限',e('micoff','没有麦克风权限',btn('去允许',T,'p'))),
        cell(T,'缺语音识别权限',e('warn','没有语音识别权限',btn('去允许',T,'p'))),
        cell(T,'录屏占用麦克风',e('micoff','录屏正在用麦克风',btn('回到录屏',T,'p'))),
        cell(T,'没听到声音',e('micoff','没听到声音',btn('重录',T,'p'))),
        cell(T,'没有麦克风',e('micoff','没有可用的麦克风',btn('选麦克风…',T,'p'))),
        cell(T,'语言不支持',e('warn','系统识别不了这种语言',btn('更换…',T,'p'))),
        cell(T,'没收到结果，不收费的服务',box(T,f'<div style="min-height:60px;padding:0 8px 0 12px;display:flex;align-items:center;gap:10px">{ic("warn",18,T["bad"])}{col(t("没收到完整结果",13,"",500),t("服务可能已处理过",12,T["t2"]),gap=1)}{SP}{btn("重新发送…",T,"p")}{tool(T,"x","关闭",w=30,s=16)}</div>',W)),
        cell(T,'还没添加服务',e('warn','还没有转写服务',btn('添加服务…',T,'p'))),
        cell(T,'授权时已经松手',box(T,ctl(ic('mic',18),t(f'重新按住 {KEY} 说话',13,'',500),SP,tool(T,'x','关闭',w=30,s=16)),W))]
    page(file,title,1160,460,f'<div style="padding:36px 40px;display:grid;grid-template-columns:repeat(3,{W}px);gap:28px 30px;align-items:start">{"".join(ps)}</div>','#D3D6DA' if T is L else '#0E0F12')
def rstates(T,file,title):
    W=340; cp=btn('复制',T,'p')
    r=lambda n,note,b=cp,extra='':cell(T,n,result(T,b,note,W,False,extra=extra,mh=56))
    ps=[r('目标已变化','输入位置已改变，文字还在这里'),
        r('密码框','密码框里不能插入'),
        r('终端','终端里不能插入'),
        r('目标处有选中文字','插入会盖掉选中的文字'),
        r('找不到输入位置','没找到输入位置'),
        r('缺辅助功能权限','插入需要「辅助功能」权限',extra=btn('去允许',T)),
        r('录音中设备断开','麦克风断开，后面的没录上'),
        r('录音中锁屏','锁屏后停止录音，后面的没录上'),
        r('录音中休眠','电脑休眠后停止录音，后面的没录上'),
        r('录音中权限被关','麦克风权限关了，后面的没录上'),
        r('写入结果不明','可能已插入，先看看「文本编辑」'),
        r('复制失败','没有复制，剪贴板写不进去',btn('再复制一次',T,'p'))]
    page(file,title,1160,1018,f'<div style="padding:36px 40px;display:grid;grid-template-columns:repeat(3,{W}px);gap:28px 30px;align-items:start">{"".join(ps)}</div>','#D3D6DA' if T is L else '#0E0F12')
ROWS=[
[lambda:listening(L,'MicTap','听写：点按','tap'),lambda:listening(L,'MicHold','听写：按住说话','hold'),lambda:busy(L,'MicBusy','听写：转写中')],
[lambda:res(L,'MicResultCopy','听写结果',False),lambda:res(L,'MicResultInsert','听写结果：可插入'),lambda:send(L,'MicSend','发送录音前确认')],
[lambda:settings(L,'MicSettings','语音输入设置'),lambda:settings(L,'MicSettingsEngine','语音输入设置：选识别服务',menu=True),lambda:settings(L,'MicSettingsPerm','语音输入设置：缺权限',nomic=True,ins=True),lambda:micmenu(L,'MicMenu','菜单栏：收音中')],
[lambda:states_(L,'MicStates','听写浮条的状态'),lambda:rstates(L,'MicResultStates','听写结果的状态：只能复制')],
[lambda:listening(D,'MicTapDark','听写：点按（深色）','tap'),lambda:res(D,'MicResultInsertDark','听写结果：可插入（深色）'),lambda:send(D,'MicSendDark','发送录音前确认（深色）')],
[lambda:settings(D,'MicSettingsDark','语音输入设置（深色）'),lambda:micmenu(D,'MicMenuDark','菜单栏：收音中（深色）')],
[lambda:states_(D,'MicStatesDark','听写浮条的状态（深色）'),lambda:rstates(D,'MicResultStatesDark','听写结果的状态：只能复制（深色）')],
]
