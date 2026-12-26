#!/usr/bin/env python3
"""Time the production executor on its built-in benchmarks and on two programs.

`src/runtime/vm/examples/production_bench` times a scalar loop, a sort, a sieve,
a sequence sum and loops that write to, build and drop long sequences by itself. This script also compiles `examples/io/wc.firth`
and `examples/tools/calc/calc.firth` with the Lean adapters, as
`check_vm_executor_agreement.py` does, and has the bench run each on a large
standard input. The output each must write is worked out here, without
running either program.

It reports and sets no threshold: a slow machine or a busy one is not a
failure. A wrong result is.

    python3 tools/loop/run_production_bench.py

The Lean adapters must already be built (`lake build`); the bench is built
here, in release mode.
"""
from __future__ import annotations

import json
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))

import check_vm_executor_agreement as agreement  # noqa: E402

VM = ROOT / "src" / "runtime" / "vm"
BENCH = VM / "target" / "release" / "examples" / "production_bench"
STEPS = 10**12


def wc_input() -> tuple[str, str]:
    """20,000 lines of six words, and the counts of lines, words and bytes."""
    line = "the quick\tbrown fox jumps  over\n"
    text = line * 20_000
    return text, f"20000 120000 {len(text)}\n"


def calc_input() -> tuple[str, str]:
    """A running total over 2,000 lines: line i adds 3i - (i - 1), which is
    2i + 1, so the total is n(n + 1) + n."""
    count = 2_000
    lines = ["t = 0", *(f"t = t + {i} * 3 - ({i} - 1)" for i in range(1, count + 1)), "t"]
    return "\n".join(lines) + "\n", f"{count * (count + 1) + count}\n"


PROGRAMS = [("wc", ROOT / "examples" / "io" / "wc.firth", wc_input),
            ("calc", ROOT / "examples" / "tools" / "calc" / "calc.firth", calc_input)]


def main() -> int:
    subprocess.run(["cargo", "build", "--release", "--locked", "--quiet", "--example",
                    "production_bench"], cwd=VM, check=True)
    subprocess.run([str(BENCH)], check=True)
    print(flush=True)
    with tempfile.TemporaryDirectory(prefix="firth-bench-") as directory:
        workspace = Path(directory)
        compiler = agreement.Compiler(workspace)
        arguments = []
        for name, source, make in PROGRAMS:
            stdin, stdout = make()
            request = compiler.request({"path": source, "entry": "main", "world": {}})
            request = agreement.production_request(request)
            request["limits"] = {"steps": STEPS}
            for kind, text in (("stdin", stdin), ("stdout", stdout)):
                (workspace / f"{name}.{kind}").write_text(text)
                arguments += [f"--{kind}", f"{name}.{kind}"]
            (workspace / f"{name}.json").write_text(json.dumps(request))
            arguments.append(f"{name}.json")
        subprocess.run([str(BENCH), *arguments], cwd=workspace, check=True)
        # The bench must refuse a wrong output (rule 9).
        planted = subprocess.run([str(BENCH), "--stdout", "wc.stdout", "calc.json"],
                                 cwd=workspace, capture_output=True, text=True)
        if planted.returncode == 0 or "calc.json: wrong output" not in planted.stderr:
            print("the bench accepted a planted wrong output", file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
