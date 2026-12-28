from ui2 import *
I.update({
'longLine':'<path d="M5 19L19 5"/>','longOval':'<ellipse cx="12" cy="12" rx="8.500" ry="6.500"/>',
'longCam':'<rect x="3" y="6.500" width="12.500" height="11" rx="2.200"/><path d="M15.500 11l5-3v8l-5-3"/>','longGif':'<rect x="3.500" y="8" width="13" height="11.500" rx="2"/><path d="M7 4.500h11.500a2 2 0 0 1 2 2V16M8.500 11.500l4 2.300-4 2.300z"/>',
'longAlpha':'<circle cx="12" cy="12" r="8"/><path d="M12 4a8 8 0 0 1 0 16z" fill="currentColor" stroke="none"/>',
'longThru':'<path d="M9 8l9 6.500-4.600.8-3 4.200z"/><path d="M4 9V5.500A1.500 1.500 0 0 1 5.500 4H7M11 4h3M18 4h.5A1.500 1.500 0 0 1 20 5.500V8M4 13v2M4 18.500A1.500 1.500 0 0 0 5.500 20"/>',
'longEye':'<path d="M3 12c1.200-2.200 4.200-6 9-6s7.800 3.800 9 6c-1.200 2.200-4.200 6-9 6s-7.800-3.800-9-6z"/><circle cx="12" cy="12" r="2.800"/>',
'longOne':'<rect x="4" y="5" width="16" height="14" rx="2"/><path d="M8 10l1.500-1v6M16 10l-1.500-1v6M12 10.500h.01M12 14h.01"/>',
'longPause':'<path d="M9 6v12M15 6v12"/>','longDown':'<path d="M12 5v13M6.500 12.500L12 18l5.500-5.500"/>',
})
BG=lambda T:'#C9CDD3' if T is L else '#0E0F12'
DK=lambda T:'#7F95A8' if T is L else '#26313B'
MONO='ui-monospace,Menlo,monospace'
# ---- 被截的内容：一份合成的构建日志，宽 680，顶栏固定，缩略图与正文共用
LW,LH,HD=680,24,48
def _logs():
    out=[];n=0
    for k,(name,c) in enumerate([('读取配置',9),('安装依赖',21),('编译',25),('单元测试',23),('打包',11),('上传',11)]):
        out.append(('h',name))
        for i in range(c):
            n+=1; m=[f'读取 config/{i+1:02d}.yaml',f'解析 module-{i+3:02d}  缓存命中',f'编译 unit-{n:03d}  {120+n*7%90} ms',f'用例 case-{i+1:03d} 通过  {8+n*5%40} ms',f'写入 part-{i+1:02d}  {200+n*13%600} KB',f'上传 part-{i+1:02d}  {10+i*8}%'][k]
            bad=(k==3 and i in(8,9,10,11)) or (k==5 and i>8); warn=(k==1 and i in(6,7,15)) or (k==2 and i in(12,18))
            if bad: m=['用例 case-009 失败  预期 200，实际 401','  at login.spec:42','  at runner.step:118','  at runner.run:63'][i-8] if k==3 else ['上传中断  连接被重置','重试 1/3 …'][i-9]
            if warn: m=m.split('  ')[0]+'  版本过旧'
            out.append(('e' if bad else 'w' if warn else 'n',f'09:{12+n//30:02d}:{n*2%60:02d}  {m}'))
    return out
LOG=_logs(); LTOT=HD+20+len(LOG)*LH+20
def loghead(): return f'<div style="height:{HD}px;box-sizing:border-box;background:#EEF1F5;border-bottom:1px solid #D5DAE1;padding:0 22px;display:flex;align-items:center;gap:12px;font:600 15px {FONT};color:#23262B">构建 318<span style="font-size:12px;color:#B3261E;border:1px solid #B3261E;border-radius:5px;padding:1px 7px">失败</span><span style="margin-left:auto;font:400 12px {FONT};color:#5D626A">4 分 12 秒</span></div>'
def logbody(a=0,b=None):
    c={'n':'#33363B','w':'#8A5200','e':'#B3261E'}
    return '<div style="padding:20px 22px">'+''.join(f'<div style="height:{LH}px;font:{"600 13px/24px "+FONT if k=="h" else "400 13px/24px "+MONO};color:{"#23262B" if k=="h" else c[k]};{"background:#E6EAF0;margin:0 -10px;padding:0 10px;border-radius:4px" if k=="h" else "background:#FDEDEB" if k=="e" else ""};white-space:pre">{x}</div>' for k,x in LOG[a:b])+'</div>'
def longimg(k,w=None,h=None,y=0,x=0,extra=''):
    """整张长图按 k 缩放后，从 (x,y) 原图坐标起取 w×h 的一块（w/h 为屏幕尺寸）。"""
    w=w or LW*k; h=h or LTOT*k
    return f'<div data-clip="1" style="position:relative;flex:none;width:{w:.0f}px;height:{h:.0f}px;overflow:hidden;background:#fff"><div data-clip="1" style="position:absolute;left:{-x*k:.1f}px;top:{-y*k:.1f}px;width:{LW}px;height:{LTOT}px;transform:scale({k:.4f});transform-origin:0 0;background:#fff">{loghead()}{logbody()}{extra}</div></div>'
FT=44
def logfoot(r=0): return f'<div style="height:{FT}px;box-sizing:border-box;background:#EEF1F5;border-top:1px solid #D5DAE1;padding:0 22px;display:flex;align-items:center;justify-content:space-between;font:400 13px {FONT};color:#23262B"><span>6 项失败</span><span style="font-weight:500;color:#1F5FBF">重新运行</span></div>'
SEAM=[430,820,1230,1610,2010,2380]
WX,WY,VH=170,96,470   # 日志窗口位置与内容高
def scene(T,scroll):
    b=''.join(f'<div style="height:10px;border-radius:3px;background:#DDE1E6;width:{x}%"></div>' for x in(72,90,84,60,88,40,76,92,55,70,81))
    back=f'<div style="position:absolute;left:40px;top:190px;width:330px;height:400px;background:#fff;border-radius:11px;box-shadow:0 14px 40px rgba(10,20,40,.25);overflow:hidden"><div style="height:34px;background:#F0F1F3;display:flex;align-items:center;padding:0 12px">{lights(L,False)}</div><div style="padding:16px 20px;display:flex;flex-direction:column;gap:16px">{b}</div></div>'
    a=scroll//LH; 
    front=f'<div style="position:absolute;left:{WX}px;top:{WY-34}px;width:{LW}px;height:{VH+50}px;background:#fff;border-radius:11px;box-shadow:0 14px 40px rgba(10,20,40,.3);overflow:hidden"><div style="height:34px;background:#F0F1F3;display:flex;align-items:center;gap:12px;padding:0 12px">{lights(L)}<span style="font-size:12px;color:#55595F">构建日志</span></div>{loghead()}<div data-clip="1" style="height:{VH-HD+16}px;overflow:hidden"><div data-clip="1" style="margin-top:{-scroll}px">{logbody()}</div></div><span style="position:absolute;right:3px;top:{34+HD+4+(VH-HD-90)*scroll/(LTOT-VH):.0f}px;width:7px;height:80px;border-radius:4px;background:#A4A8AE"></span></div>'
    return f'<div data-clip="1" style="position:absolute;inset:0;background:{DK(T)}">{back}{front}</div>'
def frame(x,y,w,h,dash=False,corn=True,r=2):
    s=f'outline:2px dashed {BR};box-shadow:0 0 0 3px rgba(27,26,23,.6)' if dash else f'box-shadow:0 0 0 2px {BR},0 0 0 3px rgba(27,26,23,.55)'
    return f'<div style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;border-radius:{r}px;{s}">{CORN(BR) if corn else ""}</div>'
def cursor(x,y): return f'<svg aria-hidden="true" style="position:absolute;left:{x}px;top:{y}px" width="22" height="28" viewBox="0 0 22 28"><path d="M2 2v20l5-4.600 3.400 7.600 3.800-1.700-3.400-7.300H18z" fill="#111" stroke="#fff" stroke-width="1.800" stroke-linejoin="round"/></svg>'
def at(x,y,c,s=''): return f'<div style="position:absolute;left:{x}px;top:{y}px;{s}">{c}</div>'
def ptool(T,n,aria,s=18,w=36): return f'<button aria-label="{aria}" title="{aria}" aria-expanded="true" style="flex:none;width:{w}px;height:32px;border:0;border-radius:8px;display:inline-flex;align-items:center;justify-content:center;background:{T["ctl2"]};color:{T["tx"]}">{ic(n,s)}</button>'
# ---- 菜单零件
def mi(T,i,n,k='',hot=False,c=None): return f'<div role="menuitem" style="height:28px;padding:0 10px;border-radius:6px;display:flex;align-items:center;gap:9px;white-space:nowrap;{"background:"+T["sel"]+";color:#fff" if hot else "color:"+(c or T["tx"])}">{ic(i,16)}{t(n)}{SP}{t(k,12,"#fff" if hot else T["t2"],400,"letter-spacing:1px")}</div>'
def mh(T): return f'<div style="height:1px;background:{T["sep"]};margin:5px 10px"></div>'
def mbox(T,w,*a): return f'<div role="menu" style="width:{w}px;box-sizing:border-box;padding:6px;border-radius:12px;background:{T["glass"]};box-shadow:{T["shadow"]};color:{T["tx"]}">{"".join(a)}</div>'
def mpal(T,*a,w=33): return f'<div role="group" aria-label="标注" style="display:flex;gap:0;padding:0 1px">{"".join(tool(T,i,n,s=17,w=w) for i,n in a)}</div>'
# ---- 长截图
def long_start(T,file,title):
    y=WY; h=VH
    body=scene(T,0)+f'<div data-clip="1" style="position:absolute;inset:0;overflow:hidden">{sel_box(WX,y,LW,h)}</div>'
    body+=at(WX,y+h+31,badge(f'{LW*2} × {VH*2}',T))+at(WX,y+h+22,bar(T,tool(T,'x','取消')+btn('开始长截图 ⏎',T,'p',s='height:32px;margin-left:4px')),f'width:{LW}px;display:flex;justify-content:flex-end')
    page(file,title,1200,660,body,DK(T))
def side_prev(T,upto,warn='',end=False,h=330,foot=False):
    """侧边拼接预览：底部对齐，只露出最近拼上的部分。"""
    w=156; k=w/LW; vis=h/k; y=max(0,upto-vis)
    seams=''.join(f'<span aria-hidden="true" style="position:absolute;right:0;top:{(s-y)*k:.0f}px;width:12px;height:2px;background:{INK}"></span>' for s in SEAM if y<s<upto-20)
    ft=f'<div data-clip="1" style="position:absolute;left:0;bottom:0;width:{w}px;height:{FT*k:.1f}px;overflow:hidden"><div style="width:{LW}px;transform:scale({k:.4f});transform-origin:0 0">{logfoot()}</div></div>' if foot else ''
    now=f'<span role="img" aria-label="当前画面" style="position:absolute;left:0;right:0;bottom:0;height:{VH*k:.0f}px;box-sizing:border-box;border:2px {"dashed" if warn else "solid"} {BR}"></span>'
    return f'<section aria-label="拼接预览" style="width:180px;box-sizing:border-box;padding:12px;border-radius:14px;background:{T["glass"]};color:{T["tx"]};box-shadow:0 8px 28px rgba(0,0,0,.35);display:flex;flex-direction:column;gap:10px"><div style="position:relative;border-radius:4px;overflow:hidden;box-shadow:0 0 0 1px {T["sep"]}">{longimg(k,w,h,y)}{seams}{ft}{now}</div><div style="display:flex;align-items:center;font-size:12px;font-variant-numeric:tabular-nums;white-space:nowrap"><span>{LW*2} × {upto*2}</span></div><div style="display:flex;align-items:center;margin:0 -4px -2px">{tool(T,"undo","撤回末段",w=34)}{tool(T,"x","取消",w=34)}{SP}{btn("完成",T,"p",s="height:32px")}</div></section>'
def long_run(T,file,title,fast=False,foot=False):
    sc=1680; upto=1680+HD+20+VH-HD-20 if not fast else 1610
    body=scene(T,sc if not fast else 1992)+(at(WX,WY+VH-FT,logfoot(),f'width:{LW}px') if foot else '')+frame(WX,WY,LW,VH,dash=fast,corn=not fast)+at(WX+LW+22,WY-2,side_prev(T,upto,'x' if fast else '',foot=foot))
    if fast: body+=at(WX,WY+VH-54,f'<div role="alert">{badge(ic("warn",16,T["warn"])+"滚动过快，往回滚一点",T,"height:34px;font-size:13px;padding:0 12px")}</div>',f'width:{LW}px;display:flex;justify-content:center')
    page(file,title,1200,640,body,DK(T))
def over(T,h,k,y,vh,x=0):
    """整张缩略图，黄框标出右侧正在看的位置。"""
    seams=''.join(f'<span aria-hidden="true" style="position:absolute;right:-9px;top:{s*k:.0f}px;width:6px;height:2px;background:{T["t2"]}"></span>' for s in SEAM)
    return f'<div role="img" aria-label="整张长图" style="position:relative;flex:none;box-shadow:0 1px 8px rgba(0,0,0,.25)">{longimg(k)}{seams}<span style="position:absolute;left:-3px;right:-3px;top:{y*k-1:.0f}px;height:{vh*k:.0f}px;box-shadow:0 0 0 2px {BR},0 0 0 3px rgba(27,26,23,.5);border-radius:2px"></span></div>'
def done_inner(T,W,H):
    y=1318; bh=H-52; k=(bh-44)/LTOT
    top=f'<div role="toolbar" aria-label="长截图" style="height:52px;flex:none;background:{T["bar"]};border-bottom:1px solid {T["sep"]};display:flex;align-items:center;gap:2px;padding:0 12px 0 16px;box-sizing:border-box">{lights(T)}<span style="width:16px"></span>{t(f"{LW*2} × {LTOT*2}",13,T["t2"],400,"font-variant-numeric:tabular-nums")}{SP}{tool(T,"edit","编辑")}{tool(T,"pin","钉住")}{tool(T,"ocr","识字")}{tool(T,"save","保存")}{btn("复制",T,"p",s="height:32px;margin-left:6px")}</div>'
    main=f'<div style="position:relative;flex:1 1 0;min-width:0;display:flex;justify-content:center;background:{T["canvas"]}">{longimg(1,LW,bh,y)}<span style="position:absolute;right:4px;top:{(bh-70)*y/(LTOT-bh):.0f}px;width:7px;height:64px;border-radius:4px;background:{T["t3"]}"></span></div>'
    return f'<div style="display:flex;flex-direction:column;width:100%">{top}<div style="flex:1 1 0;display:flex;min-height:0"><div style="width:150px;flex:none;box-sizing:border-box;border-right:1px solid {T["sep"]};background:{T["side"]};display:flex;align-items:center;justify-content:center">{over(T,0,k,y,bh)}</div>{main}</div></div>'
def long_done(T,file,title,save=False):
    W,H=900,560
    sh=''
    if save:
        f=lambda a,b:f'<div style="display:flex;align-items:center;gap:10px"><span style="width:58px;text-align:right;font-size:13px;color:{T["t2"]}">{a}</span>{b}</div>'
        inp=f'<span role="textbox" style="flex:1 1 0;height:26px;border-radius:6px;background:{T["win"]};box-shadow:0 0 0 3px {T["acc"]};display:flex;align-items:center;padding:0 8px;font-size:13px"><span style="background:{"#B9D4FA" if T is L else "#2B4F86"};line-height:20px">长截图 12-23 09.41</span>.png</span>'
        pop=f'<button style="flex:1 1 0;height:28px;border:0;border-radius:7px;background:{T["ctl"]};color:{T["tx"]};font:400 13px {FONT};display:flex;align-items:center;gap:8px;padding:0 8px">{ic("folder",16)}桌面{SP}{ic("down",14)}</button>'
        sh=f'<div style="position:absolute;inset:0;background:rgba(0,0,0,.22);border-radius:14px"></div><div role="dialog" aria-label="存储" style="position:absolute;left:250px;top:120px;width:400px;box-sizing:border-box;padding:22px;border-radius:14px;background:{T["bar"]};color:{T["tx"]};box-shadow:{T["shadow"]};display:flex;flex-direction:column;gap:14px">{f("存储为",inp)}{f("位置",pop)}<div style="display:flex;gap:8px;justify-content:flex-end;margin-top:4px">{btn("取消",T)}{btn("存储",T,"p")}</div></div>'
        sh=f'<div style="position:absolute;left:40px;top:44px;width:{W}px;height:{H}px">{sh}</div>'
    inner=done_inner(T,W,H)
    if save: inner=inner.replace(f'background:{T["acc"]};color:{T["onacc"]}',f'background:{T["ctl"]};color:{T["tx"]}',1)
    page(file,title,980,660,window(T,inner,W,H,40,44)+sh,BG(T))
# ---- 编辑窗口
TOOLS=[('ptr','选择'),('pen','画笔'),('hl','荧光笔'),('mosaic','马赛克'),('redact','遮挡'),('arrow','箭头'),('longLine','直线'),('rect','矩形'),('longOval','椭圆'),('text','文字'),('num','编号'),('crop','裁剪')]
def edtop(T,on,main='p',more=False):
    off=lambda x:x if main else x.replace('<button ','<button disabled ',1).replace('style="','style="opacity:.4;',1) # 裁剪中停用
    m=off(btn('复制',T,main,s='height:32px;margin-left:6px'))
    return f'<div role="toolbar" aria-label="工具" style="height:52px;flex:none;background:{T["bar"]};border-bottom:1px solid {T["sep"]};display:flex;align-items:center;gap:2px;padding:0 12px 0 16px;box-sizing:border-box">{lights(T)}<span style="width:14px"></span>'+''.join(tool(T,i,n,n==on) for i,n in TOOLS)+SP+tool(T,'undo','撤销')+tool(T,'redo','重做')+vr(T)+''.join(off(tool(T,i,n)) for i,n in [('ocr','识字'),('trans','翻译'),('pin','钉住'),('save','保存')])+(ptool(T,'more','更多') if more else tool(T,'more','更多'))+m+'</div>'
def colors(T,cur=0):
    cols=['#E5352B','#F28C18','#F5C400','#22A352','#1F6FE5','#8A3FD1','#111111','#FFFFFF']
    return row(*[f'<button aria-label="{n}" aria-pressed="{str(i==cur).lower()}" style="flex:none;width:22px;height:22px;border-radius:50%;border:1px solid {T["t3"]};padding:0;background:{c};{"box-shadow:0 0 0 2px "+T["win"]+",0 0 0 4px "+T["acc"] if i==cur else ""}"></button>' for i,(c,n) in enumerate(zip(cols,'红 橙 黄 绿 蓝 紫 黑 白'.split()))],gap=9)
def widths(T): return row(*[f'<button aria-label="{n}" style="flex:none;width:30px;height:28px;border:0;border-radius:7px;display:flex;align-items:center;justify-content:center;background:{T["ctl2"] if i==1 else "transparent"}"><span style="width:16px;height:{z}px;border-radius:3px;background:{T["tx"]}"></span></button>' for i,(z,n) in enumerate([(2,'细'),(4,'中'),(7,'粗')])],gap=2)
def dots(T): return row(*[f'<button aria-label="{n}" style="flex:none;width:30px;height:28px;border:0;border-radius:7px;display:flex;align-items:center;justify-content:center;background:{T["ctl2"] if i==1 else "transparent"}"><span style="width:{z}px;height:{z}px;border-radius:50%;background:{T["tx"]}"></span></button>' for i,(z,n) in enumerate([(7,'小'),(11,'中'),(16,'大')])],gap=2)
def fontsz(T): return row(*[f'<button aria-label="{n}" style="flex:none;width:30px;height:28px;border:0;border-radius:7px;display:flex;align-items:center;justify-content:center;font:600 {z}px {FONT};color:{T["tx"]};background:{T["ctl2"] if i==1 else "transparent"}">A</button>' for i,(z,n) in enumerate([(11,'小字'),(15,'中字'),(20,'大字')])],gap=2)
def slider(T,v,w=130,aria='',now=None): return f'<span role="slider" aria-label="{aria}" aria-valuenow="{now or v}" style="position:relative;flex:none;width:{w}px;height:20px"><span style="position:absolute;left:0;right:0;top:8px;height:4px;border-radius:2px;background:{T["ctl2"]}"></span><span style="position:absolute;left:0;top:8px;width:{v}%;height:4px;border-radius:2px;background:{T["acc"]}"></span><span style="position:absolute;left:calc({v}% - 9px);top:1px;width:18px;height:18px;border-radius:50%;background:#fff;box-shadow:0 0 0 1px rgba(0,0,0,.18),0 1px 4px rgba(0,0,0,.3)"></span></span>'
def sty(T,*a): 
    d=f'<span style="width:1px;height:20px;background:{T["sep"]}"></span>'
    return f'<div style="position:absolute;left:50%;top:14px;transform:translateX(-50%);display:flex;align-items:center;gap:18px;height:42px;padding:0 14px;border-radius:12px;white-space:nowrap;background:{T["bar"]};box-shadow:0 4px 18px rgba(0,0,0,.18),0 0 0 1px {T["sep"]}">{d.join(a)}</div>'
def zoomp(T,v): return f'<div style="position:absolute;right:14px;bottom:14px;display:flex;align-items:center;height:32px;border-radius:9px;background:{T["glass"]};box-shadow:0 2px 10px rgba(0,0,0,.16),0 0 0 1px {T["sep"]};color:{T["tx"]}">{tool(T,"minus","缩小",s=14,w=30)}<span style="font-size:12px;width:40px;text-align:center;font-variant-numeric:tabular-nums">{v}</span>{tool(T,"plus","放大",s=14,w=30)}</div>'
def ed(T,file,title,on,style,img,main='p',more=False,after='',zoom=True):
    inner=f'<div style="display:flex;flex-direction:column;width:100%">{edtop(T,on,main,more)}<div style="flex:1 1 0;position:relative;background:{T["canvas"]}">{img}{style}{zoomp(T,"100%") if zoom else ""}</div></div>'
    page(file,title,980,600,window(T,inner,914,500,33,44)+after,BG(T))
def pic(x): return f'<div style="position:absolute;left:127px;top:92px;width:660px;height:240px;box-shadow:0 2px 14px rgba(0,0,0,.2)">{x}</div>'
def knob(x,y): return f'<span style="position:absolute;left:{x-5}px;top:{y-5}px;width:10px;height:10px;box-sizing:border-box;border-radius:50%;background:#fff;border:2px solid #1F6FE5"></span>'
def ed_long(T,file,title):
    bh=448; k=(bh-40)/LTOT; y=1560; pw,ph=700,364
    off=lambda n:HD+20+n*LH   # 第 n 行在长图里的纵坐标
    n=[i for i,(a,_) in enumerate(LOG) if a=='e'][0]
    marks=f'<div style="position:absolute;left:14px;top:{off(n)-3}px;width:420px;height:{LH*4+6}px;border:4px solid #E5352B;border-radius:4px;box-sizing:border-box"></div>'
    y=off(n)-170
    ov=f'<div role="img" aria-label="整张长图" style="position:relative;box-shadow:0 1px 8px rgba(0,0,0,.3)">{longimg(k,extra=marks)}<span style="position:absolute;left:-3px;right:-3px;top:{y*k:.0f}px;height:{bh*k:.0f}px;box-shadow:0 0 0 2px {BR},0 0 0 3px rgba(27,26,23,.5);border-radius:2px"></span></div>'
    big=f'<div style="position:absolute;left:0;right:0;top:0;bottom:0;display:flex;justify-content:center">{longimg(1,LW,bh,y,extra=marks+knob(16,off(n)-1)+knob(432,off(n)-1)+knob(16,off(n+4)+1)+knob(432,off(n+4)+1))}</div>'
    inner=f'<div style="display:flex;flex-direction:column;width:100%">{edtop(T,"矩形")}<div style="flex:1 1 0;display:flex;min-height:0"><div style="width:150px;flex:none;box-sizing:border-box;border-right:1px solid {T["sep"]};background:{T["side"]};display:flex;align-items:center;justify-content:center">{ov}</div><div style="position:relative;flex:1 1 0;background:{T["canvas"]}">{big}{sty(T,colors(T),widths(T))}{zoomp(T,"100%")}</div></div></div>'
    page(file,title,980,600,window(T,inner,914,500,33,44),BG(T))
def ed_more(T,file,title):
    m=mbox(T,226,mi(T,'copy','复制并关闭','⌘⏎',True),mh(T),mi(T,'folder','选图片…','⌘O'),mi(T,'clip','打开剪贴板图片'))
    ed(T,file,title,'选择','',pic(shot_img()),more=True,after=at(659,92,m))
def ed_crop(T,file,title):
    x,y,w,h=18,16,420,136
    g=''.join(f'<span style="position:absolute;{a}:{p}%;{b}:0;{c}:0;border-{a}:1px solid rgba(110,114,120,.5)"></span>' for a,b,c in(('left','top','bottom'),('top','left','right')) for p in(33.3,66.6))
    im=pic(shot_img()+f'<div data-clip="1" style="position:absolute;inset:0;overflow:hidden">{sel_box(x,y,w,h,g)}</div>')
    st=sty(T,f'<span style="font-size:13px;font-variant-numeric:tabular-nums">{w*2} × {h*2}</span>',f'<span style="display:flex;gap:6px;margin-right:-8px">{btn("取消",T)}{btn("裁剪 ⏎",T,"p")}</span>')
    ed(T,file,title,'裁剪',st,im,main='')
def ed_text(T,file,title):
    tb=f'<div style="position:absolute;left:400px;top:104px;padding:2px 8px;height:38px;box-sizing:border-box;border:1.500px dashed #1F6FE5;display:flex;align-items:center;font:600 24px {FONT};color:#C4281C;white-space:nowrap">密码过期<span style="width:2px;height:26px;background:#1F6FE5;margin-left:2px"></span>{knob(-1,17)}<span style="position:absolute;right:-6px;top:12px;width:10px;height:10px;box-sizing:border-box;border-radius:50%;background:#fff;border:2px solid #1F6FE5"></span></div>'
    ed(T,file,title,'文字',sty(T,colors(T),fontsz(T)),pic(shot_img()+tb))
def ed_num(T,file,title):
    n=lambda x,y,i,s='':f'<span style="position:absolute;left:{x}px;top:{y}px;width:30px;height:30px;border-radius:50%;background:#C4281C;color:#fff;font:600 16px/30px {FONT};text-align:center;{s}">{i}</span>'
    a=n(236,35,1)+n(348,115,2)+n(166,155,3,'box-shadow:0 0 0 2px #fff,0 0 0 4px #1F6FE5')+n(470,120,4,'opacity:.55')+cursor(496,146)
    ed(T,file,title,'编号',sty(T,colors(T),dots(T)),pic(shot_img()+a))
def ed_mosaic(T,file,title):
    import random; r=random.Random(4); c=['#33363B','#8D9096','#C9CCD1','#F1F2F4','#5E6268','#E3E5E8']
    mz='<div style="position:absolute;left:84px;top:78px;width:300px;height:30px;display:grid;grid-template-columns:repeat(30,10px);grid-auto-rows:10px">'+''.join(f'<span style="background:{r.choice(c)}"></span>' for _ in range(90))+f'{knob(0,0)}{knob(300,0)}{knob(0,30)}{knob(300,30)}</div>'
    raw=shot_img(False)
    seg=f'<span role="group" aria-label="方式" style="display:flex;gap:2px;padding:2px;border-radius:8px;background:{T["ctl"]}"><button aria-pressed="true" style="height:26px;padding:0 12px;border:0;border-radius:6px;font:500 13px {FONT};color:{T["tx"]};background:{T["win"]};box-shadow:0 1px 3px rgba(0,0,0,.18)">框选</button><button aria-pressed="false" style="height:26px;padding:0 12px;border:0;border-radius:6px;font:400 13px {FONT};color:{T["tx"]};background:transparent">涂抹</button></span>'
    sz=row(ic('mosaic',14,T['t2']),slider(T,38,110,'块大小'),ic('mosaic',20,T['t2']),gap=10)
    tip=row(t('可能被还原',12,T['t2']),btn('改用遮挡',T,s='height:28px'),gap=10,s='margin-right:-6px')
    ed(T,file,title,'马赛克',sty(T,seg,sz,tip),pic(raw+mz))
# ---- 截图：更多、窗口、全屏
def shot_more(T,file,title):
    w,h=560,760; x,y,ww,hh=208,220,340,120   # 屏幕窄到放不下才有「更多」
    tb=tools(T,9).replace(tool(T,'more','更多'),ptool(T,'more','更多'))
    m=mbox(T,248,mpal(T,('num','编号'),('crop','裁剪')),mh(T),mi(T,'ocr','识字'),mi(T,'trans','翻译'),mi(T,'pin','钉住'),mh(T),mi(T,'long','长截图'),mi(T,'longCam','录屏'),mi(T,'longGif','录动图'),mh(T),mi(T,'save','保存…','⌘S',True),mi(T,'timer','3 秒后重拍'),mi(T,'timer','5 秒后重拍'))
    page(file,title,w,h,f'<div data-clip="1" style="position:absolute;inset:0;overflow:hidden">{desk(w,h)}{sel_box(x,y,ww,hh)}</div>'+at(x,y-38,badge('680 × 240',T))+f'<div style="position:absolute;right:10px;top:{y+hh+14}px">{bar(T,tb)}</div>'+f'<div style="position:absolute;right:10px;top:{y+hh+64}px">{m}</div>','#7F95A8')
def shot_win(T,file,title):
    w,h=1200,720; x,y,ww,hh=432,144,620,380
    f=f'<div data-clip="1" style="position:absolute;inset:0;overflow:hidden"><div style="position:absolute;left:{x}px;top:{y}px;width:{ww}px;height:{hh}px;border-radius:11px;box-shadow:0 0 0 4px {BR},0 0 0 5px rgba(27,26,23,.55),0 0 0 4000px rgba(12,14,18,.5)"></div></div>'
    page(file,title,w,h,desk(w,h)+f+at(x,y+hh+16,badge(f'终端<span style="color:{T["t2"]}">1240 × 760</span>',T,'height:30px;font-size:13px'),f'width:{ww}px;display:flex;justify-content:center')+cursor(820,330)+f'<div style="position:absolute;left:0;right:0;top:28px;display:flex;justify-content:center">{badge("点按窗口 <span style=color:"+T["t2"]+">Esc 取消</span>",T,"height:30px;font-size:13px")}</div>','#7F95A8')
def shot_screen(T,file,title):
    def mon(x,y,w,h,k,inner,sel,scr=None):
        d=f'<div data-clip="1" style="position:absolute;left:0;top:0;width:{w/k:.0f}px;height:{h/k:.0f}px;transform:scale({k});transform-origin:0 0">{scr or desk(w/k,h/k)}</div>'
        v=f'<div style="position:absolute;inset:0;box-shadow:inset 0 0 0 4px {BR},inset 0 0 0 5px rgba(27,26,23,.55)"></div>' if sel else '<div style="position:absolute;inset:0;background:rgba(12,14,18,.5)"></div>'
        return f'<div style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;border:8px solid #17181A;border-radius:14px;overflow:hidden;box-shadow:0 14px 40px rgba(0,0,0,.3)">{d}{v}{inner}</div>'
    nm=lambda a,b:badge(f'{a}<span style="color:{T["t2"]}">{b}</span>',T,'height:30px;font-size:13px')
    a=mon(40,50,640,400,.54,at(0,16,nm('内建显示器','3024 × 1964'),'width:640px;display:flex;justify-content:center')+f'<div style="position:absolute;left:0;right:0;bottom:10px;display:flex;justify-content:center"><div style="flex:none;transform:scale(.54);transform-origin:50% 100%">{bar(T,tools(T))}</div></div>',1)
    b=mon(720,110,400,250,.34,f'<div style="position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:12px">{nm("外接显示器","2560 × 1440")}{btn("改截这块",T,s="background:"+T["glass"]+";box-shadow:0 2px 10px rgba(0,0,0,.25)")}</div>',0,f'<div data-clip="1" style="position:absolute;inset:0;background:#7F95A8">{docwin(120,80,620,420)}</div>')
    page(file,title,1180,520,a+b,BG(T))
# ---- 贴图
def under(T,w,h): 
    return f'<div data-clip="1" style="position:absolute;inset:0;background:{DK(T)}"></div>'
def pincard(k=.712,op=1,s=''): return f'<div style="position:relative;width:{660*k:.0f}px;height:{242*k:.0f}px;box-shadow:0 14px 40px rgba(0,0,0,.35);border-radius:8px;overflow:hidden;opacity:{op};{s}"><div style="transform:scale({k});transform-origin:0 0;position:absolute;width:660px;height:242px" data-clip="1">{shot_img()}</div></div>'
def docwin(x,y,w,h):
    ln=['第三步 核对登录','用测试账号登录预发环境，确认能进入首页。','如果提示密码不正确，先看账号是否过期，','过期的账号在后台重置后再试一次。','','第四步 核对订单','下一笔测试订单，确认金额与优惠一致。','退款后余额应在一分钟内恢复。','','第五步 收尾','清掉测试数据，记录本次用时。']
    c=''.join(f'<div style="height:28px;font:{600 if x.startswith("第") else 400} 14px/28px {FONT};color:#33363B;white-space:nowrap">{x}</div>' for x in ln)
    return f'<div style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;background:#fff;border-radius:11px;box-shadow:0 14px 40px rgba(10,20,40,.25);overflow:hidden"><div style="height:34px;background:#F0F1F3;display:flex;align-items:center;padding:0 12px;gap:12px">{lights(L)}<span style="font-size:12px;color:#55595F">检查清单</span></div><div style="padding:16px 24px">{c}</div></div>'
def pin_menu(T,file,title):
    m=mbox(T,226,mi(T,'copy','复制','⌘C',True),mi(T,'save','保存…','⌘S'),mi(T,'edit','编辑'),mi(T,'ocr','识字'),mh(T),mi(T,'longOne','原尺寸','⌘0'),mi(T,'longAlpha','不透明度','100%'),mi(T,'longThru','鼠标穿透'),mh(T),mi(T,'eyeoff','隐藏全部贴图'),mi(T,'x','关闭','⌘W'))
    page(file,title,720,460,under(T,0,0)+at(60,50,pincard())+cursor(330,120)+at(350,138,m),DK(T))
def pin_alpha(T,file,title): # 范围 20–100%，60% 在轨道正中
    b=bar(T,f'<span style="display:flex;align-items:center;gap:12px;padding:0 6px 0 8px;font-size:13px">{ic("longAlpha",18)}{slider(T,50,180,"不透明度",60)}<span style="width:36px;text-align:right;font-variant-numeric:tabular-nums">60%</span></span>{vr(T)}{tool(T,"check","完成")}')
    page(file,title,720,460,under(T,0,0)+docwin(300,40,340,370)+at(60,118,pincard(op=.6))+at(60,298,b),DK(T))
def topbar(T,on=True): return f'<div style="position:absolute;left:0;right:0;top:0;height:30px;background:{T["glass"]};display:flex;align-items:center;justify-content:flex-end;gap:18px;padding:0 18px;box-sizing:border-box;color:{T["tx"]}"><span style="width:30px;height:24px;border-radius:6px;background:{T["ctl2"]};display:flex;align-items:center;justify-content:center">{lib.MARK(17,T["tx"])}</span>{ic("search",15)}{t("9:41",13)}</div>'
def appmenu(T,i,n,num):
    return mbox(T,258,mact(T,i,n,num),mh(T),mi(T,'search','搜索','⌃⌘J'),mi(T,'shot','区域截图','⌃⌘S'),mi(T,'ocr','截图识字'),mi(T,'trans','文字翻译'),mh(T),mi(T,'more','全部工具','›'),mi(T,'gear','设置…'),mi(T,'power','退出'))
def pin_thru(T,file,title):
    key=f'<button aria-label="取消穿透" title="取消穿透" style="position:absolute;left:-14px;top:-16px;width:36px;height:32px;border:0;border-radius:9px;background:{T["acc"]};color:{T["onacc"]};display:flex;align-items:center;justify-content:center;box-shadow:0 2px 10px rgba(0,0,0,.35)">{ic("longThru",18)}</button>'
    hl='<span style="position:absolute;left:324px;top:169px;width:154px;height:22px;background:rgba(31,111,229,.45)"></span>'
    p=f'<div style="position:relative">{pincard(op=.6)}<span style="position:absolute;inset:0;border:1.500px dashed #33363B;border-radius:8px"></span>{key}</div>'
    page(file,title,1000,460,under(T,0,0)+docwin(300,60,330,370)+hl+at(60,138,p)+cursor(474,176)+topbar(T)+at(668,36,appmenu(T,'longThru','取消穿透','1')),DK(T))
def pin_hidden(T,file,title):
    page(file,title,440,400,under(T,0,0)+topbar(T)+at(108,36,appmenu(T,'eyeoff','显示隐藏的贴图','3')),DK(T))
# ---- 状态与询问
def lstates(T,file,title):
    cell=lambda n,x:f'<div style="display:flex;flex-direction:column;gap:10px"><span style="font-size:12px;color:#494C52">{n}</span>{x}</div>'
    spin=f'<svg role="img" aria-label="进行中" width="16" height="16" viewBox="0 0 16 16" style="flex:none"><circle cx="8" cy="8" r="6" fill="none" stroke="{T["ctl2"]}" stroke-width="2"/><path d="M8 2a6 6 0 0 1 6 6" fill="none" stroke="{T["t2"]}" stroke-width="2" stroke-linecap="round"/></svg>'
    def b(i,x,*bs,c=None,close=True): 
        k=spin if i=='spin' else ic(i,17,c or T['tx'])
        return bar(T,f'<span style="padding:0 8px;display:flex;gap:9px;align-items:center;font-size:13px;white-space:nowrap">{k}{x}</span>{SP}{"".join(btn(n,T,p,s="margin-left:4px") for n,p in bs)}{tool(T,"x","取消") if close else ""}')
    W,B_=T['warn'],T['bad']
    ps=[cell('长截图：等待滚动',b('longDown','向下滚动')),
        cell('长截图：往回滚',b('longPause','向下滚才会继续',('完成',''))),
        cell('长截图：处理不过来',b('spin','正在拼接，先别滚')),
        cell('长截图：拼接对不上',b('warn','内容重复',('完成',''),('撤回末段','p'),c=W)),
        cell('长截图：对不准位移',b('warn','画面一直在动',('缩小选区','p'),c=W)),
        cell('长截图：到达长度上限',b('warn','到长度上限了',('完成','p'),c=W)),
        cell('长截图：磁盘已满',b('warn','磁盘已满',('完成',''),('重试','p'),c=B_)),
        cell('长截图：正在录屏',b('longCam','正在录屏',('回到录屏','p'))),
        cell('长截图：从截图转来',b('warn','不含刚才的标注和遮挡',('返回',''),('预览','p'),c=W,close=False)),
        cell('截图：窗口截不到',b('warn','没截到这个窗口',('重新选','p'),c=B_)),
        cell('截图：窗口关闭',f'<div style="display:flex">{badge("窗口已关闭 <span style=color:"+T["t2"]+">点按窗口重选</span>",T,"height:30px;font-size:13px")}</div>'),
        cell('截图：拖到屏幕边缘',f'<div style="display:flex">{badge("一次只能选一块屏幕",T,"height:30px;font-size:13px")}</div>'),
        cell('编辑：剪贴板里没有图片',b('warn','剪贴板里没有图片',('选图片…','p'),c=W)),
        cell('编辑：图片打不开',b('warn','打不开「截图.heic」',('换一张…','p'),c=B_))]
    page(file,title,1100,569,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:30px 32px;align-items:start">{"".join(ps)}</div>','#D3D6DA' if T is L else '#B9BDC4')
def ask(T,file,title):
    a1=alert(T,APPICON(44,T),'保存这张图的修改？','不保存就会丢失。',[btn('不保存',T,'bad'),btn('取消',T),btn('保存…',T,'p')])
    a2=alert(T,APPICON(44,T),'放弃这张长截图？',f'已拼 {LTOT*2} 像素高，放弃后无法找回。',[btn('放弃',T,'bad'),btn('继续截',T,'p')])
    a3=alert(T,APPICON(44,T),'分成 3 张保存？','高 41200 像素，单张最高 16384。',[btn('取消',T),btn('分段保存…',T,'p')])
    a4=alert(T,ic('warn',40,T['bad'],1.5),'没有保存','「桌面」空间不足，长图还在。',[btn('取消',T),btn('换个位置…',T,'p')])
    page(file,title,876,380,f'<div style="padding:40px;display:grid;grid-template-columns:repeat(2,380px);gap:36px;align-items:start">{a1}{a2}{a3}{a4}</div>',BG(T))
_=lambda f,*a,**k:(lambda:f(*a,**k))
ROWS=[
[_(long_start,L,'LongStart','长截图 · 选滚动区域'),_(long_run,L,'LongRun','长截图 · 滚动中'),_(long_run,L,'LongFast','长截图 · 滚动过快',True)],
[_(long_run,L,'LongFoot','长截图 · 有固定底栏',False,True)],
[_(long_done,L,'LongDone','长截图 · 完成'),_(long_done,L,'LongSave','长截图 · 保存',True),_(ed_long,L,'LongEditor','编辑 · 长图')],
[_(shot_more,L,'LongShotMore','截图 · 窄屏放不下时'),_(shot_win,L,'LongShotWindow','窗口截图'),_(shot_screen,L,'LongShotScreen','全屏截图 · 选屏幕')],
[_(ed_more,L,'LongEditMore','编辑 · 更多'),_(ed_crop,L,'LongEditCrop','编辑 · 裁剪'),_(ed_text,L,'LongEditText','编辑 · 文字'),_(ed_num,L,'LongEditNumber','编辑 · 编号'),_(ed_mosaic,L,'LongEditMosaic','编辑 · 马赛克')],
[_(pin_menu,L,'LongPinMenu','贴图 · 右键菜单'),_(pin_alpha,L,'LongPinOpacity','贴图 · 不透明度'),_(pin_thru,L,'LongPinThrough','贴图 · 鼠标穿透'),_(pin_hidden,L,'LongPinHidden','贴图 · 全部隐藏')],
[_(lstates,L,'LongStates','长截图与截图的各种状态'),_(ask,L,'LongAsk','长截图与编辑的询问')],
[_(long_run,D,'LongRunDark','长截图 · 滚动中'),_(long_done,D,'LongDoneDark','长截图 · 完成'),_(ed_long,D,'LongEditorDark','编辑 · 长图')],
[_(shot_more,D,'LongShotMoreDark','截图 · 窄屏放不下时'),_(ed_crop,D,'LongEditCropDark','编辑 · 裁剪'),_(pin_menu,D,'LongPinMenuDark','贴图 · 右键菜单'),_(ask,D,'LongAskDark','长截图与编辑的询问')],
]
