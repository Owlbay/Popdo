"""编译渲染用的两个小工具到 build/design/。源文件没变就不重新编译。"""
import os,subprocess,lib
def build():
    for n in ('snap','sheet'):
        a,b=f'{lib.HERE}/{n}.swift',lib.OUT+n
        if not os.path.exists(b) or os.path.getmtime(b)<os.path.getmtime(a): subprocess.run(['swiftc','-O',a,'-o',b],check=True)
