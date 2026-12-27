from lib import *
import base64,functools,subprocess,tempfile
@functools.cache
def _png(px):
    """应用图标的图形层，缩到要用的大小再嵌进网页。"""
    with tempfile.TemporaryDirectory() as d:
        subprocess.run(['sips','-Z',str(px),os.path.join(os.path.dirname(HERE),'App/Resources/AppIcon.icon/Assets/p.png'),'--out',d+'/p.png'],check=True,stdout=subprocess.DEVNULL)
        return base64.b64encode(open(d+'/p.png','rb').read()).decode()
def appicon(s,dark=False):
    """应用图标：斜的粗 p，黑白颗粒。颜色照 AppIcon.icon 的浅色版与深色版。"""
    bg,v=('#0E0E0E',.97) if dark else ('#F3F3F3',.03)
    px=next((n for n in(64,128,256,512) if n>=s*2),1024)
    edge='rgba(255,255,255,.16)' if dark else 'rgba(0,0,0,.08)'
    return f'<span style="flex:none;position:relative;width:{s}px;height:{s}px;border-radius:{s*.225:.1f}px;overflow:hidden;background:{bg};display:block;box-shadow:0 {max(1,s//40)}px {max(3,s//14)}px rgba(20,16,6,.22)"><img alt="" src="data:image/png;base64,{_png(px)}" style="display:block;width:100%;height:100%;filter:invert({v})"><span style="position:absolute;inset:0;border-radius:inherit;box-shadow:inset 0 0 0 1px {edge}"></span></span>'
def svg(s,b): return f'<svg aria-hidden="true" width="{s}" height="{s}" viewBox="0 0 24 24" fill="none" stroke-linecap="round" stroke-linejoin="round" style="flex:none;display:block">{b}</svg>'
def icon(f,s,fg=INK,bl='#FFFFFF',bg=BR):
    return f'<span style="flex:none;width:{s}px;height:{s}px;border-radius:{s*.225:.1f}px;background:{bg};display:flex;align-items:center;justify-content:center;box-shadow:0 {max(1,s//40)}px {max(3,s//14)}px rgba(20,16,6,.22)">{f(round(s*.68),fg,bl)}</span>'
