import json,re,os
HERE=os.path.dirname(os.path.abspath(__file__)); ROOT=os.path.dirname(os.path.dirname(HERE)); OUT=os.path.join(ROOT,'build','design')+'/'
R=OUT+'project/'
FONT="-apple-system,BlinkMacSystemFont,'PingFang SC','Helvetica Neue',sans-serif"
L=dict(k='light',win='#FFFFFF',side='#F2F2F0',bar='#FAFAF9',tx='#1D1D1F',t2='#66666B',t3='#6F6F74',sep='#E3E3E1',ctl='#ECECEA',ctl2='#DCDCDA',card='#F6F6F4',acc='#0A66E0',onacc='#FFFFFF',sel='#0A66E0',ok='#1A7F42',warn='#9A5B00',warnbg='#FFF3DC',bad='#C4281C',badbg='#FDEBE9',shadow='0 24px 60px rgba(20,20,30,.28),0 0 0 1px rgba(0,0,0,.12)',glass='rgba(248,248,247,.96)',off='#C9C9C7',canvas='#E9E9E7')
D=dict(k='dark',win='#1F1F21',side='#29292B',bar='#262628',tx='#F2F2F3',t2='#A9A9AF',t3='#A0A0A6',sep='#3A3A3D',ctl='#39393C',ctl2='#4A4A4E',card='#28282A',acc='#3B8BFF',onacc='#0B1020',sel='#1F6FE5',ok='#4CC77A',warn='#F2B04A',warnbg='#3A2E17',bad='#FF7A6E',badbg='#432320',shadow='0 24px 60px rgba(0,0,0,.6),0 0 0 1px rgba(255,255,255,.14)',glass='rgba(44,44,47,.97)',off='#55555A',canvas='#151517')
BR='#FFB51F'; INK='#1B1A17'
I={
'filter':'<path d="M4 7h16M7 12h10M10 17h4"/>','doc':'<path d="M6.500 3.500h7l4.500 4.500v12.500h-11.500zM13.500 3.500V8H18"/>','long':'<rect x="6" y="3" width="12" height="18" rx="2"/><path d="M12 7.500v9M9 13.500l3 3 3-3"/>',
'search':'<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/>',
'shot':'<path d="M4 9V5.5A1.5 1.5 0 0 1 5.5 4H9M15 4h3.5A1.5 1.5 0 0 1 20 5.5V9M20 15v3.5a1.5 1.5 0 0 1-1.5 1.5H15M9 20H5.5A1.5 1.5 0 0 1 4 18.5V15"/><circle cx="12" cy="12" r="2.6"/>',
'win':'<rect x="3.5" y="5" width="17" height="14" rx="2.2"/><path d="M3.5 9h17"/>',
'screen':'<rect x="3" y="4.5" width="18" height="12" rx="2"/><path d="M9 20h6M12 16.5V20"/>',
'edit':'<path d="M4.5 19.5l1-4L16 5a1.8 1.8 0 0 1 2.6 0l.4.4a1.8 1.8 0 0 1 0 2.6L8.500 18.500z"/>',
'pin':'<path d="M9 4h6l-.8 6 2.8 3.200H7L9.800 10zM12 13.200V20"/>',
'clip':'<rect x="5" y="5" width="14" height="15.500" rx="2.200"/><path d="M9 5V3.800h6V5M9 11h6M9 15h4"/>',
'ocr':'<path d="M4 8V5.500A1.500 1.500 0 0 1 5.500 4H8M16 4h2.500A1.500 1.500 0 0 1 20 5.500V8M20 16v2.500a1.500 1.500 0 0 1-1.500 1.500H16M8 20H5.500A1.500 1.500 0 0 1 4 18.500V16M8.500 9h7M12 9v7"/>',
'trans':'<path d="M4 6.500h9M8.500 4.500v2M11 6.500c-.8 3.500-3.200 6-6.500 7.500M6 9.500c1.200 2 3 3.400 5.200 4.300M12.500 20l3.800-9 3.700 9M13.800 17h5"/>',
'mic':'<rect x="9" y="3.500" width="6" height="11" rx="3"/><path d="M5.500 11.500a6.500 6.500 0 0 0 13 0M12 18v3"/>',
'rec':'<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="3.500" fill="currentColor" stroke="none"/>',
'grid':'<rect x="3.500" y="5" width="17" height="14" rx="2.200"/><path d="M12 5v14M12 12h8.500"/>',
'gear':'<circle cx="12" cy="12" r="3"/><path d="M12 3.500v2.700M12 17.800v2.700M3.500 12h2.700M17.800 12h2.700M6 6l1.900 1.900M16.100 16.100L18 18M18 6l-1.900 1.900M7.900 16.100L6 18"/>',
'key':'<rect x="3" y="6.500" width="18" height="11" rx="2.200"/><path d="M6.500 10h.01M10 10h.01M13.500 10h.01M17 10h.01M8 14h8"/>',
'power':'<path d="M12 4v7.500M7.300 6.800a7 7 0 1 0 9.400 0"/>',
'undo':'<path d="M8.500 5L4.500 9l4 4M5 9h9a5 5 0 0 1 0 10h-3"/>','redo':'<path d="M15.500 5l4 4-4 4M19 9h-9a5 5 0 0 0 0 10h3"/>',
'copy':'<rect x="8.500" y="8.500" width="11" height="11" rx="2"/><path d="M15.500 8.500V6.500a2 2 0 0 0-2-2h-7a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h2"/>',
'check':'<path d="M5 12.500l4.500 4.500L19 7.500"/>','x':'<path d="M6 6l12 12M18 6L6 18"/>','plus':'<path d="M12 5v14M5 12h14"/>','minus':'<path d="M5 12h14"/>',
'more':'<circle cx="5.500" cy="12" r="1.500" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.500" fill="currentColor" stroke="none"/><circle cx="18.500" cy="12" r="1.500" fill="currentColor" stroke="none"/>',
'down':'<path d="M7 10l5 5 5-5"/>','right':'<path d="M9.500 6l6 6-6 6"/>',
'ptr':'<path d="M6 3.800l12 8.700-5.600.9L9.500 18.800z"/>','pen':'<path d="M4 16c3-9 6-9 6-4s3 6 4 1 3-6 6-3"/>',
'hl':'<path d="M9 13.500l7.500-8.500 3 2.700L12 16.200zM9 13.500L7 18l5-1.800M4 21h10"/>',
'mosaic':'<rect x="4" y="4" width="16" height="16" rx="2"/><path d="M4 4h5.300v5.300H4zM14.700 4H20v5.300h-5.300zM9.300 9.300h5.400v5.400H9.300zM4 14.700h5.300V20H4zM14.700 14.700H20V20h-5.300z" fill="currentColor" stroke="none"/>',
'redact':'<rect x="3.500" y="7.500" width="17" height="9" rx="1.500" fill="currentColor"/>',
'arrow':'<path d="M5 19L19 5M10 5h9v9"/>','rect':'<rect x="4" y="6" width="16" height="12" rx="1.500"/>','text':'<path d="M5 7V5h14v2M12 5v14M9.500 19h5"/>','num':'<circle cx="12" cy="12" r="8"/><path d="M10.500 9.500L12.500 8v8"/>','crop':'<path d="M7 3v14h14M3 7h14v14"/>',
'eyeoff':'<path d="M4 4l16 16M10 6.300A9 9 0 0 1 12 6c5 0 8 4 9 6a14 14 0 0 1-2.600 3.400M6.500 8A14 14 0 0 0 3 12c1 2 4 6 9 6a9 9 0 0 0 4-.9"/>',
'timer':'<circle cx="12" cy="13.500" r="7"/><path d="M12 13.500V9.500M9.500 3.500h5"/>','warn':'<path d="M12 4.500l8.500 15h-17zM12 10v4.500M12 17.200h.01"/>',
'save':'<path d="M12 4v10.500M7.500 10.500L12 15l4.500-4.500M4.500 19.500h15"/>','folder':'<path d="M3.500 7.500a2 2 0 0 1 2-2H9l2 2.500h7.500a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z"/>',
'stop':'<rect x="7" y="7" width="10" height="10" rx="2" fill="currentColor" stroke="none"/>','user':'<circle cx="12" cy="8" r="3.500"/><path d="M5 20c.8-4 3.600-6 7-6s6.200 2 7 6"/>','retry':'<path d="M19 12a7 7 0 1 1-2-5M19 4v4h-4"/>',
}
def ic(n,s=16,c='currentColor',w=1.7): return f'<svg aria-hidden="true" width="{s}" height="{s}" viewBox="0 0 24 24" fill="none" stroke="{c}" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round" style="flex:none;display:block">{I[n]}</svg>'
def row(*a,gap=8,s='',al='center'): return f'<div style="display:flex;align-items:{al};gap:{gap}px;{s}">{"".join(a)}</div>'
def col(*a,gap=8,s=''): return f'<div style="display:flex;flex-direction:column;gap:{gap}px;{s}">{"".join(a)}</div>'
def t(x,z=13,c='',w=400,s=''): return f'<span style="font-size:{z}px;line-height:1.4;{"color:"+c+";" if c else ""}font-weight:{w};{s}">{x}</span>'
SP='<div style="flex:1 1 0"></div>'
def sw(on,T,label='',busy=False,small=False):
    w,h=(30,18) if small else (38,22); k=h-4
    return f'<button aria-label="{label}" aria-pressed="{str(on).lower()}" style="flex:none;width:{w}px;height:{h}px;border:0;border-radius:{h}px;padding:2px;display:flex;justify-content:{"flex-end" if on else "flex-start"};background:{T["acc"] if on else T["off"]};{"opacity:.45;" if busy else ""}"><span style="width:{k}px;height:{k}px;border-radius:50%;background:#fff;box-shadow:0 1px 2px rgba(0,0,0,.3)"></span></button>'
def cap(x,T,ghost=False,z=12):
    b=f'border:1px dashed {T["t3"]};background:transparent;color:{T["t2"]}' if ghost else f'border:1px solid {T["ctl2"]};background:{T["ctl"]};color:{T["tx"]}'
    return f'<span style="flex:none;display:inline-flex;align-items:center;height:22px;padding:0 8px;border-radius:6px;font-size:{z}px;letter-spacing:1px;box-sizing:border-box;{b}">{x}</span>'
def btn(x,T,kind='',icon='',aria='',s=''):
    c={'':f'background:{T["ctl"]};color:{T["tx"]}','p':f'background:{T["acc"]};color:{T["onacc"]}','bad':f'background:{T["ctl"]};color:{T["bad"]}','plain':f'background:transparent;color:{T["tx"]}'}[kind]
    return f'<button {"aria-label="+chr(34)+aria+chr(34) if aria else ""} style="flex:none;height:28px;padding:0 {12 if x else 7}px;border:0;border-radius:7px;display:inline-flex;align-items:center;justify-content:center;gap:6px;font:500 13px {FONT.replace(chr(34),"")};{c};{s}">{ic(icon,16) if icon else ""}{x}</button>'
def lights(T,on=True):
    c=['#FF5F57','#FEBC2E','#28C840'] if on else [T['ctl2']]*3
    return row(*[f'<span style="width:12px;height:12px;border-radius:50%;background:{x}"></span>' for x in c],gap=8)
def mark(s,fg=INK,bg=None): return globals()['MARK'](s,fg,bg)
def page(file,title,w,h,body,bg='#D9DADC'):
    html=f'''<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<title>{title}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<style>
body{{margin:0}}
a{{color:#0A66E0}}a:hover{{color:#084FAD}}
</style>
</helmet>
<div style="width:{w}px;height:{h}px;box-sizing:border-box;position:relative;overflow:hidden;background:{bg};font-family:{FONT};color:#1D1D1F">{body}</div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":{w},"height":{h}}}}}'>
class Component extends DCLogic {{
renderVals() {{
return {{}};
}}
}}
</script>
</body>
</html>
'''
    os.makedirs(R,exist_ok=True); open(R+file+'.dc.html','w').write(html); BOARDS.append((file,title,w,h))
BOARDS=[]
