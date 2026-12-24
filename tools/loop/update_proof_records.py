#!/usr/bin/env python3
"""Regenerate the proof records and the contract status of every exported word.

`lake env .lake/build/bin/firthProofRecords src/proofs/contracts.json` audits
each claimed contract (see `src/compiler/Firth/ProofRecords.lean`) and reports
every exported word as `contract_verified` or `type_checked`. This script
writes that report to `src/proofs/records.json`.

Before trusting the audit, it runs it on the fixtures in `src/prooftests/`:
every contract in `refused.json` must be refused for its expected reason, and
every contract in `accepted.json` must be accepted with exactly its expected
coverage, cost table, instance and types, and each with a target theorem with
exactly its expected target image. An audit that stopped refusing, or began to
overclaim coverage, fails here rather than admitting a proof.

It also plants three narrowed helpers, a definition, an inductive type and a
definition with a name that Lean gives to code in `Std`, in the preconditions of
the `abs` fixtures in `src/prooftests/Helper.lean` (the third is in `Boxed.lean`). For
each it rebuilds that module and requires `--status` to stop counting that
record written before the edit, although the printed precondition is
unchanged. The file is restored and rebuilt afterwards.

In the same way it exchanges two fields of one type in the source of the
`Fixtures.Pairs` export, exports it again and rebuilds the export and the proofs
about it. No body digest changes and every proof still holds, and `--status`
must stop counting the records (`dec.proofs-over-declared-types`).

It then reads the new report back with `firthProofRecords --status`, which
audits every record again and counts it only when the audit reproduces it
exactly. It plants one change at a time into each record of the report: a
stale cost table digest, a stale registry digest, a stale body digest, a stale
erased type, a stale statement digest, a stale Lean version, an edited
precondition, an edited property, an edited complete form, a stale digest of the
declared types, and a forged cover for a word the record does not cover. A record of a program that
declares types also gets two fields of one type exchanged in its list of them. The
stale body digest is planted on each covered word in turn, callees included.
A record that names a target theorem also gets a stale body digest on each
word of its target image in turn, and another entry name. Each planted record is
read back in a report of its own, so nothing else can make a word
contract_verified: no word may then be, the one a forged cover names included. A
contract is audited once in a run, and every planted record that names it is
compared with that one result. A contract whose target fields are
present but malformed must refuse the whole run.

Usage: python3 tools/loop/update_proof_records.py [--check]

Run from the repository root after `lake build`. `--check` exits non-zero if
the checked-in report differs, which includes a covered word whose body digest
or erased type changed, or if any contract is refused.
"""
from __future__ import annotations

import copy
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import update_kernel_exports as exports

ROOT = Path(__file__).resolve().parents[2]
AUDIT = ROOT / ".lake" / "build" / "bin" / "firthProofRecords"
CONTRACTS = ROOT / "src" / "proofs" / "contracts.json"
REPORT = ROOT / "src" / "proofs" / "records.json"

FIXTURES = ROOT / "src" / "prooftests"
REFUSED = "Firth.ProofTests.Refused"
UNFOLDED = "Firth.ProofTests.Unfolded"
ACCEPTED = "Firth.ProofTests.Accepted"
DECLARED = "Firth.ProofTests.Declared"
PAIRS_GAMMA = "Firth.Exports.Fixtures.Pairs.gamma"
NOT_THE_CONTRACT = "its statement is not"
NOT_THE_TARGET = "its target statement is not"
FORGED = "cannot be imported beside the interpreter, the exports and the modules before it:"
# Each refused fixture and the start of its expected reason. The four
# NOT_THE_CONTRACT probes from falseHypothesis on were all accepted, as
# covering sum-to, by the audit this replaced.
EXPECTED_REFUSALS = [(name, reason) for name, reason in {
    f"{REFUSED}.trustsCompiler": "rests on refused axioms [Lean.trustCompiler]",
    f"{REFUSED}.notATheorem": "not a theorem",
    f"{REFUSED}.unrelated": NOT_THE_CONTRACT,
    f"{REFUSED}.falseHypothesis": NOT_THE_CONTRACT,
    f"{REFUSED}.orTrue": NOT_THE_CONTRACT,
    f"{REFUSED}.registryOrTrue": NOT_THE_CONTRACT,
    f"{REFUSED}.vacuousPrecondition": NOT_THE_CONTRACT,
    f"{REFUSED}.uncheckedRegistry": f"{REFUSED}.uncheckedGamma is not the registry of Programs.SumTo",
    f"{REFUSED}.otherRegistry": f"{REFUSED}.renamedGamma is not the registry of Programs.Signed",
    f"{REFUSED}.foreignDictionary": NOT_THE_CONTRACT,
    f"{REFUSED}.hidden": f"{REFUSED}.hiddenContract does not reduce to the fields of a contract",
    f"{ACCEPTED}.absOnly": NOT_THE_CONTRACT,
    "Firth.ProofTests.Gone.anything": "the source of prooftests.Gone",
    # Target theorems (src/compiler/Firth/ContractTarget.lean), each named for a
    # contract the audit otherwise accepts, so the target alone refuses it.
    f"{REFUSED}.targetOrTrue": NOT_THE_TARGET,
    f"{REFUSED}.targetFalseHypothesis": NOT_THE_TARGET,
    f"{REFUSED}.targetOtherWord": NOT_THE_TARGET,
    # Accepted when Lean's elaborator was asked.
    f"{UNFOLDED}.seven": NOT_THE_CONTRACT,
    f"{UNFOLDED}.targetSeven": NOT_THE_TARGET,
    # Accepted with part of the precondition printed as `⋯`.
    f"{UNFOLDED}.deep": f"contract {UNFOLDED}.deepContract: a field is too deep to print whole",
    # Modules that declare an export's names themselves, one of them for a program
    # that declares types, or those of the program logic. All three were recorded.
    "Firth.ProofTests.ForgedExport.fib":
        f"prooftests.ForgedExport {FORGED} prooftests.ForgedExport declares Firth.Exports.Programs.Fib.",
    "Firth.ProofTests.ForgedTypes.item":
        f"prooftests.ForgedTypes {FORGED} prooftests.ForgedTypes declares Firth.Exports.Fixtures.Pairs.",
    "Firth.ProofTests.ForgedLogic.abs":
        f"prooftests.ForgedLogic {FORGED} prooftests.ForgedLogic declares Firth.Logic.WordContract.",
    # A program that declares types: every registry but its own, by name or in
    # the theorem, equal or not, and a target theorem over no types.
    f"{DECLARED}.item_contract": f"Firth.Logic.int64Gamma is not the registry of Fixtures.Pairs ({PAIRS_GAMMA})",
    f"{REFUSED}.otherExportsRegistryNamed":
        "Firth.Exports.Fixtures.PairsClient.gamma is not the registry of Fixtures.Pairs",
    f"{REFUSED}.otherExportsRegistry": NOT_THE_CONTRACT,
    f"{DECLARED}.exchangedFields": f"{DECLARED}.exchangedGamma is not the registry of Fixtures.Pairs",
    f"{DECLARED}.targetWithoutTypes": NOT_THE_TARGET,
    # The proof about first[Int], listed for first[Text], whose body is the same.
    f"{DECLARED}.first_contract": NOT_THE_CONTRACT,
}.items()] + [
    # The same proof, listed for the generic word itself.
    (f"{DECLARED}.first_contract", "Fixtures.Pairs exports no word first"),
]
# Each accepted fixture, the exact (module, word) pairs it must cover, and the
# cost table it must be bound to. sum-to calls sum-acc; abs calls nothing and
# its source's other words stay uncovered. The last two differ only in the
# cost table, so their digests must differ.
DEFAULT_COSTS = "Firth.Interpreter.defaultCosts"
HELPER = FIXTURES / "Helper.lean"
# Each planted helper edit: the file, the theorem whose record it must withdraw, the
# text it replaces and what it puts there. All narrow the precondition to
# x = 0 without changing the printed precondition or the contract's own
# definition. The second edits an inductive type, which has no value.
HELPER_EDITS = [
    (HELPER, "Firth.ProofTests.Helper.absAllowed",
     "InInt64 (0 - x) ∧ True", "InInt64 (0 - x) ∧ x = 0"),
    (HELPER, "Firth.ProofTests.Helper.absOk",
     "→ 0 = x * 0 → ProofTestHelpers.Ok x", "→ 0 = x → ProofTestHelpers.Ok x"),
    # A helper that Lean takes for one of Std's by its name.
    (FIXTURES / "Boxed.lean", "Firth.ProofTests.Helper.absBoxed", "∧ 1 = 1", "∧ 0 = x"),
]
EXPECTED_ACCEPTED = {
    f"{ACCEPTED}.sumTo": ([("Programs.SumTo", "sum-to"), ("Programs.SumTo", "sum-acc")],
                          DEFAULT_COSTS),
    f"{ACCEPTED}.absOnly": ([("Programs.Signed", "abs")], DEFAULT_COSTS),
    f"{ACCEPTED}.int64Diff": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
    f"{ACCEPTED}.int64DiffDoubled": ([("Programs.Signed", "diff")],
                                     f"{ACCEPTED}.doubledPrimitives"),
    "Firth.ProofTests.Helper.absAllowed": ([("Programs.Signed", "abs")], DEFAULT_COSTS),
    "Firth.ProofTests.Helper.absOk": ([("Programs.Signed", "abs")], DEFAULT_COSTS),
    "Firth.ProofTests.Helper.absBoxed": ([("Programs.Signed", "abs")], DEFAULT_COSTS),
    f"{DECLARED}.item_contract": ([("Fixtures.Pairs", "item")], DEFAULT_COSTS),
    f"{DECLARED}.first_contract": ([("Fixtures.Pairs", "first[Int]")], DEFAULT_COSTS),
    f"{ACCEPTED}.misleading": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
    f"{ACCEPTED}.inPlace": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
    f"{ACCEPTED}.bound": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
    f"{ACCEPTED}.unnamed": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
    f"{ACCEPTED}.quoted": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
    f"{ACCEPTED}.limited": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
    f"{UNFOLDED}.disguised": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
    f"{UNFOLDED}.dropped": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
    f"{UNFOLDED}.narrowed": ([("Programs.Signed", "diff")], DEFAULT_COSTS),
}
# What a record must say its contract's fields rest on, beyond Lean, the
# interpreter and the exports, what Lean made from a definition included; the
# other fixtures' must say nothing.
EXPECTED_DEFINITIONS = {
    f"{ACCEPTED}.sumTo": [f"Firth.Proofs.Programs.SumTo.triangle{made}"
                          for made in ("", "._f", ".match_1")],
    "Firth.ProofTests.Helper.absAllowed": ["ProofTestHelpers.Allowed"],
    "Firth.ProofTests.Helper.absOk": ["ProofTestHelpers.Ok"],
    "Firth.ProofTests.Helper.absBoxed": ["Std.DTreeMap.instRepr._boxed"],
    f"{ACCEPTED}.misleading": [f"{ACCEPTED}.alwaysLE"],
    f"{ACCEPTED}.quoted": ["«no overflow»"],
    f"{ACCEPTED}.limited": [f"{ACCEPTED}.Limit", f"{ACCEPTED}.Limit.below"],
    f"{UNFOLDED}.dropped": [f"{UNFOLDED}.Relation", f"{UNFOLDED}.equal"],
    f"{UNFOLDED}.narrowed": [f"{UNFOLDED}.Carrier", f"{UNFOLDED}.Hide", f"{UNFOLDED}.narrow"],
}
# What the complete text of a field must hold that Lean's printed form of it does
# not: the order it uses, an argument, or a proposition.
X, Y = "(Prod.fst.{0, 0} Int Int #0)", "(Prod.snd.{0, 0} Int Int #0)"
X_IS_ZERO = f"(Eq.{{(0+1)}} Int {X} (OfNat.ofNat.{{0}} Int 0 (instOfNat 0)))"
ALWAYS = "(LE.mk.{0} Int (fun (#2 : Int) => fun (#3 : Int) => True))"
EXPECTED_COMPLETE = [
    (f"{ACCEPTED}.misleading", "property",
     f"LE.le.{{0}} Int _private.prooftests.Accepted.0.{ACCEPTED}.alwaysLE {X} {Y}"),
    (f"{ACCEPTED}.inPlace", "property", f"LE.le.{{0}} Int {ALWAYS} {X} {Y}"),
    (f"{ACCEPTED}.bound", "pre", f"(Exists.{{0}} {X_IS_ZERO} (fun (#1 : "),
    (f"{ACCEPTED}.unnamed", "pre", X_IS_ZERO),
    (f"{ACCEPTED}.unnamed", "property", ALWAYS),
    (f"{ACCEPTED}.quoted", "property",
     'And (Eq.{(0+1)} String «"no overflow"» "x") (Eq.{(0+1)} String "no overflow" "no overflow")'),
    (f"{UNFOLDED}.dropped", "pre",
     f"({UNFOLDED}.equal {X} (OfNat.ofNat.{{0}} Int 7 (instOfNat 7)))"),
]
# The declarations of pairs.firth, as its records must state them; the records
# of the other fixtures must state that there are none.
PAIRS_TYPES = [{"name": "Item", "cases": [{"name": "pack", "fields": [
    {"name": "price", "type": "Int"}, {"name": "count", "type": "Int"}]}]}]
# The one accepted fixture about an instance of a generic word.
EXPECTED_INSTANCES = {
    f"{DECLARED}.first_contract": {"word": "first", "types": ["Int"], "usages": []},
}
# The accepted fixtures with a target theorem: the entry's target name and the
# (word, target name) of every word of its export, in declaration order.
EXPECTED_TARGETS = {
    f"{ACCEPTED}.sumTo": ("sum_hto", [("sum-to", "sum_hto"), ("sum-acc", "sum_hacc")]),
    f"{DECLARED}.item_contract": ("item", [("item", "item"),
                                            ("first[Int]", "first_x5bInt_x5d"),
                                            ("first[Text]", "first_x5bText_x5d")]),
}


def audit(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["lake", "env", str(AUDIT), *args], cwd=ROOT,
                          capture_output=True, text=True, check=False)


def fixture_status(report: str) -> subprocess.CompletedProcess[str]:
    with tempfile.TemporaryDirectory() as scratch:
        path = Path(scratch) / "accepted-records.json"
        path.write_text(report, encoding="utf-8")
        return audit("--fixtures", "--status", str(path))


def covering(words: list[dict], word: str, module: str = "Programs.Signed") -> list[str]:
    return next((entry.get("theorems", []) for entry in words
                 if entry["module"] == module and entry["word"] == word), [])


def lake_build(*modules: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["lake", "build", *modules], cwd=ROOT,
                          capture_output=True, text=True, check=False)


def check_helper_edit(report: str, path: Path, theorem: str, original_text: str,
                      planted_text: str) -> list[str]:
    """Plants one of the reviewer's probes on #138: narrows a helper behind a
    fixture's precondition, which leaves the proof, the printed precondition,
    the contract's definition and every body alone. `--status` on the report
    written before the edit must stop counting that record and keep the
    others. The file is restored and rebuilt whatever happens."""
    original = path.read_text(encoding="utf-8")
    if original.count(original_text) != 1:
        return [f"{path.relative_to(ROOT)} no longer contains {original_text!r} once"]
    before = fixture_status(report)
    if before.returncode != 0 or theorem not in covering(json.loads(before.stdout)["words"], "abs"):
        return [f"--status does not count {theorem} before the edit:\n{before.stderr}"]
    try:
        path.write_text(original.replace(original_text, planted_text), encoding="utf-8")
        built = lake_build("prooftests.Helper")
        if built.returncode != 0:
            return [f"the planted edit for {theorem} did not build:\n{built.stdout}{built.stderr}"]
        after = fixture_status(report)
    finally:
        path.write_text(original, encoding="utf-8")
        lake_build("prooftests.Helper")
    if after.returncode != 0:
        return [f"--status failed after the planted edit for {theorem}:\n{after.stderr}"]
    remaining = set(covering(json.loads(after.stdout)["words"], "abs"))
    expected = set(covering(json.loads(before.stdout)["words"], "abs")) - {theorem}
    if remaining != expected:
        return [f"a narrowed helper left {sorted(remaining - expected)} counted for abs"
                f" or withdrew {sorted(expected - remaining)}"]
    return []


def check_declaration_edit(report: str) -> list[str]:
    """Exchanges two fields of one type in the source of the `Fixtures.Pairs`
    export. The bodies, their digests and the proofs stay as they were, but
    `item` now takes the count first, so both records about the export must be
    withdrawn: the reason a record holds the declarations. The export is
    restored and rebuilt whatever happens."""
    module, source = "Fixtures.Pairs", exports.PLANT_TYPES_SOURCE
    path = exports.module_path(module)
    counted = {"item": [f"{DECLARED}.item_contract"], "first[Int]": [f"{DECLARED}.first_contract"]}

    def counts(result: subprocess.CompletedProcess[str]) -> dict[str, list[str]] | None:
        if result.returncode != 0:
            return None
        words = json.loads(result.stdout)["words"]
        return {word: covering(words, word, module) for word in counted}

    before = fixture_status(report)
    if counts(before) != counted:
        return [f"--status does not count the records of {module} before the edit:\n{before.stderr}"]
    original = path.read_text(encoding="utf-8")
    instances = next(found for _, name, found in exports.load_manifest() if name == module)
    edited = exports.export_edited(source, module, exports.PLANT_TYPES_EDIT, instances)
    digests = [re.findall(r"^def bodyDigest .*$", text, re.M) for text in (original, edited)]
    if digests[0] != digests[1] or not digests[0]:
        return [f"exchanging two fields in {source} changed a body digest"]
    try:
        path.write_text(edited, encoding="utf-8")
        built = lake_build("prooftests.Declared")
        if built.returncode != 0:
            return [f"the exchanged fields did not build:\n{built.stdout}{built.stderr}"]
        after = fixture_status(report)
    finally:
        path.write_text(original, encoding="utf-8")
        lake_build("prooftests.Declared")
    if counts(after) != {word: [] for word in counted}:
        return [f"exchanged fields left records counted: {counts(after)}\n{after.stderr}"]
    return []


def check_malformed_targets() -> list[str]:
    """A contract whose target fields are present but malformed must refuse
    the run, never be read as a contract without a target."""
    problems: list[str] = []
    base = json.loads((FIXTURES / "accepted.json").read_text(encoding="utf-8"))[0]
    for theorem, module in ((5, "prooftests.Accepted"),
                            (5, 6),
                            ("Firth.ProofTests.Accepted.sumToTarget", None),
                            ("Firth.ProofTests.Accepted.sumToTarget", ["prooftests.Accepted"])):
        contract = {**base, "target_theorem": theorem}
        if module is None:
            contract.pop("target_module", None)
        else:
            contract["target_module"] = module
        with tempfile.TemporaryDirectory() as scratch:
            path = Path(scratch) / "malformed.json"
            path.write_text(json.dumps([contract]), encoding="utf-8")
            result = audit("--fixtures", str(path))
        if result.returncode != 1 or "target" not in result.stderr:
            problems.append(f"malformed target fields {theorem!r}, {module!r} were not refused: "
                            f"exit {result.returncode}, {result.stderr.strip()}")
    return problems


def check_fixtures() -> list[str]:
    problems: list[str] = []
    result = audit("--fixtures", str(FIXTURES / "refused.json"))
    if result.returncode != 1:
        problems.append(f"refusal fixtures: audit exited {result.returncode}, expected 1")
    refusals = [line for line in result.stderr.splitlines() if line.startswith("refused: ")]
    for name, reason in EXPECTED_REFUSALS:
        if not any(line.startswith(f"refused: {name}: {reason}") for line in refusals):
            problems.append(f"the audit did not refuse {name} ({reason}): {refusals}")
    if len(refusals) != len(EXPECTED_REFUSALS):
        problems.append(f"expected {len(EXPECTED_REFUSALS)} refusals, got {refusals}")

    result = audit("--fixtures", str(FIXTURES / "accepted.json"))
    if result.returncode != 0:
        problems.append(f"accepted fixtures were refused:\n{result.stderr}")
        return problems
    records = {record["theorem"]: record for record in json.loads(result.stdout)["records"]}
    if set(records) != set(EXPECTED_ACCEPTED):
        problems.append(f"accepted {sorted(records)}, expected {sorted(EXPECTED_ACCEPTED)}")
        return problems
    digests: dict[str, str] = {}
    for name, (coverage, costs) in EXPECTED_ACCEPTED.items():
        covered = [(item["module"], item["word"]) for item in records[name]["covers"]]
        if covered != coverage:
            problems.append(f"{name} covers {covered}, expected exactly {coverage}")
        binding = records[name]["cost_binding"]
        if binding["name"] != costs:
            problems.append(f"{name} is bound to cost table {binding}, expected {costs}")
        digests[binding["name"]] = binding["digest"]
        statement = records[name]["statement"]
        if statement["definitions"] != EXPECTED_DEFINITIONS.get(name, []):
            problems.append(f"{name} rests on the definitions {statement['definitions']}, "
                            f"expected {EXPECTED_DEFINITIONS.get(name, [])}")
        types = PAIRS_TYPES if name.startswith(DECLARED) else []
        if records[name]["types"] != types:
            problems.append(f"{name} states the types {records[name]['types']}, expected {types}")
        if records[name].get("instance_of") != EXPECTED_INSTANCES.get(name):
            problems.append(f"{name} is of the instance {records[name].get('instance_of')}")
        target = records[name].get("target")
        if name in EXPECTED_TARGETS:
            entry, image = EXPECTED_TARGETS[name]
            found = None if target is None else (
                target["entry"], [(row["word"], row["target_word"]) for row in target["image"]])
            if found != (entry, image):
                problems.append(f"{name} names target {found}, expected {(entry, image)}")
            # The audit lowers each word and digests the code itself; the
            # export's digest comes from the compiler's own JSON, so the two
            # must agree word for word.
            exported = {item["word"]: item["body_digest"]
                        for item in json.loads(result.stdout)["words"]
                        if item["module"] == records[name]["export"]}
            for row in [] if target is None else target["image"]:
                if row["body_digest"] != exported.get(row["word"]):
                    problems.append(f"{name} target digest of {row['word']} is {row['body_digest']}, "
                                    f"the export's is {exported.get(row['word'])}")
        elif target is not None:
            problems.append(f"{name} names a target it does not claim")
    # Both take their precondition from the contract of `int64Diff`, `disguised`
    # through a definition that Lean's elaborator unfolds to something else.
    written = records[f"{ACCEPTED}.int64Diff"]["statement"]["pre"]
    for name in (f"{ACCEPTED}.misleading", f"{UNFOLDED}.disguised"):
        taken = records[name]["statement"]["pre"]
        if taken != written:
            problems.append(f"{name} prints its precondition as {taken}, not {written}")
    for name, field, wanted in EXPECTED_COMPLETE:
        statement = records[name]["statement"]
        if wanted not in statement["complete"][field]:
            problems.append(f"{name} writes its {field} without {wanted}: {statement['complete'][field]}")
        if wanted in statement[field]:
            problems.append(f"Lean prints the {field} of {name} whole, so it tests nothing")
    # Lean shows the type of a bound variable only when asked to.
    printed = records[f"{ACCEPTED}.bound"]["statement"]["pre"]
    if "Eq (Prod.fst args) 0" not in printed:
        problems.append(f"{ACCEPTED}.bound prints its precondition without x = 0: {printed}")
    narrowed = records[f"{UNFOLDED}.narrowed"]["statement"]["pre"]
    if f"{UNFOLDED}.narrow " not in narrowed:
        problems.append(f"{UNFOLDED}.narrowed prints its precondition without narrow: {narrowed}")
    if len(set(digests.values())) != len(digests):
        problems.append(f"different cost tables share a digest: {digests}")
    problems += check_malformed_targets()
    for path, theorem, original_text, planted_text in HELPER_EDITS:
        problems += check_helper_edit(result.stdout, path, theorem, original_text, planted_text)
    problems += check_declaration_edit(result.stdout)
    return problems


def statuses(reports: list[str]) -> list[list[dict]] | str:
    """The words `--status` prints for each report, or why it failed. One run reads
    them all, since importing the proofs takes longer than auditing a record."""
    with tempfile.TemporaryDirectory() as scratch:
        paths = [Path(scratch) / f"records-{index}.json" for index in range(len(reports))]
        for path, report in zip(paths, reports):
            path.write_text(report, encoding="utf-8")
        result = audit("--status", *map(str, paths))
    if result.returncode != 0:
        return result.stderr
    found, rest, decoder = [], result.stdout.lstrip(), json.JSONDecoder()
    while rest:
        value, end = decoder.raw_decode(rest)
        found.append(value["words"])
        rest = rest[end:].lstrip()
    if len(found) != len(reports):
        return f"--status answered {len(found)} of {len(reports)} reports"
    return found


def verified_words(words: list[dict]) -> set[tuple[str, str]]:
    return {(word["module"], word["word"]) for word in words
            if word["status"] == "contract_verified"}


def exchange_fields(types: list[dict]) -> bool:
    """Exchanges the first two neighbouring fields of one type. False, with
    nothing changed, when no declaration has two."""
    for fields in (case["fields"] for decl in types for case in decl["cases"]):
        for index in range(len(fields) - 1):
            if fields[index]["type"] == fields[index + 1]["type"]:
                fields[index], fields[index + 1] = fields[index + 1], fields[index]
                return True
    return False


def plant(record: dict, change: str, words: list[dict], cover: int = 0) -> str | None:
    """Applies one planted change to a record, returning the word a forged
    cover adds, if any. `cover` picks which covered word a body digest or
    erased type change goes to."""
    if change == "cost table":
        record["cost_binding"]["digest"] = "0" * 64
    elif change == "registry":
        record["gamma_binding"]["digest"] = "0" * 64
    elif change == "body digest":
        record["covers"][cover]["body_digest"] = "0" * 64
    elif change == "erased type":
        record["covers"][cover]["erased_type"] += " "
    elif change == "toolchain":
        record["lean"] = "0.0.0"
    elif change == "statement digest":
        record["statement_digest"] = "0" * 64
    elif change == "precondition":
        record["statement"]["pre"] = "fun _ => True"
    elif change == "property":
        record["statement"]["property"] = "fun _ _ => 1 = 1"
    elif change == "complete form":
        record["statement"]["complete"]["pre"] += " "
    elif change == "types digest":
        record["types_digest"] = "0" * 64
    elif change == "field order":
        exchange_fields(record["types"])
    elif change == "target image":
        record["target"]["image"][cover]["body_digest"] = "0" * 64
    elif change == "target entry":
        record["target"]["entry"] = record["target"]["image"][-1]["target_word"] + "x"
    elif change == "forged cover":
        covered = {(item["module"], item["word"]) for item in record["covers"]}
        other = next(word for word in words if (word["module"], word["word"]) not in covered)
        record["covers"].append({key: other[key] for key in
                                 ("module", "source", "word", "body_digest", "erased_type")})
        return other["word"]
    return None


def check_staleness(report: str) -> list[str]:
    """Reads the report back with `--status`, which must reproduce its words.
    Then, for every record in turn, reads that record back alone, which must
    count its theorem for exactly the words it covers, and again with one planted
    change at a time, after which nothing may be contract_verified. A stale body digest is planted on
    each covered word separately, so a change to any callee (for example
    `allocate-one` under `allocate-batch`) must withdraw the whole record."""
    problems: list[str] = []
    parsed = json.loads(report)
    if not parsed["records"]:
        return ["no record, so staleness is untested"]
    exchanged = False
    # Each record alone or planted, what it is, and the words it may make
    # contract_verified: a record alone exactly those it covers, a planted one none.
    cases: list[tuple[dict, str, set[tuple[str, str]]]] = []
    for record in parsed["records"]:
        name = record["theorem"]
        cases.append((record, f"{name} alone",
                      {(item["module"], item["word"]) for item in record["covers"]}))
        plants = [(change, 0) for change in ("cost table", "registry", "erased type",
                                             "statement digest", "toolchain",
                                             "precondition", "property", "complete form",
                                             "types digest", "forged cover")]
        if exchange_fields(copy.deepcopy(record["types"])):
            plants += [("field order", 0)]
            exchanged = True
        plants += [("body digest", cover) for cover in range(len(record["covers"]))]
        if "target" in record:
            plants += [("target entry", 0)]
            plants += [("target image", row) for row in range(len(record["target"]["image"]))]
        for change, cover in plants:
            planted = copy.deepcopy(record)
            plant(planted, change, parsed["words"], cover)
            if planted == record:
                problems.append(f"the planted {change} left {name} as it was")
            label = f"{change} ({record['covers'][cover]['word']})" if change == "body digest" \
                else f"{change} ({record['target']['image'][cover]['word']})" \
                if change == "target image" else change
            cases.append((planted, f"a planted {label} in {name}", set()))
    found = statuses([report] + [json.dumps({"records": [case]}) for case, _, _ in cases])
    if isinstance(found, str):
        return problems + [f"--status failed:\n{found}"]
    if found[0] != parsed["words"]:
        problems.append("--status does not reproduce the report's words")
    for (_, label, expected), words in zip(cases, found[1:]):
        if verified_words(words) != expected:
            problems.append(f"{label} makes {sorted(verified_words(words))} contract_verified, "
                            f"expected {sorted(expected)}")
    if not exchanged:
        problems.append("no record has two neighbouring fields of one type, so their order is untested")
    return problems


def main() -> int:
    check = "--check" in sys.argv[1:]
    if not AUDIT.is_file():
        print(f"missing {AUDIT} (run `lake build` first)", file=sys.stderr)
        return 2
    problems = check_fixtures()
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        return 1
    result = audit(str(CONTRACTS))
    if result.returncode != 0:
        print(result.stderr, file=sys.stderr, end="")
        print("proof audit refused a contract; nothing is recorded", file=sys.stderr)
        return 1
    report = result.stdout
    problems = check_staleness(report)
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        return 1
    if check:
        current = REPORT.read_text(encoding="utf-8") if REPORT.is_file() else ""
        if current != report:
            print("stale proof records: run `python3 tools/loop/update_proof_records.py`",
                  file=sys.stderr)
            return 1
        verified = report.count('"status": "contract_verified"')
        print(f"proof records match; {verified} exported words are contract_verified")
        return 0
    REPORT.write_text(report, encoding="utf-8")
    print(f"wrote {REPORT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
