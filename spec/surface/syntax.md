# Firth Surface Syntax

## Status and scope

This is the normative v0.1 surface syntax specification. It defines the concrete
source language and its elaboration to the frozen kernel in
`files/firth-kernel-spec-draft.md`. Surface syntax has no independent runtime
semantics. After name resolution, macro expansion, and checking, every body is
a kernel `Program` made only from `lit c`, quotation literals, the atoms
`dup`, `drop`, `swap`, `pick n`, `roll n`, `dip`, `call`, `compose`, `quote`, `if`, a
dictionary word `w`, or `prim π`.

The specification covers source files, vocabularies, words, literals,
quotations, stack-effect contracts, comments, and named-local sugar intended
for machine authorship.

## 1. Lexical conventions

Source is Unicode text, but canonical v0.1 identifiers are ASCII. Whitespace is
spaces, tabs, or newlines and separates tokens where needed. Identifiers are
case-sensitive.

    letter       = "a" … "z" | "A" … "Z" ;
    digit        = "0" … "9" ;
    word-name    = letter , { letter | digit | "-" | "?" | "!" } ;
    name         = word-name , { "." , word-name } ;
    row-name     = "ρ" , { letter | digit | "-" } ;
    type-name    = name ;
    integer      = [ "-" ] , digit , { digit } ;
    character    = "'" , printable-character , "'" ;
    string       = '"' , { string-character | escape } , '"' ;
    escape       = "\\" , ( "\\" | '"' | "n" | "r" | "t" ) ;

Implementations may accept Unicode aliases in tooling, but canonical source uses
the grammar above. `true` and `false` are reserved Boolean literals, and
`unit` is the reserved literal of `Unit`, its one value (`dec.unit-in-source`);
`many`, `linear`, `forall`, `vocab`, `use`, `import`, `export`, `locals`,
`prim`, and kernel atom names are reserved in their syntactic positions. A
word name may not be a keyword or kernel atom, `pick` and `roll` included,
although source does not spell those two directly: named locals erase to them.

An integer, character, string, Boolean or `unit` token elaborates to `lit c`, with
its type looked up in Γ. Literals must have a `many` base type. A declaration
or primitive that would give a literal a linear type is rejected; nested
literals inside quotations are checked recursively. A linear resource can enter
a program only from an input, dictionary word, or primitive result, never from
a replayable literal.

A sequence literal, such as `{ 1 2 3 }`, `{ "a" "b" }` or `{ { 1 } { 2 3 } }`,
elaborates to one `lit c` whose value is the whole sequence. Its type is `Seq T`,
where every element is a literal of type `T`: an integer or a character (`Int`),
a Boolean, a string (`Text`), `unit` or a sequence literal. An element that is no literal
is refused (`firth.syntax.invalid-sequence-element`), and so is the first of
another type than those before it (`firth.syntax.mixed-sequence`). A record or a
variant has no literal. `{ }` within another literal takes its type from the
elements beside it, as in `{ { 1 } { } }`. One that nothing says the type of is
refused (`firth.syntax.empty-sequence`), as `{ }` alone is: an empty sequence is
`prim seq.empty`, whose type comes from the values around it. Literals nest at
most 32 deep (`firth.syntax.sequence-nesting`). Integers may be negative.

A string literal `"..."` elaborates to one `lit c` of type `Text`, whose value
is the UTF-8 bytes of the characters between the quotes, after the escapes
`\\`, `\"`, `\n`, `\r` and `\t` are replaced by a backslash, a quote, a
newline (byte 10), a return (13) and a tab (9). `"héllo"` is six bytes, not
five: a character outside ASCII is more than one byte. `""` is the empty text.
A `Text` is a sequence of bytes and need not be UTF-8: `prim text.slice` can
cut a character in two. Its primitives work on bytes: `prim text.len` counts
bytes, and `prim text.at` gives the byte at an index, an `Int` from 0 to 255.
The text primitives are `prim text.len`, `.at`, `.slice`, `.concat`, `.eq`,
`.lt` (bytewise order, a proper prefix first), `.to-bytes` (to `Seq Int`) and
`.from-bytes` (from `Seq Int`; an element outside 0 to 255 faults).

A character literal `'a'` elaborates to the `Int` of its Unicode code point:
`'a'` is 97, `'é'` is 233 and `'日'` is 26085. It equals what `prim text.at`
reads from a text holding that character only for an ASCII character (code
point below 128); `'é'` is two bytes, 195 169, in a text. A character literal
takes no escapes: `'''` is 39 and `'\'` is 92, and a character outside the
printable set has no literal, so write `10` for a newline and `9` for a tab.

Comments are erased before parsing. A line comment begins with `\` and ends
at the newline. A block comment begins with `(*` and ends with the first
`*)`; block comments do not nest. Comment delimiters inside strings and
characters are ordinary characters. Unterminated comments and strings are
errors.

## 2. Source files and vocabularies

    file              = { import-declaration } ,
                        { vocabulary | use-declaration | export-declaration
                        | type-declaration | word-definition } ;
    import-declaration = "import" , string , ";" ;
    export-declaration = "export" , name , { name } , ";" ;
    vocabulary      = "vocab" , word-name , "{" ,
                      { vocabulary | use-declaration | type-declaration | word-definition } , "}" ;
    use-declaration = "use" , name , [ "as" , word-name ] , ";" ;
    word-definition = ":" , word-name , stack-effect , body , ";" ;
    body            = { item } ;
    item            = literal | sequence | quotation | kernel-atom | primitive
                    | name | local-block | match ;
    sequence        = "{" , { literal | sequence } , "}" ;
    quotation       = "[" , { item } , "]" ;
    primitive        = "prim" , name ;
    local-block     = "locals" , "{" , word-name , { word-name } , "}" ,
                      "{" , { item } , "}" ;

`type-declaration` is in section 2.2 and `match` in section 4.1. The production
`sequence` allows more than a program may have: all elements are of one type, and
a `{ }` whose type no element beside it gives, as one that stands alone, is
refused (section 1).

The outermost file is an implicit vocabulary with an empty canonical prefix.
A top-level word named `w` therefore has canonical dictionary key `w`. A
vocabulary named `v` in a scope with canonical prefix `p` has canonical name
`p.v` (or `v` at the top level), and a word named `w` in it has canonical key
`p.v.w` (or `v.w` at the top level).

Each file and vocabulary body is a lexical scope. A nested vocabulary inherits
the active `use` declarations from enclosing scopes at its declaration, and
its own `use` declarations remain active through the end of its body. A `use`
declaration names a vocabulary and its target must resolve to exactly one
declared vocabulary. A missing, non-vocabulary, or ambiguous target is rejected
at the declaration before any imported candidate is considered. Resolved
exported words become unqualified lookup candidates from the declaration
through the end of its containing scope. `as` binds an alias for that
vocabulary, so `alias.w` is qualified lookup for the canonical word `v.w`. An
alias cannot equal another alias or a visible canonical vocabulary prefix in the
same scope; either collision is a duplicate-alias error. Inside one file every
word stays visible as described here, whether or not it is exported. Across
files only exported words are visible (section 2.0). A word defined in the
current vocabulary is directly available there without a `use`.

Name resolution constructs its candidate set before checking a body. Qualified
lookup first expands a leading alias to its canonical vocabulary prefix, then
the resulting canonical reference must match exactly one canonical dictionary
key and is never shadowed. An unqualified reference considers the current
vocabulary, the exported words made visible by its active `use` declarations
and, inside a vocabulary, the top-level word of the same name, which has no
qualified spelling (`dec.top-level-words-in-vocabularies`).
Candidates are compared by canonical key, not declaration or import order. A
duplicate canonical name, duplicate alias binding, ambiguous unqualified
candidate set, or empty candidate set is rejected with the stable diagnostics
below.

| Code | Condition |
| --- | --- |
| `firth.name.duplicate-canonical` | two declarations of one file produce one canonical key, two files of one program export one key, or a file declares a key that a file it imports exports to it (section 2.0) |
| `firth.name.duplicate-alias` | an alias repeats or collides with a visible canonical vocabulary prefix |
| `firth.name.ambiguous-use` | an unqualified reference has multiple candidates |
| `firth.name.unresolved` | a use target, qualified or unqualified reference, or `export` name has no candidate (section 2.0 says what an `export` may name) |
| `firth.name.not-exported` | a reference names a word or type that a directly imported file has but does not export; the message names the file |
| `firth.name.duplicate-export` | an `export` lists one name twice |
| `firth.name.import-path` | an import path is absolute, has an empty segment or a character outside the allowed set, does not end in `.firth`, climbs above the source root or, for a file of the standard library, out of the library, or starts with a prefix other than `std:` |
| `firth.name.import-not-found` | an import names a file that was not supplied; for a `std:` name the message lists the library's files |
| `firth.name.import-library` | a relative import path reaches a file of the standard library; the message gives its `std:` name |
| `firth.name.duplicate-import` | two imports in one file name one normalised path |
| `firth.name.import-cycle` | an import reaches a file still being loaded; the message lists the files around the cycle |
| `firth.name.import-failed` | an imported file was refused, so the importer is not checked |
| `firth.syntax.misplaced-import` | an `import` follows another declaration or appears inside a vocabulary |
| `firth.syntax.misplaced-export` | an `export` appears inside a vocabulary |
| `firth.name.unknown-field`, `firth.name.unknown-case` | a name after a declared type and a `.` is none of the type's operations; the message lists its fields or cases (section 2.2) |
| `firth.name.type-as-word` | a declared type's name stands where a word does |
| `firth.name.field-of-local` | `x.f`, where `x` is a local: a field is read with `x R.f` |
| `firth.name.export-operation` | an `export` names an operation of a declared type, which is exported with the type |
| `firth.name.locals-order` | a `locals` block that opens a word's body binds a name the stack effect gives one input to another input (section 5) |

Name diagnostics identify the declaration or reference span that caused the
failure and include related spans for every colliding declaration or candidate.
When several diagnostics exist, order them by the established diagnostic
envelope key: source URI or path, primary range start, primary range end, stable
code, then payload ID. Candidate lists and related spans are sorted by canonical
key, then source range start and end, then payload ID. Resolution therefore has
no implementation-defined choice and does not depend on hash-map iteration.

Vocabulary declarations, `use`, aliases, imports and exports erase completely
before kernel construction.
The dictionary key is the canonical qualified name, and the dictionary value is
the word's erased prenex stack effect and elaborated kernel body. Vocabularies
organise names but introduce no runtime operations.

Implementations collect vocabulary declarations and all word signatures before
checking bodies. Definitions are visible throughout their vocabulary, including
before their textual definition, so mutually recursive dictionary words are
possible. A body is checked against its declared effect while all declared
signatures are in the dictionary. A public contract may retain refinements, but
the kernel dictionary stores only the erased `WordType`.

### 2.0 Imports and exports

Every `import` comes before the file's other declarations. Neither `import` nor
`export` may appear inside a vocabulary.

An import path is `/`-separated segments of ASCII letters, digits, `.`, `_` and
`-`, ending in `.firth`. It is relative to the directory of the importing file.
`.` segments are dropped and `..` goes up one directory. The resolved path must
stay inside the source root, the directory of the root file unless the caller
names another. Two imports of one normalised path in one file are refused.

An import path that starts with `std:` names a file of the standard library
that comes with the toolchain. The rest is a path under the same rules,
relative to the library's own directory, which it must not leave:
`std:decimal.firth`. No other prefix is accepted. In a library file a relative
path names another file of the library. The normalised path of a library file is
`std:` and its path in the library, wherever that is, and it is that file's path
in every request, diagnostic and debug location, and in every list of a
program's imported files. A generated export, the export manifest and a
proof record name the source they are about by its path in the repository,
also when that is a library file. A library file has no other import path: a
relative import that reaches one from the source root is refused, and so is a
`std:` path that reaches one through a link inside the library.

The program is the root file and every file it imports, transitively. Each file
is loaded once, however many paths reach it. The load order is the post-order of
a depth-first walk from the root that follows imports in the order written: a
file comes after everything it imports, and the root comes last. An import that
reaches a file still being loaded is a cycle and is refused.

A word's canonical key is the key it has in its own file, whoever imports it.
Importing adds no prefix. Two files that export one key cannot be in one
program, and a file cannot declare a key that a file it imports exports to it.
A library avoids both by putting its exported words in a vocabulary.

A word or type that its file does not export is private to the file, and its key
clashes with no key of another file that its file cannot see. In the program's
one dictionary its key is the one it has in its file followed by `..` and the
file's path (`dec.private-names`), which no source can write. The path is the
normalised one without `.firth` (a file named `.firth` keeps it): a letter, a digit and `-` stand for
themselves, `/` is written `!`, the `std:` at the start `std!!`, `.` `?d`, `_`
`?u`, and any other character, which only the path of a root file may have,
`?x`, its code point in lower-case hexadecimal and `?`. So `helper` in
`lib/math.firth` is `helper..lib!math`. What follows the key of a type comes
after its mark: `Pair..lib!math.first`, and `Seq (Pair)` is
`Seq(@Pair..lib!math)`. The root of a program has no marks on its names when it
exports nothing and is no library file, except for a private word or type with
a key that a file it does not import exports: there `..!` follows it. So it does
after a type when such a file exports the key of one of its operations, as a
word `Item.x` is for `record Item { x:Int }`. A message
writes a private name as its file does, with `@` and the path when it is
another file's.

`export a b.c T;` lists the words and types the file offers to its importers,
by canonical key. A file may have several `export` declarations. Each name must
be a word the file defines, a type it declares, or a type that a file it
imports directly exports, and may be listed once. A type is exported with its
operations. Exporting an imported type again gives it no new name: it is the
same type under the same key. A file that only imports and exports types is a
program too, for its importers to use. Exports matter only to importers: a file
with no `export` is still a complete program.

An importing file sees the exported words and types of the files it imports
directly, and nothing else from them. They join its own words as resolution candidates under
the rules above: a qualified reference names a key exactly, and an unqualified
reference considers the current vocabulary, active `use` declarations and the
top-level words. A
`use` may name a vocabulary of a directly imported file only if that vocabulary
exports at least one word or type. Imports are not transitive: to use a word of
a file that an imported file imports, import that file too. A type can be used
where it is imported from any file that exports it.

Each file is checked once, in load order, against the declared stack effects of
the words it imports. Diagnostics carry the path of the file they belong to.
When a file is refused, each file that imports it is not checked and gets
`firth.name.import-failed` at the import. Files that do not depend on the
refused one are still checked.

## 2.1 Vocabulary layers

A vocabulary layer is a finite dictionary `D_L` together with a public
contract map `C_L`. For every word `w`, `D_L(w)` is an erased
`(WordType, Program)` entry and `C_L(w) = C(w)`, the established public
contract `(WordType, Spec)`, including checked predicates and any other `Spec`
fields.
A layer manifest
`M_L = (package_id, role, dependencies, primitives, gamma_profile,
primitive_profile, content_profile, dependency_profile)` records the canonical
package identity, role, vocabulary dependencies, exact primitive closure,
target-independent Γ and primitive semantic profiles, a content hash over the
package's words and `C(w)` contracts, and a content hash over the resolved
dependency manifests and contract/profile closure. The closure is derived from
its words and dependencies.
The primitive and Γ closures are graph-wide over every word in the declared
dependency closure, not only references reached from one body; the visited set
deduplicates that finite graph.
`gamma_profile`, `primitive_profile`, `content_profile`, and
`dependency_profile` are content-addressed identifiers for canonical profile
records. A supported target or package provider publishes the records and
identifiers; curation stores all identifiers rather than an unbound claim.
Canonical profile serialization is deterministic and its identifier is the
SHA-256 digest of that serialization; profile equality is identifier equality
after canonicalization.

Primitive profile records include each primitive's deterministic, total `δπ` on
its typed shape, ownership contract, and observable behaviour; effectful
primitives without a shared observation profile are not portable.

The `primitive_profile` keys must equal the derived primitive closure, and the
`gamma_profile` keys must equal the required Γ entries; missing or extra keys
are rejected before portability is assessed.
`gamma_profile` covers non-primitive Γ entries, including base types and
literals; primitive signatures and semantics belong to `primitive_profile`.

Each manifest is attached to exactly one canonical vocabulary package, and `D_L`
contains the words declared by that package. Every nested vocabulary has its
own canonical package identity and manifest, whether or not it is imported.
`D_L` is local to its package. Checking uses the linked union of `D_L` and
dependency dictionaries, while imported entries remain owned by their provider
and are not duplicated into the importing layer.
Linking rejects duplicate canonical keys with
`firth.name.duplicate-canonical` before body checking; a package URI identifies
ownership and does not create a second canonical namespace.

The outer implicit vocabulary uses its source file or package URI as its
canonical package identity in the manifest.
Manifest dependency names use canonical vocabulary names for nested packages
and package URIs for outer file packages; resolution normalises both forms
before matching dependencies.
The package registry binds each outer package URI to a canonical vocabulary
name before source resolution; `use` and `as` therefore expose URI-backed
packages through ordinary `name` and alias syntax.
The loader registers manifest dependencies in the declared-vocabulary
environment before resolving `use`; a registry-backed package therefore counts
as a declared vocabulary for the existing resolution rule.

For an outer package alias `p`, `p.w` resolves to that package's empty-prefix
key `w`; the alias identifies ownership without changing the stored key.
Every inherited `use` declaration contributes a direct dependency to each nested
package in its lexical scope; the nested manifest must list that dependency even
when no body or contract reference is resolved through it.

The manifest is package metadata, not new source syntax in v0.1; `vocab` and
`use` continue to declare words and lexical imports. Manifest direct
dependencies must match each imported vocabulary target and must form an
acyclic graph; their manifests determine the transitive dependency closure.
Resolved cross-vocabulary qualified references also contribute direct
dependencies; a manifest mismatch is rejected even when no `use` declaration is
present.

For an imported word, `C_L(w)` is the provider's `C(w)` and cannot be
overridden by the importing layer. Each imported word is checked and used
through its declared `C_L` contract; refinement obligations cannot be bypassed by crossing
a layer boundary.

The standard roles are:
1. **Core vocabularies** provide foundational reusable words over the frozen
   kernel atoms, literals, and the declared portable primitive set. They may
   depend only on core vocabularies and must not depend on domain or application
   vocabularies.
2. **Domain vocabularies** provide reusable words for a problem area. They may
   depend only on core vocabularies and lower domain layers, and must not depend
   on application vocabularies.
3. **Application vocabularies** provide words for one application or
   deployment. They may depend only on core and domain vocabularies, and must
   not depend on application vocabularies. They are not required to be reusable
   by a standard layer.
“Lower” means a domain dependency that precedes the dependent package in the
acyclic manifest graph; no separate numeric rank is required.

These roles describe dependency and curation boundaries, not new runtime
categories. Every layer introduces dictionary words only. Name resolution,
contract checking, refinement discharge, and erasure produce the same frozen
kernel dictionary entries and `Program` terms as an unlayered vocabulary.
Layer metadata, imports, and curation status erase completely.

Users extend Firth by declaring a vocabulary, supplying each word body and
boundary contract, and supplying its layer manifest. The elaborator derives
the primitive set from every word body and its dependency closure, and rejects
a manifest whose `primitives` entry does not exactly match that derived set.
Primitive derivation traverses canonical word references with a visited set and
uses the finite least closure, so mutually recursive words do not loop or
duplicate dependencies.
Contract predicate references and the required Γ literal and base-type entries
are included in the same dependency closure. A portable package records a
target-independent Γ profile for those entries, and every supported target must
provide that profile.

It then checks the manifest, dependency closure, word contracts, refinements,
and kernel erasure; an extension cannot add atoms, primitives, or runtime
operations.
An accepted contract also retains the existing proof or evidence that its
`Spec` predicates describe the defining elaborated body; unsupported predicate
or primitive fragments cannot be curated as portable contracts.
The elaborator rejects role-invalid edges and any unchecked or failed word
contract, refinement, or kernel-erasure result before a layer is accepted.
For `role=core`, the primitive closure and Γ profile must already satisfy the
portable target profiles; a core layer with any nonportable entry is rejected.

The declared portable primitive set contains only primitives with a checked,
target-independent semantic contract, including stack typing and deterministic
transitions and observable effects, shared by every supported target. The
toolchain declares this portable set and its supported targets as configuration.
A primitive belongs to the set only when every supported target
provides that same semantic contract; standard-layer curation records the
portable-set configuration with the accepted vocabulary contracts. A vocabulary
is portable only when all word contracts, refinements, kernel erasure, and its
dependency closure are accepted, its `gamma_profile` and `primitive_profile`
match every supported target, and its derived primitive set is a subset of that
declared set. The standard library curates
core and domain layers only from accepted, portable vocabulary contracts;
application layers remain user-owned unless separately accepted.
Changing a word body, its `C(w)`, an imported provider body or contract,
dependency manifests, any semantic or content profile, or the supported-target
configuration invalidates the accepted contract and requires rechecking before
curation or publication.

## 2.2 Declared types

    type-declaration    = record-declaration | variant-declaration ;
    record-declaration  = "record" , word-name , { type-variable } ,
                          "{" , field , { field } , "}" ;
    field               = word-name , ":" , type ;
    variant-declaration = "variant" , word-name , { type-variable } ,
                          "{" , case , case , { case } , "}" ;
    case                = word-name , [ ":" , type ] ;

    record Item { id:Int name:Text }
    variant Option T { some:T none }
    variant Tree T { leaf:T node:Seq (Tree T) }

A record has fields, at least one. A variant has cases, at least two, and
each value of it is of one case, with that case's payload if the case has one.
Fields and cases are separated by spaces, with no `;` after the declaration
(`dec.typed-records-and-variants`, `dec.data-and-match-syntax`).

`record` and `variant` are keywords only where a declaration may start, and
`match` only as section 4.1 says. Elsewhere they are ordinary names.

**Names.** A type's name starts with a capital letter
(`firth.type.type-name-case`) and is not the name of a built-in type or the
form of a type variable (`firth.type.reserved-type-name`). Its canonical key
is formed as a word's is, so `Item` in `vocab inv` is `inv.Item`, and lookup,
`use`, `import` and `export` treat it as they treat a word. A file that can
hold a value of a type it does not import, because an imported type contains
one, cannot name that type (`firth.name.not-exported`).

**Operations.** A declaration generates words. `R` is a record with fields
`f`, and `V` a variant with cases `c`:

| Word | Stack effect | Meaning |
| --- | --- | --- |
| `R.pack` | the fields in order `-- r:R` | makes a record |
| `R.unpack` | `r:R --` the fields in order | takes a record apart |
| `R.f` | `r:R -- v:F` | reads the field `f` |
| `R.set-f` | `r:R v:F -- r:R` | gives the record with `f` replaced |
| `R.update-f` | `r:R change:[ ρ v:F -- ρ v:F ] -- r:R` | gives the record with `f` as `change` leaves it |
| `V.c` | the payload, if any `-- v:V` | makes a value of the case `c` |
| `V.is-c` | `v:V -- b:Bool` | tells whether the value is of the case `c` |

Each consumes its inputs: `dup` a value first to keep it, `V.is-c` included.
`R.update-f` runs its quotation on the stack below the record, which it may use
and change if it leaves the same types there. The record no longer holds the
field while it runs: a primitive that writes to a value held once writes in
place, so a sequence in a field grows with no copy of it, unless something else
still holds the sequence, such as `r` used again later: then it is copied once.
`r r R.f x prim seq.push R.set-f` copies it each time.
The operations are exported with their type. A word, a vocabulary or a type
may not have the key of an operation (`firth.name.duplicate-canonical`).

A field or case is named like a word, and may not be a keyword or kernel atom,
`true`, `false` and `unit` included, nor `pack`, `unpack` or `seq`, and a field may not
start with `set-` (`firth.type.reserved-field-name`). Two members that would
give the type one operation twice are refused, both named: a case `c` beside a
case `is-c`, and a field `f` beside a field `set-f` or `update-f`
(`firth.type.operation-clash`).

**Fields.** A field or payload is data: `Int`, `Bool`, `Text`, `Unit`, a declared type
with its arguments, a type parameter of the declaration, or a sequence of any of
these. It is no `World` or quotation, and
takes no usage and no refinement. A type may contain itself, directly or
through others, if a finite value of it exists.

| Code | Condition |
| --- | --- |
| `firth.type.type-name-case` | the type's name does not start with a capital letter |
| `firth.type.reserved-type-name` | it is a built-in type's name or has the form of a type variable |
| `firth.type.duplicate-type-parameter` | a type parameter is written twice |
| `firth.type.empty-record`, `firth.type.too-few-cases` | a record without a field, a variant with fewer than two cases |
| `firth.type.duplicate-field`, `firth.type.duplicate-case` | a field or case is written twice |
| `firth.type.reserved-field-name` | a field or case has a name kept for something else |
| `firth.type.operation-clash` | two fields, or two cases, would give the type one operation twice |
| `firth.type.linear-field` | a field or payload is declared `^linear` |
| `firth.type.non-data-field` | a field or payload is `World` or a quotation |
| `firth.type.non-data-type-argument` | so is an argument of its type |
| `firth.type.unknown-type-parameter` | a field uses a type variable the declaration does not have |
| `firth.type.wrong-type-arity` | a type in a declaration has the wrong number of arguments |
| `firth.type.uninhabited-type` | every value of the type would have to hold another one first |
| `firth.type.non-regular-recursive-type` | the type contains itself at ever larger arguments |
| `firth.syntax.invalid-type-parameter` | something other than a type variable stands between the type's name and `{` |
| `firth.syntax.malformed-type-declaration` | what stands there or among the members cannot be read as either |
| `firth.syntax.member-separator` | `,`, `;` or `|` between fields or cases |
| `firth.syntax.field-without-type` | a field has no `:` and type |
| `firth.syntax.malformed-payload` | a payload is written without its `:`, or a case has two; a case without a payload may not have the name of a type the file can use |
| `firth.syntax.type-without-field` | a type stands where a field's name should, as in `Int a` |
| `firth.syntax.bracketed-type` | the type of a field or payload is in brackets, as in `rect:(Int Int)` |
| `firth.syntax.type-not-closed` | another declaration starts before the `}`, an `export`, `use`, `vocab` or `import` included |
| `firth.syntax.definition-not-ended` | a `record` or `variant` starts before the `;` of the word before it |
| `firth.type.composite-usage` | a usage is written on the type of a field or payload, or on a declared type or a sequence of one in a stack effect |
| `firth.type.type-size` | the type of a field has more than 1024 parts, or arguments nested more than 32 deep |
| `firth.type.name-too-long` | the name of a type, field or case has more than 65,536 bytes |
| `firth.type.recursion-limit` | telling which types have a value takes too long, which only types with many parameters that go round in a cycle bring about |
| `firth.syntax.refinement-in-type` | a refinement on a field, a payload, or a declared type in a stack effect |
| `firth.syntax.record-literal` | `R { ... }` in a body: a record is made with `R.pack` |

## 3. Stack effects

The chosen v0.1 annotation is a parenthesised effect at the word boundary:

    stack-effect     = "(" , [ "forall" , binder , { binder } , ";" ] ,
                       stack-items , "--" , stack-items , ")" ;
    binder           = row-name | type-variable ;
    type-variable    = capital-letter , { digit } ;
    stack-items      = [ stack-item , { stack-item } ] ;
    stack-item       = row-name | ( word-name , ":" , type-expression ) ;
    type-expression  = type , [ "^" , ( "many" | "linear" ) ] ,
                       [ "{" , predicate , { "," , predicate } , "}" ] ;
    type             = nullary-type | type-variable
                     | ( type-name - nullary-type - type-variable ) , { type-argument }
                     | quotation-type ;
    quotation-type   = "[" , quotation-items , "--" , quotation-items , "]" ;
    quotation-items  = [ row-name ] , { quotation-item } ;
    quotation-item   = word-name , ":" , type , [ "^" , ( "many" | "linear" ) ] ;
    nullary-type     = "Int" | "Bool" | "Unit" | "Text" | "World" ;
    type-argument    = type-name | quotation-type | "(" , type , ")" ;

A type is a type name applied to its arguments, as in `Seq Int` or
`Seq (Seq Int)`. The names in `nullary-type` take no arguments, so in
`( a:Int Bool -- )` the `Bool` is a second item, with no name. A bare
`type-argument` is a type name that starts with a capital letter, in its last
part if it is qualified (`Option inv.Item`), and is not
followed by `:` (a name followed by `:` labels the next item, and a row name
or a lower-case name ends the type), and an argument that has arguments of
its own is written in parentheses. A usage belongs to the whole item and is
written once, after its whole type: `xs:Seq Int^linear`, not
`xs:Seq (Int^linear)`, which is refused with
`firth.syntax.usage-in-type-argument`. Inside a refinement's braces a
parenthesis is part of the predicate, not of the type. This is the type
application of `dec.real-software-direction` section 2 (`Seq T` for any data
type `T`, declared types by name) as the parser reads it; which applications
are types is the checker's to decide, as follows.

A type variable is one ASCII capital letter, then digits only: `T`, `A1`. The
form is reserved, so no type has such a name (`dec.generic-words`). It takes
no arguments and no usage (`firth.syntax.usage-on-type-variable`): it stands
for a whole type, which has its own. `forall` binds it beside the rows, in any
order, once (`firth.syntax.duplicate-type-variable`), and binds nothing else
(`firth.syntax.invalid-type-binder`). One the effect uses and does not bind
is refused with `firth.type.unbound-type-variable`, and one that is bound and
is in no input with `firth.type.undetermined-type-variable`; an input that is
a quotation counts, for the variables in its type. `Seq T` is a type, and a
call has to choose data for its `T`. Section 3.3 of
`spec/types/type-system.md` says what a word with type variables means.

A stack effect may declare only the types a program can make a value of:
`Int`, `Bool`, `Text`, `Unit`, a declared type with its arguments, a sequence of any of
these or of another sequence, the effect type `World`, which the `io`
primitives take and give back, and quotation types over these and over the
word's type variables. A stack effect naming anything else, `Seq` with no
element type, or the target spellings `SeqInt` and `SeqBool`, is refused with
`firth.type.unknown-type` at that type (`dec.source-type-names`,
`dec.unit-in-source`). So are
`Seq World` and a sequence of quotations, since a sequence holds data. `Seq
(Int)` is `Seq Int`.

A declared type is written by any name that resolves to it, then an argument
for each of its parameters: `o:Option Int`, `i:inv.Item`. An argument is data
or a type variable of the word. A value of a declared type, or of a sequence
of one, is always `many`, so a usage on it is refused
(`firth.type.composite-usage`), and so is a refinement
(`firth.syntax.refinement-in-type`).

An item whose value is a quotation has a quotation type: what the quotation
takes and leaves, bottom to top, as in `f:[ x:Int -- y:Int ]`. A usage of the
quotation itself is written after the `]`: `f:[ x:Int -- y:Int ]^linear`. Its
items are named like the effect's own, and take no refinement
(`firth.syntax.refinement-in-quotation-type`). A row may be written first on
both sides, or on neither (`firth.syntax.misplaced-quotation-row`,
`firth.syntax.one-sided-quotation-row`). One that names no row gets one
(`dec.quotation-parameter-rows`):

- in an input, the word's own row: the quotation runs on the caller's stack,
  below its own inputs, and leaves it as it was. In a word with no row it
  runs on the empty stack;
- in an output, a row of its own: the quotation runs on any stack;
- inside another quotation type, the row of the one around it.

An input quotation type must name its row when the word binds two or more rows
(`firth.syntax.ambiguous-quotation-row`).

Every row variable that is written must be bound by the prenex `forall`
clause. A row variable is written as a stack item by itself, for example
`(forall ρ; ρ -- ρ x:Int^many)`. The semicolon terminates the prenex binder;
row variables are bound there and nowhere inside a type, and one used in a
quotation type is bound there too. A signature with no
row variables may omit `forall`. Named value entries are
documentation and refinement anchors; their order is bottom to top. `--`
separates input and output rows. `^many` is the default and may be written
explicitly; `^linear` is mandatory for a linear value.

Refinements are predicates in braces, such as `n:Int^many{positive n}`.
They are elaborator obligations and contract metadata, not kernel types or
dictionary fields. Predicate names resolve like words, but a refinement never
adds a runtime stack item. Refinement syntax is restricted to word boundaries in
v0.1, avoiding hidden binders and preserving local reasoning.

An annotation fork was considered. A Forth-style `: name ( in -- out )` form
is preferred over a trailing `name : effect` form because the effect is
adjacent to the definition boundary, easy to scan in a long dictionary, and
matches the frozen Σ₁ → Σ₂ direction. The trailing form is not accepted in
v0.1. The elaborated kernel type is exactly `∀ρ⃗. Σ₁ → Σ₂`, with usage
annotations retained for checking.

## 4. Bodies, sequencing, and quotations

Items execute left to right. Concatenating two bodies concatenates their kernel
programs. There is no implicit application, precedence rule, or hidden stack
manipulation. A bare word name resolves to `w`; `prim p` resolves to
`prim π`; a kernel atom resolves to the atom of the same name.

Quotation brackets are first-class quotation literals. The body between `[` and
`]` is elaborated independently as a program with an inferred effect, then
the whole quotation elaborates to kernel `[p]` and pushes `⟦p⟧`. Its usage
follows the frozen recursive rule: a closed quotation is `many`; capturing a
linear value is `linear`. `call`, `dip`, `compose`, `quote`, and `if`
are ordinary kernel atoms with exactly the frozen typing and stepping rules.
There is no literal syntax for a quotation value other than brackets. `[` is
not a list and does not introduce a new data type.

### 4.1 `match`

    match = name , "match" , "{" , arm , { arm } , "}" ;
    arm   = word-name , [ "{" , word-name , "}" ] , "[" , { item } , "]" ;

`V match { ... }` takes a value of the variant `V` from the top of the stack
and runs the arm of its case. The type's name comes first, so that the arms
are known before any type is inferred:

    : or-zero ( forall ρ; ρ o:Option Int -- ρ n:Int )
      Option match { some [ ] none [ 0 ] } ;

    : area ( forall ρ; ρ s:Shape -- ρ n:Int )
      Shape match { square { side } [ side side prim * ] empty [ 0 ] } ;

`match` is a keyword only where arms follow it: before a `{` that starts no
sequence literal, so `match { 1 }` still calls a word named `match`. With no
name before it, such a `match` is refused, and so is `V match { }`, as a match
with no arms.

An arm's body starts with the stack that was below the matched value, and with
the case's payload, if it has one, on top. `c { x } [ body ]` names the
payload: it means exactly `c [ locals { x } { body } ]`, and `x` is a local in
every respect (section 5). Both forms may stand in one match. The braces hold
one name, and only a case with a payload has them. An arm sees the locals
around the match as the branch of an `if` does (section 5).

Every case has one arm, in any order, and there is no arm for all other cases.
To ask only whether a value is of one case, use `V.is-c`. All arms have the
same effect on the stack, as the branches of an `if` do.

A match erases to the kernel's `if` before locals are erased. The cases, in the
order declared, are halved until one is left, whatever order the arms are
written in. `MATCH l h` stands for the cases from `cₗ` up to but not including
`cₕ`, `case` for the primitive that gives the index of a value's case
(`dec.declared-data`), and `m` for `l + ⌊(h - l) / 2⌋`:

    MATCH l h = dup prim case m prim < [ MATCH l m ] [ MATCH m h ] if
    MATCH k (k+1) = ARMₖ

and `V match { ... }` on `n` cases is `MATCH 0 n`. `ARMₖ` is `drop` for a case
with no payload, or the primitive that reads the payload, and then the arm's
body. So a match on two cases is one test, and one on `n` cases tests, and
nests, at most `⌈log₂ n⌉` deep. A word nests quotations at most 32 deep, and a
match around or inside which one is deeper is refused
(`firth.type.match-nesting`). `V.is-c` is `prim case k prim =`, where `k` is
the index of `c`.

An error among these `if`s is reported as one of the match. Each arm is
checked in the match's place, in the order written, and the first that fails
there is reported, where it fails. When none does, the first arm that leaves
another stack than most arms do is.

A linear local from around the match is used once in every arm, or in none.
One that some arms use and others do not is refused at an arm that does not
(`firth.linearity.match-arm-usage`).

| Code | Condition |
| --- | --- |
| `firth.syntax.match-without-type` | `match { ... }` or `V.match { ... }`: no type stands before `match` |
| `firth.syntax.match-before-value` | `match x { ... }`, as other languages write it |
| `firth.syntax.wildcard-arm` | an arm `_` |
| `firth.syntax.qualified-case` | an arm names its case with its type, as in `Option.some [ ... ]` |
| `firth.syntax.arm-separator` | `,`, `;` or `|` between arms |
| `firth.syntax.arm-binding` | a payload is named with no braces, as in `some(x)` or `some x` |
| `firth.syntax.empty-arm-binder` | an arm's braces are empty |
| `firth.syntax.arm-binder-names` | an arm's braces hold more than one name, or something that is no name, as `_` |
| `firth.syntax.arm-body` | no body in brackets follows the case, or the name in braces |
| `firth.syntax.literal-arm` | a literal stands where an arm's case should, as in `Bool match { true [ ... ] ... }` |
| `firth.syntax.malformed-match` | something else that is no name starts an arm |
| `firth.type.match-not-type` | the name before `match` is no variant |
| `firth.type.match-unknown-case` | an arm names a case the variant does not have, `else` included |
| `firth.type.match-duplicate-case` | a case has two arms |
| `firth.type.match-no-payload` | braces on the arm of a case without a payload |
| `firth.type.match-non-exhaustive` | a case has no arm |

The errors of the types of arms are in `spec/types/type-system.md` section 5.

## 5. Named-local sugar

`locals {a b c} { body }` is an elaborator macro. It takes the top three input
values, naming them in declaration order from bottom to top, and elaborates
each name occurrence in `body` as a demand for that value. It creates no
variable or environment in the kernel.

A block that is the first item of a word's body binds that word's inputs: its
`k` names bind the top `k` inputs of the stack effect, in the effect's order.
When one of those names is a name the stack effect gives to an input, it must
be bound to that input; otherwise the program is refused with
`firth.name.locals-order`, before erasure. The rule exists because reversed
names over inputs of one type check and compute the wrong result. Names the
stack effect does not declare are unconstrained, as are blocks that are not the
first item and blocks with more names than declared inputs, which the checker
refuses on its own terms. Every word breaking the rule is reported in the one
diagnostic, with what each name of its block would hold and the block to write
instead: the stack effect's input names from the deepest input the block names
up to the top. A repeated label, or one the body already uses for a word or a
local, is numbered with a name nothing else uses. When that
block is not a reordering of the old one, the report also names the body edits
it needs. Each declared name keeps the input it names; each other name stands
for an input no name claims, and the body writes that input's name for it.
The values the old block left on the stack for the body are read as the
deepest inputs no name claims, and the body starts by pushing them. Each
edit is applied to the word and checked before it is stated. When the edited
word is refused where the word as written was accepted, or earlier in the
source than the word as written, the report states no edit and says only that
the body must be rewritten for the names it binds (`dec.locals-input-order`).

### 5.1 Complete erasure algorithm

The eraser maintains a symbolic stack `S`, bottom to top. Each entry is a
unique slot identity with its usage and type, for example
`[w:World^linear, t:Text^many]`. It also maintains the remaining sequence
of body items and the number of future demands for each slot. A local name is a
slot demand, not a kernel atom.

For a demand of slot `x` sitting `n` places below the top of `S`, canonical
`focus(x,S)` is empty when `n` is 0, `swap` when `n` is 1, and `roll n`
otherwise: one kernel step that moves `x` to the top and keeps the other values
in order. For example, focusing the bottom of `[a,b,c]` emits `roll 2` and
leaves `[b,c,a]`. Focus never copies or discards a value.

A local name is a select operation that places its slot on top for the next
ordinary item. If a select of slot `x` is followed by further selects of `x`
in the same body, and `x` is `many`, it copies `x` to the top with `pick n`
(`dup` when `n` is 0), the same as copying `x` where it sits and then focusing
the copy, which sits directly above `x`. The copy receives a fresh
identity and is the one selected; the original stays available. The last select
of `x` makes no copy and focuses the original identity itself. Making one copy
per select, rather than all copies at the first select, keeps the stack, and
therefore every later focus, as shallow as the locals in scope. A selected
identity is marked used and removed from the available set immediately, so
consecutive demands select distinct identities. A used identity never becomes
available again; an ordinary word or primitive may consume it or leave it on
`S` according to its declared stack effect. An identity that is still
available is a name, not a stack value: the body sees only the values that are
not unused locals, as if the block had taken its values off the stack. A
nested block binds the top values the body can see, naming them where they
sit, so binding emits no code. An atom, word or primitive runs on the values
the body can see: unused locals lying among the values it takes are first
moved to the top with `focus`, and it then runs beneath the unused locals on
top, as `[ item ] dip` once per local. For example, in
`locals { a } { 1 prim + }` the `1` is added to the value below `a`: the
expansion is `1 swap [prim +] dip`, not `1 prim +`, which would add it to `a`. A name refers to
the innermost block that binds it, whatever the stack positions. The last
select counts every later select in the same block, including those inside
nested blocks and quotations. A select of an enclosing block's `many` local
always copies, because the inner block can't see uses after it ends; cleanup
of the enclosing block drops the copy left over. When a block ends, whatever
is left of its locals has been used and becomes anonymous, so its names no
longer shadow the enclosing ones. A linear slot must have exactly one select
and is never copied. Ordinary words and primitives then apply their declared
stack effects to `S`, consuming and producing fresh slot identities as
appropriate. The kernel type checker validates every transition.

At the end of the block, cleanup repeatedly chooses the unused declared-local
slot identity nearest the top of the current stack (breaking any tie by the
stable bottom-to-top slot order), emits `focus(x,S)`, and then emits `drop`.
Fresh identities produced by ordinary items and identities marked used by a
select are not cleanup candidates. The stack state is updated after each
removal. A linear slot with no select, or any slot that would need to be
silently discarded, is an error.

This is a total algorithm: the finite body is scanned once, each focus and
copy emits at most one atom, each usage count is finite, and the
copy-per-select rule gives exactly one identity to every demand. It fails with a diagnostic if a name is absent, a required focus is not
represented by the current typed stack, or a linear usage count is not exactly
one. The canonical output is therefore unique and contains only kernel atoms,
dictionary words, primitives, and recursively constructed quotation literals.

The frozen `dip` atom is never emitted bare. Its only legal expansion is
`[q] dip`: first recursively erase `q` to a complete kernel program, construct
the quotation literal `[q]`, push it above the protected top value, then emit
`dip`. Its state transition is:

    (S · v, [q] dip)  ->  (S' · v)  when  q : S -> S'

The quotation is therefore an explicit operand, exactly as required by the
kernel rule. The recursive focus definition and the finite body scan make the
expansion total, with no search or implementation-defined choice.

The expansion is checked normally, so locals cannot bypass stack, usage, or
refinement checking.

A quotation literal records the stack effect of its body as a pair (values
taken, values left) when every step of the body has a known effect. The body is
erased against the smallest number of anonymous input values for which no step
lacks inputs, so the pair is exact. `quote` gives `(0, 1)`; `compose` combines
the two pairs; `if` uses its branches' common effect, or that of the one that
takes more values, if both change the depth alike. The checker gives both one
type, so where only one has a word in it that never returns, the depth changes as
the other one says. But the one that never returns runs up to there, so the
values taken are again those of the one that takes more: with `(2, 0)` and
`(0, 0)`, of which the first never returns, the effect is `(2, 2)`. So it is for
the quotation that an `if` chooses between two, unless one of them has to run on
the caller's stack (below) and takes fewer values: then the effect is not known.
`call`, `dip` and `if` then move `S` by that effect, and fail when `S`
holds fewer values than it takes rather than truncating. The effect is not known
of `[ call ]`, of an input `g:[ ρ -- ρ2 ]`, and of a quotation that a word
returned if its type takes a quotation, nor of the quotations that one leaves.
Running one leaves `S` inexact from there on, and nothing is known any more of
the quotations in it: a later select or cleanup of a local fails with
`firth.elaboration.untracked-local` rather than guess where the local is.

A called word moves `S` by its declared inputs and outputs, and by what the
quotations it is given do to the stack below its inputs. It cannot look into a
row, so it has only the row it is called on and the rows that these quotations,
and the ones that they leave, make of that row. Where `[ ρ a -- ρ2 b ]` is
declared and the quotation given takes `t` values and leaves `l`, `ρ2` is `ρ`
with `|a| - t + l - |b|` values more, its height. This gives how many values
more or fewer than before lie below the word's outputs. After `: ap (forall ρ
ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2) call ;`, `[ 8 ] ap` leaves one value more.

The call reaches the values below its inputs that a quotation takes, and those
that a quotation passes on as outputs it declares. For a quotation that is run
at a row of height `h` these are the top `t + max(|b| - l, 0) - |a| - h`
values. After `: less (forall ρ ρ2; ρ f:[ ρ -- ρ2 z:Int ] -- ρ2) call drop ;`,
`[ ] less` reaches one value, though `[ ]` takes none: `less` has it as `z`. A
quotation with a call in it that never returns is asked what a row is only
where no other leads there. A block has taken its values off the stack, so
neither the word nor a quotation it runs sees an unused local: one that lies
among the values reached is first brought above them, and the word is run
beneath it by `dip`.

Where the effect of a quotation given is not known, all unused locals are
brought above; in a quotation's body `S` is then inexact, and in a word's it is
not, as every later position is counted from the top. How many values lie below
is then not known. So where a branch of an `if` has such a call, and the two
branches seem to leave different numbers of values, `S` is inexact after the
`if`. That is not the case of a branch that never returns, after which `S` is
what the other one leaves. No other value is moved out of the way of such a call either, as it might be
one that the quotation takes. One case is excepted: in a word's body, while `S`
still holds all that lies above the caller's row, the values are moved as far
as the quotations of known reach need, since nothing can take a value of that
row. An input whose type names
two rows, as `g:[ ρ a -- ρ2 b ]`, has no known effect in the word. There `S`
loses `|a|` values and gains `|b|`, as if the rows were of one height. The
values on top are then right, and so is how many lie above the caller's stack
once other inputs have led back to it.

A quotation that a word returns at a row that one of its inputs names reaches
as far as the quotations given for that row. A call of a word that returns one
at its own row is made on the caller's stack, with the values above that moved
away and back, if the word leaves the row that it finds. Any other word that
returns one at a row of its inputs is called where it stands; only where the
checker refuses the word around it, with or without parked locals (below), are
all such calls made on the caller's stack instead, and that is used if it is
accepted. If it is not, or no such word is called, the opposite is tried last,
with half of the work that is left (below): the word that keeps its row is
called where it stands too, unless it is given a quotation that has to run on
the caller's stack, and the quotation it returns is run where that stands. So is
a quotation that only leaves one that a parked local ties to its stack. A word whose output row is in none of its inputs, as
in `ρ -- ρ2`, never returns, and is taken to leave the stack below its inputs
as it was.

A quotation inside a block may use the block's locals, and those of enclosing
blocks. Its body is erased on its own, so the quotation is closed over the
locals it uses where it is built: `[ s ]` using `x` and `y` becomes
`x quote y quote compose [ locals { x y } { s } ] compose`. The values are
selected like any other use; when the quotation runs it pushes them and binds
them again, so `s` is erased as the body of an ordinary block, and the
constant prefix has the known effect `(0, 2)`.

A quotation in a local has one type, and so one stack below what it takes
(`spec/types/type-system.md` section 2.2), while two uses of the local can lie
above different values. A word is erased as above first, and that is its
program when the checker accepts it. Where the checker refuses it, locals that
hold a `many` quotation of known effect are *parked*, until the word is accepted
or nothing helps (`dec.quotation-in-locals`). When erasure sees more than eight
of them run on stacks that differ in depth or in where they hold quotations, those
are parked first, together, if that gets the check further. From there each step
takes the first of these that does: one more local parked, one that several
quotations capture parked in all of them, all parked, all that are parked but
one, all but one. Locals used more than once come first, and among them those
used nearest before the error; at most eight of a kind are tried. With more than
four locals to choose from, the search ends where neither the nearest one, nor
all, nor a quotation of its own at every use would get the check further. The
search ends at once where a primitive or a word is given a value of another type
than it takes, or a word leaves one of another type than it declares, or the two
branches of an `if` leave values of different types, when both types are fully
known and neither is a quotation's: no stack is to blame for it. It goes on where
a quotation that is run does not fit the stack, as the types may differ below what
the quotation takes.

The search has a limit, which is counted in work and not in time, so that a word
is accepted or refused alike on every machine. Checking an erased word is as much
work as the sum, over its kernel program and each quotation in it, of the
operations of that body times one more than the most values that erasure saw on
its stack, those that its last operation leaves included. Erasure does not see how
many values a quotation of unknown effect leaves when it runs, so any it adds do not
count. The
search, with the checks that look for two uses to report, may do 20,000,000 in
all, not counting the first check. It stops before a check that would pass that.
The word is then refused with the checker's first report, which says that the
search was stopped and that the word may be right, unless a mistake of the kinds
that end the search at once is found, or a value is missing, which is then
reported instead. A search that stops at a `match` is reported there, with
`firth.type.match-arm-mismatch`, and the report says that it is not known whether
the arms are right. Where the arms of a `match` do not agree or one is wrong, the
checks that look for which one have one more limit of the same size, together, not
counting the first check of each arm and of each comparison. Once it is spent, the
report is of the `match` and does not name an arm. The count is that of the
reference elaborator's own erasure and search, so another implementation may
accept a word that this one refuses at the limit. Every use of a parked local runs
its quotation on the stack below all that the body around the local's block took
or made: in a word, its row. The values above that, other than the ones the
quotation takes, are moved away first and back after, as for a quotation the word
declares as an input. So
`[ 1 prim + ] locals { x q } { x q call q call }` erases to

    [ 1 ; prim + ] ; swap ; pick 1 ; roll 2 ; [ call ] ; dip ; call

in which the first `call` runs without the second copy of the quotation below
it. A quotation that uses a parked local of the body around it runs on that
same stack; one whose own body holds the block does not. A word whose uses of
one local need two stacks even so, such as one that runs a quotation and then
returns it to run on any stack, is refused. Where two uses of one local are found
that explain the refusal, among those nearest the error, the code is
`firth.type.quotation-two-stacks`; otherwise it is the one of the rule that
failed.

The two quotation literals written just before an `if` are not closed over
anything (`dec.if-in-place`). In `c [ a ] [ b ] if` the condition is brought
above the locals, and each branch is erased against the symbolic stack `S` that
is left once `if` has taken it, so its uses select locals where they are:

1. A branch first drops each `many` local that neither it nor anything after
   the `if` uses.
2. In a branch a use is the last one, and moves the local, when neither the
   rest of the branch nor anything after the `if` uses it. Otherwise it copies.
3. Both branches must leave the same number of values. A local used after the
   `if` may then lie at different depths; moves at the end of one branch bring
   its stack to the order of the other's.
4. A linear local is used exactly once on every path: once in each branch, or
   in neither. One used in one branch only is refused
   (`firth.linearity.branch-usage`), and one used in a branch and again after
   the `if` is a copy (`firth.linearity.copy`).

When neither branch uses a local that is still on the stack, and something
after the `if` uses one, the whole `if` may instead be run below the unused
locals, under one `dip`. That way is taken when it is cheaper along a branch
and no less is known of the stack after it. The two ways differ in cost only.

When the effect of a branch is not known, `S` is inexact after the `if`, as
above. A quotation that reaches an `if` in any other way, as a local or
through a word, is a value and is closed over the locals it uses.

The same algorithm is applied recursively to every nested quotation or local
block. Each body is erased against its own typed symbolic stack, and each local
declaration creates a fresh identity family scoped to that body; no local copy
identity is selected across a quotation boundary. The completed unique kernel
expansion of a nested body is then used as the body of its enclosing quotation
or local expansion.

A word that the checker accepts is checked once more
(`dec.locals-placement-check`): its source and its erased program are read side
by side, with an opaque type for the value that each local holds. The word is
refused with `firth.elaboration.misplaced-value` unless this confirms that each
use selects its own local, that no operation takes or moves a value that a local
holds, that the other values keep their order, and that no operation reaches a
value moved out of its way or leaves one on the wrong side of it. A word refused
in this way may be right, and the report says that the limit is the compiler's.
The check is tested and not proved.

The linter reports `LOCAL_DEPTH` when a local block declares more than four
names, and `STACK_JUGGLE` when a body, outside its quotations, has more than
four stack operations (`dup`, `drop`, `swap`, `dip`) in a row as written. A run
goes on into a `locals` block and past its end; how a local's value is moved
does not count (`dec.stack-juggle-as-written`). Splitting the word is
recommended for both. It reports `LOCAL_HIDES_WORD` at a local with the name of
a word that the body could otherwise call by that name, and names the word's
file and line. These are warnings, not typing rules.

## 6. Worked elaborations

Assume Γ contains `Int^many`, `Bool^many`, and `prim +` with effect
`Int^many Int^many → Int^many`:

    : inc ( forall ρ; ρ n:Int^many -- ρ n:Int^many ) 1 prim + ;

Its body is exactly:

    lit 1 ; prim +

A word reference `arith.inc` elaborates to the single atom `arith.inc`, not
to an inline copy. For quotation and conditional syntax:

    : choose-inc ( forall ρ; ρ n:Int^many b:Bool^many -- ρ n:Int^many )
      [ 1 prim + ] [ ] if ;

The body is:

    [ lit 1 ; prim + ] ; [ ] ; if

The branches both have effect ρ n:Int^many → ρ n:Int^many after elaboration.
The frozen `if` rule therefore accepts the example. Unequal branch effects are
always rejected; surface syntax cannot weaken that rule.

For a local permutation:

    : add-top-two ( forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many )
      locals { a b } { a b prim + } ;

The canonical expansion is `swap swap prim +`: the first select focuses `a`,
the second focuses `b`, and `prim +` then consumes the top two values.

`prim io.write-out` has the effect `World^linear Text^many → World^linear`:

    : write-once ( forall ρ; ρ w:World^linear t:Text^many -- ρ w:World^linear )
      locals { w t } { w t prim io.write-out } ;

Its local expansion is `swap swap prim io.write-out`; the linear value occurs
exactly once. The `World` needs no name: `prim io.write-out` alone is the same
word.
Writing `1`, or any literal with a linear type, is rejected before expansion.

## 7. Machine-authorship requirements

The grammar and elaborator shall enforce:

1. **Unambiguous and deterministic.** Tokenisation uses longest match for
   qualified names and escapes. Delimiters are explicit; lookup reports every
   collision; parsing and local expansion have no implementation-defined choices.
2. **Word-level granularity.** Every definition has one name, one boundary
   contract, and one independently checkable body. Replacing a word changes a
   dictionary entry, not hidden global state.
3. **Concatenative composition.** A sequence is meaningful by concatenation.
   Higher-order behaviour is visibly expressed by quotations and kernel atoms.
4. **Greppable and diffable.** Definitions begin with `:`, end with `;`, and
   effects are searchable boundaries. Canonical formatting preserves source
   order and uses qualified names when ambiguity exists.
5. **Local reasoning.** The body plus declared callee signatures determine the
   checked kernel term. Refinements attach at the boundary and diagnostics
   identify the exact word and stack row at failure.

These are conformance and lint requirements, not additional kernel semantics.
Any future convenience syntax must specify a total erasure to this same atom
set before entering v0.1.
