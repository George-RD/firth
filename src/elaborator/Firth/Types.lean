import Firth.Data
import elaborator.Firth.TypeSyntax
import Firth.Data

/-!
# The checker's types

The stack-effect checker's types are trees (`todo.type-expression-trees`): a
type constructor applied to its arguments (`Int`, `Seq Int`), a quotation
type, a type variable a word binds (`dec.generic-words`), or a type the
checker has still to solve. They are built from the source's
`TypeTree`s by `typeOfTree`.

One encoding keeps the bytes other components see as they were when every
type was a name:

- The `Repr` instances print a type that has a legacy name as the old
  constructor did, `Firth.Elaborator.StackEffect.AType.base "Seq Int" …`.
  The `lean_repr` field of a diagnostic envelope is this text, and S7
  authors see it, so it is kept byte for byte until a separate change
  replaces that field.
-/

namespace Firth.Elaborator.StackEffect

inductive Row where
  | rigid (name : String)
  | mvar (id : Nat)
  deriving Repr, BEq, DecidableEq

inductive AUsage where
  | many
  | linear
  | mvar (id : Nat)
  | meet (left right : AUsage)
  /-- The usage of the type a type variable stands for: `many`, or `linear`
  at the world. A word that copies or drops such a value needs it to be
  `many` (`Need`). -/
  | typeVar (name : String)
  /-- The usage of a `^linear` quotation parameter, which each call chooses
  (`dec.linear-quotation-parameters`). The body may use it only as it may a
  linear value. -/
  | param (name : String)
  deriving Repr, BEq, Nonempty

mutual
  inductive AType where
    /-- A type constructor applied to its arguments: `Int` is
    `con "Int" [] u` and `Seq Int` is `con "Seq" [con "Int" [] .many] u`.
    The usage is the whole value's. -/
    | con (name : String) (args : List AType) (usage : AUsage)
    | quotation (input output : AStack) (usage : AUsage)
    | mvar (id : Nat) (usage : AUsage)
    /-- A type variable the word being checked binds, or, in the scheme of a
    word it calls, one that word binds. Its usage is `AUsage.typeVar`. -/
    | var (name : String)
    deriving BEq, Nonempty

  inductive AStack where
    | empty
    | row (tail : Row)
    | snoc (rest : AStack) (value : AType)
    deriving BEq, Nonempty
end

namespace AType

def int : AType := .con "Int" [] .many
def bool : AType := .con "Bool" [] .many
def text : AType := .con "Text" [] .many
def seq (element : AType) (usage : AUsage := .many) : AType := .con "Seq" [element] usage

/-- The usage of the whole value. -/
def usage : AType → AUsage
  | .con _ _ usage | .quotation _ _ usage | .mvar _ usage => usage
  | .var name => .typeVar name

/-- The type with the whole value's usage replaced. A variable's usage is
that of the type it stands for, so it keeps it. -/
def withUsage : AType → AUsage → AType
  | .con name args _, usage => .con name args usage
  | .quotation input output _, usage => .quotation input output usage
  | .mvar id _, usage => .mvar id usage
  | .var name, _ => .var name

/-- The name a type had when every type was a name: a constructor with no
arguments is its name, and a sequence of such a type, with no usage of its
own, is `Seq` and the element's name, as the parser once wrote `Seq Int`.
Any other type has none, and so does a constructor whose name has a space,
which no source type has. The name leaves out the type's own usage, as the
old names did (the usage was a separate field), so two types that have a
legacy name share it only when they differ in nothing but that usage. Only
`Repr` uses it. -/
def legacyName? : AType → Option String
  | .con name [] _ => if name.contains ' ' then none else some name
  | .con "Seq" [.con element [] .many] _ =>
      if element.contains ' ' then none else some ("Seq " ++ element)
  | _ => none

/-- Whether the type is a constructor applied to its arguments, so what it is
is known: not a type the checker has still to solve, nor a quotation, nor one
a type variable is part of. -/
partial def isConcrete : AType → Bool
  | .con _ args _ => args.all isConcrete
  | _ => false

/-- Whether the type is known where it is met: concrete, or with type
variables the word there binds, which are types of their own in its body. Not
a quotation's. -/
partial def isKnown : AType → Bool
  | .con _ args _ => args.all isKnown
  | .var _ => true
  | _ => false

/-- Whether the type is a sequence, whatever its elements. -/
def isSeq : AType → Bool
  | .con "Seq" _ _ => true
  | _ => false

mutual
  /-- Whether a condition holds of some part of a type that is a variable:
  one a word binds, or one the checker has still to solve. -/
  partial def anyVariable (holds : AType → Bool) : AType → Bool
    | type@(.var _) | type@(.mvar ..) => holds type
    | .con _ args _ => args.any (anyVariable holds)
    | .quotation input output _ => anyInStack holds input || anyInStack holds output

  private partial def anyInStack (holds : AType → Bool) : AStack → Bool
    | .empty | .row _ => false
    | .snoc rest value => anyInStack holds rest || anyVariable holds value
end

/-- Whether a type variable a word binds is part of the type. -/
def hasVariable (type : AType) : Bool :=
  type.anyVariable fun | .var _ => true | _ => false

/-- Whether the type has a part the checker has not solved. -/
def isUnsolved (type : AType) : Bool :=
  type.anyVariable fun | .mvar .. => true | _ => false

end AType

/-- What stands for the rows, type variables and usage parameters of a word's
scheme. A name it does not list stays as it is. -/
structure Substitution where
  rows : List (String × AStack) := []
  types : List (String × AType) := []
  usages : List (String × AUsage) := []

namespace Substitution

partial def usage (into : Substitution) : AUsage → AUsage
  | .typeVar name => ((into.types.lookup name).map (·.usage)).getD (.typeVar name)
  | .param name => (into.usages.lookup name).getD (.param name)
  | .meet left right => match into.usage left, into.usage right with
      | .many, other | other, .many => other
      | .linear, _ | _, .linear => .linear
      | left, right => .meet left right
  | other => other

mutual
  partial def type (into : Substitution) : AType → AType
    | .con name args usage => .con name (args.map into.type) (into.usage usage)
    | .quotation input output usage =>
        .quotation (into.stack input) (into.stack output) (into.usage usage)
    | .mvar id usage => .mvar id (into.usage usage)
    | .var name => (into.types.lookup name).getD (.var name)

  partial def stack (into : Substitution) : AStack → AStack
    | .row (.rigid name) => (into.rows.lookup name).getD (.row (.rigid name))
    | .snoc rest value => .snoc (into.stack rest) (into.type value)
    | other => other
end

end Substitution

/-! ## How large a type may be

A generic record holds its argument as often as it likes, so a chain of
twenty calls can ask for a type with a million parts. Its name, and every
report about it, would be as long. -/

/-- The most parts a type of data may have: itself, its arguments, theirs and
so on. A type an author writes has a few. -/
def maxTypeSize : Nat := 1024

/-- How deep a type's arguments may nest, as in the kernel's names. -/
def maxTypeNesting : Nat := 32

/-- What a type's name counts for in its size: one for each 60 bytes begun. A
part of a type adds at most four signs to the instance's name (`@`, brackets and
a comma), so an instance of 1024 parts has a name of at most 65,536 bytes, which
is what a declaration in the kernel may have (`dec.declared-data`). -/
def nameSize (name : String) : Nat := max 1 ((name.utf8ByteSize + 59) / 60)

/-- The most bytes the name of a type, field or case may have, by the same rule of the
kernel. -/
def maxMemberName : Nat := 65536

/-- How many parts a type of data has and how deep its arguments nest, where
`sizeOf` gives the two for the type each type variable stands for. The
numbers are found without building that type. -/
partial def AType.measure (type : AType) (sizeOf : String → Nat × Nat := fun _ => (1, 0)) : Nat × Nat :=
  match type with
  | .con name args _ =>
      let (parts, nesting) := args.foldl (init := (nameSize name, 0)) fun (parts, nesting) arg =>
        let (more, deeper) := arg.measure sizeOf
        (parts + more, max nesting (deeper + 1))
      (parts, nesting)
  | .var name => sizeOf name
  | _ => (1, 0)

/-- Whether a type of data is small enough: in its parts and in how deep
they nest. -/
def AType.fits (type : AType) (sizeOf : String → Nat × Nat := fun _ => (1, 0)) : Bool :=
  let (parts, nesting) := type.measure sizeOf
  parts ≤ maxTypeSize && nesting ≤ maxTypeNesting

/-- The first type of data in a stack, in the types of its quotations too,
that is too large. -/
partial def AStack.oversized? (stack : AStack) (sizeOf : String → Nat × Nat := fun _ => (1, 0)) :
    Option AType :=
  match stack with
  | .snoc rest value => (rest.oversized? sizeOf).orElse fun _ => match value with
      | .quotation input output _ => (input.oversized? sizeOf).orElse fun _ => output.oversized? sizeOf
      | value => if value.fits sizeOf then none else some value
  | _ => none

mutual
/-- How many parts the types on a stack have, those of its quotations too. -/
partial def AStack.parts : AStack → Nat
  | .snoc rest value => value.parts + rest.parts
  | _ => 0

@[inherit_doc AStack.parts]
partial def AType.parts : AType → Nat
  | .con _ args _ => args.foldl (· + ·.parts) 1
  | .quotation input output _ => 1 + input.parts + output.parts
  | _ => 1
end

/-- What the checker puts in place of a type of data that does not fit, so
that none is ever built. No source type has this name, and a stack that has
it is refused with `firth.type.type-size`. -/
def AType.tooLarge : AType := .con "…" [] .many

/-- Whether a type the checker left out is in a stack. -/
partial def AStack.hasTooLarge : AStack → Bool
  | .snoc rest value => (match value with
      | .quotation input output _ => input.hasTooLarge || output.hasTooLarge
      | value => value == .tooLarge) || rest.hasTooLarge
  | _ => false

/-- A `^linear` quotation parameter reads as it is declared. -/
private def renderUsage : AUsage → String
  | .linear | .param _ => "^linear"
  | _ => ""

private def renderRow : Row → String
  | .rigid name => name
  | .mvar _ => ".."

mutual
  /-- Render a type in source notation, such as `Int`, `Seq Int` or
  `[ ρ Int -- ρ Bool ]`. An argument that has arguments of its own, is a
  quotation or has a usage of its own is written in parentheses. -/
  partial def renderType : AType → String
    | .con name args usage => name ++ String.join (args.map renderArgument) ++ renderUsage usage
    | .quotation input output usage =>
        s!"[ {renderStack input} -- {renderStack output} ]{renderUsage usage}"
    | .mvar _ usage => s!"_{renderUsage usage}"
    | .var name => name

  private partial def renderArgument (argument : AType) : String :=
    match argument with
    | .con _ [] usage | .mvar _ usage =>
        if renderUsage usage == "" then " " ++ renderType argument
        else " (" ++ renderType argument ++ ")"
    | .var name => " " ++ name
    | _ => " (" ++ renderType argument ++ ")"

  /-- One of several values next to each other. A declared type with its
  arguments is in parentheses, since a reader may not know how many it takes;
  `Seq` takes one. -/
  private partial def renderAmong : AType → String
    | type@(.con name (_ :: _) _) => if name == "Seq" then renderType type else s!"({renderType type})"
    | type => renderType type

  /-- Values next to each other, bottom to top. -/
  partial def renderTypes : List AType → String
    | [one] => renderType one
    | several => " ".intercalate (several.map renderAmong)

  /-- Render a stack bottom to top in source notation, such as `ρ Int Bool`.
  A type not decided yet is `_`. -/
  partial def renderStack (stack : AStack) : String :=
    let rec parts : AStack → List AType → Option String × List AType
      | .empty, values => (none, values)
      | .row row, values => (some (renderRow row), values)
      | .snoc rest value, values => parts rest (value :: values)
    match parts stack [] with
    | (none, []) => "(empty)"
    | (none, values) => renderTypes values
    | (some row, []) => row
    | (some row, values) => row ++ " " ++ renderTypes values
end

mutual
  /-- The type variables of the checker in a type, in order. Two that differ
  both read `_`. -/
  partial def AType.undecided : AType → List Nat
    | .mvar id _ => [id]
    | .con _ args _ => args.flatMap AType.undecided
    | .quotation input output _ => input.undecided ++ output.undecided
    | .var _ => []

  partial def AStack.undecided : AStack → List Nat
    | .snoc rest value => rest.undecided ++ value.undecided
    | _ => []
end

/-- Whether a reader sees two usages as one: `linear` is written, and
`many`, like a usage not solved yet, is not. -/
private def AUsage.sameShown (left right : AUsage) : Bool :=
  renderUsage left == renderUsage right

mutual
  /-- Whether two types read the same in a report: equal as trees, except
  that a usage counts only as `linear` or not, since a usage the checker has
  not solved is shown as `many`. A report must not say that two values differ
  and then write one type for both. -/
  partial def AType.sameShown : AType → AType → Bool
    | .con left leftArgs leftUsage, .con right rightArgs rightUsage =>
        left == right && leftArgs.length == rightArgs.length &&
          (leftArgs.zip rightArgs).all (fun (left, right) => left.sameShown right) &&
          leftUsage.sameShown rightUsage
    | .quotation leftInput leftOutput leftUsage, .quotation rightInput rightOutput rightUsage =>
        leftInput.sameShown rightInput && leftOutput.sameShown rightOutput &&
          leftUsage.sameShown rightUsage
    -- Both read `_`.
    | .mvar _ leftUsage, .mvar _ rightUsage => leftUsage.sameShown rightUsage
    | .var left, .var right => left == right
    | _, _ => false

  /-- `AType.sameShown` for stacks. Rows not solved yet all read `..`. -/
  partial def AStack.sameShown : AStack → AStack → Bool
    | .empty, .empty => true
    | .row (.rigid left), .row (.rigid right) => left == right
    | .row (.mvar _), .row (.mvar _) => true
    | .snoc leftRest left, .snoc rightRest right =>
        leftRest.sameShown rightRest && left.sameShown right
    | _, _ => false
end

open Std in
/-- A constructor and its fields as a derived `Repr` prints them (Lean's
`Deriving/Repr.lean`, `mkBodyForInduct`). -/
private def reprConstructor (name : String) (fields : List Format) (prec : Nat) : Format :=
  Repr.addAppParen (Format.group (Format.nest (if prec >= max_prec then 1 else 2)
    (fields.foldl (fun shown field => shown ++ Format.line ++ field) (Format.text name)))) prec

open Std in
mutual
  /-- `Repr` for `AType`: the derived form, except that a type with a legacy
  name prints as the `base` constructor every type once was. -/
  private partial def reprAType (type : AType) (prec : Nat) : Format :=
    match type.legacyName?, type with
    | some name, _ =>
        reprConstructor "Firth.Elaborator.StackEffect.AType.base"
          [reprArg name, reprArg type.usage] prec
    | none, .con name args usage =>
        let shown := match args with
          | [] => Format.text "[]"
          | _ => Format.bracket "[" (Format.joinSep (args.map (reprAType · 0)) ("," ++ Format.line)) "]"
        reprConstructor "Firth.Elaborator.StackEffect.AType.con"
          [reprArg name, shown, reprArg usage] prec
    | none, .quotation input output usage =>
        reprConstructor "Firth.Elaborator.StackEffect.AType.quotation"
          [reprAStack input max_prec, reprAStack output max_prec, reprArg usage] prec
    | none, .mvar id usage =>
        reprConstructor "Firth.Elaborator.StackEffect.AType.mvar" [reprArg id, reprArg usage] prec
    | none, .var name => reprConstructor "Firth.Elaborator.StackEffect.AType.var" [reprArg name] prec

  /-- `Repr` for `AStack`, as derived. -/
  private partial def reprAStack (stack : AStack) (prec : Nat) : Format :=
    match stack with
    | .empty => reprConstructor "Firth.Elaborator.StackEffect.AStack.empty" [] prec
    | .row tail => reprConstructor "Firth.Elaborator.StackEffect.AStack.row" [reprArg tail] prec
    | .snoc rest value =>
        reprConstructor "Firth.Elaborator.StackEffect.AStack.snoc"
          [reprAStack rest max_prec, reprAType value max_prec] prec
end

instance : Repr AType := ⟨reprAType⟩
instance : Repr AStack := ⟨reprAStack⟩

/-- The checker's type for a type the source writes, with `usage` for the
whole value. An argument's usage is `many`: a usage is written only after the
whole type of an item. -/
partial def typeOfTree (tree : TypeTree) (usage : AUsage) : AType :=
  let side (items : List TypeItem) : AStack := items.foldl (init := .empty) fun
    | _, .row name _ _ => .row (.rigid name)
    | rest, .value _ type usage _ =>
        .snoc rest (typeOfTree type (match usage with | .many => .many | .linear => .linear))
  match tree with
  | .quotation input output _ => .quotation (side input) (side output) usage
  | .name written _ => if isTypeVariable written then .var written else .con written [] usage
  | .app head _ args _ => .con head (args.map (typeOfTree · .many)) usage

export Firth.Interpreter (reservedTypeNames isDeclaredTypeName)

/-- The usage a type's values have unless a stack effect says otherwise: the
world must be used exactly once, and data may be copied. -/
def ownUsage (name : String) : AUsage :=
  if name == "World" then .linear else .many

/-- The kernel's type for a type of data: `none` for `World`, for a quotation
and for a type with a variable. -/
partial def dataType? : AType → Option Firth.Interpreter.DataType
  | .con name args _ => do
      let args ← args.mapM dataType?
      match name, args with
      | "Int", [] => some .int
      | "Bool", [] => some .bool
      | "Unit", [] => some .unit
      | "Text", [] => some .text
      | "Seq", [element] => some (.seq element)
      | name, args => if reservedTypeNames.contains name then none else some (.application name args)
  | _ => none

/-- The spelling of a type in the name of an instance of a generic word and in a
word type (`dec.generic-words`, `dec.declared-data`): the kernel's, as in the
key of a primitive (`Int`, `Seq(Int)`, and `@Request` or `@Pair(Int,Text)` for a declared type, with no
spaces), and `World`. The usage is not written: a type variable stands only for
types with their own usage (`argumentFault`). `none` for a type that has no
spelling: a quotation's, or one with a variable. -/
def canonicalType : AType → Option String
  | .con "World" [] _ => some "World"
  | type => (dataType? type).map (·.render)

/-- The spelling of a usage in the name of an instance of a word with
`^linear` quotation parameters. -/
def canonicalUsage : AUsage → Option String
  | .many => some "^many"
  | .linear => some "^linear"
  | _ => none

/-- The name of an instance: the word's canonical key, then its type
arguments and its usage arguments, as in `map[Int,Seq(Int)]` and
`apply[Int,^many]`. No word in a source can have such a name, since a word's
name has no `[`. The key of a primitive at given types is written the same
way (`seq.at[Int]`). `none` when an argument is not known. -/
def instanceName (word : String) (types : List AType) (usages : List AUsage) : Option String := do
  let arguments := (← types.mapM canonicalType) ++ (← usages.mapM canonicalUsage)
  some (word ++ "[" ++ ",".intercalate arguments ++ "]")

/-- The word a dictionary key is an instance of, or the key itself. -/
def sourceWordOf (key : String) : String := (key.splitOn "[").headD key

/-- The checker's type for a stack item's type, with its own usage. -/
def typeOfExpr (type : TypeExpr) : AType :=
  typeOfTree type.tree (match type.usage with | .many => .many | .linear => .linear)

/-- A value an operation declares that it takes: its type, and its name when
the operation is a word, whose stack effect names it. A primitive's inputs
have no names. -/
structure DeclaredValue where
  name : Option String := none
  type : AType
  deriving Repr, BEq

/-- The value as a stack effect writes it: `xs:Seq Int`, or `Seq Int` for a
primitive's. -/
def DeclaredValue.render (value : DeclaredValue) : String :=
  match value.name with
  | some name => s!"{name}:{renderType value.type}"
  | none => renderType value.type

end Firth.Elaborator.StackEffect
