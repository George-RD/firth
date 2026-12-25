#!/usr/bin/env python3
"""The VM-versus-Lean-semantics check must be able to fail.

`mvp_agent_gate.compare_target_semantics` requires the Rust VM and the Lean
target semantics (`lake exe firthTargetRun`) to agree exactly. This suite
holds two real response pairs, recorded from one run of each binary on the
same `firth.vm-run.v2` request (`allocate.firth` entry `allocate` on
`[10, 2, false]`, and `division.firth` entry `divmod` on `[7, 0]`, which
traps), trimmed to the compared members. It shows the pairs agree and that the
comparison refuses each planted difference. When both binaries are built, a
live case also runs the whole gate on a program and with a perturbed Lean
response; CI runs those with `FIRTH_REQUIRE_LIVE_TARGET_RUN=1`, so they cannot
skip there.
"""
from __future__ import annotations

from copy import deepcopy
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import mvp_agent_gate as gate


def literal(value: int) -> dict:
    return {"kind": "literal", "literal": {"type": "int", "value": value}}


# Recorded responses: `allocate [10, 2, false]` succeeds with 8 2 0.
VM_SUCCESS = {
    "request_id": "p", "status": "success",
    "stack": [literal(8), literal(2), literal(0)],
    "cost": {"steps": 64, "total": 73, "kernel": 64},
    "trap": None, "trap_subcode": None,
}
LEAN_SUCCESS = {
    "request_id": "p", "status": "success",
    "stack": [literal(8), literal(2), literal(0)],
    "cost": {"instructions": 64, "kernel": 64, "primitives": 3, "steps": 64,
             "total": 73, "word_entries": 9},
    "trap": None, "trap_subcode": None,
}
# Recorded responses: `divmod [7, 0]` traps with a primitive fault.
VM_TRAP = {
    "request_id": "p", "status": "trap",
    "stack": [literal(7), literal(0), literal(7), literal(0)],
    "cost": {"steps": 3, "total": 3, "kernel": 3},
    "trap": "primitive-fault", "trap_subcode": "",
}
LEAN_TRAP = {
    "request_id": "p", "status": "trap",
    "stack": [literal(7), literal(0), literal(7), literal(0)],
    "cost": {"instructions": 3, "kernel": 3, "primitives": 1, "steps": 3,
             "total": 3, "word_entries": 0},
    "trap": "primitive-fault", "trap_subcode": "",
}


def refusal(vm: dict, lean: dict) -> str:
    """The gate error the comparison raises, failing the test if it accepts."""
    with unittest.TestCase().assertRaises(gate.GateError) as caught:
        gate.compare_target_semantics(vm, lean, "p")
    return str(caught.exception)


class RecordedAgreement(unittest.TestCase):
    def test_recorded_pairs_agree(self) -> None:
        gate.compare_target_semantics(VM_SUCCESS, LEAN_SUCCESS, "p")
        gate.compare_target_semantics(VM_TRAP, LEAN_TRAP, "p")


class PlantedDifferences(unittest.TestCase):
    def check(self, vm: dict, lean: dict, *needles: str) -> None:
        message = refusal(vm, lean)
        for needle in needles:
            self.assertIn(needle, message)

    def test_total_cost_off_by_one(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean["cost"]["total"] += 1
        self.check(VM_SUCCESS, lean, "cost.total differs", "VM 73", "Lean 74")

    def test_kernel_cost_off_by_one(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean["cost"]["kernel"] -= 1
        self.check(VM_SUCCESS, lean, "cost.kernel differs", "VM 64", "Lean 63")

    def test_step_count_off_by_one(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean["cost"]["steps"] += 1
        self.check(VM_SUCCESS, lean, "cost.steps differs")

    def test_word_entry_split_off_by_one(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean["cost"]["word_entries"] += 1
        self.check(VM_SUCCESS, lean, "cost.word_entries differs")

    def test_two_stack_values_swapped(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean["stack"][0], lean["stack"][1] = lean["stack"][1], lean["stack"][0]
        self.check(VM_SUCCESS, lean, "stack[0]", "differs")

    def test_stack_longer_than_the_vm_stack(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean["stack"].append(literal(0))
        self.check(VM_SUCCESS, lean, "stack[3]", "<absent>")

    def test_boolean_is_not_an_integer(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean["stack"][2] = {"kind": "literal", "literal": {"type": "bool", "value": False}}
        self.check(VM_SUCCESS, lean, "stack[2]", "differs")

    def test_different_trap_code(self) -> None:
        lean = deepcopy(LEAN_TRAP)
        lean["trap"] = "stack-fault"
        self.check(VM_TRAP, lean, "trap differs", "primitive-fault", "stack-fault")

    def test_different_trap_subcode(self) -> None:
        lean = deepcopy(LEAN_TRAP)
        lean["trap_subcode"] = "call-depth-exceeded"
        self.check(VM_TRAP, lean, "trap_subcode differs")

    def test_success_reported_as_a_trap(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean.update(status="trap", trap="primitive-fault", trap_subcode="")
        self.check(VM_SUCCESS, lean, "status differs", "VM 'success'", "Lean 'trap'")

    def test_trap_reported_as_a_success(self) -> None:
        lean = deepcopy(LEAN_TRAP)
        lean.update(status="success", trap=None, trap_subcode=None)
        self.check(VM_TRAP, lean, "status differs")

    def test_unsupported_result_is_never_agreement(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean.update(status="unsupported", trap="unsupported", trap_subcode="")
        self.check(VM_SUCCESS, lean, "unsupported by the Lean semantics")

    def test_unsupported_is_refused_even_when_the_vm_trapped_the_same_way(self) -> None:
        lean = deepcopy(LEAN_TRAP)
        lean.update(status="unsupported", trap="unsupported", trap_subcode="")
        vm = deepcopy(VM_TRAP)
        vm["trap"] = "unsupported"
        self.check(vm, lean, "unsupported by the Lean semantics")

    def test_malformed_cost_is_refused(self) -> None:
        lean = deepcopy(LEAN_SUCCESS)
        lean["cost"]["total"] = "73"
        self.check(VM_SUCCESS, lean, "cost.total is not an integer")

    def test_dual_fuel_exhaustion_is_inconclusive(self) -> None:
        vm, lean = deepcopy(VM_TRAP), deepcopy(LEAN_TRAP)
        vm["trap"] = lean["trap"] = "fuel-exhausted"
        self.check(vm, lean, "exhausted its fuel", "inconclusive")

    def test_malformed_primitive_count_is_refused(self) -> None:
        for bad in ("3", None, -1, 65, True):
            lean = deepcopy(LEAN_SUCCESS)
            lean["cost"]["primitives"] = bad
            self.check(VM_SUCCESS, lean, "cost.primitives")

    def test_a_missing_trap_member_is_refused(self) -> None:
        for key in ("trap", "trap_subcode"):
            lean = deepcopy(LEAN_SUCCESS)
            del lean[key]
            self.check(VM_SUCCESS, lean, f"{key} is missing")


BINARIES = (gate.LEAN_BIN / "firthTargetRun", gate.LEAN_BIN / "firthElaborate",
            gate.LEAN_BIN / "firthCompile", gate.LEAN_BIN / "firthReferenceRun",
            gate.VM_BINARY)


BUILT = all(path.is_file() for path in BINARIES)
# CI sets this after the gate has built every binary, so the live cases run
# there instead of skipping; a missing binary is then a failure.
REQUIRE_LIVE = os.environ.get("FIRTH_REQUIRE_LIVE_TARGET_RUN") == "1"
if REQUIRE_LIVE and not BUILT:
    raise SystemExit("FIRTH_REQUIRE_LIVE_TARGET_RUN=1 but these are not built: "
                     + ", ".join(str(path) for path in BINARIES if not path.is_file()))


@unittest.skipUnless(BUILT, "the Lean adapters and the VM are not built")
class LiveAgreement(unittest.TestCase):
    """The same comparison on responses from the real binaries."""

    ENTRY = {"name": "p", "entry": "allocate", "source_path": "allocate.firth",
             "source": str(gate.ROOT / "examples" / "programs" / "allocate.firth"),
             "source_root": str(gate.ROOT)}

    def rebuild(self) -> dict:
        with tempfile.TemporaryDirectory(prefix="firth-agreement-") as directory:
            return gate.rebuild(dict(self.ENTRY), Path(directory), stack=[10, 2, False])

    def test_real_responses_agree(self) -> None:
        self.assertEqual(self.rebuild()["cost"], 63)

    def test_an_ill_typed_start_is_refused_before_any_executor(self) -> None:
        """Planted: `validate_initial_stack`, which no theorem is about, lets a
        `Bool` pass for an `Int`. The reference refuses it by the kernel's rules
        and the VM never starts."""
        labels = []
        adapter = gate.adapter

        def recorded(command, request, workspace, label):
            labels.append(label)
            return adapter(command, request, workspace, label)
        source = gate.ROOT / "examples" / "mvp" / "double.firth"
        entry = {"name": "start", "entry": "main", "source": str(source), "source_path": source.name}
        with tempfile.TemporaryDirectory() as directory:
            with patch.object(gate, "adapter", recorded), \
                    patch.object(gate, "validate_initial_stack", lambda *_: None):
                with self.assertRaisesRegex(gate.GateError, "request.initial_stack: the starting stack is "
                                            r"`ρ Bool\^many`, but `main` takes `ρ Int\^many`"):
                    gate.rebuild(entry, Path(directory), stack=[True])
        self.assertEqual(labels[-1], "start reference-run")
        self.assertFalse([label for label in labels if label.endswith(("vm-run", "target-run"))])

    def test_the_vm_names_a_fault_whose_reference_answer_is_too_large(self) -> None:
        """A recursion that never ends: the reference's trace of 4096 steps passes
        64 MiB, and the VM stops at its limit of frames, which is what to report.
        A reference failure is still raised when the VM has nothing to report."""
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "up.firth"
            source.write_text(": up (forall ρ; ρ n:Int -- ρ m:Int ) dup 1 prim + up prim + ;", encoding="utf-8")
            entry = {"name": "up", "entry": "up", "source": str(source), "source_path": source.name}
            work = Path(directory) / "work"
            work.mkdir()
            with self.assertRaisesRegex(gate.GateError, "up vm-run: status 'trap'.*'call-depth-exceeded'"):
                gate.rebuild(entry, work, stack=[1], fuel=4096)
        adapter = gate.adapter

        def failing(command, request, workspace, label):
            if label.endswith("reference-run"):
                raise gate.GateError("the response is larger than 67108864 bytes")
            return adapter(command, request, workspace, label)
        with patch.object(gate, "adapter", failing):
            with self.assertRaisesRegex(gate.GateError, "^the response is larger"):
                self.rebuild()

    def test_a_perturbed_lean_response_fails_the_gate(self) -> None:
        real = gate.adapter

        def perturbed(command, request, workspace, label):
            response = real(command, request, workspace, label)
            if Path(command[0]).name == "firthTargetRun":
                response["cost"]["total"] += 1
            return response

        with patch.object(gate, "adapter", perturbed):
            with self.assertRaises(gate.GateError) as caught:
                self.rebuild()
        self.assertIn("p target semantics: cost.total differs", str(caught.exception))

    def test_the_runner_refuses_a_digest_it_cannot_reproduce(self) -> None:
        import subprocess
        request = {"request_id": "p", "gamma_version": "0.15", "fuel": 10, "initial_stack": [],
                   "image": {"image_version": 1, "gamma_version": 15},
                   "target_program": {"format_version": 1, "entry": "w", "words": [{
                       "name": "w", "erased_word_type": "(--)", "code": [],
                       "body_digest": "00" * 32, "kernel_evidence_digest": "00" * 32,
                       "refinement_evidence_digest": "00" * 32, "generation": 0}]}}
        done = subprocess.run([str(BINARIES[0])], input=json.dumps(request), text=True,
                              capture_output=True, check=False,
                              timeout=gate.ADAPTER_TIMEOUT_SECONDS)
        self.assertEqual(done.returncode, 1)
        self.assertEqual(done.stdout, "")
        self.assertIn("body_digest", done.stderr)

    def test_neither_host_runs_a_program_with_a_primitive_that_is_not_a_key(self) -> None:
        """The primitive is in a quotation the program drops, so only a check
        before the run can refuse it. The digests are right, encoded by hand
        from the target specification, so nothing else can."""
        import hashlib
        import subprocess

        def request(name: str) -> dict:
            # push-quote [ prim NAME ] ; drop ; push-literal 7
            code = (bytes([3, 1, 1, 12, len(name)]) + name.encode() + bytes([0])
                    + bytes([4]) + bytes([0, 0, 14]))
            digest = hashlib.sha256(code).hexdigest()
            quotation = {"kind": "quotation", "code": [{"op": "prim", "primitive": name}],
                         "captures": [], "consumed": []}
            return {"request_id": "p", "gamma_version": gate.GAMMA_VERSION, "fuel": 10,
                    "initial_stack": [],
                    "image": {"image_version": 1, "gamma_version": gate.TARGET_GAMMA_VERSION},
                    "target_program": {"format_version": 1, "entry": "w", "words": [{
                        "name": "w", "erased_word_type": "(--)",
                        "code": [{"op": "push-quote", "quotation": quotation}, {"op": "drop"},
                                 {"op": "push-literal", "literal": {"kind": "int", "value": 7}}],
                        "body_digest": digest, "kernel_evidence_digest": digest,
                        "refinement_evidence_digest": digest, "generation": 0}]}}

        def run(command: list[str], name: str) -> subprocess.CompletedProcess:
            return subprocess.run(command, input=json.dumps(request(name)), text=True,
                                  capture_output=True, check=False,
                                  timeout=gate.ADAPTER_TIMEOUT_SECONDS)

        for command in ([str(BINARIES[0])], [str(gate.VM_BINARY), "vm-run"]):
            with self.subTest(command=command[0], name="int.add"):
                done = run(command, "int.add")
                self.assertEqual(done.returncode, 0, done.stderr + done.stdout)
                self.assertEqual(json.loads(done.stdout)["stack"], [literal(7)])
            for name in ("addInt", "+", "seq.at[ Int]", "eq[@Int]"):
                with self.subTest(command=command[0], name=name):
                    done = run(command, name)
                    self.assertEqual(done.returncode, 1)
                    self.assertIn("not a primitive key", done.stderr + done.stdout)

    def test_neither_host_runs_a_program_with_a_value_not_of_its_type(self) -> None:
        """The value is one a quotation captures, which no `push-literal`
        checks. The digests are right, encoded by hand from the target
        specification, so nothing else can refuse the value of a tag the
        registry lacks, as sequences and texts were written before."""
        import hashlib
        import subprocess

        def data(type_: str, value: object, **element: str) -> dict:
            return {"kind": "literal", "literal": {"type": type_, "value": value, **element}}

        def request(element: str, capture: dict, encoded: bytes) -> dict:
            # push-quote [ push-capture 0 ; prim NAME ] capturing the value ; call
            name = f"seq.len[{element}]"
            code = (bytes([2, 1, 2, 2, 0, 12, len(name)]) + name.encode()
                    + bytes([1, 0]) + encoded + bytes([6]))
            digest = hashlib.sha256(code).hexdigest()
            quotation = {"kind": "quotation",
                         "code": [{"op": "push-capture", "index": 0},
                                  {"op": "prim", "primitive": name}],
                         "captures": [capture], "consumed": [False]}
            return {"request_id": "p", "gamma_version": gate.GAMMA_VERSION, "fuel": 10,
                    "initial_stack": [],
                    "image": {"image_version": 1, "gamma_version": gate.TARGET_GAMMA_VERSION},
                    "target_program": {"format_version": 1, "entry": "w", "types": [
                        {"name": "Box", "cases": [
                            {"name": "none", "fields": []},
                            {"name": "some", "fields": [{"name": "v", "type": "Int"}]}]}], "words": [{
                        "name": "w", "erased_word_type": "(--)",
                        "code": [{"op": "push-quote", "quotation": quotation}, {"op": "call"}],
                        "body_digest": digest, "kernel_evidence_digest": digest,
                        "refinement_evidence_digest": digest, "generation": 0}]}}

        def tagged(tag: int, payload: bytes) -> tuple[dict, bytes]:
            return ({"kind": "primitive", "tag": tag, "bytes": payload.hex()},
                    bytes([4, tag, len(payload)]) + payload)

        row = {"element": "Seq(Int)"}

        def boxes(*items: object, element: str = "@Box") -> dict:
            return data("seq", list(items), element=element)

        # Each value with its type tag, type and data: 6, then 4 for a sequence,
        # 0 for `Int`, 1 for `Bool` and 5 and a name for a declared type, then
        # lengths, the index of a case and zigzag integers.
        good = [("Int", data("seq-int", [3]), bytes([6, 4, 0, 1, 6]), 1),
                ("Bool", data("seq-bool", [True, False]), bytes([6, 4, 1, 2, 1, 0]), 2),
                ("Seq(Int)", data("seq", [[1], []], **row), bytes([6, 4, 4, 0, 2, 1, 2, 0]), 2),
                ("@Box", boxes({"none": {}}, {"some": {"v": 3}}, {"none": {}}),
                 bytes([6, 4, 5, 3]) + b"Box" + bytes([3, 0, 1, 6, 0]), 3)]
        bad = [("Int", data("seq-int", [True]), b""), ("Seq(Int)", data("seq", [1], **row), b""),
               ("Seq(Int)", data("seq", [[1], [True]], **row), b""),
               ("Int", data("seq", [1], element="Int"), b""),
               ("Int", data("seq-int", [2**63]), b""),
               ("@Box", boxes({"some": {"v": True}}), b""), ("@Box", boxes({"some": {}}), b""),
               ("@Box", boxes({"none": {"v": 3}}), b""), ("@Box", boxes({"many": {}}), b""),
               ("@Box", boxes({"none": {}, "some": {"v": 3}}), b""), ("@Box", boxes({}), b""),
               ("@Box", boxes({"some": {"v": 2**63}}), b""),
               ("@Box", boxes(element="@Bax"), b""),
               ("Int", *tagged(2, bytes(8))), ("Bool", *tagged(3, bytes([2])))]
        for command in ([str(BINARIES[0])], [str(gate.VM_BINARY), "vm-run"]):
            for element, capture, encoded, *length in [*good, *bad]:
                with self.subTest(command=command[0], capture=capture):
                    done = subprocess.run(command, input=json.dumps(request(element, capture, encoded)),
                                          text=True, capture_output=True, check=False,
                                          timeout=gate.ADAPTER_TIMEOUT_SECONDS)
                    if length:
                        self.assertEqual(done.returncode, 0, done.stderr + done.stdout)
                        self.assertEqual(json.loads(done.stdout)["stack"], [literal(*length)])
                    else:
                        self.assertEqual(done.returncode, 1, done.stdout)
                        self.assertNotIn("digest", done.stderr + done.stdout)
            # A key at a type the program does not declare is one the registry
            # does not have: a trap where it runs, as for any other such key.
            encoded = bytes([6, 4, 5, 3]) + b"Box" + bytes([0])
            with self.subTest(command=command[0], capture="@Bax"):
                done = subprocess.run(command, input=json.dumps(request("@Bax", boxes(), encoded)),
                                      text=True, capture_output=True, check=False,
                                      timeout=gate.ADAPTER_TIMEOUT_SECONDS)
                self.assertEqual(json.loads(done.stdout)["trap"], "unknown-primitive")

    def test_the_runners_hold_a_value_as_deep_as_the_fuel_allows(self) -> None:
        """A word that wraps a value in thousands of nodes and calls itself makes
        nearly a level a step, up to the largest budget. The Lean
        functions over a value recurse into it, which the 1 GiB that Lean gives the thread
        of `main` holds and 8 MiB does not."""
        def item(kind: str) -> dict:
            return {"row_variables": ["r"], "output": {"row": "r", "items": [chain]},
                    "input": {"row": "r", "items": [chain] if kind == "grow" else []}}

        def make(case: int, times: int = 1) -> list[dict]:
            return ([{"kind": "prim", "name": f"node.make[Chain,{case}]"}] * times
                    + [{"kind": "word", "name": "grow"}])

        # `main` first does nothing for nearly as many steps as a trace has,
        # since the stack of each is in the answer. Then it makes the end and calls
        # `grow`, which makes 4000 links for each call.
        GROW, IDLE = 4000, 4092
        calls, last = divmod(gate.MAX_FUEL - IDLE - 2, GROW + 1)
        links = calls * GROW + last
        self.assertEqual(links, 995_658)
        nothing = [{"kind": "lit", "value": {"type": "int", "value": 0}}, {"kind": "drop"}] * (IDLE // 2)
        chain = {"kind": "base", "name": "@Chain", "usage": "many"}
        types = [{"name": "Chain", "cases": [
            {"name": "end", "fields": []}, {"name": "link", "fields": [{"name": "next", "type": "@Chain"}]}]}]
        checked = {"checking_state": "checked", "proof_state": "available"}
        words = {"main": {**checked, "program": nothing + make(0)}, "grow": {**checked, "program": make(1, GROW)}}
        word_types = [{"word": name, "type": item(name)} for name in words]
        common = {"request_id": "p", "gamma_version": gate.GAMMA_VERSION}
        with tempfile.TemporaryDirectory() as directory:
            compiled = gate.adapter([str(gate.LEAN_BIN / "firthCompile")], {
                **common, "entry": "main", "target_version": gate.TARGET_VERSION, "types": types,
                "checked_words": [{"name": name, **word} for name, word in words.items()],
                "erased_word_types": word_types}, Path(directory), "deep")
            for command, request in (
                    (BINARIES[0], {
                        "target_program": compiled["target_program"],
                        "image": {"image_version": 1, "gamma_version": gate.TARGET_GAMMA_VERSION}}),
                    (gate.LEAN_BIN / "firthReferenceRun", {
                        "checked_kernel": {**words["main"], "gamma_version": gate.GAMMA_VERSION},
                        "dictionary": words, "types": types,
                        "typing": {"entry": "main", "word_types": word_types}})):
                with self.subTest(command=command.name):
                    # The answer nests too deep for `json.loads`, which the
                    # gate reports, so it is looked at as text.
                    request = {**common, **request, "initial_stack": [], "fuel": gate.MAX_FUEL}
                    output = gate.run([str(command)], cwd=Path(directory), stdin=json.dumps(request),
                                      timeout=gate.ADAPTER_TIMEOUT_SECONDS)
                    self.assertIn('"trap":"fuel-exhausted"', output)
                    self.assertIn('{"link":{"next":' * links + '{"end":{}}', output)
                    with self.assertRaises(gate.GateError) as caught:
                        gate.adapter([str(command)], request, Path(directory), "deep")
                    self.assertIn("deep: response is not JSON", str(caught.exception))

    def hosts(self, directory: str, types: list[dict], program: list[dict], stack: list[dict],
              item: str, outputs: int) -> list[tuple[str, int, str]]:
        """Each executor's name, exit status and output for `program` on `stack`."""
        import subprocess
        row = {"row": "r", "items": [{"kind": "base", "name": item, "usage": "many"}]}
        checked = {"checking_state": "checked", "proof_state": "available", "program": program}
        common = {"request_id": "p", "gamma_version": gate.GAMMA_VERSION}
        fuel = {"fuel": 100_000}
        word_types = [{"word": "main", "type": {
            "row_variables": ["r"], "input": row if stack else {"row": "r", "items": []},
            "output": {"row": "r", "items": row["items"] * outputs}}}]
        compiled = gate.adapter([str(gate.LEAN_BIN / "firthCompile")], {
            **common, "entry": "main", "target_version": gate.TARGET_VERSION, "types": types,
            "checked_words": [{"name": "main", **checked}],
            "erased_word_types": word_types},
            Path(directory), "bounds")
        target = {"target_program": compiled["target_program"],
                  "image": {"image_version": 1, "gamma_version": gate.TARGET_GAMMA_VERSION}}
        kernel = {"checked_kernel": {**checked, "gamma_version": gate.GAMMA_VERSION},
                  "dictionary": {"main": checked}, "types": types,
                  "typing": {"entry": "main", "word_types": word_types}}
        answers = []
        for name, command, request in (
                ("VM", [str(gate.VM_BINARY), "vm-run"], {**target, **fuel}),
                ("production", [str(gate.VM_BINARY), "vm-run"], {**target, "executor": "production"}),
                ("target", [str(BINARIES[0])], {**target, **fuel}),
                ("reference", [str(gate.LEAN_BIN / "firthReferenceRun")], {**kernel, **fuel})):
            limited = ["bash", "-c", 'ulimit -v 6000000; exec "$@"', "run", *command]
            done = subprocess.run(limited, input=json.dumps({
                **common, "initial_stack": stack, **request}),
                text=True, capture_output=True, check=False, timeout=gate.ADAPTER_TIMEOUT_SECONDS)
            answers.append((name, done.returncode, done.stdout + done.stderr))
        return answers

    CHAIN = [{"name": "Chain", "cases": [
        {"name": "end", "fields": []}, {"name": "link", "fields": [{"name": "next", "type": "@Chain"}]}]}]

    def test_every_executor_takes_the_same_starting_values(self) -> None:
        """49,999 links and their end nest 100,000 levels, a node two."""
        def chain(links: int) -> str:
            return '{"link":{"next":' * links + '{"end":{}}' + "}}" * links

        # `json.dumps` would recurse over the value.
        real = json.dumps
        with tempfile.TemporaryDirectory() as directory:
            for links in (49_999, 50_000):
                stack = [{"kind": "literal", "literal": {"type": "node", "name": "Chain", "value": "CHAIN"}}]
                with patch.object(json, "dumps", lambda value, **options: real(value, **options).replace(
                        '"CHAIN"', chain(links))):
                    answers = self.hosts(directory, self.CHAIN, [], stack, "@Chain", 1)
                for name, status, output in answers:
                    with self.subTest(links=links, executor=name):
                        if links == 49_999:
                            self.assertEqual(status, 0, output[:300])
                            self.assertIn(chain(links), output)
                        else:
                            self.assertEqual(status, 1, output[:300])
                            self.assertIn("request.initial_stack: a value nests deeper than 100000 levels",
                                          output)

    def test_no_executor_answers_past_the_limit(self) -> None:
        """An answer over 64 MiB is refused in one way, before it is built, so
        in 6 GB of address space. The VM's conformance executor and the
        reference runner also answer with the stack before every step. A tree
        of n doublings is written with 30 * 2**n - 19 bytes, and those steps
        hold about three times that."""
        def tree(leaf: str) -> list[dict]:
            return [{"name": "T", "cases": [{"name": leaf, "fields": []}, {"name": "two", "fields": [
                {"name": "a", "type": "@T"}, {"name": "b", "type": "@T"}]}]}]

        def copies(count: int, literal: dict) -> list[dict]:
            return [{"kind": "lit", "value": literal}] + [{"kind": "dup"}] * (count - 1)

        def doubled(times: int) -> list[dict]:
            leaf, two = ({"kind": "prim", "name": f"node.make[T,{case}]"} for case in (0, 1))
            return [leaf] + [{"kind": "dup"}, two] * times

        text = {"type": "text", "value": "a" * 100_000}
        box = [{"name": "Box", "cases": [{"name": "box", "fields": [{"name": "text", "type": "Text"}]}]}]
        bytes_ = {"type": "node", "name": "Box", "value": {"text": {"bytes": [255] * 80_000}}}
        every, traced = {"VM", "production", "target", "reference"}, {"VM", "reference"}
        with tempfile.TemporaryDirectory() as directory:
            for label, types, program, item, outputs, refusing in (
                    ("20 texts", box, copies(20, text), "Text", 20, set()),
                    ("700 texts", box, copies(700, text), "Text", 700, every),
                    ("25 records of bytes", box, copies(25, bytes_), "@Box", 25, traced),
                    ("19 doublings", tree("leaf"), doubled(19), "@T", 1, set()),
                    ("20 doublings", tree("leaf"), doubled(20), "@T", 1, traced),
                    ("22 doublings", tree("leaf"), doubled(22), "@T", 1, every),
                    ("40 doublings", tree("leaf"), doubled(40), "@T", 1, every),
                    ("a long case", tree("a" * 65_536), doubled(12), "@T", 1, every)):
                for name, status, output in self.hosts(directory, types, program, [], item, outputs):
                    with self.subTest(program=label, executor=name):
                        self.assertEqual(status, int(name in refusing), output[:300])
                        if name in refusing:
                            self.assertIn('"code":"output-too-large"', output)
                            self.assertIn("the response is larger than 67108864 bytes", output)

    def test_neither_host_takes_types_out_of_order(self) -> None:
        import subprocess
        types = [{"name": name, "cases": [{"name": "c", "fields": []}]} for name in ("A", "B")]
        # Of one zero byte, the code of a word with no instruction.
        digest = "6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d"
        for command in ([str(BINARIES[0])], [str(gate.VM_BINARY), "vm-run"]):
            for order, status in ((types, 0), (types[::-1], 1)):
                request = {"request_id": "p", "gamma_version": gate.GAMMA_VERSION, "fuel": 10,
                           "initial_stack": [],
                           "image": {"image_version": 1, "gamma_version": gate.TARGET_GAMMA_VERSION},
                           "target_program": {"format_version": 1, "entry": "w", "types": order, "words": [{
                               "name": "w", "erased_word_type": "(--)", "code": [], "body_digest": digest,
                               "kernel_evidence_digest": digest, "refinement_evidence_digest": digest,
                               "generation": 0}]}}
                done = subprocess.run(command, input=json.dumps(request), text=True, capture_output=True,
                                      check=False, timeout=gate.ADAPTER_TIMEOUT_SECONDS)
                with self.subTest(command=command[0], status=status):
                    self.assertEqual(done.returncode, status, done.stderr + done.stdout)

    def test_the_runner_refuses_every_other_registry(self) -> None:
        import subprocess
        real, sent = gate.adapter, []

        def recording(command, request, workspace, label):
            if Path(command[0]).name == "firthTargetRun":
                sent.append(json.loads(json.dumps(request)))
            return real(command, request, workspace, label)

        with patch.object(gate, "adapter", recording):
            self.rebuild()

        def run(request):
            return subprocess.run([str(BINARIES[0])], input=json.dumps(request), text=True,
                                  capture_output=True, check=False,
                                  timeout=gate.ADAPTER_TIMEOUT_SECONDS)

        # The request is good but for the version planted in it below.
        self.assertEqual(run(sent[0]).returncode, 0)
        for field, versions, reason in (
                ("request", ("0.9", "0.10", "0.11", "0.12", "0.13", "0.14", "0.16"), "unsupported gamma version"),
                ("image", (9, 10, 11, 12, 13, 14, 16), "unsupported target registry version")):
            for version in versions:
                request = json.loads(json.dumps(sent[0]))
                (request if field == "request" else request["image"])["gamma_version"] = version
                done = run(request)
                with self.subTest(field=field, version=version):
                    self.assertEqual(done.returncode, 1)
                    self.assertIn(f"{field}.gamma_version: {reason}", done.stderr)

    def test_a_trap_keeps_what_was_written(self) -> None:
        """A `dip`, `call` or `if` that traps with the `World` off the stack.

        Each program writes a text first, so a report that lost the `World`
        would lose the text with it. At the depth bound `dip` has taken the
        `World` and `call` a quotation that captured it; `if` faults on a
        branch that captured it, which only an ill-typed image does. The
        digests are pinned: the runner and the VM both recompute them."""
        import subprocess

        def op(kind, /, **operand):
            return {"op": kind, **operand}

        def lit(kind, value):
            return op("push-literal", literal={"kind": kind, "value": value})

        def quote(*code):
            return op("push-quote", quotation={
                "kind": "quotation", "code": list(code), "captures": [], "consumed": []})

        write = [op("push-literal", literal={
                    "kind": "literal", "literal": {"type": "text", "value": "written"}}),
                 op("prim", primitive="io.write-out")]
        deep = [*write, lit("int", 255), op("call-word", name="sink")]

        def sink(*bottom):
            # 255 calls down, none of them last, then `bottom` in frame 256.
            return [op("dup"), lit("int", 0), op("prim", primitive="eq[Int]"),
                    quote(op("drop"), *bottom),
                    quote(lit("int", 1), op("prim", primitive="int.sub"),
                          op("call-word", name="sink"), lit("int", 0), op("drop")),
                    op("if")]

        deep_digest = "619c1788cb98c82e845906e94d4b5ccc0a9e731c531265b8d94e71b333aed933"
        cases = {
            "dip": ("call-depth-exceeded", [
                ("main", deep, deep_digest),
                ("sink", sink(quote(), op("dip")),
                 "9b6cd193433e5cfa6375cd4fc8ef83fa9ce0bb6bfaa8374aeacd0da7843db872")]),
            "call": ("call-depth-exceeded", [
                ("main", deep, deep_digest),
                ("sink", sink(op("quote"), op("call")),
                 "b9293fa2af42ab300e4f5572726c416f6e04c99d68262d83733172a06c2ee1e2")]),
            "if": ("", [
                ("main", [*write, lit("bool", True), op("swap"), op("quote"), quote(), op("if")],
                 "e1dc95aceef1cd4d14237dabfa79e781bcbfef473177d7fe164f4b2b5269b6ef")]),
        }
        world = {"stdin": "", "args": [], "files": [], "stdout": "", "stderr": ""}
        kept = {"states": [{**world, "stdout": "written"}]}
        for name, (subcode, words) in cases.items():
            request = {
                "request_id": name, "gamma_version": "0.15", "fuel": 100000,
                "initial_stack": [], "world": world,
                "image": {"image_version": 1, "gamma_version": 15},
                "target_program": {"format_version": 1, "entry": "main", "words": [{
                    "name": word,
                    "erased_word_type": "(forallρ;ρ,v0:World^linear--ρ,v0:World^linear)",
                    "code": code, "body_digest": digest, "kernel_evidence_digest": "11" * 32,
                    "refinement_evidence_digest": "11" * 32, "generation": 0}
                    for word, code, digest in words]}}

            def run(*command):
                done = subprocess.run(command, input=json.dumps(request), text=True,
                                      capture_output=True, check=False,
                                      timeout=gate.ADAPTER_TIMEOUT_SECONDS)
                self.assertEqual(done.returncode, 0, done.stderr)
                return json.loads(done.stdout)

            with self.subTest(case=name):
                lean = run(str(gate.LEAN_BIN / "firthTargetRun"))
                vm = run(str(gate.VM_BINARY), "vm-run")
                gate.compare_target_semantics(vm, lean, name)
                self.assertEqual((vm["trap"], vm["trap_subcode"], vm["stack"]),
                                 ("resource-fault", subcode, []))
                self.assertEqual(vm["world_observation"], kept)
                self.assertEqual(lean["world_observation"], kept)


if __name__ == "__main__":
    unittest.main()
