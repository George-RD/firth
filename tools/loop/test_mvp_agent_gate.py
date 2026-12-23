#!/usr/bin/env python3
"""Fail-closed behaviour tests for the pinned MVP acceptance gate.

Provenance cases run the copied gate against synthetic repository trees, never
the real tracker. Execution wiring cases inspect adapter requests using an
injected runner. The separate language-examples gate executes real binaries.
Every refusal here must occur for its stated reason, not a missing toolchain.
"""

from __future__ import annotations

import hashlib
import importlib.util
import io
from contextlib import redirect_stderr, redirect_stdout
from unittest.mock import patch
import json
import re
import shutil
import tempfile
import unittest
from pathlib import Path

LOOP = Path(__file__).parent

GUIDE = "# guide\n"
INTERFACE = "-- interface\n"
APPLICATION = ": app\n  ( -- result:Int^many )\n  42;\n"

INTERFACE_PATHS = (
    "src/agent/Firth/Agent/DiagnosticEnvelope.lean",
    "src/agent/Firth/Agent/Validation.lean",
    "src/agent/Firth/Agent/ElaboratorDiagnostics.lean",
)


def sha256(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def lean_semantics(target: dict[str, object]) -> dict[str, object]:
    """What `firthTargetRun` answers when it agrees with the VM response `target`."""
    cost = dict(target["cost"])
    return {**target, "cost": {**cost, "instructions": cost["steps"],
                               "word_entries": cost["total"] - cost["steps"], "primitives": 0}}


def contract_tables() -> dict[str, object]:
    """The manifest tables `verify_contract` binds, as the real manifest states them."""
    adapters = {
        "elaborate": ("firth.elaborate.v1", "firth.source.v1", "firth.elaboration.v1"),
        "compile": ("firth.compile.v1", "firth.checked-kernel.v1", "firth.target-program.v1"),
        "reference_run": ("firth.reference-run.v1", "firth.reference-execution.v1", "firth.observation.v1"),
        "vm_run": ("firth.vm-run.v2", "firth.vm-execution.v1", "firth.observation.v1"),
    }
    return {
        "gamma": {
            "version": "0.15",
            "primitives": ["+", "-", "*", "<", "=", "<=", ">", ">=", "div", "mod", "and", "or", "not", "seq-int.empty", "seq-int.len", "seq-int.at", "seq-int.push", "seq-int.set", "seq-bool.empty", "seq-bool.len", "seq-bool.at", "seq-bool.push", "seq-bool.set", "text.len", "text.at", "text.slice", "text.concat", "text.eq", "text.lt", "text.to-bytes", "text.from-bytes", "io.read-line", "io.read-all", "io.write-out", "io.write-err", "io.arg-count", "io.arg", "io.read-file", "io.write-file"],
            "primitive": {name: {"effect": "declared"} for name in ["+", "-", "*", "<", "=", "<=", ">", ">=", "div", "mod", "and", "or", "not", "seq-int.empty", "seq-int.len", "seq-int.at", "seq-int.push", "seq-int.set", "seq-bool.empty", "seq-bool.len", "seq-bool.at", "seq-bool.push", "seq-bool.set", "text.len", "text.at", "text.slice", "text.concat", "text.eq", "text.lt", "text.to-bytes", "text.from-bytes", "io.read-line", "io.read-all", "io.write-out", "io.write-err", "io.arg-count", "io.arg", "io.read-file", "io.write-file"]},
        },
        "entry_point": {
            name: {"version": "0.1", "adapter": adapter, "transport": "structured-json",
                   "request_schema": request, "response_schema": response}
            for name, (adapter, request, response) in adapters.items()
        },
        "comparison": {
            "terminal_status": True, "bottom_to_top_stack": True, "trap_classification": True,
            "bounded_trace": True, "cost_report": True, "world_observation": True,
            "fuel_exhaustion": "bounded-fuel-inconclusive",
        },
    }


def transcript(index: int) -> str:
    paths = ["docs/firth-agent-guide.md", *INTERFACE_PATHS]
    context = "\n".join(f"- `{path}`" for path in paths)
    return (
        "---\n"
        f"file: examples/mvp/app{index}.firth\n"
        "type: model-authorship-transcript\n"
        f"output_sha256: {sha256(APPLICATION)}\n"
        "---\n# Transcript\n\n## Context\n\n"
        f"{context}\n\n## Model output\n\n```firth\n{APPLICATION}```\n"
    )


class MvpAgentGateTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / "tools" / "loop").mkdir(parents=True)
        (self.root / "docs").mkdir(parents=True)
        (self.root / "examples" / "mvp").mkdir(parents=True)
        (self.root / "meta" / "sources").mkdir(parents=True)
        (self.root / "src" / "agent" / "Firth" / "Agent").mkdir(parents=True)
        shutil.copy2(LOOP / "mvp_agent_gate.py", self.root / "tools" / "loop" / "mvp_agent_gate.py")
        (self.root / "docs" / "firth-agent-guide.md").write_text(GUIDE, encoding="utf-8")
        for path in INTERFACE_PATHS:
            (self.root / path).write_text(INTERFACE, encoding="utf-8")
        for index in range(3):
            (self.root / "examples" / "mvp" / f"app{index}.firth").write_text(
                APPLICATION, encoding="utf-8"
            )
            (self.root / "meta" / "sources" / f"app{index}.md").write_text(
                transcript(index), encoding="utf-8"
            )

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def entry(self, index: int, **overrides: object) -> dict[str, object]:
        entry: dict[str, object] = {
            "name": f"app{index}",
            "source_path": f"examples/mvp/app{index}.firth",
            "transcript_path": f"meta/sources/app{index}.md",
        }
        entry.update(overrides)
        return entry

    def manifest(self, entries: list[dict[str, object]] | None = None, **overrides: object) -> None:
        data: dict[str, object] = {
            "language_version": "0.1",
            "guide_path": "docs/firth-agent-guide.md",
            **contract_tables(),
            "inputs": {
                "model_only": True,
                "guide_path": "docs/firth-agent-guide.md",
                "interface_paths": list(INTERFACE_PATHS),
                "interface": [
                    {"path": path, "role": "r"}
                    for path in INTERFACE_PATHS
                ],
            },
            "applications": {
                "minimum": 3,
                "entries": entries if entries is not None else [self.entry(i) for i in range(3)],
            },
        }
        data.update(overrides)
        self.write_manifest(render_toml(data))

    def write_manifest(self, text: str) -> None:
        (self.root / "tools" / "loop" / "mvp_agent_manifest.toml").write_text(
            text, encoding="utf-8"
        )

    def run_gate(self) -> tuple[int, str]:
        # Import the copied entry point so ROOT still resolves to the synthetic
        # tree. A fresh module per call prevents state leaking between cases.
        spec = importlib.util.spec_from_file_location(
            "synthetic_gate", self.root / "tools/loop/mvp_agent_gate.py")
        gate = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(gate)
        stderr, stdout = io.StringIO(), io.StringIO()
        with redirect_stderr(stderr), redirect_stdout(stdout), patch.object(
            gate, "build_toolchain", side_effect=gate.GateError("toolchain: unavailable in fixture")
        ):
            code = gate.main()
        return code, stderr.getvalue()

    def assert_refused(self, needle: str) -> None:
        code, stderr = self.run_gate()
        self.assertEqual(code, 1, stderr)
        payload = json.loads(stderr)
        self.assertEqual(payload["status"], "error")
        self.assertIn(needle, payload["error"])

    def test_a_missing_manifest_is_refused(self) -> None:
        self.assert_refused("missing tools/loop/mvp_agent_manifest.toml")

    def test_an_invalid_manifest_is_refused(self) -> None:
        self.write_manifest("this is not toml\n")
        self.assert_refused("invalid TOML")

    def test_a_missing_guide_is_refused(self) -> None:
        self.manifest()
        (self.root / "docs" / "firth-agent-guide.md").unlink()
        self.assert_refused("missing file")

    def test_a_missing_interface_file_is_refused(self) -> None:
        self.manifest()
        (self.root / INTERFACE_PATHS[1]).unlink()
        self.assert_refused("missing file")

    def test_an_unlisted_interface_path_is_refused(self) -> None:
        self.manifest()
        text = (self.root / "tools" / "loop" / "mvp_agent_manifest.toml").read_text(
            encoding="utf-8"
        )
        self.write_manifest(text.replace(INTERFACE_PATHS[0], "src/agent/Firth/Agent/Other.lean", 1))
        self.assert_refused("not listed in inputs.interface_paths")

    def test_a_missing_application_key_is_refused(self) -> None:
        entry = self.entry(0)
        del entry["transcript_path"]
        self.manifest([entry, self.entry(1), self.entry(2)])
        self.assert_refused("transcript_path: missing")

    def test_a_source_its_transcript_does_not_record_is_refused(self) -> None:
        self.manifest()
        (self.root / "examples" / "mvp" / "app1.firth").write_text(": other\n", encoding="utf-8")
        self.assert_refused("records an output that is not the checked-in")

    def test_a_missing_transcript_is_refused(self) -> None:
        self.manifest()
        (self.root / "meta" / "sources" / "app2.md").unlink()
        self.assert_refused("missing file")

    def test_fewer_applications_than_the_minimum_is_refused(self) -> None:
        self.manifest([self.entry(0), self.entry(1)])
        self.assert_refused("expected at least 3 entries")

    def test_a_lowered_minimum_is_refused(self) -> None:
        self.manifest(applications={"minimum": 1, "entries": [self.entry(0)]})
        self.assert_refused("applications.minimum")

    def test_a_duplicate_application_name_is_refused(self) -> None:
        self.manifest([self.entry(0), self.entry(1, name="app0"), self.entry(2)])
        self.assert_refused("duplicate application")

    def test_a_path_that_escapes_the_repository_is_refused(self) -> None:
        self.manifest([self.entry(0, source_path="../outside.firth"), self.entry(1), self.entry(2)])
        self.assert_refused("source_path")

    def test_an_absolute_path_is_refused(self) -> None:
        self.manifest([self.entry(0, source_path="/etc/passwd"), self.entry(1), self.entry(2)])
        self.assert_refused("expected a non-empty relative path")

    def test_a_source_root_outside_the_repository_or_the_source_is_refused(self) -> None:
        (self.root / "docs" / "other").mkdir()
        for root in ("..", "/tmp", "docs/other", "examples/mvp/app0.firth"):
            with self.subTest(root=root):
                self.manifest([self.entry(0, source_root=root), self.entry(1), self.entry(2)])
                self.assert_refused("source_root")

    def test_a_source_root_is_kept_for_the_rebuild(self) -> None:
        # Deleting the source root from the verified entry must turn this red:
        # `rebuild` would then resolve imports against the source's directory.
        self.manifest([self.entry(0, source_root="examples"), self.entry(1), self.entry(2)])
        spec = importlib.util.spec_from_file_location(
            "synthetic_gate", self.root / "tools/loop/mvp_agent_gate.py")
        gate = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(gate)
        verified = gate.verify_provenance(gate.load_manifest())
        self.assertEqual(verified[0]["source_root"], str((self.root / "examples").resolve()))
        self.assertNotIn("source_root", verified[1])

    def test_provenance_is_verified_before_anything_is_executed(self) -> None:
        """A manifest whose provenance is sound reaches the toolchain stage.

        The synthetic tree has no Lake package, so the gate still refuses, but
        it refuses for a toolchain reason rather than a provenance one. That
        ordering is what makes every case above observable without a build.
        """
        self.manifest()
        code, stderr = self.run_gate()
        self.assertEqual(code, 1, stderr)
        error = json.loads(stderr)["error"]
        for provenance in ("transcript", "missing file", "invalid TOML", "entries"):
            self.assertNotIn(provenance, error)
        self.assertTrue(
            error.startswith("toolchain:") or error.startswith("lake:") or error.startswith("cargo:"),
            error,
        )

    def test_a_transcript_without_frontmatter_is_refused(self) -> None:
        self.manifest()
        (self.root / "meta/sources/app0.md").write_text("fabricated\n", encoding="utf-8")
        self.assert_refused("missing frontmatter")

    def test_a_transcript_that_disagrees_with_its_source_is_refused(self) -> None:
        cases = [
            (transcript(0).replace(sha256(APPLICATION), "0" * 64), "records an output"),
            (transcript(0).replace("  42;", "  99;"), "model output bytes"),
            (transcript(0).replace("examples/mvp/app0.firth", "other.firth"), "another source path"),
            (transcript(0).replace("docs/firth-agent-guide.md", "docs/other.md"), "recorded inputs"),
            (transcript(0).replace("## Model output", "## Other"), "Model output section"),
            (transcript(0).replace("```firth", "```python"), "Firth output block"),
            (transcript(0).replace("type: model", "type: model\ntype: model"), "duplicate frontmatter"),
        ]
        for text, reason in cases:
            with self.subTest(reason=reason):
                (self.root / "meta/sources/app0.md").write_text(text, encoding="utf-8")
                self.manifest()
                self.assert_refused(reason)

    def test_an_application_name_cannot_escape_the_scratch_workspace(self) -> None:
        for name in ("../outside", "/tmp/outside", ".", "..", "a/b", "a\\b"):
            with self.subTest(name=name):
                self.manifest([self.entry(0, name=name), self.entry(1), self.entry(2)])
                self.assert_refused("safe application name")

    def test_a_manifest_that_declares_another_contract_is_refused_before_provenance(self) -> None:
        # Provenance is sound in every case below, so each refusal is for the
        # contract drift alone, and it happens before any transcript is read.
        tables = contract_tables()
        entry_points = tables["entry_point"]
        cases: list[tuple[str, dict[str, object], str]] = [
            ("language_version", {"language_version": "0.2"}, "language_version"),
            ("gamma.version", {"gamma": {**tables["gamma"], "version": "0.1"}}, "gamma.version"),
            ("gamma.primitives", {"gamma": {**tables["gamma"], "primitives": ["io.write-out"]}}, "gamma.primitives"),
            ("gamma.primitives", {"gamma": {**tables["gamma"], "primitives": ["+", "send"]}},
             "gamma.primitives"),
            ("gamma.primitive", {"gamma": {**tables["gamma"], "primitive": {}}}, "gamma.primitive"),
            ("comparison drift", {"comparison": {**tables["comparison"], "cost_report": False}},
             "comparison.cost_report"),
            ("comparison unknown key", {"comparison": {**tables["comparison"], "trace_equivalence": True}},
             "comparison: unknown key"),
            ("comparison missing key", {"comparison": {k: v for k, v in tables["comparison"].items()
                                                       if k != "bounded_trace"}}, "comparison.bounded_trace"),
            ("comparison exhaustion", {"comparison": {**tables["comparison"], "fuel_exhaustion": "agreement"}},
             "comparison.fuel_exhaustion"),
        ]
        for name in entry_points:
            for field, value in (("version", "0.2"), ("adapter", "firth.other.v1"),
                                 ("transport", "plain-text"), ("request_schema", "firth.other.v1"),
                                 ("response_schema", "firth.other.v1")):
                mutated = {**entry_points, name: {**entry_points[name], field: value}}
                cases.append((f"entry_point.{name}.{field}", {"entry_point": mutated},
                              f"entry_point.{name}.{field}"))
        for label, overrides, needle in cases:
            with self.subTest(case=label):
                self.manifest(**overrides)
                self.assert_refused(needle)

    def test_a_manifest_declaring_the_implemented_contract_reaches_provenance(self) -> None:
        self.manifest()
        (self.root / "docs" / "firth-agent-guide.md").unlink()
        self.assert_refused("guide_path: missing file")


class ExecutionWiringTests(unittest.TestCase):
    def setUp(self) -> None:
        spec = importlib.util.spec_from_file_location("tested_gate", LOOP / "mvp_agent_gate.py")
        self.gate = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.gate)

    def observations(self):
        shared = {"status": "success", "trap": None, "stack": [], "trace": []}
        reference = {**shared, "cost": {"total": 2, "steps": 0}, "world_observation": {"states": []}}
        target = {**shared, "trap_subcode": None, "cost": {"total": 3, "kernel": 2, "steps": 0},
                  "world_observation": {"states": []}}
        return reference, target

    def test_word_entry_overhead_is_not_a_kernel_mismatch(self) -> None:
        self.gate.compare(*self.observations(), "calls-helper")

    def test_changed_kernel_cost_is_refused(self) -> None:
        reference, target = self.observations()
        target["cost"]["kernel"] = 1
        with self.assertRaisesRegex(self.gate.GateError, "kernel cost"):
            self.gate.compare(reference, target, "bad")

    def test_incomplete_or_malformed_costs_never_agree(self) -> None:
        for cost in ({}, {"total": 2, "kernel": 2}, {"total": 3, "kernel": True, "steps": 0}):
            reference, target = self.observations()
            target["cost"] = cost
            with self.subTest(cost=cost), self.assertRaises(self.gate.GateError):
                self.gate.compare(reference, target, "bad")

    def test_an_entry_input_of_another_type_is_named_as_firth_writes_it(self) -> None:
        # A word declared over `Seq` alone, given a `Seq Int`: the refusal names
        # the declared type in Firth syntax, not as the boundary's JSON record.
        elaboration = {"erased_word_types": [{"word": "main", "type": {"input": {
            "row": None, "items": [{"kind": "base", "name": "Seq", "usage": "many"}]}}}]}
        stack = [{"literal": {"type": "seq-int", "value": [1]}}]
        with self.assertRaises(self.gate.GateError) as refused:
            self.gate.validate_initial_stack(elaboration, "main", stack)
        message = str(refused.exception)
        self.assertIn("declared as `Seq`, but the case gives `Seq Int`", message)
        self.assertNotIn("'kind'", message)
        self.assertEqual(self.gate.firth_type({"kind": "base", "name": "World", "usage": "linear"}),
                         "World^linear")
        self.assertEqual(self.gate.firth_type({"kind": "base", "name": "Seq(Seq(Int))", "usage": "many"}),
                         "Seq (Seq Int)")

    def test_two_missing_stacks_do_not_count_as_agreement(self) -> None:
        reference, target = self.observations()
        del reference["stack"]
        del target["stack"]
        with self.assertRaisesRegex(self.gate.GateError, "incomplete"):
            self.gate.compare(reference, target, "bad")

    def test_effectful_observations_are_not_reduced_to_one_bit(self) -> None:
        reference, target = self.observations()
        reference["world_observation"] = {"states": [1]}
        target["world_observation"] = {"states": [2]}
        with self.assertRaisesRegex(self.gate.GateError, "effectful"):
            self.gate.compare(reference, target, "bad")

    def test_dual_fuel_exhaustion_is_not_success(self) -> None:
        reference, target = self.observations()
        for observation in (reference, target):
            observation.update(status="trap", trap="fuel-exhausted")
        with self.assertRaisesRegex(self.gate.GateError, "inconclusive"):
            self.gate.compare(reference, target, "bounded")

    def trapped_observations(self):
        """`2 prim seq-int.at` on a two-element sequence: one literal, then a fault."""
        reference, target = self.observations()
        values = self.gate.initial_values([[7, 8]])
        at_fault = values + self.gate.initial_values([2])
        reference.update(status="trap", trap="primitive-fault", stack=at_fault,
                         cost={"total": 1, "steps": 1},
                         trace=[{"index": 0, "stack": values, "cost": 1}])

        def event(index, stack):
            return {"index": index, "word": "third", "pc": index, "stack": stack, "cost": 1,
                    "kernel_cost": 1, "image_version": 1, "frames": []}

        # The VM charged the faulting `PRIM` and recorded its event.
        target.update(status="trap", trap="primitive-fault", stack=at_fault,
                      cost={"total": 2, "kernel": 2, "steps": 2},
                      trace=[event(0, values), event(1, at_fault)])
        return reference, target

    def test_an_expected_trap_agrees_without_the_vm_faulting_step(self) -> None:
        reference, target = self.trapped_observations()
        self.assertEqual(self.gate.compare(reference, target, "trap",
                                           expected_trap="primitive-fault"),
                         self.gate.TRACE_AGREED)
        with self.assertRaisesRegex(self.gate.GateError, "did not terminate successfully"):
            self.gate.compare(reference, target, "trap")
        with self.assertRaisesRegex(self.gate.GateError, "did not trap with type-fault"):
            self.gate.compare(reference, target, "trap", expected_trap="type-fault")

    def test_an_expected_trap_still_compares_stacks_and_costs(self) -> None:
        reference, target = self.trapped_observations()
        target["cost"]["kernel"] = 3
        target["cost"]["total"] = 3
        with self.assertRaisesRegex(self.gate.GateError, "kernel cost"):
            self.gate.compare(reference, target, "trap", expected_trap="primitive-fault")
        reference, target = self.trapped_observations()
        target["stack"] = target["stack"][:1]
        with self.assertRaisesRegex(self.gate.GateError, "residual stack"):
            self.gate.compare(reference, target, "trap", expected_trap="primitive-fault")

    def test_an_expected_trap_needs_the_faulting_event(self) -> None:
        reference, target = self.trapped_observations()
        target["trace"] = []
        with self.assertRaisesRegex(self.gate.GateError, "faulting instruction"):
            self.gate.compare(reference, target, "trap", expected_trap="primitive-fault")
        reference, target = self.trapped_observations()
        target["trace"] = target["trace"][-1:] * self.gate.MAX_TRACE_EVENTS
        with self.assertRaisesRegex(self.gate.GateError, "faulting instruction"):
            self.gate.compare(reference, target, "trap", expected_trap="primitive-fault",
                              fuel=self.gate.MAX_FUEL)

    def test_the_removed_faulting_event_is_validated_first(self) -> None:
        reference, target = self.trapped_observations()
        del target["trace"][-1]["frames"]
        with self.assertRaisesRegex(self.gate.GateError, "target"):
            self.gate.compare(reference, target, "trap", expected_trap="primitive-fault")

    def test_fuel_exhaustion_is_never_an_expected_trap(self) -> None:
        reference, target = self.trapped_observations()
        for value in ("fuel-exhausted", ""):
            with self.subTest(value=value), self.assertRaisesRegex(
                    self.gate.GateError, "cannot be an expected trap"):
                self.gate.compare(reference, target, "trap", expected_trap=value)

    def test_input_values_distinguish_booleans_from_integers(self) -> None:
        encoded = self.gate.initial_values([True, 1])
        self.assertEqual([value["literal"]["type"] for value in encoded], ["bool", "int"])
        for values in (["\ud800"], [{"bytes": [256]}], [-2**63 - 1], [2**63], [1.0], [[1, True]], [[[1], ["a"]]],
                       [[[1], 2]], [[[2**63]]], {}):
            with self.subTest(values=values), self.assertRaises(self.gate.GateError):
                self.gate.initial_values(values)

    def test_input_integers_cover_the_signed_64_bit_range(self) -> None:
        encoded = self.gate.initial_values([-2**63, 2**63 - 1, [-1, 0, 1]])
        self.assertEqual([value["literal"] for value in encoded], [
            {"type": "int", "value": -2**63}, {"type": "int", "value": 2**63 - 1},
            {"type": "seq-int", "value": [-1, 0, 1]}])

    def test_nested_input_values(self) -> None:
        """The cases of `dataValues` in src/agent/FirthCliTest.lean."""
        rows = ("Seq", ("Seq", "Int"))
        for value, declared, literal in (
                ([[], [1]], None, {"type": "seq", "element": "Seq(Int)", "value": [[], [1]]}),
                ([[], [[], [True]]], None,
                 {"type": "seq", "element": "Seq(Seq(Bool))", "value": [[], [[], [True]]]}),
                (["hi", {"bytes": [104]}, {"bytes": [255]}], None,
                 {"type": "seq", "element": "Text", "value": ["hi", "h", {"bytes": [255]}]}),
                ([None], None, {"type": "seq", "element": "Unit", "value": [None]}),
                (None, None, {"type": "unit"}),
                ([], None, {"type": "seq-int", "value": []}),
                ([], rows, {"type": "seq", "element": "Seq(Int)", "value": []}),
                ([1], rows, {"type": "seq-int", "value": [1]})):
            with self.subTest(value=value, declared=declared):
                encoded = self.gate.initial_values([value], [declared])
                self.assertEqual(encoded, [{"kind": "literal", "literal": literal}])
                self.gate.validate_portable_stack(encoded, "round trip")
                observed = self.gate.literal_types(encoded)
                self.assertEqual(self.gate.initial_values([value], observed), encoded)
        deepest: list = []
        for _ in range(32):
            deepest = [deepest]
        self.gate.validate_portable_stack(self.gate.initial_values([deepest]), "deepest")
        with self.assertRaises(self.gate.GateError):
            self.gate.initial_values([[deepest]])

    def test_malformed_nested_results_are_refused(self) -> None:
        for literal, reason in (
                ({"type": "seq", "element": "Text", "value": ["a", 1]}, "Text payload"),
                ({"type": "seq", "element": "Seq(Int)", "value": [[1], [True]]}, "integer payload"),
                ({"type": "seq", "element": "Seq(Int)", "value": [1]}, "must be an array"),
                ({"type": "seq", "element": "Unit", "value": [0]}, "must be null"),
                ({"type": "seq", "value": []}, "not the spelling of a type"),
                ({"type": "seq", "element": "Seq Int", "value": []}, "not the spelling of a type"),
                ({"type": "seq", "element": "Int", "value": [1]}, "is written seq-int"),
                ({"type": "unit", "value": None}, "envelope"),
                ({"type": "seq-int", "element": "Int", "value": [1]}, "envelope"),
                ({"type": "seq", "element": "Text", "value": [{"bytes": [104]}]}, "UTF-8")):
            with self.subTest(literal=literal), self.assertRaisesRegex(self.gate.GateError, reason):
                self.gate.validate_portable_stack([{"kind": "literal", "literal": literal}], "result")

    def test_an_empty_array_takes_the_declared_type(self) -> None:
        item = {"kind": "base", "name": "Seq(Seq(Text))", "usage": "many"}
        elaboration = {"erased_word_types": [
            {"word": "w", "type": {"input": {"row": None, "items": [item]}}}]}
        stack = self.gate.initial_values([[[]]])
        self.gate.validate_initial_stack(elaboration, "w", stack)
        self.assertEqual(stack[0]["literal"], {"type": "seq", "element": "Seq(Text)", "value": [[]]})
        with self.assertRaisesRegex(self.gate.GateError, r"gives `Seq \(Seq Int\)`"):
            self.gate.validate_initial_stack(elaboration, "w", self.gate.initial_values([[[1]]]))

    def test_multiword_rebuild_preserves_entry_dictionary_and_markers(self) -> None:
        main = {"name": "main", "checking_state": "checked", "proof_state": "available",
                "program": [{"kind": "word", "name": "helper"}]}
        helper = {"name": "helper", "checking_state": "checked", "proof_state": "available",
                  "program": [{"kind": "lit", "value": {"type": "int", "value": 42}}]}
        elaboration = {
            "status": "success", "checked_words": [main, helper],
            "sources": [{"source_path": "source.firth", "names": [
                {"name": "main", "kind": "word"}, {"name": "helper", "kind": "word"}]}],
            "kernel_programs": [{"word": word["name"], "program": word["program"]} for word in (main, helper)],
            "erased_word_types": [{"word": "main", "type": {"input": {"row": None, "items": []}}}],
        }
        calls = {}
        reference, target = self.observations()
        def adapter(command, request, workspace, label):
            calls[label] = request
            if label.endswith("sources"):
                return sources_response(request)
            if label.endswith("elaborate"):
                return elaboration
            if label.endswith("compile"):
                return {"status": "success", "target_program": {"entry": "main", "words": [
                    {**word, "body_digest": "0" * 64} for word in (main, helper)]}}
            if label.endswith("target-run"):
                return lean_semantics(target)
            return reference if label.endswith("reference-run") else target
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "source.firth"
            source.write_text(": main ( -- n:Int ) helper; : helper ( -- n:Int ) 42;", encoding="utf-8")
            with patch.object(self.gate, "adapter", adapter):
                result = self.gate.rebuild({"name": "test", "entry": "main", "source": str(source),
                                           "source_path": "source.firth"}, root)
        self.assertEqual(calls["test compile"]["entry"], "main")
        request = calls["test reference-run"]
        self.assertEqual(set(request["dictionary"]), {"main", "helper"})
        self.assertEqual(request["checked_kernel"]["program"], main["program"])
        self.assertEqual(request["dictionary"]["helper"]["proof_state"], helper["proof_state"])
        self.assertEqual(result["kernel_cost"], 2)
        self.assertEqual(result["cost"], 3)

    def test_unchecked_dictionary_values_are_refused(self) -> None:
        for state in ({"checking_state": "unchecked", "proof_state": "available"},
                      {"checking_state": "checked", "proof_state": "deferred"}):
            word = {"name": "main", "program": [], **state}
            with self.subTest(state=state), self.assertRaises(self.gate.GateError):
                self.gate.checked_dictionary({"checked_words": [word]})

    def test_compare_consumes_only_the_implemented_comparison_contract(self) -> None:
        contract = self.gate.COMPARISON_CONTRACT
        self.assertEqual(self.gate.compare(*self.observations(), "contract", contract=contract),
                         self.gate.TRACE_AGREED)
        self.assertEqual(self.gate.compare(*self.observations(), "contract", contract=dict(contract)),
                         self.gate.TRACE_AGREED)
        mutations: list[tuple[str, dict[str, object]]] = [
            ("comparison: unknown key", {**contract, "trace_equivalence": True}),
            ("comparison.fuel_exhaustion", {**contract, "fuel_exhaustion": "agreement"}),
            ("comparison: expected a table", []),
        ]
        for key in contract:
            if key != "fuel_exhaustion":
                mutations.append((f"comparison.{key}", {**contract, key: False}))
                mutations.append((f"comparison.{key}", {**contract, key: 1}))
            mutations.append((f"comparison.{key}: missing", {k: v for k, v in contract.items() if k != key}))
        for needle, mutated in mutations:
            with self.subTest(needle=needle, mutated=mutated):
                with self.assertRaisesRegex(self.gate.GateError, needle):
                    self.gate.compare(*self.observations(), "contract", contract=mutated)

    def rebuild_answer_42(self, semantics_of=lean_semantics, *, entry: dict | None = None,
                          root: Path | None = None, calls: dict | None = None,
                          held: list | None = None, imported: list | None = None) -> dict[str, object]:
        """Rebuilds `: main ( -- n:Int ) 42;` with mocked adapters, the Lean
        target semantics answering `semantics_of(target)` for the VM's `target`."""
        main = {"name": "main", "checking_state": "checked", "proof_state": "available",
                "program": [{"kind": "lit", "value": {"type": "int", "value": 42}}]}
        elaboration = {
            "status": "success", "checked_words": [main],
            "sources": [{"source_path": "main.firth", "names": [{"name": "main", "kind": "word"}]}],
            "kernel_programs": [{"word": "main", "program": main["program"]}],
            "erased_word_types": [{"word": "main", "type": {"input": {"row": None, "items": []}}}],
        }
        literal = {"kind": "literal", "literal": {"type": "int", "value": 42}}
        reference = {"status": "success", "trap": None, "stack": [literal],
                     "trace": [{"index": 0, "stack": [], "cost": 1}],
                     "cost": {"total": 1, "steps": 1}, "world_observation": {"states": []}}
        target = {"status": "success", "trap": None, "trap_subcode": None, "stack": [literal],
                  "trace": [{"index": 0, "word": "main", "pc": 0, "stack": [], "cost": 1,
                             "kernel_cost": 1, "image_version": 1, "frames": []}],
                  "cost": {"total": 1, "kernel": 1, "steps": 1}, "world_observation": {"states": []}}
        def adapter(command, request, workspace, label):
            if calls is not None:
                calls[label] = request
            if label.endswith("sources"):
                return {**sources_response(request), "files": imported or []}
            if label.endswith("elaborate"):
                if held is not None:
                    held.extend(sorted(item.relative_to(workspace).as_posix()
                                       for item in workspace.rglob("*") if item.is_file()))
                return elaboration
            if label.endswith("compile"):
                return {"status": "success", "target_program": {"entry": "main", "words": [
                    {**main, "body_digest": "0" * 64}]}}
            if label.endswith("target-run"):
                return semantics_of(target)
            return reference if label.endswith("reference-run") else target
        if entry is not None:
            with patch.object(self.gate, "adapter", adapter):
                return self.gate.rebuild(entry, root)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "source.firth"
            source.write_text(": main ( -- n:Int ) 42;", encoding="utf-8")
            with patch.object(self.gate, "adapter", adapter):
                return self.gate.rebuild({"name": "test", "entry": "main", "source": str(source),
                                         "source_path": "source.firth"}, root)

    def test_rebuild_passes_imported_files_to_elaborate_and_compile(self) -> None:
        # A program with imports: its files reach the scratch workspace, the
        # elaborate request and the compiler's source binding, under their
        # paths relative to the source root.
        lib = {"source_path": "lib/one.firth", "source_text": "export one; : one ( -- n:Int ) 1;"}
        calls: dict[str, dict] = {}
        held: list[str] = []
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "app").mkdir()
            source = root / "app" / "main.firth"
            source.write_text('import "../lib/one.firth"; : main ( -- n:Int ) 42;', encoding="utf-8")
            entry = {"name": "test", "entry": "main", "source": str(source),
                     "source_path": "main.firth", "source_root": str(root)}
            self.rebuild_answer_42(entry=entry, root=root, calls=calls, held=held,
                                   imported=[lib])
        self.assertEqual(calls["test sources"]["source_path"], "app/main.firth")
        request = calls["test elaborate"]
        self.assertEqual(request["source_path"], "app/main.firth")
        self.assertEqual(request["files"], [lib])
        self.assertEqual(held, ["app/main.firth", "lib/one.firth"])
        bound = calls["test compile"]["source"]
        self.assertEqual(bound["source_path"], "app/main.firth")
        self.assertEqual(bound["files"], [lib])

    def test_rebuild_names_a_nested_source_by_its_root_path_without_imported_files(self) -> None:
        # A source below its root keeps its root-relative path even when none
        # of its imports was found, so the elaborator resolves them from there.
        calls: dict[str, dict] = {}
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "app").mkdir()
            source = root / "app" / "main.firth"
            source.write_text(": main ( -- n:Int ) 42;", encoding="utf-8")
            entry = {"name": "test", "entry": "main", "source": str(source),
                     "source_path": "main.firth", "source_root": str(root)}
            self.rebuild_answer_42(entry=entry, root=root, calls=calls)
        self.assertEqual(calls["test elaborate"]["source_path"], "app/main.firth")
        self.assertNotIn("files", calls["test elaborate"])

    def test_rebuild_fails_when_the_lean_target_semantics_disagrees(self) -> None:
        # Deleting the `compare_target_semantics` call from `rebuild` must turn
        # this red; the live suite that also covers it is skipped without binaries.
        def off_by_one(target: dict[str, object]) -> dict[str, object]:
            semantics = lean_semantics(target)
            semantics["cost"]["total"] += 1
            semantics["cost"]["word_entries"] += 1
            return semantics
        with self.assertRaisesRegex(self.gate.GateError, "target semantics: cost.total differs"):
            self.rebuild_answer_42(off_by_one)

    def test_rebuild_reports_the_trace_comparison_label(self) -> None:
        result = self.rebuild_answer_42()
        self.assertEqual(result["trace_comparison"], self.gate.TRACE_AGREED)
        for fuel in (self.gate.MAX_FUEL + 1, -1, True):
            with self.subTest(fuel=fuel), self.assertRaisesRegex(self.gate.GateError, "fuel"):
                self.gate.rebuild({"name": "test", "entry": "main", "source": "x", "source_path": "x"},
                                  Path("/nonexistent"), fuel=fuel)


def sources_response(request: dict[str, object]) -> dict[str, object]:
    """What `firthSources` answers for a program without imports."""
    path = Path(str(request["source_root"])) / str(request["source_path"])
    return {"status": "success", "source_path": request["source_path"],
            "source_text": path.read_text(encoding="utf-8"), "files": []}


def render_toml(data: dict[str, object]) -> str:
    """A minimal TOML writer for the shapes these fixtures use.

    The standard library reads TOML but does not write it, and a fixture that
    hand-formatted every manifest would be harder to read than this.
    """

    def scalar(value: object) -> str:
        if isinstance(value, bool):
            return "true" if value else "false"
        if isinstance(value, int):
            return str(value)
        if isinstance(value, str):
            return json.dumps(value)
        if isinstance(value, list):
            return "[" + ", ".join(scalar(item) for item in value) + "]"
        raise TypeError(f"unsupported TOML scalar: {value!r}")

    lines: list[str] = []

    def key_part(key: str) -> str:
        return key if re.fullmatch(r"[A-Za-z0-9_-]+", key) else json.dumps(key)

    def table(prefix: str, values: dict[str, object]) -> None:
        simple = {
            key: value
            for key, value in values.items()
            if not isinstance(value, dict) and not is_table_array(value)
        }
        if prefix:
            lines.append(f"[{prefix}]")
        for key, value in simple.items():
            lines.append(f"{key} = {scalar(value)}")
        lines.append("")
        for key, value in values.items():
            name = f"{prefix}.{key_part(key)}" if prefix else key_part(key)
            if isinstance(value, dict):
                table(name, value)
            elif is_table_array(value):
                for item in value:
                    lines.append(f"[[{name}]]")
                    for inner_key, inner in item.items():
                        lines.append(f"{inner_key} = {scalar(inner)}")
                    lines.append("")

    def is_table_array(value: object) -> bool:
        return isinstance(value, list) and bool(value) and all(isinstance(i, dict) for i in value)

    table("", data)
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    unittest.main()
