import json,subprocess,sys,os,shutil,importlib,datetime,re
# 用法：python3 docs/design/run.py   生成全部画板到 build/design/project，渲染到 build/design/png/all，并更新 docs/design/boards.md
import lib; from base1 import *; import names, tools
f=lambda m:importlib.import_module(m).ROWS
PAGES=[('brand','名称与 logo',names.ROWS),('base','搜索与设置',SETUP+SETUP_S+f('f_base')+f('f_search')+SETUP_D),('shot','截图、编辑、贴图',SHOT+f('f_long')+SHOT_D)]
PAGES+=[('phrases','常用短语',f('f_phrases')),('clip','剪贴板',f('f_clip')),('lang','识字与翻译',f('f_lang')),('mic','语音输入',f('f_mic')),('rec','录制',f('f_rec')),('win','窗口布局',f('f_win')),('mouse','鼠标',f('f_mouse')),('keys','全部快捷键',f('f_keys')),('sheet','快捷键整表',f('f_sheet')),('about','关于与更新',f('f_about'))]
os.makedirs(lib.OUT,exist_ok=True); tools.build(); os.chdir(lib.OUT); shutil.rmtree('project',ignore_errors=True); os.makedirs('project'); shutil.rmtree('png/all',ignore_errors=True); os.makedirs('png/all')
lib.BOARDS.clear(); boards={}; order=[]
for pid,_,rows in PAGES:
    y=0
    for r in rows:
        x=0; hh=0
        for fn in r:
            fn(); n,ti,w,h=lib.BOARDS[-1]; ti=re.sub('（深色）|^深色 · ','',ti); ti=ti if n=='Main' else ti.replace('：',' · ').replace('，',' · '); ti=('深色 · ' if n.endswith('Dark') else '')+ti; k=n+'.dc.html'; assert k not in boards,k
            boards[k]=dict(x=x,y=y,w=w,h=h,title=ti,page=pid); order.append(k); x+=w+80; hh=max(hh,h)
        y+=hh+120
json.dump({"v":3,"createdOnFiles":{"v":1,"at":datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')},"title":"名称、logo 与界面设计","launch":{"view":"canvas"},"pages":[{"id":p,"name":n} for p,n,_ in PAGES],"boards":boards,"order":order,"notes":{},"designSystems":[]},open(lib.R+'canvas.json','w'),ensure_ascii=False,indent=1)
B=lib.BOARDS; ps=[subprocess.Popen(['./snap','png/all']+[f'{lib.R}{b[0]}.dc.html:{b[2]}x{b[3]}' for b in B[i::8]],stdout=subprocess.PIPE,text=True) for i in range(8)]
flat=''.join(re.sub(r'\s+','',p.communicate()[0]) for p in ps); H={b[0]:b[3] for b in B}
bad=[(a,h) for a,h,x in re.findall(r'([A-Za-z0-9]+)\.png\((\d+),\((.*?)\)\)',flat) if int(h)>H[a] or x]
print(len(B),'张；渲染',flat.count('.png('),'；超界',bad)
from html.parser import HTMLParser
class P(HTMLParser):
    V={'br','meta','input','img','link','rect','path','circle','line','ellipse','polygon','polyline','use','hr'}
    def __init__(s): super().__init__(); s.st=[]; s.err=[]
    def handle_starttag(s,t,a):
        if t not in s.V: s.st.append(t)
    def handle_startendtag(s,t,a): pass
    def handle_endtag(s,t):
        if t not in s.V and (not s.st or s.st.pop()!=t): s.err.append(t)
for b in B:
    x=open(lib.R+b[0]+'.dc.html').read(); p=P(); p.feed(x); w=[m for m in('{{','MacToolkit','镊子','应用名','False','None') if m in x]
    if p.err or p.st or w: print(b[0],p.err[:3],p.st[:3],w)
json.dump([{"as":"project/"+n,"path":lib.R+n} for n in ['canvas.json']+order],open('publish.json','w'))
with open(lib.HERE+'/boards.md','w') as o:
    o.write('# 画板清单\n\n由 `python3 docs/design/run.py` 生成，不要手改。图片在 `build/design/png/all/<名称>.png`（两倍像素）。\n')
    for pid,n,_ in PAGES:
        o.write(f'\n## {n}\n\n| 名称 | 内容 | 尺寸 |\n|---|---|---|\n'+''.join(f'| {k[:-8]} | {boards[k]["title"]} | {boards[k]["w"]} × {boards[k]["h"]} |\n' for k in order if boards[k]['page']==pid))
