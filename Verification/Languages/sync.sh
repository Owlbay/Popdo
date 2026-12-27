#!/bin/zsh
# sync.sh <模块>：把代码里取字的句子并进这个模块的 Localizable.xcstrings。先编译过再跑。
# 例：sync.sh LoginItem；sync.sh CapturePin；App 里的字并进 AppWords：sync.sh App
set -e
root=${0:A:h:h:h}
[ $# = 1 ] || { echo "用法：sync.sh <模块>，例如 LoginItem、CapturePin、App"; exit 64; }
temporary=$(mktemp -d); trap 'rm -rf $temporary' EXIT
table=$(/usr/bin/python3 -I - $root $1 $temporary <<'PY'
import json, pathlib, re, sys

root, module, out = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3])
sources = root / "Packages/Toolkit/Sources"
folders = {d.name: d for layer in ("Core", "Services", "Shared") for d in (sources / layer).iterdir() if d.is_dir()}
folders |= {p.name + d.name: d for p in (sources / "Plugins").iterdir() if p.is_dir() for d in p.iterdir() if d.is_dir()}
isApp = module in ("App", "AppWords")
if not isApp and module not in folders: sys.exit(f"没有叫 {module} 的模块")
# 名字必须是 Localizable.xcstrings，否则工具当成另一张表，把里面的全标成过期。
table = folders["AppWords" if isApp else module] / "Localizable.xcstrings"
if not table.exists(): sys.exit(f"还没有 {table.relative_to(root)}，先建一份空的：" + '{"sourceLanguage": "zh-Hans", "strings": {}, "version": "1.0"}')

# 包测试与应用两种构建都会产出，同一个文件取新的那份。
products = [root / "Packages/Toolkit/.build/out/Intermediates.noindex", root / "build/DerivedData/Build/Intermediates.noindex"]
target = "*" if isApp else f"{module}-t"
built = {}
for file in (f for p in products for f in p.glob(f"{'[!T]*' if isApp else 'Toolkit'}.build/Debug/{target}.build/Objects-normal/arm64/*.stringsdata")):
    built.setdefault(json.loads(file.read_text())["source"], []).append(file)


def writer(text):
    """text 是文件开头到这个字面量之前；说出它是哪个函数的参数。系统写法里的字（Text("…")）编译器也会抽出来，不要。"""
    depth, i = 0, len(text) - 1
    while i >= 0:
        c = text[i]
        if c == '"':   # 跳过同一句里前面的字面量
            i -= 1
            while i >= 0 and (text[i] != '"' or text[i - 1:i] == "\\"): i -= 1
        elif c in ")]}": depth += 1
        elif c in "([{":
            if depth: depth -= 1
            elif c != "(" or text[i - 1:i] == "\\": return ""   # 插值、数组、闭包
            else:
                before = text[max(0, i - 80):i]
                if re.search(r"(?<![\w.])(tr|name|synonyms|systemName)$|key:\s*(\.init|LocalizedStringResource)$", before): return "tr"
                if re.search(r"[\w)\]}>]$", before): return ""
                # 只为分组的括号，接着往外看
        i -= 1
    return ""


def compiled(found):
    """什么时候编译的。抽出来的字没变时编译器不重写 .stringsdata，所以旁边的 .o 更新也算。"""
    return max(f.stat().st_mtime for f in (found, found.with_suffix(".o")) if f.exists())


files = sorted((root / "App" if isApp else folders[module]).rglob("*.swift"))
stale = []
for index, swift in enumerate(files):
    found = max(built.get(str(swift), []), key=compiled, default=None)
    # 差一份就停：少读的那个文件里的句子会被当成已经不用。
    if not found or compiled(found) < swift.stat().st_mtime: stale.append(str(swift.relative_to(root))); continue
    data, code = json.loads(found.read_text()), swift.read_bytes()
    starts = [0] + [m.end() for m in re.finditer(b"\n", code)]
    def isOurs(one):
        place = one["location"]
        return writer(code[:starts[place["startingLine"] - 1] + place["startingColumn"] - 1].decode()) == "tr"
    data["tables"] = {"Localizable": [one for one in data["tables"].get("Localizable", []) if isOurs(one)]}
    (out / f"{index}.stringsdata").write_text(json.dumps(data, ensure_ascii=False))
if stale: sys.exit("这些文件改过以后还没编译，先编译再跑：\n" + "\n".join(stale))
if not files: sys.exit(f"{module} 里没有源码")
print(table)
PY
)
before=$temporary/before; cp $table $before
xcrun xcstringstool sync $table --stringsdata $temporary/*.stringsdata
[ -z "$(tail -c 1 $table)" ] || echo >> $table   # 工具会去掉文件末尾的换行
if cmp -s $before $table; then echo "没有变化：${table#$root/}"; else diff -u $before $table | tail -n +3 || true; echo "已更新：${table#$root/}"; fi
