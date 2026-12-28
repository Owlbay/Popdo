# 用法：python3 docs/design/show.py <模块名>   只渲染一个模块，拼图在 build/design/png/<模块名>.png
import sys,os,subprocess,importlib,re,shutil
m=sys.argv[1]; import lib, tools
os.makedirs(lib.OUT,exist_ok=True); tools.build(); os.chdir(lib.OUT)
lib.R=os.path.abspath(f'tmp/{m}')+'/'; shutil.rmtree(f'tmp/{m}',ignore_errors=True); shutil.rmtree(f'png/{m}',ignore_errors=True); os.makedirs(f'png/{m}'); os.makedirs(f'tmp/{m}')
mod=importlib.import_module(m); lib.BOARDS.clear()
for r in mod.ROWS:
    for f in r: f()
B=list(lib.BOARDS)
out=subprocess.run(['./snap',f'png/{m}']+[f'{lib.R}{f}.dc.html:{w}x{h}' for f,_,w,h in B],capture_output=True,text=True).stdout
flat=re.sub(r'\s+','',out); 
dec=lambda s:re.sub(r'\\U([0-9a-fA-F]{4})',lambda x:chr(int(x[1],16)),s)
for part in re.findall(r'([A-Za-z0-9]+)\.png\((\d+),\((.*?)\)\)',flat):
    h=[b for b in B if b[0]==part[0]][0][3]
    print(part[0],'正常' if int(part[1])<=h and not part[2] else f'超界：内容高 {part[1]}，画板高 {h}；'+dec(part[2]))
subprocess.run(['./sheet',f'png/{m}.png','2','1000']+[f'png/{m}/{b[0]}.png' for b in B],stdout=subprocess.DEVNULL)
for b in B:
    x=open(lib.R+b[0]+'.dc.html').read()
    bad=[k for k in ('MacToolkit','None','False') if k in x]
    if bad: print(b[0],'含多余内容',bad)
print('拼图：',os.path.abspath(f'png/{m}.png'),' 单张：png/'+m+'/<画板>.png')
