#!/usr/bin/env python3
"""读全部翻译表，生成中英对照的网页 build/languages/review.html，给人通审用。

用法：python3 Verification/Languages/review.py
有出图（shots.sh）时把中英两张图并排放在一起；图属于哪些目录由 build/languages/screens.json 说明：
{"界面名": ["App/Settings/General", …]}。没有这份说明时，图只放在最前面，字按模块列。
"""
import html, json, pathlib, re

root = pathlib.Path(__file__).resolve().parents[2]
sources, out = root / "Packages/Toolkit/Sources", root / "build/languages"
holder = re.compile(r"%(?:\d+\$)?[-+0#,']*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j|L)?[@diouxXeEfFgGaAcCsSp]")
# 13 号系统字体里空格到 ~ 各字符的宽度（点），用 NSFont 量的；汉字与全角标点按 13 算。
widths = [float(w) for w in """3.6 4.0 6.1 8.1 8.1 12.0 9.2 3.8 4.9 4.9 6.1 8.1 3.8 6.1 3.8 3.9 8.1 6.0 7.8 8.1 8.3 8.0 8.2 7.3 8.2 8.2 3.8 3.8 8.1 8.1 8.1 6.6
11.9 8.7 8.5 9.2 9.4 7.7 7.4 9.6 9.6 3.4 6.9 8.5 7.3 11.3 9.6 10.0 8.2 10.0 8.4 8.2 8.2 9.5 8.7 12.5 8.7 8.4 8.5 4.3 3.9 4.3 8.1 7.5
6.4 7.1 7.9 7.2 7.9 7.4 4.6 7.8 7.6 3.1 3.1 7.0 3.2 11.2 7.5 7.6 7.9 7.8 4.9 6.7 4.6 7.5 7.0 10.0 6.7 7.0 6.9 4.9 3.3 4.9 8.1""".split()]


def width(text):
    return sum(widths[ord(c) - 32] if 32 <= ord(c) < 127 else 6.0 if "\u2010" <= c <= "\u201f" else 13.0 for c in holder.sub("00", text))


def leaves(text):
    """一种语言下写着的全部字：[(单复数等, 字, 状态)]。"""
    if not text: return []
    found = [("", text["stringUnit"]["value"], text["stringUnit"]["state"])] if "stringUnit" in text else []
    for kind in text.get("variations", {}).values():
        for name, one in kind.items(): found += [(f"{name} {path}".strip(), value, state) for path, value, state in leaves(one)]
    for name, part in text.get("substitutions", {}).items(): found += [(f"{name} {path}", value, state) for path, value, state in leaves(part)]
    return found


def pattern(key):
    """在源码里找这一条：占位符对着插值，引号与换行对着转义。"""
    parts = [re.escape(p.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("%%", "%")) for p in holder.split(key)]
    return re.compile('"' + r"\\\(.*?\)".join(parts) + '"')


def modules():
    folders = [d for layer in ("Core", "Services", "Shared") for d in sorted((sources / layer).iterdir()) if d.is_dir()]
    folders += [d for plugin in sorted((sources / "Plugins").iterdir()) if plugin.is_dir() for d in sorted(plugin.iterdir()) if d.is_dir()]
    for folder in folders:
        table = folder / "Localizable.xcstrings"
        if table.exists(): yield table, [folder] + ([root / "App"] if folder.name == "AppWords" else [])
    for table in sorted((root / "App").rglob("*.xcstrings")): yield table, []


rows = []
for table, folders in modules():
    code = {str(f.relative_to(root)): f.read_text() for folder in folders for f in sorted(folder.rglob("*.swift"))}
    for key, entry in sorted(json.loads(table.read_text())["strings"].items()):
        texts, find = entry.get("localizations", {}), pattern(key)
        chinese, english = texts.get("zh-Hans", {}).get("stringUnit", {}).get("value", key), leaves(texts.get("en"))
        ratio = max((width(value) for _, value, _ in english), default=0) / max(width(chinese), 1)
        rows.append(dict(module=str(table.parent.relative_to(root)), key=key, chinese=chinese, english=english, note=entry.get("comment", ""),
                         files=[path for path, text in code.items() if find.search(text)], pending=not english or any(state != "translated" for *_, state in english), wide=ratio > 2, ratio=ratio))


def block(title, items, shots=""):
    lines = []
    for r in items:
        marks = ("<b class=pending>待复核</b> " if r["pending"] and r["english"] else "") + ("<b class=missing>没有译</b> " if not r["english"] else "") + (f"<b class=wide>宽 {r['ratio']:.1f} 倍</b>" if r["wide"] else "")
        english = "<br>".join((f"<i>{html.escape(path)}</i> " if path else "") + html.escape(value) for path, value, _ in r["english"])
        key = f"<br><code>{html.escape(r['key'])}</code>" if r["key"] != r["chinese"] and not holder.search(r["key"]) else ""
        note = f"<br><small>{html.escape(r['note'])}</small>" if r["note"] else ""
        files = "<br>".join(html.escape(f.removeprefix("Packages/Toolkit/Sources/")) for f in r["files"]) or "没找到"
        kinds = " ".join(k for k in ("pending", "wide") if r[k])
        lines.append(f"<tr class='{kinds}'><td>{html.escape(r['chinese'])}{key}{note}</td><td>{english}</td><td>{marks}</td><td><small>{files}</small></td></tr>")
    table = f"<table><tr><th>中文<th>英文<th><th>用在哪</tr>{''.join(lines)}</table>" if lines else ""
    return f"<section><h2>{html.escape(title)} <small>{len(items)} 条</small></h2>{shots}{table}</section>"


def shots(name):
    pictures = [next((p for p in sorted(out.glob(f"{language}-*/{name}.png"), key=lambda p: ("light" not in p.parent.name, p.parent.name))), None) for language in ("zh-Hans", "en")]
    return "<div class=shots>" + "".join(f"<img src='{html.escape(str(p.relative_to(out)))}' alt=''>" if p else "<p>没有图</p>" for p in pictures) + "</div>"


names = sorted({p.stem for language in ("zh-Hans", "en") for p in out.glob(f"{language}-*/*.png")})
described = out / "screens.json"
screens = json.loads(described.read_text()) if described.exists() else {}
body, placed = [], set()
for name in names:
    items = [(i, r) for i, r in enumerate(rows) if any(f == d or f.startswith(d + "/") for f in r["files"] for d in screens.get(name, []))]
    placed |= {i for i, _ in items}
    body.append(block(name, [r for _, r in items], shots(name)))
for module in dict.fromkeys(r["module"] for r in rows):
    left = [r for i, r in enumerate(rows) if r["module"] == module and i not in placed]
    if left: body.append(block(module.removeprefix("Packages/Toolkit/Sources/"), left))

pending, wide = sum(r["pending"] for r in rows), sum(r["wide"] for r in rows)
out.mkdir(parents=True, exist_ok=True)
(out / "review.html").write_text(f"""<!doctype html><html lang="zh-Hans"><meta charset="utf-8"><title>译文通审</title>
<style>
:root {{ color-scheme: light dark }}
body {{ font: 13px -apple-system, sans-serif; margin: 24px auto; max-width: 1200px; padding: 0 20px }}
h2 {{ font-size: 16px; margin: 32px 0 8px }} small, i, code {{ opacity: .65 }} i {{ font-size: 11px }}
table {{ border-collapse: collapse; width: 100%; table-layout: fixed }} th {{ text-align: left; font-weight: 500 }}
td, th {{ padding: 6px 8px; border-bottom: 1px solid #8884; vertical-align: top; overflow-wrap: anywhere; white-space: pre-wrap }}
th:nth-child(3) {{ width: 110px }} th:nth-child(4) {{ width: 26% }}
.missing {{ color: #d33 }} .pending b, .wide b {{ font-weight: 500 }}
.shots {{ display: grid; grid-template-columns: 1fr 1fr; gap: 16px; margin-bottom: 12px }} .shots img {{ max-width: 100% }}
label {{ margin-right: 16px }}
body:has(#pending:checked) tr[class]:not(.pending), body:has(#wide:checked) tr[class]:not(.wide) {{ display: none }}
</style>
<h1>译文通审</h1><p>共 {len(rows)} 条，待复核 {pending} 条，比中文宽一倍以上 {wide} 条。</p>
<p><label><input type="checkbox" id="pending"> 只看待复核</label><label><input type="checkbox" id="wide"> 只看宽一倍以上</label></p>
{''.join(body)}</html>""")
print(f"共 {len(rows)} 条，待复核 {pending} 条，宽一倍以上 {wide} 条：{out / 'review.html'}")
