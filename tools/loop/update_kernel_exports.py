#!/usr/bin/env python3
"""Regenerate the Lean exports of Firth sources' erased kernel programs.

Every source listed in `src/exports/manifest.json` is exported by
`lake exe firthExportLean` to `src/exports/<Module path>.lean`, a Lean module
defining the types the source declares and each word's kernel program next to
its image `body_digest` (see `src/compiler/Firth/ExportLean.lean`). `src/exports/All.lean` imports them all
and lists them for `FirthExportsTest`, which lowers every exported body again
and fails unless it hashes to the recorded digest. An entry's optional
`instances` names instances of its generic words to export besides those it
uses itself, as in `map[Int,Bool]` (`dec.generic-words`).

Usage: python3 tools/loop/update_kernel_exports.py [--check]

Run from the repository root after `lake build`. `--check` regenerates in
memory and exits non-zero if any checked-in file differs, is missing, or is an
export no manifest entry produces. It also re-exports a copy of one source
with a planted edit and fails unless that word's exported body changes, and a
copy of another with two fields of one type exchanged, which must change the
exported types and no word, so the check is shown to see both changes. Last, it
has Lean compile one export as it is, which must pass, and with the `entry`
lemma of one word stating the body of another, which must be refused there.
"""
from __future__ import annotations

import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EXPORTS = ROOT / "src" / "exports"
MANIFEST = EXPORTS / "manifest.json"
EXPORTER = ROOT / ".lake" / "build" / "bin" / "firthExportLean"
# The planted edit: `abs` compares with 1 instead of 0.
PLANT_SOURCE = "examples/programs/signed.firth"
PLANT_MODULE = "Programs.Signed"
PLANT_WORD = "abs"
PLANT_EDIT = ("{ n 0 prim < ", "{ n 1 prim < ")
# The planted edit to a declaration: two fields of one type change places.
PLANT_TYPES_SOURCE = "src/prooftests/pairs.firth"
PLANT_TYPES_EDIT = ("{ price:Int count:Int }", "{ count:Int price:Int }")
PLANT_TYPES_WORD = "item"
# The planted lemma: the entry of `abs` with the body of `diff`.
PLANT_ENTRY = ('dictionary "abs" = some { type := adapterWordType, body := «abs».body } :=',
               'dictionary "abs" = some { type := adapterWordType, body := «diff».body } :=')
# The export's own entry of `diff`: without that word the planted lemma would be
# refused for a name that does not exist, which shows nothing.
PLANT_ENTRY_OTHER = 'dictionary "diff" = some { type := adapterWordType, body := «diff».body } :='
MODULE = re.compile(r"^[A-Z][A-Za-z0-9_]*(\.[A-Z][A-Za-z0-9_]*)*$")


def load_manifest() -> list[tuple[str, str, list[str]]]:
    entries = json.loads(MANIFEST.read_text(encoding="utf-8"))
    rows: list[tuple[str, str, list[str]]] = []
    for entry in entries:
        if set(entry) - {"instances"} != {"source", "module"}:
            raise SystemExit(f"{MANIFEST}: each entry has source, module and at most instances")
        source, module = entry["source"], entry["module"]
        if not MODULE.match(module) or module == "All":
            raise SystemExit(f"{MANIFEST}: invalid module name {module!r}")
        if not (ROOT / source).is_file():
            raise SystemExit(f"{MANIFEST}: missing source {source}")
        instances = entry.get("instances", [])
        if not isinstance(instances, list) or not all(isinstance(name, str) for name in instances):
            raise SystemExit(f"{MANIFEST}: the instances of {module} are not a list of names")
        rows.append((source, module, instances))
    modules = [module for _, module, _ in rows]
    if len(set(modules)) != len(modules):
        raise SystemExit(f"{MANIFEST}: duplicate module name")
    return rows


def module_path(module: str) -> Path:
    return EXPORTS.joinpath(*module.split(".")).with_suffix(".lean")


def export(source: str, module: str, instances: list[str] = []) -> str:
    result = subprocess.run([str(EXPORTER), source, module, *instances], cwd=ROOT,
                            capture_output=True, text=True, check=False)
    if result.returncode != 0:
        raise SystemExit(f"firthExportLean failed for {source}:\n{result.stderr}")
    return result.stdout


def word_block(text: str, word: str) -> str:
    """The exported definitions of one word: its namespace up to its digest."""
    match = re.search(rf"namespace «{re.escape(word)}»\n(.*?)\ndef bodyDigest[^\n]*\n",
                      text, re.S)
    if match is None:
        raise SystemExit(f"no exported word {word}")
    return match.group(0)


def types_block(text: str) -> str:
    """The exported declarations, up to the registry they give."""
    match = re.search(r"\ndef types : Decls := (.*?)\n\n", text, re.S)
    if match is None:
        raise SystemExit("no exported types")
    return match.group(1)


def export_edited(source: str, module: str, edit: tuple[str, str],
                  instances: list[str] = []) -> str:
    """The export of a copy of `source` with `edit` applied."""
    original = (ROOT / source).read_text(encoding="utf-8")
    old, new = edit
    if original.count(old) != 1:
        raise SystemExit(f"planted edit {old!r} does not occur once in {source}")
    with tempfile.TemporaryDirectory() as scratch:
        planted = Path(scratch) / Path(source).name
        planted.write_text(original.replace(old, new), encoding="utf-8")
        return export(str(planted), module, instances)


def planted_types_edit_detected() -> bool:
    """Whether exchanging two fields of one type changes the exported types.
    The body and digest of PLANT_TYPES_WORD must not change, or the plant would
    show nothing that a digest does not."""
    edited = export_edited(PLANT_TYPES_SOURCE, "Planted", PLANT_TYPES_EDIT)
    unedited = export(PLANT_TYPES_SOURCE, "Planted")
    return (types_block(edited) != types_block(unedited)
            and word_block(edited, PLANT_TYPES_WORD) == word_block(unedited, PLANT_TYPES_WORD))


def planted_edit_detected() -> bool:
    """Export a copy of PLANT_SOURCE with PLANT_EDIT applied, and report
    whether PLANT_WORD's body and digest differ from the unedited export."""
    edited = export_edited(PLANT_SOURCE, PLANT_MODULE, PLANT_EDIT)
    unedited = export(PLANT_SOURCE, PLANT_MODULE)
    return word_block(edited, PLANT_WORD) != word_block(unedited, PLANT_WORD)


def compile_export(text: str) -> subprocess.CompletedProcess[str]:
    with tempfile.TemporaryDirectory() as scratch:
        path = Path(scratch) / "Planted.lean"
        path.write_text(text, encoding="utf-8")
        return subprocess.run(["lake", "env", "lean", str(path)], cwd=ROOT,
                              capture_output=True, text=True, check=False)


def planted_entry_refused(text: str) -> str | None:
    """Compile the export `text` of PLANT_MODULE with PLANT_ENTRY applied. Lean
    must refuse that lemma and nothing else, and accept `text` itself. Returns
    what went wrong, or None."""
    old, new = PLANT_ENTRY
    for lemma in (old, PLANT_ENTRY_OTHER):
        if text.count(lemma) != 1:
            return f"the lemma {lemma!r} does not occur once in {PLANT_MODULE}"
    unedited = compile_export(text)
    if unedited.returncode != 0:
        return f"Lean refused the export of {PLANT_MODULE}:\n{unedited.stdout}{unedited.stderr}"
    planted = compile_export(text.replace(old, new))
    lines = {int(line) for line in re.findall(r"Planted\.lean:(\d+):\d+: error", planted.stdout)}
    # The lemma's name is on the line before `old`; its proof is on that of `old`.
    at = text[:text.index(old)].count("\n") + 1
    if planted.returncode == 0 or not lines or not lines <= {at - 1, at}:
        return (f"Lean did not refuse an entry of {PLANT_WORD} with another word's body, "
                f"and that alone:\n{planted.stdout}{planted.stderr}")
    return None


def aggregate(pairs: list[tuple[str, str]]) -> str:
    imports = "\n".join(f"import exports.{module}" for _, module in pairs)
    rows = ",\n".join(
        f'  ({json.dumps(module)}, {json.dumps(source)}, Firth.Exports.{module}.types, Firth.Exports.{module}.words)'
        for source, module in pairs)
    return f"""{imports}

/-!
Generated by `python3 tools/loop/update_kernel_exports.py` from
`src/exports/manifest.json`. Do not edit.
-/

namespace Firth.Exports

/-- Every exported source: its module, its source path, the types it declares,
and its words (name, kernel program, body digest, erased type) in declaration
order. -/
def all : List (String × String × Firth.Interpreter.Decls ×
    List (String × Firth.Interpreter.Program × String × String)) := [
{rows}]

end Firth.Exports
"""


def main() -> int:
    check = "--check" in sys.argv[1:]
    if not EXPORTER.is_file():
        print(f"missing {EXPORTER} (run `lake build` first)", file=sys.stderr)
        return 2
    entries = load_manifest()
    pairs = [(source, module) for source, module, _ in entries]
    wanted: dict[Path, str] = {module_path(module): export(source, module, instances)
                               for source, module, instances in entries}
    wanted[EXPORTS / "All.lean"] = aggregate(pairs)
    present = {path for path in EXPORTS.rglob("*.lean")}

    drift = sorted(str(path.relative_to(ROOT)) for path, text in wanted.items()
                   if not path.is_file() or path.read_text(encoding="utf-8") != text)
    stray = sorted(str(path.relative_to(ROOT)) for path in present - set(wanted))
    if check:
        for path in drift:
            print(f"stale kernel export: {path}", file=sys.stderr)
        for path in stray:
            print(f"kernel export with no manifest entry: {path}", file=sys.stderr)
        if drift or stray:
            print("run `python3 tools/loop/update_kernel_exports.py`", file=sys.stderr)
            return 1
        if not planted_edit_detected():
            print(f"a planted edit to {PLANT_SOURCE} did not change the export of "
                  f"{PLANT_WORD}", file=sys.stderr)
            return 1
        if not planted_types_edit_detected():
            print(f"exchanging two fields in {PLANT_TYPES_SOURCE} did not change its exported "
                  f"types alone", file=sys.stderr)
            return 1
        problem = planted_entry_refused(wanted[module_path(PLANT_MODULE)])
        if problem is not None:
            print(problem, file=sys.stderr)
            return 1
        print(f"kernel exports match their sources ({len(pairs)} modules)")
        return 0

    for path, text in wanted.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    for path in stray:
        (ROOT / path).unlink()
    print(f"wrote {len(pairs)} kernel exports and src/exports/All.lean")
    return 0


if __name__ == "__main__":
    sys.exit(main())
