"""The peak footprint of the VM of PR 2 as a share of `--memory`: alone, and started by
`firth run`: final.py <firth> <vm> <programs>."""
import os, re, subprocess, sys, time
from pathlib import Path
firth, vm, programs = (Path(a).resolve() for a in sys.argv[1:])
frag = Path(__file__).parent / "frag.image"
(programs / "frag").write_bytes(b"firth program 1\nmain\n" + frag.read_bytes())
env = {k: v for k, v in os.environ.items() if k != "MallocLargeCache"}
worst = {}
for program in sorted(programs.iterdir()):
    for mib in (128, 256, 1024):
        shares = []
        for how in ("alone", "firth"):
            wrapper = programs.parent / "wrapper"
            wrapper.write_text(f'#!/bin/sh\n[ $# -gt 1 ] || exit 64\nexec /usr/bin/time -l "{vm}" "$1" "$2" --memory {mib} "$3" "$4" "$5" "$6" "$7" "$8"\n')
            wrapper.chmod(0o755)
            start = [str(vm), "exec", str(program), "--memory", str(mib)] if how == "alone" else [str(firth), "run", str(program), "--vm", str(wrapper)]
            start = ["/usr/bin/time", "-l", *start] if how == "alone" else start
            began = time.monotonic()
            ran = subprocess.run(["/bin/sh", "-c", 'yes 2>/dev/null | "$@"', "sh", *start, "--", "abc", "a" * 24000], env=env, capture_output=True)
            err = ran.stderr.decode()
            found = re.search(r"(\d+)\s+peak memory footprint", err)
            if not found or "memory-limit" not in err:
                print(program.name, mib, how, "UNEXPECTED", ran.returncode, err[:300]); continue
            share = int(found[1]) / (mib << 20)
            shares.append(f"{how} {share:.3f} ({time.monotonic() - began:.1f} s)")
            worst[how] = max(worst.get(how, (0,)), (share, program.name, mib))
        print(f"{program.name:18}{mib:6} MiB  {'  '.join(shares)}", flush=True)
print("worst", worst)
