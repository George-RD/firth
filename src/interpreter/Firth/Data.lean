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
which keys `Γ` has is `standardGamma` in `Firth/Primitives.lean`, and a key it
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

inductive Literal where
  | int (value : Int)
  | bool (value : Bool)
  | unit
  /-- An immutable sequence of integers (`Seq Int` in source). Sequences are
  flat `many` data: they never hold a quotation or a linear value. -/
  | intSeq (values : List Int)
  /-- An immutable sequence of booleans (`Seq Bool` in source). -/
  | boolSeq (values : List Bool)
  /-- An immutable text (`Text` in source): a finite sequence of bytes. A text
  literal in source is encoded in UTF-8, but a text value may hold any bytes.
  Like the sequences, a text is flat `many` data. -/
  | text (bytes : List UInt8)
  deriving DecidableEq, Repr

/-- The type a data value carries. -/
def Literal.dataType : Literal → DataType
  | .int _ => .int
  | .bool _ => .bool
  | .unit => .unit
  | .intSeq _ => .seq .int
  | .boolSeq _ => .seq .bool
  | .text _ => .text

/-- The VM's signed 64-bit range. -/
def InInt64 (value : Int) : Prop := -9223372036854775808 ≤ value ∧ value ≤ 9223372036854775807

instance (value : Int) : Decidable (InInt64 value) := by
  unfold InInt64; exact inferInstance

/-- Every integer in a data value is an `i64`, so the VM can hold it. -/
def Literal.InRange : Literal → Prop
  | .int value => InInt64 value
  | .intSeq values => ∀ value ∈ values, InInt64 value
  | _ => True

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
def DataType.declared (name : String) : List DataType → DataType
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
  if number < 2 ^ 32 then some (number, rest) else none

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

#guard PrimKey.refusedSpellings.all fun spelling => PrimKey.parse spelling == none

end Firth.Interpreter
