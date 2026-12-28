from ui2 import *; from marks import icon,svg,appicon; from simple import *
PAPER='#F3F2EE'; G='#5C5A53'
def H(cn,en,z=60): return f'<div style="display:flex;flex-direction:column;gap:2px"><span style="font-size:{z}px;font-weight:600;line-height:1.1;color:{INK}">{cn}</span><span style="font-size:{int(z*.42)}px;color:{G};line-height:1.3">{en}</span></div>'
def mbar(f,dark=False):
    bg,fg=('#2A2C30','#F4F4F2') if dark else ('#FFFFFF',INK)
    return f'<div style="height:32px;border-radius:8px;background:{bg};color:{fg};display:flex;align-items:center;gap:18px;padding:0 16px;width:fit-content">{f(18,fg)}{ic("search",15)}<span style="font-size:13px">9:41</span></div>'
def lead():
    sizes=row(*[appicon(s) for s in(96,64,32,18)],gap=22,al='flex-end')
    page('Main','推荐：Popdo',1120,560,f'<div style="position:absolute;left:72px;top:92px">{appicon(376)}</div><div style="position:absolute;left:528px;top:92px;height:376px;display:flex;flex-direction:column;justify-content:space-between">{H("Popdo","",92)}<p style="margin:0;font-size:22px;line-height:1.6;color:{INK};width:520px">搜一下，截一下，译一下。</p><div style="display:flex;flex-direction:column;gap:26px">{sizes}{row(mbar(pop),mbar(pop,True),gap=12)}</div></div>',PAPER)
def alt(file,f,cn,en,say):
    page(file,cn,540,520,f'<div style="padding:44px 48px;display:flex;flex-direction:column;gap:26px;height:100%;box-sizing:border-box">{icon(f,176)}{H(cn,en,46)}<p style="margin:0;font-size:17px;line-height:1.6;color:{INK}">{say}</p><div style="margin-top:auto">{row(icon(f,40),icon(f,20),mbar(f),mbar(f,True),gap=14)}</div></div>',PAPER)
def var(file,title,f,cap_):
    page(file,title,540,360,f'<div style="padding:40px 48px;display:flex;flex-direction:column;justify-content:space-between;height:100%;box-sizing:border-box">{row(icon(f,176),col(icon(f,48),icon(f,24),gap=16,s="align-items:flex-start"),gap=28,al="flex-end")}{row(t(cap_,17,INK,500),SP,mbar(f),mbar(f,True),gap=12)}</div>',PAPER)
def logo(file,title):
    page(file,title,540,360,f'<div style="padding:40px 48px;display:flex;flex-direction:column;justify-content:space-between;height:100%;box-sizing:border-box">{row(*[row(appicon(146,d),appicon(48,d),gap=14,al="flex-end") for d in(False,True)],gap=28,al="flex-end")}{row(t("斜的粗 p",17,INK,500),SP,mbar(pop),mbar(pop,True),gap=12)}</div>',PAPER)
def tray(file,title):
    def c(x,n,dark):
        bg,fg=('#2A2C30','#F4F4F2') if dark else ('#FFFFFF',INK)
        return f'<div style="background:{bg};color:{fg};border-radius:12px;height:120px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:12px">{x(fg)}<span style="font-size:13px">{n}</span></div>'
    idle=lambda fg:pop(36,fg)
    rec=lambda fg:f'<span style="display:flex;align-items:center;gap:9px">{pop(36,fg,"#E5352B" if fg==INK else "#FF6A5E")}<span style="font-size:18px;font-variant-numeric:tabular-nums">02:14</span></span>'
    need=lambda fg:pop_need(36,fg,"#C46A00" if fg==INK else "#F2B04A")
    cells=''.join(c(x,n,d) for d in(False,True) for x,n in[(idle,'待命'),(rec,'录制中'),(need,'需要处理')])
    page(file,title,700,360,f'<div style="padding:48px;display:grid;grid-template-columns:repeat(3,1fr);gap:24px">{cells}</div>',PAPER)
ROWS=[[lead],
 [lambda:logo('LogoA','logo'),lambda:var('LogoB','logo B',yi_b,'B　一弧一点'),lambda:var('LogoC','logo C',yi_c,'C　一角一点'),lambda:tray('Tray','菜单栏图标')],
 [lambda:alt('NameBite',bite,'一口','Bite','从屏幕上取一小口。'),lambda:alt('NameNear',near,'手边','Near','伸手就够得到。'),lambda:alt('NameDoor',door,'小门','Door','推开就用，用完关上。')]]
