#!/usr/bin/env python3
"""把旧标识 local.mactoolkit.app 的设置和数据复制给 local.popdo.app。只用一次，步骤见 spec.md 第 3、4 节。

    /usr/bin/python3 migrate.py check    只看不改：会搬什么、跳过什么、能不能开始
    /usr/bin/python3 migrate.py run      搬一次；中途失败就撤掉自己写的
    /usr/bin/python3 migrate.py verify   再比一次新旧两份，要在打开新版之前跑

旧数据只读不改，也没有删除它的命令。输出只有键名、数量、大小和是否一致，不含设置的值与文件内容。
退出码：0 成功，1 停下或失败，2 命令写错。
"""
import argparse
import contextlib
import fcntl
import hashlib
import os
import plistlib
import shutil
import signal
import sqlite3
import stat
import subprocess
import sys
from pathlib import Path
from xml.parsers.expat import ExpatError

OLD, NEW = "local.mactoolkit.app", "local.popdo.app"
LOCK = "instance.lock"

# 键以 * 结尾的按开头匹配。两张清单都没有的键会让脚本停下，不悄悄丢掉。
COPIED = ["preferences.*", "preferences-backup.*", "host.welcomed", "NSWindow Frame tapSettings", "AppleLanguages"]
# 「问过权限没有」不能带过去：对新标识来说系统还没问过，照搬会跳过第一次询问。
LEFT = ["host.askedPermission.*", "NSNav*", "NSOSP*", "NSWindow Frame settings"]
RENAMED = {"NSWindow Frame tapSettings": "NSWindow Frame popdoSettings"}


class Stop(Exception):
    """不能继续。文字直接给用户看。"""


class Places:
    def __init__(self, library, is_real):
        support, preferences = library / "Application Support", library / "Preferences"
        self.old, self.new = support / OLD, support / NEW
        # 复制到正式位置旁边，最后只改一次名，中途不会露出半份数据。
        self.staging = support / (NEW + ".migrating")
        # 替身也走系统的 defaults，只是把标识换成文件路径，这样测到的就是真正用的那条路。
        self.old_domain = OLD if is_real else str(preferences / OLD)
        self.new_domain = NEW if is_real else str(preferences / NEW)
        self.old_plist, self.new_plist = preferences / (OLD + ".plist"), preferences / (NEW + ".plist")


# MARK: 设置

def defaults(*arguments, data=None):
    done = subprocess.run(["/usr/bin/defaults", *arguments], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    # 不带出系统的原话，里面可能有设置的值。
    if done.returncode != 0:
        raise Stop("系统的 defaults %s 没有成功" % arguments[0])
    return done.stdout


def read_settings(domain):
    try:
        return plistlib.loads(defaults("export", domain, "-"))
    except (plistlib.InvalidFileException, ValueError, ExpatError):
        raise Stop("读不出设置") from None


def refuse_damaged(plist):
    """设置文件坏了时，defaults 当它是空的，也不报错。照着做会漏搬，或盖掉别的东西。"""
    if not exists(plist):
        return
    try:
        with open(str(plist), "rb") as file:
            plistlib.load(file)
    except (plistlib.InvalidFileException, ValueError, ExpatError, EOFError, IndexError, OverflowError):
        raise Stop("设置文件读不出来，可能坏了：%s" % plist) from None


def write_settings(domain, settings):
    defaults("import", domain, "-", data=plistlib.dumps(settings))


def delete_settings(domain):
    defaults("delete", domain)


def matches(key, patterns):
    return any(key.startswith(p[:-1]) if p.endswith("*") else key == p for p in patterns)


def sort_settings(settings):
    """分成要写进新标识的、留下的键、不认识的键。"""
    copied = {RENAMED.get(k, k): v for k, v in settings.items() if matches(k, COPIED)}
    left = sorted(k for k in settings if matches(k, LEFT))
    unknown = sorted(k for k in settings if not matches(k, COPIED) and not matches(k, LEFT))
    return copied, left, unknown


def differing(expected, found):
    """不一致的键名。类型也要相同：1 和 True 在 Python 里相等，存成设置却不一样。"""
    missing = object()

    def dump(value):
        return missing if value is missing else plistlib.dumps({"v": value})

    return sorted(k for k in expected.keys() | found.keys() if dump(expected.get(k, missing)) != dump(found.get(k, missing)))


# MARK: 文件

def exists(path):
    return os.path.lexists(str(path))


def listing(root):
    """相对路径 → (类别, 权限, 大小)。遇到链接等特殊文件就停，不跟过去。"""
    def entry(path):
        info = os.lstat(str(path))
        if stat.S_ISDIR(info.st_mode):
            return "目录", stat.S_IMODE(info.st_mode), 0
        if stat.S_ISREG(info.st_mode):
            return "文件", stat.S_IMODE(info.st_mode), info.st_size
        raise Stop("旧数据里有链接或特殊文件，不能照搬：%s" % path)

    def fail(error):
        raise error

    found = {".": entry(root)}
    if found["."][0] != "目录":
        raise Stop("这里应该是一个目录：%s" % root)
    for folder, folders, files in os.walk(str(root), onerror=fail):
        for name in folders + files:
            path = Path(folder, name)
            found[str(path.relative_to(root))] = entry(path)
    return found


def digest(path):
    total = hashlib.sha256()
    with open(str(path), "rb") as file:
        for block in iter(lambda: file.read(1 << 20), b""):
            total.update(block)
    return total.digest()


def snapshot(root):
    """在 listing 之外加上每个文件的内容摘要。"""
    return {name: found + (digest(root / name) if found[0] == "文件" else None,) for name, found in listing(root).items()}


def copy(source, target):
    # ditto 连扩展属性一起带上，剪贴板用它标着哪些文件不进备份。
    done = subprocess.run(["/usr/bin/ditto", str(source), str(target)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if done.returncode != 0:
        raise Stop("复制没有完成，可能是磁盘空间不够")


def is_database(path):
    # 搜索索引坏了以后会留一份 .bad，本来就是坏的，照搬即可。
    if path.name.endswith(".bad"):
        return False
    with open(str(path), "rb") as file:
        return file.read(16) == b"SQLite format 3\0" or path.suffix == ".sqlite"


def check_databases(root, scratch):
    """自检 root 里的数据库，返回查了几个。打开数据库会改它的附属文件，所以另拷一份到 scratch 再开。"""
    files = [name for name, found in listing(root).items() if found[0] == "文件"]
    databases = sorted(name for name in files if is_database(root / name))
    for name in databases:
        scratch.mkdir(mode=0o700)
        try:
            for tail in ("", "-wal", "-shm"):
                if name + tail in files:
                    shutil.copyfile(str(root / (name + tail)), str(scratch / ("db" + tail)))
            with contextlib.closing(sqlite3.connect(str(scratch / "db"))) as database:
                result = database.execute("PRAGMA integrity_check").fetchall()
        except sqlite3.Error:
            result = None
        finally:
            shutil.rmtree(str(scratch))
        if result != [("ok",)]:
            raise Stop("数据库自检没有通过：%s" % name)
    return len(databases)


# MARK: 开始前的检查

@contextlib.contextmanager
def old_lock(places):
    """占住旧版的锁，直到搬完。旧版开着时占不到；占着时旧版也打不开。不新建锁文件。"""
    try:
        descriptor = os.open(str(places.old / LOCK), os.O_RDWR | os.O_CLOEXEC | os.O_NOFOLLOW)
    except OSError:
        raise Stop("打不开旧版的锁文件，没法确认旧版已经退出：%s" % (places.old / LOCK)) from None
    try:
        try:
            fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Stop("旧版还在运行，请先正常退出它") from None
        yield
    finally:
        os.close(descriptor)


def read_old(places):
    refuse_damaged(places.old_plist)
    settings = read_settings(places.old_domain)
    if not exists(places.old) and not settings:
        raise Stop("没有找到旧版的设置和数据，没有东西可搬")
    # 用过的旧版不会一项都没有。多半是没读到，比如用了 sudo，读的是另一个用户的。
    if not sort_settings(settings)[0]:
        raise Stop("有旧数据，却没有读到旧版的设置。不要用 sudo，确认设置还在再来")
    return settings


def size(count):
    return "%.1f MB" % (count / 1e6) if count >= 1e5 else "%d 字节" % count


def survey(places, settings):
    """能搬就列出清单并返回要写的设置，否则抛 Stop。只读。"""
    if exists(places.new):
        names = sorted(os.listdir(str(places.new))) if places.new.is_dir() else []
        raise Stop("新位置已经有东西，不覆盖：%s（%s）。刚搬过的话，用 verify 核对" % (places.new, "、".join(names) or "空的"))
    if exists(places.staging):
        raise Stop("上次搬到一半被强行结束，留下了 %s。等几秒让复制停下，再删掉它重来" % places.staging)
    refuse_damaged(places.new_plist)
    present = sorted(read_settings(places.new_domain))
    if present:
        raise Stop("新标识已经有设置，不覆盖：%s" % "、".join(present))
    copied, left, unknown = sort_settings(settings)
    if unknown:
        raise Stop("有不认识的设置项，先决定搬不搬：%s" % "、".join(unknown))

    files = listing(places.old)
    print("要搬的设置 %d 项：" % len(copied))
    for key in sorted(settings):
        if matches(key, COPIED):
            print("  " + key + (" → " + RENAMED[key] if key in RENAMED else ""))
    print("不搬的设置 %d 项：%s" % (len(left), "、".join(left) or "无"))
    groups = {}
    for name, (kind, _, count) in files.items():
        if kind == "文件":
            parts = Path(name).parts
            group = parts[1] if parts[0] == "Data" and len(parts) > 2 else parts[0]
            total = groups.setdefault(group, [0, 0])
            total[0] += 1
            total[1] += count
    print("要搬的文件：")
    for group, (number, count) in sorted(groups.items()):
        print("  %s：%d 个，%s" % (group, number, size(count)))
    if "clipboard.history" not in groups:
        print("  注意：旧版没有剪贴板历史")
    return copied


# MARK: 命令

def check(places):
    survey(places, read_old(places))
    # 放在后面：旧版还开着时也能先看到清单。
    with old_lock(places):
        print("可以开始搬。")


def run(places):
    read_old(places)
    with old_lock(places):
        # 占到锁以后再读一次，旧版退出时可能刚写过。
        expected = survey(places, read_old(places))
        copied, has_written = places.staging / "app", False
        try:
            places.staging.mkdir(mode=0o700)
            copy(places.old, copied)
            before = snapshot(places.old)
            compare_files(before, snapshot(copied))
            count = check_databases(copied, places.staging / "check")
            has_written = True
            write_settings(places.new_domain, expected)
            compare_settings(expected, read_settings(places.new_domain))
            # 从这里起不再接受中断，免得已经改完名又去撤。
            for number in INTERRUPTS:
                signal.signal(number, signal.SIG_IGN)
            os.rename(str(copied), str(places.new))
        except BaseException:
            for number in INTERRUPTS:
                signal.signal(number, signal.SIG_IGN)
            undo(places, expected if has_written else None)
            raise
        shutil.rmtree(str(places.staging), ignore_errors=True)
    files = sum(1 for found in before.values() if found[0] == "文件")
    print("搬完了：设置 %d 项、文件 %d 个，逐个比对一致；数据库 %d 个，自检通过。旧数据没有动。" % (len(expected), files, count))
    if exists(places.staging):
        print("临时目录没有删干净，可以手动删掉：%s" % places.staging)


def undo(places, written):
    """撤掉这次写的。撤不干净就说出来，不盖住原来的错误。"""
    shutil.rmtree(str(places.staging), ignore_errors=True)
    if exists(places.staging):
        print("临时目录没有删干净，请手动删掉：%s" % places.staging, file=sys.stderr)
    if written is None:
        return
    try:
        found = read_settings(places.new_domain)
        # 开始前这里是空的，多出来的键、不同的值只可能是别人刚写的，那就不删。缺几项是自己没写完，照删。
        if differing({k: v for k, v in written.items() if k in found}, found):
            raise Stop("有别的程序也在写")
        if found:
            delete_settings(places.new_domain)
            if read_settings(places.new_domain):
                raise Stop("还在")
    except Stop:
        print("新标识的设置没有撤干净，重来之前要先清掉：%s" % NEW, file=sys.stderr)


def compare_files(old, new):
    different = sorted(name for name in old.keys() | new.keys() if old.get(name) != new.get(name))
    if different:
        raise Stop("新旧文件不一致，共 %d 个：%s" % (len(different), "、".join(different[:10])))


def compare_settings(expected, found):
    different = differing(expected, found)
    if different:
        raise Stop("新旧设置不一致：%s" % "、".join(different))


def verify(places):
    read_old(places)
    if not exists(places.new):
        raise Stop("还没有搬过：%s 不存在" % places.new)
    with old_lock(places):
        expected, _, unknown = sort_settings(read_old(places))
        if unknown:
            raise Stop("旧设置里有不认识的项：%s" % "、".join(unknown))
        compare_settings(expected, read_settings(places.new_domain))
        old = snapshot(places.old)
        compare_files(old, snapshot(places.new))
    files = sum(1 for found in old.values() if found[0] == "文件")
    print("新旧一致：设置 %d 项、文件 %d 个。" % (len(expected), files))


INTERRUPTS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


def interrupted(number, frame):
    raise Stop("被中断了")


def main(arguments=None):
    parser = argparse.ArgumentParser(description="把旧版的设置和数据复制给 Popdo")
    parser.add_argument("command", choices=["check", "run", "verify"])
    parser.add_argument("--library", type=Path, help="替身的「资源库」目录，测试用；不给就是真实的 ~/Library")
    chosen = parser.parse_args(arguments)
    real = Path.home() / "Library"
    if chosen.library is not None:
        if not chosen.library.is_dir():
            parser.error("没有这个替身目录")
        # 不比较文字：磁盘不分大小写，换个写法仍是同一个目录。
        if real.exists() and os.path.samefile(str(chosen.library), str(real)):
            parser.error("--library 只用于替身目录")
    places = Places((chosen.library or real).resolve(), is_real=chosen.library is None)
    before = {number: signal.signal(number, interrupted) for number in INTERRUPTS}
    try:
        {"check": check, "run": run, "verify": verify}[chosen.command](places)
    except (Stop, OSError) as problem:
        text = str(problem) if isinstance(problem, Stop) else "读写文件时出错：%s（%s）" % (problem.strerror, problem.filename)
        print("停下了：" + text, file=sys.stderr)
        return 1
    finally:
        for number, handler in before.items():
            signal.signal(number, handler)
    return 0


if __name__ == "__main__":
    sys.exit(main())
