from marks import *
# 斜的粗 p。几何与应用里的 BrandMark.swift 相同：24 格画布，竖右倾 17 度，左缘与碗相切，左上角补平。改图形要两边一起改。
def _p():
    e=lambda y,i=0:f'{14+(i-6.3-y*.2924)/.9563:.3f} {9+y:.3f}'
    c=lambda r:f'M{14-r:.3f} 9a{r} {r} 0 1 0 {2*r:.3f} 0a{r} {r} 0 1 0 {-2*r:.3f} 0z'
    return f'<path fill-rule="evenodd" d="{c(6.3)}{c(2.9)}" fill="FG"/><path d="M{e(-6.3)}L{e(-6.3,3.2)}L{e(12.3,3.2)}L{e(12.3)}z" fill="FG"/><path d="M{e(-6.3)}L14 2.700L14 5L{e(-4)}z" fill="FG"/>'
P=_p()
def pop(s,fg,dot=None): # 正在录：右下角加圆点
    return svg(s,P.replace('FG',fg)+(f'<circle cx="18.500" cy="19.500" r="3.300" fill="{dot}"/>' if dot else ''))
def pop_need(s,fg,c): # 需要处理：右下角加三角
    return svg(s,P.replace('FG',fg)+f'<path d="M18.500 16.900l3.300 5.200h-6.600z" fill="{c}" stroke="{c}" stroke-width="1.400"/>')
# 以下是落选的方案
def yi_b(s,fg,bl=None): # 点 + 一圈弧
    return svg(s,f'<path d="M4.300 12.500a7.700 7.700 0 0 1 15.400 0" stroke="{fg}" stroke-width="3"/><circle cx="12" cy="14.800" r="3.700" fill="{bl or fg}"/>')
def yi_c(s,fg,bl=None): # 一个角 + 一点
    return svg(s,f'<path d="M5.500 14.500V8A2.500 2.500 0 0 1 8 5.500h6.500" stroke="{fg}" stroke-width="3.400"/><circle cx="15" cy="15" r="4" fill="{bl or fg}"/>')
def bite(s,fg,bl=None):
    return svg(s,f'<path d="M7 4.500h6.300a5.200 5.200 0 0 0 6.200 6.200V17a2.500 2.500 0 0 1-2.500 2.500H7A2.500 2.500 0 0 1 4.500 17V7A2.500 2.500 0 0 1 7 4.500z" fill="{fg}"/><circle cx="18.500" cy="5.500" r="2.300" fill="{bl or fg}"/>')
def near(s,fg,bl=None):
    return svg(s,f'<path d="M7.500 5v14" stroke="{fg}" stroke-width="3.600"/><circle cx="15.200" cy="12" r="3.900" fill="{bl or fg}"/>')
def door(s,fg,bl=None):
    return svg(s,f'<path fill-rule="evenodd" d="M8.500 3.500h7A2.500 2.500 0 0 1 18 6v12a2.500 2.500 0 0 1-2.500 2.500h-7A2.500 2.500 0 0 1 6 18V6a2.500 2.500 0 0 1 2.500-2.500z{"M15.800 12a1.700 1.700 0 1 1-3.400 0 1.700 1.700 0 0 1 3.400 0z" if not bl else ""}" fill="{fg}"/>'+(f'<circle cx="14.100" cy="12" r="1.700" fill="{bl}"/>' if bl else ''))
ALL=[yi_b,yi_c,bite,near,door]
