#!/usr/bin/env python3
"""Differential test of `locals` erasure against un-erased locals semantics.

The elaborator erases `locals { a b } { ... }` into stack shuffles before the
checker sees the program, so a wrong shuffle that happens to type-check runs
and returns a wrong answer. This script generates random words that use
locals (nested blocks, repeated uses, uses inside quotations and `if`
branches, after `call`, `dip` and `compose`), runs each one through the whole
toolchain, and compares the result with a direct interpreter of the source in
which a local is a name bound to a value.

A generated program is built while it is executed on concrete inputs, so every
program runs without faults in the direct interpreter. The toolchain may
refuse a program only with a documented checker limit (`TOLERATED_REFUSALS`);
that is counted, not failed. Any other refusal of a generated program is a
failure, since every generated program runs, and a program the toolchain
accepts must give the same final stack.

With `--callbacks` each word also takes quotations, declared in its stack
effect, and runs them with other values and locals on the stack: directly,
under `dip`, composed, inside quotations it builds, and through the words of
`HELPERS`. It also runs a quotation chosen by an `if`, one that a
quotation it takes returns, and gives a word a quotation that returns a
closure over one of its own. A quotation given to one of those may take fewer values than the
word declares, or more. A program is then a word and an entry word that gives
it the quotations.

With `--branches` the words are mostly `if`s inside each other: each branch
uses its own choice of locals, some are used again after the `if`, some by
nothing, and values below the `if` are taken by either branch. Half the words
take a `^linear` quotation as a local and run it once on every path. Such a
word that builds no quotation of its own must compile without `quote` and
`compose`: its branches run where they are written and capture nothing.

With `--rows` a word's locals are used after words that run the quotations they
are given on the caller's stack and may leave more or fewer values there, or
other ones (`ROW_WORDS`): one whose output row is not its input row, one that
goes through a row between, one that returns a quotation at the row of the one
it was given, one that runs a quotation which another leaves, and one that
never returns, in a branch that is not taken. No other campaign has such words.

`--planted-bug` gives the toolchain a wrong body for one helper, `once` or
`later`, which still type-checks, and passes only when the comparison reports
it. With `--branches` the bug is `swapped-join`: the code after an `if` finds
two locals in each other's places when the false branch ran, as it would if
the branches left them in different orders. With `--rows` it is `lost-depth`:
the names of a block that follows a call of such a word are bound one place
off, so that each has another one's value, where all have one type.
"""
from __future__ import annotations

import argparse
import json
import random
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "tools" / "loop"))

import mvp_agent_gate as gate  # noqa: E402

MAX_DEPTH = 7
# The checker limits a generated program may hit: a local used after a
# quotation whose stack effect is unknown, and a hidden local the checker
# cannot reach. Every other refusal is an erasure or checker regression.
TOLERATED_REFUSALS = ("firth.elaboration.untracked-local", "firth.elaboration.hidden-local")
NAMES = ["a", "b", "c", "d", "e"]
# Quotations given to a word, by how many integers they take and leave.
CALLBACKS = {
    (1, 1): [[("lit", 2), ("prim", "+")], [("atom", "dup"), ("prim", "*")]],
    (2, 1): [[("prim", "-")], [("atom", "swap"), ("lit", 3), ("prim", "*"), ("prim", "+")]],
    (2, 2): [[("atom", "swap")], [("atom", "swap"), ("lit", 1), ("prim", "-")]],
    (1, 0): [[("atom", "drop")]],
    (0, 1): [[("lit", 7)]],
}


# Source items: ("lit", n), where `None` is `unit`, ("prim", op) ("atom", name) ("ref", name)
# ("quot", items) ("locals", names, items)


# Words that take quotations, `q` and then `p`: what each takes and leaves, the
# word's other inputs, its outputs and its body. Each but `only` runs them with
# other values, or locals still to be used, on the stack.
HELPERS = {
    "only": (((1, 1),), "x:Int", "r:Int", [("atom", "call")]),
    "once": (((1, 1),), "x:Int", "r:Int",
             [("locals", ["x", "q"], [("lit", 10), ("ref", "x"), ("ref", "q"), ("atom", "call"),
                                      ("prim", "-"), ("ref", "x"), ("prim", "+")])]),
    "twice": (((1, 1),), "x:Int", "r:Int s:Int",
              [("locals", ["x", "q"], [("ref", "x"), ("ref", "q"), ("atom", "call"),
                                       ("ref", "x"), ("lit", 1), ("prim", "+"), ("ref", "q"),
                                       ("atom", "call")])]),
    "pair": (((1, 1), (1, 1)), "x:Int", "r:Int s:Int",
             [("locals", ["x", "q", "p"], [("ref", "x"), ("ref", "q"), ("atom", "call"),
                                           ("ref", "x"), ("ref", "p"), ("atom", "call")])]),
    "merge": (((2, 1),), "x:Int y:Int", "r:Int",
              [("locals", ["x", "y", "q"],
                [("ref", "y"), ("ref", "x"), ("lit", 0), ("prim", "<"),
                 ("quot", [("ref", "x"), ("ref", "y"), ("ref", "q"), ("atom", "call")]),
                 ("quot", [("ref", "y"), ("ref", "x"), ("ref", "q"), ("word", "nested"),
                           ("ref", "y"), ("prim", "*")]),
                 ("atom", "if"), ("prim", "+")])]),
    "nested": (((2, 1),), "x:Int y:Int", "r:Int",
               [("locals", ["x", "y", "q"],
                 [("ref", "y"), ("ref", "x"),
                  ("quot", [("ref", "x"), ("prim", "+"), ("lit", 4), ("ref", "q"), ("atom", "call")]),
                  ("word", "once"), ("prim", "-")])]),
}
# The helpers whose first quotation runs with nothing between its inputs and
# the caller's stack, so that one that takes more than the helper declares
# finds the caller's values here as it does after erasure.
DIRECT = ("only", "pair")
# `once` with the operands of its subtraction swapped.
PLANTED = {"once": [("locals", ["x", "q"], [
    ("lit", 10), ("ref", "x"), ("ref", "q"), ("atom", "call"), ("atom", "swap"),
    ("prim", "-"), ("ref", "x"), ("prim", "+")])],
    "later": [("locals", ["x", "m"], [("lit", 3), ("ref", "x"), ("lit", 6), ("ref", "m"),
                                      ("atom", "call"), ("atom", "call"), ("atom", "swap"),
                                      ("prim", "-")])]}


# The type of a quotation that returns another, and the ones given for it.
MAKER = "[ n:Int -- g:[ a:Int -- r:Int ] ]"
MAKERS = [
    [("locals", ["n"], [("quot", [("ref", "n"), ("prim", "+")])])],
    [("locals", ["n"], [("quot", [("ref", "n"), ("atom", "swap"), ("prim", "-")])])],
    [("atom", "drop"), ("quot", [("atom", "dup"), ("prim", "*")])],
]
# A word that takes one, and runs what it returns with a value in the way.
LATER = [("locals", ["x", "m"], [("lit", 3), ("ref", "x"), ("lit", 6), ("ref", "m"),
                                 ("atom", "call"), ("atom", "call"), ("prim", "-")])]


# A word that returns a quotation with a value of its own in it.
ADDER = [("locals", ["n"], [("quot", [("ref", "n"), ("prim", "+")])])]


# Words that run what they are given on the caller's stack: the effect of each
# and its body.
ROW_WORDS = {
    "ap": ("(forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2)", [("atom", "call")]),
    "ap-more": ("(forall ρ ρ2; ρ x:Int f:[ ρ x:Int -- ρ2 ] -- ρ2 y:Int)", [("atom", "call"), ("lit", 6)]),
    "ap-less": ("(forall ρ ρ2; ρ f:[ ρ -- ρ2 x:Int ] -- ρ2)", [("atom", "call"), ("atom", "drop")]),
    "ap-times": ("(forall ρ ρ2; ρ n:Int f:[ ρ -- ρ2 ] -- ρ2)", [("locals", ["n", "f"], [
        ("ref", "n"), ("lit", 1), ("prim", "<"), ("quot", [("ref", "f"), ("word", "ap")]),
        ("quot", [("lit", 0), ("ref", "f"), ("word", "ap-times")]), ("atom", "if")])]),
    # Words with a local to use after a quotation of unknown effect.
    "ap-keep": ("(forall ρ ρ2; ρ i:Int f:[ ρ -- ρ2 ] -- ρ2 y:Int)", [("locals", ["i", "f"], [
        ("ref", "f"), ("word", "ap"), ("ref", "i")])]),
    "ap-sum": ("(forall ρ ρ2; ρ i:Int f:[ ρ -- ρ2 x:Int ] -- ρ2 y:Int)", [("locals", ["i", "f"], [
        ("ref", "i"), ("lit", 1), ("prim", "+"), ("locals", ["k"], [
            ("ref", "f"), ("word", "ap"), ("locals", ["x"], [
                ("ref", "x"), ("ref", "k"), ("prim", "-"), ("ref", "i"), ("prim", "+")])])])]),
    "chain": ("(forall ρ ρ2 ρ3; ρ f:[ ρ -- ρ2 ] g:[ ρ2 -- ρ3 ] -- ρ3)",
              [("atom", "swap"), ("atom", "dip"), ("atom", "call")]),
    "there-and-back": ("(forall ρ ρ2; ρ f:[ ρ -- ρ2 ] g:[ ρ2 -- ρ ] -- ρ)",
                       [("atom", "swap"), ("atom", "dip"), ("atom", "call")]),
    "same": ("(forall ρ ρ2; ρ f:[ ρ2 -- ρ2 ] -- ρ g:[ ρ2 -- ρ2 ])", []),
    "same-int": ("(forall ρ ρ2; ρ f:[ ρ2 x:Int -- ρ2 y:Int ] -- ρ g:[ ρ2 x:Int -- ρ2 y:Int ])", []),
    "ap-made": ("(forall ρ; ρ x:Int n:Int m:[ n:Int -- f:[ x:Int -- y:Int ] ] -- ρ y:Int)",
                [("atom", "call"), ("atom", "call")]),
    "stop": ("(forall ρ ρ2; ρ -- ρ2)", [("word", "stop")]),
}


def callback_type(shape: tuple[int, int]) -> str:
    takes = " ".join(f"a{n}:Int" for n in range(shape[0]))
    leaves = " ".join(f"r{n}:Int" for n in range(shape[1]))
    return " ".join(part for part in ("[", takes, "--", leaves, "]") if part)


def row_source() -> str:
    return "".join(f": {name} {effect}\n  {render(items)};\n" for name, (effect, items) in ROW_WORDS.items())


def helper_source(planted: str | None = None) -> str:
    wrong = {planted: PLANTED[planted]} if planted else {}
    return "".join(
        f": {name} (forall ρ; ρ {inputs} "
        + " ".join(f"{quotation}:{callback_type(shape)}" for quotation, shape in zip("qp", shapes))
        + f" -- ρ {outputs})\n  {render(wrong.get(name, body))};\n"
        for name, (shapes, inputs, outputs, body) in HELPERS.items()) + (
        f": later (forall ρ; ρ x:Int m:{MAKER} -- ρ r:Int)\n  {render(wrong.get('later', LATER))};\n")


@dataclass
class Closure:
    items: list
    env: dict


@dataclass
class Composed:
    first: object
    second: object


@dataclass
class Constant:
    value: object


# What `unit unit prim =` is taken to leave: the planted bug `unequal-units`
# makes it false.
UNITS_EQUAL = [True]


class Stuck(Exception):
    """The direct interpreter cannot run the program (it is not generated)."""


def run(items: list, stack: list, env: dict) -> None:
    for item in items:
        step(item, stack, env)


def pop(stack: list):
    if not stack:
        raise Stuck("underflow")
    return stack.pop()


def invoke(value, stack: list) -> None:
    if isinstance(value, Closure):
        run(value.items, stack, value.env)
    elif isinstance(value, Composed):
        invoke(value.first, stack)
        invoke(value.second, stack)
    elif isinstance(value, Constant):
        stack.append(value.value)
    else:
        raise Stuck("not a quotation")


def integer(value) -> int:
    if isinstance(value, bool) or not isinstance(value, int):
        raise Stuck("not an integer")
    return value


def step(item: tuple, stack: list, env: dict) -> None:
    kind = item[0]
    if kind == "lit":
        stack.append(item[1])
    elif kind == "ref":
        stack.append(env[item[1]])
    elif kind == "quot":
        stack.append(Closure(item[1], env))
    elif kind == "word":
        if item[1] == "stop":
            raise Stuck("never returns")
        run({"later": LATER, "adder": ADDER}.get(item[1]) or
            (HELPERS.get(item[1]) or ROW_WORDS[item[1]])[-1], stack, {})
    elif kind == "misplaced":
        pass  # where a planted bug leaves two values in each other's places
    elif kind == "locals":
        names = item[1]
        if len(stack) < len(names):
            raise Stuck("underflow")
        values = stack[len(stack) - len(names):]
        del stack[len(stack) - len(names):]
        run(item[2], stack, {**env, **dict(zip(names, values))})
    elif kind == "prim" and item[1] == "=" and stack[-2:] == [None, None]:
        stack[-2:] = UNITS_EQUAL  # `Unit` has one value
    elif kind == "prim":
        right, left = integer(pop(stack)), integer(pop(stack))
        stack.append({"+": left + right, "-": left - right, "*": left * right,
                      "<": left < right, "=": left == right, "<=": left <= right,
                      ">": left > right, ">=": left >= right}[item[1]])
    else:
        name = item[1]
        if name == "dup":
            value = pop(stack)
            stack += [value, value]
        elif name == "drop":
            pop(stack)
        elif name == "swap":
            top, below = pop(stack), pop(stack)
            stack += [top, below]
        elif name == "call":
            invoke(pop(stack), stack)
        elif name == "dip":
            quotation, kept = pop(stack), pop(stack)
            invoke(quotation, stack)
            stack.append(kept)
        elif name == "compose":
            second, first = pop(stack), pop(stack)
            stack.append(Composed(first, second))
        elif name == "quote":
            stack.append(Constant(pop(stack)))
        elif name == "if":
            otherwise, then, condition = pop(stack), pop(stack), pop(stack)
            if not isinstance(condition, bool):
                raise Stuck("not a boolean")
            invoke(then if condition else otherwise, stack)
        else:
            raise Stuck(name)


def literal(value) -> str:
    return "unit" if value is None else str(value)


def render(items: list) -> str:
    out = []
    for item in items:
        kind = item[0]
        if kind == "lit":
            out.append(literal(item[1]))
        elif kind == "prim":
            out.append(f"prim {item[1]}")
        elif kind == "misplaced":
            out.append("swap")
        elif kind in ("atom", "ref", "word"):
            out.append(item[1])
        elif kind == "quot":
            out.append(f"[ {render(item[1])} ]")
        else:
            out.append(f"locals {{ {' '.join(item[1])} }} {{ {render(item[2])} }}")
    return " ".join(part for part in out if part)


class Generator:
    """Builds a program while running it, choosing only steps that can run."""

    def __init__(self, rng: random.Random, callbacks: dict | None = None,
                 maker: str | None = None):
        self.rng = rng
        # The names of the word's quotations, with what each takes and leaves.
        self.callbacks = callbacks or {}
        # The name of its quotation that returns another, if it takes one.
        self.maker = maker

    def integers(self, count: int, env: dict) -> list:
        names = [name for name in sorted(env) if name not in self.callbacks
                 and name != self.maker and isinstance(env[name], int) and not isinstance(env[name], bool)]
        return [("ref", self.rng.choice(names)) if names and self.rng.random() < 0.7
                else ("lit", self.rng.randint(-9, 9)) for _ in range(count)]

    def callback(self, stack: list, env: dict, nesting: int) -> list:
        """Runs one of the word's quotations, on integers pushed for it."""
        rng = self.rng
        name = rng.choice(sorted(self.callbacks))
        shape = self.callbacks[name]
        given = self.integers(shape[0], env)
        way = rng.choice(["call", "call", "dip", "compose", "quoted", "word", "word",
                          "chosen", "chosen", "closure", "returned", "returned"])
        if way == "returned" and self.maker:
            made = [*self.integers(1, env), ("ref", self.maker), ("atom", "call")]
            if rng.random() < 0.5:
                return made + [("locals", ["h"], [*self.integers(1, env), ("ref", "h"),
                                                  ("atom", "call")])]
            return made + [*self.integers(1, env), ("atom", "swap"), ("atom", "call")]
        if way == "closure" and shape == (1, 1):
            body = [("atom", "drop"), ("ref", name)] if rng.random() < 0.4 else \
                [("locals", ["n"], [("quot", [("ref", "n"), ("prim", rng.choice("+-")),
                                              ("ref", name), ("atom", "call")])])]
            return given + [("quot", body), ("word", "later")]
        if way == "chosen":
            others = [("ref", other) for other, kind in self.callbacks.items() if kind == shape]
            branches = [("quot", [("ref", name)]),
                        ("quot", [rng.choice(others + [("quot", rng.choice(CALLBACKS[shape]))])])]
            rng.shuffle(branches)
            choice = [*self.integers(2, env), ("prim", "<"), *branches, ("atom", "if")]
            if rng.random() < 0.5:
                return choice + [("locals", ["h"], given + [("ref", "h"), ("atom", "call"),
                                                            *self.integers(1, env)])]
            return given + choice + [("atom", "call")]
        if way == "dip":
            return given + self.integers(1, env) + [("ref", name), ("atom", "dip")]
        if way == "compose" and nesting < 3:
            trial = stack + [0] * shape[1]
            rest = ("quot", self.body(trial, env, nesting))
            return given + [("ref", name), rest, ("atom", "compose"), ("atom", "call")]
        helpers = [key for key, helper in HELPERS.items() if helper[0][0] == shape]
        if way == "word" and helpers:
            helper = rng.choice(helpers)
            below = helper in DIRECT and bool(stack) and type_name(stack[-1]) == "Int"
            return given + [self.argument(name, shape, env, below and position == 0)
                            for position in range(len(HELPERS[helper][0]))] + [("word", helper)]
        if way == "quoted":
            return [("quot", given + [("ref", name), ("atom", "call")]), ("atom", "call")]
        return given + [("ref", name), ("atom", "call")]

    def argument(self, name: str, shape: tuple[int, int], env: dict, below: bool) -> tuple:
        """A quotation for a helper that declares `shape`, `name`'s: `name`
        itself, or one that runs it and takes as many values as declared,
        fewer, or, where there is an integer `below` them, one more."""
        rng = self.rng
        run_it = [("ref", name), ("atom", "call")]
        way = rng.choice(["itself", "itself", "same", "fewer", "fewer"] + ["more"] * 3 * below)
        if way == "itself":
            return ("ref", name)
        if way == "same":
            return ("quot", run_it + [*self.integers(1, env), ("prim", rng.choice("+-"))])
        if way == "more":
            change = [("atom", "swap"), *self.integers(1, env), ("prim", rng.choice("+-*")),
                      ("atom", "swap")]
            return ("quot", change + run_it if rng.random() < 0.5 else run_it + change)
        # It runs `name` on values of its own and keeps none of the results.
        aside = self.integers(shape[0], env) + run_it + [("atom", "drop")] * shape[1]
        return ("quot", (aside if rng.random() < 0.6 else [])
                + [("atom", "drop")] * (shape[0] - shape[1]))

    def other_branch(self, before: list, after: list, env: dict, nesting: int) -> list | None:
        """A branch of its own for an `if` run on `before`, that leaves values
        of the types of `after`, so that the two may reach to different depths.
        `None` when `after` holds a value that is not a literal's."""
        stack = list(before)
        return self.matched(self.body(stack, env, nesting), stack, after)

    def matched(self, items: list, stack: list, after: list) -> list | None:
        """`items`, which leave `stack`, made to leave the types of `after`."""
        have, want = [type_name(value) for value in stack], [type_name(value) for value in after]
        kept = 0
        while kept < min(len(have), len(want)) and have[kept] is not None and have[kept] == want[kept]:
            kept += 1
        if None in want[kept:]:
            return None
        items += [("atom", "drop")] * (len(have) - kept)
        for kind in want[kept:]:
            if kind == "Unit":
                items.append(("lit", None))
                continue
            items.append(("lit", self.rng.randint(-9, 9)))
            if kind == "Bool":
                items += [("lit", self.rng.randint(-9, 9)), ("prim", "<")]
        return items

    def sequence(self, stack: list, env: dict, budget: int, nesting: int) -> list:
        items: list = []
        for _ in range(self.rng.randint(1, budget)):
            chosen = self.choose(stack, env, nesting)
            if chosen is None:
                break
            for item in chosen:
                step(item, stack, env)
            items += chosen
        return items

    def body(self, stack: list, env: dict, nesting: int) -> list:
        """A quotation body generated on (and run against) `stack`."""
        return self.sequence(stack, env, 4, nesting + 1)

    def mutated(self, items: list) -> list:
        """Same shape and effect, different literals."""
        out = []
        for item in items:
            if item[0] == "lit" and item[1] is not None:
                out.append(("lit", self.rng.randint(-9, 9)))
            elif item[0] == "quot":
                out.append(("quot", self.mutated(item[1])))
            elif item[0] == "locals":
                out.append(("locals", item[1], self.mutated(item[2])))
            else:
                out.append(item)
        return out

    def choose(self, stack: list, env: dict, nesting: int):
        ints = [isinstance(v, int) and not isinstance(v, bool) for v in stack]
        usable = len(stack)
        options = []
        values = [name for name in sorted(env)
                  if name not in self.callbacks and name != self.maker]
        if len(stack) < MAX_DEPTH:
            options += ["lit", "unit"] + (["ref"] * 4 if values else [])
            if self.callbacks:
                options += ["callback"] * 5
        if usable >= 2 and ints[-1] and ints[-2]:
            options += ["arith", "compare"]
        if usable >= 2 and stack[-1] is None and stack[-2] is None:
            options += ["same", "same"]
        if usable:
            options += ["dup", "drop"] if len(stack) < MAX_DEPTH else ["drop"]
        if usable >= 2:
            options.append("swap")
        if nesting < 3:
            options += ["call", "compose"]
            if usable:
                options += ["dip", "quote", "locals", "locals"]
            if usable and isinstance(stack[-1], bool):
                options += ["if", "if"]
            if len(stack) < MAX_DEPTH:
                options.append("stored")
        if not options:
            return None
        pick = self.rng.choice(options)
        rng = self.rng
        if pick == "lit":
            return [("lit", rng.randint(-9, 9))]
        if pick == "unit":
            return [("lit", None)]
        if pick == "same":
            return [("prim", "=")]
        if pick == "ref":
            return [("ref", rng.choice(values))]
        if pick == "callback":
            return self.callback(stack, env, nesting)
        if pick == "arith":
            return [("prim", rng.choice("+-*"))]
        if pick == "compare":
            return [("prim", rng.choice(["<", "=", "<=", ">", ">="]))]
        if pick in ("dup", "drop", "swap"):
            return [("atom", pick)]
        if pick == "call":
            trial = list(stack)
            return [("quot", self.body(trial, env, nesting)), ("atom", "call")]
        if pick == "dip":
            trial = list(stack[:-1])
            return [("quot", self.body(trial, env, nesting)), ("atom", "dip")]
        if pick == "compose":
            trial = list(stack)
            first = self.body(trial, env, nesting)
            second = self.body(trial, env, nesting)
            return [("quot", first), ("quot", second), ("atom", "compose"), ("atom", "call")]
        if pick == "quote":
            return [("atom", "quote"), ("atom", "call")]
        if pick == "if":
            trial = list(stack[:-1])
            then = self.body(trial, env, nesting)
            otherwise = None
            if rng.random() < 0.5:
                otherwise = self.other_branch(stack[:-1], trial, env, nesting)
            if otherwise is None:
                otherwise = self.mutated(then)
            branches = [("quot", then), ("quot", otherwise)]
            rng.shuffle(branches)
            return [*branches, ("atom", "if")]
        if pick == "stored":
            # A quotation kept in a local and called later: its effect is not
            # known where it runs, so later uses of locals must be refused.
            trial = list(stack)
            inner = self.body(trial, env, nesting)
            name = rng.choice(NAMES)
            return [("quot", inner), ("locals", [name], [("ref", name), ("atom", "call")])]
        # A nested block binding the top values, possibly shadowing.
        count = rng.randint(1, min(3, usable))
        names = rng.sample(NAMES, count)
        trial = list(stack[:-count])
        inner_env = {**env, **dict(zip(names, stack[-count:]))}
        body = self.sequence(trial, inner_env, 5, nesting + 1)
        return [("locals", names, body)]


class Reusing(Generator):
    """Words with a quotation in a local that is used two or three times, with
    what the uses before left, other locals and itself on the stack. It is
    written there, with or without a local in it, returned by a word or by a
    quotation, or chosen by an `if`. With `planted`, a use leaves its result
    in the place of the value below it."""

    def __init__(self, rng: random.Random, planted: bool = False):
        super().__init__(rng)
        self.planted = planted

    def choose(self, stack: list, env: dict, nesting: int):
        if nesting < 3 and len(stack) < MAX_DEPTH and len(self.callbacks) < 2 and \
                self.rng.random() < 0.5 / (nesting + 1):
            return self.reused(stack, env, nesting)
        return super().choose(stack, env, nesting)

    def made(self, env: dict) -> tuple[tuple[int, int], list]:
        """A quotation, as what it takes and leaves and the items that push it."""
        rng = self.rng
        way = rng.choice(["written", "written", "capturing", "word", "quotation", "chosen"])
        if way == "capturing":
            return (1, 1), [("quot", [*self.integers(1, env), ("prim", rng.choice("+-*"))])]
        if way == "word":
            return (1, 1), [*self.integers(1, env), ("word", "adder")]
        if way == "quotation":
            return (1, 1), [*self.integers(1, env), ("quot", rng.choice(MAKERS)), ("atom", "call")]
        shape = rng.choice(sorted(CALLBACKS))
        if way == "chosen":
            return shape, [*self.integers(2, env), ("prim", "<"),
                           *(("quot", [("quot", body)]) for body in CALLBACKS[shape][:1] * 2), ("atom", "if")]
        return shape, [("quot", rng.choice(CALLBACKS[shape]))]

    def reused(self, stack: list, env: dict, nesting: int) -> list:
        shape, items = self.made(env)
        trial = list(stack)
        run(items, trial, env)
        name = "q" if "q" not in self.callbacks else "p"
        inner, body = {**env, name: trial.pop()}, []
        self.callbacks[name] = shape
        for _ in range(self.rng.randint(2, 3)):
            use = self.callback(trial, inner, nesting + 1)
            run(use, trial, inner)
            body += use
            if self.planted and [type_name(value) for value in trial[-2:]] == ["Int", "Int"]:
                body.append(("misplaced",))
            body += self.sequence(trial, inner, 2, nesting + 1)
        del self.callbacks[name]
        return [*items, ("locals", [name], body)]


class Rows(Generator):
    """Words that use locals after the words of `ROW_WORDS`."""

    def choose(self, stack: list, env: dict, nesting: int):
        if nesting < 3 and len(stack) < MAX_DEPTH and self.rng.random() < 0.5 / (nesting + 1):
            chosen = self.rowed(stack, env, nesting)
            if chosen is not None:
                return chosen
        return super().choose(stack, env, nesting)

    def rowed(self, stack: list, env: dict, nesting: int) -> list | None:
        rng = self.rng
        name = rng.choice([*ROW_WORDS, "ap", "ap", "chain"])
        after = list(stack)
        if name == "stop":
            # Another `if`, whose branch not taken stops. What follows the
            # `stop` is written for a stack that it left alone.
            taken = self.body(after, env, nesting)
            other = self.matched([("word", "stop")], list(stack), after)
            if other is None:
                return None
            condition = rng.random() < 0.5
            branches = [taken, other] if condition else [other, taken]
            return [("lit", 1), ("lit", 2 if condition else 0), ("prim", "<"),
                    *(("quot", branch) for branch in branches), ("atom", "if")]
        given = {"ap-more": 1, "ap-times": 1, "ap-keep": 1, "ap-sum": 1, "ap-made": 2}.get(name, 0)
        pushed = self.integers(given, env)
        taken = 1 if name in ("ap-more", "ap-made") else 0
        run(pushed[:taken], after, env)
        first = self.body(after, env, nesting)
        if name in ("ap-less", "ap-sum"):
            run(more := self.integers(1, env), after, env)
            first += more
        if name == "chain":
            return [("quot", first), ("quot", self.body(after, env, nesting)), ("word", name)]
        if name == "there-and-back":
            second = self.matched(self.body(after, env, nesting), after, stack)
            return None if second is None else [("quot", first), ("quot", second), ("word", name)]
        if name in ("same", "same-int", "ap-made"):
            # It must leave the types that it found, but may move their values.
            if name == "same-int":
                pushed = self.integers(1, env)
                after = [*stack]
                run(pushed, after, env)
                first = self.body(after, env, nesting)
            leaves = [*stack, 0] if name != "same" else stack
            first = self.matched(first, after, leaves)
            if first is None:
                return None
            if name == "ap-made":
                return [*pushed, ("quot", [("atom", "drop"), ("quot", first)]), ("word", name)]
            use = [*pushed, ("ref", "g"), ("atom", "call")] if rng.random() < 0.7 else \
                [*pushed, *self.integers(1, env), ("ref", "g"), ("atom", "dip")]
            return [("quot", first), ("word", name), ("locals", ["g"], use)]
        return [*pushed, ("quot", first), ("word", name)]

    def word(self, env: dict) -> list:
        """The body of a word's `locals` block, which names what a word of
        `ROW_WORDS` left at least once and then uses an earlier local."""
        rng, stack = self.rng, []
        items = self.sequence(stack, env, 2, 0)
        for _ in range(rng.randint(1, 2)):
            chosen = None
            while chosen is None:
                chosen = self.rowed(stack, env, 0)
            run(chosen, stack, env)
            items += chosen
            count = rng.randint(0, min(3, len(stack)))
            if not count:
                items += [("ref", rng.choice(sorted(env)))]
                stack.append(env[items[-1][1]])
                continue
            # A name for each value, and one of the locals from before.
            names = [f"v{n}" for n in range(count)]
            inner = {**env, **dict(zip(names, stack[len(stack) - count:]))}
            del stack[len(stack) - count:]
            uses = [("ref", rng.choice(sorted(env))), *(("ref", name) for name in names)]
            rng.shuffle(uses)
            run(uses, stack, inner)
            items.append(("locals", names, uses + self.sequence(stack, inner, 2, 1)))
        return items + self.sequence(stack, env, 2, 0)


def lost_depth(items: list, stack: list, env: dict) -> list:
    """`items`, which run on `stack`, with the names of each block just after a
    word of `ROW_WORDS` bound one place off, the last one to the lowest value.
    A block that binds values of several types is left, as the type checker
    could refuse it."""
    out, stack, before = [], list(stack), None
    for item in items:
        types = {type_name(value) for value in stack[-len(item[1]):]} if item[0] == "locals" else set()
        run([item], stack, env)
        if before and before[0] == "word" and before[1] in ROW_WORDS and len(types) == 1 and None not in types:
            item = ("locals", item[1][1:] + item[1][:1], item[2])
        out.append(item)
        before = item
    return out


def rows_program(rng: random.Random, index: int, planted: str | None = None):
    """Like `program`, for a word that `Rows` makes."""
    arity = rng.randint(1, 3)
    inputs = [random_input(rng) for _ in range(arity)]
    names = rng.sample(NAMES, arity)
    try:
        items = [("locals", names, Rows(rng).word(dict(zip(names, inputs))))]
        stack = list(inputs)
        run(items, stack, {})
    except (Stuck, RecursionError):
        return None
    types = [type_name(value) for value in stack]
    if None in types or any(isinstance(v, int) and abs(v) > 2**62 for v in stack):
        return None
    if planted:
        items = [("locals", names, lost_depth(items[0][2], [], dict(zip(names, inputs))))]
    takes = " ".join(f"i{n}:{type_name(value)}^many" for n, value in enumerate(inputs))
    leaves = " ".join(f"o{n}:{kind}^many" for n, kind in enumerate(types))
    source = f": w{index} (forall ρ; ρ {takes} -- ρ {leaves})\n  {render(items)};\n" + row_source()
    return source, inputs, stack, items


# What only a word that makes its own closures needs.
CLOSING = ("call", "dip", "compose", "quote")


class Branching(Generator):
    """Mostly `if`s. `linear` names a quotation local to run once on every
    path; `plain` leaves out every quotation but the branches."""

    def __init__(self, rng: random.Random, linear: str | None, plain: bool):
        super().__init__(rng, maker=linear)
        self.linear, self.plain = linear, plain

    def choose(self, stack: list, env: dict, nesting: int):
        if nesting < 3 and len(stack) < MAX_DEPTH and self.rng.random() < 0.45 / (nesting + 1):
            return self.branch(stack, env, nesting, False)
        for _ in range(30):
            chosen = super().choose(stack, env, nesting)
            if chosen is None or not self.plain or not self.closes(chosen):
                return chosen
        return None

    def closes(self, items: list) -> bool:
        return any(item[0] == "atom" and item[1] in CLOSING or item[0] == "locals" and self.closes(item[2])
                   for item in items if item != ("atom", "if"))

    def body(self, stack: list, env: dict, nesting: int) -> list:
        return self.sequence(stack, env, 3, nesting + 1)

    def spend(self, stack: list, env: dict) -> list:
        items = [*self.integers(1, env), ("ref", self.linear), ("atom", "call")]
        run(items, stack, env)
        return items

    def arm(self, stack: list, env: dict, nesting: int, spends: bool) -> list:
        if not spends:
            return self.body(stack, env, nesting)
        way = self.rng.random()
        if way < 0.35 and nesting < 2:
            items = self.branch(stack, env, nesting + 1, True)
            run(items, stack, env)
            return items
        if way < 0.7:
            return self.spend(stack, env) + self.body(stack, env, nesting)
        return self.body(stack, env, nesting) + self.spend(stack, env)

    def branch(self, stack: list, env: dict, nesting: int, spends: bool) -> list:
        """An `if` with its condition. With `spends`, each branch runs the
        linear quotation once."""
        rng = self.rng
        condition = [*self.integers(2, env), ("prim", rng.choice(["<", "=", ">="]))]
        after, below = list(stack), list(stack)
        first = self.arm(after, env, nesting, spends)
        second = self.matched(self.arm(below, env, nesting, spends), below, after)
        if second is None:
            second = self.mutated(first)
        branches = [("quot", first), ("quot", second)]
        rng.shuffle(branches)
        return [*condition, *branches, ("atom", "if")]

    def word(self, env: dict) -> list:
        """The body of a word's `locals` block."""
        rng, stack = self.rng, []
        items = self.sequence(stack, env, 3, 0)
        if self.linear:
            # The quotation is a local of an enclosing block half the time.
            if rng.random() < 0.5:
                spent = self.branch(stack, env, 0, True)
                run(spent, stack, env)
                items += spent
            else:
                name = rng.choice(NAMES)
                bound = self.integers(1, env)
                run(bound, stack, env)
                inner = {**env, name: stack.pop()}
                body = self.branch(stack, inner, 1, True)
                run(body, stack, inner)
                items += [*bound, ("locals", [name], body + self.sequence(stack, inner, 2, 1))]
        return items + self.sequence(stack, env, 5, 0)


def swapped(items: list, one: str, other: str) -> list:
    """`items` with the locals `one` and `other` in each other's places."""
    out = []
    for item in items:
        if item[0] == "ref":
            out.append(("ref", {one: other, other: one}.get(item[1], item[1])))
        elif item[0] == "quot":
            out.append(("quot", swapped(item[1], one, other)))
        elif item[0] == "locals" and one not in item[1] and other not in item[1]:
            out.append(("locals", item[1], swapped(item[2], one, other)))
        else:
            out.append(item)
    return out


def used(items: list) -> set:
    return {name for item in items for name in (
        [item[1]] if item[0] == "ref" else used(item[-1]) if item[0] in ("quot", "locals") else [])}


def swapped_join(body: list, names: list) -> list:
    """`body` with two of its block's locals, `names`, swapped after its first
    `if` that both are used after, when the false branch ran."""
    for index, item in enumerate(body):
        rest = body[index + 1:]
        live = [name for name in names if name in used(rest)]
        if item == ("atom", "if") and len(live) > 1:
            (_, then), (_, otherwise) = body[index - 2:index]
            return body[:index - 2] + [("quot", then + rest),
                                       ("quot", otherwise + swapped(rest, *live[:2])), item]
    return body


def branching_program(rng: random.Random, index: int, planted: str | None = None):
    """Like `program`, and whether the word may build closures."""
    arity = rng.randint(1, 4)
    inputs = [random_input(rng) for _ in range(arity)]
    names = rng.sample(NAMES, arity)
    linear = "h" if rng.random() < 0.5 else None
    given = rng.choice(CALLBACKS[(1, 1)])
    plain = rng.random() < 0.6
    env = dict(zip(names, inputs)) | ({linear: Closure(given, {})} if linear else {})
    try:
        body = Branching(rng, linear, plain).word(env)
        bound = names + ([linear] if linear else [])
        stack = list(inputs) + ([env[linear]] if linear else [])
        items = [("locals", bound, body)]
        run(items, stack, {})
    except (Stuck, RecursionError):
        return None
    types = [type_name(value) for value in stack]
    if None in types or any(isinstance(v, int) and abs(v) > 2**62 for v in stack):
        return None
    if planted:
        items = [("locals", bound, swapped_join(body, [n for n in names if env[n] is not None]))]
    takes = " ".join(f"i{n}:{type_name(value)}^many" for n, value in enumerate(inputs))
    leaves = " ".join(f"o{n}:{kind}^many" for n, kind in enumerate(types))
    taken = f" h:{callback_type((1, 1))}^linear" if linear else ""
    source = (f": w{index}{'-body' if linear else ''}\n  (forall ρ; ρ {takes}{taken} -- ρ {leaves})\n"
              f"  {render(items)};\n")
    if linear:
        source += f": w{index} (forall ρ; ρ {takes} -- ρ {leaves})\n  [ {render(given)} ] w{index}-body;\n"
    return source, inputs, stack, items, plain


def reusing_program(rng: random.Random, index: int, planted: str | None = None):
    """Like `program`, for a word that `Reusing` makes."""
    arity = rng.randint(1, 3)
    inputs = [random_input(rng) for _ in range(arity)]
    names = rng.sample(NAMES, arity)
    env = dict(zip(names, inputs))
    generator = Reusing(rng, planted is not None)
    try:
        stack: list = []
        body = generator.reused(stack, env, 0)
        run(body, stack, env)
        items = [("locals", names, body + generator.sequence(stack, env, 4, 0))]
        stack = list(inputs)
        run(items, stack, {})
    except (Stuck, RecursionError):
        return None
    types = [type_name(value) for value in stack]
    if None in types or any(isinstance(v, int) and abs(v) > 2**62 for v in stack):
        return None
    takes = " ".join(f"i{n}:{type_name(value)}^many" for n, value in enumerate(inputs))
    leaves = " ".join(f"o{n}:{kind}^many" for n, kind in enumerate(types))
    source = (f": w{index} (forall ρ; ρ {takes} -- ρ {leaves})\n  {render(items)};\n" + helper_source()
              + f": adder (forall ρ; ρ n:Int -- ρ f:{callback_type((1, 1))})\n  {render(ADDER)};\n")
    return source, inputs, stack, items


def random_input(rng: random.Random) -> int | None:
    return None if rng.random() < 0.15 else rng.randint(-9, 9)


def type_name(value) -> str | None:
    if value is None:
        return "Unit"
    if isinstance(value, bool):
        return "Bool"
    if isinstance(value, int):
        return "Int"
    return None


def program(rng: random.Random, index: int,
            callbacks: bool = False, planted: str | None = None) -> tuple[str, list, list, list] | None:
    arity = rng.randint(1, 3)
    inputs = [random_input(rng) for _ in range(arity)]
    names = rng.sample(NAMES, arity)
    stack = list(inputs)
    env = dict(zip(names, inputs))
    shapes = {name: rng.choice(sorted(CALLBACKS)) for name in ("f", "g")[:rng.randint(1, 2)]} \
        if callbacks else {}
    given = {name: rng.choice(CALLBACKS[shape]) for name, shape in shapes.items()}
    maker = "m" if callbacks and rng.random() < 0.5 else None
    if maker:
        given[maker] = rng.choice(MAKERS)
    env.update({name: Closure(items, {}) for name, items in given.items()})
    try:
        body = Generator(rng, shapes, maker).sequence([], env, 8, 0)
        items = [("locals", names + list(given), body)]
        stack = list(inputs) + [env[name] for name in given]
        run(items, stack, {})
    except (Stuck, RecursionError):
        return None
    types = [type_name(value) for value in stack]
    if None in types or any(isinstance(v, int) and v > 2**62 for v in stack):
        return None
    word = f"w{index}"
    takes = " ".join(f"i{n}:{type_name(value)}^many" for n, value in enumerate(inputs))
    leaves = " ".join(f"o{n}:{kind}^many" for n, kind in enumerate(types))
    taken = "".join(f" {name}:{callback_type(shape)}" for name, shape in shapes.items())
    taken += f" {maker}:{MAKER}" if maker else ""
    source = (
        f": {word + ('-body' if shapes else '')}\n  (forall ρ; ρ {takes}{taken} -- ρ {leaves})\n"
        f"  {render(items)};\n"
    )
    if shapes:
        source += (f": {word} (forall ρ; ρ {takes} -- ρ {leaves})\n  "
                   + " ".join(f"[ {render(body)} ]" for body in given.values())
                   + f" {word}-body;\n" + helper_source(planted))
    return source, inputs, stack, items


def refusal_code(error: gate.GateError) -> str | None:
    text = str(error)
    marker = "'code': '"
    if marker not in text:
        return None
    return text.split(marker, 1)[1].split("'", 1)[0]


def main(argv: list[str] | None = None) -> int:
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--seed", type=int, action="append", default=None)
    cli.add_argument("--cases", type=int, default=100, help="programs per seed")
    cli.add_argument("--callbacks", action="store_true",
                     help="give the generated words quotations to run")
    cli.add_argument("--branches", action="store_true",
                     help="generate words that are mostly `if`s using different locals")
    cli.add_argument("--reused", action="store_true",
                     help="generate words that use a quotation in a local more than once")
    cli.add_argument("--rows", action="store_true",
                     help="generate words that use locals after words that change the row")
    cli.add_argument("--planted-bug", nargs="?", const="once",
                     choices=[*sorted(PLANTED), "swapped-join", "misplaced-result", "unequal-units", "lost-depth"],
                     help="compile this helper (with --callbacks), the code after an `if` (with "
                          "--branches), a use of a quotation (with --reused) or a block after a word "
                          "that changes the row (with --rows) wrongly, or take two "
                          "units to differ (with none of them), and pass only if it is reported")
    cli.add_argument("--artifacts", type=Path, default=None,
                     help="directory to keep failing programs in")
    args = cli.parse_args(argv)
    if args.branches + args.callbacks + args.reused + args.rows > 1:
        cli.error("--branches, --callbacks, --reused and --rows are four campaigns")
    if args.planted_bug == "unequal-units":
        if args.branches or args.callbacks or args.reused or args.rows:
            cli.error("--planted-bug unequal-units is for the campaign with none of --callbacks, "
                      "--branches, --reused and --rows")
        UNITS_EQUAL[:] = [False]
    elif args.planted_bug and not {"swapped-join": args.branches, "misplaced-result": args.reused,
                                   "lost-depth": args.rows}.get(args.planted_bug, args.callbacks):
        cli.error("--planted-bug needs --callbacks, --branches for swapped-join, --reused for "
                  "misplaced-result, or --rows for lost-depth")
    seeds = args.seed or [0]
    gate.build_toolchain()
    counts = {"closed": 0, "agreed": 0, "refused": 0, "mismatched": 0, "errored": 0}
    refusals: dict[str, int] = {}
    for seed in seeds:
        rng = random.Random(seed)
        made = 0
        attempts = 0
        while made < args.cases and attempts < args.cases * 50:
            attempts += 1
            generated = branching_program(rng, made, args.planted_bug) if args.branches else \
                reusing_program(rng, made, args.planted_bug) if args.reused else \
                rows_program(rng, made, args.planted_bug) if args.rows else \
                program(rng, made, args.callbacks, args.planted_bug)
            if generated is None:
                continue
            made += 1
            source, inputs, expected, *_ = generated
            plain = args.branches and generated[-1]
            label = f"seed {seed} case {made - 1}"
            with tempfile.TemporaryDirectory(prefix="firth-locals-") as directory:
                path = Path(directory) / "case.firth"
                path.write_text(source, encoding="utf-8")
                try:
                    observation = gate.rebuild(
                        {"name": "locals", "entry": f"w{made - 1}", "source": str(path),
                         "source_path": "case.firth"},
                        Path(directory), stack=inputs,
                    )
                except gate.GateError as error:
                    code = refusal_code(error)
                    if code in TOLERATED_REFUSALS:
                        counts["refused"] += 1
                        refusals[code] = refusals.get(code, 0) + 1
                    else:
                        counts["errored"] += 1
                        print(f"ERROR {label}: {str(error)[:400]}\n{source}")
                        keep(args.artifacts, label, source, inputs, expected, str(error))
                    continue
            actual = [value["literal"].get("value") for value in observation["stack"]]
            if actual != expected:
                counts["mismatched"] += 1
                print(f"MISMATCH {label}: inputs {inputs}, locals semantics {expected}, "
                      f"toolchain {actual}\n{source}")
                keep(args.artifacts, label, source, inputs, expected, actual)
            elif plain and observation["closure_atoms"]:
                counts["closed"] += 1
                print(f"CLOSURE {label}: a word with no quotation but the branches of its `if`s "
                      f"compiles to `quote` or `compose`\n{source}")
            else:
                counts["agreed"] += 1
    print(json.dumps({"seeds": seeds, **counts, "refusals": refusals}, sort_keys=True))
    if args.planted_bug:
        if counts["mismatched"] and not counts["errored"]:
            print("the planted bug was reported")
            return 0
        print("the planted bug was not reported; the comparison proves nothing")
        return 1
    if counts["agreed"] == 0 or counts["agreed"] < counts["refused"]:
        print("most generated programs were refused; the test proves little")
        return 1
    return 1 if counts["mismatched"] or counts["errored"] or counts["closed"] else 0


def keep(directory: Path | None, label: str, source: str, inputs, expected, actual) -> None:
    if directory is None:
        return
    directory.mkdir(parents=True, exist_ok=True)
    name = label.replace(" ", "-")
    (directory / f"{name}.json").write_text(json.dumps(
        {"source": source, "inputs": inputs, "expected": expected, "actual": actual},
        indent=2, default=str), encoding="utf-8")


if __name__ == "__main__":
    raise SystemExit(main())
