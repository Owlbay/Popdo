#!/usr/bin/env python3
"""把项目里的旧名换成 Popdo。可以反复运行：换过的不再动。

用法：在要改名的工作区里运行 `python3 specs/rename-popdo/rename.py`。
其他分支合并后，在最新代码上重新运行一次，不要去合并旧的改名提交。
只改 git 已跟踪的文件，不碰 ~/Library，不提交。
"""
import re
import subprocess
import sys
from pathlib import Path

CODE = ("App/", "AppTests/", "Config/", "Packages/", "MacToolkit.xcodeproj/", "Popdo.xcodeproj/")
# 次序要紧：长的、带边界的在前。
RULES = [
    ("0x4D54_4B54", "0x5050_444F"), ("MTKT", "PPDO"),
    ("MACTOOLKIT_", "POPDO_"), ("TAP_LANGUAGE", "POPDO_LANGUAGE"),
    ("local.mactoolkit", "local.popdo"), ("MacToolkit", "Popdo"),
    ("TapSettings", "PopdoSettings"), ("tapSettings", "popdoSettings"),
    ('setValue("Tap", forHTTPHeaderField: "User-Agent")', 'setValue("Popdo", forHTTPHeaderField: "User-Agent")'),
    ('"User-Agent": "Tap"', '"User-Agent": "Popdo"'),
    # 中文名后来也定为 Popdo，不加引号。说旧版的「一下」不换。
    ("在「一下」里", "在 Popdo 里"), ("从「一下」打开", "从 Popdo 打开"), ("或「一下」坏了", "或 Popdo 坏了"),
]
WORDING = "Packages/Toolkit/Tests/ContractsTests/WordingTests.swift"
SPEC, DESIGN = "specs/interface/spec.md", "specs/native-toolkit/design.md"
LINK = "[改名规格](../rename-popdo/spec.md)"

# 逐句改的：（文件，旧，新）。旧句和新句都找不到时列出来，由人看。
SENTENCES = [
    # 旧名继续禁止。新的临时文件名里没有旧名，不再需要例外。
    (WORDING, '''        // 保存用的临时文件名不给人看。环境变量 MACTOOLKIT_ 全大写，本来就匹配不上。
        let text = literal.text.replacingOccurrences(of: ".MacToolkit-", with: "")
        return banned.filter { text.contains($0) && !(literal.isAlias && oldNames.contains($0)) }
''', '''        banned.filter { literal.text.contains($0) && !(literal.isAlias && oldNames.contains($0)) }
'''),
    (WORDING, '''text: ".MacToolkit-.partial", isAlias: false)).isEmpty)''', '''text: ".MacToolkit-.partial", isAlias: false)) == ["MacToolkit"])'''),

    ("README.md", "产品名是 Popdo（旧名「一下」），MacToolkit 是工程名。", "产品名是 Popdo（旧名「一下」），本机的仓库文件夹仍叫 MacToolkit。"),
    ("design/README.md", "「一下 Tap」全部界面", "Popdo（画板里还写着旧名「一下 Tap」）全部界面"),
    ("PRD.html", "<title>MacToolkit · 功能需求文档</title>", "<title>Popdo · 功能需求文档</title>"),
    ("PRD.html", 'class="brand">MacToolkit</a>', 'class="brand">Popdo</a>'),
    ("PRD.html", "<h1>MacToolkit 功能需求文档</h1>", "<h1>Popdo 功能需求文档</h1>"),
    ("specs/search-navigation/spec.md", "「在「一下」里搜索」", "「在 Popdo 里搜索」"),
    ("specs/native-toolkit/design/providers.md", "`local.mactoolkit.app.providers`", "`local.popdo.app.providers`"),
    ("specs/native-toolkit/design/translate.md", "`NSPortName` 是 `MacToolkit`", "`NSPortName` 是 `Popdo`"),
    (DESIGN, "# MacToolkit「截图标注版」实现设计", "# Popdo「截图标注版」实现设计"),
    (DESIGN, "MacToolkit.xcodeproj/project.pbxproj     T01 建好后不再改", "Popdo.xcodeproj/project.pbxproj          T01 建好后不再改"),
    (DESIGN, "`MacToolkit.xcodeproj/project.pbxproj`、", "`Popdo.xcodeproj/project.pbxproj`、"),
    (DESIGN, "`App/Settings/TapSettingsWindow`", "`App/Settings/PopdoSettingsWindow`"),
    (DESIGN, "自动保存名 `tapSettings`", "自动保存名 `popdoSettings`"),

    ("specs/interface/revisions.md",
     "| 标题（行 1）及全文 | MacToolkit | 产品名「一下（Tap）」。仓库名、标识符、数据目录不改 |\n",
     "| 标题（行 1）及全文 | MacToolkit | 产品名「一下（Tap）」。仓库名、标识符、数据目录不改 |\n"
     f"| 同上，2026-12-25 再改 | 「一下（Tap）」，标识符、数据目录不改 | Popdo，中英文同名；工程名、标识符、数据目录一起改，见{LINK} |\n"),
    (SPEC, "- 不改 bundle id、PRODUCT_NAME、target、scheme、模块名、数据目录、锁路径、仓库名。",
     f"- 本轮不改 bundle id、PRODUCT_NAME、target、scheme、模块名、数据目录、锁路径、仓库名。除仓库名外，后来由{LINK}改掉。"),
    (SPEC, "任务卡和画板里的「一下」都指它。只改用户看得见的地方：",
     f"任务卡和画板里的「一下」都指它。工程名、标识和数据目录后来也改了，以{LINK}为准；下表是本轮改版时的范围："),
    (SPEC, "**安装与旧版**　U19 执行，顺序固定：", f"**安装与旧版**　U19 执行时的顺序如下。换到 Popdo 时标识变了，还要搬数据，照{LINK}第 4 节做："),
    (SPEC, "| 8 | 只改显示名，保留 bundle id、PRODUCT_NAME、模块名、数据目录 | 默认 |",
     f"| 8 | 只改显示名，保留 bundle id、PRODUCT_NAME、模块名、数据目录（已由{LINK}替代） | 默认 |"),
    (SPEC, "`CFBundleIdentifier` 是 `local.mactoolkit.app`，", "`CFBundleIdentifier` 是 `local.popdo.app`，"),
    (SPEC, "（白名单：`.MacToolkit-` 临时文件名、`MACTOOLKIT_` 环境变量）", ""),
    ("analysis/03-ocr-translation.md", "MacToolkit", "Popdo"),
    ("analysis/11-window-management.md", "MacToolkit", "Popdo"),
]
IMPORT = re.compile(r"(?:@\w+(?:\([^)]*\))? )*import (?:\w+ )?(\w+)")


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout


def sort_imports(old, new):
    """改名会打乱按字母排的导入。原来排好的那一段才重排。"""
    before, lines, i = old.split("\n"), new.split("\n"), 0
    while i < len(lines):
        j = i
        while j < len(lines) and IMPORT.match(lines[j]):
            j += 1
        key = lambda line: IMPORT.match(line)[1].lower()
        if j - i > 1 and [key(x) for x in before[i:j]] == sorted(key(x) for x in before[i:j]):
            lines[i:j] = sorted(lines[i:j], key=key)
        i = max(j, i + 1)
    return "\n".join(lines)


def main():
    root = Path(git("rev-parse", "--show-toplevel").strip())
    if subprocess.run(["git", "diff", "--quiet", "HEAD"], cwd=root).returncode:
        sys.exit("有没提交的改动，先提交再运行")
    files = [f for f in git("-C", str(root), "ls-files", "-z").split("\0") if f]
    changed, unsure = set(), []

    def write(name, old, new):
        if new != old:
            (root / name).write_text(new, encoding="utf-8")
            changed.add(name)

    for name in files:
        if not name.startswith(CODE) or name == WORDING or (root / name).is_symlink():
            continue
        try:
            old = new = (root / name).read_bytes().decode("utf-8")
        except UnicodeDecodeError:
            continue
        for a, b in RULES:
            new = new.replace(a, b)
        write(name, old, sort_imports(old, new) if name.endswith(".swift") else new)

    # 命令以后还会照着跑，写在哪张卡里都要对。
    for name in files:
        if name.startswith("specs/") and not name.startswith("specs/rename-popdo/") and name.endswith(".md"):
            old = (root / name).read_text(encoding="utf-8")
            write(name, old, old.replace("xcodebuild -scheme MacToolkit", "xcodebuild -scheme Popdo").replace("Release/MacToolkit.app", "Release/Popdo.app"))

    for name, a, b in SENTENCES:
        if name not in files:
            unsure.append(f"{name}：文件不在，所属分支可能还没合并")
            continue
        text = (root / name).read_text(encoding="utf-8")
        if b and b in text and (a not in text or a in b):
            continue
        if a in text:
            write(name, text, text.replace(a, b))
        elif b:
            unsure.append(f"{name}：{a.strip().splitlines()[0][:60]}")

    for name in files:
        target = name.replace("MacToolkit", "Popdo").replace("TapSettings", "PopdoSettings") if name.startswith(CODE) else name
        if target != name:
            (root / target).parent.mkdir(parents=True, exist_ok=True)
            git("-C", str(root), "mv", name, target)
            changed.add(target)
    # git 只搬文件，空目录会留下：同一处有两个工程时 xcodebuild 不肯编译。
    old = root / "MacToolkit.xcodeproj"
    for folder in sorted(old.rglob("*"), reverse=True) + [old]:
        if folder.is_dir() and not any(folder.iterdir()):
            folder.rmdir()
    if old.exists():
        unsure.append("MacToolkit.xcodeproj：里面还有没跟踪的文件，确认不要后自行删除")

    print(f"改了 {len(changed)} 个文件")
    if unsure:
        sys.exit("这些要人看：\n" + "\n".join(unsure))


if __name__ == "__main__":
    main()
