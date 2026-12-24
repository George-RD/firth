#!/usr/bin/env python3
"""Tests of `src/diffharness/worlds.py`: its oracle, its generator and what it
does with a bug. The executors here are fakes that the test plays; the CI
campaign runs the real ones, and its planted bugs too.

The expected states are written by hand from the I/O tables of
`files/firth-kernel-spec-draft.md` section 3.
"""
from __future__ import annotations

import dataclasses
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src/diffharness"))
import harness as h  # noqa: E402
import worlds as w  # noqa: E402

S = w.Step


def outside(**changes) -> w.World:
    return w.World(**{"stdin": b"one\n\ntwo", "args": (b"b.txt", b""), "files": {
        b"a": w.File(b"old"), b"ro.txt": w.File(b"keep", False), b"secret": w.File(None),
        b"locked": w.File(None, False)}, **changes})


def case(*steps: w.Step, status: bool = False, **changes) -> w.Case:
    result = w.Case(0, 0, steps, outside(**changes), status)
    result.validate()
    return result


class OracleTests(unittest.TestCase):
    def after(self, *steps, **changes):
        expected = case(*steps, **changes).expected
        self.assertEqual(expected.status, "success")
        return (*expected.stack, expected.world)

    def test_reading_input(self):
        world = outside()
        self.assertEqual([world.read_line() for _ in range(5)],
                         [(b"one\n", True), (b"\n", True), (b"two", True), (b"", False), (b"", False)])
        world = outside(stdin=b"a\r\nb\x00\xff\nc\n")
        self.assertEqual(world.read_line(), (b"a\r\n", True))
        self.assertEqual(world.read_all(), b"b\x00\xff\nc\n")
        self.assertEqual((world.read_all(), world.read_line(), world.stdin), (b"", (b"", False), b""))

    def test_arguments(self):
        world = outside()
        self.assertEqual(world.arg_count(), 2)
        self.assertEqual([world.arg(i) for i in (-1, 0, 1, 2, 2**63 - 1)],
                         [(b"", False), (b"b.txt", True), (b"", True), (b"", False), (b"", False)])

    def test_reading_files(self):
        world = outside()
        for name, result in ((b"a", (b"old", True)), (b"ro.txt", (b"keep", True)),
                             (b"secret", (b"", False)), (b"locked", (b"", False)),
                             (b"none", (b"", False)), (b"", (b"", False)), (b"a\x00", (b"", False))):
            self.assertEqual(world.read_file(name), result, name)
        self.assertEqual(world, outside())

    def test_writing_files(self):
        world = outside()
        for name in (b"ro.txt", b"locked", b"", b"a\x00"):
            self.assertFalse(world.write_file(name, b"new"), name)
            self.assertEqual(world, outside())
        for name in (b"a", b"secret", b"none"):
            self.assertTrue(world.write_file(name, b"new"), name)
            self.assertEqual(world.read_file(name), (b"new", True))
        self.assertEqual(world.json(), {
            "stdin": "one\n\ntwo", "args": ["b.txt", ""], "stdout": "", "stderr": "",
            "files": [{"name": "a", "contents": "new"},
                      {"name": "locked", "unreadable": True, "writable": False},
                      {"name": "none", "contents": "new"},
                      {"name": "ro.txt", "contents": "keep", "writable": False},
                      {"name": "secret", "contents": "new"}]})

    def test_json_round_trip_is_exact(self):
        world = outside(stdin=b"\xff\n", args=(b"\xfe",))
        self.assertEqual(world.json()["stdin"], {"bytes": [255, 10]})
        self.assertEqual(w.World.from_json(json.loads(json.dumps(world.json()))), world)
        for change in ({"stdin": {"bytes": [97]}}, {"args": "a"}, {"extra": 1},
                       {"files": [{"name": "b", "contents": ""}, {"name": "a", "contents": ""}]},
                       {"files": [{"name": "", "contents": ""}]},
                       {"files": [{"name": "a", "contents": "", "writable": True}]},
                       {"files": [{"name": "a"}]}):
            with self.assertRaises(h.HarnessError, msg=change):
                w.World.from_json({**world.json(), **change})

    def test_what_programs_do(self):
        # Each line of input goes to both streams, and the flags are counted.
        n, t, world = self.after(S("each-line", body=(S("out"), S("err"), S("add", 1))))
        self.assertEqual((n, t, world.stdin, world.stdout, world.stderr),
                         (3, b"", b"", b"one\n\ntwo", b"one\n\ntwo"))
        n, t, world = self.after(S("each-arg", body=(S("suffix", s=b";"), S("out"))))
        self.assertEqual((n, t, world.stdout), (0, b"", b"b.txt;;"))
        n, t, world = self.after(S("read-file", s=b"a"), S("write-file", s=b"ro.txt"),
                                 S("write-file", s=b"new"), S("read-named"))
        self.assertEqual((n, t, world.files[b"new"], world.files[b"ro.txt"]),
                         (2, b"", w.File(b"old"), w.File(b"keep", False)))
        n, t, world = self.after(S("if-file", s=b"secret", body=(S("out-text", s=b"yes"),),
                                   other=(S("out-text", s=b"no"),)),
                                 S("if-line", body=(S("out"),)), S("read-all"))
        self.assertEqual((n, t, world.stdout, world.stdin), (0, b"one\n\ntwo", b"noone\n", b""))
        n, _, world = self.after(S("dip", 5, body=(S("add", 2),)), S("repeat", 2, body=(S("mul", 3),)),
                                 S("recurse", 3, body=(S("out-text", s=b"x"),)),
                                 S("if-less", 64, body=(S("sub", 1),)), S("mod", 50))
        self.assertEqual((n, world.stdout), (12, b"xxx"))

    def test_two_units_are_equal(self):
        n, t, _ = self.after(S("suffix", s=b"a"), S("unit"))
        self.assertEqual((n, t), (1, b"a"))

    def test_faults_and_exit_status(self):
        expected = case(S("out-text", s=b"before"), S("div", 0), S("out-text", s=b"after")).expected
        self.assertEqual((expected.status, expected.stack, expected.world.stdout), ("trap", (0, 0), b"before"))
        for step, operands in ((S("at", 0), (b"", 0)), (S("slice", 0, 1), (b"", 0, 1))):
            self.assertEqual(case(step).expected.stack, operands)
        expected = case(S("sub", 1), S("byte")).expected
        self.assertEqual((expected.status, expected.stack), ("trap", ([-1],)))
        self.assertEqual(case(S("sub", 1), status=True).expected.stack, (63,))


def ci_cases() -> list[w.Case]:
    """What `worlds.py run` executes with the seeds CI gives it."""
    return [*(w.generate(seed, index) for seed in (0, 1, 20260909) for index in range(24)), *w.fixed()]


class GenerationTests(unittest.TestCase):
    def test_seeds_replay(self):
        for seed in (0, 1, 20260909):
            for index in range(24):
                made = w.generate(seed, index)
                self.assertEqual(made, w.generate(seed, index))
                restored = w.Case.from_payload(json.loads(json.dumps(made.payload())))
                self.assertEqual((restored, restored.source), (made, made.source))

    def test_every_size_stays_within_the_bounds(self):
        for size in range(1, 25):
            for index in range(24):
                made = w.generate(0, index, size)  # validates
                self.assertEqual(w.Case.from_payload(made.payload()), made)

    def test_the_ci_campaign_covers_every_step_and_outcome(self):
        cases = ci_cases()
        features = {feature for made in cases for feature in made.features}
        self.assertLessEqual(set(w.OPS), features)
        self.assertEqual({made.expected.status for made in cases}, {"success", "trap"})
        worlds = [made.world for made in cases]
        files = [file for world in worlds for file in world.files.values()]
        for contents in (True, False):
            for writable in (True, False):
                self.assertTrue(any((file.contents is not None) == contents and file.writable == writable
                                    for file in files))
        self.assertTrue(any(world.stdin == b"" for world in worlds))
        self.assertTrue(any(world.stdin.endswith(b"\n") for world in worlds))
        self.assertTrue(any(world.stdin and not world.stdin.endswith(b"\n") for world in worlds))

    def test_fixed_cases_are_valid_and_run(self):
        for made in w.fixed():
            made.validate()
            self.assertEqual(w.Case.from_payload(json.loads(json.dumps(made.payload()))), made)
        expected = [made.expected for made in w.fixed()]
        self.assertEqual([(e.status, e.stack, e.world.stdout) for e in expected], [
            ("success", (3,), b"12"), ("success", (0,), b""), ("success", (0,), b"one\r\n\r\ntwo\r"),
            ("success", (0,), b"x\x00y\n\x00\nz\x00"), ("success", (0,), b"found"),
            ("success", (0,), b"a\xff\xef\xbf\xbd\xfe\xc0")])
        self.assertEqual(expected[0].world.files, {b"new": w.File(b"12")})
        self.assertEqual(expected[1].world.files, {b"a": w.File(b"old")})
        done = []
        with tempfile.TemporaryDirectory() as directory, patch.object(w, "build"), patch("sys.stdout"), \
                patch.object(h, "identities", return_value={}), \
                patch.object(w, "Executor", return_value=lambda made: done.append(made) or h.Result("agreement")):
            self.assertEqual(w.main(["run", "--seed", "0", "--cases", "2", "--artifacts", directory]), 0)
        self.assertEqual(done, [w.generate(0, 0), w.generate(0, 1), *w.fixed()])

    def test_the_ci_campaign_tells_wrong_worlds_apart(self):
        # The oracle finds a bug that all executors share only when it changes
        # what some case expects.
        cases = ci_cases()
        for wrong in (*BUGS, *RARE):
            def expected(made):
                world = made.world
                return dataclasses.replace(made, world=wrong(
                    world.stdin, world.args, world.files, world.stdout, world.stderr)).expected

            def seen(e):
                return e.status, e.stack, e.world.json()
            self.assertTrue(any(seen(expected(made)) != seen(made.expected) for made in cases), wrong.__name__)

    def test_bad_recipes_are_refused(self):
        good = w.generate(0, 0).payload()
        for change in ({"status": 1}, {"seed": -1}, {"steps": [{"op": "out"}]}, {"world": {}},
                       {"steps": [S("exit").payload()]}, {"steps": [S("repeat", 9).payload()]},
                       {"steps": [S("out", body=(S("out"),)).payload()]}):
            with self.assertRaises(h.HarnessError, msg=change):
                w.Case.from_payload({**good, **change})

    def test_a_saved_case_cannot_keep_the_oracle_busy(self):
        def nested(op, inside=()):
            for _ in range(w.MAX_DEPTH + 1):
                inside = (S(op, body=inside),)
            return inside
        many = (b"",) * 1000
        for made in (case(*nested("each-arg"), args=many),
                     case(*nested("each-arg", ()), S("out"), args=many, stdin=b"\n" * 4096),
                     # Each line of the input goes over the arguments again.
                     case(S("each-line", body=nested("each-arg")[0].body), args=many, stdin=b"\n" * 4096),
                     # Few rounds, but each writes a long text.
                     case(S("suffix", s=b"x" * 4096), S("each-arg", body=(S("out-text", s=b"x" * 4096),)), args=many)):
            with self.assertRaisesRegex(h.HarnessError, "too much of the oracle"):
                w.Case.from_payload(json.loads(json.dumps(made.payload())))
        # As many arguments and lines, gone over once, are accepted.
        made = case(S("each-arg", body=(S("add", 1),)), S("each-line", body=(S("add", 1),)),
                    args=many, stdin=b"\n" * 4096)
        self.assertEqual(w.Case.from_payload(made.payload()).expected.stack, (5096, b""))

    def test_what_a_real_directory_can_stand_for(self):
        plain = {b"a": w.File(b"old")}
        with patch.object(w.os, "geteuid", return_value=1000):
            self.assertTrue(w.runs_on_the_real_host(case(S("out"), status=True)))
            self.assertFalse(w.runs_on_the_real_host(case(S("out"))))
            self.assertFalse(w.runs_on_the_real_host(case(S("write-file", s=b"secret"), status=True)))
            self.assertFalse(w.runs_on_the_real_host(case(S("read-file", s=b"/etc/passwd"), status=True)))
            self.assertFalse(w.runs_on_the_real_host(case(S("write-file", s=b".."), status=True)))
            with patch.object(w, "COMMAND_LINE", Path(__file__)):  # any file that is there
                self.assertTrue(w.runs_on_the_real_host(case(S("out"), status=True, args=(b"\xff",))))
            self.assertFalse(w.runs_on_the_real_host(case(S("out"), status=True, args=(b"a\x00",))))
            # A system without /proc, where `firth run` refuses these two.
            with patch.object(w, "COMMAND_LINE", Path("/no/such/file")):
                for arg, runs in ((b"\xff", False), ("a\ufffd".encode(), False), ("é".encode(), True), (b"", True)):
                    self.assertEqual(w.runs_on_the_real_host(case(S("out"), status=True, args=(arg,))), runs, arg)
                self.assertEqual([w.runs_on_the_real_host(made) for made in w.fixed()], [True] * 5 + [False])
            with patch.object(w, "COMMAND_LINE", Path(__file__)):
                self.assertTrue(all(map(w.runs_on_the_real_host, w.fixed())))
            for written in ({"stdout": b"pre"}, {"stderr": b"pre"}):
                self.assertFalse(w.runs_on_the_real_host(case(S("out"), status=True, **written)))
            # A file that the program never uses is written too.
            self.assertFalse(w.runs_on_the_real_host(case(S("out"), status=True, files={b"../a": w.File(b"")})))
        with patch.object(w.os, "geteuid", return_value=0):
            self.assertFalse(w.runs_on_the_real_host(case(S("out"), status=True)))
            self.assertTrue(w.runs_on_the_real_host(case(S("out"), status=True, files=plain)))


# ---- Planted bugs

class KeepsNoNewline(w.World):
    def read_line(self):
        line, ok = super().read_line()
        return line.removesuffix(b"\n"), ok


class OtherStream(w.World):
    def write_err(self, text):
        self.write_out(text)


class FailedWriteChangesTheFile(w.World):
    def write_file(self, name, contents):
        if super().write_file(name, contents):
            return True
        if name in self.files:
            self.files[name] = w.File(contents, False)
        return False


class LastLineIsNoLine(w.World):
    def read_line(self):
        line, ok = super().read_line()
        return line, ok and line.endswith(b"\n")


class ArgumentsFromOne(w.World):
    def arg(self, index):
        return super().arg(index - 1)


class MissingFileReads(w.World):
    def read_file(self, name):
        return super().read_file(name)[0], True


class AddedFileIsReadOnly(w.World):
    def write_file(self, name, contents):
        added = self.__dict__.setdefault("added", set())
        if name in added:
            return False
        if name not in self.files:
            added.add(name)
        return super().write_file(name, contents)


class ZeroByteNameIsWritten(w.World):
    def write_file(self, name, contents):
        if 0 in name:
            self.files[name] = w.File(contents)
            return True
        return super().write_file(name, contents)


class CarriageReturnIsDropped(w.World):
    def read_line(self):
        line, ok = super().read_line()
        return line.replace(b"\r\n", b"\n"), ok


class LineEndsAtZeroByte(w.World):
    def read_line(self):
        line, ok = super().read_line()
        return line.split(b"\0")[0], ok


class NameIsDecoded(w.World):
    def read_file(self, name):
        return super().read_file(name.decode("utf-8", "replace").encode())


# Wrong worlds that only the fixed cases of the CI campaign tell apart.
RARE = (AddedFileIsReadOnly, ZeroByteNameIsWritten, CarriageReturnIsDropped, LineEndsAtZeroByte,
        NameIsDecoded)
BUGS = (KeepsNoNewline, OtherStream, FailedWriteChangesTheFile, LastLineIsNoLine,
        ArgumentsFromOne, MissingFileReads)
SIDES = ("reference", "target", "production", "semantics")


def play(made: w.Case, side: str, world_type: type = w.World) -> dict:
    """What an executor reports when its world behaves as `world_type`."""
    start = made.world
    world = world_type(start.stdin, start.args, dict(start.files), start.stdout, start.stderr)
    meaning = w.Meaning(world)
    meaning.run(made.steps)
    state = world.json()
    shown = {"kind": "world", "state": state} if side == "reference" else {"kind": "world"}
    response = {"status": "success", "trap": None, "trap_subcode": None,
                "stack": [shown, w.encode(meaning.n), w.encode(meaning.t)],
                "world_observation": {"states": [state]},
                "cost": {"steps": 0, "total": 0, "kernel": 0}, "trace": []}
    if side == "production":
        response.pop("trace")
        response.update(executor="production", limit=None)
    if side == "semantics":
        response["cost"].update(instructions=0, word_entries=0, primitives=0)
    return response


def judged(made: w.Case, bugs: dict[str, type]) -> h.Result:
    return w.verdict(made.expected, *(play(made, side, bugs.get(side, w.World)) for side in SIDES), made.fuel)


class PlantedBugTests(unittest.TestCase):
    PROGRAM = (S("read-line"), S("err"), S("write-file", s=b"ro.txt"), S("arg", 0), S("each-line"),
               S("read-file", s=b"none"), S("add", 1))

    def test_no_bug_is_an_agreement(self):
        result = judged(case(*self.PROGRAM), {})
        self.assertEqual((result.kind, result.detail), ("agreement", ""))

    def test_a_bug_of_every_executor_is_caught_by_the_oracle(self):
        for bug in BUGS:
            with self.subTest(bug.__name__):
                program = (S("if-line"), S("if-line"), S("if-line", body=(S("add", 7),))) \
                    if bug is LastLineIsNoLine else self.PROGRAM
                result = judged(case(*program), dict.fromkeys(SIDES, bug))
                self.assertEqual((result.kind, result.stage), ("oracle-mismatch", "oracle"))

    def test_a_bug_of_one_executor_is_caught_by_the_comparison(self):
        for side, kind in (("reference", "world-mismatch"), ("target", "world-mismatch"),
                           ("production", "production-mismatch"), ("semantics", "semantics-mismatch")):
            with self.subTest(side):
                # Only the state of the world differs: no flag and no text does.
                result = judged(case(S("read-line"), S("err")), {side: OtherStream})
                self.assertEqual(result.kind, kind)
                name = {"target": "conformance"}.get(side, side)
                self.assertIn(f"{name}: world_observation: expected", result.detail)

    def test_every_member_of_the_state_is_compared(self):
        made = case(S("add", 1))
        for key, value in (("stdin", ""), ("args", []), ("files", []), ("stdout", "x"), ("stderr", "x")):
            for side in SIDES:
                responses = {name: play(made, name) for name in SIDES}
                state = {**responses[side]["world_observation"]["states"][0], key: value}
                responses[side]["world_observation"] = {"states": [state]}
                if side == "reference":
                    responses[side]["stack"][0]["state"] = state
                result = w.verdict(made.expected, *responses.values(), made.fuel)
                self.assertNotIn(result.kind, h.PASSING, (key, side))

    def test_a_reference_with_two_states_is_refused(self):
        made = case(S("add", 1))
        responses = {name: play(made, name) for name in SIDES}
        responses["reference"]["stack"][0]["state"] = outside(stdin=b"").json()
        self.assertEqual(w.verdict(made.expected, *responses.values(), made.fuel).kind, "invalid-observation")

    def test_a_failure_shrinks_and_its_artefact_replays(self):
        made = case(S("add", 3), S("call", body=(S("read-line"), S("err"), S("out"))), S("arg-count"))
        execute = lambda candidate: judged(candidate, dict.fromkeys(SIDES, OtherStream))  # noqa: E731
        small, result, report = h.shrink(made, execute(made), execute, 256)
        self.assertEqual((small.features, report["stop"]), (["err", "read-line"], "fixed-point"))
        self.assertEqual((small.world.args, small.world.files), ((), {}))
        with tempfile.TemporaryDirectory() as directory:
            path = h.save_failure(Path(directory), "reduced", h.failure_record(small, result, {"sha256": {}}))
            self.assertEqual(h.load_failure(path, w.Case)[1], small)
            with self.assertRaises(h.HarnessError):
                h.load_failure(path)  # a world's artefact is not a pure one

    def test_a_smaller_case_that_is_too_much_work_is_skipped(self):
        # The fault comes before the loops, so without the division they run.
        loops = S("each-arg", body=(S("each-arg", body=(S("out"),)),))
        made = case(S("out-text", s=b"x"), S("div", 0), loops, args=(b"",) * 1000)
        wrong = judged(case(S("read-line"), S("err")), dict.fromkeys(SIDES, OtherStream))

        def execute(candidate):
            candidate.expected  # as the campaign asks it, before it runs anything
            return wrong
        too_much = case(S("out-text", s=b"x"), loops, args=(b"",) * 1000)
        with self.assertRaises(h.TooMuchWork):
            execute(too_much)
        with self.assertRaises(h.TooMuchWork):
            w.Executor()(too_much)
        small, _, report = h.shrink(made, wrong, execute, 256)
        self.assertEqual((small.steps, report["stop"]), ((), "budget-exhausted"))

    def test_a_wrong_real_host_is_caught(self):
        # A script plays `firth run`: it does what the program should, then one
        # thing more.
        made = case(S("out-text", s=b"x"), S("write-file", s=b"new"), status=True,
                    files={b"a": w.File(b"old")})
        right = "import sys; sys.stdout.write('x'); open('new', 'w').close(); code = 1\n"
        for extra, wrong in (("", None), ("code = 0", "exit status"), ("sys.stdout.write('y')", "stdout"),
                             ("sys.stderr.write('y')", "stderr"), ("open('a', 'w').close()", "files"),
                             ("import os; os.remove('new')", "files"),
                             ("open('.firth-1-0.tmp', 'w').close()", "files")):
            with self.subTest(extra), tempfile.TemporaryDirectory() as directory:
                script = Path(directory) / "firth"
                script.write_text(f"#!{sys.executable}\n{right}{extra}\nsys.exit(code)\n", encoding="utf-8")
                script.chmod(0o755)
                with patch.object(w.gate, "LEAN_BIN", Path(directory)):
                    found = w.real_run(made, Path(directory))
                if wrong is None:
                    self.assertIsNone(found)
                else:
                    self.assertTrue((found or "").startswith(f"real host: {wrong}: "), found)

    def test_a_fault_on_the_real_host_is_reported_after_the_output(self):
        made = case(S("suffix", s=b"x"), S("err"), S("div", 0), status=True, files={})
        for text, right in (("xfirth: primitive-fault at main@4\n", True), ("x", False), ("xy", False),
                            ("firth: primitive-fault at main@4\n", False),
                            ("xyfirth: primitive-fault at main@4\n", False),
                            ("xfirth: stack-fault at main@4\n", False)):
            with self.subTest(text), tempfile.TemporaryDirectory() as directory:
                script = Path(directory) / "firth"
                script.write_text(f"#!{sys.executable}\nimport sys\nsys.stderr.write({text!r})\nsys.exit(70)\n",
                                  encoding="utf-8")
                script.chmod(0o755)
                with patch.object(w.gate, "LEAN_BIN", Path(directory)):
                    self.assertEqual(w.real_run(made, Path(directory)) is None, right)

    def test_a_real_host_failure_is_not_replayed_where_it_cannot_run(self):
        made = case(S("out"), status=True)  # it has files whose modes matter
        record = h.failure_record(made, h.Result("real-host-mismatch", "real-host"), {"sha256": {}})
        with tempfile.TemporaryDirectory() as directory, patch("sys.stderr"), \
                patch.object(w.os, "geteuid", return_value=0), \
                patch.object(w, "build", side_effect=AssertionError("must not build")):
            path = h.save_failure(Path(directory), "original", record)
            self.assertEqual(w.main(["replay", str(path)]), 2)

    def test_the_real_plants_change_the_programs(self):
        for name, (sides, change) in w.PLANTS.items():
            sources = [w.generate(0, index).source for index in range(24)]
            self.assertTrue(any(change(source) != source for source in sources), name)
            self.assertLessEqual(set(sides), set(w.EVERY))


if __name__ == "__main__":
    unittest.main()
