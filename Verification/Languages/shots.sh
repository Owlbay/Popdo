#!/bin/zsh
# 把界面离屏画成图，找截断、漏译和不小心改到的地方。不启动应用、不上屏。
#   shots.sh <目录> <zh-Hans|en|long> <light|dark> <default|warm|cool> [界面名]
#   shots.sh compare <一套图> <另一套图>
# 用法、耗时与要设的 RUNNERS 见 README.md。
set -u
here=${0:A:h}

if [ "${1:-}" = compare ]; then
  [ $# = 3 ] || { echo "用法：shots.sh compare <一套图> <另一套图>"; exit 64; }
  exec swift - "${2:A}" "${3:A}" <<'SWIFT'
import AppKit
func names(_ folder: String) -> Set<String> { Set(((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".png") }) }
func pixels(_ path: String) -> (width: Int, height: Int, data: [UInt8]) {
    guard let image = (NSImage(contentsOfFile: path)?.representations.first as? NSBitmapImageRep)?.cgImage else { print("读不了：\(path)"); exit(65) }
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return (image.width, image.height, data)
}
let a = CommandLine.arguments[1], b = CommandLine.arguments[2], old = names(a), new = names(b), both = old.intersection(new).sorted()
guard !both.isEmpty else { print("没有可比的图：\(a) \(old.count) 张，\(b) \(new.count) 张"); exit(65) }
var changes = old.subtracting(new).sorted().map { "只有前一套有：\($0)" } + new.subtracting(old).sorted().map { "只有后一套有：\($0)" }
for name in both {
    let x = pixels("\(a)/\(name)"), y = pixels("\(b)/\(name)")
    if (x.width, x.height) != (y.width, y.height) { changes.append("大小不同：\(name) \(x.width / 2)×\(x.height / 2) → \(y.width / 2)×\(y.height / 2)"); continue }
    if x.data == y.data { continue }
    // 系统画的输入框，底上每次有几点颜色差 1 级（实测）。只有这种差别时另外说，不算不同。
    var count = 0, faint = 0, left = x.width, right = 0, top = x.height, bottom = 0
    for i in 0..<x.width * x.height {
        let gap = (i * 4..<i * 4 + 4).map { abs(Int(x.data[$0]) - Int(y.data[$0])) }.max()!
        if gap == 1 { faint += 1 }
        guard gap > 1 else { continue }
        count += 1; left = min(left, i % x.width); right = max(right, i % x.width); top = min(top, i / x.width); bottom = max(bottom, i / x.width)
    }
    if count == 0 { print("只差 1 级颜色，不算不同：\(name) \(faint) 个像素"); continue }
    changes.append("不同：\(name) \(count) 个像素，在 (\(left / 2), \(top / 2)) 到 (\(right / 2), \(bottom / 2)) 点之间")
}
changes.forEach { print($0) }
print("比了 \(both.count) 张，\(changes.count) 处不同")
exit(changes.isEmpty ? 0 : 1)
SWIFT
fi

[ $# = 4 ] || [ $# = 5 ] || { sed -n '2,5s/^# //p' ${0:A}; exit 64; }
root=${1:A} language=$2 look=$3 theme=$4 screen=${5:-}
[[ $language = (zh-Hans|en|long) && $look = (light|dark) ]] || { echo "语言是 zh-Hans、en、long，深浅是 light、dark"; exit 64; }
grep -q "id: \"$theme\"" $root/Packages/Toolkit/Sources/Shared/Look/Themes.swift || { echo "没有叫 $theme 的主题"; exit 64; }
[ -x "${RUNNERS:-}/apptest.sh" ] && [ -x "$RUNNERS/pkgtest.sh" ] || { echo "先设 RUNNERS：apptest.sh 与 pkgtest.sh 所在的目录，主会话派卡时给"; exit 64; }
list=${UNMOVED:-$root/Verification/Languages/unmoved.txt}
[ -f "$list" ] || { echo "没有这份清单：$list"; exit 64; }

# 应用测试不读写源码目录，宿主会停在打开那个目录上：先存到临时目录，再由这里搬。
out=$(mktemp -d); trap 'rm -rf $out' EXIT
mkdir $out/shots
typeset -A given=(POPDO_SHOTS $out/shots POPDO_LANGUAGE $language POPDO_LOOK $look POPDO_THEME $theme POPDO_UNMOVED "$(paste -sd: - < $list)")
[ -z "$screen" ] || given[POPDO_SCREEN]=$screen
for name in ${(k)given}; do export $name=$given[$name] TEST_RUNNER_$name=$given[$name]; done

failed=0 undrawn=()
run() {   # 名字 命令…
  local title=$1 code; shift
  echo "正在画：$title"
  "$@" > $out/log 2>&1; code=$?
  # pkgtest.sh 说「没有改到」时没有跑，退出码仍是 0：记下来，最后说，免得以为都画了。
  [ $code = 0 ] && { ! grep -q '^没有改到' $out/log || undrawn+=($title); return; }
  failed=1; echo "没有都通过（退出码 $code）：$title"
  awk '/^✘ Test .*recorded an issue/ { show = 1; print; next } /^↳/ && show { print; next } { show = 0 } /: error: |^没有改到|退出码 75/' $out/log | cut -c1-900 | head -80
}
# 包里有「各语言出图」套件的测试目标。界面名前面就是目标的名字，只画一个界面时不用全跑。
targets=(${(u)${(f)"$(cd $root/Packages/Toolkit/Tests && grep -rlE '@Suite.* 各语言出图' . | cut -d/ -f2)"}})
mine=${${(M)targets:#${screen%%-*}}:-}
[ -n "$mine" ] || run 应用 $RUNNERS/apptest.sh $root -only-testing:AppTests/各主题出图 -only-testing:AppTests/各语言出图
[ -n "$screen" ] && targets=($mine)
for target in $targets; do run $target $RUNNERS/pkgtest.sh $root --filter "^$target\\.各语言出图"; done

/usr/bin/python3 -I - $root $out/shots "$language-$look-$theme" "$screen" $targets <<'PY'
import json, pathlib, shutil, sys

root, made, name, screen, targets = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5:]
shots = sorted(made.glob("*.png"))
if not shots: sys.exit(f"一张都没画出来{f'：没有叫 {screen} 的界面，或上面有错' if screen else ''}")
if not screen and all(shot.stem.split("-")[0] in targets for shot in shots): sys.exit("应用的一张都没画出来，原来的图没有动")   # 多半是没编译过
out = root / "build/languages" / name
if not screen: shutil.rmtree(out, ignore_errors=True)   # 全画时不留旧的，免得拿没更新的去比
out.mkdir(parents=True, exist_ok=True)
described = out.parent / "screens.json"
screens = json.loads(described.read_text()) if described.exists() and screen else {}
wrong, leaks = set(), 0
for shot in shots:
    data = json.loads(shot.with_suffix(".json").read_text())
    screens[shot.stem] = data["sources"]
    wrong |= {s for s in data["sources"] if not (root / s).exists()}
    if data["leaks"]: leaks += 1; print(f"没有取字 {shot.stem}：{' ／ '.join(data['leaks'])}".replace("\n", " "))
    for file in (shot, shot.with_suffix(".json")): shutil.move(file, out / file.name)
described.write_text(json.dumps(screens, ensure_ascii=False, indent=1, sort_keys=True) + "\n")   # 给 review.py：字排在哪张图下面
print(f"画了 {len(shots)} 张，在 {out}" + (f"；{leaks} 张里有没取字的" if name.startswith("long") else ""))
if wrong: sys.exit("这些目录不存在，改 Screen.all 或 Gallery.draw 里写的：" + "、".join(sorted(wrong)))
PY
[ $? = 0 ] || failed=1
[ $#undrawn = 0 ] || echo "注意：这套图不全，没画 $undrawn，pkgtest.sh 没有跑它。要改这几个目标的界面时，它不能当留底"
[ $failed = 0 ]
