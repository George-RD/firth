#!/usr/bin/env python3
"""Makes the archive with which Firth runs where there is neither Lean nor Rust.

    python3 tools/release/make_archive.py <directory>

builds `firth` and `firth-vm` in this checkout, at a commit without changes, and
writes `firth-<os>-<arch>.tar.gz` and its SHA-256 to the directory. The archive holds
one directory of the same name:

    bin/firth, bin/firth-vm     the commands, stripped
    lib/firth/stdlib            the standard library
    lib/firth/commit            the commit, which `firth --version` prints
    examples, docs              from the commit
    LICENSE, licences, README.md

`firth` finds the rest by its own place (`Firth.Agent.Sources.home`), so the directory
can be put anywhere. `check_archive.py` tries an archive.
"""

import gzip
import hashlib
import io
import json
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VM = ROOT / "src/runtime/vm"
MAC = sys.platform == "darwin"
# From the repository, by the place each has in the archive.
CONTENTS = {
    "stdlib": "lib/firth/stdlib",
    "examples/io": "examples/io",
    "examples/tools": "examples/tools",
    "docs/getting-started.md": "docs/getting-started.md",
    "docs/firth-agent-guide.md": "docs/firth-agent-guide.md",
    "LICENSE": "LICENSE",
    "tools/release/licences": "licences",
}
# What a Linux with glibc has without being asked. Anything else, such as a library of
# the Lean toolchain, would be missing on the machine of whoever unpacks the archive.
LINUX_LIBRARIES = {
    "libc.so.6", "libm.so.6", "libdl.so.2", "librt.so.1", "libpthread.so.0",
    "libgcc_s.so.1", "ld-linux-x86-64.so.2",
}


def output(*command, cwd=ROOT):
    return subprocess.run(command, cwd=cwd, check=True, stdout=subprocess.PIPE, text=True).stdout


def copy_from_commit(commit, stage):
    data = subprocess.run(["git", "archive", "--format=tar", commit, *CONTENTS],
                          cwd=ROOT, check=True, stdout=subprocess.PIPE).stdout
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        for member in tar:
            if not member.isfile():
                if member.isdir():
                    continue
                sys.exit(f"{member.name} is neither a file nor a directory")
            for source, place in CONTENTS.items():
                if member.name == source or member.name.startswith(source + "/"):
                    target = stage / (place + member.name[len(source):])
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(tar.extractfile(member).read())


def place_binary(built, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(built, target)
    target.chmod(0o755)
    subprocess.run(["strip", target], check=True)
    if MAC:
        # Apple's processors run only signed code, and strip breaks the linker's signature.
        subprocess.run(["codesign", "--force", "--sign", "-", target], check=True)


def needs(table, mac):
    """The libraries that a binary needs and not every system has, and the oldest glibc
    it runs with, from what `otool -L` or `objdump -p` prints."""
    if mac:
        libraries = re.findall(r"^\t(\S+) \(", table, re.M)
        foreign = [path for path in libraries if not path.startswith(("/usr/lib/", "/System/Library/"))]
    else:
        libraries = re.findall(r"^\s*NEEDED\s+(\S+)", table, re.M)
        foreign = [name for name in libraries if name not in LINUX_LIBRARIES]
    if not libraries:
        sys.exit("a binary names no library, so what it needs cannot be told")
    versions = [tuple(map(int, found.split("."))) for found in re.findall(r"\bGLIBC_([0-9.]+)", table)]
    return foreign, max(versions, default=(0,))


def system_needed(binaries):
    """Refuses a binary that would miss a library elsewhere, and says which system the
    binaries need."""
    glibc = (0,)
    for binary in binaries:
        foreign, version = needs(output(*(["otool", "-L"] if MAC else ["objdump", "-p"]), binary), MAC)
        if foreign:
            sys.exit(f"{binary.name} needs libraries that not every system has: {foreign}")
        glibc = max(glibc, version)
    if MAC:
        return (f"It was built on macOS {platform.mac_ver()[0]} for Apple's own processors (arm64). "
                "Whether an older macOS runs it was not tried.")
    return (f"It needs a Linux on x86-64 with glibc {'.'.join(map(str, glibc))} or newer (`ldd --version` says "
            "which you have) and `libgcc_s.so.1`, which nearly every such system has. A system with musl, such as "
            "Alpine, does not run it.")


def add_licences(licences):
    """The licences of what is linked into the binaries, from the toolchains and crates
    that were linked. Returns the version of GMP."""
    lean = Path(output("lean", "--print-prefix").strip())
    rust = Path(output("rustc", "--print", "sysroot", cwd=VM).strip()) / "share/doc/rust"
    for source, place in [(lean / "LICENSE", "lean/LICENSE"), (lean / "LICENSES", "lean/LICENSES"),
                          (rust / "COPYRIGHT-library.html", "rust/COPYRIGHT-library.html"),
                          (rust / "licenses/MIT.txt", "rust/MIT.txt"),
                          (rust / "licenses/Apache-2.0.txt", "rust/Apache-2.0.txt"),
                          (rust / "licenses/Unicode-3.0.txt", "rust/Unicode-3.0.txt")]:
        (licences / place).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, licences / place)
    packages = json.loads(output("cargo", "metadata", "--locked", "--format-version", "1", cwd=VM))["packages"]
    linked = output("cargo", "tree", "--locked", "-e", "normal", "--prefix", "none", cwd=VM)
    for name, version in set(re.findall(r"^(\S+) v(\S+)", linked, re.M)):
        [package] = [p for p in packages if (p["name"], p["version"]) == (name, version)]
        if package["source"] is None:
            continue  # a crate of this repository
        crate = Path(package["manifest_path"]).parent
        texts = [path for pattern in ("LICENSE*", "COPYRIGHT*", "NOTICE*") for path in crate.glob(pattern)]
        if not texts:
            sys.exit(f"the crate {name} {version} has no licence file")
        place = licences / f"rust/{name}-{version}"
        place.mkdir()
        for path in texts:
            shutil.copyfile(path, place / path.name)
    found = set(re.findall(rb"(6\.\d+\.\d+)\0", (lean / "lib/libgmp.a").read_bytes()))
    if len(found) != 1:
        sys.exit(f"cannot tell which GMP Lean brings: {found}")
    return found.pop().decode()


LICENCES = """\
# Licences

Firth itself is under the licence in `../LICENSE`. The two commands contain other
people's code, linked into them. This is what the makers of the archive found, not a
lawyer's opinion.

`bin/firth`:

| What | Licence | Text |
| --- | --- | --- |
| Lean 4 (runtime, library and the parts of the compiler that Firth uses) | Apache-2.0 | `lean/LICENSE` |
| {llvm} | Apache-2.0 with the LLVM exception | `lean/LICENSES` |
| GMP {gmp} | LGPL-3.0 or later (or GPL-2.0 or later) | `lean/LICENSES`, `GPL-3.0.txt` |
| libuv | MIT; BSD-2-Clause for tree.h; ISC for inet.c | `libuv.txt` |
| mimalloc | MIT | `mimalloc.txt` |

`lean/LICENSES` also names software that comes with Lean and is not in this archive.

`bin/firth-vm`:

| What | Licence | Text |
| --- | --- | --- |
| Rust's standard library | MIT or Apache-2.0; Unicode-3.0 for its Unicode tables; others for parts | `rust/` |
| The crates it uses | in the directory of each | `rust/<crate>-<version>/` |

## GMP

`bin/firth` uses the GNU Multiple Precision Arithmetic Library (GMP), which is covered
by the GNU Lesser General Public License. You may change GMP and link `firth` with your
version, and take `firth` apart to find mistakes in such a change.

- GMP's source is at <https://gmplib.org/download/gmp/gmp-{gmp}.tar.xz>. Firth uses the
  library that Lean {lean} brings, and has changed nothing in it.
- Firth's source is at <{url}/tree/{commit}>. In a checkout of that commit put your
  `libgmp.a` in place of `lib/libgmp.a` in the directory that `lean --print-prefix`
  names, delete `.lake/build/bin/firth` and run `lake build firth`.
"""

README = """\
# Firth for {system}

Firth is a small, experimental programming language. This directory has all that
`firth` needs: neither Lean nor Rust has to be installed. It was built from commit
[`{short}`]({url}/tree/{commit}).

Put the directory where you like and its `bin` on your `PATH`:

```sh
export PATH="$PWD/bin:$PATH"
firth --version
echo "the cat saw the dog" | firth run examples/io/word-count.firth
firth test examples/tools/calc/calc.cases.json
```

Keep `bin/firth`, `bin/firth-vm` and `lib/firth` together as they are here: `firth`
looks for the other two beside itself. A link to `bin/firth` works.

## What the system needs

{needs} `firth` also uses `/bin/sh`, `mktemp`, `mkfifo`, `rm` and `/dev/fd`.
{quarantine}
## To read on

`docs/firth-agent-guide.md` describes the language and its library,
`docs/getting-started.md` the command. Its section "Installation" is about building
from source, which you do not need. Where it says `stdlib/`, or the `stdlib` directory of
the checkout, that is `lib/firth/stdlib` here, and the VM is `bin/firth-vm`. Some of its
links and examples are only in the
[repository]({url}/tree/{commit}). `examples/` has short programs (`io/`) and
command-line tools with their specifications and tests (`tools/`).

`licences/README.md` says whose code the commands contain.
"""

QUARANTINE = """
The commands are not signed by a developer known to Apple, nor checked by Apple. macOS
refuses such a command when a browser downloaded the archive: it says that it could not
verify that `firth` is free of malware. If you trust where you got it, first compare its
SHA-256 with the one published beside it, then run this in this directory:

```sh
xattr -dr com.apple.quarantine .
```

An archive fetched with `curl` is not marked so.
"""


def in_no_commit(root, *written):
    """What git finds in `root` that is in no commit, but for the files `written`, which an
    earlier run may have left. An untracked file counts too: Cargo runs a `build.rs` that
    nobody added."""
    kept = [f":(exclude,literal){path.relative_to(root)}" for path in written if path.is_relative_to(root)]
    return output("git", "status", "--porcelain", "--untracked-files=all", "--", ".", *kept, cwd=root)


def main():
    if len(sys.argv) != 2 or sys.argv[1].startswith("-"):
        sys.exit(__doc__)
    if platform.machine() != ("arm64" if MAC else "x86_64"):
        sys.exit("archives are made only for Linux on x86-64 and macOS on arm64")
    into = Path(sys.argv[1]).resolve()
    name = f"firth-{'macos' if MAC else 'linux'}-{platform.machine()}"
    archive, checksum = into / f"{name}.tar.gz", into / f"{name}.tar.gz.sha256"
    if found := in_no_commit(ROOT, archive, checksum):
        sys.exit("this checkout has files or changes that are in no commit, so an archive could not say what it "
                 f"was built from:\n{found}")
    commit = output("git", "rev-parse", "HEAD").strip()
    subprocess.run(["lake", "build", "firth"], cwd=ROOT, check=True)
    # The place is given, since a setting of Cargo's can move it, and an older VM there goes
    # first, so that none but the one built now is packed.
    vm = VM / "target/release/firth-vm"
    vm.unlink(missing_ok=True)
    subprocess.run(["cargo", "build", "--release", "--locked", "--target-dir", VM / "target"], cwd=VM, check=True)

    into.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        stage = Path(scratch) / name
        copy_from_commit(commit, stage)
        place_binary(ROOT / ".lake/build/bin/firth", stage / "bin/firth")
        place_binary(vm, stage / "bin/firth-vm")
        (stage / "lib/firth/commit").write_text(commit + "\n")
        gmp = add_licences(stage / "licences")
        facts = dict(
            system="macOS on arm64" if MAC else "Linux on x86-64", commit=commit, short=commit[:12],
            url="https://github.com/George-RD/firth", gmp=gmp, quarantine=QUARANTINE if MAC else "",
            llvm="libc++, of LLVM (its headers; the library itself is the system's)" if MAC else
                 "libc++, libc++abi and libunwind, of LLVM",
            lean=(ROOT / "lean-toolchain").read_text().strip().split(":v")[-1],
            needs=system_needed([stage / "bin/firth", stage / "bin/firth-vm"]))
        (stage / "README.md").write_text(README.format(**facts))
        (stage / "licences/README.md").write_text(LICENCES.format(**facts))

        # The same commit and binaries give the same bytes.
        when = int(output("git", "show", "-s", "--format=%ct", commit))
        with open(archive, "wb") as raw, gzip.GzipFile("", "wb", 9, raw, when) as packed, \
                tarfile.open(fileobj=packed, mode="w") as tar:
            for path in sorted(stage.rglob("*")):
                if path.is_file():
                    member = tarfile.TarInfo(f"{name}/{path.relative_to(stage).as_posix()}")
                    member.size, member.mtime = path.stat().st_size, when
                    member.mode = 0o755 if path.parent.name == "bin" else 0o644
                    with open(path, "rb") as data:
                        tar.addfile(member, data)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    # The form that `shasum -a 256 -c` and `sha256sum -c` read.
    checksum.write_text(f"{digest}  {name}.tar.gz\n")
    print(f"{archive}: {archive.stat().st_size} bytes, sha256 {digest}, commit {commit}\n{facts['needs']}")


if __name__ == "__main__":
    main()
