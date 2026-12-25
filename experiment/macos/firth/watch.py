"""Runs firthCliTest. When it has said nothing for LIMIT seconds, prints the
check that it had started, the processes under it and their stacks, and kills
those processes, so that the check fails and the next one starts."""
import os
import re
import shutil
import signal
import subprocess
import sys
import time

LIMIT, WHOLE = int(sys.argv[1]), int(sys.argv[2])
began = time.monotonic()
with open("cli.txt", "wb") as out:
    test = subprocess.Popen([".lake/build/bin/firthCliTest"], stdin=subprocess.DEVNULL, stdout=out,
                            stderr=subprocess.STDOUT, start_new_session=True)


def below(root):
    """The processes under `root`, by pid; each a line of ps."""
    rows = {}
    for line in subprocess.run(["ps", "-axo", "pid=,ppid=,pgid=,stat=,command="], capture_output=True, text=True).stdout.splitlines():
        pid, parent, group, state, command = line.split(None, 4)
        rows[int(pid)] = (int(parent), f"{pid} parent {parent} group {group} {state} {command[:200]}")
    under, new = {}, [root]
    while new:
        pid = new.pop()
        for child, (parent, line) in rows.items():
            if parent == pid and child not in under:
                under[child] = line
                new.append(child)
    return under


size, heard, killed = 0, time.monotonic(), 0
while test.poll() is None:
    time.sleep(1)
    now = os.path.getsize("cli.txt")
    if now != size:
        size, heard = now, time.monotonic()
    late = time.monotonic() - began > WHOLE
    if time.monotonic() - heard < LIMIT and not late:
        continue
    text = open("cli.txt", errors="replace").read()
    started = [line for line in text.splitlines() if line.startswith("start ")]
    print(f"\nHANGS {'(whole time used)' if late else ''} after {time.monotonic() - began:.0f} s in: {started[-1] if started else '-'}")
    under = below(test.pid)
    for pid, line in under.items():
        print("  process", line)
    for pid in [test.pid, *under][:6]:
        if shutil.which("sample"):
            shown = subprocess.run(["sample", str(pid), "1", "-mayDie"], capture_output=True, text=True).stdout
            graph = shown.split("Call graph:")[-1].split("Total number")[0].splitlines()
            print(f"  stacks of {pid}:\n" + "\n".join("    " + re.sub(r"\s+", " ", line)[:150] for line in graph[:45]))
    sys.stdout.flush()
    if late or not under:
        os.kill(test.pid, signal.SIGKILL)
    for pid in under:
        try:
            os.kill(pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    killed += 1
    heard = time.monotonic()

text = open("cli.txt", errors="replace").read().splitlines()
print(f"\nstatus {test.returncode} after {time.monotonic() - began:.0f} s, {killed} times killed what ran")
shown, last = [], ""
for line in text:
    if line.startswith("start "):
        last = line
    elif not line.startswith("ok"):
        if line.startswith("FAIL"):
            shown.append(last[:120])
        shown.append(line[:900])
print("\n".join(shown)[:120000])
print("passed:", sum(line.startswith("ok") for line in text), "failed:", sum(line.startswith("FAIL") for line in text))
sys.exit(test.returncode != 0)
