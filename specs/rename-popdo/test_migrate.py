"""搬数据脚本的测试。全部用临时目录当「资源库」，不读也不写用户真实的 ~/Library。

    /usr/bin/python3 -m unittest discover -s specs/rename-popdo -p 'test_*.py'
"""
import contextlib
import datetime
import fcntl
import io
import os
import plistlib
import shutil
import signal
import sqlite3
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
import migrate  # noqa: E402

SCRIPT = Path(migrate.__file__).resolve()
HISTORY = "Data/clipboard.history/content"
BACKUP_MARK = "com.apple.metadata:com_apple_backup_excludeItem"
SECRET = "不该出现在输出里的内容"

SETTINGS = {
    "preferences.host.hotkeys": ("热键 " + SECRET).encode(),
    "preferences.clipboard.history": b"\x00\x01\xff",
    "preferences-backup.search.files": b"old",
    "host.welcomed": True,
    "NSWindow Frame tapSettings": "10 20 900 600 0 0 1512 944 ",
    "AppleLanguages": ["zh-Hans"],
    "host.askedPermission.screenCapture": True,
    "NSNavPanelExpandedSizeForOpenMode": "{800, 448}",
    "NSOSPLastRootDirectory": b"book",
    "NSWindow Frame settings": "0 0 1 1 ",
}
# 设置的值以各种写法出现在输出里的样子。
VALUES = [SECRET, repr(SECRET.encode())[2:-1], "\\x00\\x01", "10 20 900", "zh-Hans", "800, 448", "b'"]
MOVED = {
    "preferences.host.hotkeys": SETTINGS["preferences.host.hotkeys"],
    "preferences.clipboard.history": b"\x00\x01\xff",
    "preferences-backup.search.files": b"old",
    "host.welcomed": True,
    "NSWindow Frame popdoSettings": SETTINGS["NSWindow Frame tapSettings"],
    "AppleLanguages": ["zh-Hans"],
}


def make_database(target, scratch, pending=False, late="后来的"):
    """pending：最后两条只在 -wal 里，主文件里没有，与旧版被直接关机时一样。late 是它们的内容，给空的就不合规矩。"""
    scratch.mkdir()
    database = sqlite3.connect(str(scratch / "db"))
    database.execute("PRAGMA journal_mode = WAL")
    database.execute("PRAGMA wal_autocheckpoint = 0")
    database.execute("CREATE TABLE entry(id INTEGER PRIMARY KEY, title TEXT NOT NULL CHECK(title != ''))")
    database.executemany("INSERT INTO entry(title) VALUES(?)", [(SECRET,)] * 200)
    database.commit()
    database.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchall()
    if pending:
        database.execute("PRAGMA ignore_check_constraints = ON")
        database.executemany("INSERT INTO entry(title) VALUES(?)", [(late,)] * 2)
        database.commit()
    for tail in ("", "-wal", "-shm"):
        shutil.copyfile(str(scratch / ("db" + tail)), str(target) + tail)
    database.close()
    shutil.rmtree(str(scratch))


def tree(root):
    """不用脚本里的清点函数：它要是漏看了什么，这里才看得出来。"""
    found = {}
    for path in [root] + sorted(root.rglob("*")):
        info = os.lstat(str(path))
        content = os.readlink(str(path)) if path.is_symlink() else path.read_bytes() if path.is_file() else None
        found[str(path.relative_to(root))] = (stat.filemode(info.st_mode), content)
    return found


class MigrateTests(unittest.TestCase):
    def setUp(self):
        holder = tempfile.TemporaryDirectory(prefix="popdo-migrate-")
        self.addCleanup(holder.cleanup)
        self.base = Path(holder.name).resolve()
        self.library = self.base / "Library"
        self.support = self.library / "Application Support"
        (self.library / "Preferences").mkdir(parents=True)
        self.support.mkdir()
        self.places = migrate.Places(self.library, is_real=False)
        self.old, self.new = self.places.old, self.places.new

    # MARK: 造假数据、看结果

    def make_old(self, settings=SETTINGS, history=True, pending=False):
        self.old.mkdir()
        (self.old / "instance.lock").touch(mode=0o600)
        cache = self.old / "Data/search.files/cache"
        cache.mkdir(parents=True)
        make_database(cache / "index.sqlite", self.base / "scratch")
        if history:
            content = self.old / HISTORY
            for name in ("blobs", "thumbs", "tmp"):
                (content / name).mkdir(parents=True)
            for folder in (content.parent, content):
                folder.chmod(0o700)
            make_database(content / "history.sqlite", self.base / "scratch", pending)
            picture = content / "blobs/原图.png"
            picture.write_bytes(os.urandom(300_000))
            picture.chmod(0o600)
            subprocess.run(["/usr/bin/xattr", "-w", BACKUP_MARK, "x", str(picture)], check=True)
        if settings:
            migrate.write_settings(self.places.old_domain, settings)

    def call(self, command):
        """返回 (退出码, 全部输出)。每次都带 --library，不会碰到真实目录。"""
        text = io.StringIO()
        with contextlib.redirect_stdout(text), contextlib.redirect_stderr(text):
            code = migrate.main([command, "--library", str(self.library)])
        for value in VALUES:
            self.assertNotIn(value, text.getvalue())
        return code, text.getvalue()

    def state(self):
        """两边的设置和全部文件，用来确认什么都没变。"""
        files = {}
        for root in (self.old, self.new, self.places.staging):
            files[root.name] = tree(root) if root.is_dir() else migrate.exists(root)
        return files, migrate.read_settings(self.places.old_domain), migrate.read_settings(self.places.new_domain)

    def assert_stops(self, command, reason):
        """停下、说明原因，两边都没变。"""
        before = self.state()
        code, text = self.call(command)
        self.assertEqual(code, 1, text)
        self.assertIn(reason, text)
        self.assertNotIn("搬完了", text)
        self.assertNotIn("可以开始搬", text)
        self.assertEqual(self.state(), before)
        return text

    def assert_undone_then_works(self, patch, reason):
        """失败后撤干净，换回正常的再跑一次能成。"""
        with patch:
            self.assert_stops("run", reason)
        self.assertFalse(migrate.exists(self.new))
        self.assertFalse(migrate.exists(self.places.staging))
        self.assertEqual(migrate.read_settings(self.places.new_domain), {})
        self.assertEqual(self.call("run")[0], 0)
        self.assertEqual(self.call("verify")[0], 0)

    # MARK: 正常

    def test_run_copies_everything_and_leaves_old_untouched(self):
        self.make_old()
        before = self.state()
        code, text = self.call("run")
        self.assertEqual(code, 0, text)
        files, old_settings, new_settings = self.state()
        self.assertEqual(files[self.old.name], before[0][self.old.name])
        self.assertEqual(files[self.new.name], before[0][self.old.name])
        self.assertEqual(old_settings, before[1])
        self.assertEqual(migrate.differing(MOVED, new_settings), [])
        self.assertFalse(migrate.exists(self.places.staging))
        self.assertEqual(stat.S_IMODE(os.stat(str(self.new / HISTORY)).st_mode), 0o700)
        mark = subprocess.run(["/usr/bin/xattr", str(self.new / HISTORY / "blobs/原图.png")], stdout=subprocess.PIPE, check=True)
        self.assertIn(BACKUP_MARK, mark.stdout.decode())
        self.assertIn("数据库 2 个", text)

    def test_check_changes_nothing(self):
        self.make_old()
        before = self.state()
        code, text = self.call("check")
        self.assertEqual(code, 0, text)
        self.assertEqual(self.state(), before)
        self.assertIn("NSWindow Frame popdoSettings", text)
        self.assertIn("host.askedPermission.screenCapture", text)
        self.assertIn("clipboard.history", text)

    def test_verify_right_after_run(self):
        self.make_old(pending=True)
        self.assertEqual(self.call("run")[0], 0)
        before = self.state()
        self.assertEqual(self.call("verify")[0], 0)
        self.assertEqual(self.state(), before)

    def test_records_still_in_wal_are_readable(self):
        self.make_old(pending=True)
        main_only = self.base / "main-only"
        shutil.copyfile(str(self.old / HISTORY / "history.sqlite"), str(main_only))
        self.assertEqual(self.call("run")[0], 0)

        def count(path):
            with contextlib.closing(sqlite3.connect(str(path))) as database:
                return database.execute("SELECT count(*) FROM entry").fetchone()[0]
        self.assertEqual(count(main_only), 200)   # 证明那两条确实还没并入
        self.assertEqual(count(self.new / HISTORY / "history.sqlite"), 202)

    def test_other_value_types_survive(self):
        values = {"preferences.a": datetime.datetime(2026, 1, 2, 3, 4, 5), "preferences.b": 1, "preferences.c": 1.5, "preferences.d": {"x": [True, ""]}}
        self.make_old(settings=values)
        self.assertEqual(self.call("run")[0], 0)
        self.assertEqual(migrate.differing(values, migrate.read_settings(self.places.new_domain)), [])

    # MARK: 少东西

    def test_without_clipboard_history(self):
        self.make_old(history=False)
        code, text = self.call("run")
        self.assertEqual(code, 0, text)
        self.assertIn("没有剪贴板历史", text)

    def test_without_settings(self):
        self.make_old(settings=None)
        for command in ("check", "run", "verify"):
            self.assert_stops(command, "没有读到旧版的设置")
        migrate.write_settings(self.places.old_domain, {"NSOSPLastRootDirectory": b"book"})
        self.assert_stops("run", "没有读到旧版的设置")

    def test_damaged_settings_file_is_not_taken_as_empty(self):
        self.make_old(settings=None)
        for bad in (b"bplist00garbage", b"<?xml version='1.0'?><plist><dict>", b""):
            with self.subTest(bad):
                self.places.old_plist.write_bytes(bad)
                for command in ("check", "run", "verify"):
                    self.assert_stops(command, "设置文件读不出来")

    def test_damaged_new_settings_file_is_not_overwritten(self):
        self.make_old()
        self.places.new_plist.write_bytes(b"bplist00garbage")
        for command in ("check", "run"):
            self.assert_stops(command, "设置文件读不出来")
        self.assertEqual(self.places.new_plist.read_bytes(), b"bplist00garbage")

    def test_control_character_in_a_setting(self):
        self.make_old(settings=None)
        self.places.old_plist.write_bytes(plistlib.dumps({"host.welcomed": "\x01"}, fmt=plistlib.FMT_BINARY))
        text = io.StringIO()
        with contextlib.redirect_stderr(text):
            self.assertEqual(migrate.main(["run", "--library", str(self.library)]), 1)
        self.assertIn("读不出设置", text.getvalue())
        self.assertFalse(migrate.exists(self.new))

    def test_nothing_to_move(self):
        for command in ("check", "run", "verify"):
            self.assert_stops(command, "没有东西可搬")

    # MARK: 不能开始

    def test_old_app_running(self):
        self.make_old()
        with open(str(self.old / "instance.lock")) as file:
            fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
            for command in ("check", "run"):
                self.assert_stops(command, "旧版还在运行")
        self.assertEqual(self.call("run")[0], 0)
        with open(str(self.old / "instance.lock")) as file:
            fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
            self.assert_stops("verify", "旧版还在运行")

    def test_lock_is_held_until_done(self):
        self.make_old()
        real, seen = os.rename, []

        def rename(*arguments):
            with open(str(self.old / "instance.lock")) as file:
                try:
                    fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    seen.append("占着")
            real(*arguments)
        with mock.patch.object(migrate.os, "rename", rename):
            self.assertEqual(self.call("run")[0], 0)
        self.assertEqual(seen, ["占着"])

    def test_settings_saved_as_old_app_quits_are_included(self):
        self.make_old()
        real = migrate.old_lock

        def lock(places):
            migrate.write_settings(places.old_domain, {"preferences.last": b"n"})
            return real(places)
        with mock.patch.object(migrate, "old_lock", lock):
            self.assertEqual(self.call("run")[0], 0)
        self.assertIn("preferences.last", migrate.read_settings(self.places.new_domain))

    def test_missing_lock_is_not_created(self):
        self.make_old()
        (self.old / "instance.lock").unlink()
        for command in ("check", "run"):
            self.assert_stops(command, "没法确认旧版已经退出")

    def test_new_place_has_data(self):
        for is_empty in (False, True):
            with self.subTest(is_empty=is_empty):
                if not self.old.exists():
                    self.make_old()
                self.new.mkdir(exist_ok=True)
                (self.new / "instance.lock").unlink() if is_empty else (self.new / "instance.lock").touch()
                for command in ("check", "run"):
                    self.assert_stops(command, "新位置已经有东西")

    def test_new_domain_has_settings(self):
        self.make_old()
        migrate.write_settings(self.places.new_domain, {"NSOSPLastRootDirectory": b"x"})
        for command in ("check", "run"):
            self.assertIn("NSOSPLastRootDirectory", self.assert_stops(command, "新标识已经有设置"))

    def test_unknown_setting(self):
        self.make_old(settings=dict(SETTINGS, **{"host.somethingNew": SECRET}))
        for command in ("check", "run"):
            self.assertIn("host.somethingNew", self.assert_stops(command, "不认识的设置项"))

    def test_symlink(self):
        self.make_old()
        outside = self.base / "outside"
        outside.write_text("外面的")
        (self.old / "Data/link").symlink_to(outside)
        for command in ("check", "run"):
            self.assert_stops(command, "链接或特殊文件")

    def test_leftover_from_a_killed_run(self):
        self.make_old()
        self.places.staging.mkdir()
        for command in ("check", "run"):
            self.assert_stops(command, "上次搬到一半")
        # 已经改完名、只差删临时目录时被结束：其实搬完了，让人去核对而不是重来。
        self.places.staging.rmdir()
        self.assertEqual(self.call("run")[0], 0)
        self.places.staging.mkdir()
        self.assert_stops("run", "用 verify 核对")

    def test_second_run_does_not_overwrite(self):
        self.make_old()
        self.assertEqual(self.call("run")[0], 0)
        self.assert_stops("run", "新位置已经有东西")

    # MARK: 搬到一半失败

    def test_copy_differs(self):
        self.make_old()
        real = migrate.copy

        def damaged(source, target):
            real(source, target)
            picture = target / HISTORY / "blobs/原图.png"
            data = bytearray(picture.read_bytes())
            data[1000] ^= 1   # 大小不变，只有内容摘要能发现
            picture.write_bytes(bytes(data))
        self.assert_undone_then_works(mock.patch.object(migrate, "copy", damaged), "新旧文件不一致")

    def test_copy_fails(self):
        self.make_old()

        def broken(source, target):
            target.mkdir()
            raise migrate.Stop("复制没有完成")
        self.assert_undone_then_works(mock.patch.object(migrate, "copy", broken), "复制没有完成")

    def test_damaged_database(self):
        self.make_old()
        path = self.old / HISTORY / "history.sqlite"
        good = path.read_bytes()
        for name, bad in {"内容": good[:4096] + b"\xff" * (len(good) - 4096), "文件头": b"x" * len(good)}.items():
            with self.subTest(name):
                path.write_bytes(bad)
                self.assert_stops("run", "自检没有通过")
        path.write_bytes(good)
        self.assertEqual(self.call("run")[0], 0)

    def test_damage_only_in_wal(self):
        self.make_old()
        path = self.old / HISTORY / "history.sqlite"
        make_database(path, self.base / "scratch", pending=True, late="")
        self.assert_stops("run", "自检没有通过")

    def test_index_already_set_aside_as_bad_does_not_block(self):
        self.make_old()
        (self.old / "Data/search.files/cache/index.sqlite.bad").write_bytes(b"SQLite format 3\0" + b"\xff" * 5000)
        self.assertEqual(self.call("run")[0], 0)

    def test_settings_write_fails(self):
        self.make_old()
        self.assert_undone_then_works(mock.patch.object(migrate, "write_settings", side_effect=migrate.Stop("写不进去")), "写不进去")

    def test_settings_written_incompletely(self):
        self.make_old()
        real = migrate.write_settings

        def partial(domain, settings):
            real(domain, {k: v for k, v in settings.items() if k != "host.welcomed"})
        self.assertIn("host.welcomed", self.run_undone(partial))

    def run_undone(self, write):
        text = []
        real = self.call

        def call(command):
            code, output = real(command)
            text.append(output)
            return code, output
        with mock.patch.object(self, "call", call):
            self.assert_undone_then_works(mock.patch.object(migrate, "write_settings", write), "新旧设置不一致")
        return text[0]

    def test_final_rename_fails(self):
        self.make_old()
        self.assert_undone_then_works(mock.patch.object(migrate.os, "rename", side_effect=OSError(28, "No space", "x")), "读写文件时出错")

    def test_new_app_opened_in_the_middle_is_not_deleted(self):
        self.make_old()
        real = os.rename
        for key in ("preferences.host.new", "preferences.host.hotkeys"):   # 新加的键、改了已有的键
            with self.subTest(key):
                def rename(source, target):
                    self.new.mkdir()
                    (self.new / "instance.lock").touch()
                    migrate.write_settings(self.places.new_domain, {key: b"n"})
                    real(source, target)
                with mock.patch.object(migrate.os, "rename", rename):
                    code, text = self.call("run")
                self.assertEqual(code, 1)
                self.assertIn("没有撤干净", text)
                self.assertTrue((self.new / "instance.lock").exists())
                self.assertEqual(migrate.read_settings(self.places.new_domain)[key], b"n")
                self.assertFalse(migrate.exists(self.places.staging))
                shutil.rmtree(str(self.new))
                migrate.delete_settings(self.places.new_domain)

    def test_interrupted(self):
        self.make_old()
        real = migrate.write_settings
        for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            with self.subTest(number):
                def write(domain, settings):
                    real(domain, settings)
                    os.kill(os.getpid(), number)
                    time.sleep(1)
                with mock.patch.object(migrate, "write_settings", write):
                    self.assert_stops("run", "被中断了")
        self.assertEqual(self.call("run")[0], 0)

    def test_interrupted_right_after_making_staging(self):
        self.make_old()
        real = Path.mkdir

        def mkdir(path, *arguments, **options):
            real(path, *arguments, **options)
            if path == self.places.staging:
                os.kill(os.getpid(), signal.SIGINT)
                time.sleep(1)
        self.assert_undone_then_works(mock.patch.object(migrate.Path, "mkdir", mkdir), "被中断了")

    def test_interrupted_after_final_rename_still_finishes(self):
        self.make_old()
        real = os.rename

        def rename(source, target):
            real(source, target)
            os.kill(os.getpid(), signal.SIGINT)
        with mock.patch.object(migrate.os, "rename", rename):
            code, text = self.call("run")
        self.assertEqual(code, 0, text)
        self.assertEqual(self.call("verify")[0], 0)

    def test_says_what_could_not_be_undone(self):
        self.make_old()
        failing = mock.patch.object(migrate.os, "rename", side_effect=OSError(28, "No space", "x"))
        with failing, mock.patch.object(migrate, "delete_settings"), mock.patch.object(migrate.shutil, "rmtree"), \
                mock.patch.object(migrate, "check_databases", return_value=2):
            code, text = self.call("run")
        self.assertEqual(code, 1)
        self.assertIn("新标识的设置没有撤干净", text)
        self.assertIn("请手动删掉：%s" % self.places.staging, text)

    # MARK: verify 与命令本身

    def test_verify_before_run(self):
        self.make_old()
        self.assert_stops("verify", "还没有搬过")

    def test_verify_finds_changes(self):
        self.make_old()
        self.assertEqual(self.call("run")[0], 0)
        picture = self.new / HISTORY / "blobs/原图.png"
        picture.chmod(0o644)
        self.assert_stops("verify", "新旧文件不一致")
        picture.chmod(0o600)
        extra = self.new / "多出来的"
        extra.touch()
        self.assert_stops("verify", "多出来的")
        extra.unlink()
        self.assertEqual(self.call("verify")[0], 0)
        migrate.write_settings(self.places.new_domain, {"host.welcomed": 1})
        self.assert_stops("verify", "新旧设置不一致：host.welcomed")
        migrate.write_settings(self.places.new_domain, {"host.welcomed": True})
        migrate.write_settings(self.places.old_domain, {"host.somethingNew": True})
        self.assert_stops("verify", "host.somethingNew")

    def test_command_line(self):
        self.make_old()

        def start(*arguments):
            return subprocess.run(["/usr/bin/python3", str(SCRIPT), *arguments], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        for command in ("check", "run", "verify"):
            done = start(command, "--library", str(self.library))
            self.assertEqual(done.returncode, 0, done.stderr.decode())
            self.assertNotIn(SECRET, done.stdout.decode())
        self.assertEqual(start("run", "--library", str(self.library)).returncode, 1)
        self.assertEqual(start("delete", "--library", str(self.library)).returncode, 2)

    def test_real_library_is_refused_as_stand_in(self):
        # 连「真实」目录也是假的，check 也换掉，没拦住也碰不到用户的数据。
        (self.base / "link").symlink_to(self.library)
        names = ["Library", "link", "没有这个目录"] + (["library"] if (self.base / "library").exists() else [])
        for name in names:
            with self.subTest(name), mock.patch.object(migrate.Path, "home", return_value=self.base), \
                    mock.patch.object(migrate, "check") as check, contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as stopped:
                    migrate.main(["check", "--library", str(self.base / name)])
                self.assertEqual(stopped.exception.code, 2)
                check.assert_not_called()

    def test_real_mode_uses_the_right_identifiers(self):
        # 只看拼出来的名字，不去读写。写反了会直接写到旧设置上。
        places = migrate.Places(Path("/x"), is_real=True)
        self.assertEqual((places.old_domain, places.new_domain), ("local.mactoolkit.app", "local.popdo.app"))
        self.assertEqual(str(places.old), "/x/Application Support/local.mactoolkit.app")
        self.assertEqual(str(places.new), "/x/Application Support/local.popdo.app")
        self.assertEqual(str(places.old_plist), "/x/Preferences/local.mactoolkit.app.plist")

    def test_system_messages_are_not_passed_on(self):
        with self.assertRaises(migrate.Stop) as stopped:
            migrate.defaults("import", self.places.new_domain, "-", data=b"secret-word")
        self.assertNotIn("secret-word", str(stopped.exception))


if __name__ == "__main__":
    unittest.main()
