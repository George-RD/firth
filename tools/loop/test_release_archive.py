#!/usr/bin/env python3
"""Checks how `tools/release/make_archive.py` reads what a binary needs, on text written
by hand in the form of `objdump -p` and `otool -L`, and that it finds what is in no
commit."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "release"))
from make_archive import in_no_commit, needs  # noqa: E402

LINUX = """
Dynamic Section:
  NEEDED               libm.so.6
  NEEDED               libc.so.6

Version References:
  required from libc.so.6:
    0x06969194 0x00 03 GLIBC_2.4
    0x09691a75 0x00 02 GLIBC_2.2.5
    0x069691b4 0x00 04 GLIBC_2.34
"""
MAC = "bin/firth:\n\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1351.0.0)\n"


class Needs(unittest.TestCase):
    def test_the_system_is_enough(self):
        self.assertEqual(needs(LINUX, False), ([], (2, 34)))
        self.assertEqual(needs(MAC, True)[0], [])

    def test_a_library_of_the_lean_toolchain_is_refused(self):
        linux = LINUX.replace("libm.so.6", "libleanshared.so")
        self.assertEqual(needs(linux, False)[0], ["libleanshared.so"])
        mac = MAC + "\t@rpath/libleanshared.dylib (compatibility version 0.0.0, current version 0.0.0)\n"
        self.assertEqual(needs(mac, True)[0], ["@rpath/libleanshared.dylib"])

    def test_text_in_another_form_is_refused(self):
        for mac in (False, True):
            with self.assertRaises(SystemExit):
                needs("firth: file format not recognised\n", mac)


class InNoCommit(unittest.TestCase):
    def test_only_the_archives_may_be_untracked(self):
        with tempfile.TemporaryDirectory() as made:
            root = Path(made).resolve()
            for command in (["init", "-q"], ["add", "."],
                            ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
                             "commit", "-q", "-m", "one"]):
                (root / "source").write_text("one")
                subprocess.run(["git", *command], cwd=root, check=True)
            into = root / "out"
            into.mkdir()
            (into / "firth.tar.gz").write_text("")
            self.assertEqual(in_no_commit(root, into), "")
            self.assertEqual(in_no_commit(root, root.parent / "elsewhere"), "?? out/firth.tar.gz\n")
            (root / "source").write_text("two")
            self.assertIn(" M source", in_no_commit(root, into))
            (root / "source").write_text("one")
            (root / "build.rs").write_text("")
            self.assertIn("?? build.rs", in_no_commit(root, into))


if __name__ == "__main__":
    unittest.main()
