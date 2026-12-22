---
id: dec.standard-library-imports
nodes: [firth.language.surface, firth.toolchain.elaborator, firth.toolchain.agent, firth.ecosystem.stdlib]
status: accepted
related: [dec.multi-file-imports, dec.real-software-direction, dec.agent-development-rules, dec.core-stdlib-vocabulary]
date: 2026-12-22
---
# `import "std:decimal.firth";` names a file of the standard library

Approved by the coordinator under the delegation in
`dec.real-software-direction`.

## Context

An import path is relative to the importing file and may not leave the source
root (`dec.multi-file-imports`), which is the program's own directory unless
`--root` says otherwise. So a program could use the standard library only from
a directory that a `--root` could hold together with it. `examples/io` kept
the words for decimal text beside its programs for that reason, and
`examples/tools/calc`, which could reach neither, had a second copy
(`todo.library-search-path`).

This amends the "Paths" section of `dec.multi-file-imports`, whose
"Consequences" left search paths out of scope. It is still not a search path.
It changes neither the kernel, `Γ`, the target nor an acceptance criterion.
`spec/surface/syntax.md` section 2.0 follows it.

## Decision

### The name

`import "std:decimal.firth";` names a file of the standard library that comes
with the toolchain. After `std:` comes a path under the rules of any other
import path, relative to the library's own directory, which it may not leave.
`:` was allowed nowhere in an import path and still is not, but for this one
prefix, so the form never named, and cannot name, a file of the program's
author. Every other prefix is refused (`firth.name.import-path`), with a
message that gives the one there is.

A library file imports other library files by ordinary relative paths, which
may not leave the library. So it cannot import a file of the program. It may
also write `std:`, which names the same file.

### Its path in a program is `std:decimal.firth`

The path of a library file in elaborate and compile requests, `sources`,
warnings, diagnostics, debug locations, `imported_sha256` and an export's list
of imported files is `std:` and its path in the library, wherever the library
is. No request, digest, export or record holds the library's directory. The
same program and library give the same bytes on every machine.

The export generator, its manifest and the proof records name the source they
are about, rather than one it imports, by its path in the repository, as they
do for every source: a record about a word of `core.firth` says
`stdlib/core.firth`.

### The loader finds it

The elaborator still reads no file. The loader (`Firth.Agent.Sources.load`,
behind `firth` and `firthSources`) reads the library from the `stdlib`
directory of the checkout its own executable was built in, the rule by which
`firth` finds its `firth-vm`, unless `--stdlib DIR` (`library_root` in a
`firthSources` request) names another. No environment variable is read. A
directory that is named and is not there, or the toolchain's own when a
program imports from it, is a tool failure (69) that names the directory. A
program that imports nothing from the library runs without one. A link out of
the library is refused, as one out of the source root is.

### One file has one path

The repository's own programs, and anyone who works on the library, can also
reach a library file from a source root that contains it.

- **As the root file it is itself.** `firth check stdlib/core.firth`, with or
  without `--root .`, checks `std:core.firth`, and its relative imports name
  `std:` files. So checking a library file gives the paths and digests it has
  in a program that imports it. The report shows the path that was typed.
- **As a relative import it is refused**, with `firth.name.import-library`,
  exit status 65 and the `std:` name to write. The loader compares real paths,
  so a symbolic link does not hide it.
- **Through a link inside the library it is refused** in the same way. With
  `alias.firth` a link to `core.firth` there, `import "std:alias.firth";` gets
  `std:core.firth` as the name to write. The library that comes with the
  toolchain has no links, but a `--stdlib` directory may.

Giving the relative import the `std:` identity instead would need the
elaborator, which resolves paths by their text alone, to be told of aliases in
every request, and the compiler's source binding with it. What it would buy is
a second spelling of the name, which works only inside one checkout. Leaving
the two as two files would report every word of the file as defined twice when
a program reaches it both ways, and would otherwise record the same file under
two paths.

A copy of a library file that is outside the library is the author's own file,
under its own path. A program that also imports the original is refused, since
the two define the same words (`firth.name.duplicate-canonical`).

### What the messages know

A wrong `std:` name is reported with the names there are. The elaborator cannot
list them, so the loader sends an optional `library` member in the elaborate
request, only for a program with such an error: `files`, the library's files,
and `reached`, the other paths that reach library files, each with the file's
own. Such a program is refused, so the member never reaches the compiler or a
record.

A library word that its file does not export is reported with the words the
file does export, not with advice to export it.

`firth check` shows the warnings of the file it was given in full. Those of
imported files, the library's among them, are one line with their number, the
files and the command that shows them. `--json` still has them all
(`todo.check-report-gaps-from-calc`).

## Rejected alternatives

- **A search path, or an environment variable that names the library.** What a
  program means would depend on the machine and on the order of a list. The
  same source could check on one machine and be refused on another, with
  nothing in the program or the command to say why, and a file added to an
  earlier directory would silently take the place of a library file.
- **`--root` alone.** It is what there was. A program would need a root that
  holds both it and the toolchain, so in practice the home directory or `/`.
  Its imports would spell out where the toolchain is, its own path would do the
  same in every record, and every command would need the option.
- **Copying the files into each program.** Two copies existed and already
  differed: one told a number that is too large from a text that is no number,
  and the other did not. A fix would be made once for each program, and a proof
  about the library would be about none of the copies.
- **A bare `std/` directory name**, as in `import "std/decimal.firth";`. It is
  a valid relative path today. Either an author's own `std` directory would
  silently stop being read, or it would hide the library.
- **An elaborator that knows the library**, built into the executable. No file
  could be missing, but changing a library word would need a new toolchain
  build, the exact bytes would no longer be in the request, and `--stdlib`
  could not exist.

## Consequences

`decimal.firth` moves to `stdlib/` with the two flags that `calc` needed, and
`examples/io` and `calc` import it. `examples/programs/allocate.firth` imports
`std:core.firth` and no longer needs `--root .`. The rest of `calc`'s library
waits for declared data (`todo.standard-library`).

The library has no version of its own: a program gets the one its toolchain
has, and `imported_sha256` records which bytes those were. A package registry
and versioned dependencies stay out of scope. A new prefix would need a
decision.
