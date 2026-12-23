from lib import *
def svg(s,b): return f'<svg aria-hidden="true" width="{s}" height="{s}" viewBox="0 0 24 24" fill="none" stroke-linecap="round" stroke-linejoin="round" style="flex:none;display:block">{b}</svg>'
def icon(f,s,fg=INK,bl='#FFFFFF',bg=BR):
    return f'<span style="flex:none;width:{s}px;height:{s}px;border-radius:{s*.225:.1f}px;background:{bg};display:flex;align-items:center;justify-content:center;box-shadow:0 {max(1,s//40)}px {max(3,s//14)}px rgba(20,16,6,.22)">{f(round(s*.68),fg,bl)}</span>'
