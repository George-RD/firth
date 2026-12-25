import Firth.KernelCheck
import Std.Data.HashMap

/-!
# The search for the kernel checker's choices

`Search.find` infers the stack types `checkProgram` asks for: first-order
unification over stack types with unknown rows and types, and Horn clauses for
usages. Nothing here is proved, no theorem mentions it, and nothing rests on
it: the checker refuses wrong choices. What a fault here can do is make a
typed program be refused.
-/

namespace Firth.Interpreter.Search

/-- A usage as the search knows it: a constant or a meet of unknowns. -/
inductive MUsage where
  | known (usage : Usage)
  | var (id : Nat)
  | meet (left right : MUsage)
  deriving Repr, Inhabited, BEq

mutual
inductive MType where
  | base (type : BaseType) (usage : MUsage)
  | quotation (input output : MStack) (usage : MUsage)
  /-- An unknown type, and the usage variable that stands for its usage. -/
  | var (id : Nat) (usage : MUsage)
  deriving Repr, Inhabited, BEq
inductive MStack where
  | row (name : String)
  | var (id : Nat)
  | snoc (rest : MStack) (value : MType)
  deriving Repr, Inhabited, BEq
end

def MType.usage : MType → MUsage
  | .base _ u | .quotation _ _ u | .var _ u => u

structure S where
  next : Nat := 0
  rows : Std.HashMap Nat MStack := {}
  types : Std.HashMap Nat MType := {}
  /-- Usages that have to be equal, settled at the end. -/
  usages : Array (MUsage × MUsage) := #[]
  /-- The choices, in the order the checker takes them. -/
  choices : Array MStack := #[]

abbrev M := StateT S (Except String)

def fresh : M Nat := modifyGet fun s => (s.next, { s with next := s.next + 1 })
def freshRow : M MStack := return .var (← fresh)
def freshType : M MType := return .var (← fresh) (.var (← fresh))

mutual
partial def ofType (rows : List (String × MStack)) : ValueType → MType
  | .base t u => .base t (.known u)
  | .quotation i o u => .quotation (ofStack rows i) (ofStack rows o) (.known u)
partial def ofStack (rows : List (String × MStack)) : StackType → MStack
  | .row name => (rows.lookup name).getD (.row name)
  | .snoc r v => .snoc (ofStack rows r) (ofType rows v)
end

partial def walkS (s : S) : MStack → MStack
  | .var id => match s.rows[id]? with | some t => walkS s t | none => .var id
  | t => t
partial def walkT (s : S) : MType → MType
  | .var id u => match s.types[id]? with | some t => walkT s t | none => .var id u
  | t => t

mutual
partial def occursT (s : S) (id : Nat) (t : MType) : Bool := match walkT s t with
  | .var other _ => other == id
  | .quotation i o _ => occursS s id i || occursS s id o
  | .base .. => false
partial def occursS (s : S) (id : Nat) (t : MStack) : Bool := match walkS s t with
  | .var other => other == id
  | .row _ => false
  | .snoc r v => occursS s id r || occursT s id v
end

def sameUsage (a b : MUsage) : M Unit := do
  if a == b then return
  match a, b with
  | .known x, .known y => if x == y then return else throw "usage"
  | _, _ => modify fun s => { s with usages := s.usages.push (a, b) }

mutual
partial def unifyT (a b : MType) : M Unit := do
  let s ← get
  match walkT s a, walkT s b with
  | .var x u, .var y v => if x == y then return else
      sameUsage u v; modify fun s => { s with types := s.types.insert x (.var y v) }
  | .var x u, t | t, .var x u =>
      if occursT s x t then throw "occurs" else
      sameUsage u t.usage; modify fun s => { s with types := s.types.insert x t }
  | .base x u, .base y v => if x == y then sameUsage u v else throw "types differ"
  | .quotation i o u, .quotation i' o' u' => sameUsage u u'; unifyS i i'; unifyS o o'
  | _, _ => throw "types differ"
partial def unifyS (a b : MStack) : M Unit := do
  let s ← get
  match walkS s a, walkS s b with
  -- The younger unknown points at the older, so chains stay short.
  | .var x, .var y => if x == y then return else modify fun s => { s with rows := s.rows.insert (max x y) (.var (min x y)) }
  | .var x, t | t, .var x =>
      if occursS s x t then throw "occurs" else modify fun s => { s with rows := s.rows.insert x t }
  | .row x, .row y => if x == y then return else throw "rows differ"
  | .snoc r v, .snoc r' v' => unifyS r r'; unifyT v v'
  | _, _ => throw "stacks differ"
end

def pop (stack : MStack) : M (MStack × MType) := do
  match walkS (← get) stack with
  | .snoc r v => return (r, v)
  | .row _ => throw "underflow"
  | t => do
      let r ← freshRow; let v ← freshType
      unifyS t (.snoc r v); return (r, v)

partial def popMany : Nat → MStack → M (MStack × List MType)
  | 0, stack => return (stack, [])
  | n + 1, stack => do
      let (r, v) ← pop stack
      let (r, vs) ← popMany n r
      return (r, v :: vs)

def choose (stack : MStack) : M Unit := modify fun s => { s with choices := s.choices.push stack }

/-- (WORD) and (PRIM), with an unknown for each row. -/
def instantiated (input output : StackType) (current : MStack) : M MStack := do
  let rows ← (input.rows ++ output.rows).eraseDups.mapM fun name => return (name, ← freshRow)
  for name in outputRows input output do
    if let some row := rows.lookup name then choose row
  unifyS (ofStack rows input) current
  return ofStack rows output

mutual
partial def inferProgram (Γ : Gamma) (D : Dictionary) : Program → MStack → M MStack
  | .empty, stack => return stack
  | .cons head tail, stack => do inferProgram Γ D tail (← inferAtom Γ D head stack)

partial def inferValue (Γ : Gamma) (D : Dictionary) : Value → M MType
  | .literal l => match Γ.literalType l with
    | some b => return .base b (.known .many) | none => throw "literal"
  | .world _ => return .base .world (.known .linear)
  | .quotation body _ => do
      let input ← freshRow
      choose input
      return .quotation input (← inferProgram Γ D body input) (.known (programUsage body))

partial def inferAtom (Γ : Gamma) (D : Dictionary) (atom : Atom) (stack : MStack) : M MStack := do
  match atom with
  | .lit l => return .snoc stack (← inferValue Γ D (.literal l))
  | .push v => return .snoc stack (← inferValue Γ D v)
  | .quotation body => return .snoc stack (← inferValue Γ D (.quotation body .many))
  | .dup => let (r, v) ← pop stack; sameUsage v.usage (.known .many); return .snoc (.snoc r v) v
  | .drop => let (r, v) ← pop stack; sameUsage v.usage (.known .many); return r
  | .swap => let (r, b) ← pop stack; let (r, a) ← pop r; return .snoc (.snoc r b) a
  | .pick n =>
      let (r, _) ← popMany n stack; let (_, v) ← pop r
      sameUsage v.usage (.known .many); return .snoc stack v
  | .roll n =>
      let (r, above) ← popMany n stack; let (r, v) ← pop r
      return .snoc (above.foldr (fun t s => .snoc s t) r) v
  | .call =>
      let (r, q) ← pop stack
      let o ← freshRow
      unifyT q (.quotation r o (.var (← fresh))); return o
  | .dip =>
      let (r, q) ← pop stack; let (r, v) ← pop r
      let o ← freshRow
      unifyT q (.quotation r o (.var (← fresh))); return .snoc o v
  | .compose =>
      let (r, second) ← pop stack; let (r, first) ← pop r
      let i ← freshRow; let m ← freshRow; let o ← freshRow
      let u ← fresh; let v ← fresh
      unifyT first (.quotation i m (.var u)); unifyT second (.quotation m o (.var v))
      let w ← fresh
      sameUsage (.var w) (.meet (.var u) (.var v))
      return .snoc r (.quotation i o (.var w))
  | .quote =>
      let (r, v) ← pop stack; let frame ← freshRow
      choose frame
      return .snoc r (.quotation frame (.snoc frame v) v.usage)
  | .ifThenElse =>
      let (r, no) ← pop stack; let (r, yes) ← pop r; let (r, c) ← pop r
      unifyT c (.base .bool (.known .many))
      let o ← freshRow
      unifyT yes (.quotation r o (.known .many)); unifyT no (.quotation r o (.known .many))
      return o
  | .word name => match D name with
      | some entry => instantiated entry.type.input entry.type.output stack
      | none => throw "unknown word"
  | .prim key => match Γ.primitive key with
      | some spec => instantiated spec.input spec.output stack
      | none => throw "unknown primitive"
end

/-! Usages: `many` is true, a meet is a conjunction, so every constraint is a
set of Horn clauses. The least model makes `many` only what has to be. -/

partial def holds (many : Std.HashSet Nat) : MUsage → Bool
  | .known u => u == .many
  | .var id => many.contains id
  | .meet a b => holds many a && holds many b

partial def force (many : Std.HashSet Nat) : MUsage → Std.HashSet Nat
  | .known _ => many
  | .var id => many.insert id
  | .meet a b => force (force many a) b

/-- Forwards, then backwards, until nothing changes: a chain settles in one round either way. -/
partial def settle (constraints : Array (MUsage × MUsage)) (many : Std.HashSet Nat) : Std.HashSet Nat :=
  let one (many : Std.HashSet Nat) : MUsage × MUsage → Std.HashSet Nat := fun (a, b) =>
    let many := if holds many a then force many b else many
    if holds many b then force many a else many
  let next := constraints.foldl one many
  let next := constraints.foldr (fun c many => one many c) next
  if next.size == many.size then many else settle constraints next

def usageAt (many : Std.HashSet Nat) (u : MUsage) : Usage := if holds many u then .many else .linear

instance : Inhabited ValueType := ⟨.base .unit .many⟩
instance : Inhabited StackType := ⟨.row "ρ"⟩

mutual
partial def readT (s : S) (many : Std.HashSet Nat) (t : MType) : ValueType := match walkT s t with
  | .base b u => .base b (usageAt many u)
  | .quotation i o u => .quotation (readS s many i) (readS s many o) (usageAt many u)
  | .var _ u => .base .int (usageAt many u)
partial def readS (s : S) (many : Std.HashSet Nat) (t : MStack) : StackType := match walkS s t with
  | .row name => .row name
  | .var _ => .row "ρ"
  | .snoc r v => .snoc (readS s many r) (readT s many v)
end

/-- The choices for `body` on `input`, or why the search has none. The output
type settles choices that the body leaves open, so it is given where it is
known. -/
def find (Γ : Gamma) (D : Dictionary) (body : Program) (input : StackType)
    (output : Option StackType := none) : Except String Choices :=
  let search : M Unit := do
    let found ← inferProgram Γ D body (ofStack [] input)
    if let some output := output then unifyS found (ofStack [] output)
  match search.run {} with
  | .error reason => .error reason
  | .ok ((), s) => .ok (s.choices.toList.map (readS s (settle s.usages {})))

/-- The choices for a word at its declared type; none if the search fails, and
the checker then refuses the word unless it needs none. -/
def forEntry (Γ : Gamma) (D : Dictionary) (entry : WordEntry) : Choices :=
  ((find Γ D entry.body entry.type.input entry.type.output).toOption).getD []

end Firth.Interpreter.Search
