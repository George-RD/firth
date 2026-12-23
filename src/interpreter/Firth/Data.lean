/-!
Data values, their types, and the names of the primitives over them.

`Γ` names a primitive by a structured key, `PrimKey`, not by a string
(`dec.primitive-keys`): the operation, and for a family indexed by type the
type it works at. A key has one spelling, `PrimKey.render`, which kernel
programs in JSON, the target's `PRIM` operand and the VM use. `PrimKey.parse`
reads it back and refuses any other spelling. The VM has the same grammar in
`src/runtime/vm/src/prim_key.rs`.

    key  ::= "int." ("add" | "sub" | "mul" | "div" | "mod")
           | "cmp." ("lt" | "le" | "gt" | "ge")
           | "bool." ("and" | "or" | "not")
           | "eq[" T "]"
           | "seq." ("empty" | "len" | "at" | "set" | "push" | "slice" | "concat") "[" T "]"
           | "text." ("len" | "at" | "slice" | "concat" | "lt" | "to-bytes" | "from-bytes")
           | "node.make[" N "," c "]" | "node.get[" N "," c "," i "]"
           | "node.put[" N "," c "," i "]" | "node.case[" N "]"
           | "io." ("read-line" | "read-all" | "write-out" | "write-err"
                    | "arg-count" | "arg" | "read-file" | "write-file")
    T    ::= "Int" | "Bool" | "Unit" | "Text" | "Seq(" T ")" | "@" N
    N    ::= name | name "(" T { "," T } ")"
    name ::= a letter, then letters, digits, "-", "?", "!" and "."
    c, i ::= a decimal number below 2^32

There are no spaces, and parentheses nest at most `maxTypeNesting` deep. The
name in `N` is not one of `reservedTypeNames`: `Int`, `Bool`, `Unit`, `Text`,
`Seq` and `World`. The grammar is complete for `todo.first-class-data`;
which keys `Γ` has, given the program's declarations, is `standardGamma` in `Firth/Primitives.lean`, and a key it
does not have is an unknown primitive.
-/

namespace Firth.Interpreter

/-! ## Types and literals -/

/-- The type of a data value. `World` is not one, so no sequence and no node
can be given a type that holds a `World`. -/
inductive DataType where
  | int
  | bool
  | unit
  | text
  | seq (element : DataType)
  /-- A declared type by its canonical name, `Request` or `Pair(Int,Text)`. -/
  | named (name : String)
  deriving DecidableEq, Repr

/-- A data value: an immutable tree. It is always `many`, and never holds a
quotation or a `World`. -/
inductive Literal where
  | int (value : Int)
  | bool (value : Bool)
  | unit
  /-- An immutable text (`Text` in source): a finite sequence of bytes. A text
  literal in source is encoded in UTF-8, but a text value may hold any bytes. -/
  | text (bytes : List UInt8)
  /-- An immutable sequence (`Seq T` in source). It carries its element type, so
  an empty sequence has one type. -/
  | seq (element : DataType) (items : List Literal)
  /-- A value of a declared type: the type's canonical name, the index of its
  case and the fields of that case in the order declared. A record has the one
  case 0. The value carries its type, so it has one type. -/
  | node (type : String) (case : Nat) (fields : List Literal)
  deriving Repr

/-! Lean derives no `DecidableEq` for an inductive that contains lists of
itself. These are structural and reduce, so `decide` works on them. -/

mutual
  @[reducible] def Literal.decEq : (left right : Literal) → Decidable (left = right)
    | .int left, .int right =>
        if h : left = right then isTrue (h ▸ rfl) else isFalse fun e => by cases e; exact h rfl
    | .bool left, .bool right =>
        if h : left = right then isTrue (h ▸ rfl) else isFalse fun e => by cases e; exact h rfl
    | .unit, .unit => isTrue rfl
    | .text left, .text right =>
        if h : left = right then isTrue (h ▸ rfl) else isFalse fun e => by cases e; exact h rfl
    | .seq leftElement left, .seq rightElement right =>
        if h : leftElement = rightElement then
          match Literal.decEqList left right with
          | isTrue items => isTrue (h ▸ items ▸ rfl)
          | isFalse items => isFalse fun e => by cases e; exact items rfl
        else isFalse fun e => by cases e; exact h rfl
    | .node leftType leftCase left, .node rightType rightCase right =>
        if h : leftType = rightType ∧ leftCase = rightCase then
          match Literal.decEqList left right with
          | isTrue fields => isTrue (h.1 ▸ h.2 ▸ fields ▸ rfl)
          | isFalse fields => isFalse fun e => by cases e; exact fields rfl
        else isFalse fun e => by cases e; exact h ⟨rfl, rfl⟩
    | .int _, .bool _ | .int _, .unit | .int _, .text _ | .int _, .seq _ _
    | .bool _, .int _ | .bool _, .unit | .bool _, .text _ | .bool _, .seq _ _
    | .unit, .int _ | .unit, .bool _ | .unit, .text _ | .unit, .seq _ _
    | .text _, .int _ | .text _, .bool _ | .text _, .unit | .text _, .seq _ _
    | .seq _ _, .int _ | .seq _ _, .bool _ | .seq _ _, .unit | .seq _ _, .text _
    | .node .., .int _ | .node .., .bool _ | .node .., .unit | .node .., .text _
    | .node .., .seq _ _ | .int _, .node .. | .bool _, .node .. | .unit, .node ..
    | .text _, .node .. | .seq _ _, .node .. =>
        isFalse fun e => by cases e

  @[reducible] def Literal.decEqList : (left right : List Literal) → Decidable (left = right)
    | [], [] => isTrue rfl
    | [], _ :: _ | _ :: _, [] => isFalse fun e => by cases e
    | left :: lefts, right :: rights =>
        match Literal.decEq left right with
        | isFalse head => isFalse fun e => by cases e; exact head rfl
        | isTrue head =>
            match Literal.decEqList lefts rights with
            | isFalse tail => isFalse fun e => by cases e; exact tail rfl
            | isTrue tail => isTrue (head ▸ tail ▸ rfl)
end

instance : DecidableEq Literal := Literal.decEq

/-- The type a data value claims: of a sequence or a node, the one it carries.
`Literal.WellTyped` says that what is inside agrees. -/
def Literal.dataType : Literal → DataType
  | .int _ => .int
  | .bool _ => .bool
  | .unit => .unit
  | .text _ => .text
  | .seq element _ => .seq element
  | .node type _ _ => .named type

/-! ### Declared types

A program brings the declarations of its records and variants with it
(`dec.declared-data`), and `Γ` is a function of them. A declaration has no
type parameters: the elaborator gives the kernel one for each instance of a
generic type, under the canonical name of the instance. -/

/-- One case of a declared type. The names are for the host's JSON; a key
names a case and a field by its index. -/
structure CaseDecl where
  name : String
  fields : List (String × DataType)
  deriving DecidableEq, Repr

/-- A declared type, by its canonical name. A record is a type with one case. -/
structure TypeDecl where
  name : String
  cases : List CaseDecl
  deriving DecidableEq, Repr

/-- The declarations of a program. Their order has no meaning. -/
abbrev Decls := List TypeDecl

/-- The bound on the numbers in a key: a case or a field at or past it cannot
be named. -/
def keyNumberBound : Nat := 2 ^ 32

/-- The declarations in the one order an image has them: by name. Names are
ASCII, so this is the order of their bytes. -/
def Decls.sorted (decls : Decls) : Decls :=
  decls.mergeSort fun left right => left.name ≤ right.name

def Decls.find (decls : Decls) (type : String) : Option TypeDecl :=
  decls.find? (·.name == type)

/-- The types of the fields of a case, if the type is declared and has it. -/
def Decls.fields? (decls : Decls) (type : String) (case : Nat) : Option (List DataType) :=
  if case < keyNumberBound then
    (decls.find type).bind fun decl => decl.cases[case]?.map fun case => case.fields.map (·.2)
  else none

/-- How many cases a type has: none if it is not declared. -/
def Decls.caseCount (decls : Decls) (type : String) : Nat :=
  match decls.find type with
  | some decl => decl.cases.length
  | none => 0

theorem Decls.fields?_some {decls : Decls} {type : String} {case : Nat} {types : List DataType}
    (h : decls.fields? type case = some types) :
    case < keyNumberBound ∧ case < decls.caseCount type := by
  unfold Decls.fields? at h
  split at h
  · rename_i bound
    obtain ⟨decl, found, h⟩ := Option.bind_eq_some_iff.mp h
    obtain ⟨_, present, -⟩ := Option.map_eq_some_iff.mp h
    refine ⟨bound, ?_⟩
    rw [Decls.caseCount, found]
    exact (List.getElem?_eq_some_iff.mp present).1
  · cases h

/-- Whether a type is a declared one or a sequence of them. -/
def DataType.namesType : DataType → Bool
  | .seq element => element.namesType
  | .named _ => true
  | _ => false

/-- Whether every named type in `type` is declared. -/
def DataType.declared (decls : Decls) : DataType → Bool
  | .seq element => element.declared decls
  | .named name => (decls.find name).isSome
  | _ => true

mutual
  /-- Whether what is inside a value is of the types it says: the items of a
  sequence of its element type, the fields of a node of those its case
  declares. -/
  def Literal.wellTyped (decls : Decls) : Literal → Bool
    | .seq element items => element.declared decls && Literal.allTyped decls element items
    | .node type case fields =>
        match decls.fields? type case with
        | some types => Literal.fieldsTyped decls types fields
        | none => false
    | _ => true

  /-- Whether every value is of `type` and well typed inside. -/
  def Literal.allTyped (decls : Decls) (type : DataType) : List Literal → Bool
    | [] => true
    | item :: items =>
        item.dataType == type && item.wellTyped decls && Literal.allTyped decls type items

  /-- Whether the values are of `types`, one for one, and well typed inside. -/
  def Literal.fieldsTyped (decls : Decls) : List DataType → List Literal → Bool
    | [], [] => true
    | type :: types, field :: fields =>
        field.dataType == type && field.wellTyped decls && Literal.fieldsTyped decls types fields
    | _, _ => false
end

def Literal.WellTyped (decls : Decls) (literal : Literal) : Prop := literal.wellTyped decls = true

instance (decls : Decls) (literal : Literal) : Decidable (literal.WellTyped decls) := by
  unfold Literal.WellTyped; exact inferInstance

theorem Literal.allTyped_iff {decls : Decls} {type : DataType} {items : List Literal} :
    Literal.allTyped decls type items = true ↔
      ∀ item ∈ items, item.dataType = type ∧ item.WellTyped decls := by
  induction items with
  | nil => simp [Literal.allTyped]
  | cons item items ih => simp [Literal.allTyped, ih, Literal.WellTyped]

theorem Literal.fieldsTyped_iff {decls : Decls} : ∀ {types : List DataType} {fields : List Literal},
    Literal.fieldsTyped decls types fields = true ↔
      fields.map Literal.dataType = types ∧ ∀ field ∈ fields, field.WellTyped decls
  | [], [] => by simp [Literal.fieldsTyped]
  | [], _ :: _ => by simp [Literal.fieldsTyped]
  | _ :: _, [] => by simp [Literal.fieldsTyped]
  | type :: types, field :: fields => by
      simp only [Literal.fieldsTyped, Bool.and_eq_true, beq_iff_eq, fieldsTyped_iff,
        List.map_cons, List.cons.injEq, List.forall_mem_cons, Literal.WellTyped]
      constructor <;> (intro h; simp_all)

theorem Literal.wellTyped_seq {decls : Decls} {element : DataType} {items : List Literal} :
    (Literal.seq element items).WellTyped decls ↔
      element.declared decls = true ∧
        ∀ item ∈ items, item.dataType = element ∧ item.WellTyped decls := by
  simp [Literal.WellTyped, Literal.wellTyped, Literal.allTyped_iff]

theorem Literal.wellTyped_node {decls : Decls} {type : String} {case : Nat}
    {fields : List Literal} :
    (Literal.node type case fields).WellTyped decls ↔
      decls.fields? type case = some (fields.map Literal.dataType) ∧
        ∀ field ∈ fields, field.WellTyped decls := by
  show Literal.wellTyped decls _ = true ↔ _
  rw [Literal.wellTyped]
  split
  · rename_i types found
    rw [Literal.fieldsTyped_iff, found, Option.some.injEq, eq_comm]
  · rename_i missing; simp [missing]

@[simp] theorem Literal.wellTyped_int (decls : Decls) (value : Int) :
    (Literal.int value).WellTyped decls := rfl
@[simp] theorem Literal.wellTyped_bool (decls : Decls) (value : Bool) :
    (Literal.bool value).WellTyped decls := rfl
@[simp] theorem Literal.wellTyped_unit (decls : Decls) : Literal.unit.WellTyped decls := rfl
@[simp] theorem Literal.wellTyped_text (decls : Decls) (bytes : List UInt8) :
    (Literal.text bytes).WellTyped decls := rfl

/-! ### Sequences of integers and booleans

These name the values, not a second representation. The compiled proofs and
the exported programs are stated with them. -/

/-- A `Seq Int`. -/
def Literal.intSeq (values : List Int) : Literal := .seq .int (values.map .int)

/-- A `Seq Bool`. -/
def Literal.boolSeq (values : List Bool) : Literal := .seq .bool (values.map .bool)

/-- Every element as an integer, or nothing if one is not. -/
def ints? : List Literal → Option (List Int)
  | [] => some []
  | .int value :: items => (ints? items).map (value :: ·)
  | _ => none

theorem ints?_map (values : List Int) : ints? (values.map .int) = some values := by
  induction values with
  | nil => rfl
  | cons value values ih => simp [ints?, ih]

private theorem map_int_injective : ∀ {left right : List Int},
    left.map Literal.int = right.map Literal.int → left = right
  | [], [], _ => rfl
  | _ :: _, _ :: _, h => by
      simp only [List.map_cons, List.cons.injEq, Literal.int.injEq] at h
      rw [h.1, map_int_injective h.2]

private theorem map_bool_injective : ∀ {left right : List Bool},
    left.map Literal.bool = right.map Literal.bool → left = right
  | [], [], _ => rfl
  | _ :: _, _ :: _, h => by
      simp only [List.map_cons, List.cons.injEq, Literal.bool.injEq] at h
      rw [h.1, map_bool_injective h.2]

@[simp] theorem Literal.intSeq_inj {left right : List Int} :
    Literal.intSeq left = Literal.intSeq right ↔ left = right :=
  ⟨fun h => by simp only [Literal.intSeq, Literal.seq.injEq] at h; exact map_int_injective h.2,
    fun h => h ▸ rfl⟩

@[simp] theorem Literal.boolSeq_inj {left right : List Bool} :
    Literal.boolSeq left = Literal.boolSeq right ↔ left = right :=
  ⟨fun h => by simp only [Literal.boolSeq, Literal.seq.injEq] at h; exact map_bool_injective h.2,
    fun h => h ▸ rfl⟩

@[simp] theorem Literal.dataType_intSeq (values : List Int) :
    (Literal.intSeq values).dataType = .seq .int := rfl
@[simp] theorem Literal.dataType_boolSeq (values : List Bool) :
    (Literal.boolSeq values).dataType = .seq .bool := rfl

@[simp] theorem Literal.intSeq_wellTyped (decls : Decls) (values : List Int) :
    (Literal.intSeq values).WellTyped decls := by
  refine Literal.wellTyped_seq.mpr ⟨rfl, fun _ member => ?_⟩
  obtain ⟨_, _, rfl⟩ := List.mem_map.mp member
  exact ⟨rfl, rfl⟩
@[simp] theorem Literal.boolSeq_wellTyped (decls : Decls) (values : List Bool) :
    (Literal.boolSeq values).WellTyped decls := by
  refine Literal.wellTyped_seq.mpr ⟨rfl, fun _ member => ?_⟩
  obtain ⟨_, _, rfl⟩ := List.mem_map.mp member
  exact ⟨rfl, rfl⟩

/-- The VM's signed 64-bit range. -/
def InInt64 (value : Int) : Prop := -9223372036854775808 ≤ value ∧ value ≤ 9223372036854775807

instance (value : Int) : Decidable (InInt64 value) := by
  unfold InInt64; exact inferInstance

mutual
  /-- Whether every integer in a data value is an `i64`, and every case one a
  key can name, so that the VM can hold it. -/
  def Literal.inRange : Literal → Bool
    | .int value => decide (InInt64 value)
    | .seq _ items => Literal.allInRange items
    | .node _ case fields => decide (case < keyNumberBound) && Literal.allInRange fields
    | _ => true

  def Literal.allInRange : List Literal → Bool
    | [] => true
    | item :: items => item.inRange && Literal.allInRange items
end

def Literal.InRange (literal : Literal) : Prop := literal.inRange = true

instance (literal : Literal) : Decidable literal.InRange := by
  unfold Literal.InRange; exact inferInstance

mutual
  /-- The first integer in a data value that is not an `i64`, for a report. -/
  def Literal.firstOutOfRange : Literal → Option Int
    | .int value => if InInt64 value then none else some value
    | .seq _ items => Literal.firstOutOfRangeIn items
    | .node _ _ fields => Literal.firstOutOfRangeIn fields
    | _ => none

  def Literal.firstOutOfRangeIn : List Literal → Option Int
    | [] => none
    | item :: items => item.firstOutOfRange.or (Literal.firstOutOfRangeIn items)
end

theorem Literal.allInRange_iff {items : List Literal} :
    Literal.allInRange items = true ↔ ∀ item ∈ items, item.InRange := by
  induction items with
  | nil => simp [Literal.allInRange]
  | cons item items ih => simp [Literal.allInRange, ih, Literal.InRange]

@[simp] theorem Literal.inRange_bool (value : Bool) : (Literal.bool value).InRange := rfl
@[simp] theorem Literal.inRange_unit : Literal.unit.InRange := rfl
@[simp] theorem Literal.inRange_text (bytes : List UInt8) : (Literal.text bytes).InRange := rfl

@[simp] theorem Literal.inRange_int {value : Int} : (Literal.int value).InRange ↔ InInt64 value := by
  simp [Literal.InRange, Literal.inRange]

theorem Literal.inRange_seq {element : DataType} {items : List Literal} :
    (Literal.seq element items).InRange ↔ ∀ item ∈ items, item.InRange := by
  simp [Literal.InRange, Literal.inRange, Literal.allInRange_iff]

theorem Literal.inRange_node {type : String} {case : Nat} {fields : List Literal} :
    (Literal.node type case fields).InRange ↔
      case < keyNumberBound ∧ ∀ field ∈ fields, field.InRange := by
  simp [Literal.InRange, Literal.inRange, Literal.allInRange_iff]

theorem Literal.inRange_intSeq {values : List Int} :
    (Literal.intSeq values).InRange ↔ ∀ value ∈ values, InInt64 value := by
  simp [Literal.intSeq, Literal.inRange_seq]

/- `wellTyped` looks inside: a sequence that says `Text` and holds an integer,
one level down as well, is not well typed. -/
#guard (Literal.seq (.seq .text) [.seq .text [.text [97]], .seq .text []]).wellTyped []
#guard !(Literal.seq .text [.text [97], .int 1]).wellTyped []
#guard !(Literal.seq (.seq .text) [.seq .text [.text [97]], .seq .int []]).wellTyped []
#guard !(Literal.seq (.seq .text) [.seq .text [.int 1]]).wellTyped []
#guard !(Literal.seq (.named "Request") []).wellTyped []
#guard (Literal.seq (.seq .int) [.intSeq [1], .intSeq []]) = .seq (.seq .int) [.intSeq [1], .intSeq []]
#guard (Literal.seq (.seq .int) [.intSeq [1], .intSeq []]) ≠ .seq (.seq .int) [.intSeq [], .intSeq [1]]
#guard Literal.intSeq [] ≠ Literal.boolSeq []

/-- A list of integers, `variant Chain { end link { head:Int tail:Chain } }`, and
a pair of a text and a sequence of chains. -/
private def testDecls : Decls :=
  [⟨"Chain", [⟨"end", []⟩, ⟨"link", [("head", .int), ("tail", .named "Chain")]⟩]⟩,
   ⟨"Pair(Text,Seq(@Chain))", [⟨"pack", [("first", .text), ("second", .seq (.named "Chain"))]⟩]⟩]

/- A node is well typed when its case is declared and every field, one level
down as well, is of the type declared there. -/
#guard (Literal.node "Chain" 1 [.int 1, .node "Chain" 1 [.int 2, .node "Chain" 0 []]]).wellTyped testDecls
#guard (Literal.node "Pair(Text,Seq(@Chain))" 0
  [.text [], .seq (.named "Chain") [.node "Chain" 0 []]]).wellTyped testDecls
#guard !(Literal.node "Chain" 0 []).wellTyped []
#guard !(Literal.node "Chain" 2 []).wellTyped testDecls
#guard !(Literal.node "Chain" 1 [.int 1]).wellTyped testDecls
#guard !(Literal.node "Chain" 0 [.int 1]).wellTyped testDecls
#guard !(Literal.node "Chain" 1 [.node "Chain" 0 [], .int 1]).wellTyped testDecls
#guard !(Literal.node "Chain" 1 [.int 1, .node "Chain" 1 [.bool true, .node "Chain" 0 []]]).wellTyped testDecls
#guard (Literal.seq (.named "Chain") []).wellTyped testDecls
#guard Literal.node "Chain" 0 [] ≠ .node "Chain" 1 [] ∧ Literal.node "Chain" 0 [] ≠ .node "Link" 0 []

example : (Literal.seq (.seq .int) [.intSeq [1, 2]]) ≠ .seq (.seq .int) [.intSeq [1, 3]] := by decide

/-! ## Primitive keys -/

inductive IntOp where
  | add | sub | mul | div | mod
  deriving DecidableEq, Repr

inductive CmpOp where
  | lt | le | gt | ge
  deriving DecidableEq, Repr

inductive BoolOp where
  | and | or | not
  deriving DecidableEq, Repr

inductive SeqOp where
  | empty | len | at | set | push | slice | concat
  deriving DecidableEq, Repr

inductive TextOp where
  | len | at | slice | concat | lt | toBytes | fromBytes
  deriving DecidableEq, Repr

inductive NodeOp where
  | make
  | get (field : Nat)
  | put (field : Nat)
  deriving DecidableEq, Repr

inductive IoOp where
  | readLine | readAll | writeOut | writeErr | argCount | arg | readFile | writeFile
  deriving DecidableEq, Repr

/-- The name of a primitive. There is one key for each operation: `=` in
source is `eq .int`, and `text.eq` is `eq .text`. -/
inductive PrimKey where
  | int (op : IntOp)
  | cmp (op : CmpOp)
  | bool (op : BoolOp)
  | eq (type : DataType)
  | seq (op : SeqOp) (element : DataType)
  | text (op : TextOp)
  | node (op : NodeOp) (type : String) (case : Nat)
  | caseOf (type : String)
  | io (op : IoOp)
  /-- A name that is no key: what the elaborator gives a primitive name it
  does not know, so that the checker can report it. `standardGamma` never has one,
  the compiler refuses it, and it has no spelling: `parse` never gives one. -/
  | named (name : String)
  deriving DecidableEq, Repr

abbrev Prim := PrimKey

/-! ### The spelling -/

def DataType.render : DataType → String
  | .int => "Int"
  | .bool => "Bool"
  | .unit => "Unit"
  | .text => "Text"
  | .seq element => "Seq(" ++ element.render ++ ")"
  | .named name => "@" ++ name

def IntOp.render : IntOp → String
  | .add => "add" | .sub => "sub" | .mul => "mul" | .div => "div" | .mod => "mod"

def CmpOp.render : CmpOp → String
  | .lt => "lt" | .le => "le" | .gt => "gt" | .ge => "ge"

def BoolOp.render : BoolOp → String
  | .and => "and" | .or => "or" | .not => "not"

def SeqOp.render : SeqOp → String
  | .empty => "empty" | .len => "len" | .at => "at" | .set => "set" | .push => "push"
  | .slice => "slice" | .concat => "concat"

def TextOp.render : TextOp → String
  | .len => "len" | .at => "at" | .slice => "slice" | .concat => "concat" | .lt => "lt"
  | .toBytes => "to-bytes" | .fromBytes => "from-bytes"

def IoOp.render : IoOp → String
  | .readLine => "read-line" | .readAll => "read-all" | .writeOut => "write-out"
  | .writeErr => "write-err" | .argCount => "arg-count" | .arg => "arg"
  | .readFile => "read-file" | .writeFile => "write-file"

/-- The one spelling of a key. A `named` key is no key, and gives its name
for reports. -/
def PrimKey.render : PrimKey → String
  | .int op => "int." ++ op.render
  | .cmp op => "cmp." ++ op.render
  | .bool op => "bool." ++ op.render
  | .eq type => "eq[" ++ type.render ++ "]"
  | .seq op element => "seq." ++ op.render ++ "[" ++ element.render ++ "]"
  | .text op => "text." ++ op.render
  | .node .make type case => s!"node.make[{type},{case}]"
  | .node (.get field) type case => s!"node.get[{type},{case},{field}]"
  | .node (.put field) type case => s!"node.put[{type},{case},{field}]"
  | .caseOf type => "node.case[" ++ type ++ "]"
  | .io op => "io." ++ op.render
  | .named name => name

def SeqOp.all : List SeqOp := [.empty, .len, .at, .set, .push, .slice, .concat]

theorem SeqOp.mem_all (op : SeqOp) : op ∈ SeqOp.all := by cases op <;> decide

/-- The keys with no arguments. -/
def PrimKey.plain : List PrimKey :=
  [.int .add, .int .sub, .int .mul, .int .div, .int .mod,
   .cmp .lt, .cmp .le, .cmp .gt, .cmp .ge,
   .bool .and, .bool .or, .bool .not,
   .text .len, .text .at, .text .slice, .text .concat, .text .lt, .text .toBytes,
   .text .fromBytes,
   .io .readLine, .io .readAll, .io .writeOut, .io .writeErr, .io .argCount, .io .arg,
   .io .readFile, .io .writeFile]

theorem PrimKey.mem_plain :
    (∀ op, PrimKey.int op ∈ plain) ∧ (∀ op, PrimKey.cmp op ∈ plain) ∧
      (∀ op, PrimKey.bool op ∈ plain) ∧ (∀ op, PrimKey.text op ∈ plain) ∧
      (∀ op, PrimKey.io op ∈ plain) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;> intro op <;> cases op <;> decide

/-! The readers below take the characters left to read and return what they
read with the rest. They need not refuse every wrong spelling: `parse`
compares what they read with its rendering. -/

private def isNameStart (c : Char) : Bool := ('a' ≤ c && c ≤ 'z') || ('A' ≤ c && c ≤ 'Z')

private def isNameRest (c : Char) : Bool :=
  isNameStart c || ('0' ≤ c && c ≤ '9') || c == '-' || c == '?' || c == '!' || c == '.'

private def readName : List Char → Option (String × List Char)
  | c :: rest =>
      if isNameStart c then
        let (tail, rest) := rest.span isNameRest
        some (String.ofList (c :: tail), rest)
      else none
  | [] => none

/-- The names no declared type can have: those of the built-in types, `World`
included, which is no data type. -/
def reservedTypeNames : List String := ["Int", "Bool", "Unit", "Text", "Seq", "World"]

/-- The name of a declared type, before its arguments. -/
private def readDeclaredName (chars : List Char) : Option (String × List Char) :=
  (readName chars).filter fun (name, _) => !reservedTypeNames.contains name

/-- Whether a type may be declared with this name. -/
def isDeclaredTypeName (name : String) : Bool :=
  match readDeclaredName name.toList with
  | some (_, []) => true
  | _ => false

/-- The declared type `name`, at its arguments. -/
def DataType.application (name : String) : List DataType → DataType
  | [] => .named name
  | arguments => .named (name ++ "(" ++ ",".intercalate (arguments.map DataType.render) ++ ")")

mutual
  private def readType : Nat → List Char → Option (DataType × List Char)
    | 0, _ => none
    | fuel + 1, '@' :: rest => (readTypeName fuel rest).map fun (name, rest) => (.named name, rest)
    | fuel + 1, chars => do
        match ← readName chars with
        | ("Int", rest) => some (.int, rest)
        | ("Bool", rest) => some (.bool, rest)
        | ("Unit", rest) => some (.unit, rest)
        | ("Text", rest) => some (.text, rest)
        | ("Seq", '(' :: rest) =>
            match ← readType fuel rest with
            | (element, ')' :: rest) => some (.seq element, rest)
            | _ => none
        | _ => none

  private def readTypeName : Nat → List Char → Option (String × List Char)
    | 0, _ => none
    | fuel + 1, chars => do
        match ← readDeclaredName chars with
        | (name, '(' :: rest) =>
            let (arguments, rest) ← readTypes fuel rest
            some (name ++ "(" ++ arguments ++ ")", rest)
        | (name, rest) => some (name, rest)

  private def readTypes : Nat → List Char → Option (String × List Char)
    | 0, _ => none
    | fuel + 1, chars => do
        match ← readType fuel chars with
        | (type, ')' :: rest) => some (type.render, rest)
        | (type, ',' :: rest) =>
            let (types, rest) ← readTypes fuel rest
            some (type.render ++ "," ++ types, rest)
        | _ => none
end

private def readNumber (chars : List Char) : Option (Nat × List Char) := do
  let (digits, rest) := chars.span fun c => '0' ≤ c && c ≤ '9'
  let number ← (String.ofList digits).toNat?
  if number < keyNumberBound then some (number, rest) else none

/-- The key whose spelling has `head` before its `[` and `chars` after it. -/
private def readArguments (head : String) (chars : List Char) : Option PrimKey := do
  let fuel := chars.length + 1
  let typed (key : DataType → PrimKey) : Option PrimKey := do
    match ← readType fuel chars with
    | (type, [']']) => some (key type)
    | _ => none
  match head with
  | "eq" => typed .eq
  | "node.case" =>
      match ← readTypeName fuel chars with
      | (type, [']']) => some (.caseOf type)
      | _ => none
  | "node.make" | "node.get" | "node.put" =>
      let (type, chars) ← readTypeName fuel chars
      let ',' :: chars := chars | none
      let (case, chars) ← readNumber chars
      match head, chars with
      | "node.make", [']'] => some (.node .make type case)
      | "node.make", _ => none
      | _, ',' :: chars =>
          let (field, chars) ← readNumber chars
          guard (chars == [']'])
          some (.node (if head == "node.get" then .get field else .put field) type case)
      | _, _ => none
  | _ =>
      let op ← SeqOp.all.find? fun op => "seq." ++ op.render == head
      typed (.seq op)

/-- How deep the parentheses of a spelling may nest: the VM's bound on nested
quotations, for the same reason. The VM reads a type by recursion, and an
image may be hostile. -/
def maxTypeNesting : Nat := 32

/-- How deep the parentheses of a spelling nest. -/
def spellingNesting (spelling : String) : Nat :=
  (spelling.toList.foldl (fun (depth, deepest) c =>
    if c == '(' then (depth + 1, max deepest (depth + 1))
    else if c == ')' then (depth - 1, deepest)
    else (depth, deepest)) (0, 0)).2

/-- How deep a type nests: `spellingNesting` of its spelling. -/
def DataType.nesting : DataType → Nat
  | .int | .bool | .unit | .text => 0
  | .seq element => element.nesting + 1
  | .named name => spellingNesting name

/-- How deep the types in a key nest. -/
def PrimKey.nesting : PrimKey → Nat
  | .eq type | .seq _ type => type.nesting
  | .node _ type _ | .caseOf type => spellingNesting type
  | .int _ | .cmp _ | .bool _ | .text _ | .io _ | .named _ => 0

/-- The key a spelling names, or nothing for any text `render` does not give
and for a type nested too deep. -/
def PrimKey.parse (spelling : String) : Option PrimKey :=
  match PrimKey.plain.find? (·.render == spelling) with
  | some key => some key
  | none =>
      if maxTypeNesting < spellingNesting spelling then none else
      match spelling.toList.span (· != '[') with
      | (head, '[' :: arguments) =>
          (readArguments (String.ofList head) arguments).filter (·.render == spelling)
      | _ => none

/-- A key has one spelling: whatever `parse` reads is the key's rendering. -/
theorem PrimKey.render_of_parse {spelling : String} {key : PrimKey}
    (h : PrimKey.parse spelling = some key) : key.render = spelling := by
  unfold PrimKey.parse at h
  split at h
  · rename_i found
    cases h
    simpa using List.find?_some found
  · split at h
    · cases h
    · split at h
      · simpa using (Option.filter_eq_some_iff.mp h).2
      · cases h

/-- The rest of the characters after one type, however deep it nests. It keeps
its own list of the parentheses still open, `true` for a declared type's (which
take more than one argument), so a hostile spelling costs no recursion. -/
private def skipType : Nat → List Bool → List Char → Option (List Char)
  | 0, _, _ => none
  | fuel + 1, enclosing, chars =>
      let after (rest : List Char) : Option (List Char) := closeTypes fuel enclosing rest
      match chars with
      | '@' :: rest => match readDeclaredName rest with
          | some (_, '(' :: rest) => skipType fuel (true :: enclosing) rest
          | some (_, rest) => after rest
          | none => none
      | chars => match readName chars with
          | some ("Seq", '(' :: rest) => skipType fuel (false :: enclosing) rest
          | some (name, rest) =>
              if ["Int", "Bool", "Unit", "Text"].contains name then after rest else none
          | none => none
where
  /-- After a type: the parentheses that close, or the next argument. -/
  closeTypes : Nat → List Bool → List Char → Option (List Char)
    | _, [], rest => some rest
    | fuel + 1, _ :: enclosing, ')' :: rest => closeTypes fuel enclosing rest
    | fuel + 1, true :: enclosing, ',' :: rest => skipType fuel (true :: enclosing) rest
    | _, _, _ => none

/-- Whether a spelling is that of a type but for nesting past `maxTypeNesting`. -/
def DataType.tooDeep (spelling : String) : Bool :=
  maxTypeNesting < spellingNesting spelling &&
    skipType (2 * spelling.length + 2) [] spelling.toList == some []

/-- Whether a spelling is that of a key but for a type that nests past
`maxTypeNesting`, which is then the only reason `parse` refuses it: with a type
that does not nest in its place, `parse` takes it. -/
def PrimKey.tooDeep (spelling : String) : Bool :=
  maxTypeNesting < spellingNesting spelling &&
    match spelling.toList.span (· != '[') with
    | (head, '[' :: arguments) =>
        let named := (String.ofList head).startsWith "node."
        let arguments := if named then '@' :: arguments else arguments
        match skipType (2 * spelling.length + 2) [] arguments with
        | some rest =>
            -- A name in place would join on to name characters that follow.
            (PrimKey.parse (String.ofList head ++ (if named then "[T(Int)" else "[Seq(Int)") ++
              String.ofList rest)).isSome
        | none => false
    | _ => false

/-- The key a kernel program's JSON names, keeping a name that is no key as
`named` so that whoever reads it can report it. -/
def PrimKey.ofSpelling (spelling : String) : PrimKey :=
  (PrimKey.parse spelling).getD (.named spelling)

/- Every shape of key reads back from its spelling. -/
#guard PrimKey.plain.all fun key => PrimKey.parse key.render == some key
#guard SeqOp.all.all fun op =>
  [DataType.int, .bool, .unit, .text, .seq .int, .seq (.seq .text), .named "Request",
    .named "inv.Request", .named "Pair(Int,Seq(Text))", .seq (.named "Pair(@Item,Bool)")].all
      fun type => [PrimKey.seq op type, .eq type].all fun key => PrimKey.parse key.render == some key
#guard PrimKey.parse "node.get[Pair(Int,Seq(Text)),0,1]" ==
  some (.node (.get 1) "Pair(Int,Seq(Text))" 0)
#guard PrimKey.parse "node.put[Request,2,10]" == some (.node (.put 10) "Request" 2)
#guard PrimKey.parse "node.make[Outcome,1]" == some (.node .make "Outcome" 1)
#guard PrimKey.parse "node.case[Outcome]" == some (.caseOf "Outcome")
-- Only a spelling that depth alone makes wrong is too deep, at any depth.
#guard [33, 5000].all fun depth =>
  let deep (inside : String) := "".pushn '(' depth |>.replace "(" "Seq(" |> (· ++ inside ++ "".pushn ')' depth)
  let pair := "".pushn '(' depth |>.replace "(" "Pair(Int," |> (· ++ "Text" ++ "".pushn ')' depth)
  let pairs := "".pushn '(' depth |>.replace "(" "@Pair(Int," |> (· ++ "Text" ++ "".pushn ')' depth)
  ["eq[" ++ deep "Int" ++ "]", "seq.at[" ++ deep "@Request" ++ "]", "seq.empty[" ++ pairs ++ "]",
      "node.make[Pair(Int," ++ pairs ++ "),0]", "node.get[Pair(" ++ deep "Text" ++ ",Bool),1,2]",
      "node.case[Box(" ++ deep "Text" ++ ")]"].all (fun key =>
    PrimKey.tooDeep key && (PrimKey.parse key).isNone) &&
  ["seq.zap[" ++ deep "Int" ++ "]", "zap[" ++ deep "Int" ++ "]", "eq[" ++ "".pushn '(' depth ++ "]",
      "eq[" ++ deep "Int", "eq[" ++ deep "Int" ++ "]]", "eq[" ++ deep "Zap" ++ "]", "eq[" ++ deep "@Int" ++ "]",
      "eq[" ++ deep "Int,Int" ++ "]", "eq[" ++ deep "Int" ++ ")]", "eq[" ++ deep "" ++ "]",
      "eq[" ++ pair ++ "]", "eq[ " ++ deep "Int" ++ "]", "node.make[" ++ deep "Int" ++ ",0]",
      "node.case[Box(" ++ deep "Int" ++ ")I]", "node.make[Box(" ++ deep "Int" ++ ")0,1]",
      "node.make[Box(" ++ deep "Int" ++ ")]", "node.make[Box(" ++ deep "Int" ++ "),00]",
      "node.zap[Box(" ++ deep "Int" ++ "),0]", "int.add[" ++ deep "Int" ++ "]"].all
    fun key => !PrimKey.tooDeep key
#guard !PrimKey.tooDeep "eq[Seq(Int)]" && !DataType.tooDeep "Seq(Int)"
-- A name that begins with a reserved one is another name.
#guard PrimKey.parse "eq[@Integer]" == some (.eq (.named "Integer"))
#guard PrimKey.parse "eq[@inv.Int]" == some (.eq (.named "inv.Int"))
#guard PrimKey.parse "seq.at[Seq(Int)]" == some (.seq .at (.seq .int))

/- Any other spelling is refused: a space, a kernel or source name, `World` as
a data type, a missing or extra argument, a number not in its shortest form or
too large, and text after the end. `prim_key.rs` refuses the same list. -/
def PrimKey.refusedSpellings : List String :=
  ["", "+", "addInt", "int.Add", "int.add ", " int.add", "int.add[Int]", "int", "eq", "eq[]",
   "eq[Int", "eq[Int]]", "eq[int]", "eq[World]", "eq[Request]", "eq[@]", "eq[@Pair()]",
   "eq[@Pair(Int]", "eq[@Pair(Int,)]", "eq[@Pair(Request)]", "eq[Seq Int]", "eq[Seq()]",
   "seq.at", "seq.at[ Int]", "seq.at[Int ]", "seq.at[Int,Int]", "seq.at[Seq(World)]",
   "seq.drop[Int]", "seq-int.at", "text.eq", "text.len[Int]", "node.make[Request]",
   "node.make[@Request,0]", "node.make[Request,0,0]", "node.make[Request,00]",
   "node.make[Request,+1]", "node.make[Request,4294967296]", "node.get[Request,0]",
   "node.get[Request,0,1", "node.get[Request,0,01]", "node.get[Pair(Int, Text),0,1]",
   "node.case[Request,0]", "node.case[1Request]", "eq[@Int]", "eq[@Bool]", "eq[@Unit]",
   "eq[@Text]", "eq[@Seq]", "eq[@World]", "seq.at[@Seq(Int)]", "seq.at[Seq(@World)]",
   "eq[@Pair(@Int,Text)]", "node.make[Int,0]", "node.get[World,0,0]", "node.case[Seq(Int)]", "io.send", "world.make", "[Int]"]

/-- `eq[Seq(…Seq(Int)…)]` with `depth` parentheses. -/
private def nestedSpelling (depth : Nat) : String :=
  "eq[" ++ String.join (List.replicate depth "Seq(") ++ "Int" ++
    String.ofList (List.replicate depth ')') ++ "]"

#guard (PrimKey.parse (nestedSpelling 32)).isSome
#guard PrimKey.parse (nestedSpelling 33) == none

/- The two measures agree, and a key within the bound reads back. -/
#guard [DataType.int, .seq .text, .seq (.seq .unit), .named "Request", .seq (.named "Pair(Int,Seq(Text))"),
    (List.replicate 33 ()).foldl (fun type _ => .seq type) .int].all fun type =>
  type.nesting == spellingNesting type.render &&
    (PrimKey.parse (PrimKey.eq type).render).isSome == decide ((PrimKey.eq type).nesting ≤ maxTypeNesting)

/-- The data type with this spelling, `T` of the grammar. -/
def DataType.parse (spelling : String) : Option DataType :=
  match PrimKey.parse s!"eq[{spelling}]" with
  | some (.eq type) => some type
  | _ => none

#guard DataType.parse "Seq(@Pair(Int,Text))" == some (.seq (.named "Pair(Int,Text)"))
#guard ["", "World", "Row", "Seq Int", "SeqInt", "Int]", "Int],eq[Int"].all fun spelling =>
  DataType.parse spelling == none

#guard PrimKey.refusedSpellings.all fun spelling => PrimKey.parse spelling == none

/-! ## Bounds on values and names from outside -/

/-- How deep a value from outside may nest, in a request or an image. A value a
program makes may be deeper. The runners and the compiler recurse over a value,
and Lean gives their main thread room for several times this; the VM needs no
bound and keeps the same one (`MAX_VALUE_NESTING`), so that all of them take
the same values. -/
def maxValueNesting : Nat := 100000

mutual

/-- How deep a data value nests: a sequence is one level and a value of a
declared type two, as in the JSON of a value. -/
def Literal.nesting : Literal → Nat
  | .int _ | .bool _ | .unit | .text _ => 0
  | .seq _ items => 1 + Literal.itemsNesting items
  | .node _ _ fields => 2 + Literal.itemsNesting fields

def Literal.itemsNesting : List Literal → Nat
  | [] => 0
  | item :: items => max item.nesting (Literal.itemsNesting items)

end

#guard (Literal.seq (.named "R") [.node "R" 0 [.int 1], .node "R" 0 [.seq .text []]]).nesting == 4

/-- The longest name of a type, a case or a field, in bytes of UTF-8. An answer
repeats a type's name with every value of it. The name of a generic type
spells its arguments, so this is far past any name in source. -/
def maxNameBytes : Nat := 65536

/-! ## Well-formed declarations -/

/-- Whether `name` is `N` of the grammar: the canonical name of a declared type. -/
def isTypeName (name : String) : Bool :=
  PrimKey.parse (PrimKey.caseOf name).render == some (.caseOf name)

/-- Whether a case or a field can have this name: a name of the grammar with
no `.`. -/
def isMemberName (name : String) : Bool :=
  match name.toList with
  | first :: rest => isNameStart first && rest.all fun c => isNameRest c && c != '.'
  | [] => false

/-- The first element equal to one before it. -/
private def firstRepeated : List String → Option String
  | [] => none
  | name :: names => if names.contains name then some name else firstRepeated names

/-- The first rule the declarations break, or `none` if they are well formed.
Whoever reads declarations from outside refuses any this gives a fault for:
the reference runner, the compiler and the VM's decoder. The theorems about
`Γ` need no such premise: they hold for any declarations.

A field's type is a `DataType`, so no field can hold a `World` or a
quotation. A type may name itself, directly, in a sequence or through
another; one with no finite value is allowed, and no program can make a value
of it. How many arguments a generic type takes is not known here: each
instance is a declaration of its own. -/
def Decls.fault? (decls : Decls) : Option String :=
  let tooLong (name : String) : Option String :=
    if maxNameBytes < name.utf8ByteSize then
      some s!"a name of {name.utf8ByteSize} bytes is longer than {maxNameBytes}"
    else none
  (firstRepeated (decls.map (·.name))).map (s!"type {·} is declared twice")
    |>.or (decls.findSome? fun decl => (tooLong decl.name).or <|
      if !isTypeName decl.name then some s!"{decl.name} is not the canonical name of a declared type"
      else if decl.cases.isEmpty then some s!"type {decl.name} has no case"
      else
        ((firstRepeated (decl.cases.map (·.name))).map (s!"type {decl.name} has two cases {·}")).or
          (decl.cases.findSome? fun case => (tooLong case.name).or <|
            if !isMemberName case.name then some s!"{case.name} is not a case name, in type {decl.name}"
            else
              ((firstRepeated (case.fields.map (·.1))).map
                (s!"case {case.name} of type {decl.name} has two fields {·}")).or
              (case.fields.findSome? fun (name, type) => (tooLong name).or <|
                if !isMemberName name then some s!"{name} is not a field name, in type {decl.name}"
                else if maxTypeNesting < type.nesting then
                  some s!"the type of field {name} of type {decl.name} nests too deep"
                else if !type.declared decls then
                  some s!"field {name} of type {decl.name} has the undeclared type {type.render}"
                else none)))

#guard testDecls.fault? == none
#guard Decls.fault? [] == none
-- Types that name each other, one through a sequence, and one with no finite value.
#guard Decls.fault? [{ name := "A", cases := [{ name := "pack", fields := [("b", .seq (.named "B"))] }] },
  { name := "B", cases := [{ name := "pack", fields := [("a", .named "A")] }] },
  { name := "Never", cases := [{ name := "pack", fields := [("never", .named "Never")] }] }] == none

/-- Declarations that break one rule each, with the fault. The VM's decoder
refuses the same list. -/
def Decls.refused : List (Decls × String) :=
  let one (name : String) (cases : List CaseDecl) : Decls := [{ name, cases }]
  let field (name : String) (type : DataType) : Decls :=
    one "R" [{ name := "pack", fields := [(name, type)] }]
  [(one "R" [⟨"pack", []⟩] ++ one "R" [⟨"pack", []⟩], "type R is declared twice"),
   (one "Int" [⟨"pack", []⟩], "Int is not the canonical name of a declared type"),
   (one "World" [⟨"pack", []⟩], "World is not the canonical name of a declared type"),
   (one "@R" [⟨"pack", []⟩], "@R is not the canonical name of a declared type"),
   (one "Pair(Int, Int)" [⟨"pack", []⟩],
    "Pair(Int, Int) is not the canonical name of a declared type"),
   (one "Pair(World)" [⟨"pack", []⟩], "Pair(World) is not the canonical name of a declared type"),
   (one "R" [], "type R has no case"),
   (one "R" [⟨"a", []⟩, ⟨"a", []⟩], "type R has two cases a"),
   (one "R" [⟨"a.b", []⟩], "a.b is not a case name, in type R"),
   (one "R" [⟨"", []⟩], " is not a case name, in type R"),
   (one "R" [⟨"a", [("x", .int), ("x", .bool)]⟩], "case a of type R has two fields x"),
   (field "0" .int, "0 is not a field name, in type R"),
   (field "x" ((List.replicate 33 ()).foldl (fun type _ => .seq type) .int),
    "the type of field x of type R nests too deep"),
   -- Its own name nests 32 deep, so in a sequence it is a level too deep.
   (let name := (List.replicate 31 ()).foldl (fun type _ => s!"Seq({type})") "Int"
    one s!"Box({name})" [⟨"pack", []⟩] ++ field "x" (.seq (.named s!"Box({name})")),
    "the type of field x of type R nests too deep"),
   (one ("".pushn 'a' 65537) [⟨"pack", []⟩], "a name of 65537 bytes is longer than 65536"),
   (one "R" [⟨"".pushn 'a' 65537, []⟩], "a name of 65537 bytes is longer than 65536"),
   (field ("".pushn 'a' 65537) .int, "a name of 65537 bytes is longer than 65536"),
   (field "x" (.named "S"), "field x of type R has the undeclared type @S"),
   (field "x" (.seq (.named "World")), "field x of type R has the undeclared type Seq(@World)")]

#guard Decls.refused.all fun (decls, fault) => decls.fault? == some fault
-- The longest name is no fault.
#guard Decls.fault? [⟨"R", [⟨"".pushn 'a' 65536, []⟩]⟩] == none

end Firth.Interpreter
