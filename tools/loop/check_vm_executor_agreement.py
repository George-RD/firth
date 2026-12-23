#!/usr/bin/env python3
"""Run the compiled examples through both VM executors and check them.

The cases come from seven sources:

- each case of `examples/programs/cases.json`;
- each case of the `examples/io/*.cases.json` files, whose runs over a scripted
  world must also leave the state its `expect_world` gives;
- each case of the standard library's `*.cases.json` files, in `stdlib/` and,
  for words of any type, which no case can run themselves, in
  `examples/library/`. A case that starts with a value of a declared type is
  counted and left to `firth test`, since this runner cannot read one;
- each case of the `examples/mvp/*.tests.json` files;
- each MVP application in `tools/loop/mvp_agent_manifest.toml`, with the
  result written in `APPLICATION_RESULTS` below;
- the other `examples/mvp` programs, with the inputs and results written in
  `MVP_PROGRAMS` below;
- `examples/s5/protocol-handler.firth`, with the result and kernel cost its
  stated specification (`protocol-handler.spec.toml`) gives;
- each case of the inventory acceptance corpus
  (`specs/inventory-allocation-cases.json`) that reaches the component,
  through the host functions of `examples/inventory/run_cases.py`, whose
  answer must be the corpus's expected output, run through `allocator.firth`
  and, for the cases of its own policy, through each client in
  `examples/inventory/policy-change`. A case the host refuses never reaches
  Firth and is counted as not run (23 of the corpus's 53).

Each program is elaborated and compiled with the Lean adapters
(`firthSources`, `firthElaborate`, `firthCompile`), exactly as
`mvp_agent_gate.rebuild` does, into one `firth.vm-execution.v1` request per
case. The request is sent to `firth-vm vm-run` twice: as it is (the
conformance executor) and with `"executor": "production"` and a step limit
equal to its fuel. The two must agree on status, trap and subcode, final
stack, step, target and kernel cost and World observation; a conformance run
that ran out of fuel must be a production step-limit stop at the same point.

Agreement alone cannot catch a bug the executors share (AGENTS.md rule 10),
so the production result is also checked against the case's hand-written
expected result: a stack (`expect`, `expected_stack`), a trap
(`expect_trap`) or, for the inventory corpus, the expected answer. A case
that runs without one fails. A case with `expect_error` must be refused by
the compiler and is not run; it is counted as such, never as a pass.

Before any case runs, the comparison is shown to reject planted
disagreements (rule 9).

    python3 tools/loop/check_vm_executor_agreement.py
    python3 tools/loop/check_vm_executor_agreement.py --no-build --lean-bin DIR

With `--no-build` the Lean adapters, `inventoryHost` (both in the Lean bin
directory) and the debug `firth-vm` must already be built.
"""
from __future__ import annotations

import argparse
import copy
import json
import sys
import tempfile
import tomllib
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))

import mvp_agent_gate as gate  # noqa: E402

PROGRAMS = ROOT / "examples" / "programs"
IO = ROOT / "examples" / "io"
LIBRARY = [ROOT / "stdlib", ROOT / "examples" / "library"]
MVP = ROOT / "examples" / "mvp"
PRIVATE = ROOT / "src" / "agent" / "cli-fixtures" / "private"
S5_SPEC = ROOT / "examples" / "s5" / "protocol-handler.spec.toml"
INVENTORY = ROOT / "examples" / "inventory"
INVENTORY_CASES = ROOT / "specs" / "inventory-allocation-cases.json"

# The MVP applications' results, written from their sources, not from a run:
# `42`, `[ 7 ] call`, `false [ 42 ] [ 0 ] if` and `41 1 prim +`.
APPLICATION_RESULTS = {"literal-int": [42], "quotation-call": [7], "conditional": [0],
                       "add-one": [42]}

# The `examples/mvp` programs in no manifest or tests file: source, entry,
# initial stack and result, written from the source, not from a run.
# `dup prim +` doubles; `locals { a b } { a b prim + }` adds; the
# qualified `arithmetic.increment` adds 1; `42 quote call` leaves 42.
MVP_PROGRAMS = [("double.firth", "main", [21], [42]),
                ("locals-add.firth", "main", [40, 2], [42]),
                ("qualified-call.firth", "main", [41], [42]),
                ("quoted-value.firth", "main", [], [42])]


class Mismatch(Exception):
    """The executors disagree, or the production result is not the expected one."""


def compile_program(name: str, source: Path, entry: str,
                    workspace: Path) -> tuple[dict[str, Any], dict[str, Any]]:
    """The elaboration and compiled target program `mvp_agent_gate.rebuild`
    would build for `entry` of `source`."""
    scratch = workspace / name
    scratch.mkdir()
    loaded = gate.load_sources(name, source, ROOT, workspace, ROOT / "stdlib")
    envelope = gate.source_envelope(loaded)
    elaboration = gate.adapter(
        [str(gate.LEAN_BIN / "firthElaborate")],
        {"request_id": name, **envelope, "language_version": gate.LANGUAGE_VERSION,
         "gamma_version": gate.GAMMA_VERSION},
        scratch, f"{name} elaborate")
    gate.expect_status(elaboration, "success", f"{name} elaborate")
    # A case names its entry as the source does (`dec.private-names`).
    entry = gate.dictionary_entry(elaboration, entry)
    compiled = gate.adapter(
        [str(gate.LEAN_BIN / "firthCompile")],
        {"request_id": name, "entry": entry, "checked_words": elaboration["checked_words"],
         "erased_word_types": elaboration["erased_word_types"],
         **gate.declared_types(elaboration),
         "gamma_version": gate.GAMMA_VERSION, "target_version": gate.TARGET_VERSION,
         "source": {**envelope, "language_version": gate.LANGUAGE_VERSION}},
        scratch, f"{name} compile")
    gate.expect_status(compiled, "success", f"{name} compile")
    return elaboration, compiled["target_program"]


class DeclaredStart(Exception):
    """A case starts with a value of a declared type, which `gate.initial_values`
    cannot read. `firth test` can, and compares the same executors."""


def starts_with_declared_type(elaboration: dict[str, Any], word: str) -> bool:
    """Whether an input of `word` holds a declared type, `@` in its name, at any
    depth. It asks the type and not the case, whose `[]` does not tell."""
    return any("@" in item.get("name", "")
               for entry in elaboration["erased_word_types"] if entry.get("word") == word
               for item in entry["type"]["input"]["items"])


class Compiler:
    """Compiles each program once and builds one request per case from it."""

    def __init__(self, workspace: Path) -> None:
        self.workspace = workspace
        self.programs: dict[tuple[str, str], Any] = {}

    def request(self, case: dict[str, Any]) -> dict[str, Any]:
        """The `vm-run` request `mvp_agent_gate.rebuild` would send for this
        case; raises `gate.GateError` as the compiler or the stack check does."""
        key = (str(case["path"]), case["entry"])
        if key not in self.programs:
            try:
                self.programs[key] = compile_program(
                    f"program-{len(self.programs)}", case["path"], case["entry"],
                    self.workspace)
            except gate.GateError as error:
                self.programs[key] = error
        program = self.programs[key]
        if isinstance(program, gate.GateError):
            raise program
        elaboration, target_program = program
        world = {}
        if "world" in case:
            # The entry starts with the `World` alone, stated in `world`.
            initial_stack, world = [], {"world": whole_world(case["world"])}
        else:
            word = gate.dictionary_entry(elaboration, case["entry"])
            if case.get("library") and starts_with_declared_type(elaboration, word):
                raise DeclaredStart
            initial_stack = gate.initial_values(case["stack"])
            gate.validate_initial_stack(elaboration, word, initial_stack)
        return {
            **world,
            "request_id": "case",
            "target_program": target_program,
            "initial_stack": initial_stack,
            "image": {"image_version": 1, "gamma_version": gate.TARGET_GAMMA_VERSION},
            "gamma_version": gate.GAMMA_VERSION,
            "fuel": case.get("fuel", gate.FUEL),
        }


def whole_world(world: dict[str, Any]) -> dict[str, Any]:
    """The state a case's `world` starts with (docs/getting-started.md,
    "Programs with input and output"): a member left out is empty."""
    return {"stdin": "", "args": [], "files": [], "stdout": "", "stderr": "", **world}


def with_files(case: dict[str, Any], directory: Path) -> dict[str, Any]:
    """The case with the text of each file it names (`{"file": path}`, relative
    to the case file) in its place, as `firth test` reads them. A file that is
    missing or not UTF-8 stops the check."""
    def text(value: Any) -> Any:
        if isinstance(value, dict) and set(value) == {"file"}:
            return (directory / value["file"]).read_bytes().decode("utf-8")
        return value

    case = dict(case)
    for key in ("world", "expect_world"):
        if key in case:
            world = {name: text(value) for name, value in case[key].items()}
            if "files" in world:
                world["files"] = [{name: text(value) if name == "contents" else value
                                   for name, value in file.items()} for file in world["files"]]
            case[key] = world
    return case


def check_world(case: dict[str, Any], production: dict[str, Any]) -> str:
    """The state and the exit status that `expect_world` gives. A member left
    out is what a program that does nothing leaves. With `expect_trap`, the
    fault, and the state it left if the case gives one."""
    trap = case.get("expect_trap")
    if trap is not None:
        if (production["status"], production["trap"]) != ("trap", trap):
            raise Mismatch(f"expected trap {trap}, production ended "
                           f"{production['status']} {production['trap']}")
        if "expect_world" not in case:
            return f"trap {trap}"
    expected = dict(case["expect_world"])
    status = expected.pop("status", 0)
    if "stdin_rest" in expected:
        expected["stdin"] = expected.pop("stdin_rest")
    want = {"states": [{**whole_world(case["world"]), **expected}]}
    if trap is None and production["status"] != "success":
        raise Mismatch(f"expected status {status}, production ended {production['status']}")
    if gate._canonical(production["world_observation"]) != gate._canonical(want):
        raise Mismatch(f"expected world {want}, production left {production['world_observation']}")
    if trap is not None:
        return f"trap {trap} and the written world"
    world, *rest = production["stack"] or [None]
    # A program that returns no status has status 0.
    if world != {"kind": "world"} or gate._canonical(rest) not in (
            gate._canonical(gate.initial_values([status])), *(["[]"] if status == 0 else [])):
        raise Mismatch(f"expected status {status}, production left the stack {production['stack']}")
    return f"status {status} and the written world"


def production_request(request: dict[str, Any]) -> dict[str, Any]:
    changed = {key: value for key, value in request.items() if key != "fuel"}
    changed["executor"] = "production"
    changed["limits"] = {"steps": request["fuel"]}
    return changed


def compare(conformance: dict[str, Any], production: dict[str, Any]) -> None:
    """Raises `Mismatch` unless the two `vm-run` responses agree."""
    if production.get("executor") != "production" or "trace" in production:
        raise Mismatch("the production response is not a production response")
    status = conformance["status"]
    if status == "trap" and conformance["trap"] == "fuel-exhausted":
        if (production["status"], production["limit"]) != ("limit", "step-limit"):
            raise Mismatch(f"fuel exhausted, but production ended {production['status']}")
    else:
        for key in ("status", "trap", "trap_subcode"):
            expected = conformance[key]
            if key == "trap_subcode" and status == "success":
                expected = None
            if production[key] != expected:
                raise Mismatch(f"{key}: conformance {expected!r}, production {production[key]!r}")
    for key in ("stack", "world_observation"):
        if production[key] != conformance[key]:
            raise Mismatch(f"{key}: conformance {conformance[key]}, production {production[key]}")
    for key in ("steps", "total", "kernel"):
        if production["cost"][key] != conformance["cost"][key]:
            raise Mismatch(f"cost.{key}: conformance {conformance['cost'][key]}, "
                           f"production {production['cost'][key]}")


def check_expected(case: dict[str, Any], production: dict[str, Any]) -> str:
    """Raises `Mismatch` unless the production result is the written one."""
    if "world" in case:
        return check_world(case, production)
    if "inventory" in case:
        return check_inventory(case, production)
    if "expect_kernel_cost" in case and production["cost"]["kernel"] != case["expect_kernel_cost"]:
        raise Mismatch(f"expected kernel cost {case['expect_kernel_cost']}, production "
                       f"charged {production['cost']['kernel']}")
    if case.get("expect_trap") is not None:
        if production["status"] != "trap" or production["trap"] != case["expect_trap"]:
            raise Mismatch(f"expected trap {case['expect_trap']}, production ended "
                           f"{production['status']} {production.get('trap')}")
        return f"trap {production['trap']}"
    expected = case.get("expect", case.get("expected_stack"))
    if expected is None:
        raise Mismatch("no expected result is written for this case")
    if production["status"] != "success":
        raise Mismatch(f"expected {expected}, production ended {production['status']}")
    stack = gate.plain_values(production["stack"])
    if [gate._canonical(value) for value in stack] != [gate._canonical(value) for value in expected]:
        raise Mismatch(f"expected {expected}, production gave {stack}")
    return f"{stack}"


def check_inventory(case: dict[str, Any], production: dict[str, Any]) -> str:
    """The inventory host's answer from the production stack must be the
    corpus's expected output (`run_cases.run_case`)."""
    if production["status"] != "success":
        raise Mismatch(f"production ended {production['status']} {production.get('trap')}")
    stack = gate.plain_values(production["stack"])
    answer = case["inventory"].host_encode(case["input"]["requests"], stack)
    if answer != case["expected"]:
        raise Mismatch(f"expected {case['expected']}, the host answered {answer}")
    return f"{answer['status']} (the corpus's expected answer)"


def vm_run(request: dict[str, Any], workspace: Path, label: str) -> dict[str, Any]:
    response = gate.adapter([str(gate.VM_BINARY), "vm-run"], request, workspace, label)
    return response


def self_test() -> None:
    """The comparison rejects planted disagreements (rule 9)."""
    agreed = {
        "status": "success", "trap": None, "trap_subcode": None,
        "stack": [{"kind": "literal", "literal": {"type": "int", "value": 3}}],
        "world_observation": {"states": []}, "cost": {"steps": 4, "total": 5, "kernel": 4},
    }
    production = {**copy.deepcopy(agreed), "executor": "production", "limit": None}
    compare(agreed, production)
    check_expected({"expect": [3]}, production)
    planted = []
    for mutate in (
        lambda p: p["cost"].__setitem__("kernel", 5),
        lambda p: p["stack"][0]["literal"].__setitem__("value", 4),
        lambda p: p.__setitem__("status", "trap"),
        lambda p: p["world_observation"].__setitem__("states", [{}]),
        lambda p: p.__setitem__("trace", []),
    ):
        bad = copy.deepcopy(production)
        mutate(bad)
        try:
            compare(agreed, bad)
        except Mismatch:
            planted.append(True)
            continue
        raise SystemExit("self-test: a planted disagreement was accepted")
    try:
        check_expected({"expect": [4]}, production)
    except Mismatch:
        planted.append(True)
    else:
        raise SystemExit("self-test: a wrong expected result was accepted")
    class Host:
        """A host whose answer for the planted run is fixed."""
        @staticmethod
        def host_encode(requests: list[Any], stack: list[Any]) -> dict[str, Any]:
            return {"status": "ok", "remaining": stack[0], "allocations": requests}

    check_expected({"inventory": Host, "input": {"requests": []},
                    "expected": {"status": "ok", "remaining": 3, "allocations": []}}, production)
    try:
        check_expected({"inventory": Host, "input": {"requests": []},
                        "expected": {"status": "ok", "remaining": 4, "allocations": []}},
                       production)
    except Mismatch:
        planted.append(True)
    else:
        raise SystemExit("self-test: a wrong inventory answer was accepted")
    io_case = {"world": {"stdin": "a"}, "expect_world": {"stdout": "b", "stdin_rest": "", "status": 1}}
    io_run = {**production, "stack": [{"kind": "world"}, *gate.initial_values([1])], "world_observation": {
        "states": [{"stdin": "", "args": [], "files": [], "stdout": "b", "stderr": ""}]}}
    check_expected(io_case, io_run)
    for change in ({"stdout": "c"}, {"stdin_rest": "a"}, {"stderr": "b"}, {"status": 0},
                   {"files": [{"name": "a", "contents": ""}]}):
        try:
            check_expected({**io_case, "expect_world": {**io_case["expect_world"], **change}}, io_run)
        except Mismatch:
            planted.append(True)
            continue
        raise SystemExit("self-test: a wrong world or status was accepted")
    # Worlds whose texts are in files: read as they are, and then compared.
    with tempfile.TemporaryDirectory(prefix="firth-executors-") as directory:
        (Path(directory) / "crlf").write_bytes(b"a\r\n")
        named = with_files({"world": {"stdin": {"file": "crlf"}, "args": ["file"], "files": [
                                {"name": "f", "contents": {"file": "crlf"}}]},
                            "expect_world": {"stdin_rest": {"file": "crlf"}}}, Path(directory))
    if named != {"world": {"stdin": "a\r\n", "args": ["file"], "files": [
                     {"name": "f", "contents": "a\r\n"}]}, "expect_world": {"stdin_rest": "a\r\n"}}:
        raise SystemExit(f"self-test: a file a case names was not read: {named}")
    try:
        check_expected({**io_case, "expect_world": {**io_case["expect_world"], **named["expect_world"]}}, io_run)
    except Mismatch:
        planted.append(True)
    else:
        raise SystemExit("self-test: a wrong stdin_rest from a file was accepted")
    trap_case = {"world": {}, "expect_trap": "primitive-fault", "expect_world": {"stdout": "b"}}
    trap_run = {**io_run, "status": "trap", "trap": "primitive-fault", "stack": []}
    check_expected(trap_case, trap_run)
    check_expected({"world": {}, "expect_trap": "primitive-fault"}, trap_run)
    for wrong_case, run in ((trap_case, io_run), ({**trap_case, "expect_trap": "stack-fault"}, trap_run),
                            ({**trap_case, "expect_world": {}}, trap_run)):
        try:
            check_expected(wrong_case, run)
        except Mismatch:
            planted.append(True)
            continue
        raise SystemExit("self-test: a wrong trap, or world at one, was accepted")
    double = next(program for program in MVP_PROGRAMS if program[0] == "double.firth")
    try:
        check_expected({"expect": double[3]}, production)
    except Mismatch:
        planted.append(True)
    else:
        raise SystemExit("self-test: double.firth's written result was not checked")
    try:
        check_expected({}, production)
    except Mismatch:
        planted.append(True)
    else:
        raise SystemExit("self-test: a case without an expected result was accepted")
    try:
        check_expected({"expect": [3], "expect_kernel_cost": 5}, production)
    except Mismatch:
        planted.append(True)
    else:
        raise SystemExit("self-test: a wrong kernel cost was accepted")
    try:
        check_expected({"expect": [True]}, {**production, "stack": [
            {"kind": "literal", "literal": {"type": "int", "value": 1}}]})
    except Mismatch:
        planted.append(True)
    else:
        raise SystemExit("self-test: 1 was taken for true")
    print(f"self-test: {len(planted)} planted disagreements rejected")

    typed = {"erased_word_types": [
        {"word": word, "type": {"input": {"row": "r", "items": [
            {"kind": "base", "name": name, "usage": "many"}, {"kind": "quotation"}]}}}
        for word, name in (("plain", "Seq(Int)"), ("nested", "Seq(@Entry(Text,Int))"))]}
    if [starts_with_declared_type(typed, word) for word in ("plain", "nested")] != [False, True]:
        raise SystemExit("self-test: an input of a declared type was not told from another")

    with tempfile.TemporaryDirectory(prefix="firth-cases-") as scratch:
        empty, hollow = Path(scratch) / "empty", Path(scratch) / "hollow"
        empty.mkdir()
        hollow.mkdir()
        (hollow / "none.cases.json").write_text('{"source": "none.firth", "cases": []}')
        for directory in (Path(scratch) / "missing", empty, hollow):
            try:
                case_files(directory)
            except SystemExit:
                continue
            raise RuntimeError(f"self-test: {directory.name} case files were accepted")
    print("self-test: a missing directory, one without case files and a file without "
          "cases rejected")


def inventory_cases() -> tuple[list[dict[str, Any]], list[str]]:
    """The inventory corpus cases that reach the component, and the names of
    those the host answers alone. Needs `inventoryHost` built."""
    sys.path.insert(0, str(INVENTORY))
    import run_cases as inventory  # noqa: E402

    # The host is a Lean executable, built beside the adapters.
    inventory.HOST = gate.LEAN_BIN / "inventoryHost"
    if not inventory.HOST.is_file():
        raise SystemExit(f"{inventory.HOST} is missing: with --no-build, build it first "
                         "(`lake build`, whose default targets include inventoryHost)")
    clients = {"partial": INVENTORY / "policy-change" / "partial.firth",
               "all-or-nothing": INVENTORY / "policy-change" / "all-or-nothing.firth"}
    runnable, host_only = [], []
    for case in json.loads(INVENTORY_CASES.read_text(encoding="utf-8"))["cases"]:
        decoded = inventory.host_decode(case["input"])
        if isinstance(decoded, dict):
            if decoded != case["expected"]:
                raise SystemExit(f"inventory {case['name']}: the host answered {decoded}, "
                                 f"expected {case['expected']}")
            host_only.append(case["name"])
            continue
        runnable.append({**case, "inventory": inventory, "path": inventory.SOURCE,
                         "entry": inventory.ENTRY, "stack": decoded, "fuel": inventory.FUEL,
                         "label": f"inventory {case['name']}"})
        # The client of the case's own policy (`policy_change.run_client`):
        # `reserve` supplies the policy, so the stack has no policy flag.
        available, _, ids, quantities = decoded
        policy = case["input"]["policy"]
        runnable.append({**case, "inventory": inventory, "path": clients[policy],
                         "entry": "reserve", "stack": [available, ids, quantities],
                         "fuel": inventory.FUEL,
                         "label": f"inventory {policy} client {case['name']}"})
    return runnable, host_only


def case_files(directory: Path) -> list[dict[str, Any]]:
    """Each case of the `*.cases.json` files of `directory`. A directory or a
    file with no case is an error: its runs would be missing from the count and
    from nothing else."""
    files = sorted(directory.glob("*.cases.json"))
    if not files:
        raise SystemExit(f"{directory} has no *.cases.json file")
    found = []
    for tests in files:
        suite = json.loads(tests.read_text(encoding="utf-8"))
        if not suite["cases"]:
            raise SystemExit(f"{tests} has no case")
        for index, case in enumerate(suite["cases"]):
            source = case.get("source", suite.get("source"))
            found.append({"entry": "main", **with_files(case, directory), "path": directory / source,
                          "label": f"{directory.name}/{source} "
                                   f"{case.get('name', f'{index} ' + case.get('entry', 'main'))}"})
    return found


def cases() -> list[dict[str, Any]]:
    """Every case but the inventory corpus, with its source, entry, stack and
    expectation."""
    found = []
    for case in json.loads((PROGRAMS / "cases.json").read_text(encoding="utf-8"))["cases"]:
        found.append({**case, "path": PROGRAMS / case["source"],
                      "label": f"programs/{case['source']} {case['entry']} {json.dumps(case['stack'])}"})
    found += case_files(IO)
    for directory in LIBRARY:
        found += [{**case, "library": True} for case in case_files(directory)]
    for tests in sorted(MVP.glob("*.tests.json")):
        suite = json.loads(tests.read_text(encoding="utf-8"))
        for case in suite["cases"]:
            found.append({**case, "path": MVP / suite["source"],
                          "label": f"mvp/{suite['source']} {case['name']}"})
    # A program and a library whose cases name private words. The runner reads
    # no starting value of a declared type; `firth test` runs those cases.
    for name in ("library", "main"):
        suite = json.loads((PRIVATE / f"{name}.cases.json").read_text(encoding="utf-8"))
        for case in suite["cases"]:
            if any(isinstance(value, dict) for value in case.get("stack", [])):
                continue
            entry = case.get("entry", "main")
            found.append({**with_files(case, PRIVATE), "entry": entry, "path": PRIVATE / suite["source"],
                          "label": f"private/{suite['source']} {entry}"})
    manifest = tomllib.loads((ROOT / "tools" / "loop" / "mvp_agent_manifest.toml").read_text())
    for entry in manifest["applications"]["entries"]:
        found.append({"path": ROOT / entry["source_path"], "entry": entry["entry"], "stack": [],
                      "expect": APPLICATION_RESULTS.get(entry["entry"]),
                      "label": f"application {entry['entry']}"})
    for source, entry, stack, expected in MVP_PROGRAMS:
        found.append({"path": MVP / source, "entry": entry, "stack": stack,
                      "expect": expected, "label": f"mvp/{source} {entry} {json.dumps(stack)}"})
    spec = tomllib.loads(S5_SPEC.read_text(encoding="utf-8"))
    found.append({"path": ROOT / spec["source_path"], "entry": spec["structure"]["entry"],
                  "stack": spec["behaviour"]["initial_stack"],
                  "fuel": spec["behaviour"]["fuel"],
                  "expect": [spec["behaviour"]["result"]],
                  "expect_kernel_cost": spec["cost"]["kernel_cost"],
                  "label": f"s5 {spec['structure']['entry']}"})
    return found


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--no-build", action="store_true",
                        help="use the already built adapters and VM")
    parser.add_argument("--lean-bin", type=Path, help="directory of the built Lean adapters")
    arguments = parser.parse_args()
    self_test()
    if arguments.lean_bin is not None:
        gate.LEAN_BIN = arguments.lean_bin.resolve()
    if not arguments.no_build:
        gate.build_toolchain()
    if not arguments.no_build:
        gate.run([gate.shutil.which("lake") or "lake", "build", "inventoryHost"], cwd=ROOT,
                 stdin=None, timeout=gate.BUILD_TIMEOUT_SECONDS)
    inventory, host_only = inventory_cases()
    failures = refused = compared = expected_checked = 0
    unread = []
    with tempfile.TemporaryDirectory(prefix="firth-executors-") as directory:
        compiler = Compiler(Path(directory))
        for index, case in enumerate(cases() + inventory):
            name = f"case-{index}"
            workspace = Path(directory) / name
            workspace.mkdir()
            try:
                request = compiler.request(case)
            except DeclaredStart:
                unread.append(case["label"])
                continue
            except gate.GateError as error:
                if case.get("expect_error") and f"'code': '{case['expect_error']}'" in str(error):
                    refused += 1
                    print(f"not run {case['label']}: refused by the compiler, as expected")
                else:
                    failures += 1
                    print(f"FAIL {case['label']}: {str(error)[:300]}")
                continue
            if case.get("expect_error"):
                failures += 1
                print(f"FAIL {case['label']}: expected {case['expect_error']}, but it compiled")
                continue
            try:
                conformance = vm_run(request, workspace, f"{name} conformance")
                production = vm_run(production_request(request), workspace, f"{name} production")
                compare(conformance, production)
                compared += 1
                result = check_expected(case, production)
                expected_checked += 1
            except (Mismatch, gate.GateError) as error:
                failures += 1
                print(f"FAIL {case['label']}: {error}")
                continue
            print(f"ok   {case['label']} -> {result} (kernel cost {production['cost']['kernel']})")
    print(f"{len(host_only)} inventory cases answered by the host alone and not run: "
          f"{', '.join(host_only)}")
    print(f"{len(unread)} library cases start with a value of a declared type and are left to "
          f"`firth test`: {', '.join(unread)}")
    print(f"{compared} runs agree on both executors, {expected_checked} of them also checked "
          f"against a written expected result; {refused} cases refused by the compiler as "
          f"expected and not run; {failures} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
