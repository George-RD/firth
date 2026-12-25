"""large.py <vm that counts> <plain vm> <programs>: ways to know what the process holds."""
import os, re, shutil, subprocess, sys, time
from pathlib import Path
vm, plain, programs = sys.argv[1], sys.argv[2], Path(sys.argv[3])
here = Path(__file__).parent
WAYS = ("footprint", "stats", "count", "resident", "sum")
MIB = 1 << 20
def run(binary, program, way, limit, fuel=None, setting=None):
    env = {k: v for k, v in os.environ.items() if k != "MallocLargeCache"}
    env["TRY"] = way
    if setting: env["MallocLargeCache"] = setting
    args = ["exec", str(program), "--memory", str(limit)] + (["--fuel", str(fuel)] if fuel else [])
    began = time.monotonic()
    ran = subprocess.run(["/bin/sh", "-c", 'yes 2>/dev/null | head -c 3000000000 2>/dev/null | "$@"', "sh", "/usr/bin/time", "-l", binary, *args, "--", "abc", "a" * 24000], env=env, capture_output=True, text=True, errors="replace")
    took, err = time.monotonic() - began, ran.stderr
    def number(pattern):
        found = re.search(pattern, err); return int(found[1]) if found else 0
    said = next((l for l in err.splitlines() if l.startswith("firth: ")), "")
    end = "limit" if "memory-limit" in said else "steps" if "step-limit" in said else "ok" if ran.returncode == 0 else f"{ran.returncode} {said[:60]}"
    return end, number(r"(\d+)\s+peak memory footprint") / MIB, number(r"live-peak (\d+)") / MIB, number(r"(\d+)\s+maximum resident") / MIB, number(r"checks (\d+)"), took
FUEL = {"large": 60000, "cycle-1m": 30000, "cycle-128k": 200000, "cycle-16k": 1500000, "cycle-1k": 20000000, "cycle-48": 200000000,
        "sparse-1m": 60000, "sparse-128k": 400000, "sparse-16k": 3000000, "sparse-1k": 40000000, "sparse-48": 300000000}
print("## reuse: at 128 MiB; end, then the peak of live bytes, footprint and resident as shares of the limit")
for setting in (None, "0"):
    for name, fuel in FUEL.items():
        for way in WAYS:
            end, f, l, r, checks, took = run(vm, programs / name, way, 128, fuel, setting)
            print(f"{name:12} cache {setting} {way:10} {end:6} live {l/128:6.3f} footprint {f/128:6.3f} resident {r/128:6.3f} {checks:7} checks {took:5.1f} s", flush=True)
for name in ("frag", "pin", "spare"): shutil.copy(here / f"{name}.image", programs / name)
print("## endless: the larger of footprint and live, as a share of the limit")
for program in sorted(p for p in programs.iterdir() if p.name not in FUEL):
    for limit in (128, 256, 1024):
        row = []
        for way in ("stats", "count", "sum"):
            end, f, l, r, checks, took = run(vm, program, way, limit)
            row.append(f"{way} {end} {max(f, l)/limit:.3f} (f {f/limit:.3f}) {took:.1f} s")
        print(f"{program.name:18}{limit:5}  " + "  ".join(row), flush=True)
print("## taken again: ends with a limit of a share of the peak of live bytes")
for name in ("refill-short", "refill-long", "sizes"):
    program = here / f"{name}.image"
    end, f, l, r, checks, took = run(vm, program, "footprint", 6000)
    print(f"{name}: {end} footprint {f:.0f} live {l:.0f} resident {r:.0f}")
    for way in WAYS:
        print("  ", way, " ".join(f"{share}%:{run(vm, program, way, int(max(f, l) * share / 100) + 1)[0]}" for share in (101, 105, 110, 115, 120, 125, 133, 150)), flush=True)
print("## speed: the fastest of 7, seconds")
for name in ("loop", "churn", "quot"):
    best = {}
    for _ in range(7):
        for label, binary, way in (("plain", plain, "footprint"), *(("counting " + w, vm, w) for w in WAYS)):
            end, f, l, r, checks, took = run(binary, here / f"{name}.image", way, 4000)
            best[label] = min(best.get(label, 99), took); last = end
    print(name, last, {k: round(v, 3) for k, v in best.items()}, flush=True)
print("## speed with much memory held: values and texts to 3 GiB")
for name in ("texts", "values", "cycle-48"):
    for label, binary, way in (("plain", plain, "footprint"), *(("counting " + w, vm, w) for w in WAYS)):
        end, f, l, r, checks, took = run(binary, programs / name, way, 2500, 60000000)
        print(name, label, end, f"live {l:.0f} footprint {f:.0f} {checks} checks {took:.2f} s", flush=True)
