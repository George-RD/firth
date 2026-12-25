"""large.py <vm> <vm before> <programs>: the VM that takes the larger of footprint and allocated bytes."""
import os, re, shutil, subprocess, sys, time
from pathlib import Path
vm, before, programs = sys.argv[1], sys.argv[2], Path(sys.argv[3])
here = Path(__file__).parent
MIB = 1 << 20
def run(binary, program, limit, fuel=None, setting=None):
    env = {k: v for k, v in os.environ.items() if k != "MallocLargeCache"}
    env["TRY"] = "1"
    if setting: env["MallocLargeCache"] = setting
    args = ["exec", str(program), "--memory", str(limit)] + (["--fuel", str(fuel)] if fuel else [])
    began = time.monotonic()
    ran = subprocess.run(["/bin/sh", "-c", 'yes 2>/dev/null | head -c 3000000000 2>/dev/null | "$@"', "sh", "/usr/bin/time", "-l", binary, *args, "--", "abc", "a" * 24000], env=env, capture_output=True, text=True, errors="replace")
    took, err = time.monotonic() - began, ran.stderr
    def number(pattern):
        found = re.search(pattern, err); return int(found[1]) if found else 0
    said = next((l for l in err.splitlines() if l.startswith("firth: ")), "")
    end = "limit" if "memory-limit" in said else "steps" if "step-limit" in said else "ok" if ran.returncode == 0 else f"{ran.returncode} {said[:60]}"
    user = re.search(r"([\d.]+) user", err)
    return end, number(r"(\d+)\s+peak memory footprint") / MIB, number(r"live-peak (\d+)") / MIB, number(r"(\d+)\s+maximum resident") / MIB, float(user[1]) if user else took
for name in ("frag", "pin", "spare"): shutil.copy(here / f"{name}.image", programs / name)
FUEL = {"cycle-48": 200000000, "sparse-48": 300000000, "sparse-1k": 40000000, "cycle-1k": 20000000, "sparse-128k": 400000, "sparse-16k": 3000000, "sparse-1m": 60000, "cycle-1m": 30000, "cycle-128k": 200000, "cycle-16k": 1500000, "large": 100000}
worst = {}
print("## end, footprint and allocated at their peak, as shares of the limit")
for program in sorted(p for p in programs.iterdir()):
    for limit in (128, 256, 1024):
        row = []
        for setting in (None, "0"):
            fuel = FUEL.get(program.name)
            end, f, l, r, took = run(vm, program, limit, fuel and fuel * (limit // 64), setting)
            row.append(f"cache {setting}: {end:5} {f/limit:.3f} {l/limit:.3f} resident {r/limit:.3f}")
            if end == "limit": worst[setting] = max(worst.get(setting, (0,)), (round(max(f, l) / limit, 3), program.name, limit))
        print(f"{program.name:18}{limit:5}  " + "   ".join(row), flush=True)
print("worst", worst)
print("## user time, the fastest of 15, seconds: before, with the count")
for name, source, fuel in (("loop", here / "loop.image", None), ("churn", here / "churn.image", None), ("quot", here / "quot.image", None), ("texts", programs / "texts", 40000000), ("cycle-48", programs / "cycle-48", 40000000)):
    best = {}
    for _ in range(15):
        for label, binary in (("before", before), ("count", vm)):
            end, f, l, r, took = run(binary, source, 3000, fuel)
            best[label] = min(best.get(label, 99), took)
    print(name, end, best, flush=True)
