import elaborator.Firth.Imports
import elaborator.Firth.KernelTypes

/-!
# Operations on declared types, in the kernel

The one place that knows how the kernel spells an operation on a declared
type (`dec.declared-data`): the keys `node.make[N,c]`, `node.get[N,c,i]`,
`node.put[N,c,i]` and `node.case[N]`, where `N` is the canonical name of a
type at given arguments. `monomorphise` runs it last, on programs in which
every call names an instance (`Option.some[Int]`).

`typeInstances` gives the declarations the program needs, one for each type at
each choice of arguments it reaches. A lowered program is checked against
`Γ` at those alone (`keyScheme?`), so the check tests the lowering against the
registry and the declarations and not against itself.
-/

namespace Firth.Elaborator

open Firth.Interpreter (Atom PrimKey)
open Firth.Elaborator.StackEffect

/-! ## The kernel's operations -/

/-- A declared type at given arguments. -/
abbrev TypeUse := DeclaredType × List AType

/-- The canonical name of a declared type at given arguments: `Pair(Int,Text)`.
`none` when an argument has a variable. -/
def typeName? (type : String) (arguments : List AType) : Option String :=
  (canonicalType (.con type arguments .many)).map fun name => (name.drop 1).toString

/-- The keys of the kernel's operations on the type named `type`. -/
def makeKey (type : String) («case» : Nat) : PrimKey := .node .make type «case»
def getKey (type : String) («case» field : Nat) : PrimKey := .node (.get field) type «case»
def putKey (type : String) («case» field : Nat) : PrimKey := .node (.put field) type «case»
def caseKey (type : String) : PrimKey := .caseOf type

private def programOf (atoms : List Atom) : Firth.Interpreter.Program := atoms.foldr .cons .empty

/-- A quotation of some atoms. -/
private def block (atoms : List Atom) : Atom := .quotation (programOf atoms)

/-- `r q -- r'` for the field `field` of the `fields` a record has. The other
fields go into two quotations, one that pushes those before it and one that
pushes those after it. So the record is gone when `q` runs, and `q` has the
only copy of the field and nothing of the record below it. With `before` and
`after` those quotations, the stack goes

    q before after f  ->  f' before after  ->  the fields before, f', the fields after -/
private def updateAtoms (type : String) (fields field : Nat) : List Atom :=
  let get (index : Nat) : Atom := .prim (getKey type 0 index)
  -- `r -- [the fields] r`, or `r` alone when there are none.
  let hold (indices : List Nat) : List Atom := indices.zipIdx.flatMap fun (index, place) =>
    [.dup, get index, .quote, .swap] ++ if place == 0 then [] else [block [.compose], .dip]
  let before := List.range field
  let after := (List.range fields).drop (field + 1)
  let change : List Atom := if before.isEmpty then [.swap, .call]
    else [.swap, block [.swap, .call], .dip, .dip]
  let changed := if after.isEmpty then change else [.swap, block change, .dip, .call]
  [.swap] ++ hold before ++ hold after ++ [get field] ++ changed ++ [.prim (makeKey type 0)]

/-- The atoms an operation on the type named `type` is, where its case 0 has
`fields` fields. A record is taken apart by reading each field from it, the
last without keeping it. -/
def operationAtoms (type : String) (fields : Nat) : TypeOperation → List Atom
  | .make «case» => [.prim (makeKey type «case»)]
  | .get «case» field => [.prim (getKey type «case» field)]
  | .put «case» field => [.prim (putKey type «case» field)]
  | .update field => updateAtoms type fields field
  | .caseOf => [.prim (caseKey type)]
  | .isCase «case» => [.prim (caseKey type), .lit (.int «case»), .prim (.eq .int)]
  | .unpack => (List.range fields).flatMap fun field =>
      if field + 1 < fields then [.dup, .prim (getKey type 0 field), .swap]
      else [.prim (getKey type 0 field)]

/-- The operation a word of a checked program names, with its type: `Item.qty`
or `Option.some[Int]`. `operations` are those of every type, by the words the
source names them with. -/
def operationNamed (operations : Std.HashMap String (DeclaredType × TypeOperation)) (word : String) :
    Option (TypeUse × TypeOperation) := do
  let (type, operation) ← operations.get? (sourceWordOf word)
  if type.params.isEmpty then
    if word == sourceWordOf word then some ((type, []), operation) else none
  else
    let (_, arguments, _) ← readInstanceName word
    if arguments.length == type.params.length then some ((type, arguments), operation) else none

/-- Every operation of `types`, by the word that names it. -/
def operationTable (types : List DeclaredType) : Std.HashMap String (DeclaredType × TypeOperation) :=
  types.foldl (init := {}) fun table type =>
    type.generated.foldl (init := table) fun table (word, operation) => table.insert word (type, operation)

/-- The atoms of a program and of its quotations, all at one span. -/
private def locatedAll (span : Span) : Firth.Interpreter.Program → KernelProgram
  | .empty => []
  | .cons (.quotation body) rest => locatedQuotation span (locatedAll span body) :: locatedAll span rest
  | .cons atom rest => located span atom :: locatedAll span rest

/-- `program` with each operation on a declared type as the kernel's atoms,
every one at the span of the word that named it. -/
partial def lowerOperations (operations : Std.HashMap String (DeclaredType × TypeOperation))
    (program : KernelProgram) : KernelProgram :=
  program.flatMap fun item => match item.atom with
    | .word name => match operationNamed operations name with
        | some ((type, arguments), operation) => match typeName? type.key arguments with
            | some key =>
                locatedAll item.span (programOf
                  (operationAtoms key ((type.cases.head?.map (·.fields.length)).getD 0) operation))
            | none => [item]
        | none => [item]
    | .quotation _ => [locatedQuotation item.span (lowerOperations operations item.children)]
    | _ => [item]

/-- The types whose operations a program names. -/
partial def usedTypes (operations : Std.HashMap String (DeclaredType × TypeOperation))
    (program : KernelProgram) : List TypeUse :=
  program.flatMap fun item => match item.atom with
    | .word name => ((operationNamed operations name).map (·.1)).toList
    | _ => usedTypes operations item.children

/-- The declarations of the kernel for `uses`: each case and field with its
name, and each field's type. One that has no canonical name is left out. -/
def typeInstances (uses : List TypeUse) : Firth.Interpreter.Decls :=
  uses.filterMap fun (type, arguments) => do
    let name ← typeName? type.key arguments
    let cases ← (type.casesAt arguments).mapM fun («case», fields) => do
      pure { name := «case», fields := ← fields.mapM fun (field, held) => do pure (field, ← dataType? held) }
    pure { name, cases }

end Firth.Elaborator
