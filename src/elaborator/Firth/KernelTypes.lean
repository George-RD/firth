import elaborator.Firth.StackEffect
import Firth.Primitives

/-!
# The kernel's primitives, as the checker types them

`Γ` has a primitive for each key and each type a family works at
(`standardGamma`). Source names a family by one name, `prim seq.at` or
`prim =`, and the checker gives it a type variable for the type each call
chooses. Both types here are read from `standardGamma`: that of a family is
its type at a marker, with the marker made the variable, so no signature is
written twice.
-/

namespace Firth.Elaborator

open Firth.Interpreter (DataType Decls PrimKey PrimitiveSpec standardGamma)
open Firth.Elaborator.StackEffect

/-! ## Reading a name back -/

private partial def splitArguments (text : String) : List String :=
  let (_, last, parts) := text.toList.foldl (init := ((0 : Int), "", ([] : List String)))
    fun (depth, current, parts) c =>
      if c == ',' && depth == 0 then (depth, "", parts ++ [current])
      else (depth + (if c == '(' then 1 else if c == ')' then -1 else 0), current.push c, parts)
  parts ++ [last]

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

/-! ## The types of primitives -/

/-- A data type of the kernel as the checker writes it: a declared type is
its name applied to its arguments. -/
def typeOfData (type : DataType) : AType :=
  (readCanonicalType type.render).getD (dataAType type)

private def usageOf : Firth.Interpreter.Usage → AUsage
  | .many => .many
  | .linear => .linear

/-- A primitive's type in `Γ` as a scheme, with `data` for its data types. -/
def schemeOfSpec (spec : PrimitiveSpec) (data : DataType → AType := typeOfData) : Scheme :=
  { rowVariables := ["ρ"], input := stack spec.input, output := stack spec.output }
where
  stack : Firth.Interpreter.StackType → AStack
    | .row name => .row (.rigid name)
    | .snoc rest value => .snoc (stack rest) (valueType value)
  valueType : Firth.Interpreter.ValueType → AType
    | .base (.data type) usage => (data type).withUsage (usageOf usage)
    | .base .world usage => .con "World" [] (usageOf usage)
    | .quotation input output usage => .quotation (stack input) (stack output) (usageOf usage)

/-- The source name of each family of primitives, and its key at a type. The
names `seq-int.at`, `seq-bool.at` and `text.eq` stand for one member each. -/
def genericPrimitives : List (String × (DataType → PrimKey)) :=
  [("=", .eq), ("seq.empty", .seq .empty), ("seq.len", .seq .len), ("seq.at", .seq .at),
   ("seq.set", .seq .set), ("seq.push", .seq .push), ("seq.slice", .seq .slice),
   ("seq.concat", .seq .concat)]

/-- The type a family is read at: a declared type whose name is that of its
type variable. -/
private def marker : DataType := .named "T"

/-- The registry's entry for a family, at the marker. -/
def genericSpec? (name : String) : Option PrimitiveSpec :=
  (genericPrimitives.lookup name).bind fun key =>
    (standardGamma [{ name := "T", cases := [] }]).primitive (key marker)

/-- The type of a family, for every data type `T`. -/
def genericScheme? (name : String) : Option Scheme :=
  (genericSpec? name).map fun spec => { schemeOfSpec spec markedType with typeVariables := ["T"] }
where
  markedType : DataType → AType
    | .seq element => .seq (markedType element)
    | type => if type == marker then .var "T" else typeOfData type

/-- What a call of `name` at `type` runs, when `name` is a family's. -/
def genericKey? (name : String) (type : AType) : Option PrimKey := do
  let key ← genericPrimitives.lookup name
  some (key (← dataType? type))

/-- Whether `key` is a member of the family `name`. -/
def inFamily (name : String) : PrimKey → Bool
  | .eq _ => name == "="
  | .seq op _ => name == "seq." ++ op.render
  | _ => false

/-- The type of the primitive a key spells, as its family has it at that
type. The type need not be declared. -/
def memberScheme? (spelling : String) : Option Scheme := do
  let (name, type) ← match PrimKey.parse spelling with
    | some (.eq type) => some ("=", type)
    | some (.seq op type) => some ("seq." ++ op.render, type)
    | _ => none
  let scheme ← genericScheme? name
  let into : Substitution := { types := [("T", typeOfData type)] }
  some { scheme with typeVariables := [], input := into.stack scheme.input, output := into.stack scheme.output }

/-- The type of the primitive a key spells in a program that declares
`decls`, read from `Γ` there. -/
def keyScheme? (decls : Decls) (spelling : String) : Option Scheme :=
  ((PrimKey.parse spelling).bind (standardGamma decls).primitive).map schemeOfSpec

end Firth.Elaborator
