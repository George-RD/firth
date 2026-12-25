#!/usr/bin/env python3
"""Regression gate for the pinned example corpus.

This gate checks that the manifest-listed example applications still build and
run with matching VM and reference results. It is not evidence of machine
authorship or of PRD S5/S7: `dec.loop-freeze` superseded that reading, and
`docs/roadmap.md` defines what would count. It has two jobs and fails closed on
both.

Provenance. Before anything is executed it verifies
`tools/loop/mvp_agent_manifest.toml`: the guide and every listed interface file
exists, every application entry names a source and a transcript that exist,
and each transcript records the checked-in source as its output, both as the
output hash in its frontmatter and as the bytes of its Firth output block. A
missing file, a transcript that no longer matches its source, a malformed
entry, or a manifest that is not valid TOML stops the gate before a single
adapter runs. The manifest pins no file hashes: they had to be edited by hand
on every change to the guide or the interface files, and were removed with the
SMT stack under `dec.real-software-direction`.

`dec.mvp-gate-provenance` clause 4 records the residual trust boundary in
writing: no gate can prove a transcript was not fabricated, since the loop is
itself a code model. What this half checks is that each transcript and its
source agree, not authorship.

Contract. The manifest's declared contract (language and Gamma versions, the
four declared adapters with their transports and schemas, and the `[comparison]` table)
must equal the contract this gate implements, so a manifest cannot describe a
comparison the code does not perform. A fifth adapter, `firthTargetRun` (the
Lean target semantics), is not part of the declared contract: it is run on
every request the VM runs and must agree exactly (`compare_target_semantics`).

Rebuild. Each manifest-listed application is then rebuilt in a scratch
workspace that holds only that application's source. The four pinned adapters
run against it in turn: elaborate, compile, run on the VM, and run on the Lean
reference interpreter. Terminal status, final stack and kernel-comparable cost
are compared, and the two traces are compared event by event after projecting
both onto kernel-charged steps (`compare_traces`). A trace whose intermediate
stacks hold quotations is labelled `unsupported-quotation-values` rather than
compared or accepted; the residual programs, words and instruction pointers
of trace events are not compared. The VM's response is also compared with the
Lean target semantics on the same request: status, stack, cost, word-entry
charge, trap and subcode, with no tolerance. The portable profile refuses
effectful world observations.

The gate is deterministic: no clock, no randomness, no network, and a fixed
fuel budget. CI runs it directly, and every failure path returns a non-zero
exit code.
"""

from __future__ import annotations

import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

import tomllib

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "tools" / "loop" / "mvp_agent_manifest.toml"

LANGUAGE_VERSION = "0.1"
GAMMA_VERSION = "0.15"
TARGET_VERSION = "0.1"
IMAGE_FORMAT_VERSION = 1
TARGET_GAMMA_VERSION = 15
# The VM adapter refuses a larger budget (`firth_vm::MAX_FUEL`), so every
# caller of this module shares one bound. `FUEL` is the default budget.
MAX_FUEL = 1_000_000
FUEL = 100_000
# Both hosts record at most this many trace events (`firth_vm::MAX_TRACE_EVENTS`
# and the reference runner's `traceLimit`); later steps run and are charged
# but not traced, so a long run is compared on its trace prefix.
MAX_TRACE_EVENTS = 4096
# The largest portable integer.
PORTABLE_INT_MIN = -9223372036854775808
PORTABLE_INT_MAX = 9223372036854775807
# The types of data values, as src/agent/Firth/Agent/DataJson.lean has them: a
# name, or `("Seq", element)`. In the portable form each of these has a name of
# its own for its literal `type`, and every other sequence is
# `{"type": "seq", "element": ..., "value": ...}`. A text is a JSON string when
# the bytes are UTF-8 and `{"bytes": [...]}` otherwise (`textJson` in
# src/agent/Firth/Agent/JsonMembers.lean, `text_json` in the VM), so every
# value has exactly one portable form.
SHORT_TYPES = {"int": "Int", "bool": "Bool", "text": "Text", "unit": "Unit",
               "seq-int": ("Seq", "Int"), "seq-bool": ("Seq", "Bool")}
# How deep a type may nest (`maxTypeNesting` and one more, in Data.lean).
MAX_DATA_NESTING = 33
# The element type of an array with no item, until something else says it.
OPEN_TYPE = "?"

# The pinned adapters and the schemas each one speaks, as the manifest must
# declare them.
ADAPTER_CONTRACT = {
    "elaborate": ("firth.elaborate.v1", "firth.source.v1", "firth.elaboration.v1"),
    "compile": ("firth.compile.v1", "firth.checked-kernel.v1", "firth.target-program.v1"),
    "reference_run": ("firth.reference-run.v1", "firth.reference-execution.v1",
                      "firth.observation.v1"),
    "vm_run": ("firth.vm-run.v2", "firth.vm-execution.v1", "firth.observation.v1"),
}

# The comparison `compare` implements, keyed as the manifest's `[comparison]`
# table declares it. Every flag names a check that cannot be disabled: a
# contract with any other value or any other key is refused, by
# `verify_contract` for the manifest and by `compare` for a caller.
COMPARISON_CONTRACT = {
    "terminal_status": True,
    "bottom_to_top_stack": True,
    "trap_classification": True,
    "bounded_trace": True,
    "cost_report": True,
    "world_observation": True,
    "fuel_exhaustion": "bounded-fuel-inconclusive",
}

# The two outcomes of a per-event trace comparison. Neither is a failure and
# only the first is agreement.
TRACE_AGREED = "agreed"
TRACE_UNSUPPORTED = "unsupported-quotation-values"
TRACE_PREFIX_AGREED = "agreed-prefix"

# A build must not outrun the coverage gate timeout, and an adapter that has
# not answered in a minute is a failure rather than something to wait out.
BUILD_TIMEOUT_SECONDS = 900
ADAPTER_TIMEOUT_SECONDS = 60

LEAN_ADAPTERS = ("firthElaborate", "firthCompile", "firthReferenceRun", "firthTargetRun", "firthSources")
# The primitives the portable elaborator, compiler and VM all execute
# (`surfacePrimitives` in src/interpreter/Firth/Primitives.lean).
PORTABLE_PRIMITIVES = ("+", "-", "*", "<", "=", "<=", ">", ">=", "div", "mod", "and", "or", "not", "seq-int.empty", "seq-int.len", "seq-int.at", "seq-int.push", "seq-int.set", "seq-bool.empty", "seq-bool.len", "seq-bool.at", "seq-bool.push", "seq-bool.set", "text.len", "text.at", "text.slice", "text.concat", "text.eq", "text.lt", "text.to-bytes", "text.from-bytes", "io.read-line", "io.read-all", "io.write-out", "io.write-err", "io.arg-count", "io.arg", "io.read-file", "io.write-file")
VM_BINARY = ROOT / "src" / "runtime" / "vm" / "target" / "debug" / "firth-vm"
LEAN_BIN = ROOT / ".lake" / "build" / "bin"


class GateError(Exception):
    """A deterministic gate violation."""


class TraceMismatch(GateError):
    """The two hosts' kernel-projected traces differ at some event."""


class Refusal(GateError):
    """An adapter read the request and refused it, so nothing ran."""


def fail(message: str) -> None:
    raise GateError(message)


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def manifest_path(value: Any, field: str) -> Path:
    """Resolves a manifest path, refusing anything that leaves the repository."""
    if not isinstance(value, str) or not value or Path(value).is_absolute():
        fail(f"{field}: expected a non-empty relative path")
    path = (ROOT / value).resolve()
    try:
        path.relative_to(ROOT)
    except ValueError:
        fail(f"{field}: path escapes the repository root")
    if not path.is_file():
        fail(f"{field}: missing file {value}")
    return path


def load_manifest() -> dict[str, Any]:
    try:
        return tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
    except FileNotFoundError:
        fail("manifest: missing tools/loop/mvp_agent_manifest.toml")
    except (OSError, tomllib.TOMLDecodeError) as error:
        fail(f"manifest: invalid TOML ({error})")
    raise AssertionError("unreachable")


def check_comparison_contract(contract: Any) -> None:
    """Refuse any comparison contract other than the one this module implements.

    Extra keys, missing keys and changed values all fail: the table is bound
    to the code, so it can neither promise a check that is not made nor turn
    one off.
    """
    if not isinstance(contract, dict):
        fail("comparison: expected a table")
    unknown = sorted(set(contract) - set(COMPARISON_CONTRACT))
    if unknown:
        fail(f"comparison: unknown key {unknown[0]}")
    for key, expected in COMPARISON_CONTRACT.items():
        if key not in contract:
            fail(f"comparison.{key}: missing")
        if type(contract[key]) is not type(expected) or contract[key] != expected:
            fail(f"comparison.{key}: declared {contract[key]!r}, implemented {expected!r}")


def verify_contract(data: dict[str, Any]) -> None:
    """Bind the manifest's declared contract to the one this gate implements.

    Runs before provenance and before anything is executed, so a manifest that
    declares another language or Gamma version, another adapter, transport or
    schema, or another comparison stops the gate rather than being reported
    against.
    """
    if data.get("language_version") != LANGUAGE_VERSION:
        fail(f"language_version: expected {LANGUAGE_VERSION}")
    gamma = data.get("gamma")
    if not isinstance(gamma, dict):
        fail("gamma: expected a table")
    if gamma.get("version") != GAMMA_VERSION:
        fail(f"gamma.version: expected {GAMMA_VERSION}")
    primitives = gamma.get("primitives")
    if not isinstance(primitives, list) or not set(PORTABLE_PRIMITIVES) <= set(primitives):
        fail("gamma.primitives: the executable profile must declare "
             + " ".join(PORTABLE_PRIMITIVES))
    tables = gamma.get("primitive")
    if not isinstance(tables, dict) or not set(primitives) <= set(tables):
        fail("gamma.primitive: every declared primitive needs an effect table")
    entry_points = data.get("entry_point")
    if not isinstance(entry_points, dict):
        fail("entry_point: expected a table")
    for name, (adapter_name, request_schema, response_schema) in ADAPTER_CONTRACT.items():
        entry = entry_points.get(name)
        field = f"entry_point.{name}"
        if not isinstance(entry, dict):
            fail(f"{field}: expected a table")
        if entry.get("version") != "0.1":
            fail(f"{field}.version: expected 0.1")
        if entry.get("adapter") != adapter_name:
            fail(f"{field}.adapter: expected {adapter_name}")
        if entry.get("transport") != "structured-json":
            fail(f"{field}.transport: expected structured-json")
        if entry.get("request_schema") != request_schema:
            fail(f"{field}.request_schema: expected {request_schema}")
        if entry.get("response_schema") != response_schema:
            fail(f"{field}.response_schema: expected {response_schema}")
    check_comparison_contract(data.get("comparison"))


def verify_transcript(path: Path, entry: dict[str, Any], inputs: dict[str, Any],
                      source: Path) -> None:
    """Bind the transcript to its declared inputs and to the checked-in source.

    This detects a source and a transcript that disagree, not independent
    authorship. The latter cannot be proved from a transcript supplied by the
    same agent that supplied the program.
    """
    text = path.read_bytes().decode("utf-8")
    parts = text.split("---\n", 2)
    if len(parts) != 3 or parts[0]:
        fail("transcript: missing frontmatter")
    metadata: dict[str, str] = {}
    for line in parts[1].splitlines():
        key, separator, value = line.partition(":")
        if not separator or key in metadata:
            fail("transcript: malformed or duplicate frontmatter field")
        metadata[key] = value.strip()
    if metadata.get("type") != "model-authorship-transcript":
        fail("transcript: wrong record type")
    if metadata.get("file") != entry["source_path"]:
        fail("transcript: records another source path")
    if metadata.get("output_sha256") != digest(source):
        fail("transcript: records an output that is not the checked-in source")
    sections = parts[2].split("## Model output\n")
    if len(sections) != 2:
        fail("transcript: expected one Model output section")
    recorded_inputs = re.findall(r"(?m)^- `([^`\n]+)`[ \t]*$", sections[0])
    if recorded_inputs != [inputs["guide_path"], *inputs["interface_paths"]]:
        fail("transcript: recorded inputs do not match the manifest")
    outputs = re.findall(r"(?ms)^```firth[ \t]*\n(.*?)^```[ \t]*$", sections[1])
    if len(outputs) != 1:
        fail("transcript: expected one Firth output block")
    if outputs[0].encode("utf-8") != source.read_bytes():
        fail("transcript: model output bytes do not match the source")


def verify_provenance(data: dict[str, Any]) -> list[dict[str, str]]:
    """Verifies every listed input and returns the application entries.

    Nothing is executed until this returns.
    """
    inputs = data.get("inputs")
    if not isinstance(inputs, dict):
        fail("inputs: expected a table")

    manifest_path(data.get("guide_path"), "guide_path")
    if inputs.get("guide_path") != data.get("guide_path"):
        fail("inputs.guide_path: must equal guide_path")

    interfaces = inputs.get("interface")
    if not isinstance(interfaces, list) or not interfaces:
        fail("inputs.interface: expected at least one table")
    listed = inputs.get("interface_paths")
    if not isinstance(listed, list) or not listed:
        fail("inputs.interface_paths: expected at least one path")
    seen: set[str] = set()
    for index, item in enumerate(interfaces):
        field = f"inputs.interface[{index}]"
        if not isinstance(item, dict):
            fail(f"{field}: expected a table")
        value = item.get("path")
        if value not in listed:
            fail(f"{field}.path: not listed in inputs.interface_paths")
        if value in seen:
            fail(f"{field}.path: duplicate interface path")
        seen.add(value)
        manifest_path(value, f"{field}.path")
    if sorted(seen) != sorted(listed):
        fail("inputs.interface: paths must equal inputs.interface_paths")

    applications = data.get("applications")
    if not isinstance(applications, dict):
        fail("applications: expected a table")
    minimum = applications.get("minimum")
    if type(minimum) is not int or minimum < 3:
        fail("applications.minimum: expected an integer of at least 3")
    entries = applications.get("entries")
    if not isinstance(entries, list) or len(entries) < minimum:
        fail(f"applications.entries: expected at least {minimum} entries")

    verified: list[dict[str, str]] = []
    names: set[str] = set()
    for index, entry in enumerate(entries):
        field = f"applications.entries[{index}]"
        if not isinstance(entry, dict):
            fail(f"{field}: expected a table")
        for key in ("name", "source_path", "transcript_path"):
            if key not in entry:
                fail(f"{field}.{key}: missing")
        name = entry["name"]
        if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", name):
            fail(f"{field}.name: expected a safe application name")
        if name in names:
            fail(f"{field}.name: duplicate application {name}")
        names.add(name)
        source = manifest_path(entry["source_path"], f"{field}.source_path")
        transcript = manifest_path(entry["transcript_path"], f"{field}.transcript_path")
        verify_transcript(transcript, entry, inputs, source)
        # The directory the source's imports resolve under, when not its own.
        source_root: dict[str, str] = {}
        if "source_root" in entry:
            value = entry["source_root"]
            if not isinstance(value, str) or not value or Path(value).is_absolute():
                fail(f"{field}.source_root: expected a non-empty relative path")
            root = (ROOT / value).resolve()
            if not root.is_relative_to(ROOT) or not root.is_dir() or not source.is_relative_to(root):
                fail(f"{field}.source_root: expected a repository directory holding the source")
            source_root["source_root"] = str(root)
        verified.append(
            {
                "name": name,
                "entry": entry.get("entry", name),
                "source_path": entry["source_path"],
                "source": str(source),
                **source_root,
            }
        )
    return verified


def run(command: list[str], *, cwd: Path, stdin: str | None, timeout: int) -> str:
    """Runs one bounded subprocess, refusing anything but a clean exit."""
    try:
        completed = subprocess.run(
            command,
            cwd=cwd,
            input=stdin,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except FileNotFoundError:
        fail(f"toolchain: {command[0]} is not available")
    except subprocess.TimeoutExpired:
        fail(f"toolchain: {command[0]} did not answer within {timeout}s")
    if completed.returncode != 0:
        detail = (completed.stderr or completed.stdout).strip().splitlines()
        message = f"{Path(command[0]).name}: exit {completed.returncode}: {detail[-1] if detail else ''}"
        raise (Refusal if detail and is_refusal(detail[0]) else GateError)(message)
    return completed.stdout


def is_refusal(line: str) -> bool:
    """Whether this is an adapter's error report on the request itself. One with a
    `code` (`output-too-large`) is about the answer: the request was run."""
    try:
        report = json.loads(line)
    except (ValueError, RecursionError):
        return False
    return isinstance(report, dict) and report.get("status") == "error" and "code" not in report


def build_toolchain() -> None:
    """Builds the pinned adapters and the Lean target runner.

    The gate refuses to run against a stale binary, so this is not optional.
    Both builds are incremental; a warm tree costs seconds.
    """
    lake = shutil.which("lake")
    if lake is None:
        fail("toolchain: lake is not on PATH")
    cargo = shutil.which("cargo")
    if cargo is None:
        fail("toolchain: cargo is not on PATH")
    run([lake, "build", *LEAN_ADAPTERS], cwd=ROOT, stdin=None, timeout=BUILD_TIMEOUT_SECONDS)
    run(
        [cargo, "build", "--locked"],
        cwd=ROOT / "src" / "runtime" / "vm",
        stdin=None,
        timeout=BUILD_TIMEOUT_SECONDS,
    )
    for name in LEAN_ADAPTERS:
        if not (LEAN_BIN / name).is_file():
            fail(f"toolchain: {name} was not built")
    if not VM_BINARY.is_file():
        fail("toolchain: firth-vm was not built")


def _json_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    """Reject duplicate fields rather than letting the last value win."""
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON field {key!r}")
        result[key] = value
    return result


def _json_constant(value: str) -> None:
    raise ValueError(f"non-finite JSON number {value}")


def _json_float(value: str) -> float:
    number = float(value)
    if not math.isfinite(number):
        raise ValueError(f"non-finite JSON number {value}")
    return number


def adapter(
    command: list[str], request: dict[str, Any], workspace: Path, label: str
) -> dict[str, Any]:
    output = run(
        command,
        cwd=workspace,
        stdin=json.dumps(request),
        timeout=ADAPTER_TIMEOUT_SECONDS,
    )
    try:
        response = json.loads(output, object_pairs_hook=_json_object,
                              parse_constant=_json_constant, parse_float=_json_float)
    except (ValueError, RecursionError) as error:
        fail(f"{label}: response is not JSON ({error})")
    if not isinstance(response, dict):
        fail(f"{label}: response is not an object")
    if response.get("request_id") != request["request_id"]:
        fail(f"{label}: response does not echo the request id")
    return response


def expect_status(response: dict[str, Any], expected: str, label: str) -> None:
    if response.get("status") != expected:
        detail = response.get("compile_error") or response.get("diagnostics") or response
        fail(f"{label}: status {response.get('status')!r}, expected {expected!r}: {detail}")


def validate_portable_stack(stack: Any, label: str, worlds: bool = False) -> None:
    """Validate complete result values before Python's coercive equality.

    Quotations are usable *inside* a program, but the two adapters do not
    expose a shared body/capture representation for returned quotations.
    Reject them rather than comparing incomplete transport metadata.

    With `worlds`, a run over a world, a `World` may stand on the stack, as the
    marker `{"kind": "world"}` without its state (`validate_worlds`).
    """
    if not isinstance(stack, list):
        fail(f"{label}: stack is not an array")
    for index, value in enumerate(stack):
        if worlds and value == {"kind": "world"}:
            continue
        field = f"{label} stack[{index}]"
        if not isinstance(value, dict) or "kind" not in value:
            fail(f"{field}: malformed result value")
        kind = value["kind"]
        if kind == "quotation":
            fail(f"{field}: unsupported quotation result; body/capture equivalence is not implemented")
        if kind != "literal":
            fail(f"{field}: unsupported result value kind {kind!r}")
        if set(value) != {"kind", "literal"}:
            fail(f"{field}: malformed result value envelope")
        literal = value["literal"]
        if not isinstance(literal, dict) or "type" not in literal:
            fail(f"{field}: malformed result literal")
        literal_type = literal["type"]
        if literal_type not in (*SHORT_TYPES, "seq"):
            fail(f"{field}: unsupported result literal type {literal_type!r}")
        try:
            data_type = literal_data_type(literal)
        except DataError as error:
            fail(f"{field}: malformed result literal ({error})")
        members = {"unit": {"type"}, "seq": {"type", "element", "value"}}
        if set(literal) != members.get(literal_type, {"type", "value"}):
            fail(f"{field}: malformed result literal envelope")
        if literal_type == "unit":
            continue
        payload = literal["value"]
        try:
            canonical = data_json(data_type, payload) == payload
        except DataError as error:
            fail(f"{field}: {error}")
        if not canonical:
            fail(f"{field}: Text payload must be a UTF-8 string, or "
                 '{"bytes": [...]} for bytes that are not UTF-8')


def validate_pure_world(reference: Any, target: Any, name: str) -> None:
    """Both runs had no world: each host lists no world state."""
    def is_pure(world: Any) -> bool:
        return (isinstance(world, dict) and set(world) == {"states"}
                and isinstance(world["states"], list) and not world["states"])

    if not is_pure(reference) or not is_pure(target):
        fail(f"{name}: effectful or malformed world observations are not supported by the portable comparison")


class WorldMismatch(GateError):
    """Two hosts that were given one world left it in different states."""


def validate_worlds(reference: Any, target: Any, name: str) -> None:
    """Each host lists the one world it was given, and in the same state: the
    unread input, the arguments, the files and both outputs, whole."""
    for side, world in (("reference", reference), ("target", target)):
        if not isinstance(world, dict) or set(world) != {"states"} \
                or not isinstance(world["states"], list) or len(world["states"]) != 1 \
                or not isinstance(world["states"][0], dict):
            fail(f"{name}: {side} does not list exactly one world state")
    left, right = reference["states"][0], target["states"][0]
    for key in sorted(set(left) | set(right)):
        # Serialised, so that `true` never equals 1.
        if _canonical(left.get(key)) != _canonical(right.get(key)):
            raise WorldMismatch(f"{name}: world {key} {_canonical(left.get(key))} against "
                                f"{_canonical(right.get(key))}")


REFERENCE_EVENT_FIELDS = frozenset({"index", "stack", "cost"})
TARGET_EVENT_FIELDS = frozenset(
    {"index", "word", "pc", "stack", "cost", "kernel_cost", "image_version", "frames"})


def holds_quotation(stack: list[Any]) -> bool:
    return any(isinstance(value, dict) and value.get("kind") == "quotation" for value in stack)


def validate_trace(trace: Any, fields: frozenset[str], charges: tuple[str, ...], label: str) -> None:
    """Check the shape of every event before any projection reads it."""
    if not isinstance(trace, list):
        fail(f"{label}: trace is not an array")
    for index, event in enumerate(trace):
        field = f"{label} trace[{index}]"
        if not isinstance(event, dict) or set(event) != fields:
            fail(f"{field}: malformed trace event")
        if type(event["index"]) is not int or event["index"] != index:
            fail(f"{field}: event index does not match its position")
        for key in charges:
            if type(event[key]) is not int or event[key] < 0:
                fail(f"{field}: {key} must be a non-negative integer")
        if not isinstance(event["stack"], list):
            fail(f"{field}: stack is not an array")
        # A kernel charge above the target charge would let the projection
        # claim a step the target never charged for.
        if "kernel_cost" in fields and event["kernel_cost"] > event["cost"]:
            fail(f"{field}: kernel charge exceeds the target charge")


def compare_traces(reference: dict[str, Any], target: dict[str, Any], name: str,
                   worlds: bool = False) -> str:
    """Compare the two execution traces event by event.

    Both traces record the stack before each step. The reference charges every
    kernel atom once and its administrative push (`S-PUSH`, used by `dip`
    restoration and by a quoted value) zero; the VM charges every instruction
    and marks `PUSH_CAPTURE`, its implementation of that push, with a zero
    kernel charge, while the word entry it charges separately has no trace
    event of its own and `CALL_WORD` carries the unfold charge. Projecting the
    reference onto events with a positive charge and the VM onto events with a
    positive kernel charge therefore aligns the two traces one step to one
    step: the compiler emits one instruction per atom, so after projection
    the same kernel step sits at the same index on both sides.

    The projected traces must have the same length, and at every index the
    reference charge must equal the VM's kernel charge. When no projected
    stack on either side holds a quotation, every stack must pass the
    portable value validation and the two stacks at each index must be equal;
    the result is then `TRACE_AGREED`. When any projected stack holds a
    quotation the stacks are not compared, since the two hosts have no shared
    quotation representation, and the result is `TRACE_UNSUPPORTED`, which is
    neither a failure nor agreement. The residual program, the word, the
    instruction pointer and the step count are not compared.

    A run longer than `MAX_TRACE_EVENTS` steps is traced only up to that
    many raw events on each host. When either trace is at the limit, the
    projected traces are cut to their common length before comparison and a
    match is `TRACE_PREFIX_AGREED`; the final stack and kernel cost are still
    compared in full by `compare`.

    The alignment argument covers `dip`, but the stack half of the comparison
    cannot be exercised on a `dip`: the instruction consumes a quotation, so
    the stack before it always holds one and the trace is reported as
    unsupported. For `dip` only the projected length and the per-event charges
    are compared.
    """
    validate_trace(reference.get("trace"), REFERENCE_EVENT_FIELDS, ("cost",),
                   f"{name}: reference")
    validate_trace(target.get("trace"), TARGET_EVENT_FIELDS, ("cost", "kernel_cost"),
                   f"{name}: target")
    projected_reference = [event for event in reference["trace"] if event["cost"] > 0]
    projected_target = [event for event in target["trace"] if event["kernel_cost"] > 0]
    # A trace that reached the limit is a prefix: the hosts stop recording
    # after the same number of raw events, not projected ones, so compare the
    # common projected prefix and report it as such.
    truncated = MAX_TRACE_EVENTS in (len(reference["trace"]), len(target["trace"]))
    if truncated:
        common = min(len(projected_reference), len(projected_target))
        projected_reference = projected_reference[:common]
        projected_target = projected_target[:common]
    elif len(projected_reference) != len(projected_target):
        raise TraceMismatch(
            f"{name}: kernel-charged trace lengths differ: reference {len(projected_reference)} "
            f"against target {len(projected_target)}"
        )
    for index, (left, right) in enumerate(zip(projected_reference, projected_target)):
        if left["cost"] != right["kernel_cost"]:
            raise TraceMismatch(
                f"{name}: trace event {index} charges {left['cost']} against the VM kernel "
                f"charge {right['kernel_cost']} at {right['word']}@{right['pc']}"
            )
    if any(holds_quotation(event["stack"]) for event in projected_reference + projected_target):
        return TRACE_UNSUPPORTED
    for index, (left, right) in enumerate(zip(projected_reference, projected_target)):
        validate_portable_stack(left["stack"], f"{name}: reference trace[{index}]", worlds)
        validate_portable_stack(right["stack"], f"{name}: target trace[{index}]", worlds)
        if left["stack"] != right["stack"]:
            raise TraceMismatch(
                f"{name}: trace event {index} stack {json.dumps(left['stack'])} against "
                f"{json.dumps(right['stack'])} at {right['word']}@{right['pc']}"
            )
    return TRACE_PREFIX_AGREED if truncated else TRACE_AGREED


def without_faulting_step(target: dict[str, Any], name: str) -> dict[str, Any]:
    """The VM observation at a trap, less the instruction that faulted.

    The VM charges an instruction before running it and keeps that charge when
    it faults (`target-spec.md` §5), so its last trace event and part of its
    kernel cost belong to the faulting step. The reference interpreter stops
    in the state before a step that has no successor and charges nothing for
    it. Removing that one event and its charge lines the two up. A trace cut
    at `MAX_TRACE_EVENTS` has lost the faulting event, so it cannot be lined
    up and fails.
    """
    trace = target.get("trace")
    cost = target.get("cost")
    if not isinstance(trace, list) or not trace or len(trace) >= MAX_TRACE_EVENTS:
        fail(f"{name}: target trace does not end at the faulting instruction")
    # Validate every event, the one about to be removed included, first.
    validate_trace(trace, TARGET_EVENT_FIELDS, ("cost", "kernel_cost"), f"{name}: target")
    last = trace[-1]
    if not isinstance(last, dict) or not isinstance(cost, dict) or any(
            type(value) is not int for value in (last.get("cost"), last.get("kernel_cost"),
                                                 cost.get("total"), cost.get("kernel"))):
        fail(f"{name}: target trap event or cost report is malformed")
    if last["kernel_cost"] <= 0:
        fail(f"{name}: the target's faulting instruction has no kernel charge")
    return {**target, "trace": trace[:-1],
            "cost": {**cost, "total": cost["total"] - last["cost"],
                     "kernel": cost["kernel"] - last["kernel_cost"]}}


def compare(reference: dict[str, Any], target: dict[str, Any], name: str,
            fuel: int = FUEL, contract: dict[str, Any] = COMPARISON_CONTRACT,
            expected_trap: str | None = None, worlds: bool = False) -> str:
    """Compare terminal results, kernel costs, bounded traces and world purity.

    `contract` is the manifest's `[comparison]` table; only the table this
    module implements is accepted, so no flag can weaken the comparison. The
    traces are compared event by event by `compare_traces`, whose label
    (`TRACE_AGREED`, `TRACE_PREFIX_AGREED` or `TRACE_UNSUPPORTED`) is
    returned. Without `worlds` both hosts must report no world. With it, both
    were given one, and must leave it in the same state (`validate_worlds`).

    With `expected_trap`, both hosts must stop with that trap instead of
    terminating. The stacks at the trap, costs and traces are then compared
    as for a successful run, after `without_faulting_step` removes the VM's
    charge for the instruction that faulted. Fuel exhaustion is never an
    expected trap.
    """
    check_comparison_contract(contract)
    if expected_trap is not None and (not isinstance(expected_trap, str)
                                      or expected_trap in ("", "fuel-exhausted")):
        fail(f"{name}: {expected_trap!r} cannot be an expected trap")
    if type(fuel) is not int or not 0 <= fuel <= MAX_FUEL:
        fail(f"{name}: fuel must be an integer from 0 to {MAX_FUEL}")
    for side, observation in (("reference", reference), ("target", target)):
        if not isinstance(observation, dict):
            fail(f"{name}: {side} observation is not an object")
    if reference.get("status") == "trap" and reference.get("trap") == "fuel-exhausted" \
            and target.get("status") == "trap" and target.get("trap") == "fuel-exhausted":
        # `[comparison] fuel_exhaustion = "bounded-fuel-inconclusive"`: a dual
        # exhaustion is never agreement, so it cannot pass the gate either.
        fail(f"{name}: both hosts exhausted the budget, which is inconclusive, not agreement")
    for side, observation in (("reference", reference), ("target", target)):
        required = {"status", "trap", "stack", "trace", "cost", "world_observation"}
        if not required.issubset(observation):
            fail(f"{name}: {side} observation is incomplete")
        if expected_trap is not None:
            if observation["status"] != "trap" or observation["trap"] != expected_trap:
                fail(f"{name}: {side} did not trap with {expected_trap}: "
                     f"{observation['status']} {observation['trap']}")
        elif observation["status"] != "success" or observation["trap"] is not None:
            fail(f"{name}: {side} did not terminate successfully: {observation['trap']}")
        validate_portable_stack(observation["stack"], f"{name}: {side}", worlds)
    if reference.get("status") != target.get("status"):
        fail(f"{name}: status {reference.get('status')!r} against {target.get('status')!r}")
    if reference.get("trap") != target.get("trap"):
        fail(f"{name}: trap {reference.get('trap')!r} against {target.get('trap')!r}")
    if reference.get("stack") != target.get("stack"):
        fail(
            f"{name}: residual stack {json.dumps(reference.get('stack'))} against "
            f"{json.dumps(target.get('stack'))}"
        )
    for side, observation in (("reference", reference), ("target", target)):
        trace = observation.get("trace")
        if not isinstance(trace, list):
            fail(f"{name}: {side} trace is not an array")
        if len(trace) > min(fuel, MAX_TRACE_EVENTS):
            fail(f"{name}: {side} trace is not bounded by the fuel budget and the trace limit")
    if expected_trap is not None:
        target = without_faulting_step(target, name)
    reference_cost = reference.get("cost")
    target_cost = target.get("cost")
    if not isinstance(reference_cost, dict) or not isinstance(target_cost, dict):
        fail(f"{name}: a cost report is not an object")
    for side, report, keys in (
        ("reference", reference_cost, ("total", "steps")),
        ("target", target_cost, ("total", "kernel", "steps")),
    ):
        if any(type(report.get(key)) is not int or report[key] < 0 for key in keys):
            fail(f"{name}: {side} cost report is malformed")
    if target_cost["kernel"] > target_cost["total"]:
        fail(f"{name}: kernel cost exceeds target total")
    if reference_cost["total"] != target_cost["kernel"]:
        fail(
            f"{name}: cost {reference_cost.get('total')!r} against "
            f"{target_cost.get('kernel')!r} (target kernel cost)"
        )
    (validate_worlds if worlds else validate_pure_world)(
        reference["world_observation"], target["world_observation"], name)
    return compare_traces(reference, target, name, worlds)


def text_bytes(value: Any) -> bytes | None:
    """The bytes a portable text value stands for, or None if it is not one.

    A string is its UTF-8 bytes; a string holding a lone surrogate (which
    Python's JSON reader admits from an escape such as `\\ud800`) names no
    character and so no bytes. `{"bytes": [...]}` lists bytes from 0 to 255.
    """
    if isinstance(value, str):
        try:
            return value.encode("utf-8")
        except UnicodeEncodeError:
            return None
    if isinstance(value, dict) and set(value) == {"bytes"} and isinstance(value["bytes"], list) \
            and all(type(item) is int and 0 <= item <= 255 for item in value["bytes"]):
        return bytes(value["bytes"])
    return None


def text_json(data: bytes) -> Any:
    """The one portable form of a text: a string when `data` is UTF-8."""
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return {"bytes": list(data)}


class DataError(ValueError):
    """A JSON value is not a value of the data type asked for."""


def source_type(data_type: Any) -> str:
    """A data type as a stack effect writes it, such as `Seq (Seq Text)`."""
    if isinstance(data_type, tuple):
        element = source_type(data_type[1])
        return f"Seq ({element})" if isinstance(data_type[1], tuple) else f"Seq {element}"
    return data_type


def key_type(data_type: Any) -> str:
    """A data type as a primitive's key spells it, such as `Seq(Seq(Text))`."""
    return f"Seq({key_type(data_type[1])})" if isinstance(data_type, tuple) else data_type


def _parse_type(text: str, opening: str, closing: str) -> Any:
    """The data type `text` spells, or nothing. Each level is `Seq`, `opening`,
    the element and `closing`."""
    depth = 0
    while text.startswith("Seq" + opening) and text.endswith(closing) and depth < MAX_DATA_NESTING:
        text = text[len("Seq" + opening):len(text) - len(closing)]
        depth += 1
    if text not in ("Int", "Bool", "Unit", "Text"):
        return None
    for _ in range(depth):
        text = ("Seq", text)
    return text


def parse_key_type(text: Any) -> Any:
    return _parse_type(text, "(", ")") if isinstance(text, str) else None


def literal_data_type(literal: Any) -> Any:
    """The data type of a portable literal."""
    kind = literal.get("type") if isinstance(literal, dict) else None
    if isinstance(kind, str) and kind in SHORT_TYPES:
        return SHORT_TYPES[kind]
    element = parse_key_type(literal.get("element")) if kind == "seq" else None
    if element is None or key_type(element).count("Seq") == MAX_DATA_NESTING:
        raise DataError("its type is not the spelling of a type")
    if element in ("Int", "Bool"):
        raise DataError(f"a sequence of {element} is written seq-{element.lower()}")
    return ("Seq", element)


def data_json(data_type: Any, value: Any) -> Any:
    """`value`, in its one portable form, where the type is known already."""
    if data_type == "Int":
        if type(value) is not int or not PORTABLE_INT_MIN <= value <= PORTABLE_INT_MAX:
            raise DataError("integer payload must be a signed 64-bit integer")
        return value
    if data_type == "Bool":
        if type(value) is not bool:
            raise DataError("Boolean payload must be true or false")
        return value
    if data_type == "Unit":
        if value is not None:
            raise DataError("Unit payload must be null")
        return value
    if data_type == "Text":
        data = text_bytes(value)
        if data is None:
            raise DataError('Text payload must be a UTF-8 string, or {"bytes": [...]} '
                            "for bytes that are not UTF-8")
        return text_json(data)
    if not isinstance(value, list):
        raise DataError(f"{source_type(data_type)} payload must be an array")
    try:
        return [data_json(data_type[1], item) for item in value]
    except DataError as error:
        raise DataError(f"{source_type(data_type)} payload: {error}") from None


def portable_value(data_type: Any, value: Any) -> dict[str, Any]:
    """A value of `data_type` as an item of a portable stack."""
    value = data_json(data_type, value)
    if data_type == "Unit":
        return {"kind": "literal", "literal": {"type": "unit"}}
    for kind, short in SHORT_TYPES.items():
        if short == data_type:
            return {"kind": "literal", "literal": {"type": kind, "value": value}}
    return {"kind": "literal", "literal":
            {"type": "seq", "element": key_type(data_type[1]), "value": value}}


def _join_types(left: Any, right: Any) -> Any:
    """The type both are, with an open part of one taken from the other."""
    if left == OPEN_TYPE or right == OPEN_TYPE:
        return right if left == OPEN_TYPE else left
    if isinstance(left, tuple) and isinstance(right, tuple):
        return ("Seq", _join_types(left[1], right[1]))
    if left != right:
        raise DataError(f"values of the types {left!r} and {right!r} in one array")
    return left


def _open_type_of(value: Any, depth: int = 0) -> Any:
    if value is None:
        return "Unit"
    if type(value) in (bool, int):
        return "Bool" if type(value) is bool else "Int"
    if isinstance(value, (str, dict)):
        return "Text"
    if not isinstance(value, list) or depth == MAX_DATA_NESTING:
        raise DataError("no value has this form")
    element: Any = OPEN_TYPE
    for item in value:
        element = _join_types(element, _open_type_of(item, depth + 1))
    return ("Seq", element)


def _close_type(data_type: Any) -> Any:
    if isinstance(data_type, tuple):
        return ("Seq", _close_type(data_type[1]))
    return "Int" if data_type == OPEN_TYPE else data_type


def read_plain(value: Any, declared: Any = None) -> dict[str, Any]:
    """Port of `readPlainData`: a value a person wrote, at the type `declared`
    when it has the form of one, else at the type its own form says."""
    if declared is not None:
        try:
            return portable_value(declared, value)
        except DataError:
            pass
    return portable_value(_close_type(_open_type_of(value)), value)


def initial_values(values: Any, types: list[Any] | None = None) -> list[dict[str, Any]]:
    """Encode portable input values once for both execution adapters.

    A JSON array is a sequence of values of one type, sequences among them.
    One with no item takes the type at the same position in `types`, and holds
    integers when there is none. A JSON string, or `{"bytes": [...]}`, is a
    `Text`, written in its one portable form, and `null` is `Unit`.
    """
    if not isinstance(values, list):
        fail("initial stack: expected a JSON array")
    encoded = []
    for index, value in enumerate(values):
        declared = types[index] if types is not None and index < len(types) else None
        try:
            encoded.append(read_plain(value, declared))
        except DataError:
            fail('initial stack: use booleans, signed 64-bit integers, strings, {"bytes": [...]} '
                 "with bytes from 0 to 255, null, or arrays of values of one of those types "
                 "or of arrays")
    return encoded


def plain_values(stack: list[dict[str, Any]]) -> list[Any]:
    """A checked result stack as plain JSON values, `null` for `Unit`, whose
    portable form has no value."""
    return [value["literal"].get("value") for value in stack]


def literal_types(stack: list[dict[str, Any]]) -> list[Any]:
    """The data type at each position of an encoded stack, if it has one."""
    types = []
    for value in stack:
        try:
            types.append(literal_data_type(value.get("literal")))
        except DataError:
            types.append(None)
    return types


def checked_dictionary(elaboration: dict[str, Any]) -> dict[str, dict[str, Any]]:
    """Preserve evidence markers and bodies, including the root for recursion."""
    dictionary = {}
    for word in elaboration["checked_words"]:
        if not isinstance(word, dict) or not isinstance(word.get("name"), str) or not word["name"]:
            fail("elaborate: malformed checked word")
        name = word["name"]
        if name in dictionary:
            fail(f"elaborate: duplicate checked word {name}")
        if word.get("checking_state") != "checked" or word.get("proof_state") != "available":
            fail(f"elaborate: unavailable checking or proof for {name}")
        if not isinstance(word.get("program"), list):
            fail(f"elaborate: malformed program for {name}")
        dictionary[name] = {key: word[key] for key in ("checking_state", "proof_state", "program")}
    return dictionary


def closure_atoms(program: list[dict[str, Any]]) -> int:
    """How many `quote` and `compose` atoms a kernel program has: those that
    build a quotation while it runs."""
    return sum((atom.get("kind") in ("quote", "compose")) + closure_atoms(atom.get("body", []))
               for atom in program)


def generic_words(elaboration: dict[str, Any]) -> list[str]:
    """The generic words of an accepted program. `checked_words` has their
    instances, named as `map[Int,Bool]`, and not the words themselves."""
    words = elaboration.get("generic_words", [])
    if not isinstance(words, list) or not all(isinstance(word, dict) and isinstance(word.get("word"), str) for word in words):
        fail("elaborate: malformed generic words")
    return [word["word"] for word in words]


# The mark of a name that a file does not export (`fileMark` in
# `src/elaborator/Firth/Names.lean`, `dec.private-names`).
PRIVATE_MARK = re.compile(r"\.\.[A-Za-z0-9?!-]+")


def written_name(key: str) -> str:
    """A name of the dictionary as its own file writes it."""
    return PRIVATE_MARK.sub("", key)


def declared_names(elaboration: dict[str, Any]) -> list[list[tuple[str, str, str]]]:
    """Every name the files of a program declare, a list for each file, the root
    last: its name in the dictionary, its kind (`word`, `generic`, `record`,
    `variant` or `operation`) and the file."""
    try:
        return [[(name["name"], name["kind"], source["source_path"]) for name in source["names"]]
                for source in elaboration["sources"]]
    except (KeyError, TypeError):
        fail("elaborate: malformed sources")


def dictionary_name(elaboration: dict[str, Any], name: str) -> tuple[str, str, str] | None:
    """What a person calls `name`, as `declared_names` has it: the root file's
    own, as that file writes it, or else the one that another file exports. A
    name of the root that cannot be an entry is not another file's (`named` in
    `src/agent/Firth/Cli/Pipeline.lean`)."""
    files = declared_names(elaboration)
    if written_name(name) != name or not files:
        return None
    return next((found for found in files[-1] if written_name(found[0]) == name),
                next((found for file in files for found in file if found[0] == name), None))


def dictionary_entry(elaboration: dict[str, Any], name: str) -> str:
    """The dictionary's name for the entry a person names. One that names no
    word that can be an entry fails."""
    found = dictionary_name(elaboration, name.split("[")[0])
    if found is None:
        fail(f"entry: unknown checked word {name!r}")
    key, kind, _ = found
    if "[" in name:
        fail(f"entry: `{name}` is not a word of the source; name a word that calls `{name.split('[')[0]}`"
             if kind == "generic" else f"entry: unknown checked word {name!r}")
    if kind == "generic":
        fail(f"entry: `{name}` is generic, so it is compiled only for the types a word calls it with; "
             "name a word that calls it")
    if kind == "operation":
        fail(f"entry: `{name}` is an operation that a type generates, so it is compiled only where a word calls it; "
             "name a word that calls it")
    if kind != "word":
        fail(f"entry: `{name}` is a {kind}, a type and not a word; name a word that uses it")
    return key


def shown_name(elaboration: dict[str, Any], key: str) -> str:
    """A word of the dictionary as a person reads it: with its file when it is
    private to another file or its name alone is the root's. An instance is
    shown as its generic word is, and so is each type in it."""
    declared = {name: (kind, path) for file in declared_names(elaboration) for name, kind, path in file}

    def one(name: str, kinds: tuple[str, ...]) -> str:
        kind, path = declared.get(name, ("", ""))
        if kind not in kinds or (dictionary_name(elaboration, written_name(name)) or ("",))[0] == name:
            return written_name(name)
        return f"{written_name(name)}@{path}"

    word, bracket, types = key.partition("[")
    return one(word, ("word", "generic")) + bracket + re.sub(
        r"[A-Za-z][A-Za-z0-9?!.-]*", lambda name: one(name.group(), ("record", "variant")), types)


def declared_types(elaboration: dict[str, Any]) -> dict[str, Any]:
    """The declarations of a program's types, as the member the compile and the
    reference request each have for them: none for a program without any."""
    return {"types": elaboration["types"]} if "types" in elaboration else {}


def run_typing(elaboration: dict[str, Any], entry: str) -> dict[str, Any]:
    """The member `typing` of a reference request: the word that runs and the
    declared type of every word. By it the runner types the program and the
    starting stack before it runs (`Firth.ReferenceRun.startOf`)."""
    return {"entry": entry, "word_types": elaboration["erased_word_types"]}


def firth_type(item: dict[str, Any]) -> str:
    """An erased boundary item as a stack effect writes its type."""
    if item.get("kind") == "base" and isinstance(item.get("name"), str):
        usage = item.get("usage")
        data_type = parse_key_type(item["name"])
        return written_name(item["name"] if data_type is None else source_type(data_type)) + ("" if usage == "many" else f"^{usage}")
    return "a quotation" if item.get("kind") == "quotation" else json.dumps(item, sort_keys=True)


def validate_initial_stack(elaboration: dict[str, Any], entry: str,
                           stack: list[dict[str, Any]]) -> None:
    """Check external inputs against the selected word's erased boundary."""
    types = [item for item in elaboration["erased_word_types"] if item.get("word") == entry]
    if len(types) != 1:
        fail(f"entry {written_name(entry)}: missing or ambiguous checked type")
    boundary = types[0]["type"]["input"]
    items = boundary["items"]
    if len(stack) < len(items) or (boundary["row"] is None and len(stack) != len(items)):
        fail(f"entry {written_name(entry)}: initial stack does not match its declared input count")
    suffix = stack[len(stack) - len(items):] if items else []
    for expected, value in zip(items, suffix):
        literal = value["literal"]
        given = literal_data_type(literal)
        # The entry's own type decides what an array with no item holds.
        declared = parse_key_type(expected.get("name")) if expected.get("usage") == "many" else None
        read = read_plain(literal.get("value"), declared)["literal"]
        if declared is None or literal_data_type(read) != declared:
            fail(f"entry {written_name(entry)}: initial stack type mismatch; the input is declared as "
                 f"`{firth_type(expected)}`, but the case gives `{source_type(given)}`")
        value["literal"] = read


def _canonical(value: Any) -> str:
    """Type-exact text of a JSON value, so `False` never equals `0`."""
    return json.dumps(value, sort_keys=True, separators=(",", ":"))


def compare_target_semantics(vm: dict[str, Any], semantics: dict[str, Any], name: str) -> None:
    """Require the VM and the Lean target semantics to agree exactly.

    `semantics` is the `firthTargetRun` response to the request the VM ran.
    Compared, in this order, with the first difference named: the status, the
    stack (bottom to top, value by value), the cost the VM reports (`steps`,
    `total`, `kernel`), the word-entry charge the VM's report implies
    (`total - steps`, since every charge is one unit) and the trap code and
    subcode. The VM's response has no primitive count, so that field of the
    semantics' split is checked only against its own total. A semantics run
    that ended `unsupported` never agrees: the semantics gave the program no
    meaning, which is a gap to report rather than a pass.
    """
    label = f"{name} target semantics"
    if semantics.get("status") == "unsupported":
        fail(f"{label}: unsupported by the Lean semantics (trap {semantics.get('trap')!r}); "
             f"the VM reported status {vm.get('status')!r}, so there is no agreement to check")
    if semantics.get("status") not in ("success", "trap"):
        fail(f"{label}: status {semantics.get('status')!r} is neither success nor trap")
    if vm.get("trap") == "fuel-exhausted" or semantics.get("trap") == "fuel-exhausted":
        # `[comparison] fuel_exhaustion = "bounded-fuel-inconclusive"`, as in
        # `compare`: an exhausted run says nothing, so it never agrees.
        fail(f"{label}: a run exhausted its fuel (VM trap {vm.get('trap')!r}, "
             f"Lean trap {semantics.get('trap')!r}), so the comparison is inconclusive")
    if vm.get("status") != semantics.get("status"):
        fail(f"{label}: status differs: VM {vm.get('status')!r}, Lean {semantics.get('status')!r}")
    vm_stack, lean_stack = vm.get("stack"), semantics.get("stack")
    if not isinstance(vm_stack, list) or not isinstance(lean_stack, list):
        fail(f"{label}: stack is not an array on both sides")
    for index in range(max(len(vm_stack), len(lean_stack))):
        left = _canonical(vm_stack[index]) if index < len(vm_stack) else "<absent>"
        right = _canonical(lean_stack[index]) if index < len(lean_stack) else "<absent>"
        if left != right:
            fail(f"{label}: stack[{index}] (bottom is 0) differs: VM {left}, Lean {right}")
    vm_cost, lean_cost = vm.get("cost"), semantics.get("cost")
    if not isinstance(vm_cost, dict) or not isinstance(lean_cost, dict):
        fail(f"{label}: cost is not an object on both sides")
    for key in ("steps", "total", "kernel"):
        left, right = vm_cost.get(key), lean_cost.get(key)
        if type(left) is not int or type(right) is not int:
            fail(f"{label}: cost.{key} is not an integer on both sides: VM {left!r}, Lean {right!r}")
        if left != right:
            fail(f"{label}: cost.{key} differs: VM {left}, Lean {right}")
    if lean_cost.get("instructions") != lean_cost["steps"]:
        fail(f"{label}: Lean cost.instructions {lean_cost.get('instructions')!r} "
             f"is not its cost.steps {lean_cost['steps']}")
    if vm_cost["total"] - vm_cost["steps"] != lean_cost.get("word_entries"):
        fail(f"{label}: cost.word_entries differs: VM implies "
             f"{vm_cost['total'] - vm_cost['steps']}, Lean {lean_cost.get('word_entries')!r}")
    primitives = lean_cost.get("primitives")
    if type(primitives) is not int or not 0 <= primitives <= lean_cost["steps"]:
        fail(f"{label}: Lean cost.primitives {lean_cost.get('primitives')!r} is not within its steps")
    for key in ("trap", "trap_subcode"):
        if key not in vm or key not in semantics:
            fail(f"{label}: {key} is missing: VM {'has' if key in vm else 'lacks'} it, "
                 f"Lean {'has' if key in semantics else 'lacks'} it")
        if vm.get(key) != semantics.get(key) or type(vm.get(key)) is not type(semantics.get(key)):
            fail(f"{label}: {key} differs: VM {vm.get(key)!r}, Lean {semantics.get(key)!r}")


# What the path of a standard library file starts with, wherever the library is
# (dec.standard-library-imports).
LIBRARY_PREFIX = "std:"


def load_sources(name: str, source: Path, root: Path, workspace: Path,
                 stdlib: Path | None = None) -> dict[str, Any]:
    """The program's root file and every file it imports, read by `firthSources`.

    `root` is the source root: imports are resolved relative to each file and
    may not leave it (dec.multi-file-imports), but for `std:` names, which are
    in the standard library at `stdlib`, by default the one of the checkout the
    adapters are in. Returns the source part of an elaborate request:
    `source_path` (relative to `root`, or the `std:` path of a file of the
    library), `source_text` and `files`, the imported files in load order, with
    `library` when an import error needs it.
    """
    root, source = root.resolve(), source.resolve()
    try:
        relative = source.relative_to(root).as_posix()
    except ValueError:
        fail(f"{name}: {source} is not inside the source root {root}")
    response = adapter([str(LEAN_BIN / "firthSources")],
                       {"request_id": name, "source_root": str(root), "source_path": relative,
                        **({"library_root": str(stdlib.resolve())} if stdlib else {})},
                       workspace, f"{name} sources")
    expect_status(response, "success", f"{name} sources")
    files = response.get("files")
    path = response.get("source_path")
    if (path != relative and not str(path).startswith(LIBRARY_PREFIX)) or not isinstance(response.get("source_text"), str) \
            or not isinstance(files, list) or not all(
                isinstance(file, dict) and set(file) == {"source_path", "source_text"}
                and all(isinstance(value, str) for value in file.values()) for file in files):
        fail(f"{name} sources: malformed response")
    loaded = {"source_path": path, "source_text": response["source_text"], "files": files}
    if "library" in response:
        loaded["library"] = response["library"]
    return loaded


def source_envelope(loaded: dict[str, Any]) -> dict[str, Any]:
    """The source members of a request for what `load_sources` returned.
    `library` is the elaborator's alone: a program it is there for is refused."""
    envelope = {"source_path": loaded["source_path"], "source_text": loaded["source_text"]}
    if loaded["files"]:
        envelope["files"] = loaded["files"]
    return envelope


def rebuild(entry: dict[str, Any], workspace: Path, *,
            stack: list[Any] | None = None, fuel: int = FUEL,
            expected_trap: str | None = None) -> dict[str, Any]:
    """Rebuilds one application in a workspace holding only its source files.

    The source is `entry["source"]`; the files it imports are read from
    `entry["source_root"]`, by default the source's directory, and from the
    standard library, `entry["stdlib"]` when given (see `load_sources`). With
    `expected_trap`, both hosts must stop with that trap (see `compare`).
    """
    name = entry["name"]
    if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", name):
        fail("application: unsafe scratch directory name")
    if type(fuel) is not int or not 0 <= fuel <= MAX_FUEL:
        fail(f"fuel: expected an integer from 0 to {MAX_FUEL}")
    initial_stack = initial_values([] if stack is None else stack)
    entry_word = entry.get("entry", name)
    scratch = workspace / name
    scratch.mkdir()
    source = Path(entry["source"])
    loaded = load_sources(name, source, Path(entry.get("source_root") or source.parent), workspace,
                          Path(entry["stdlib"]) if entry.get("stdlib") else None)
    files = loaded["files"]
    # A source directly in its root keeps the name its entry gives it; one
    # below it is named by its path under the root, which its imports resolve
    # against, whether or not any imported file was found, and a file of the
    # standard library by its `std:` path.
    nested = files or "/" in loaded["source_path"] or loaded["source_path"].startswith(LIBRARY_PREFIX)
    source_name = loaded["source_path"] if nested else Path(entry["source_path"]).name
    source_text = loaded["source_text"]
    written = [source_name] + [file["source_path"] for file in files]
    for path, text in zip(written, [source_text] + [file["source_text"] for file in files], strict=True):
        (scratch / path).parent.mkdir(parents=True, exist_ok=True)
        (scratch / path).write_text(text, encoding="utf-8")
    held = sorted(item.relative_to(scratch).as_posix() for item in scratch.rglob("*") if item.is_file())
    if held != sorted(written):
        fail(f"{name}: the scratch workspace holds more than the application's source files")

    envelope = source_envelope({**loaded, "source_path": source_name})
    elaboration = adapter(
        [str(LEAN_BIN / "firthElaborate")],
        {
            "request_id": name,
            **envelope,
            **({"library": loaded["library"]} if "library" in loaded else {}),
            "language_version": LANGUAGE_VERSION,
            "gamma_version": GAMMA_VERSION,
        },
        scratch,
        f"{name} elaborate",
    )
    expect_status(elaboration, "success", f"{name} elaborate")
    written_entry = entry_word
    entry_word = dictionary_entry(elaboration, str(entry_word))
    for key in ("checked_words", "erased_word_types", "kernel_programs"):
        if not isinstance(elaboration.get(key), list) or not elaboration[key]:
            fail(f"{name} elaborate: {key} is empty")

    dictionary = checked_dictionary(elaboration)
    if entry_word not in dictionary:
        fail(f"entry: unknown checked word {entry_word!r}")
    validate_initial_stack(elaboration, entry_word, initial_stack)

    target_program = adapter(
        [str(LEAN_BIN / "firthCompile")],
        {
            "request_id": name,
            "entry": entry_word,
            "checked_words": elaboration["checked_words"],
            "erased_word_types": elaboration["erased_word_types"],
            **declared_types(elaboration),
            "gamma_version": GAMMA_VERSION,
            "target_version": TARGET_VERSION,
            "source": {**envelope, "language_version": LANGUAGE_VERSION},
        },
        scratch,
        f"{name} compile",
    )
    expect_status(target_program, "success", f"{name} compile")

    # The reference runs first: it types the starting stack by the kernel's rules,
    # and when it refuses the request nothing else runs. Any other failure of it, such
    # as an answer too large to give, waits until the VM is judged, whose own fault
    # says more.
    reference_request = {
        "request_id": name,
        "checked_kernel": {
            **dictionary[entry_word],
            "gamma_version": GAMMA_VERSION,
        },
        "initial_stack": initial_stack,
        "dictionary": dictionary,
        "typing": run_typing(elaboration, entry_word),
        **declared_types(elaboration),
        "gamma_version": GAMMA_VERSION,
        "fuel": fuel,
    }
    reference: dict[str, Any] | GateError
    try:
        reference = adapter([str(LEAN_BIN / "firthReferenceRun")], reference_request, scratch,
                            f"{name} reference-run")
    except Refusal:
        raise
    except GateError as error:
        reference = error

    vm_request = {
        "request_id": name,
        "target_program": target_program["target_program"],
        "initial_stack": initial_stack,
        "image": {
            "image_version": 1,
            "gamma_version": TARGET_GAMMA_VERSION,
        },
        "gamma_version": GAMMA_VERSION,
        "fuel": fuel,
    }
    vm = adapter(
        [str(VM_BINARY), "vm-run"],
        vm_request,
        scratch,
        f"{name} vm-run",
    )
    run_status = "success" if expected_trap is None else "trap"
    expect_status(vm, run_status, f"{name} vm-run")

    semantics = adapter(
        [str(LEAN_BIN / "firthTargetRun")],
        vm_request,
        scratch,
        f"{name} target-run",
    )
    compare_target_semantics(vm, semantics, name)

    if isinstance(reference, GateError):
        raise reference
    expect_status(reference, run_status, f"{name} reference-run")

    trace_comparison = compare(reference, vm, name, fuel, expected_trap=expected_trap)
    return {
        "name": name,
        "entry": written_entry,
        "target_entry": target_program["target_program"]["entry"],
        "words": len(target_program["target_program"]["words"]),
        "image": [{"name": word["name"], "body_digest": word["body_digest"]}
                  for word in target_program["target_program"]["words"]],
        "types": target_program["target_program"].get("types", []),
        "stack": vm["stack"],
        "cost": vm["cost"]["total"],
        "kernel_cost": vm["cost"]["kernel"],
        "closure_atoms": sum(closure_atoms(word["program"]) for word in dictionary.values()),
        "fuel": fuel,
        "trap": vm["trap"],
        "trace_comparison": trace_comparison,
    }


def main() -> int:
    try:
        data = load_manifest()
        verify_contract(data)
        entries = verify_provenance(data)
        build_toolchain()
        with tempfile.TemporaryDirectory(prefix="firth-mvp-gate-") as directory:
            workspace = Path(directory)
            results = [rebuild(entry, workspace) for entry in entries]
        print(
            json.dumps(
                {
                    "status": "ok",
                    "applications": results,
                    "fuel": FUEL,
                    "manifest": "tools/loop/mvp_agent_manifest.toml",
                },
                sort_keys=True,
                separators=(",", ":"),
            )
        )
        return 0
    except (GateError, OSError, UnicodeError) as error:
        print(
            json.dumps({"status": "error", "error": str(error)}, sort_keys=True),
            file=sys.stderr,
        )
        return 1


if __name__ == "__main__":
    os.environ.setdefault("LC_ALL", "C")
    raise SystemExit(main())
