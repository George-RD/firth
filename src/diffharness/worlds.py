#!/usr/bin/env python3
"""Seeded, replayable differential execution of programs that use the `World`.

    python3 src/diffharness/worlds.py run --seed 0 --cases 24
    python3 src/diffharness/worlds.py replay|shrink ARTIFACT
    python3 src/diffharness/worlds.py plant NAME --seed 0 --cases 24

Each generated program runs from source over a scripted world on four
executors: the reference interpreter, the VM's conformance and production
executors and the Lean target semantics. A case passes only when all four leave
the state of the world, whole, and the stack that the oracle below expects.
Seeds, artefacts, replay and shrinking are `harness.py`'s. A case that a real
directory can stand for is also run by `firth run`, and its exit status, streams
and files compared with the oracle.

Between any two steps of a program the stack is `World n:Int t:Text`. A step
is a primitive, or a control form with such steps inside it, so the `World`
goes through every quotation, branch, `dip`, local and recursive call that a
step runs in.

**The oracle** is `World` and `Meaning`. They are written from the table of I/O
primitives in `files/firth-kernel-spec-draft.md` section 3 and in
`src/runtime/vm/target-spec.md` section 4, not from the Lean or the Rust.
"""
from __future__ import annotations

import argparse
import dataclasses
import hashlib
import json
import os
from pathlib import Path
import random
import re
import stat
import subprocess
import sys
import tempfile
from typing import Any, Callable, ClassVar, Iterator

sys.path.insert(0, str(Path(__file__).resolve().parent))
import harness as h  # noqa: E402

gate = h.gate
import check_vm_executor_agreement as executors  # noqa: E402  (tools/loop, on the gate's path)

VERSION = "firth-world-diff-v2"
FUEL = 100_000
MAX_STEPS = 40
MAX_DEPTH = 3
MAX_BYTES = 4096
# What the oracle may do for one case: the steps and loop rounds it runs, and
# the bytes of text they hold. Generated cases stay under 12,000. A saved case
# can nest its loops over many arguments, and no fuel bounds the oracle.
MAX_WORK = 100_000


# ---- The oracle: the state of the outside and the eight primitives

@dataclasses.dataclass
class File:
    contents: bytes | None  # None: the file cannot be read
    writable: bool = True


def valid_name(name: bytes) -> bool:
    """A name is a non-empty byte sequence with no zero byte."""
    return name != b"" and 0 not in name


@dataclasses.dataclass
class World:
    """The unread input, the arguments, the files and all that was written."""
    stdin: bytes = b""
    args: tuple[bytes, ...] = ()
    files: dict[bytes, File] = dataclasses.field(default_factory=dict)
    stdout: bytes = b""
    stderr: bytes = b""
    # Not part of the state: the names used, for `runs_on_the_real_host`.
    names: set[bytes] = dataclasses.field(default_factory=set, compare=False)

    def read_line(self) -> tuple[bytes, bool]:
        """The input up to and including its first newline, or all of it if
        there is none. The flag is false only when no input was left."""
        end = self.stdin.find(b"\n")
        length = len(self.stdin) if end < 0 else end + 1
        line, self.stdin = self.stdin[:length], self.stdin[length:]
        return line, line != b""

    def read_all(self) -> bytes:
        rest, self.stdin = self.stdin, b""
        return rest

    def write_out(self, text: bytes) -> None:
        self.stdout += text

    def write_err(self, text: bytes) -> None:
        self.stderr += text

    def arg_count(self) -> int:
        return len(self.args)

    def arg(self, index: int) -> tuple[bytes, bool]:
        """The argument at an index from 0; a negative index names none."""
        return (self.args[index], True) if 0 <= index < len(self.args) else (b"", False)

    def read_file(self, name: bytes) -> tuple[bytes, bool]:
        self.names.add(name)
        file = self.files.get(name) if valid_name(name) else None
        return (b"", False) if file is None or file.contents is None else (file.contents, True)

    def write_file(self, name: bytes, contents: bytes) -> bool:
        """Replaces the whole contents, or adds the file. On `false` the world
        is unchanged. A file that could be written but not read has contents
        afterwards, so it can be read (target-spec, "Real host", says so). A
        file that is added can be read and written."""
        self.names.add(name)
        if not valid_name(name) or (name in self.files and not self.files[name].writable):
            return False
        self.files[name] = File(contents, True)
        return True

    def json(self) -> dict[str, Any]:
        """The JSON form of target-spec's "Scripted host"."""
        files = []
        for name in sorted(self.files):
            file = self.files[name]
            entry: dict[str, Any] = {"name": gate.text_json(name)}
            if file.contents is None:
                entry["unreadable"] = True
            else:
                entry["contents"] = gate.text_json(file.contents)
            if not file.writable:
                entry["writable"] = False
            files.append(entry)
        return {"stdin": gate.text_json(self.stdin), "args": [gate.text_json(a) for a in self.args],
                "files": files, "stdout": gate.text_json(self.stdout),
                "stderr": gate.text_json(self.stderr)}

    def copy(self) -> World:
        return dataclasses.replace(self, names=set(), files={
            name: dataclasses.replace(file) for name, file in self.files.items()})

    @classmethod
    def from_json(cls, data: Any) -> World:
        def text(value: Any) -> bytes:
            result = gate.text_bytes(value)
            if result is None or len(result) > MAX_BYTES or gate.text_json(result) != value:
                raise h.HarnessError("invalid text in a world")
            return result
        if not isinstance(data, dict) or set(data) != {"stdin", "args", "files", "stdout", "stderr"} \
                or not isinstance(data["args"], list) or not isinstance(data["files"], list):
            raise h.HarnessError("invalid world fields")
        files: dict[bytes, File] = {}
        for entry in data["files"]:
            if not isinstance(entry, dict) or not {"name"} <= set(entry) <= {
                    "name", "contents", "unreadable", "writable"} or ("contents" in entry) == ("unreadable" in entry):
                raise h.HarnessError("invalid file in a world")
            files[text(entry["name"])] = File(
                text(entry["contents"]) if "contents" in entry else None, entry.get("writable", True))
        world = cls(text(data["stdin"]), tuple(text(a) for a in data["args"]), files,
                    text(data["stdout"]), text(data["stderr"]))
        # The exact form, so that `1` is not `true` and the order is right.
        if gate._canonical(world.json()) != gate._canonical(data) or not all(map(valid_name, files)):
            raise h.HarnessError("a world is not in its one JSON form")
        return world


# ---- Programs

# Steps with nothing inside. `a` and `b` are integers and `s` a text.
DATA = ("add", "sub", "mul", "div", "mod", "len", "at", "slice", "prefix", "suffix",
        "eq", "lt", "digit", "byte", "bytes", "unit")
IO = ("read-line", "read-all", "out", "err", "out-text", "arg-count", "arg", "arg-n",
      "read-file", "read-named", "write-file", "write-named")
# Forms with steps inside: `body`, and `other` for a second quotation.
ONE = ("call", "dip", "word", "captured", "quoted", "generic", "each-line", "each-arg",
       "repeat", "recurse")
TWO = ("compose", "if-less", "if-line", "if-file")
CONTROL = ONE + TWO
OPS = (*IO, *CONTROL, *DATA)

EFFECT = ("(forall ρ; ρ w:World^linear n:Int t:Text{} -- ρ w:World^linear n:Int t:Text)")


def quoted(text: bytes) -> str:
    """A text literal."""
    escapes = {"\\": "\\\\", '"': '\\"', "\n": "\\n", "\r": "\\r", "\t": "\\t"}
    return '"' + "".join(escapes.get(c, c) for c in text.decode("utf-8")) + '"'


@dataclasses.dataclass(frozen=True)
class Step:
    op: str
    a: int = 0
    b: int = 0
    s: bytes = b""
    body: tuple[Step, ...] = ()
    other: tuple[Step, ...] = ()

    def validate(self, depth: int = 0) -> None:
        if self.op not in OPS or depth > MAX_DEPTH:
            raise h.HarnessError("invalid generated step")
        h.bounded_int(self.a, h.MIN_INT, h.MAX_INT, "step.a")
        h.bounded_int(self.b, h.MIN_INT, h.MAX_INT, "step.b")
        if self.op in ("repeat", "recurse") and self.a > 3:
            raise h.HarnessError("a loop runs at most three times")
        try:
            if len(self.s) > MAX_BYTES or any(ord(c) < 32 and c not in "\n\r\t" for c in self.s.decode("utf-8")):
                raise h.HarnessError("a text literal cannot hold this")
        except UnicodeDecodeError as error:
            raise h.HarnessError("a text literal is UTF-8") from error
        if (self.body and self.op not in CONTROL) or (self.other and self.op not in TWO):
            raise h.HarnessError("steps inside a step that takes none")
        for step in (*self.body, *self.other):
            step.validate(depth + 1)

    @property
    def size(self) -> int:
        return 1 + sum(step.size for step in (*self.body, *self.other))

    @property
    def weight(self) -> int:
        return abs(self.a) + abs(self.b) + len(self.s) + sum(
            step.weight for step in (*self.body, *self.other))

    def walk(self) -> Iterator[Step]:
        yield self
        for step in (*self.body, *self.other):
            yield from step.walk()

    def payload(self) -> dict[str, Any]:
        return {"op": self.op, "a": self.a, "b": self.b, "s": self.s.decode("utf-8"),
                "body": [step.payload() for step in self.body],
                "other": [step.payload() for step in self.other]}

    @classmethod
    def from_payload(cls, data: Any, depth: int = 0) -> Step:
        if not isinstance(data, dict) or set(data) != {"op", "a", "b", "s", "body", "other"} \
                or not isinstance(data["op"], str) or not isinstance(data["s"], str) \
                or not isinstance(data["body"], list) or not isinstance(data["other"], list) \
                or depth > MAX_DEPTH:
            raise h.HarnessError("invalid step fields")
        try:
            text = data["s"].encode("utf-8")
        except UnicodeEncodeError as error:
            raise h.HarnessError("invalid step text") from error
        return cls(data["op"], data["a"], data["b"], text,
                   *(tuple(cls.from_payload(item, depth + 1) for item in data[key])
                     for key in ("body", "other")))


class Source:
    """Renders steps, collecting the words they need."""

    def __init__(self) -> None:
        self.words: list[str] = []

    def steps(self, steps: tuple[Step, ...]) -> str:
        return " ".join(self.step(step) for step in steps)

    def define(self, extra: str, text: Callable[[str], str]) -> str:
        name = f"part{len(self.words)}"
        self.words.append("")
        self.words[int(name[4:])] = f": {name} {EFFECT.format(extra)}\n  {text(name)};"
        return name

    def step(self, step: Step) -> str:
        a, b, s, op = step.a, step.b, quoted(step.s), step.op
        counted = "locals { ok } { ok [ n 1 prim + ] [ n ] if %s }"
        plain = {
            "add": f"n {a} prim + t", "sub": f"n {a} prim - t", "mul": f"n {a} prim * t",
            "div": f"n {a} prim div t", "mod": f"n {a} prim mod t",
            "len": "t prim text.len t",
            "at": f"t {a} prim text.at t",
            "slice": f"n t {a} {b} prim text.slice",
            "prefix": f"n {s} t prim text.concat",
            "suffix": f"n t {s} prim text.concat",
            "eq": f"t {s} prim text.eq [ n 1 prim + ] [ n ] if t",
            "lt": f"t {s} prim text.lt [ n 1 prim + ] [ n ] if t",
            "digit": 'n t "0123456789" n 10 prim mod dup 1 prim + prim text.slice prim text.concat',
            "byte": "n t prim seq-int.empty n prim seq-int.push prim text.from-bytes prim text.concat",
            "unit": "unit { unit } 0 prim seq.at prim = [ n 1 prim + ] [ n ] if t",
            "bytes": "n t prim text.to-bytes prim text.from-bytes",
            "read-line": "prim io.read-line locals { line ok } { ok [ n 1 prim + ] [ n ] if line }",
            "read-all": "prim io.read-all locals { rest } { n t rest prim text.concat }",
            "out": "t prim io.write-out n t",
            "err": "t prim io.write-err n t",
            "out-text": f"{s} prim io.write-out n t",
            "arg-count": "prim io.arg-count t",
            "arg": f"{a} prim io.arg locals {{ x ok }} {{ ok [ n 1 prim + ] [ n ] if x }}",
            "arg-n": "n prim io.arg locals { x ok } { ok [ n 1 prim + ] [ n ] if x }",
            "read-file": f"{s} prim io.read-file locals {{ x ok }} {{ ok [ n 1 prim + ] [ n ] if x }}",
            "read-named": "t prim io.read-file locals { x ok } { ok [ n 1 prim + ] [ n ] if x }",
            "write-file": f"{s} t prim io.write-file " + counted % "t",
            "write-named": f"t {s} prim io.write-file " + counted % "t",
        }
        if op in plain:
            return f"locals {{ n t }} {{ {plain[op]} }}"
        body = self.steps(step.body)
        if op in TWO:
            other = self.steps(step.other)
            if op == "compose":
                return f"[ {body} ] [ {other} ] compose call"
            before = {
                "if-less": f"n t n {a} prim <",
                "if-line": "prim io.read-line locals { line ok } { n line ok }",
                "if-file": f"{s} prim io.read-file locals {{ x ok }} {{ n x ok }}",
            }[op]
            return f"locals {{ n t }} {{ {before} }} [ {body} ] [ {other} ] if"
        if op == "call":
            return f"[ {body} ] call"
        if op == "dip":
            return f"{a} [ {body} ] dip locals {{ n t x }} {{ n x prim + t }}"
        if op == "captured":
            return f"locals {{ w n t }} {{ [ w n t {body} ] call }}"
        if op == "quoted":
            return f"locals {{ n t }} {{ quote call n t }} {body}"
        if op == "word":
            return self.define("", lambda _: body)
        if op == "generic":
            # A quotation that captured the `World`, given to a generic word.
            name = f"part{len(self.words)}"
            self.words.append(f": {name}\n  (forall ρ T U; ρ x:T f:[ x:T -- y:U ]^linear -- ρ y:U)\n  call;")
            return (f"locals {{ n t }} {{ locals {{ w }} {{ n [ locals {{ m }} {{ m drop w }} ] {name} }} n t }} {body}")
        if op == "each-line":
            return self.define("", lambda name: (
                "locals { n t } { prim io.read-line locals { line ok } { n line ok } }\n"
                f"  [ {body} {name} ] [ ] if"))
        if op == "each-arg":
            return "0 " + self.define(" i:Int", lambda name: (
                "locals { n t i } { i prim io.arg locals { x ok } { n x ok }\n"
                f"  [ {body} i 1 prim + {name} ] [ ] if }}"))
        # `repeat` is a tail call and `recurse` is not: the steps come after it.
        return f"{a} " + self.define(" k:Int", lambda name: (
            "locals { k } { k 0 prim >\n  [ " + (f"{body} k 1 prim - {name}" if op == "repeat"
                                                  else f"k 1 prim - {name} {body}") + " ] [ ] if }"))


class Meaning:
    """What the steps do to `World n t`, worked out here and not by Firth."""

    def __init__(self, world: World) -> None:
        self.world, self.n, self.t = world, 0, b""
        self.work = 0

    def spend(self, amount: int) -> None:
        self.work += amount
        if self.work > MAX_WORK:
            raise h.TooMuchWork("the case asks too much of the oracle")

    def arithmetic(self, name: str, left: int, right: int) -> int:
        return h.primitive(name, left, right)

    def flagged(self, result: tuple[bytes, bool]) -> None:
        text, ok = result
        self.count(ok)
        self.t = text

    def count(self, ok: bool) -> None:
        if ok:
            self.n = self.arithmetic("+", self.n, 1)

    def run(self, steps: tuple[Step, ...]) -> None:
        for step in steps:
            self.step(step)

    def step(self, step: Step) -> None:
        a, b, s, op, world = step.a, step.b, step.s, step.op, self.world
        self.spend(1 + len(self.t) + len(s))
        if op in ("add", "sub", "mul", "div", "mod"):
            self.n = self.arithmetic({"add": "+", "sub": "-", "mul": "*"}.get(op, op), self.n, a)
        elif op == "len":
            self.n = len(self.t)
        elif op == "at":
            if not 0 <= a < len(self.t):
                raise h.Fault((self.t, a))
            self.n = self.t[a]
        elif op == "slice":
            if not 0 <= a <= b <= len(self.t):
                raise h.Fault((self.t, a, b))
            self.t = self.t[a:b]
        elif op == "prefix":
            self.t = s + self.t
        elif op == "suffix":
            self.t += s
        elif op in ("eq", "lt"):
            # Python compares bytes as 0 to 255, a proper prefix first.
            self.count(self.t == s if op == "eq" else self.t < s)
        elif op == "unit":
            self.count(True)  # `Unit` has one value
        elif op == "digit":
            self.t += b"%d" % (self.n % 10)
        elif op == "byte":
            if not 0 <= self.n <= 255:
                raise h.Fault(([self.n],))
            self.t += bytes([self.n])
        elif op == "bytes":
            pass
        elif op == "read-line":
            self.flagged(world.read_line())
        elif op == "read-all":
            self.t += world.read_all()
        elif op == "out":
            world.write_out(self.t)
        elif op == "err":
            world.write_err(self.t)
        elif op == "out-text":
            world.write_out(s)
        elif op == "arg-count":
            self.n = world.arg_count()
        elif op == "arg":
            self.flagged(world.arg(a))
        elif op == "arg-n":
            self.flagged(world.arg(self.n))
        elif op == "read-file":
            self.flagged(world.read_file(s))
        elif op == "read-named":
            self.flagged(world.read_file(self.t))
        elif op == "write-file":
            self.count(world.write_file(s, self.t))
        elif op == "write-named":
            self.count(world.write_file(self.t, s))
        elif op in ("call", "word", "captured", "quoted", "generic"):
            self.run(step.body)
        elif op == "dip":
            self.run(step.body)
            self.n = self.arithmetic("+", self.n, a)
        elif op == "compose":
            self.run(step.body)
            self.run(step.other)
        elif op == "if-less":
            self.run(step.body if self.n < a else step.other)
        elif op in ("if-line", "if-file"):
            self.t, ok = world.read_line() if op == "if-line" else world.read_file(s)
            self.run(step.body if ok else step.other)
        elif op == "each-line":
            while True:
                self.spend(1)
                self.t, ok = world.read_line()
                if not ok:
                    break
                self.run(step.body)
        elif op == "each-arg":
            index = 0
            while True:
                self.spend(1)
                self.t, ok = world.arg(index)
                if not ok:
                    break
                self.run(step.body)
                index += 1
        elif op in ("repeat", "recurse"):
            for _ in range(max(0, a)):
                self.spend(1)
                self.run(step.body)
        else:
            raise h.HarnessError(f"no expected meaning for {op}")


@dataclasses.dataclass(frozen=True)
class Expected:
    status: str
    # The whole stack of a success, and the faulting primitive's operands,
    # which are the top of the stack, at a fault.
    stack: tuple[Any, ...]
    world: World


@dataclasses.dataclass(frozen=True)
class Case:
    generator: ClassVar[str] = VERSION
    # A starting stack of a program over a world holds the `World` alone, which
    # the request states apart from it.
    stack: ClassVar[list] = []
    seed: int
    index: int
    steps: tuple[Step, ...]
    world: World
    # The program returns an exit status, so `firth run` can run it. Otherwise
    # it leaves its number and its text.
    status: bool
    fuel: int = FUEL

    def validate(self) -> None:
        h.bounded_int(self.seed, 0, 2**64 - 1, "seed")
        h.bounded_int(self.index, 0, 1000000, "index")
        h.bounded_int(self.fuel, 0, gate.MAX_FUEL, "fuel")
        if type(self.status) is not bool:
            raise h.HarnessError("case flags must be Boolean")
        if sum(step.size for step in self.steps) > MAX_STEPS:
            raise h.HarnessError("case exceeds the generation bounds")
        for step in self.steps:
            step.validate()

    @property
    def source(self) -> str:
        source = Source()
        body = "\n  ".join(source.step(step) for step in self.steps)
        output, end = (("status:Int", "locals { n t } { n 64 prim mod }") if self.status
                       else ("n:Int t:Text", ""))
        return "\n".join([f": main\n  (w:World^linear -- w:World^linear {output})",
                          f'  0 ""\n  {body}\n  {end};', *source.words]) + "\n"

    @property
    def expected(self) -> Expected:
        meaning = Meaning(self.world.copy())
        try:
            meaning.run(self.steps)
        except h.Fault as fault:
            return Expected("trap", fault.operands, meaning.world)
        return Expected("success", (meaning.n % 64,) if self.status else (meaning.n, meaning.t),
                        meaning.world)

    @property
    def features(self) -> list[str]:
        return sorted({step.op for top in self.steps for step in top.walk()}
                      | ({"real-host"} if runs_on_the_real_host(self) else set()))

    @property
    def complexity(self) -> tuple[int, int, int]:
        world = self.world
        return (sum(step.size for step in self.steps), len(world.files) + len(world.args),
                sum(step.weight for step in self.steps) + len(world.stdin)
                + sum(map(len, world.args))
                + sum(len(name) + len(file.contents or b"") for name, file in world.files.items()))

    def payload(self) -> dict[str, Any]:
        return {"seed": self.seed, "index": self.index, "status": self.status, "fuel": self.fuel,
                "steps": [step.payload() for step in self.steps], "world": self.world.json()}

    @classmethod
    def from_payload(cls, data: Any) -> Case:
        if not isinstance(data, dict) or set(data) != {"seed", "index", "status", "fuel", "steps", "world"} \
                or not isinstance(data["steps"], list):
            raise h.HarnessError("invalid case recipe fields")
        case = cls(data["seed"], data["index"], tuple(Step.from_payload(item) for item in data["steps"]),
                   World.from_json(data["world"]), data["status"], data["fuel"])
        case.validate()
        case.expected  # refuses a case that is too much work, before it is run
        return case

    def reductions(self) -> Iterator[Case]:
        for steps in smaller(self.steps):
            yield dataclasses.replace(self, steps=steps)
        world = self.world
        for name in world.files:
            yield dataclasses.replace(self, world=dataclasses.replace(
                world, files={other: file for other, file in world.files.items() if other != name}))
        for index in range(len(world.args)):
            yield dataclasses.replace(self, world=dataclasses.replace(
                world, args=world.args[:index] + world.args[index + 1:]))
        for stdin in (b"", world.stdin[len(world.stdin) // 2:], world.stdin[:len(world.stdin) // 2]):
            yield dataclasses.replace(self, world=dataclasses.replace(world, stdin=stdin))
        for name, file in world.files.items():
            if file.contents:
                yield dataclasses.replace(self, world=dataclasses.replace(
                    world, files={**world.files, name: dataclasses.replace(file, contents=b"")}))


def smaller(steps: tuple[Step, ...]) -> Iterator[tuple[Step, ...]]:
    """The steps with one left out, one replaced by what is inside it, or one
    made smaller."""
    for index, step in enumerate(steps):
        before, after = steps[:index], steps[index + 1:]
        yield before + after
        for inside in (step.body, step.other):
            if inside:
                yield before + inside + after
        for field in ("body", "other"):
            for inside in smaller(getattr(step, field)):
                yield before + (dataclasses.replace(step, **{field: inside}),) + after
        for field in ("a", "b"):
            value = getattr(step, field)
            for lower in {0, h.half(value)} - {value}:
                yield before + (dataclasses.replace(step, **{field: lower}),) + after
        if step.s:
            yield before + (dataclasses.replace(step, s=b""),) + after


# ---- Generation

NAMES = (b"a", b"b.txt", b"ro.txt", b"secret", "é".encode(), b"\xff\xfe", b"locked")
TEXTS = (b"", b"a", b"b.txt", b"x\n", b"one two", b"\r\n", "é\n".encode(), b'"\\\t', b"ro.txt",
         b"no such file", b"0123456789")
CONTENTS = (b"", b"x\n", b"one\ntwo\n", b"no newline", b"\x00\xff\r\n", "é".encode())
LINES = (b"a", b"", b"b.txt", b"one two", b"\r", b"\xff\x80", b"x\x00y", "é".encode(), b"y" * 300)


def random_world(rng: random.Random) -> World:
    stdin = b"".join(rng.choice(LINES) + b"\n" for _ in range(rng.randrange(4)))
    if rng.randrange(2):
        stdin += rng.choice(LINES)  # a last line without a newline
    files = {}
    for name in rng.sample(NAMES, rng.randrange(5)):
        kind = {b"ro.txt": "read-only", b"secret": "unreadable", b"locked": "closed"}.get(name, "open")
        files[name] = {"read-only": File(rng.choice(CONTENTS), False), "unreadable": File(None),
                       "closed": File(None, False), "open": File(rng.choice(CONTENTS))}[kind]
    args = tuple(rng.choice((b"", b"-l", b"b.txt", b"ro.txt", "é".encode(), b"\xfe", b"a b\n"))
                 for _ in range(rng.randrange(4)))
    return World(stdin, args, files)


def random_step(rng: random.Random, op: str, world: World, depth: int, budget: list[int]) -> Step:
    def number(low: int, high: int) -> int:
        return rng.choice(h.EDGES) if rng.randrange(25) == 0 else rng.randrange(low, high + 1)

    def inside() -> tuple[Step, ...]:
        steps = []
        for _ in range(rng.randrange(1, 4)):
            if budget[0] <= 0:
                break
            budget[0] -= 1
            group = rng.choice((IO, IO, DATA, CONTROL if depth + 1 < MAX_DEPTH else IO))
            steps.append(random_step(rng, rng.choice(group), world, depth + 1, budget))
        return tuple(steps)

    a, b, s = number(-9, 40), 0, rng.choice(TEXTS)
    if op in ("arg", "repeat", "recurse"):
        a = rng.randrange(-1, 4)
    elif op == "at":
        a = rng.randrange(-1, 4) if rng.randrange(4) == 0 else 0
    elif op == "slice":
        # Mostly within the text, since a fault ends the program.
        a, b = (0, rng.randrange(3)) if rng.randrange(4) else (rng.randrange(-1, 4), rng.randrange(4))
    elif op in ("read-file", "write-file", "if-file"):
        there = [name for name in world.files if name != b"\xff\xfe"]
        s = rng.choice(there) if there and rng.randrange(3) else rng.choice((b"", b"new", b"b.txt", "é".encode()))
    if op == "div" or op == "mod":
        a = a or (0 if rng.randrange(4) == 0 else 7)
    return Step(op, a, b, s, inside() if op in CONTROL else (), inside() if op in TWO else ())


def generate(seed: int, index: int, size: int = 6, fuel: int = FUEL) -> Case:
    h.bounded_int(seed, 0, 2**64 - 1, "seed")
    h.bounded_int(index, 0, 1000000, "index")
    h.bounded_int(size, 1, 24, "size")
    rng = random.Random(int.from_bytes(hashlib.sha256(f"{VERSION}:{seed}:{index}".encode()).digest(), "big"))
    world = random_world(rng)
    # What is left for the steps inside others, less one for the last `out`.
    budget = [min(MAX_STEPS - 1, 3 * size) - size]
    # One rotating step gives every step a place in each block of cases, and
    # the program always ends by showing what it holds.
    rotating = (*IO, *CONTROL)
    ops = [rng.choice((*IO, *IO, *DATA, *CONTROL)) for _ in range(rng.randrange(size))]
    ops.insert(rng.randrange(len(ops) + 1), rotating[index % len(rotating)])
    steps = [random_step(rng, op, world, 0, budget) for op in ops]
    case = Case(seed, index, (*steps, Step("out")), world, bool(index % 2), fuel)
    case.validate()
    return case


def fixed() -> list[Case]:
    """Cases that every campaign runs besides the generated ones: rules of the
    table that the generated cases of CI's seeds do not reach. Each returns a
    status, so it runs on the real host too."""
    out = Step("out")
    line = (Step("each-line", body=(out,)),)
    programs = (
        # A file that the program adds, written again and then read.
        ((Step("suffix", s=b"1"), Step("write-file", s=b"new"), Step("suffix", s=b"2"),
          Step("write-file", s=b"new"), Step("read-file", s=b"new"), out), World()),
        # A name with a zero byte, which a text literal cannot hold.
        ((Step("suffix", s=b"a"), Step("byte"), Step("write-named", s=b"x"), Step("read-named"), out),
         World(files={b"a": File(b"old")})),
        (line, World(b"one\r\n\r\ntwo\r")),
        (line, World(b"x\x00y\n\x00\nz\x00")),
        # The name is the byte 255 alone, which is not UTF-8.
        ((Step("add", 255), Step("byte"), Step("read-named"), out), World(files={b"\xff": File(b"found")})),
        # Arguments that are not UTF-8, and U+FFFD itself.
        ((Step("each-arg", body=(out,)),), World(args=(b"a\xff", b"", b"\xef\xbf\xbd", b"\xfe\xc0"))),
    )
    return [Case(0, 900_000 + index, steps, world, True) for index, (steps, world) in enumerate(programs)]


# ---- Running a case on the executors

def encode(value: Any) -> dict[str, Any]:
    """The portable form of a value of the oracle."""
    if type(value) is bytes:
        return {"kind": "literal", "literal": {"type": "text", "value": gate.text_json(value)}}
    if type(value) is list:
        return {"kind": "literal", "literal": {"type": "seq-int", "value": value}}
    return h.encode([value])[0]


def judge(name: str, observation: dict[str, Any], expected: Expected) -> str | None:
    """What is wrong with one executor's observation, by the oracle."""
    want = {"status": expected.status,
            "trap": None if expected.status == "success" else "primitive-fault",
            "world_observation": {"states": [expected.world.json()]}}
    got = {key: observation.get(key) for key in want}
    stack = [encode(value) for value in expected.stack]
    observed = observation.get("stack")
    if expected.status == "success":
        want["stack"], got["stack"] = [{"kind": "world"}, *stack], observed
    else:
        # What lies under the operands of a fault depends on the locals and
        # quotations around it, which the oracle does not model. The
        # comparison of the executors covers it.
        want["operands"] = stack
        got["operands"] = observed[-len(stack):] if isinstance(observed, list) else observed
    for key in want:
        if gate._canonical(got[key]) != gate._canonical(want[key]):
            return f"{name}: {key}: expected {gate._canonical(want[key])}, observed {gate._canonical(got[key])}"
    return None


def verdict(expected: Expected, reference: dict[str, Any], target: dict[str, Any],
            production: dict[str, Any], semantics: dict[str, Any], fuel: int) -> h.Result:
    """Compare the four executors with each other, then each with the oracle.

    A difference between executors keeps its own class, and its detail names
    the executors that the oracle finds wrong.
    """
    stack = reference.get("stack")
    if isinstance(stack, list):
        # The reference's final stack shows the state of the `World`; the
        # others show that it is there and state it in `world_observation`.
        states = [value["state"] for value in stack
                  if isinstance(value, dict) and value.get("kind") == "world" and "state" in value]
        observed = reference.get("world_observation")
        if states and gate._canonical({"states": states}) != gate._canonical(observed):
            return h.Result("invalid-observation", detail="reference: two different states of the world")
        reference = {**reference, "stack": [
            {"kind": "world"} if isinstance(value, dict) and value.get("kind") == "world" else value
            for value in stack]}
    result = h.compare(reference, target, fuel, worlds=True)
    if result.kind == "runtime-trap" and result.traps == ("primitive-fault", "primitive-fault"):
        result = h.Result("expected-trap", traps=result.traps, trace_comparison=result.trace_comparison)
    if result.kind in h.PASSING:
        try:
            executors.compare(target, production)
        except (executors.Mismatch, KeyError, TypeError) as error:
            result = h.Result("production-mismatch", detail=str(error), traps=result.traps)
    if result.kind in h.PASSING:
        try:
            gate.compare_target_semantics(target, semantics, "case")
            # The gate's comparison leaves the state of the world out.
            gate.validate_worlds(semantics.get("world_observation"), target["world_observation"], "case")
        except gate.GateError as error:
            result = h.Result("semantics-mismatch", detail=str(error), traps=result.traps)
    if result.kind == "bounded-fuel-inconclusive":
        return result
    wrong = [text for text in (judge(name, observation, expected) for name, observation in (
        ("reference", reference), ("conformance", target), ("production", production),
        ("semantics", semantics))) if text]
    if result.kind not in h.PASSING:
        result.detail = "; ".join([result.detail, *wrong])
        return result
    return h.Result("oracle-mismatch", "oracle", "; ".join(wrong), traps=result.traps) if wrong else result


# Bugs planted into what the executors are given, to show that the campaign
# finds them (rule 9). Each is a change to the source that the executors named
# run; the oracle still reads the case as it was generated.
DROP_NEWLINE = """: planted
  (forall ρ; ρ w:World^linear -- ρ w:World^linear line:Text ok:Bool)
  prim io.read-line locals { line ok }
  { line prim text.len locals { n }
    { 0 n prim < [ line n 1 prim - prim text.at 10 prim = ] [ false ] if
      [ line 0 n 1 prim - prim text.slice ] [ line ] if } ok };
"""
EVERY = ("reference", "target", "production", "semantics")


def planted(old: str, new: str, words: str = "") -> Callable[[str], str]:
    return lambda source: source.replace(old, new) + (words if old in source else "")


PLANTS: dict[str, tuple[tuple[str, ...], Callable[[str], str]]] = {
    "read-drops-newline": (EVERY, planted("prim io.read-line", "planted", DROP_NEWLINE)),
    "write-to-other-stream": (EVERY, planted("prim io.write-err", "prim io.write-out")),
    "production-write-to-other-stream": (("production",), planted("prim io.write-err", "prim io.write-out")),
}


def plain_name(name: bytes) -> bool:
    """A name that means one file of the directory a program runs in: not a
    path, and not a name that the system reads in its own way. (The oracle
    knows that an invalid name is no file, so a program may use one.)"""
    return b"/" not in name and name not in (b".", b"..") and len(name) < 200


# Where `firth run` finds the bytes of an argument that Lean cannot show it.
COMMAND_LINE = Path("/proc/self/cmdline")


def runs_on_the_real_host(case: Case) -> bool:
    """Whether a run in a new directory can be compared with the oracle."""
    expected = case.expected
    # Root may read and write whatever the mode says.
    modes = os.name == "posix" and os.geteuid() != 0
    plain = all(modes or (file.contents is not None and file.writable) for file in case.world.files.values())
    # A file that can be written but not read keeps its mode (target-spec).
    kept = all(file.contents is not None or expected.world.files[name] == file
               for name, file in case.world.files.items())
    # No system passes a zero byte in an argument.
    passed = all(0 not in arg for arg in case.world.args)
    # Without the command line `firth run` refuses an argument that is not
    # UTF-8 or holds U+FFFD (docs/getting-started.md).
    if not COMMAND_LINE.exists():
        passed = passed and all("\ufffd" not in arg.decode("utf-8", "replace") for arg in case.world.args)
    # The names of the files too: a saved case may name one it never uses.
    names = expected.world.names | set(case.world.files)
    # `firth run` starts with nothing written.
    fresh = case.world.stdout == case.world.stderr == b""
    return case.status and fresh and plain and kept and passed and all(map(plain_name, names))


class Executor:
    def __init__(self, plant: str | None = None, timeout: float = 30) -> None:
        self.sides, self.change = PLANTS[plant] if plant else ((), lambda source: source)
        self.plant, self.timeout = plant, timeout

    def __call__(self, case: Case) -> h.Result:
        case.validate()
        records: list[dict[str, Any]] = []
        stage = "elaborate"

        def call(name: str, command: tuple[str, ...], request: dict[str, Any]) -> dict[str, Any]:
            nonlocal stage
            stage = name
            record = h.invoke(command, {"request_id": "differential", **request}, workspace, self.timeout)
            record["stage"] = name
            records.append(record)
            return record["response"]

        def build(source: str) -> tuple[dict[str, Any], dict[str, Any]]:
            """What the elaborator says of a source, and its target program."""
            text = {"source_path": "case.firth", "source_text": source, "language_version": gate.LANGUAGE_VERSION}
            (workspace / "case.firth").write_text(source, encoding="utf-8")
            elaboration = call("elaborate", (str(gate.LEAN_BIN / "firthElaborate"),),
                               {**text, "gamma_version": gate.GAMMA_VERSION})
            gate.expect_status(elaboration, "success", "elaborate")
            compiled = call("compile", (str(gate.LEAN_BIN / "firthCompile"),), {
                "entry": "main", "checked_words": elaboration["checked_words"],
                "erased_word_types": elaboration["erased_word_types"], "gamma_version": gate.GAMMA_VERSION,
                "target_version": gate.TARGET_VERSION, "source": text})
            gate.expect_status(compiled, "success", "compile")
            return elaboration, compiled["target_program"]

        expected = case.expected  # refuses a case that is too much work, before it is run
        with tempfile.TemporaryDirectory(prefix="firth-world-diff-") as directory:
            workspace = Path(directory)
            world = case.world.json()
            try:
                right = build(case.source)
                wrong = build(self.change(case.source)) if self.plant else right
                given = {side: wrong if side in self.sides else right for side in EVERY}
                elaboration = given["reference"][0]
                dictionary = gate.checked_dictionary(elaboration)
                reference = call("reference", (str(gate.LEAN_BIN / "firthReferenceRun"),), {
                    "checked_kernel": {**dictionary["main"], "gamma_version": gate.GAMMA_VERSION},
                    "initial_stack": [{"kind": "world", "state": world}], "dictionary": dictionary,
                    "typing": gate.run_typing(elaboration, "main"),
                    "gamma_version": gate.GAMMA_VERSION, "fuel": case.fuel})

                def request(side: str) -> dict[str, Any]:
                    return {"target_program": given[side][1], "initial_stack": [], "world": world,
                            "image": {"image_version": gate.IMAGE_FORMAT_VERSION,
                                      "gamma_version": gate.TARGET_GAMMA_VERSION},
                            "gamma_version": gate.GAMMA_VERSION, "fuel": case.fuel}
                vm = (str(gate.VM_BINARY), "vm-run")
                target = call("target", vm, request("target"))
                production = call("production", vm, executors.production_request(request("production")))
                semantics = call("semantics", (str(gate.LEAN_BIN / "firthTargetRun"),), request("semantics"))
                stage = "compare"
                result = verdict(expected, reference, target, production, semantics, case.fuel)
                if result.kind in h.PASSING and runs_on_the_real_host(case):
                    stage = "real-host"
                    if different := real_run(case, workspace):
                        result = h.Result("real-host-mismatch", stage, different)
                result.records = records
                return result
            except h.AdapterError as error:
                error.record["stage"] = stage
                records.append(error.record)
                return h.Result(error.kind, stage, records=records)
            except gate.GateError as error:
                rejected = {"elaborate": "elaboration-rejected", "compile": "compiler-rejected"}
                return h.Result(rejected.get(stage, "adapter-schema-error"), stage, str(error), records)
            except (OSError, subprocess.TimeoutExpired, ValueError, TypeError, KeyError, IndexError,
                    RecursionError) as error:
                return h.Result("adapter-schema-error", stage, str(error), records)


# What `firth run` adds to standard error at a fault (target-spec, "Running a
# program"), after all that the program wrote.
FAULT_REPORT = re.compile(rb"firth: primitive-fault(/[a-z-]+)? at \S+@[0-9]+\n")


def real_run(case: Case, workspace: Path) -> str | None:
    """`firth run` in a new directory that holds the files of the world. What
    is wrong with it, by the oracle."""
    expected = case.expected
    place = workspace / "place"
    place.mkdir()
    for name, file in case.world.files.items():
        path = os.fsencode(place) + b"/" + name
        with open(path, "wb") as stream:
            stream.write(file.contents or b"")
        os.chmod(path, (0o444 if file.contents is not None else 0) | (0o200 if file.writable else 0))
    ran = subprocess.run([str(gate.LEAN_BIN / "firth"), "run", "--vm", str(gate.VM_BINARY),
                          str(workspace / "case.firth"), "--", *case.world.args], cwd=place,
                         input=case.world.stdin, capture_output=True, timeout=60, check=False)
    files: dict[bytes, File] = {}
    for name in os.listdir(os.fsencode(place)):
        path = os.fsencode(place) + b"/" + name
        mode = stat.S_IMODE(os.stat(path).st_mode)
        readable, writable = bool(mode & 0o400), bool(mode & 0o200)
        with open(path, "rb") if readable else open(os.devnull, "rb") as stream:
            files[name] = File(stream.read() if readable else None, writable)
    code, stderr = expected.stack[0] if expected.status == "success" else 70, ran.stderr
    if expected.status == "trap":
        written = len(expected.world.stderr)
        if not FAULT_REPORT.fullmatch(stderr[written:]):
            return f"real host: stderr: expected {expected.world.stderr!r} and a fault report, observed {stderr!r}"
        stderr = stderr[:written]
    for name, got, want in (("exit status", ran.returncode, code), ("stdout", ran.stdout, expected.world.stdout),
                            ("stderr", stderr, expected.world.stderr), ("files", files, expected.world.files)):
        if got != want:
            return f"real host: {name}: expected {want!r}, observed {got!r}"
    return None


# ---- The command line

def profile(plant: str | None = None) -> h.Profile:
    return h.Profile(Case, generate, lambda: Executor(plant),
                     "bounded campaign of programs over scripted worlds; not a proof", FUEL,
                     {"worlds": Path(__file__), "executor-agreement": Path(executors.__file__),
                      "firth": gate.LEAN_BIN / "firth"}, build, fixed)


def build() -> None:
    """The gate's toolchain, and `firth` for the real host."""
    gate.build_toolchain()
    gate.run([gate.shutil.which("lake") or "lake", "build", "firth"], cwd=h.ROOT, stdin=None,
             timeout=gate.BUILD_TIMEOUT_SECONDS)


def plant(argv: list[str]) -> int:
    """Run cases with a planted bug, and succeed only when one is caught in the
    way it must be: by the oracle for a bug of every executor, and by the
    comparison for a bug of one."""
    cli = argparse.ArgumentParser(prog="worlds.py plant")
    cli.add_argument("name", choices=sorted(PLANTS))
    cli.add_argument("--seed", type=int, default=0)
    cli.add_argument("--cases", type=int, default=24)
    cli.add_argument("--shrink-steps", type=int, default=32)
    args = cli.parse_args(argv)
    build()
    want = "oracle-mismatch" if PLANTS[args.name][0] == EVERY else "production-mismatch"
    execute = Executor(args.name)
    counts: dict[str, int] = {}
    for index in range(args.cases):
        case = generate(args.seed, index)
        if execute.change(case.source) == case.source:
            continue
        result = execute(case)
        counts[result.kind] = counts.get(result.kind, 0) + 1
        if result.kind == want:
            small, reduced, report = h.shrink(case, result, execute, args.shrink_steps)
            print(json.dumps({"status": "caught", "plant": args.name, "case": index, "kind": want,
                              "detail": reduced.detail, "source": small.source, "world": small.world.json(),
                              "shrinking": report, "outcomes": counts}, ensure_ascii=False))
            return 0
        if result.kind not in h.PASSING:
            break
    print(json.dumps({"status": "not caught", "plant": args.name, "outcomes": counts,
                      "detail": result.detail if counts else "no case has the primitive"}), file=sys.stderr)
    return 1


def main(argv: list[str] | None = None) -> int:
    argv = sys.argv[1:] if argv is None else argv
    return plant(argv[1:]) if argv[:1] == ["plant"] else h.main(argv, profile())


if __name__ == "__main__":
    raise SystemExit(main())
