---
id: dec.private-names
nodes: [firth.language.surface, firth.toolchain.elaborator, firth.toolchain.agent]
status: accepted
related: [dec.multi-file-imports, dec.standard-library-imports, dec.declared-data, dec.generic-words, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-23
---
# A name that a file does not export is its own

Approved by the coordinator under the delegation in
`dec.real-software-direction`.

## Context

`dec.multi-file-imports` made a program one dictionary in which every key is
the one its file gives it. Two files that define one key could not be in one
program "even when neither exports it". `std:text.firth`, on
`claude/stdlib-data` and not merged when this was written, has a private word
`text.space-start`. So a program that imports it and has a word of that name was
refused for a word of the library that it can neither see nor call, and a
library could not gain a helper without the risk of breaking a program
(`todo.private-names-clash`). Private records, variants and the words these
generate had the same problem.

This amends "Names and collisions" and the rejected alternative
"File-qualified keys" of that decision. It changes neither the kernel, `Γ`, the
image format nor an acceptance criterion.

## Decision

### The name in the dictionary

A word or type that its file does not export has, in the program's dictionary,
the key that its file gives it, `..`, and the file's path:
`text.space-start..std!!text`. `spec/surface/syntax.md` section 2.0 says how the
path is written.

- No source can write it, since no part of a dotted name is empty. So nobody
  outside the file can name it, whatever they write.
- Two files of a program never have one mark. A file has one path, and two
  paths have one spelling only when they differ by the ending `.firth` alone.
  A file whose path does not end so, or is `.firth`, can be a root but not be
  imported or import. Two imports of a file, by whatever route, are one file.
- It has only characters that the name of a declared type may have in the key
  of a primitive (`isDeclaredTypeName`). So no parser of keys changes, in Lean or
  in Rust.
- It is made from the path that every request already has, relative to the
  source root or to the library. So it holds nothing of the machine but what
  the chosen root has below it.

A type's operations and instances follow its name (`Pair..a.first`,
`Seq(@Pair..a)`, `keep[@Pair..a]`). So two files that each have a private
`record Pair` have two types, and a generic word has an instance for each.

### Which files' names have marks

A library file is one that has an `export` or is in the standard library. Its
private names have its mark in every program, also when it is itself the root.
Its words then have the same bodies, digests and proofs alone and imported,
which the proofs about `allocator.firth` in a client (`Inventory/Imported.lean`)
and `policy_change.py` rest on. So has every other imported file.

A root that exports nothing is a program. Nobody else can hold its words, so
its names stay as written: `main` is `main`.

When a private name of such a root equals one that a file it cannot see
exports, the root's name gets the mark `..!`, which is no file's, and the
library's stays. A library's digests may not depend on the program that uses
it.

### What still clashes

`firth.name.duplicate-canonical` names both files when

- two files of a program export one name, or
- a file defines a name, private or not, that a file it imports exports to it.

The second is the one case in which a private name clashes. In that file the
name would mean two things. Nothing outside the file can cause it but a new
export in a file it imports directly.

### Where it is done

Each file is checked with its names as written, so erasure, the checker and
their reports do not know of marks. `elaborateProgram` renames what a file keeps
to itself in its checked words and in what its importers get
(`PrivateNames.lean`), before `monomorphise`. Then `joinFaults` looks at the
result: a name that two files define, or a call of another file's private word,
is `firth.internal.private-name`.

A file can hold a value of a type that it cannot name. If that type is exported
by a file it cannot see, and has a name of the file's own, it has its file's mark
while the file is checked, and loses it again after.

### What people see

A person reads and writes a private name as its file does. Where it is another
file's, its file follows: `Pair@std:text.firth`. So it does after a name that
another file exports where the root has one that is written the same, which
only the mark of the root's tells apart: `Item@low.firth` beside the root's `Item`. This holds
for the messages of `firth check`, `run` and `test` and for the words and
warnings of `check --json`, and `firth_run.py check` names words and warnings
so too. A file that does not parse has no marked names, and what a report
quotes of it is left as it is.
One thing still has the kernel's name: the place of a fault under `firth run`,
and of a disagreement under `firth test --trace`, is the compiled word, with
the file's mark where it is private, as in `helper_x2e_x2emid@1`
(`todo.program-fault-location`).
`firth.name.not-exported` gives the written name and the file, as before.

`--entry`, a test case's `entry` and an instance asked for by name take a name
as written. The root file's words are looked up first, and then those that
other files export. A private word of an imported file, generic or not, is
refused, with that file named. So `--entry main` runs a private `main` of a
library file, and an entry is never another file's word of the same name. That
holds too where the root's own name is a generic word, a type or an operation
of a type, which no run can start at: the entry is refused, and the message
says which it is. Words, types and operations share one table, and `ownNames`
(`Names.lean`) is the one list of them. The `sources` of the elaborate answer
have it as `names`, each with its kind, and an entry and a displayed name are
looked up there alone. So is an instance asked for, with each type in it. The
name of a vocabulary or an alias names no word, and
a word may have the same, so neither hides one.

The elaborate and compile adapters' answers, traces, images, Lean exports and
the records of proofs have the dictionary's name, since that is what they are
about.

## Consequences

- Digests of private words of library files, and of the words that call them,
  move once. Of the exported sources these are in `Inventory.Allocator`,
  `Inventory.AllOrNothing` and `Programs.GenericSeqs`. `Stdlib.Core` exports all
  its words and does not move. The allocator's proof has to call its private
  words by their new names. To regenerate, in the order `AGENTS.md` gives: the
  kernel exports, the inventory spec corpus and the proof records.
- Giving a program its first `export` makes it a library file, and changes the
  kernel names and digests of its private words. How anyone writes them does
  not change.
- Outside the standard library a path is relative to the source root. So a
  private word of `lib/a.firth` has another name, and its callers other
  digests, in a program with another root. A proof carries over only between
  programs with the same root. The files of the standard library do not have
  this limit.
- A mark counts in the size of a type (`firth.type.type-size`), as the kernel's
  limit is for the whole name. The effects and bodies of generic words and the
  fields of types are sized again once the marks are there, used or not. A type near the limit in a file with a path of
  more than about 60 bytes can be refused for its path. The report says that
  the path counts when the name it is about is a private one, and not when only
  an argument of the type is (`todo.type-size-private-argument`).
- An image (`firth build`) holds the marks, and so the paths of the program's
  files under its source root, with `--root /` the absolute ones. The same
  source gives the same bytes only under the same root, wherever that is.
  `firth help` warns not to share an image built with a root above the project,
  since it names the directories between.
- Moving or renaming a library file changes the digests of its private words
  and their callers.
- A library can add, rename and remove private words and types without
  breaking a program that uses it.

## Rejected alternatives

- **A mark only on names that clash:** no digest would move today, but a
  library's digests would depend on the rest of the program, and a new helper
  in one file would change another's.
- **A mark on every private name, the root's too:** it renames `main` and the
  words of every program, their exports and their proofs, for a name that no
  other file can meet.
- **No mark on a root but a file of the standard library:** simpler to say, but
  `allocator.firth` alone and imported would be two sets of words, and its
  proofs would not carry to its clients.
- **A hash of the file's text or path in place of the path:** nobody can read
  it, and with the text every edit would rename every private word.
- **A number for each file in load order:** short, but it depends on the program.
- **The root's name kept and the unseen library's marked:** the root would look
  as it is written, but the library's digests would depend on the program.
- **A file's own name hides an imported one silently:** no name would ever
  clash, but a reader could not tell which is meant, and a mistaken second
  definition would go unreported.
- **Asking authors to put helpers in a vocabulary:** it was the advice so far. It
  does not help when two files choose one vocabulary, as in the example above.
- **A better message only:** the program would still be refused for something
  its author cannot see or change.
