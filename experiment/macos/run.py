"""Runs the experiment: run.py <directory of VMs> <directory of images> <probe>.

Every endless program has a limit of its own or a deadline."""
import os
import re
import resource
import signal
import subprocess
import sys
import time
from pathlib import Path

VMS, IMAGES, PROBE = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]).resolve()
HERE = Path(__file__).parent
GIB = 1 << 30
OFF = "MallocLargeCache=0"  # macOS 26 then gives freed memory back at once


def run(vm, image, limit=None, deadline=90, long=24_000, **more):
    """Status, the program's output, errors and seconds. None is a deadline that passed."""
    env = dict(os.environ)
    env.pop("PROTO_LIMIT", None)
    env.update(more)
    if limit:
        env["PROTO_LIMIT"] = str(limit)
    start = time.monotonic()
    yes = subprocess.Popen(["yes"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    child = subprocess.Popen(["/usr/bin/time", "-l", str(vm), "exec", str(image), "--", "abc", "a" * long],
                             stdin=yes.stdout, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env,
                             start_new_session=True)
    yes.stdout.close()
    try:
        out, err = child.communicate(timeout=deadline)
        status = child.returncode
    except subprocess.TimeoutExpired:
        os.killpg(child.pid, signal.SIGKILL)
        out, err = child.communicate()
        status = None
    yes.kill()
    yes.wait()
    return status, out, err.decode("utf-8", "replace"), time.monotonic() - start


def found(pattern, text):
    match = re.search(pattern, text)
    return int(match[1]) if match else 0


def peak(err):
    return found(r"(\d+)\s+peak memory footprint", err)


def reads(err):
    return found(r"proto reads (\d+)", err)


def reliefs(err):
    return found(r"reliefs (\d+)", err)


def reported(status, out, err):
    return status == 70 and out == b"abc" and "firth: memory-limit at " in err


def accuracy(vm, **more):
    print(f"\n## {vm} {more}: footprint as a share of the limit")
    print(f"{'':18}{'limit':>9}{'reported':>10}{'footprint':>10}{'resident':>9}{'seconds':>8}{'reads':>8}")
    own = [HERE / f"{name}.image" for name in ("frag", "pin", "spare")]
    for image in [*sorted(IMAGES.glob("*.image")), *own]:
        if image.stem == "deep":
            continue
        for limit in (GIB, GIB // 4):
            status, out, err, took = run(VMS / vm, image, limit, **more)
            footprint = peak(err)
            resident = found(r"(\d+)\s+maximum resident set size", err)
            good = reported(status, out, err) or (image.stem == "frag" and status == 70)
            print(f"{image.stem:18}{limit >> 20:5} MiB{'yes' if good else 'NO ' + str(status):>10}{footprint / limit:10.3f}"
                  f"{resident / limit:9.3f}{took:8.1f}{reads(err):8}", flush=True)
            if not good:
                print(out[:80], err[:300])


def refill(vm, **more):
    print(f"\n## {vm} {more}: frees half of its memory and takes it again; ten lists of texts of other sizes")
    for name in ("refill-short", "refill-long", "sizes"):
        image = HERE / f"{name}.image"
        status, _, err, _ = run(VMS / vm, image, 64 * GIB, **more)
        need = peak(err)
        ends = [f"{percent} %: {run(VMS / vm, image, need * percent // 100, **more)[0]}"
                for percent in (101, 105, 110, 115, 120, 125, 133, 150)]
        print(f"{name}: status {status}, needs {need >> 20} MiB. Status with a limit of a share of that: {', '.join(ends)}", flush=True)


def start(vm):
    print("\n## the start of a program that writes a line, fastest and median of 200, ms")
    for name, before in (("alone", []), ("through /usr/bin/env, which is one more exec", ["/usr/bin/env", OFF])):
        took = []
        for _ in range(200):
            began = time.monotonic()
            subprocess.run([*before, VMS / vm, "exec", HERE / "hello.image"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            took.append((time.monotonic() - began) * 1000)
        took.sort()
        print(f"{name}: {took[0]:.2f} {took[100]:.2f}", flush=True)


def traces(vm):
    off = dict([OFF.split("=")])
    for name, limit, more in (("extended", GIB // 4, {}), ("extended", GIB // 4, off), ("frag", GIB // 4, {}), ("frag", GIB // 4, off), ("sizes", GIB // 4, off)):
        image = next(p for p in (IMAGES / f"{name}.image", HERE / f"{name}.image") if p.exists())
        status, _, err, _ = run(VMS / vm, image, limit, PROTO_TRACE="1", **more)
        lines = [line for line in err.splitlines() if line.startswith(("trace", "proto"))]
        print(f"\n## trace of {name} {more}: status {status}, peak {peak(err) >> 10} KiB, limit {limit >> 10}")
        print("\n".join(lines if len(lines) < 60 else [*lines[:12], f"... {len(lines) - 52} lines", *lines[-40:]]), flush=True)


def small(vm):
    bad = total = 0
    for image in sorted(IMAGES.glob("*.image")):
        if image.stem in ("deep", "eq"):
            continue
        for step in range(40 if image.stem == "both" else 12):
            limit = (24_000 + step * (331 if image.stem == "both" else 7_300)) * 1024
            status, out, err, _ = run(VMS / vm, image, limit, 60, 24_000 + 97 * step)
            total += 1
            if not reported(status, out, err):
                bad += 1
                print(f"NOT REPORTED {image.stem} at {limit}: {status} {out[:20]!r} {err[-300:]}")
    print(f"\n## {vm}: {total} runs at limits from 24 MB, {bad} not reported", flush=True)


def swap():
    said = subprocess.run(["sysctl", "-n", "vm.swapusage"], capture_output=True, text=True).stdout
    return float(re.search(r"used = ([\d.]+)M", said)[1])


def available():
    return int(subprocess.run([PROBE], env={"ONLY_AVAILABLE": "1"}, capture_output=True, text=True).stdout)


def full(vm):
    print(f"\n## {vm}: 7/8 of what is available, as a real run would have")
    for name in ("frames", "texts", "nested", "one-text", "lines"):
        free, before = available(), swap()
        status, out, err, took = run(VMS / vm, IMAGES / f"{name}.image", free - free // 8, 150)
        footprint = peak(err)
        print(f"{name:10} available {free >> 20} MiB, status {status}, reported {reported(status, out, err)}, {took:.1f} s, "
              f"footprint {footprint / free:.3f} of the available, swap {before:.0f} to {swap():.0f} MiB", flush=True)


def endless(vm):
    print(f"\n## {vm}, as the VM is today: a text that doubles, no limit; killed after 40 s or 3 GiB of swap")
    child = subprocess.Popen([VMS / vm, "exec", IMAGES / "one-text.image", "--", "abc", "a"],
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    start = time.monotonic()
    while child.poll() is None and time.monotonic() - start < 40 and swap() < 3072:
        rss = subprocess.run(["ps", "-o", "rss=", "-p", str(child.pid)], capture_output=True, text=True).stdout.strip()
        print(f"  {time.monotonic() - start:5.1f} s: resident {int(rss or 0) >> 10} MiB, swap {swap():.0f} MiB, available {available() >> 20} MiB", flush=True)
        time.sleep(1)
    ended = child.poll()
    child.kill()
    child.wait()
    print(f"  ended by itself with {ended}" if ended is not None else "  still running: killed", flush=True)


def deep(vm):
    status, _, err, took = run(VMS / vm, IMAGES / "deep.image", 2 * GIB)
    print(f"\n## 1,100,000 levels, {vm} with a limit: status {status}, {took:.2f} s, footprint {peak(err) >> 20} MiB")
    status, _, err, took = run(VMS / vm, IMAGES / "deep.image")
    print(f"## with the default limit: status {status}, {took:.2f} s")
    status, _, err, took = run(VMS / "base", IMAGES / "deep.image")
    print(f"## as the VM is today: status {status}, {err.splitlines()[0] if err else ''}", flush=True)


def speed(vms, **more):
    print(f"\n## {more}: the fastest of 15 runs, CPU seconds")
    best = {}
    for _ in range(15):
        for image in ("loop", "churn", "quot"):
            for vm in vms:
                before = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime
                subprocess.run([VMS / vm, "exec", HERE / f"{image}.image"], check=True, stderr=subprocess.DEVNULL,
                               env={**os.environ, "PROTO_LIMIT": str(2 * GIB), **more})
                took = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime - before
                best[image, vm] = min(best.get((image, vm), 99), took)
    for image in ("loop", "churn", "quot"):
        print(f"{image:6}", *(f"{vm} {best[image, vm]:.3f}" for vm in vms), sep="  ")
    sys.stdout.flush()


off = dict([OFF.split("=")])
deep("check")
small("check")
for more in ({}, {"PROTO_MARGIN": "16"}, off):
    if "PROTO_MARGIN" not in more:
        print(f"\n## the probe's blocks, {more}", flush=True)
        subprocess.run([PROBE], env={"ONLY_FALLS": "1", **more}, check=True)
    accuracy("check", **more)
    refill("check", **more)
    speed(["base", "check"], **more)
full("check")
start("base")
traces("check")
