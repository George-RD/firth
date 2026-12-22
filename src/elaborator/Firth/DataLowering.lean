import elaborator.Firth.Imports

/-!
# Operations on declared types, in the kernel

The one place that knows how the kernel spells an operation on a declared
type (`dec.declared-data`): the keys `node.make[N,c]`, `node.get[N,c,i]`,
`node.put[N,c,i]` and `node.case[N]`, where `N` is the canonical name of a
type at given arguments. `monomorphise` runs it last, on programs in which
every call names an instance (`Option.some[Int]`).

`typeInstances` gives the declarations the program needs, one for each type at
each choice of arguments it reaches, and `keySchemes` reads the primitives'
types back from those alone, so that checking a lowered program tests the
lowering against the declarations and not against itself.
-/

namespace Firth.Elaborator

open Firth.Interpreter (Atom)
open Firth.Elaborator.StackEffect

/-! ## Asking for an instance by name -/

private partial def splitArguments (text : String) : List String :=
  let (_, last, parts) := text.toList.foldl (init := ((0 : Int), "", ([] : List String)))
    fun (depth, current, parts) c =>
      if c == ',' && depth == 0 then (depth, "", parts ++ [current])
      else (depth + (if c == '(' then 1 else if c == ')' then -1 else 0), current.push c, parts)
  parts ++ [last]

/-- Whether `text` can be the name of a declared type: a letter, then
letters, digits, `-`, `?`, `!` and `.`, and not a built-in type's name. -/
private def isDeclaredTypeName (text : String) : Bool :=
  let letter (c : Char) : Bool := ('a' ≤ c && c ≤ 'z') || ('A' ≤ c && c ≤ 'Z')
  match text.toList with
  | first :: rest => letter first && !reservedTypeNames.contains text && rest.all fun c =>
      letter c || ('0' ≤ c && c ≤ '9') || ['-', '?', '!', '.'].contains c
  | [] => false

/-- The type `canonicalType` writes as `text`. It need not refuse every other
spelling: `readInstanceName` compares what it reads with its spelling. -/
partial def readCanonicalType (text : String) : Option AType := do
  let name := (text.splitOn "(").headD ""
  let args ← if name.length == text.length then some [] else
    if !text.endsWith ")" then none else
    (splitArguments ((text.drop (name.length + 1)).dropEnd 1).toString).mapM readCanonicalType
  if name.startsWith "@" then
    let declared := (name.drop 1).toString
    if isDeclaredTypeName declared then some (.con declared args .many) else none
  else if reservedTypeNames.contains name then some (.con name args (ownUsage name)) else none

/-- The word, types and usages an instance's name gives. -/
def readInstanceName (name : String) : Option (String × List AType × List AUsage) := do
  let word := sourceWordOf name
  if word.isEmpty || word == name || !name.endsWith "]" then none else
  let arguments := splitArguments ((name.drop (word.length + 1)).dropEnd 1).toString
  let (types, usages) := arguments.partition (!·.startsWith "^")
  let types ← types.mapM readCanonicalType
  let usages ← usages.mapM fun
    | "^many" => some AUsage.many
    | "^linear" => some AUsage.linear
    | _ => none
  -- Only the one spelling is a name.
  if instanceName word types usages == some name then some (word, types, usages) else none

/-! ## The kernel's operations -/

/-- A declared type at given arguments. -/
abbrev TypeUse := DeclaredType × List AType

/-- The canonical name of a declared type at given arguments: `Pair(Int,Text)`.
`none` when an argument has a variable. -/
def typeName? (type : String) (arguments : List AType) : Option String :=
  (canonicalType (.con type arguments .many)).map fun name => (name.drop 1).toString

/-- The keys of the kernel's operations on the type named `type`. -/
def makeKey (type : String) («case» : Nat) : String := s!"node.make[{type},{«case»}]"
def getKey (type : String) («case» field : Nat) : String := s!"node.get[{type},{«case»},{field}]"
def putKey (type : String) («case» field : Nat) : String := s!"node.put[{type},{«case»},{field}]"
def caseKey (type : String) : String := s!"node.case[{type}]"

/-- The atoms an operation on the type named `type` is, where its case 0 has
`fields` fields. A record is taken apart by reading each field from it, the
last without keeping it. -/
def operationAtoms (type : String) (fields : Nat) : TypeOperation → List Atom
  | .make «case» => [.prim (makeKey type «case»)]
  | .get «case» field => [.prim (getKey type «case» field)]
  | .put «case» field => [.prim (putKey type «case» field)]
  | .caseOf => [.prim (caseKey type)]
  | .isCase «case» => [.prim (caseKey type), .lit (.int «case»), .prim "="]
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

/-- `program` with each operation on a declared type as the kernel's atoms,
every one at the span of the word that named it. -/
partial def lowerOperations (operations : Std.HashMap String (DeclaredType × TypeOperation))
    (program : KernelProgram) : KernelProgram :=
  program.flatMap fun item => match item.atom with
    | .word name => match operationNamed operations name with
        | some ((type, arguments), operation) => match typeName? type.key arguments with
            | some key =>
                (operationAtoms key ((type.cases.head?.map (·.fields.length)).getD 0) operation).map (located item.span)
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
name, and each field's type by its canonical name. `none` for one that has no
canonical name. -/
def typeInstances (uses : List TypeUse) : List (Option TypeInstance) :=
  uses.map fun (type, arguments) => do
    let name ← typeName? type.key arguments
    let cases ← (type.casesAt arguments).mapM fun («case», fields) => do
      pure («case», ← fields.mapM fun (field, held) => do pure (field, ← canonicalType held))
    pure { name, cases }

/-- How deep parentheses nest in a type's name. -/
def typeNesting (name : String) : Nat :=
  (name.toList.foldl (init := (0, 0)) fun (depth, most) c =>
    if c == '(' then (depth + 1, max most (depth + 1)) else if c == ')' then (depth - 1, most)
    else (depth, most)).2

/-- The deepest the kernel lets the parentheses of a type's name nest. -/
def maxTypeNesting : Nat := 32

/-- The types of the kernel's operations on `instances`, by key, read from
those declarations alone. -/
def keySchemes (instances : List TypeInstance) : Std.HashMap String Scheme :=
  let scheme (input output : List AType) : Scheme :=
    let stack (values : List AType) : AStack := values.foldl .snoc (.row (.rigid "ρ"))
    { rowVariables := ["ρ"], input := stack input, output := stack output }
  instances.foldl (init := {}) fun table type => match readCanonicalType ("@" ++ type.name) with
    | none => table
    | some self =>
        type.cases.zipIdx.foldl (init := table.insert (caseKey type.name) (scheme [self] [.int]))
          fun table ((_, fields), «case») =>
            match fields.mapM fun (_, held) => readCanonicalType held with
            | none => table
            | some fields => fields.zipIdx.foldl
                (init := table.insert (makeKey type.name «case») (scheme fields [self]))
                fun table (field, index) =>
                  (table.insert (getKey type.name «case» index) (scheme [self] [field])).insert
                    (putKey type.name «case» index) (scheme [self, field] [self])

end Firth.Elaborator
