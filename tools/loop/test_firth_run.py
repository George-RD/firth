#!/usr/bin/env python3
"""Public saved-case runner regressions; no installed toolchains required."""
from __future__ import annotations

from contextlib import redirect_stderr, redirect_stdout
from copy import deepcopy
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import firth_run as runner
import mvp_agent_gate as gate


class SavedCaseTests(unittest.TestCase):
    def setUp(self) -> None:
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.source = self.root / "double.firth"
        self.source.write_text(": main ( n:Int -- result:Int ) dup prim +;\n", encoding="utf-8")
        self.path = self.root / "double.tests.json"
        self.case = {"name": "ordinary input", "entry": "main", "stack": [21], "expected_stack": [42]}
        self.suite = {"schema": "firth.tests.v1", "source": self.source.name,
                      "cases": [deepcopy(self.case)]}
        self.write()
        # The import loader is a Lean binary: answer for it with the source as
        # it is on disk and the files `self.imported` holds.
        self.imported: list[dict[str, str]] = []
        loader = patch.object(gate, "load_sources", side_effect=lambda name, source, root, workspace, stdlib=None: {
            "source_path": Path(source).relative_to(root).as_posix(),
            "source_text": Path(source).read_text(encoding="utf-8"), "files": list(self.imported)})
        loader.start()
        self.addCleanup(loader.stop)

    def write(self, suite: object | None = None) -> None:
        self.path.write_text(json.dumps(self.suite if suite is None else suite), encoding="utf-8")

    def invoke(self, *extra: str) -> tuple[int, dict | None, dict | None]:
        stdout, stderr = io.StringIO(), io.StringIO()
        with redirect_stdout(stdout), redirect_stderr(stderr):
            code = runner.main(["test", str(self.path), *extra])
        return (code, json.loads(stdout.getvalue()) if stdout.getvalue() else None,
                json.loads(stderr.getvalue()) if stderr.getvalue() else None)

    def refuse_before_build(self, message: str = "") -> None:
        with patch.object(gate, "build_toolchain", side_effect=AssertionError("must not build")):
            code, result, error = self.invoke()
        self.assertEqual(code, 1)
        self.assertIsNone(result)
        self.assertEqual(error["status"], "error")
        self.assertIn(message, error["error"])

    @staticmethod
    def observation(stack: list) -> dict:
        return {"stack": gate.initial_values(stack), "kernel_cost": 2, "cost": 3,
                "trace_comparison": gate.TRACE_AGREED}

    def test_suite_source_is_relative_to_manifest_not_current_directory(self) -> None:
        source, cases = runner.load_suite(self.path)
        self.assertEqual(source, self.source)
        self.assertEqual(cases, self.suite["cases"])

    def test_relative_parent_source_is_supported(self) -> None:
        directory = self.root / "tests"
        directory.mkdir()
        self.path = directory / self.path.name
        self.suite["source"] = "../double.firth"
        self.write()
        self.assertEqual(runner.load_suite(self.path)[0], self.source)

    def test_suite_requires_exact_root_fields(self) -> None:
        for value in (None, [], True, 1, {}, {**self.suite, "extra": 1}):
            with self.subTest(value=value):
                self.path.write_text(json.dumps(value), encoding="utf-8")
                self.refuse_before_build("expected exactly")
        for key in self.suite:
            value = deepcopy(self.suite)
            del value[key]
            self.write(value)
            self.refuse_before_build("expected exactly")

    def test_schema_version_is_not_coerced(self) -> None:
        for version in (None, 1, True, "firth.tests.v2", {}, []):
            with self.subTest(version=version):
                self.write({**self.suite, "schema": version})
                self.refuse_before_build("unsupported schema")

    def test_source_path_is_an_explicit_relative_file(self) -> None:
        for source in (None, True, 1, [], "", " ", "bad\0name", str(self.source), ".", "absent.firth"):
            with self.subTest(source=source):
                self.write({**self.suite, "source": source})
                self.refuse_before_build()

    def test_empty_or_non_array_cases_cannot_pass(self) -> None:
        for cases in ([], None, {}, "cases", True):
            with self.subTest(cases=cases):
                self.write({**self.suite, "cases": cases})
                self.refuse_before_build("expected 1 to 128 cases")

    def test_case_limit_boundary(self) -> None:
        cases = [{**self.case, "name": f"case {n}"} for n in range(runner.MAX_TEST_CASES)]
        self.write({**self.suite, "cases": cases})
        self.assertEqual(len(runner.load_suite(self.path)[1]), runner.MAX_TEST_CASES)
        self.write({**self.suite, "cases": cases + [{**self.case, "name": "too many"}]})
        self.refuse_before_build("expected 1 to 128 cases")

    def test_case_fields_are_required_and_exact(self) -> None:
        cases = [None, [], True, {}, {**self.case, "skip": True},
                 {**self.case, "expected_error": "anything"}]
        for key in self.case:
            case = dict(self.case)
            del case[key]
            cases.append(case)
        for case in cases:
            with self.subTest(case=case):
                self.write({**self.suite, "cases": [case]})
                self.refuse_before_build("expected exactly")

    def test_case_name_and_entry_must_be_nonempty_strings(self) -> None:
        for field in ("name", "entry"):
            for value in (None, True, [], 0, "", " \t"):
                with self.subTest(field=field, value=value):
                    self.write({**self.suite, "cases": [{**self.case, field: value}]})
                    self.refuse_before_build(f".{field}: expected a non-empty string")

    def test_duplicate_case_names_are_rejected(self) -> None:
        self.write({**self.suite, "cases": [self.case, dict(self.case)]})
        self.refuse_before_build("duplicate case name")

    def test_duplicate_json_fields_are_rejected_at_each_depth(self) -> None:
        for raw in ('{"schema": 1, "schema": 2}',
                    '{"cases": [{"entry":"one","entry":"two"}]}',
                    '{"cases": [{"name":"one","n\\u0061me":"two"}]}'):
            with self.subTest(raw=raw):
                self.path.write_text(raw, encoding="utf-8")
                self.refuse_before_build("duplicate JSON member")

    def test_nonfinite_and_malformed_json_are_rejected(self) -> None:
        for raw in ("NaN", "Infinity", "-Infinity", "{", "", "[] trailing"):
            with self.subTest(raw=raw):
                self.path.write_text(raw, encoding="utf-8")
                self.refuse_before_build()

    def test_invalid_utf8_is_structured_failure(self) -> None:
        self.path.write_bytes(b"\xff")
        self.refuse_before_build()

    def test_nested_json_is_bounded_without_traceback(self) -> None:
        self.path.write_text("[" * 10000 + "]" * 10000, encoding="utf-8")
        # The decoder may raise RecursionError or accept the depth; either way
        # the suite is refused before any build.
        self.refuse_before_build()

    def test_suite_byte_limit_boundary(self) -> None:
        raw = self.path.read_bytes()
        self.path.write_bytes(raw + b" " * (runner.MAX_SUITE_BYTES - len(raw)))
        runner.load_suite(self.path)
        with self.path.open("ab") as stream:
            stream.write(b" ")
        self.refuse_before_build("exceeds")

    def test_only_exact_portable_values_are_allowed_in_both_stacks(self) -> None:
        for field in ("stack", "expected_stack"):
            for value in (-2**63 - 1, 2**63, 1.0, 0.0, {}, [-2**63 - 1], [2**63], [1.0],
                          [1, True], [[1], [True]], ["1", 1], {"kind": "quotation", "body": []},
                          # A text is a string or a list of bytes from 0 to 255;
                          # a lone surrogate names no bytes.
                          "\ud800", {"bytes": [256]}, {"bytes": [-1]}, {"bytes": [True]},
                          {"bytes": [1.0]}, {"bytes": "68"}, {"bytes": [1], "extra": 1}):
                with self.subTest(field=field, value=value):
                    self.write({**self.suite, "cases": [{**self.case, field: [value]}]})
                    self.refuse_before_build(field)

    def test_sequences_are_arrays_of_one_element_type(self) -> None:
        for field in ("stack", "expected_stack"):
            for value in ([], [0, 2**63 - 1], [True, False], [[1], []], ["1"], [None]):
                with self.subTest(field=field, value=value):
                    self.write({**self.suite, "cases": [{**self.case, field: [value]}]})
                    runner.load_suite(self.path)

    def test_texts_are_strings_or_byte_lists(self) -> None:
        for field in ("stack", "expected_stack"):
            for value in ("", "h\u00e9llo", "\U0001F600", {"bytes": []}, {"bytes": [0, 255]}):
                with self.subTest(field=field, value=value):
                    self.write({**self.suite, "cases": [{**self.case, field: [value]}]})
                    runner.load_suite(self.path)

    def test_text_inputs_take_one_portable_form(self) -> None:
        # Written by hand: "hi" is the bytes 104 105, and 255 0 is not UTF-8.
        self.assertEqual(gate.initial_values(["hi", {"bytes": [104, 105]}, {"bytes": [255, 0]}]),
                         [{"kind": "literal", "literal": {"type": "text", "value": "hi"}},
                          {"kind": "literal", "literal": {"type": "text", "value": "hi"}},
                          {"kind": "literal", "literal": {"type": "text",
                                                          "value": {"bytes": [255, 0]}}}])

    def test_text_results_print_as_strings_or_byte_lists(self) -> None:
        def literal(value: object) -> dict:
            return {"kind": "literal", "literal": {"type": "text", "value": value}}
        for value, expected in (("h\u00e9llo", "h\u00e9llo"), ({"bytes": [255]}, {"bytes": [255]}),
                                ("", "")):
            with self.subTest(value=value):
                self.write({**self.suite, "cases": [{**self.case, "expected_stack": [expected]}]})
                observation = {**self.observation([]), "stack": [literal(value)]}
                with patch.object(gate, "build_toolchain"), \
                        patch.object(gate, "rebuild", return_value=observation):
                    code, result, _ = self.invoke()
                self.assertEqual(code, 0, result)
                self.assertEqual(result["cases"][0]["stack"], [expected])
        # A result in the wrong form, or of the wrong bytes, never passes:
        # bytes that are UTF-8 must be reported as the string they spell. An
        # expected text may be written in either form; it means its bytes.
        for value, expected in (({"bytes": [104, 105]}, "hi"), ("hi", "hj"), ({"bytes": [255]}, {"bytes": [254]}),
                                ({"bytes": [256]}, "x"), ("\ud800", "x")):
            with self.subTest(value=value, expected=expected):
                self.write({**self.suite, "cases": [{**self.case, "expected_stack": [expected]}]})
                observation = {**self.observation([]), "stack": [literal(value)]}
                with patch.object(gate, "build_toolchain"), \
                        patch.object(gate, "rebuild", return_value=observation):
                    code, result, _ = self.invoke()
                self.assertEqual(code, 1)
                self.assertEqual(result["cases"][0]["status"], "failed")

    def test_unit_below_the_result_is_reported_by_run_and_test(self) -> None:
        # The portable form of Unit has no value to read: it prints as null.
        self.write({**self.suite, "cases": [{**self.case, "stack": [None, 21], "expected_stack": [None, 42]},
                                            {**self.case, "name": "second"}]})
        results = [self.observation([None, 42]), self.observation([42])]
        with patch.object(gate, "build_toolchain"), patch.object(gate, "rebuild", side_effect=results):
            code, result, _ = self.invoke()
        self.assertEqual(code, 0, result)
        self.assertEqual([case["stack"] for case in result["cases"]], [[None, 42], [42]])
        observation = {**self.observation([None, 42]), "entry": "main", "words": ["main"], "fuel": 10}
        stdout = io.StringIO()
        with patch.object(gate, "build_toolchain"), redirect_stdout(stdout), \
                patch.object(gate, "rebuild", return_value=observation):
            code = runner.main(["run", str(self.source), "--entry", "main", "--stack", "[null, 21]"])
        self.assertEqual((code, json.loads(stdout.getvalue())["stack"]), (0, [None, 42]))

    def test_a_duplicate_member_in_a_starting_stack_is_refused(self) -> None:
        stderr = io.StringIO()
        with patch.object(gate, "build_toolchain", side_effect=AssertionError("must not build")), \
                redirect_stderr(stderr):
            code = runner.main(["run", str(self.source), "--entry", "main",
                                "--stack", '[{"bytes":[1],"bytes":[2]}, 21]'])
        self.assertEqual(code, 1)
        self.assertIn("stack: duplicate JSON member 'bytes'", json.loads(stderr.getvalue())["error"])

    def test_both_stacks_must_be_arrays(self) -> None:
        for field in ("stack", "expected_stack"):
            for value in (None, True, 1, {}, "[]"):
                with self.subTest(field=field, value=value):
                    self.write({**self.suite, "cases": [{**self.case, field: value}]})
                    self.refuse_before_build(field)

    def test_stack_length_boundary_and_scalar_boundaries(self) -> None:
        for field in ("stack", "expected_stack"):
            self.write({**self.suite, "cases": [{**self.case, field: [0] * runner.MAX_TEST_STACK}]})
            runner.load_suite(self.path)
            self.write({**self.suite, "cases": [{**self.case, field: [0] * (runner.MAX_TEST_STACK + 1)}]})
            self.refuse_before_build(field)
            self.write({**self.suite, "cases": [{**self.case, field: [0, 2**63 - 1, True, False]}]})
            runner.load_suite(self.path)

    def test_invalid_fuel_is_refused_before_build(self) -> None:
        for fuel in ("-1", str(gate.MAX_FUEL + 1)):
            with patch.object(gate, "build_toolchain", side_effect=AssertionError("must not build")):
                code, result, error = self.invoke("--fuel", fuel)
            self.assertEqual(code, 1)
            self.assertIsNone(result)
            self.assertIn(f"0 to {gate.MAX_FUEL}", error["error"])
        for fuel in (True, 1.0, None):
            with self.assertRaises(gate.GateError):
                runner.test_suite(self.path, fuel)

    def test_non_utf8_source_is_refused_before_build(self) -> None:
        self.source.write_bytes(b": main ( -- ) \xff ;\n")
        self.refuse_before_build("UTF-8")

    def test_every_case_runs_the_source_snapshot_taken_before_build(self) -> None:
        self.write({**self.suite, "cases": [self.case, {**self.case, "name": "second"}]})
        original = self.source.read_bytes()
        seen = []

        def run_case(entry, workspace, **_):
            seen.append(Path(entry["source"]).read_bytes())
            self.source.write_text(": main ( -- ) ;\n", encoding="utf-8")
            return self.observation([42])

        with patch.object(gate, "build_toolchain"), patch.object(gate, "rebuild", side_effect=run_case):
            code, result, error = self.invoke()
        self.assertEqual(code, 0)
        self.assertEqual(seen, [original, original])

    def test_whole_suite_is_validated_before_any_case_executes(self) -> None:
        self.write({**self.suite, "cases": [self.case, {**self.case, "name": "second", "expected_stack": [2**63]}]})
        with patch.object(gate, "rebuild", side_effect=AssertionError("must not execute")):
            self.refuse_before_build("expected_stack")

    def test_success_builds_once_and_passes_stack_entry_and_fuel(self) -> None:
        with patch.object(gate, "build_toolchain") as build, \
                patch.object(gate, "rebuild", return_value=self.observation([42])) as rebuild:
            code, result, error = self.invoke("--fuel", "32")
        self.assertEqual(code, 0)
        self.assertIsNone(error)
        build.assert_called_once_with()
        entry, workspace = rebuild.call_args.args
        self.assertEqual(entry, {"name": "case-0", "entry": "main",
                                 "source": str(workspace / "source" / "double.firth"),
                                 "source_path": "double.firth",
                                 "source_root": str(workspace / "source"),
                                 "stdlib": str(workspace / "stdlib")})
        self.assertEqual(rebuild.call_args.kwargs, {"stack": [21], "fuel": 32})
        self.assertFalse(workspace.exists())
        self.assertEqual(result["source"], str(self.source))
        self.assertEqual((result["passed"], result["failed"]), (1, 0))
        self.assertEqual(result["schema"], "firth.test-results.v1")
        self.assertEqual(result["cases"][0]["stack"], [42])
        self.assertEqual(result["cases"][0]["trace_comparison"], gate.TRACE_AGREED)

    def test_imported_files_are_frozen_beside_the_source(self) -> None:
        self.imported = [{"source_path": "lib/math.firth", "source_text": ": twice ( -- ) ;\n"}]
        frozen = []

        def run_case(entry, workspace, **_):
            root = Path(entry["source_root"])
            frozen.append((Path(entry["source"]).relative_to(root).as_posix(),
                           (root / "lib" / "math.firth").read_text(encoding="utf-8")))
            return self.observation([42])

        with patch.object(gate, "build_toolchain"), patch.object(gate, "rebuild", side_effect=run_case):
            code, _, _ = self.invoke()
        self.assertEqual(code, 0)
        self.assertEqual(frozen, [("double.firth", ": twice ( -- ) ;\n")])

    def test_library_files_are_frozen_in_a_library_of_their_own(self) -> None:
        # `std:` is no directory, so a file under that name in the frozen
        # source root would not be found.
        self.imported = [{"source_path": "std:text/lines.firth", "source_text": ": lines ( -- ) ;\n"}]
        frozen = []

        def run_case(entry, workspace, **_):
            frozen.append((Path(entry["source"]).relative_to(entry["source_root"]).as_posix(),
                           (Path(entry["stdlib"]) / "text" / "lines.firth").read_text(encoding="utf-8")))
            return self.observation([42])

        with patch.object(gate, "build_toolchain"), patch.object(gate, "rebuild", side_effect=run_case):
            code, _, _ = self.invoke()
        self.assertEqual(code, 0)
        self.assertEqual(frozen, [("double.firth", ": lines ( -- ) ;\n")])

    def test_check_passes_what_the_loader_says_of_the_library(self) -> None:
        library = {"files": ["std:core.firth"], "reached": []}
        requests = []

        def adapter(command, request, workspace, label):
            requests.append(request)
            return {"status": "success", "checked_words": [], "warnings": []}

        loaded = {"source_path": "double.firth", "source_text": "", "files": [], "library": library}
        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(gate, "build_toolchain"), patch.object(gate, "adapter", side_effect=adapter), \
                patch.object(gate, "load_sources", return_value=loaded) as loader, \
                redirect_stdout(stdout), redirect_stderr(stderr):
            code = runner.main(["check", str(self.source), "--stdlib", str(self.root)])
        self.assertEqual(code, 0, stderr.getvalue())
        self.assertEqual(requests[0]["library"], library)
        self.assertEqual(loader.call_args.args[4], self.root)

    def test_a_suite_source_resolves_its_imports_under_the_given_root(self) -> None:
        # Without `--root` the suite's directory is the root; with it, the
        # source is named and frozen by its path under that root.
        seen = []

        def run_case(entry, workspace, **_):
            seen.append(Path(entry["source"]).relative_to(Path(entry["source_root"])).as_posix())
            return self.observation([42])

        with patch.object(gate, "build_toolchain"), patch.object(gate, "rebuild", side_effect=run_case):
            code, _, _ = self.invoke("--root", str(self.root.parent))
        self.assertEqual(code, 0)
        self.assertEqual(seen, [f"{self.root.name}/double.firth"])

    def test_check_names_a_nested_source_by_its_root_path_without_imported_files(self) -> None:
        # The elaborator resolves imports against `source_path`, so it must be
        # the path under the root even when no imported file was found.
        requests = []

        def adapter(command, request, workspace, label):
            requests.append(request)
            return {"status": "success", "checked_words": [], "warnings": []}

        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(gate, "build_toolchain"), patch.object(gate, "adapter", side_effect=adapter), \
                redirect_stdout(stdout), redirect_stderr(stderr):
            code = runner.main(["check", str(self.source), "--root", str(self.root.parent)])
        self.assertEqual(code, 0, stderr.getvalue())
        self.assertEqual(requests[0]["source_path"], f"{self.root.name}/double.firth")
        self.assertNotIn("files", requests[0])

    def test_check_lists_generic_words_and_run_refuses_one_as_the_entry(self) -> None:
        response = {"status": "success", "checked_words": [], "warnings": [], "erased_word_types": [],
                    "kernel_programs": [], "sources": [{"source_path": "double.firth", "names": [{"name": "id", "kind": "generic"}]}],
                    "generic_words": [{"word": "id", "source_path": "double.firth", "instances": []}]}
        for arguments, expected in ((["check"], None), (["run", "--entry", "id"], "`id` is generic"),
                                    (["run", "--entry", "id[Int]"], "`id[Int]` is not a word of the source")):
            stdout, stderr = io.StringIO(), io.StringIO()
            with patch.object(gate, "build_toolchain"), patch.object(gate, "adapter", return_value=response), \
                    redirect_stdout(stdout), redirect_stderr(stderr):
                code = runner.main([arguments[0], str(self.source), *arguments[1:]])
            self.assertEqual(code, 0 if expected is None else 1, stderr.getvalue())
            if expected is None:
                self.assertEqual(json.loads(stdout.getvalue())["generic_words"], ["id"])
            else:
                self.assertIn(expected, json.loads(stderr.getvalue())["error"])

    def test_check_names_a_word_alike_in_its_words_and_its_warnings(self) -> None:
        warning = {"code": "LOCAL_HIDES_WORD", "source_path": "mid.firth", "range": {}}
        response = {"status": "success", "checked_words": [], "warnings": [{**warning, "word": "hh..mid"}],
                    "sources": [self.names("mid.firth", ("hh..mid", "word")), self.names("double.firth", ("main", "word"))]}
        stdout = io.StringIO()
        with patch.object(gate, "build_toolchain"), patch.object(gate, "adapter", return_value=response), \
                patch.object(gate, "checked_dictionary", return_value={"hh..mid": {}, "main": {}}), \
                redirect_stdout(stdout), redirect_stderr(io.StringIO()):
            self.assertEqual(runner.main(["check", str(self.source)]), 0)
        result = json.loads(stdout.getvalue())
        self.assertEqual((result["words"], [warning["word"] for warning in result["warnings"]]),
                         (["hh@mid.firth", "main"], ["hh@mid.firth"]))

    def test_private_names_are_written_as_their_files_write_them(self) -> None:
        # `dec.private-names`: `low` is exported by a file the root cannot see
        # and also a word of the root; `help` is private to both files.
        elaboration = {
            "sources": [self.names("low.firth", ("low", "word"), ("help..low", "word"), ("keep..low", "generic")),
                        self.names("main.firth", ("low..!", "word"), ("help", "word"), ("main", "word"))]}
        words = ["low", "help..low", "low..!", "help", "main"]
        self.assertEqual([gate.dictionary_name(elaboration, name) for name in
                          ("low", "help", "main", "low..!", "help..low", "none")],
                         [("low..!", "word", "main.firth"), ("help", "word", "main.firth"),
                          ("main", "word", "main.firth"), None, None, None])
        self.assertEqual([gate.shown_name(elaboration, word) for word in [*words, "keep..low"]],
                         ["low@low.firth", "help@low.firth", "low", "help", "main", "keep@low.firth"])
        # A library file as the root has marks on its own names.
        library = {"sources": [self.names("std:text.firth", ("text.find", "word"), ("text.holds?..std!!text", "word"))]}
        self.assertEqual(gate.dictionary_entry(library, "text.holds?"), "text.holds?..std!!text")
        self.assertEqual(gate.shown_name(library, "text.holds?..std!!text"), "text.holds?")

    @staticmethod
    def names(path: str, *names: tuple[str, str]) -> dict:
        """The `sources` entry of a file that declares `names`."""
        return {"source_path": path, "names": [{"name": name, "kind": kind} for name, kind in names]}

    def test_a_name_of_the_root_is_the_entry_or_none_is(self) -> None:
        # `far.firth`, out of the root's sight, exports a word of each name but
        # the last two of the root.
        elaboration = {"sources": [
            self.names("far.firth", ("choose", "word"), ("Pick.go", "word"), ("Pair", "word"), ("Tone", "word"),
                       ("plain", "generic"), ("far", "word")),
            self.names("main.firth", ("plain..!", "word"), ("choose..!", "generic"), ("Pick..!", "record"),
                       ("Pick..!.pack", "operation"), ("Pick..!.go", "operation"), ("Pair..!", "record"),
                       ("Tone..!", "variant"), ("id", "generic"))]}
        self.assertEqual([gate.dictionary_entry(elaboration, name) for name in ("plain", "far")], ["plain..!", "far"])
        for name, reason in (("choose", "is generic"), ("Pick.go", "is an operation that a type generates"),
                             ("Pick.pack", "is an operation"), ("Pair", "is a record"), ("Tone", "is a variant"),
                             ("Pick", "is a record"), ("choose[Int]", "is not a word of the source"),
                             ("far[Int]", "unknown checked word"),
                             ("choose..!", "unknown checked word"), ("none", "unknown checked word")):
            with self.subTest(name=name), self.assertRaisesRegex(gate.GateError, reason):
                gate.dictionary_entry(elaboration, name)
        for key, shown in (("choose", "choose@far.firth"), ("Pick.go", "Pick.go@far.firth"), ("Pair", "Pair@far.firth"),
                           ("plain", "plain@far.firth"), ("plain..!", "plain"), ("choose..!", "choose"),
                           # Instances, and the types in them.
                           ("plain[Int]", "plain@far.firth[Int]"), ("choose..![Int,Bool]", "choose[Int,Bool]"),
                           ("id[Int]", "id[Int]"), ("id[Seq(@Pair..!)]", "id[Seq(@Pair)]")):
            with self.subTest(key=key):
                self.assertEqual(gate.shown_name(elaboration, key), shown)
        # An imported generic word that no name of the root meets.
        library = {"sources": [self.names("lib.firth", ("swapped", "generic"), ("hid..lib", "generic"), ("Item..lib", "record")),
                               self.names("main.firth", ("main", "word"))]}
        self.assertEqual([gate.shown_name(library, key) for key in ("swapped[Int,Bool]", "hid..lib[Int]", "swapped[@Item..lib,Int]")],
                         ["swapped[Int,Bool]", "hid@lib.firth[Int]", "swapped[@Item@lib.firth,Int]"])

    def test_display_names_never_become_scratch_paths(self) -> None:
        self.write({**self.suite, "cases": [{**self.case, "name": "../human readable label"}]})
        with patch.object(gate, "build_toolchain"), \
                patch.object(gate, "rebuild", return_value=self.observation([42])) as rebuild:
            code, result, _ = self.invoke()
        self.assertEqual(code, 0)
        self.assertEqual(rebuild.call_args.args[0]["name"], "case-0")
        self.assertEqual(result["cases"][0]["name"], "../human readable label")

    def test_typed_boolean_integer_mismatches_never_pass(self) -> None:
        for expected, actual in (([True], [1]), ([False], [0]), ([1], [True]), ([0], [False]),
                                 ([42], [43]), ([42], []), ([1, 2], [2, 1])):
            with self.subTest(expected=expected, actual=actual):
                self.write({**self.suite, "cases": [{**self.case, "expected_stack": expected}]})
                with patch.object(gate, "build_toolchain"), \
                        patch.object(gate, "rebuild", return_value=self.observation(actual)):
                    code, result, error = self.invoke()
                self.assertEqual(code, 1)
                self.assertIsNone(error)
                self.assertEqual(result["status"], "failure")
                self.assertEqual((result["passed"], result["failed"]), (0, 1))
                self.assertIn("typed stack", result["cases"][0]["error"])

    def test_case_failures_do_not_skip_later_cases(self) -> None:
        self.write({**self.suite, "cases": [{**self.case, "name": f"case {n}"} for n in range(3)]})
        with patch.object(gate, "build_toolchain") as build, \
                patch.object(gate, "rebuild", side_effect=[gate.GateError("inconclusive, not agreement"),
                    self.observation([43]), self.observation([42])]) as rebuild:
            code, result, error = self.invoke()
        self.assertEqual(code, 1)
        self.assertIsNone(error)
        build.assert_called_once()
        self.assertEqual((result["passed"], result["failed"]), (1, 2))
        self.assertEqual([case["name"] for case in result["cases"]], ["case 0", "case 1", "case 2"])
        self.assertEqual([call.args[0]["name"] for call in rebuild.call_args_list],
                         ["case-0", "case-1", "case-2"])
        self.assertIn("inconclusive", result["cases"][0]["error"])

    def test_build_failures_are_not_reported_as_test_passes(self) -> None:
        with patch.object(gate, "build_toolchain", side_effect=gate.GateError("toolchain absent")), \
                patch.object(gate, "rebuild", side_effect=AssertionError("must not execute")):
            code, result, error = self.invoke()
        self.assertEqual(code, 1)
        self.assertIsNone(result)
        self.assertIn("toolchain absent", error["error"])

    def test_malformed_observation_is_a_case_failure(self) -> None:
        observation = self.observation([1])
        observation["stack"][0]["literal"]["value"] = True
        with patch.object(gate, "build_toolchain"), patch.object(gate, "rebuild", return_value=observation):
            code, result, _ = self.invoke()
        self.assertEqual(code, 1)
        self.assertIn("integer payload", result["cases"][0]["error"])

    def test_unsupported_quotation_trace_label_is_preserved(self) -> None:
        observation = self.observation([42])
        observation["trace_comparison"] = gate.TRACE_UNSUPPORTED
        with patch.object(gate, "build_toolchain"), patch.object(gate, "rebuild", return_value=observation):
            code, result, _ = self.invoke()
        self.assertEqual(code, 0)
        self.assertEqual(result["cases"][0]["trace_comparison"], gate.TRACE_UNSUPPORTED)

    def test_empty_output_stack_is_not_an_empty_suite(self) -> None:
        self.write({**self.suite, "cases": [{**self.case, "expected_stack": []}]})
        with patch.object(gate, "build_toolchain"), patch.object(gate, "rebuild", return_value=self.observation([])):
            code, result, _ = self.invoke()
        self.assertEqual(code, 0)
        self.assertEqual(result["passed"], 1)


if __name__ == "__main__":
    unittest.main()
