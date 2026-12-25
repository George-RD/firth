"""Small runs of the pieces of `firth run` that failed in firthCliTest."""
import os
import re
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

FIRTH, VM = (str(Path(p).resolve()) for p in (".lake/build/bin/firth", "src/runtime/vm/target/release/firth-vm"))
source = Path("src/agent/Firth/Cli/Pipeline.lean").read_text()
body = source.split("def programScript : String :=\n")[1].split("\n\n")[0]
SCRIPT = "".join(part.replace('\\"', '"').replace("\\n", "\n") for part in re.findall(r'"((?:[^"\\]|\\.)*)"', body))
work = Path(tempfile.mkdtemp())


def stacks(pid):
    if shutil.which("sample"):
        shown = subprocess.run(["sample", str(pid), "1", "-mayDie"], capture_output=True, text=True).stdout
        print("\n".join(line[:140] for line in shown.split("Call graph:")[-1].split("Total number")[0].splitlines()[:25]))
    if shutil.which("lsof"):
        print(subprocess.run(["lsof", "-a", "-p", str(pid), "-d", "0-20"], capture_output=True, text=True).stdout)


def sh(name, script, *args):
    ran = subprocess.run(["/bin/sh", "-c", script, "sh", *args], capture_output=True, text=True, timeout=60)
    print(f"{name}: status {ran.returncode}, out {ran.stdout!r}, err {ran.stderr!r}", flush=True)


print(SCRIPT)
sh("is a closed stream seen as closed", "{ if (: 4>&1) 2>/dev/null; then echo open >&2; else echo closed >&2; fi; } >&-")
sh("a pipe that nobody reads, echo", 'mkfifo "$1/a" && command exec 4<>"$1/a" 1>"$1/a" 4>&-; trap "" PIPE; echo x; echo "status $?" >&2', str(work))
sh("a pipe that nobody reads, a program", 'mkfifo "$1/b" && command exec 4<>"$1/b" 1>"$1/b" 4>&-; perl -e \'$SIG{PIPE}="IGNORE"; $n = syswrite(STDOUT, "x"); print STDERR defined $n ? "wrote" : "failed: $!"\'', str(work))
sh("firth with standard output closed", '"$1" run examples/io/echo.firth -- a >&-; echo "status $?" >&2', FIRTH)
sh("which descriptors its VM has", 'printf \'#!/bin/sh\\n[ $# -gt 1 ] || exit 64\\nlsof -a -p $$ -d 0-20 >&2\\nexit 3\\n\' > "$2/fds"; chmod +x "$2/fds"; "$1" run examples/io/echo.firth --vm "$2/fds" -- a >&-', FIRTH, str(work))
for path in ("/dev/stdout", "/dev/fd/1"):
    sh(f"identity of {path}", 'stat -L -f "%d %i %HT" "$1"; stat -f "%d %i %HT" "$2"', path, str(work / "a"))

for name, code in (("a VM without exec, status 2", "exit 2"), ("the same that writes", "echo usage >&2\nexit 2"), ("a VM that refuses, 65", "[ $# -gt 1 ] || exit 64\nexit 65")):
    vm = work / "vm"
    vm.write_text(f"#!/bin/sh\n{code}\n")
    vm.chmod(0o755)
    ends, hung = {}, 0
    for turn in range(60):
        run = subprocess.Popen([FIRTH, "run", "examples/io/echo.firth", "--vm", vm, "--", "hi"], stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL, start_new_session=True)
        try:
            status = run.wait(10)
        except subprocess.TimeoutExpired:
            status, hung = "hangs", hung + 1
            under = subprocess.run(["ps", "-axo", "pid,ppid,pgid,stat,command"], capture_output=True, text=True).stdout.splitlines()
            ours = [line for line in under if line.split()[2] == str(run.pid)]
            if hung == 1:
                print("\n".join(line[:160] for line in ours))
                for line in ours:
                    stacks(line.split()[0])
            os.killpg(run.pid, 9)
            run.wait()
        ends[status] = ends.get(status, 0) + 1
        if hung == 3:
            break
    print(f"{name}: how runs end: {ends}", flush=True)
