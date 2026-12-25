"""Trial only: what ends the run of large texts when each counts without the rest of its
last page: the footprint or the count. Twenty rounds of each setting."""
import collections, os, shutil, subprocess, tempfile
from pathlib import Path
VM = Path(__file__).resolve().parent.parent
copy = Path(tempfile.mkdtemp(prefix="firth-why-")) / "vm"
shutil.copytree(VM, copy, ignore=shutil.ignore_patterns("target"))
def edit(name, old, new):
    text = (copy / name).read_text()
    assert text.count(old) == 1, old
    (copy / name).write_text(text.replace(old, new))
edit("macos-memory/src/lib.rs", "if size > SMALL { PAGE } else { 16 }", "16")
edit("src/memory.rs", "    let most = MOST_HELD.load(core::sync::atomic::Ordering::Relaxed);\n",
"""    let most = MOST_HELD.load(core::sync::atomic::Ordering::Relaxed);
    if let Ok(path) = std::env::var("FIRTH_WHY") {
        use std::io::Write;
        let mut file = std::fs::OpenOptions::new().append(true).create(true).open(path).expect("log");
        writeln!(file, "{} {}", firth_vm_macos_memory::held().unwrap_or(0) >> 20, firth_vm_macos_memory::allocated() >> 20).expect("log");
    }
""")
log = copy.parent / "log"
seen = collections.Counter()
for turn in range(20):
    log.unlink(missing_ok=True)
    ran = subprocess.run(["cargo", "test", "--locked", "--test", "held_memory", "the_pages_of_a_large_text_count", "--", "--nocapture"],
        cwd=copy, env={**os.environ, "FIRTH_WHY": str(log)}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    if not log.exists():
        print(ran.stdout[-3000:]); break
    # A process starts anew where what is allocated falls to next to nothing.
    runs, last = [], None
    for line in log.read_text().splitlines():
        held, allocated = map(int, line.split())
        if last is None or (allocated < 3 and last[1] > 20 and held < last[0] - 20): runs.append([])
        runs[-1].append((held, allocated)); last = (held, allocated)
    result = "passes" if ran.returncode == 0 else "fails"
    seen[result] += 1
    print(turn, result, [("most footprint", max(h for h, _ in r), "most allocated", max(a for _, a in r), "last", r[-1]) for r in runs],
          [l for l in ran.stdout.splitlines() if "of the limit" in l or "panicked" in l or "step-limit" in l][:3], flush=True)
print(dict(seen))
