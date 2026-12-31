#!/usr/bin/env python3
"""The round trip of `seal.py`, and planted damage that `open` must refuse."""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
os.environ.update({f"GIT_{w}_{k}": v for w in ("AUTHOR", "COMMITTER") for k, v in (("NAME", "t"), ("EMAIL", "t@t"))})
bad = 0


def seal(*args, status=0, reason="") -> bool:
    p = subprocess.run([sys.executable, str(HERE / "seal.py"), *map(str, args)], capture_output=True, text=True)
    return p.returncode == status and reason in p.stdout + p.stderr


def check(ok: bool, what: str) -> None:
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)


def git(repo, *args) -> str:
    return subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True).stdout


with tempfile.TemporaryDirectory() as d:
    d = Path(d)
    key, other = d / "key", d / "other"
    for k in (key, other):
        k.write_text(os.urandom(32).hex() + "\n")
    git(d, "init", "-q", "--bare", "remote")
    git(d, "init", "-q", "-b", "run", "repo")
    repo, one, two = d / "repo", d / "one", d / "two"
    git(repo, "remote", "add", "origin", str(d / "remote"))
    for where, text in ((one, "first"), (two, "second")):
        (where / "a").mkdir(parents=True)
        (where / "a/f.txt").write_text(text)
    (one / "a/only-one").write_bytes(bytes(range(256)) * 50)
    put = ("put", "--key", key, "--repo", repo, "--push", "run")
    check(seal(*put, "kit-1", one, reason="kit-1 pushed") and seal(*put, "r8-001-round-1", two), "two archives are pushed")
    check(git(d / "remote", "rev-parse", "run") == git(repo, "rev-parse", "HEAD"), "the remote has them")
    out = d / "out"
    check(seal("open", "--key", key, "--repo", repo, out, reason="kit-1\nr8-001-round-1\n")
          and (out / "a/f.txt").read_text() == "second" and (out / "a/only-one").read_bytes() == bytes(range(256)) * 50,
          "they open in order, byte for byte")
    text = git(repo, "log", "--format=%B", "--name-only")
    check("f.txt" not in text and b"first" not in (repo / "kit-1.enc").read_bytes(), "no name or text of a file is readable")
    hand = subprocess.run(["bash", "-c", f"openssl enc -d -aes-256-ctr -pbkdf2 -iter 10000 -md sha256 -pass file:{key} "
                           f"-in {repo}/kit-1.enc | sha256sum"], capture_output=True, text=True).stdout.split()[0]
    check(hand in text, "the openssl line of the help gives the sha256 of the commit")

    check(seal("open", "--key", other, "--repo", repo, d / "x", status=1, reason="does not open to"), "another key is refused")
    for name, reason in (("some-task", "is not the name"), ("kit-1", "is there already")):
        check(seal(*put, name, one, status=1, reason=reason), f"an archive called {name} is refused")
    (two / "link").symlink_to("/etc/passwd")
    check(seal(*put, "kit-2", two, status=1, reason="not a plain file"), "a link is refused")
    (two / "link").unlink()

    def damaged(what: str, reason: str, change) -> None:
        """A copy whose last commit is made again after CHANGE, with the same message unless it says another."""
        copy = d / "copy"
        shutil.copytree(repo, copy)
        said = change(copy) or git(copy, "log", "-1", "--format=%B")
        git(copy, "add", "-A")
        git(copy, "commit", "-q", "--amend", "-m", said)
        check(seal("open", "--key", key, "--repo", copy, d / "x", status=1, reason=reason) and not (d / "x").exists(),
              f"{what} is refused, and nothing is unpacked")
        shutil.rmtree(copy)

    def byte(copy: Path, at: int) -> None:
        f = copy / "r8-001-round-1.enc"
        data = bytearray(f.read_bytes())
        data[at] ^= 1
        f.write_bytes(data)
    size = (repo / "r8-001-round-1.enc").stat().st_size
    for what, at in (("a changed byte in the middle", size // 2), ("a changed last byte", size - 1), ("a changed salt", 9)):
        damaged(what, "does not open to", lambda c, at=at: byte(c, at))
    damaged("a cut archive", "does not open to", lambda c: (c / "r8-001-round-1.enc").write_bytes(
        (c / "r8-001-round-1.enc").read_bytes()[:-1]) and None)
    damaged("another archive under the name", "does not open to", lambda c: shutil.copy(c / "kit-1.enc", c / "r8-001-round-1.enc") and None)
    damaged("a changed message", "does not open to", lambda c: git(c, "log", "-1", "--format=%B")[:-6] + "00000\n")
    damaged("an earlier archive changed later", "alone", lambda c: (c / "kit-1.enc").write_bytes(b"x") and None)
    damaged("an earlier archive deleted", "alone", lambda c: (c / "kit-1.enc").unlink())
    damaged("a readable file beside the archive", "alone", lambda c: (c / "notes.txt").write_text("x") and None)

    git(d, "clone", "-q", "-b", "run", str(d / "remote"), "second")
    check(seal(*put[:4], d / "second", "--push", "run", "kit-2", one), "a second driver goes on from the branch")
    sys.path.insert(0, str(HERE))
    import seal as module
    try:
        module.put(key, repo, "kit-3", one, "run", wait=0)
        check(False, "a push that is not a fast-forward is reported")
    except SystemExit as e:
        check("NOT pushed" in str(e), "a push that is not a fast-forward is reported, never forced")
print(f"{bad} failures")
sys.exit(bad > 0)
