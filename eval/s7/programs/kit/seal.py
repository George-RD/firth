#!/usr/bin/env python3
"""Keep what is named after a task out of sight on a public branch until the trial is scored.

    seal.py put  --key KEY --repo REPO [--push BRANCH] NAME DIR   add DIR as NAME.enc, in one commit
    seal.py open --key KEY --repo REPO [--ref REF] OUT            check every commit, unpack all in order

KEY is a file of 64 hexadecimal digits, made with `openssl rand -hex 32`. NAME.enc is a tar
archive encrypted by `openssl enc -aes-256-ctr -pbkdf2 -iter 10000 -md sha256 -salt`. The commit
holds NAME.enc alone; its message is NAME and the sha256 of the plain archive. NAME says a
block, a set or a sample and its round, never a task.

`open` refuses the branch unless every commit adds exactly one archive, changes and deletes
none, and each archive opens to the sha256 of its message. Without this script, one archive is
checked by hand:

    openssl enc -d -aes-256-ctr -pbkdf2 -iter 10000 -md sha256 -pass file:KEY -in NAME.enc | sha256sum
"""
import argparse
import hashlib
import io
import re
import subprocess
import sys
import tarfile
import time
from pathlib import Path

NAME = re.compile(r"(kit|set|block|end)-[0-9]+|r8-[0-9]{3}-(round-[12]|lost|ruling)")
CIPHER = ("openssl", "enc", "-aes-256-ctr", "-pbkdf2", "-iter", "10000", "-md", "sha256")
SAYS = "sha256 of the plain archive: "


def stop(text: str):
    raise SystemExit(f"seal.py: {text}")


def cipher(key: Path, data: bytes, *how: str) -> bytes:
    if not re.fullmatch(r"[0-9a-f]{64}\n?", key.read_text()):
        stop(f"{key} is not 64 hexadecimal digits")
    p = subprocess.run([*CIPHER, *how, "-pass", f"file:{key}"], input=data, capture_output=True)
    if p.returncode:
        stop(f"openssl: {p.stderr.decode(errors='replace').strip()}")
    return p.stdout


def git(repo: Path, *args: str, ok: bool = True) -> subprocess.CompletedProcess:
    p = subprocess.run(["git", "-C", str(repo), *args], capture_output=True)
    if ok and p.returncode:
        stop(f"git {args[0]}: {p.stderr.decode(errors='replace').strip()}")
    return p


def pack(directory: Path) -> bytes:
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w:gz") as tar:
        for f in sorted(p for p in directory.rglob("*") if not p.is_dir()):
            if f.is_symlink() or not f.is_file():
                stop(f"{f} is not a plain file")
            tar.add(f, f.relative_to(directory).as_posix())
    return out.getvalue()


def put(key: Path, repo: Path, name: str, directory: Path, push: str | None, wait: float = 4) -> None:
    if not NAME.fullmatch(name):
        stop(f"{name!r} is not the name of a set, a block or a sample's round")
    target = repo / f"{name}.enc"
    if target.exists():
        stop(f"{target} is there already, and no archive is ever changed")
    if git(repo, "status", "--porcelain").stdout:
        stop(f"{repo} has changes that are not committed")
    plain = pack(directory)
    target.write_bytes(cipher(key, plain, "-salt"))
    if cipher(key, target.read_bytes(), "-d") != plain:
        stop(f"{target} does not open to what was put in")
    git(repo, "add", target.name)
    git(repo, "commit", "-q", "-m", f"{name}\n\n{SAYS}{hashlib.sha256(plain).hexdigest()}")
    if push:
        for n in range(4):
            if n:
                time.sleep(wait * 2 ** n)
            p = git(repo, "push", "-q", "origin", f"HEAD:refs/heads/{push}", ok=False)
            there = git(repo, "ls-remote", "origin", f"refs/heads/{push}", ok=False).stdout.split()
            if there and there[0] == git(repo, "rev-parse", "HEAD").stdout.strip():
                break
        else:
            stop(f"{name} is committed and NOT pushed: {p.stderr.decode(errors='replace').strip()}")
    print(f"{name} {'pushed' if push else 'committed'}")


def unpack(key: Path, repo: Path, ref: str, out: Path) -> list[str]:
    """The names of the archives, in order. Each is checked before it is unpacked over those before."""
    names, files = [], []
    for commit in git(repo, "rev-list", "--reverse", ref).stdout.decode().split():
        if len(git(repo, "rev-list", "--parents", "-n1", commit).stdout.split()) > 2:
            stop(f"{commit} is a merge")
        changed = git(repo, "diff-tree", "--root", "--no-commit-id", "--name-status", "--no-renames", "-r", commit
                      ).stdout.decode().splitlines()
        said = git(repo, "log", "-1", "--format=%B", commit).stdout.decode().splitlines()
        name = said[0] if said else ""
        if not NAME.fullmatch(name) or changed != [f"A\t{name}.enc"]:
            stop(f"{commit} does not add {name or 'an archive'} alone: {'; '.join(changed) or 'nothing'}")
        want = [line.removeprefix(SAYS) for line in said if line.startswith(SAYS)]
        plain = cipher(key, git(repo, "show", f"{commit}:{name}.enc").stdout, "-d")
        if want != [hashlib.sha256(plain).hexdigest()]:
            stop(f"{name}: it does not open to the sha256 of its commit: it or its message was changed, or the key "
                 "is another")
        names.append(name)
        files.append(plain)
    for plain in files:
        with tarfile.open(fileobj=io.BytesIO(plain), mode="r:gz") as tar:
            tar.extractall(out, filter="data")
    return names


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(dest="cmd", required=True)
    for cmd in ("put", "open"):
        c = sub.add_parser(cmd)
        c.add_argument("--key", type=Path, required=True)
        c.add_argument("--repo", type=Path, required=True)
        if cmd == "put":
            c.add_argument("--push", metavar="BRANCH")
            c.add_argument("name")
            c.add_argument("directory", type=Path)
        else:
            c.add_argument("--ref", default="HEAD")
            c.add_argument("out", type=Path)
    a = cli.parse_args()
    if a.cmd == "put":
        put(a.key, a.repo, a.name, a.directory, a.push)
    else:
        print("\n".join(unpack(a.key, a.repo, a.ref, a.out)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
