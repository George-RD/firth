#!/usr/bin/env python3
"""Run every compiled example through both VM executors and check them.

Each case of `examples/programs/cases.json`, each case of the
`examples/mvp/*.tests.json` files and each MVP application in
`tools/loop/mvp_agent_manifest.toml` is elaborated and compiled with the Lean
adapters (`firthSources`, `firthElaborate`, `firthCompile`), exactly as
`mvp_agent_gate.rebuild` does, into one `firth.vm-execution.v1` request. The
request is sent to `firth-vm vm-run` twice: as it is (the conformance
executor) and with `"executor": "production"` and a step limit equal to its
fuel. The two must agree on status, trap and subcode, final stack, step,
target and kernel cost and World observation; a conformance run that ran out
of fuel must be a production step-limit stop at the same point.

Agreement alone cannot catch a bug the executors share (AGENTS.md rule 10),
so the production result is also checked against the case's hand-written
expected stack (`expect`, `expected_stack`) or trap (`expect_trap`). A case
with `expect_error` must be refused by the compiler and is not run; it is
counted as such, never as a pass.

Before any case runs, the comparison is shown to reject planted
disagreements (rule 9).

    python3 tools/loop/check_vm_executor_agreement.py
    python3 tools/loop/check_vm_executor_agreement.py --no-build --lean-bin DIR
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
MVP = ROOT / "examples" / "mvp"


class Mismatch(Exception):
    """The executors disagree, or the production result is not the expected one."""


def compile_request(name: str, source: Path, entry: str, stack: list[Any],
                    workspace: Path) -> dict[str, Any]:
    """The `vm-run` request `mvp_agent_gate.rebuild` would send for this case."""
    scratch = workspace / name
    scratch.mkdir()
    loaded = gate.load_sources(name, source, ROOT, workspace)
    envelope = {"source_path": loaded["source_path"], "source_text": loaded["source_text"]}
    if loaded["files"]:
        envelope["files"] = loaded["files"]
    elaboration = gate.adapter(
        [str(gate.LEAN_BIN / "firthElaborate")],
        {"request_id": name, **envelope, "language_version": gate.LANGUAGE_VERSION,
         "gamma_version": gate.GAMMA_VERSION},
        scratch, f"{name} elaborate")
    gate.expect_status(elaboration, "success", f"{name} elaborate")
    initial_stack = gate.initial_values(stack)
    gate.validate_initial_stack(elaboration, entry, initial_stack)
    compiled = gate.adapter(
        [str(gate.LEAN_BIN / "firthCompile")],
        {"request_id": name, "entry": entry, "checked_words": elaboration["checked_words"],
         "erased_word_types": elaboration["erased_word_types"],
         "gamma_version": gate.GAMMA_VERSION, "target_version": gate.TARGET_VERSION,
         "source": {**envelope, "language_version": gate.LANGUAGE_VERSION}},
        scratch, f"{name} compile")
    gate.expect_status(compiled, "success", f"{name} compile")
    return {
        "request_id": name,
        "target_program": compiled["target_program"],
        "initial_stack": initial_stack,
        "image": {"image_version": 1, "gamma_version": gate.TARGET_GAMMA_VERSION},
        "gamma_version": gate.GAMMA_VERSION,
        "fuel": gate.FUEL,
    }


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
    if case.get("expect_trap") is not None:
        if production["status"] != "trap" or production["trap"] != case["expect_trap"]:
            raise Mismatch(f"expected trap {case['expect_trap']}, production ended "
                           f"{production['status']} {production.get('trap')}")
        return f"trap {production['trap']}"
    expected = case.get("expect", case.get("expected_stack"))
    if expected is None:
        return "no expected result written"
    if production["status"] != "success":
        raise Mismatch(f"expected {expected}, production ended {production['status']}")
    stack = [value["literal"]["value"] for value in production["stack"]]
    if [gate._canonical(value) for value in stack] != [gate._canonical(value) for value in expected]:
        raise Mismatch(f"expected {expected}, production gave {stack}")
    return f"{stack}"


def vm_run(request: dict[str, Any], workspace: Path, label: str) -> dict[str, Any]:
    response = gate.adapter([str(gate.VM_BINARY), "vm-run"], request, workspace, label)
    return response


def self_test() -> None:
    """The comparison rejects planted disagreements (rule 9)."""
    agreed = {
        "status": "success", "trap": None, "trap_subcode": None,
        "stack": [{"kind": "literal", "literal": {"type": "int", "value": 3}}],
        "world_observation": {"bytes": [0]}, "cost": {"steps": 4, "total": 5, "kernel": 4},
    }
    production = {**copy.deepcopy(agreed), "executor": "production", "limit": None}
    compare(agreed, production)
    check_expected({"expect": [3]}, production)
    planted = []
    for mutate in (
        lambda p: p["cost"].__setitem__("kernel", 5),
        lambda p: p["stack"][0]["literal"].__setitem__("value", 4),
        lambda p: p.__setitem__("status", "trap"),
        lambda p: p["world_observation"].__setitem__("bytes", [0, 1]),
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
    try:
        check_expected({"expect": [True]}, {**production, "stack": [
            {"kind": "literal", "literal": {"type": "int", "value": 1}}]})
    except Mismatch:
        planted.append(True)
    else:
        raise SystemExit("self-test: 1 was taken for true")
    print(f"self-test: {len(planted)} planted disagreements rejected")


def cases() -> list[dict[str, Any]]:
    """Every runnable case, with its source, entry, stack and expectation."""
    found = []
    for case in json.loads((PROGRAMS / "cases.json").read_text(encoding="utf-8"))["cases"]:
        found.append({**case, "path": PROGRAMS / case["source"],
                      "label": f"programs/{case['source']} {case['entry']} {json.dumps(case['stack'])}"})
    for tests in sorted(MVP.glob("*.tests.json")):
        suite = json.loads(tests.read_text(encoding="utf-8"))
        for case in suite["cases"]:
            found.append({**case, "path": MVP / suite["source"],
                          "label": f"mvp/{suite['source']} {case['name']}"})
    manifest = tomllib.loads((ROOT / "tools" / "loop" / "mvp_agent_manifest.toml").read_text())
    for entry in manifest["applications"]["entries"]:
        found.append({"path": ROOT / entry["source_path"], "entry": entry["entry"], "stack": [],
                      "label": f"application {entry['entry']}"})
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
    failures = refused = compared = expected_checked = 0
    for index, case in enumerate(cases()):
        name = f"case-{index}"
        with tempfile.TemporaryDirectory(prefix="firth-executors-") as directory:
            workspace = Path(directory)
            try:
                request = compile_request(name, case["path"], case["entry"], case["stack"],
                                          workspace)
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
                if result != "no expected result written":
                    expected_checked += 1
            except (Mismatch, gate.GateError) as error:
                failures += 1
                print(f"FAIL {case['label']}: {error}")
                continue
            print(f"ok   {case['label']} -> {result} (kernel cost {production['cost']['kernel']})")
    print(f"{compared} runs agree on both executors, {expected_checked} of them also checked "
          f"against a written expected result; {refused} cases refused by the compiler as "
          f"expected and not run; {failures} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
