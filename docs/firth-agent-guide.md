# Firth v0.1 Agent Language Guide

Version: 0.1

This guide is the complete language input for an agent authoring a small Firth
application. The companion manifest names the machine-facing diagnostic
interface and the versioned source-to-execution entry points. Do not infer
syntax, typing, ownership, or failure handling from host-language conventions.

## 1. The programming model

Firth is concatenative. A program consumes the value stack from bottom to top,
then produces a new stack. Items in a body execute from left to right. There is
no implicit application, precedence rule, hidden variable, or implicit stack
shuffle.

The checked pipeline has four boundaries:

1. **Elaboration** parses source, resolves names, checks stack effects and
   linear ownership, refuses any source refinement annotation, and produces a
   checked kernel program.
2. **Compilation** lowers each checked kernel atom structurally to the target
   instruction set. Compilation must not change the program's stack effect or
   behaviour.
3. **Reference execution** evaluates the checked kernel program. This is the
   behavioural oracle.
4. **VM execution** runs the compiled target program with the same initial
   stack, primitive profile, and finite fuel when bounded comparison is used.

A successful application therefore has two matching observations: the
reference result and the VM result. A compiler or VM mismatch is an error, not a
new language meaning.

The language has one observable stack. Runtime call frames and instruction
pointers are administrative implementation state. Values, quotations, words,
primitive effects, terminal outcomes, and bounded traces are compared through
the machine-facing contracts in the manifest.

## 2. Lexical rules and source files

Identifiers are case-sensitive ASCII names. A word name begins with a letter
and may contain letters, digits, `-`, `?`, and `!`. Qualified names join word
names with `.`. Row variables begin with `ρ`. Integers may be negative.
Characters use single quotes. Strings use double quotes and the escapes `\\`,
`\"`, `\n`, `\r`, and `\t`. A character literal takes no escapes: write the
number, `10` for a newline and `9` for a tab.

A line comment begins with `\` and ends at the newline. A block comment begins
with `(*` and ends at the first `*)`; block comments do not nest. Unterminated
strings and comments are errors.

A source file contains imports, vocabulary declarations, `use` declarations,
exports and word definitions:

```text
import "<path>.firth";
export <name> ...;
vocab <name> { ... }
use <vocabulary> [as <alias>];
: <word-name> <stack-effect> <body>;
```

The outer file is an implicit vocabulary. Within its file a word declared in a
vocabulary is visible from every vocabulary by its qualified name, and a word
declared outside any vocabulary is visible everywhere by its plain name. Other files see a
word only if it is exported (below). A qualified reference is resolved by its canonical name.
An unqualified reference is accepted only when exactly one visible candidate
exists. Ambiguous or missing names are errors: if a vocabulary `v` and the top
level both define `w`, write `v.w` inside `v`. A top-level word has no qualified
name, so to call it there, rename one of the two words. Definitions in one vocabulary are visible
throughout that vocabulary, so recursive words may be declared without textual
forward declarations.

A program may span files. `import` lines come first, and the path is relative
to the importing file's directory (letters, digits, `.`, `_`, `-`, `/`, ending
in `.firth`; `..` is allowed but may not leave the source root). Inside a file
words are visible as described above. Across files only words listed in
`export` are visible, and only from files you import directly: imports are not
transitive.

A path that starts with `std:` names a file of the standard library, which comes
with the toolchain: `import "std:decimal.firth";` works from any directory, with
no option. These are all its types and words, with the row `ρ` left out of each
effect. The comment above a word in its file says more. `std:core.firth` also
exports four stack shuffles and an example, which no program needs:
`core.identity`, `core.duplicate-int`, `core.discard-int`, `core.exchange-int`
and `core.example`.

```text
\ ---- std:option.firth
variant Option T { some:T none }
option.or-else ( o:Option T other:T -- x:T )   \ the value, or other
option.map ( o:Option T f:[ x:T -- y:U ] -- p:Option U )
option.and-then ( o:Option T f:[ x:T -- p:Option U ] -- p:Option U )
option.or ( o:Option T p:Option T -- q:Option T )   \ the first that holds a value

\ ---- std:result.firth
variant Result T E { ok:T error:E }
result.or-else ( r:Result T E other:T -- x:T )   \ the value, or other
result.map ( r:Result T E f:[ x:T -- y:U ] -- s:Result U E )
result.map-error ( r:Result T E f:[ e:E -- g:F ] -- s:Result T F )
result.and-then ( r:Result T E f:[ x:T -- s:Result U E ] -- s:Result U E )
result.to-option ( r:Result T E -- o:Option T )
result.from-option ( o:Option T e:E -- r:Result T E )   \ e when there is no value

\ ---- std:sequence.firth
seq.each ( xs:Seq T f:[ x:T -- ] -- )
seq.fold ( xs:Seq T acc:U f:[ acc:U x:T -- acc:U ] -- acc:U )
seq.try-fold ( xs:Seq T acc:U f:[ acc:U x:T place:Int -- r:Result U E ] -- r:Result U E )   \ ends at the first error
seq.map ( xs:Seq T f:[ x:T -- y:U ] -- ys:Seq U )
seq.filter ( xs:Seq T keep:[ x:T -- r:Bool ] -- ys:Seq T )
seq.find ( xs:Seq T wanted:[ x:T -- r:Bool ] -- o:Option T )
seq.any? ( xs:Seq T test:[ x:T -- r:Bool ] -- r:Bool )   \ false for an empty xs
seq.all? ( xs:Seq T test:[ x:T -- r:Bool ] -- r:Bool )   \ true for an empty xs
seq.range ( start:Int stop:Int -- ns:Seq Int )   \ without stop
seq.take ( xs:Seq T n:Int -- ys:Seq T )   \ the first n, or all
seq.skip ( xs:Seq T n:Int -- ys:Seq T )   \ without the first n
seq.reverse ( xs:Seq T -- ys:Seq T )
seq.zip-with ( xs:Seq T ys:Seq U f:[ x:T y:U -- z:V ] -- zs:Seq V )   \ as far as the shorter goes
seq.sort ( xs:Seq T before:[ a:T b:T -- r:Bool ] -- ys:Seq T )   \ stable; before says whether a must come before b

\ ---- std:text.firth
text.join ( parts:Seq Text separator:Text -- t:Text )
text.split-byte ( t:Text separator:Int -- parts:Seq Text )   \ at each byte separator
text.lines ( t:Text -- lines:Seq Text )   \ without the newlines
text.words ( t:Text -- words:Seq Text )   \ split at white space, none empty
text.trim ( t:Text -- t:Text )
text.starts-with? ( t:Text start:Text -- r:Bool )
text.ends-with? ( t:Text end:Text -- r:Bool )
text.holds-at? ( t:Text wanted:Text i:Int -- r:Bool )   \ whether t has wanted at place i
text.find ( t:Text wanted:Text -- place:Option Int )
text.find-byte ( t:Text b:Int -- place:Option Int )
text.has-byte? ( t:Text b:Int -- r:Bool )
text.byte-from ( t:Text b:Int i:Int -- i:Int )   \ the first b from i on, or the length
text.place-where ( t:Text i:Int wanted:[ b:Int -- r:Bool ] -- i:Int )   \ the first such byte from i on, or the length
text.byte-or ( t:Text i:Int other:Int -- b:Int )   \ the byte at i, or other outside t
text.repeat ( t:Text n:Int -- all:Text )
text.pad-left ( t:Text width:Int -- t:Text )   \ spaces before, up to width bytes
text.pad-right ( t:Text width:Int -- t:Text )   \ spaces after
text.lower ( t:Text -- t:Text )   \ ASCII letters only
text.upper ( t:Text -- t:Text )   \ ASCII letters only

\ ---- std:bytes.firth
bytes.tab ( -- b:Int )
bytes.newline ( -- b:Int )
bytes.carriage-return ( -- b:Int )
bytes.between? ( b:Int low:Int high:Int -- r:Bool )   \ both ends included
bytes.digit? ( b:Int -- r:Bool )
bytes.letter? ( b:Int -- r:Bool )
bytes.blank? ( b:Int -- r:Bool )   \ space, tab, carriage return
bytes.space? ( b:Int -- r:Bool )   \ those and newline

\ ---- std:checked.firth
\ none when the exact result does not fit an Int
checked.add ( a:Int b:Int -- sum:Option Int )
checked.sub ( a:Int b:Int -- difference:Option Int )
checked.negate ( a:Int -- negated:Option Int )
checked.mul ( a:Int b:Int -- product:Option Int )
checked.quotient ( a:Int b:Int -- quotient:Option Int )   \ rounds towards zero; none for a divisor of 0
checked.remainder ( a:Int b:Int -- remainder:Option Int )   \ the sign of a; none for a divisor of 0

\ ---- std:decimal.firth
variant DecimalError { malformed too-large }
decimal.show ( n:Int -- t:Text )
decimal.parse ( t:Text -- number:Result Int DecimalError )   \ optional -, then digits; leading zeros allowed

\ ---- std:map.firth
record Entry K V { key:K value:V }     \ and the type Map K V; Map.empty is an empty map
map.get ( m:Map Text V key:Text -- value:Option V )
map.has? ( m:Map Text V key:Text -- r:Bool )
map.put ( m:Map Text V key:Text value:V -- m:Map Text V )   \ adds or replaces
map.update ( m:Map Text V key:Text absent:V change:[ v:V -- v:V ] -- m:Map Text V )   \ change runs on the value, or on absent for a new key
map.remove ( m:Map Text V key:Text -- m:Map Text V )
map.get-by ( m:Map K V key:K before:[ a:K b:K -- r:Bool ] -- value:Option V )   \ the -by words are for keys of any type
map.put-by ( m:Map K V key:K value:V before:[ a:K b:K -- r:Bool ] -- m:Map K V )
map.update-by ( m:Map K V key:K absent:V change:[ v:V -- v:V ] before:[ a:K b:K -- r:Bool ] -- m:Map K V )
map.remove-by ( m:Map K V key:K before:[ a:K b:K -- r:Bool ] -- m:Map K V )
map.size ( m:Map K V -- n:Int )
map.fold ( m:Map K V acc:U f:[ acc:U key:K value:V -- acc:U ] -- acc:U )   \ in the order of the keys
map.entries ( m:Map K V -- entries:Seq (Entry K V) )   \ in the order of the keys
map.from-entries ( entries:Seq (Entry Text V) -- m:Map Text V )   \ the later of two with one key counts

\ ---- std:core.firth
core.min-int ( first:Int second:Int -- smaller:Int )
core.max-int ( first:Int second:Int -- larger:Int )
```

What a word works on comes first and a quotation last:
`prices 0 [ prim + ] seq.fold`, `names [ prim text.lt ] seq.sort`. A file that
names `Option` imports `std:option.firth` itself. A wrong name after `std:` is
reported with the files there are.

This counts the words of a text. `map.update` is also the way to collect values
in a sequence for each key: after a `map.get` the map still holds the sequence,
so a push on it copies all of it, or its last block of up to 1,024 integers, 8,192
booleans or 256 other items if it is longer than that.

```text
import "std:map.firth";
import "std:sequence.firth";
import "std:text.firth";

: count-words
  (forall ρ; ρ t:Text -- ρ counts:Map Text Int)
  text.words Map.empty
  [ locals { counts word } { counts word 0 [ 1 prim + ] map.update } ] seq.fold;
```

```text
\ lib/math.firth
export twice;
: twice (forall ρ; ρ n:Int^many -- ρ r:Int^many) dup prim +;

\ main.firth
import "lib/math.firth";
: main ( -- r:Int^many ) 21 twice;
```

An imported word keeps its own canonical name, with no file prefix. A name that
a file does not export is private to it: calling it from another file gives
`firth.name.not-exported`, and any other file may use the same name for a word
or type of its own. Two things are refused (`firth.name.duplicate-canonical`):
two files of one program that export the same name, and a file that defines a
name it also gets from a file it imports. So export only what others need, and
put a library's exported words in a `vocab` (export `util.twice`, then
`use util;`) so that they stay distinct.

A message names another file's private word or type with its file, as in
`Pair@lib/math.firth`. That is not a name to write in a program. The entry of a
run or a case is written as in its source, private or not, when it is a word of
the file that is run. `check --json` names words in the same way, as in
`helper@lib/math.firth`. The answers of `firthElaborate` and `firthCompile`,
traces, images and Lean exports have the kernel's name, in which a private name
of a file that exports something or is imported carries its file, as in
`helper..lib!math`. So giving a program its first `export` changes the kernel
names of its private words, but not how anyone writes them. The path in such a
name is from the source root, so under another `--root` the private words of the
same file have other kernel names, and a proof about them does not carry over
(files of the standard library do not have this limit).

Files load once each, imports first, the root last; cycles are refused. Each
file is checked on its own. An error in an imported file is reported with that
file's path, and the importer gets `firth.name.import-failed` at the import
instead of being checked. Fix the imported file first.

A body contains literals, quotations, kernel atoms, primitives, word names, and
local blocks:

```text
item ::= literal | quotation | kernel-atom | prim <name> | word-name
       | locals { <name> ... } { <body> }
quotation ::= [ <body> ]
```

The reserved kernel atoms are `dup`, `drop`, `swap`, `dip`, `call`, `compose`,
`quote`, and `if`. A primitive is written as `prim <name>`. The primitive name
must be present in the execution adapter's validated Gamma profile. A literal
is always a replayable `many` value. It cannot introduce a linear resource.

A string literal `"héllo"` is a `Text` value: the UTF-8 bytes of its
characters, after escapes, so `"héllo"` is six bytes long. A `Text` is a
sequence of bytes, from 0 to 255 each, and need not be UTF-8. Its primitives
work on bytes: `prim text.len` (`Text -- Int`), `prim text.at` (`Text Int --
Int`, the byte at an index), `prim text.slice` (`Text Int Int -- Text`, bytes
from start up to but not including end), `prim text.concat` (`Text Text --
Text`, the lower text first), `prim text.eq` (`Text Text -- Bool`) and `prim
text.lt` (`Text Text -- Bool`, bytewise order with bytes read as 0 to 255, a
proper prefix first), `prim
text.to-bytes` (`Text -- Seq Int`) and `prim text.from-bytes` (`Seq Int --
Text`). An index out of range, a slice unless `0 <= start <= end <= length`,
and a byte outside 0 to 255 trap with `primitive-fault`. A character literal
`'a'` is the `Int` of its code point (97); only an ASCII character is a single
byte, so `'a'` equals `"a" 0 prim text.at` but `'é'` (233) is not a byte of
`"é"` (195 169).

The guide's MVP profile permits source-visible `Int`, `Bool`, `Text` and `Unit` values,
sequences, records and variants of them (sections 4.1 and 4.2), plus the linear `World` that the input and
output primitives (`prim io.*`, section 8.3) take and give back. The companion
manifest lists the part of it that the MVP corpus uses.

`Unit` has one value, written `unit`. Use it where a type is needed and there is
nothing to say: `Result Unit Text` for a check that only succeeds or fails
(`unit Result.ok`), and `Map Text Unit` for a set (`unit map.put`). `unit`,
`true` and `false` are literals, so no word, local, stack item, vocabulary, field
or case of a variant may have one of these names.

## 3. Stack effects

Every word declares a parenthesised effect. Stack entries are written bottom to
top, with the right side representing the resulting top of stack:

```text
(forall ρ; <inputs> -- <outputs>)
```

A row variable is a stack tail, not a value. It must be bound in `forall` when
it appears in the effect. A value entry is `name:Type^usage`. `^many` is the
default usage and may be omitted. A linear value must be written `^linear`.
Names identify diagnostic anchors and refinement inputs. They do not affect
runtime type equality.

Examples:

```text
( -- n:Int^many )
(forall ρ; ρ n:Int^many -- ρ n:Int^many)
(forall ρ; ρ w:World^linear t:Text -- ρ w:World^linear)
```

The type language uses declared nominal base sorts and quotation types:

```text
Usage       = many | linear
BaseType    = Sort^Usage
ValueType   = BaseType | [ StackType -- StackType ]^Usage
StackType   = Row | StackType ValueType
WordType    = forall Row...; StackType -> StackType
```

A word can take or return a quotation. Declare what the quotation takes and
leaves, with a name for each value, and the usage of the quotation itself
after the `]`:

```text
: each (forall ρ; ρ xs:Seq Int f:[ x:Int -- ] -- ρ) ...
: fold (forall ρ; ρ xs:Seq Int acc:Int f:[ acc:Int x:Int -- acc:Int ] -- ρ r:Int) ...
: adder (forall ρ; ρ n:Int -- ρ f:[ x:Int -- y:Int ]) locals { n } { [ n prim + ] };
```

- In the body, push the quotation's inputs, then the quotation, then `call`:
  `acc x f call`. Other values and locals may be on the stack; the elaborator
  moves them out of the way. `examples/programs/README.md` gives the cost.
- An input quotation runs on the caller's stack: `0 xs [ prim + ] each` adds
  each element to the `0`. It must leave that stack with the same types in
  the same places.
- At a call, a quotation that takes or leaves other values is refused with
  `firth.type.callback-mismatch`, which names the parameter. So is one that
  needs a value below its inputs that is not there, like `[ prim + ] each` with
  no starting value. One that changes the type of a value there, like
  `0 xs [ drop 0 prim < ] each`, is refused with
  `firth.type.callback-changes-stack`. One that uses
  only some of the values fits when what it leaves alone is what the word
  expects back: `[ ]` fits `f:[ x:Int -- y:Int ]`.
- An output quotation runs on any stack. If it runs a quotation the word was
  given, as `f g compose` does, it runs only on the word's row, so write the
  row: `h:[ ρ x:Int -- ρ y:Int ]`.
- A quotation left by another quotation has to take exactly the values its
  declared type gives it if it runs a quotation that the word was given. Name
  the ones it does not need and put them back first:
  `[ drop [ locals { x } { x b f call drop } ] ]`.
- Where an `if` chooses between two quotations and one runs a quotation the
  word was given, the other cannot take more values than it:
  `a b c [ [ locals { x y } { x y f call } ] ] [ [ swap ] ] if call`, not
  `a b c [ [ f call ] ] [ [ swap ] ] if call`. To run a quotation inside another one, name it:
  `[ x f call ] call`, not `x f [ call ] call`.
- A quotation held in a local, whether written there or returned by a word, can
  be run or given to words more than once: with `q` from
  `[ 1 prim + ] locals { xs ys q }`, `xs q seq.map ys q seq.map` works, and so
  do `1 q call 2 q call` and `1 q call q call`. The cost is that of an input
  quotation. Three things are refused. A quotation can't be returned to run on
  any stack and also be run in the word (`x q call q`) or returned a second time
  (`q q`): write it again in place of one `q`, or call again the word that made
  it. When `q` leaves a quotation, what it leaves can't be run straight away
  at each use, as in `1 5 q call call 2 6 q call call`: name each one,
  `5 q call locals { p } { 1 p call }`. And `q` works on one type of value, even
  if its text would work on any: after `1 q call`, `"a" q call` is refused.
  Write the quotation again for the other type.
  A copy made with `dup` outside a local is not moved out of the way: name the
  quotation instead.
- `^linear` on an input quotation means that the body uses it exactly once on
  every path. Such a word takes any quotation, one that captured a linear
  value included. In `[ ... ] [ ... ] if` use it in both branches, or in
  neither and after the `if`; one that a single branch uses is refused with
  `firth.linearity.branch-usage`. Two of them have to be left in the same order
  by both branches. It cannot be an output.

A word can be written once for many types. Bind type variables after the row:
each is one capital letter, with digits after it if you like (`T`, `U1`), and
has no usage.

```text
: exchange (forall ρ A B; ρ a:A b:B -- ρ b:B a:A) swap;
: apply (forall ρ T U; ρ x:T f:[ x:T -- y:U ]^linear -- ρ y:U) call;
: twice-length (forall ρ; ρ t:Text -- ρ n:Int) [ prim text.len 2 prim * ] apply;
```

- Call it like any other word. The types come from the values on the stack,
  so every type variable must be in an input (a quotation's type counts), and
  no type is written at the call.
- The body must work for every type: it may move, copy or drop a `T`, or hand
  it to a quotation or to another generic word. `prim +` on a `T` is an error
  in the word itself, even if every caller passes an `Int`.
- A variable stands for a type of data or for `World`, not for a quotation's
  type. A word that copies or drops its `T` cannot be used at `World`.
  A value declared `Int^linear` cannot be given for a `T`: write a word that
  declares it.
- `Seq T` is a sequence of any type of data, and `prim seq.len`, `prim seq.at`
  and the others of section 4.1 work on every one:
  `examples/programs/generic-seqs.firth` has `map`, `fold` and `filter`.
  A word that puts a `T` in a sequence, a record or a variant, or compares it
  with `prim =`, cannot be used at `World`.
- A generic word may call itself with its own type variables, not with
  a larger type such as `Seq T`.
- A generic word cannot be the `--entry` of a run. Write a word that calls it.
  A compiler message may name one as `apply[Text,Int,^many]`: the word as
  compiled for those types.

`many` values may be duplicated or discarded. `linear` values may be moved or
consumed exactly according to their checked ownership flow. There is no
conversion from `linear` to `many`. A linear value must not be duplicated,
silently discarded, or consumed by two execution events.

The checker unifies rows from the top down and performs an occurs check. An
unresolved residual equation is a type failure, not a guessed default. The
checker does not select among overloads or use source order as a default. A
word call instantiates fresh row variables for the word's prenex scheme. A
local quotation is checked at one monomorphic use site.

## 4. Body operations and quotations

Concatenation applies each item's effect to the current stack. The core rules
are:

| Item | Stack action |
| --- | --- |
| literal | Push a declared `many` literal. |
| `dup` | Duplicate a top `many` value. |
| `drop` | Remove a top `many` value. |
| `swap` | Exchange the top two values. |
| `call` | Consume and execute one quotation. |
| `dip` | Consume a quotation, execute it below the protected top value, then restore that value. |
| `compose` | Consume two quotations and push their concatenation. Ownership is the meet of both quotation usages. |
| `quote` | Move the top value into a one-slot quotation. A linear capture makes the quotation linear. |
| `if` | Consume a `many` Boolean and two `many` quotations with equal effects, then execute the selected branch. |
| word name | Resolve and execute the dictionary word. |
| `prim p` | Apply the deterministic Gamma transition for primitive `p`. |

A quotation is written with brackets. It is code, not a list:

```text
[ 1 prim + ]
```

A closed quotation containing only `many` values is `many`. A quotation that
captures a linear value is `linear`, and cannot be copied or dropped. `if`
requires both branches to have the same effect and to be `many`, because the
unchosen branch may be discarded. Branches written at the `if` capture nothing:
they find the locals on the stack. `compose` preserves a linear ownership
footprint instead of weakening it.

Named locals are pure sugar. They do not create variables or an environment.
`locals {a b} { a b prim + }` selects the declared stack entries, emits the
canonical structural operations, and then checks the resulting kernel program.
A `many` local selected several times is copied with `dup`. A linear local must
be selected exactly once. A local hides a word of the same name in its block:
the name is then the value, and `firth check` warns
(`firth.elaboration.local-hides-word`). Unused declared locals are explicitly focused and
dropped only when their usage permits it.

For example, this word adds its two inputs:

```text
: add-top-two
  (forall ρ; ρ a:Int^many b:Int^many -- ρ result:Int^many)
  locals { a b } { a b prim + };
```

Its canonical structural prefix is `swap swap`, followed by `prim +` when the
primitive consumes the selected values in that order. The source local names
are not runtime names.

### 4.1 Sequences of any type

`Seq T` holds values of one type of data: `Seq Text`, `Seq (Seq Int)`, or a
sequence of a type the program declares. These primitives take every one, and
the type comes from the values on the stack:

```text
prim seq.empty        \ -- Seq T
xs prim seq.len       \ Seq T -- Int
xs i prim seq.at      \ Seq T Int -- T
xs x prim seq.push    \ Seq T T -- Seq T
xs i x prim seq.set   \ Seq T Int T -- Seq T
xs s e prim seq.slice \ Seq T Int Int -- Seq T   (from s up to but not e)
xs ys prim seq.concat \ Seq T Seq T -- Seq T
a b prim =            \ T T -- Bool              (any type of data)
```

An index out of range is a `primitive-fault`. A literal holds literals of one
type: `{ 1 2 }`, `{ "a" "b" }`, `{ { 1 2 } { } }`. Make a sequence of any other
values, records and variants among them, with `prim seq.empty` and
`prim seq.push`; `{ }` alone is refused. `prim seq.empty` needs its type from what it is pushed with,
passed to or returned as; when nothing says it, the report is
`firth.type.undetermined-type-argument`.

### 4.2 Records and variants

A `record` has fields and a `variant` has cases, each with at most one payload.
A declaration stands beside the words of a file, in any order, and ends at its
`}` with no `;`:

```text
record Line { item:Text quantity:Int }
record Order { id:Int lines:Seq Line }
variant Option T { some:T none }
variant Expr { number:Int add:Two }
record Two { left:Expr right:Expr }

: quantity-of (forall ρ; ρ lines:Seq Line i:Int -- ρ o:Option Int)
  locals { lines i } {
    i lines prim seq.len prim <
    [ lines i prim seq.at Line.quantity Option.some ]
    [ Option.none ] if
  };

: evaluate (forall ρ; ρ e:Expr -- ρ n:Int)
  Expr match {
    number [ ]
    add { two } [ two Two.left evaluate two Two.right evaluate prim + ]
  };
```

| Word | Takes and leaves |
| --- | --- |
| `Line.pack` | the fields in order, and leaves a `Line` |
| `Line.unpack` | a `Line`, and leaves the fields in order |
| `Line.item` | a `Line`, and leaves the field |
| `Line.set-item` | a `Line` and a new value, and leaves the changed `Line` |
| `Line.update-item` | a `Line` and a quotation from the old value to the new, and leaves the changed `Line` |
| `Option.some`, `Option.none` | the payload if the case has one, and leaves the variant |
| `Option.is-some` | an `Option T`, and leaves a `Bool` |

- Each of these takes its record or variant off the stack. Name it with
  `locals`, or `dup` it, to use it again: `l Line.quantity l Line.item`.
- Change a field from its old value with `update-`: `l [ 1 prim + ]
  Line.update-quantity`, or `o [ x prim seq.push ] Order.update-lines` for a
  local `x`. The record does not hold the field meanwhile, so the push is made
  in place, unless something else still holds the sequence, such as `o` used
  again later: then it is copied once. `o o Order.lines x prim seq.push
  Order.set-lines` copies at every push: the whole sequence, or the last block of
  a longer one, of up to 1,024 integers, 8,192 booleans or 256 other items. In a
  record inside a record, nest them:
  `[ [ 1 prim + ] Item.update-id ] Shelf.update-item`.
- A type's name starts with a capital letter, and a type parameter is one
  capital letter. An argument follows with a space: `o:Option Int`,
  `r:Result (Seq Int) Text`. `Option` and `Result` are types of the standard
  library: import `std:option.firth` and `std:result.firth`. A file that declares
  its own, as the example above does, cannot import the library's too, and its
  own is another type than the one that words such as `text.find` leave.
- A value of a declared type is one stack slot. It can be a field, an element or
  a payload, and a type may hold itself (`Expr`).
- `V match { ... }` takes the value on top of the stack. It has one arm for each
  case, in any order, with no arm for the rest. An arm starts with the payload
  on top of what was below the value; `some { x } [ ... ]` names it. All arms
  leave the same types.
- A field holds data, not a quotation or the `World`.
- `firth run --stack` and case files write a record as an object of its fields,
  `{"item": "pen", "quantity": 3}`, and a variant as an object of its case,
  `{"some": {"value": 7}}` or `{"none": {}}`.

`examples/programs/` has more: `updates.firth`, `orders.firth`, `expression.firth`,
`trees.firth`, `sheet.firth` and `results.firth`.

## 5. Refinements and proof obligations

Today a source refinement annotation is refused with
`firth.refinement.unsupported-source`: nothing in the toolchain checks a
refinement. The rest of this section describes the intended design (PRD goal
G4, which is open).

A refinement is metadata on a typed boundary, not a runtime value or kernel
instruction:

```text
(forall ρ;
  ρ x:Int^many{positive x} --
  ρ y:Int^many{positive y})
```

Input anchors are available to preconditions. Output anchors are available to
postconditions. A consumed input can be named in a postcondition only as
`old.x`. A brace list is a conjunction in source order. Predicate names resolve
through the same canonical name rules as words.

A predicate is pure, total, and replayable. Its arguments and Boolean result are
`many`. It cannot consume or produce a linear value, mention `World`, or reach
an effectful primitive. A missing registry entry, wrong arity, wrong sort,
missing totality evidence, unsupported translation, or incomplete proof is a
non-success state. Never guess a predicate as true, false, or uninterpreted.

The intended checker first infers the erased stack effect, then resolves
predicate identities, builds typed predicate metadata, generates obligations,
and checks evidence. Refinements erase completely. For the same body, adding a
refinement must not add or remove a kernel atom or runtime effect.

A refinement contract is:

```text
Contract(word) = (WordType, Spec)
Spec = (Pre, Post, optional Totality)
```

A caller must satisfy the callee precondition. The callee postcondition then
becomes available to the continuation. Replacement or patch checks compare
exact erased word types, including usage annotations, before checking any
contract relation.

## 6. Deterministic diagnostics

Diagnostic payloads are JSON envelopes with these required fields:

```json
{
  "schema_version": "1.0",
  "payload_kind": "diagnostic",
  "payload_id": "non-empty-stable-id",
  "request_id": "non-empty-request-id",
  "body": {}
}
```

The source, checked-kernel, target, execution, and observation records named
by the companion manifest are structured JSON bodies for the four pipeline
adapters. They carry `request_id` as their correlation field; they are not
diagnostic envelopes and do not repeat `payload_kind`, `payload_id`, or `body`.

The supported payload kinds for diagnostic envelopes are `diagnostic`, `typed_hole`,
`signature_search_request`, and `signature_search_response`. Locations carry a
non-empty path or URI and one-based start and end line and column positions.
The end position must not precede the start position.

A diagnostic body contains a stable code, severity, message key and parameters,
location, cause, nullable expected and actual stack descriptions, ordered
obligations, and optional proposed fixes. Diagnostic codes use one of the
stable namespaces `type`, `linearity`, `refinement`, `elaboration`, `syntax`,
`name`, `search`, `protocol`, or `internal` (a defect of the toolchain, not of the
program), for example:

```text
firth.type.stack-mismatch
firth.linearity.usage-mismatch
firth.refinement.unsupported-source
firth.syntax.invalid-name
firth.name.ambiguous-use
firth.protocol.invalid-code
```

Typed holes carry a hole identifier, location, and an opaque inferred stack
state. Search requests carry an opaque stack-effect query, an optional opaque
refinement query, a positive page size no greater than 1000, a page, and an
optional cursor. Search responses carry the same pagination fields and matches
with a word identifier, opaque signature, match kind, and rank.

Diagnostics are ordered by source URI or path, range start, range end, stable
code, payload identifier, and obligation identifier. Search matches are ordered
by ascending rank, then word identifier. Do not use map iteration, import order,
solver availability, or host addresses to break a tie. Duplicate JSON members,
malformed JSON, empty identifiers, unsupported versions, invalid locations, and
out-of-order matches are protocol failures.

A refused program gets one diagnostic for each word the checker refuses: that
word's first error, found by checking the word against the declared stack
effects of the words it calls, whatever their bodies do. So two mistakes in two
words are reported together, and fixing one never hides or moves the other. Its
`message_params.word` names the word. A word that calls one whose declared
effect is not a valid signature (`firth.type.invalid-signature`) is not
type-checked, and is reported as `firth.type.unchecked-word` at that call, so
it is never taken for a checked word; its own errors show once that signature
is fixed. When a word's report depends on the declared effect of a word it
calls that is itself reported, the message ends by saying so ("`g` calls `f`,
which has an error of its own; this report assumes `f` keeps its stack
effect."), and `message_params.assumes` lists those words: if the fix for `f`
is to its stack effect rather than its body, `g`'s report can change or go.
The checker tests this: it checks `g` again with other effects for `f` (four
fixed ones, and `f`'s own with other types: all of them, only the outputs',
and each one alone), and names `f` when one of them changes the report once
checking gets as far as it. A report none of them
changes, such as an underflow at `g`'s own `locals`, has no sentence; nor has
one that another effect only stops the check before, such as a report about
the branch of an `if` that does not call `f`. When only the edit a hint offers was
checked against `f`'s effect (the edited word calls `f`, and erasure, which
reads the shape of every call, did not stop before that call), the hint ends
by saying so ("That edit was
checked assuming `f`, which has an error of its own, keeps its stack
effect."), and `message_params.edit_assumes` lists those words.
A definition with a syntax error is reported at its first one, and the
checker goes on with the next definition. A word whose stack effect could be
read keeps it, so its callers are checked; a wrong type in that effect has a
report of its own. If it could not be read, the word's report lists the callers
that were not checked, or they get `firth.type.unchecked-word`. Only syntax
errors are reported, and no other word is checked, while it is not known what
the file declares: when the error is in a `record` or `variant` declaration, an
`import`, a `use`, the head of a vocabulary or a word's name; when other text
stands where a declaration should start, as the rest of a body after its `;`, or
a definition without its `:`; when it is not clear where a vocabulary ends, or
one is inside another; and when a text is not a token. A name with a `_` is
reported once, and the other words that use it are checked after it is renamed.
At most 20 syntax errors are
reported in one file, and the last says how many more there are.
When the brackets of a word do not close, the report names the open bracket,
with its line and column. Where the word can be checked, single changes of a
closing bracket are tried, and the hint gives one as likely when it is the only
one tried with which the word type-checks. If it does with several, the hint gives
the one that fits the indentation of the lines best and says that there are
others, or, when the lines do not tell, says that more than one fits and gives
none. A likely change is still a guess at what you meant. Two mistakes in one
word, or a bracket mistake beside a type error, usually get no change, only the
open brackets. But when one change happens to make such a word type-check, the
hint gives that one, which may not be what you meant. A word too large to try
all changes on gets none.
A duplicate name or a `use` that names no vocabulary in the
file or reuses an alias ends that file there: the words before a bad `use` are still reported.
An imported file with such an error is reported under its own path, and each
file that imports it gets `firth.name.import-failed`.
Each diagnostic in one response has its own payload identifier.

The diagnostic loop is:

1. Submit one source request with a fresh request identifier.
2. Parse every returned envelope and reject protocol-invalid payloads.
3. Sort valid diagnostics with the specified key.
4. Apply only a proposed fix whose applicability is accepted by the caller.
5. Fix every reported word, re-elaborate, and repeat until success or a
   non-success obligation remains.

A timeout, unknown solver result, missing proof, or deferred obligation is not
success. Preserve its obligation identifier and evidence state for the next
request.

## 7. Elaboration, compilation, and execution workflow

For each application:

1. Write a source file containing only the syntax in this guide and primitive
names permitted by the validated MVP Gamma profile (`Int`, `Bool`, `Text`,
`Unit`, `Seq T`, the types the program declares, and `World^linear` for input and
output).
2. Declare every word's complete boundary effect before writing its body.
3. Run the validated elaboration adapter. Its logical contract is
`firth.elaborate.v1`; a successful result is a checked word dictionary and
kernel program. A failure is a sorted diagnostic set.
4. Keep the checked kernel program and its erased effects as the compiler
   input. Do not compile source text directly.
5. Lower literals, quotations, structural atoms, word calls, and primitives
using the validated compilation adapter (`firth.compile.v1`). Unknown atoms,
words, and primitives fail before execution.
6. Run the same checked kernel program through the reference entry point.
7. Run the target output through the VM entry point with the same initial stack,
   Gamma profile, image, and fuel.
8. Compare terminal status, bottom-to-top observable stack, classified trap
   status, hidden world observation, residual bounded trace, and the
   deterministic cost report. A mismatch fails the application.

A normal terminal result has no remaining code and reports the final stack.
Fuel exhaustion is not divergence proof and must be classified as
`bounded-fuel-inconclusive` unless both sides meet the comparison contract.
Target traps include `malformed-instruction`, `unknown-word`,
`unknown-primitive`, `stack-fault`, `type-fault`, `resource-fault`,
`primitive-fault`, `host-error`, `fuel-exhausted`, and `patch-fault`.
`host-error` means that the system failed under an I/O primitive, for example
on a write to a full disk through standard output; the reference has no such
fault.

The VM instruction vocabulary is `PUSH_LITERAL`, `PUSH_QUOTE`, `PUSH_CAPTURE`,
`DUP`, `DROP`, `SWAP`, `CALL`, `DIP`, `COMPOSE`, `QUOTE`, `IF`, `CALL_WORD`,
and `PRIM`. `CALL_WORD` resolves the current dictionary entry at call time.
Compilation must not inline it when doing so would change word redefinition
behaviour. A `World` in the VM's reported stack is shown as `world`, without its
state, which the observation holds.

## 8. Worked applications

These examples are small model-authored application shapes. The manifest
identifies the versioned logical adapters that the executable MVP gate must
provide and the contracts used to rebuild and compare them.

### 8.1 Increment

```text
: increment
  (forall ρ; ρ n:Int^many -- ρ result:Int^many)
  1 prim +;
```

With `n = 41`, the reference and VM observations both have one `Int` result,
`42`, on the stack. The primitive must have the declared effect
`Int^many Int^many -- Int^many`.

### 8.2 Conditional increment

```text
: choose-increment
  (forall ρ; ρ n:Int^many flag:Bool^many -- ρ result:Int^many)
  [ 1 prim + ] [ ] if;
```

Both branches have effect `ρ n:Int^many -- ρ n:Int^many`. With `flag = true`,
`n` is incremented. With `flag = false`, the empty branch preserves `n`.
The two branch quotations are closed and `many`, so discarding the unchosen
branch is safe.

### 8.3 A program with input and output

```text
: main
  (w:World^linear -- w:World^linear status:Int)
  prim io.read-line
  [ locals { name } { "hello " prim io.write-out name prim io.write-out 0 } ]
  [ drop "no name given\n" prim io.write-err 1 ] if;
```

A program is a word `( World^linear -- World^linear )`, or with an `Int` above
the `World`: its exit status, from 0 to 63. `World` is linear, and the program
must give it back. `dup` or `drop` on it is refused with
`firth.linearity.copy`, and a local that holds it and is never used with
`firth.linearity.unconsumed-resource`. Each `io` primitive takes the
`World` from below its arguments and leaves it below its results:

```text
prim io.read-line   \ World -- World Text Bool        the next line with its \n, and true; see below
prim io.read-all    \ World -- World Text             the rest of standard input
prim io.write-out   \ World Text -- World             to standard output
prim io.write-err   \ World Text -- World             to standard error
prim io.arg-count   \ World -- World Int
prim io.arg         \ World Int -- World Text Bool    argument i, from 0; false when there is none
prim io.read-file   \ World Text -- World Text Bool   the whole file; false when it cannot be read
prim io.write-file  \ World Text Text -- World Bool   name, then contents; false when it cannot be written
```

`io.read-line` takes the unread input up to and including its first `\n`, or
all of it if there is none. A last line without a `\n` is still a line, with
`true`. The flag is `false` only when no input was left, and the text is then
empty.

`io.write-file` replaces a file that is there and keeps its permissions, group
and owner, and on Linux its POSIX access control list. Where one of these cannot
be kept, others can do less with the file afterwards, and the flag is still
`true`. The lists of macOS, NFSv4 and SMB are not kept, so somebody whom such a
list kept out may be able to use the new file.

**Keep the `World` on the stack and do not name it.** Bind the values above it
with `locals`, and the primitives find it below. A local that holds the
`World` can be used only once: once in each branch of an `if`, as in
`examples/io/greet.firth`, or outside them. A branch may also use a `World`
that is on the stack below the condition, as both do here. Both branches start
with the same values (the `World` and the text), so the second one drops the
empty text.

**`dip` reaches the `World` under a value.** Here the second `prim io.arg` runs
below the first argument, which comes back on top:

```text
: main
  (w:World^linear -- w:World^linear status:Int)
  0 prim io.arg drop [ 1 prim io.arg drop ] dip locals { second first }
  { first " then " prim text.concat second prim text.concat "\n" prim text.concat
    prim io.write-out 0 };
```

A word can take a quotation that uses the `World`, when the quotation's type
has it as an input and an output: `f:[ w:World^linear line:Text -- w:World^linear ]`
is what `each-line` in `examples/io/cat-list.firth` runs on every line. Such a
quotation captures no `World`, so it is `many` and may run any number of times.
A generic word works at the `World` too: `examples/io/underline.firth` has a
loop used at `World` and at `Text`.

There is a second reason not to name it. The theorem that compiled code
behaves as the reference interpreter does covers a run that holds the `World`,
unless the run goes past the target's 256-frame call depth or quotes the
`World`: a `World` named as a local and used inside a
quotation run by `call` or `dip`, or an explicit `quote`
(`todo.compiler-linear-captures`). A branch written at its `if`, and so the
body of a recursive loop, captures nothing and is covered, unless the branch
itself quotes the `World`.

`firth run` gives a program its real standard input, output, arguments and
files, and `firth test` gives it scripted ones (`docs/getting-started.md`,
"Programs with input and output"). `examples/io/` has complete programs, and
`import "std:decimal.firth";` gives the words that turn an `Int` into `Text` and
back.

## 9. Authoring checklist

Before submitting an application, verify all of the following:

- Every identifier resolves uniquely and every primitive is in the manifest
  profile.
- Every word has a complete stack effect with explicit row binders.
- Literals are `many`; linear values are selected, moved, or consumed exactly
  once.
- Quotations have compatible effects and valid ownership.
- `if` branches have equal effects and `many` ownership.
- No source refinement annotation: one is refused with
  `firth.refinement.unsupported-source`, since nothing checks refinements today.
- Elaboration succeeds without deferred or unknown obligations.
- Compilation consumes the checked kernel program and rejects unknown targets.
- Reference and VM observations agree for terminal status, stack, trap class,
  hidden world observation, bounded trace, and cost.
- The source and its transcript are listed by the manifest, and the transcript
  records that source, before the application is considered part of the MVP
  corpus.

When an item fails, report the stable diagnostic or comparison classification.
Do not hide a failure by changing the expected result, weakening a type, or
assuming host-language behaviour.
