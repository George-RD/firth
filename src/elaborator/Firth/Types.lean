import elaborator.Firth.TypeSyntax
import Firth.Data

/-!
# The checker's types

The stack-effect checker's types are trees (`todo.type-expression-trees`): a
type constructor applied to its arguments (`Int`, `Seq Int`), a quotation
type, or a variable the checker solves. They are built from the source's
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
  deriving Repr, BEq, Nonempty

mutual
  inductive AType where
    /-- A type constructor applied to its arguments: `Int` is
    `con "Int" [] u` and `Seq Int` is `con "Seq" [con "Int" [] .many] u`.
    The usage is the whole value's. -/
    | con (name : String) (args : List AType) (usage : AUsage)
    | quotation (input output : AStack) (usage : AUsage)
    | mvar (id : Nat) (usage : AUsage)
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

/-- The type with the whole value's usage replaced. -/
def withUsage : AType → AUsage → AType
  | .con name args _, usage => .con name args usage
  | .quotation input output _, usage => .quotation input output usage
  | .mvar id _, usage => .mvar id usage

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
is known: not a type the checker has still to solve, nor a quotation. -/
def isConcrete : AType → Bool
  | .con .. => true
  | _ => false

/-- Whether the type is a sequence, whatever its elements. -/
def isSeq : AType → Bool
  | .con "Seq" _ _ => true
  | _ => false

end AType

private def renderUsage : AUsage → String
  | .linear => "^linear"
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
    | .mvar id usage => s!"?t{id}{renderUsage usage}"

  private partial def renderArgument (argument : AType) : String :=
    match argument with
    | .con _ [] usage | .mvar _ usage =>
        if renderUsage usage == "" then " " ++ renderType argument
        else " (" ++ renderType argument ++ ")"
    | _ => " (" ++ renderType argument ++ ")"

  /-- Render a stack bottom to top in source notation, such as `ρ Int Bool`. -/
  partial def renderStack : AStack → String
    | .empty => "(empty)"
    | .row row => renderRow row
    | .snoc .empty value => renderType value
    | .snoc rest value => renderStack rest ++ " " ++ renderType value
end

/-- Whether a reader sees two usages as one: `linear` is written, and
`many`, like a usage not solved yet, is not. -/
private def AUsage.sameShown (left right : AUsage) : Bool :=
  (left == .linear) == (right == .linear)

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
    | .mvar left leftUsage, .mvar right rightUsage =>
        left == right && leftUsage.sameShown rightUsage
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
whole type of a stack item. -/
partial def typeOfTree (tree : TypeTree) (usage : AUsage) : AType :=
  match tree with
  | .name written _ => .con written [] usage
  | .app head _ args _ => .con head (args.map (typeOfTree · .many)) usage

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

/-- The spelling of a type in the name of an instance of a generic word, in
the key of a primitive and in a word type (`dec.generic-words`,
`dec.declared-data`): `Int`, `Seq(Int)`, `World`, and `@Request` or
`@Pair(Int,Text)` for a declared type, with no spaces. The usage is not
written. `none` for a type that has no spelling: a quotation's, or one with a
variable. -/
partial def canonicalType : AType → Option String
  | .con name args _ => do
      let args ← args.mapM canonicalType
      match name, args with
      | "Seq", [element] => some s!"Seq({element})"
      | "Seq", _ => none
      | name, [] => some (if Firth.Interpreter.reservedTypeNames.contains name then name else "@" ++ name)
      | name, args =>
          if Firth.Interpreter.reservedTypeNames.contains name then none
          else some s!"@{name}({",".intercalate args})"
  | _ => none

end Firth.Elaborator.StackEffect
