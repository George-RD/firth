import Firth.SeqLogic
import FirthReferenceRun
import exports.Programs.GenericSeqs
import exports.Programs.Orders

/-!
Tests of `Firth.DataLogic` and `Firth.SeqLogic`. Beside each of their rules is a
wrong statement close to a right one: another field order, another case, a limit
one too low. `refute` proves that the wrong statement is false, by running the
program, so what is tested is that the logic does not reach it and that nothing
should. The wrong statements about the order of texts have a counterexample. The
steps of `data_chain` for the text and I/O rules of `Firth.ProgramLogic` have a
right use each. The expected values are written by hand.
-/

namespace Firth.DataLogicTest
open Firth.Interpreter Firth.Logic
open Firth.World (bytesLt)

/-- A record with two fields of one type, and a variant. -/
def types : Decls := [
  { name := "Point", cases := [{ name := "pack", fields := [("x", .int), ("y", .int)] }] },
  { name := "Shape", cases := [{ name := "dot", fields := [] },
      { name := "circle", fields := [("radius", .int)] },
      { name := "label", fields := [("text", .text), ("at", .named "Point")] }] }]

abbrev gamma : Gamma := standardGamma types
abbrev int (value : Int) : Value := .literal (.int value)
abbrev bool (value : Bool) : Value := .literal (.bool value)
abbrev point (x y : Int) : Literal := .node "Point" 0 [.int x, .int y]
abbrev prim (key : PrimKey) : Program := .cons (.prim key) .empty
def none_ : Dictionary := fun _ => none

/-- What `run` leaves, with its steps and cost. -/
def outcome (dictionary : Dictionary) (program : Program) (stack : Stack) (fuel : Nat)
    (decls : Decls := types) : Option (Stack × Nat × Nat) :=
  match run (standardGamma decls) dictionary defaultCosts fuel { stack, program } with
  | .terminal final steps cost => some (final.stack, steps, cost)
  | _ => none

/-- A `RunsWithin` fact is false if `run` leaves another stack or costs more. -/
theorem refute {decls : Decls} {dictionary : Dictionary} {program : Program}
    {before after : Stack} {steps cost : Nat}
    (h : RunsWithin (standardGamma decls) dictionary defaultCosts program before after steps cost)
    {result : Option (Stack × Nat × Nat)}
    (hRun : outcome dictionary program before steps decls = result) :
    ∃ s c, result = some (after, s, c) ∧ c ≤ cost := by
  obtain ⟨s, c, _, hc, h⟩ := run_of_runsWithin h (Nat.le_refl _)
  exact ⟨s, c, by rw [← hRun, outcome, h], hc⟩

/-! ## Declared types -/

-- The last field is on top of the stack.
example (x y : Int) : RunsWithin gamma none_ defaultCosts (prim (.node .make "Point" 0))
    [int y, int x] [.literal (point x y)] 1 1 := by
  data_chain

example : ¬ RunsWithin gamma none_ defaultCosts (prim (.node .make "Point" 0))
    [int 2, int 1] [.literal (point 2 1)] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([.literal (point 1 2)], 1, 1)) rfl
  simp at h

example (x y : Int) : RunsWithin gamma none_ defaultCosts (prim (.node (.get 1) "Point" 0))
    [.literal (point x y)] [int y] 1 1 := by
  data_chain

example : ¬ RunsWithin gamma none_ defaultCosts (prim (.node (.get 1) "Point" 0))
    [.literal (point 1 2)] [int 1] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([int 2], 1, 1)) rfl
  simp at h

example (x y z : Int) : RunsWithin gamma none_ defaultCosts (prim (.node (.put 0) "Point" 0))
    [int z, .literal (point x y)] [.literal (point z y)] 1 1 := by
  data_chain

example : ¬ RunsWithin gamma none_ defaultCosts (prim (.node (.put 0) "Point" 0))
    [int 9, .literal (point 1 2)] [.literal (point 1 9)] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([.literal (point 9 2)], 1, 1)) rfl
  simp at h

example (r : Int) : RunsWithin gamma none_ defaultCosts (prim (.caseOf "Shape"))
    [.literal (.node "Shape" 1 [.int r])] [int 1] 1 1 := by
  data_chain

-- The cases count from 0.
example : ¬ RunsWithin gamma none_ defaultCosts (prim (.caseOf "Shape"))
    [.literal (.node "Shape" 1 [.int 5])] [int 2] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([int 1], 1, 1)) rfl
  simp at h

-- A field of another case, and a value of another type, have no run at all.
example (after : Stack) : ¬ RunsWithin gamma none_ defaultCosts
    (prim (.node (.get 0) "Shape" 1)) [.literal (.node "Shape" 0 [])] after 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := none) rfl
  simp at h

example (after : Stack) : ¬ RunsWithin gamma none_ defaultCosts
    (prim (.node .make "Shape" 1)) [bool true] after 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := none) rfl
  simp at h

-- `eq` of two values of which only the type is known.
example (p q : Literal) (hp : p.dataType = .named "Point") (hq : q.dataType = .named "Point") :
    RunsWithin gamma none_ defaultCosts (prim (.eq (.named "Point")))
      [.literal q, .literal p] [bool (decide (p = q))] 1 1 := by
  data_chain

-- Both of its results: the values are equal only if every field is.
example : RunsWithin gamma none_ defaultCosts (prim (.eq (.named "Point")))
    [.literal (point 1 2), .literal (point 1 2)] [bool true] 1 1 := by
  data_chain
example : ¬ RunsWithin gamma none_ defaultCosts (prim (.eq (.named "Point")))
    [.literal (point 2 1), .literal (point 1 2)] [bool true] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([bool false], 1, 1)) rfl
  simp at h

-- A value of another type faults, so the rule asks for the type of both.
example (after : Stack) : ¬ RunsWithin gamma none_ defaultCosts (prim (.eq (.named "Point")))
    [.literal (.node "Shape" 0 []), .literal (point 1 2)] after 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := none) rfl
  simp at h

-- The sequence operations at a declared type.
example (p q : Literal) (hp : p.dataType = .named "Point") (rest : List Literal) :
    RunsWithin gamma none_ defaultCosts
      (.cons (.prim (.seq .push (.named "Point"))) <| .cons (.lit (.int 0)) <|
        prim (.seq .at (.named "Point")))
      [.literal p, .literal (.seq (.named "Point") (q :: rest))] [.literal q] 3 3 := by
  have h : (q :: rest ++ [p])[0]? = some q := rfl
  data_chain

-- With a place that is a number, `data_chain` computes the element there.
example (a b : List UInt8) (rest : List (List UInt8)) :
    RunsWithin gamma none_ defaultCosts (.cons (.lit (.int 1)) <| prim (.seq .at .text))
      [.literal (.seq .text ((a :: b :: rest).map .text))] [.literal (.text b)] 2 2 := by
  data_chain

-- `seq.at` counts from 0, and has no run at the length.
example : ¬ RunsWithin gamma none_ defaultCosts (prim (.seq .at (.named "Point")))
    [int 1, .literal (.seq (.named "Point") [point 1 2, point 3 4])] [.literal (point 1 2)] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([.literal (point 3 4)], 1, 1)) rfl
  simp at h
example (after : Stack) : ¬ RunsWithin gamma none_ defaultCosts (prim (.seq .at .int))
    [int 2, .literal (.intSeq [7, 8])] after 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := none) rfl
  simp at h

/-! ## Branches

`clamp` leaves the number, or 0 if it is outside 0 to 9. Its longest path costs
12: the condition 7, the two quotations and the `if` 3, and then a `drop` and a
literal. -/

def clamp : Program :=
  .cons .dup <| .cons (.lit (.int 0)) <| .cons (.prim (.cmp .ge)) <|
  .cons (.pick 1) <| .cons (.lit (.int 9)) <| .cons (.prim (.cmp .le)) <|
  .cons (.prim (.bool .and)) <|
  .cons (.quotation .empty) <| .cons (.quotation (.cons .drop <| .cons (.lit (.int 0)) .empty)) <|
  .cons .ifThenElse .empty

def clamped (value : Int) : Int := if 0 ≤ value ∧ value ≤ 9 then value else 0

example (value : Int) (below : Stack) : RunsWithin gamma none_ defaultCosts clamp
    (int value :: below) (int (clamped value) :: below) 12 12 := by
  data_chain <;> simp_all [clamped] <;> omega

-- One less than the longest path costs.
example : ¬ RunsWithin gamma none_ defaultCosts clamp [int 10] [int 0] 12 11 := by
  intro h; obtain ⟨_, _, h, hc⟩ := refute h (result := some ([int 0], 12, 12)) rfl
  simp at h; omega

-- The path where the condition fails cannot be passed over.
example : True := by
  fail_if_success
    have : ∀ value, RunsWithin gamma none_ defaultCosts clamp [int value] [int value] 12 12 := by
      intro value; data_chain
  trivial

example (a b : Bool) : RunsWithin gamma none_ defaultCosts
    (.cons (.prim (.bool .not)) <| prim (.bool .or)) [bool b, bool a] [bool (a || !b)] 2 2 := by
  data_chain

example : ¬ RunsWithin gamma none_ defaultCosts (prim (.bool .or))
    [bool true, bool false] [bool false] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([bool true], 1, 1)) rfl
  simp at h
example : ¬ RunsWithin gamma none_ defaultCosts (prim (.bool .and))
    [bool true, bool false] [bool true] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([bool false], 1, 1)) rfl
  simp at h
example : ¬ RunsWithin gamma none_ defaultCosts (prim (.bool .not))
    [bool true] [bool true] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([bool false], 1, 1)) rfl
  simp at h

/-- Whether the number is outside 0 to 9, as `or` and `not` of comparisons. -/
def outside : Program :=
  .cons .dup <| .cons (.lit (.int 0)) <| .cons (.prim (.cmp .lt)) <| .cons .swap <|
  .cons (.lit (.int 9)) <| .cons (.prim (.cmp .le)) <| .cons (.prim (.bool .not)) <|
  prim (.bool .or)

example (value : Int) : RunsWithin gamma none_ defaultCosts outside [int value]
    [bool (decide (value < 0 ∨ ¬ value ≤ 9))] 8 8 := by
  data_chain

-- 9 itself is inside.
example : ¬ RunsWithin gamma none_ defaultCosts outside [int 9] [bool true] 8 8 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([bool false], 8, 8)) rfl
  simp at h

/-! ## Texts and the outside world -/

example (bytes : List UInt8) (h : bytes[1]? = some 98) :
    RunsWithin gamma none_ defaultCosts
      (.cons (.lit (.int 0)) <| .cons (.lit (.int 1)) <| .cons (.prim (.int .add)) <|
        prim (.text .at))
      [.literal (.text bytes)] [int 98] 4 4 := by
  data_chain

example : ¬ RunsWithin gamma none_ defaultCosts (prim (.text .at))
    [int 1, .literal (.text [97, 98])] [int 97] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([int 98], 1, 1)) rfl
  simp at h

-- A range runs up to its end and not through it.
example (rest : List UInt8) :
    RunsWithin gamma none_ defaultCosts (prim (.text .slice))
      [int 2, int 1, .literal (.text (97 :: 98 :: 99 :: rest))] [.literal (.text [98])] 1 1 := by
  data_chain

example (bytes : List UInt8) : RunsWithin gamma none_ defaultCosts (prim (.text .toBytes))
    [.literal (.text bytes)] [.literal (.intSeq (bytes.map fun byte => (byte.toNat : Int)))]
    1 1 := by
  data_chain

example : RunsWithin gamma none_ defaultCosts (prim (.text .fromBytes))
    [.literal (.intSeq [97, 255])] [.literal (.text [97, 255])] 1 1 := by
  data_chain

section World
variable (world : Firth.World.State) (text name : List UInt8)

example : RunsWithin gamma none_ defaultCosts (prim (.io .readLine)) [.world world]
    [bool world.readLine.2.2, .literal (.text world.readLine.2.1), .world world.readLine.1]
    1 1 := by
  data_chain

example : RunsWithin gamma none_ defaultCosts (prim (.io .readAll)) [.world world]
    [.literal (.text world.readAll.2), .world world.readAll.1] 1 1 := by
  data_chain

example : RunsWithin gamma none_ defaultCosts
    (.cons (.prim (.io .writeOut)) <| .cons (.lit (.text [10])) <| prim (.io .writeErr))
    [.literal (.text text), .world world] [.world ((world.writeOut text).writeErr [10])] 3 3 := by
  data_chain

example (count : Int) (h : world.argCount = some count) :
    RunsWithin gamma none_ defaultCosts (prim (.io .argCount)) [.world world]
      [int count, .world world] 1 1 := by
  data_chain

example (index : Int) : RunsWithin gamma none_ defaultCosts (prim (.io .arg))
    [int index, .world world]
    [bool (world.arg index).2, .literal (.text (world.arg index).1), .world world] 1 1 := by
  data_chain

example : RunsWithin gamma none_ defaultCosts (prim (.io .readFile))
    [.literal (.text name), .world world]
    [bool (world.readFile name).2, .literal (.text (world.readFile name).1), .world world]
    1 1 := by
  data_chain

example : RunsWithin gamma none_ defaultCosts (prim (.io .writeFile))
    [.literal (.text text), .literal (.text name), .world world]
    [bool (world.writeFile name text).2, .world (world.writeFile name text).1] 1 1 := by
  data_chain

end World

/-! ## The order of texts -/

-- Beside each lemma, a statement like it that is false.
example (a : List UInt8) (h : bytesLt a a = true) : False := by simp [bytesLt_irrefl] at h
example : ¬ ∀ a b, bytesLt a b = false := fun h => by simpa [bytesLt] using h [97] [98]

example (a b c : List UInt8) (h₁ : bytesLt a b = true) (h₂ : bytesLt b c = true) :
    bytesLt a c = true := bytesLt_trans h₁ h₂
-- From a common lower bound nothing follows.
example : ¬ ∀ a b c, bytesLt a b = true → bytesLt a c = true → bytesLt b c = true :=
  fun h => by simpa [bytesLt] using h [97] [99] [98] rfl rfl

example (a b : List UInt8) (h : bytesLt a b = true) : bytesLt b a = false := bytesLt_asymm h
-- The converse fails for equal texts.
example : ¬ ∀ a b, bytesLt b a = false → bytesLt a b = true :=
  fun h => by simpa [bytesLt] using h [97] [97] rfl

example (a b : List UInt8) (h₁ : bytesLt a b = false) (h₂ : bytesLt b a = false) : a = b :=
  eq_of_not_bytesLt h₁ h₂
-- One direction is not enough.
example : ¬ ∀ a b, bytesLt a b = false → a = b :=
  fun h => by simpa using h [98] [97] rfl

#guard bytesLt [97, 98] [97, 99] && !bytesLt [97, 99] [97, 98]
-- A proper prefix comes first, and a longer text can come before a shorter one.
#guard bytesLt [97] [97, 0] && !bytesLt [97, 0] [97] && bytesLt [97, 98, 99] [98]
-- Bytes compare as numbers, so 200 is not a negative number.
#guard bytesLt [97] [200] && !bytesLt [200] [97]

/-! ## `fold`

The bodies in the rule are those the compiler makes of `fold` and `fold-from` in
`examples/programs/generic-seqs.firth`, here for instances over numbers and over
values of declared types. -/

section Exported
open Firth.Exports.Programs.GenericSeqs

example : «fold[Int,Seq(Bool)]».body =
    Fold.fold "fold-from..examples!programs!generic-seqs[Int,Seq(Bool)]" := rfl
example : dictionary "fold-from..examples!programs!generic-seqs[Int,Seq(Bool)]" = some
    { type := ReferenceRun.adapterWordType
      body := Fold.foldFrom .int "fold-from..examples!programs!generic-seqs[Int,Seq(Bool)]" } := rfl
example : «fold-from..examples!programs!generic-seqs[Int,Seq(Int)]».body =
    Fold.foldFrom .int "fold-from..examples!programs!generic-seqs[Int,Seq(Int)]" := rfl

-- Another element type, or a call of another instance, is another body.
example : «fold-from..examples!programs!generic-seqs[Int,Seq(Int)]».body ≠
    Fold.foldFrom .bool "fold-from..examples!programs!generic-seqs[Int,Seq(Int)]" := by
  simp [«fold-from..examples!programs!generic-seqs[Int,Seq(Int)]».body, Fold.foldFrom]
example : «fold-from..examples!programs!generic-seqs[Int,Seq(Int)]».body ≠
    Fold.foldFrom .int "fold-from..examples!programs!generic-seqs[Int,Seq(Bool)]" := by
  simp [«fold-from..examples!programs!generic-seqs[Int,Seq(Int)]».body, Fold.foldFrom, Fold.next]

end Exported

section Orders
open Firth.Exports.Programs

abbrev order : DataType := .named "Order"

example : Orders.«fold[@Order,Seq(Int)]».body =
    Fold.fold "fold-from..examples!programs!generic-seqs[@Order,Seq(Int)]" := rfl
example : Orders.dictionary "fold-from..examples!programs!generic-seqs[@Order,Seq(Int)]" = some
    { type := ReferenceRun.adapterWordType
      body := Fold.foldFrom order "fold-from..examples!programs!generic-seqs[@Order,Seq(Int)]" } := rfl
example : Orders.dictionary "fold-from..examples!programs!generic-seqs[@Line,@Option(@Line)]" = some
    { type := ReferenceRun.adapterWordType
      body := Fold.foldFrom (.named "Line") "fold-from..examples!programs!generic-seqs[@Line,@Option(@Line)]" } := rfl

-- The callback `has-line` makes: `eq` at `Line`, composed onto the line looked for.
example (line item : Literal) (hLine : line.dataType = .named "Line")
    (hItem : item.dataType = .named "Line") :
    Callback Orders.gamma Orders.dictionary
      (.cons (.push (.literal line)) <| prim (.eq (.named "Line")))
      [.literal item] [bool (decide (item = line))] 2 1 := by
  intro below; data_chain

/-! `map` over orders is a caller of `fold` whose callback comes from `compose` and
allocates. For any `f` with a bound, so has the exported word. -/

/-- What the callback `map` makes does to the sequence it builds. -/
def pushItem (f : Literal → Int) : Value → Literal → Value
  | .literal (.seq .int done), item => .literal (.seq .int (done ++ [.int (f item)]))
  | done, _ => done

theorem foldl_pushItem (f : Literal → Int) (items done : List Literal) :
    items.foldl (pushItem f) (.literal (.seq .int done)) =
      .literal (.seq .int (done ++ items.map fun item => .int (f item))) := by
  induction items generalizing done with
  | nil => simp
  | cons item items ih => simp [pushItem, ih]

theorem map_orders {program : Program} {usage : Usage} {f : Literal → Int} {steps cost : Nat}
    {orders : List Literal} (hLength : InInt64 orders.length)
    (hf : ∀ item ∈ orders, Callback Orders.gamma Orders.dictionary program [.literal item]
      [int (f item)] steps cost) (below : Stack) :
    RunsWithin Orders.gamma Orders.dictionary defaultCosts Orders.«map[@Order,Int]».body
      (.quotation program usage :: .literal (.seq order orders) :: below)
      (.literal (.seq .int (orders.map fun item => .int (f item))) :: below)
      (24 + (40 + steps) * orders.length) (24 + (35 + cost) * orders.length) := by
  -- `usage` stays general: it is the composed quotation's.
  have fold := fun composed => (fold_rule (decls := Orders.types)
    (dictionary := Orders.dictionary) (from_ := "fold-from..examples!programs!generic-seqs[@Order,Seq(Int)]")
    (usage := composed) (element := order) rfl rfl hLength
    (fun _ acc => ∃ done, acc = .literal (.seq .int done)) (pushItem f)
    (f := .cons (.push (.quotation program usage)) <| .cons (.roll 2) <|
      .cons (.quotation (.cons .call .empty)) <| .cons .dip <| .cons .swap <|
      prim (.seq .push .int))
    (steps := steps + 8) (cost := cost + 6) (start := .literal (.seq .int [])) ⟨[], rfl⟩ (by
      rintro i item acc hItem ⟨done, rfl⟩
      refine ⟨fun below => ?_, _, rfl⟩
      have h := hf item (List.mem_of_getElem? hItem)
      data_chain [h _])).1 below
  simp only [foldl_pushItem, List.nil_append] at fold
  have s : 32 + (steps + 8) = 40 + steps := by omega
  have c : 29 + (cost + 6) = 35 + cost := by omega
  rw [s, c] at fold
  data_chain [(fold _).word (name := "fold[@Order,Seq(Int)]") rfl]

/-- An order with no lines. -/
abbrev orderOf (id : Int) : Literal := .node "Order" 0 [.int id, .bool false, .seq (.named "Line") []]

/-- The orders' numbers, by the program `Order.id`. -/
def orderIds (orders : List Literal) : Stack :=
  [.quotation (prim (.node (.get 0) "Order" 0)) .many, .literal (.seq order orders)]

-- Three orders at exactly the bound, with a callback of one step at cost 1:
-- 24 + 41 · 3 steps and 24 + 36 · 3 cost.
#guard outcome Orders.dictionary Orders.«map[@Order,Int]».body
  (orderIds [orderOf 7, orderOf 5, orderOf 6]) 1000 Orders.types ==
    some ([.literal (.intSeq [7, 5, 6])], 147, 132)

example : RunsWithin Orders.gamma Orders.dictionary defaultCosts Orders.«map[@Order,Int]».body
    (orderIds [orderOf 7, orderOf 5, orderOf 6]) [.literal (.intSeq [7, 5, 6])] 147 132 :=
  map_orders (f := fun | .node _ _ (.int id :: _) => id | _ => 0) (steps := 1) (cost := 1)
    (by simp [InInt64]) (by
      intro item hItem below
      simp only [List.mem_cons, List.not_mem_nil, or_false] at hItem
      rcases hItem with rfl | rfl | rfl <;> data_chain) []

-- The results in another order, and a cost one too low.
example : ¬ RunsWithin Orders.gamma Orders.dictionary defaultCosts
    Orders.«map[@Order,Int]».body (orderIds [orderOf 7, orderOf 5, orderOf 6])
    [.literal (.intSeq [6, 5, 7])] 147 132 := by
  intro h
  obtain ⟨_, _, h, _⟩ := refute h (result := some ([.literal (.intSeq [7, 5, 6])], 147, 132)) rfl
  simp [Literal.intSeq] at h
example : ¬ RunsWithin Orders.gamma Orders.dictionary defaultCosts
    Orders.«map[@Order,Int]».body (orderIds [orderOf 7, orderOf 5, orderOf 6])
    [.literal (.intSeq [7, 5, 6])] 147 131 := by
  intro h
  obtain ⟨_, _, h, hc⟩ := refute h (result := some ([.literal (.intSeq [7, 5, 6])], 147, 132)) rfl
  simp at h; omega

end Orders

def sumDictionary : Dictionary
  | "fold" => some { type := ReferenceRun.adapterWordType, body := Fold.fold "from" }
  | "from" => some { type := ReferenceRun.adapterWordType, body := Fold.foldFrom .int "from" }
  | _ => none

/-- `acc x -- acc - x`, whose result depends on the order of its arguments. -/
def minus : Program := prim (.int .sub)

def lessItem : Value → Literal → Value
  | .literal (.int acc), .int item => int (acc - item)
  | acc, _ => acc

/-- Folding `-` over up to 1,000 numbers of at most 1,000 stays inside i64. -/
theorem fold_minus (items : List Int) (hLength : items.length ≤ 1000)
    (hItems : ∀ i ∈ items, 0 ≤ i ∧ i ≤ 1000) (below : Stack) :
    RunsWithin gamma sumDictionary defaultCosts (Fold.fold "from")
      (.quotation minus .many :: int 0 :: .literal (.intSeq items) :: below)
      ((items.map Literal.int).foldl lessItem (int 0) :: below)
      (17 + 33 * items.length) (17 + 30 * items.length) := by
  have := fold_rule (decls := types) (dictionary := sumDictionary)
    (from_ := "from") (usage := .many) (f := minus)
    (items := items.map Literal.int) (element := .int) rfl rfl
    (by simp only [InInt64, List.length_map]; omega)
    (fun i acc => ∃ total, acc = int total ∧ -(1000 * (i : Int)) ≤ total ∧ total ≤ 0) lessItem
    (start := int 0) (steps := 1) (cost := 1) ⟨0, rfl, by omega, by omega⟩ (by
      rintro i item acc hItem ⟨total, rfl, hTotal⟩
      have hi : i < items.length := by
        simpa using (List.getElem?_eq_some_iff.mp hItem).1
      obtain ⟨value, hValue, rfl⟩ : ∃ value, items[i]? = some value ∧ .int value = item := by
        simpa using hItem
      have := hItems value (List.mem_of_getElem? hValue)
      refine ⟨fun below => ?_, _, rfl, by omega, by omega⟩
      have : InInt64 (total - value) := by simp only [InInt64]; omega
      data_chain)
  simpa using this.1 below

-- 0 - 1 - 2 - 3, at the cost the bound gives: 17 + 3 · 30.
#guard outcome sumDictionary (Fold.fold "from")
  [.quotation minus .many, int 0, .literal (.intSeq [1, 2, 3])] 1000 == some ([int (-6)], 116, 107)

-- A wrong result is false, and so is a cost one too low.
example : ¬ RunsWithin gamma sumDictionary defaultCosts (Fold.fold "from")
    [.quotation minus .many, int 0, .literal (.intSeq [1, 2, 3])] [int 6] 116 107 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([int (-6)], 116, 107)) rfl
  simp at h

example : ¬ RunsWithin gamma sumDictionary defaultCosts (Fold.fold "from")
    [.quotation minus .many, int 0, .literal (.intSeq [1, 2, 3])] [int (-6)] 116 106 := by
  intro h; obtain ⟨_, _, h, hc⟩ := refute h (result := some ([int (-6)], 116, 107)) rfl
  simp at h; omega

/-- `fold-from` that forgets to move on: the planted bug a word's body is
compared with the rule's for. -/
def stuckNext : Program :=
  match Fold.next .int "from" with
  | .cons a (.cons b (.cons _ rest)) => .cons a (.cons b (.cons (.lit (.int 0)) rest))
  | other => other

def stuckFrom : Program :=
  match Fold.foldFrom .int "from" with
  | .cons a (.cons b (.cons c (.cons d (.cons _ rest)))) =>
      .cons a (.cons b (.cons c (.cons d (.cons (.quotation stuckNext) rest))))
  | other => other

def stuckDictionary : Dictionary
  | "from" => some { type := ReferenceRun.adapterWordType, body := stuckFrom }
  | name => sumDictionary name

-- The rule's premise does not hold of it, and it does not terminate.
example : stuckDictionary "from" ≠
    some { type := ReferenceRun.adapterWordType, body := Fold.foldFrom .int "from" } := by
  simp [stuckDictionary, stuckFrom, stuckNext, Fold.foldFrom, Fold.next]
#guard outcome stuckDictionary (Fold.fold "from")
  [.quotation minus .many, int 0, .literal (.intSeq [1, 2, 3])] 1000 == none

/-! ## A program with more types -/

/-- `types` with a type before them and one after, as in a program that imports. -/
def moreTypes : Decls :=
  { name := "Line", cases := [{ name := "pack", fields := [("from", .named "Point")] }] } ::
    types ++ [{ name := "Empty", cases := [{ name := "empty", fields := [] }] }]

/-- `types` with another `Point`: one name, and other fields. -/
def otherTypes : Decls := types.map fun decl =>
  if decl.name = "Point" then
    { decl with cases := [{ name := "pack", fields := [("x", .int), ("y", .bool)] }] }
  else decl

theorem more_types : DeclsExtend moreTypes types := .of_all (by decide)

/-- A word from two numbers to a point. -/
def pointContract : WordContract where
  Args := Int × Int
  pre _ := True
  input a := [int a.2, int a.1]
  output a := [.literal (point a.1 a.2)]
  steps _ := 1
  cost _ := 1
  witness := ⟨(0, 0), trivial⟩

theorem point_contract :
    pointContract.Holds gamma none_ defaultCosts (prim (.node .make "Point" 0)) := by
  intro a below _
  simp only [pointContract, List.cons_append, List.nil_append]
  data_chain

-- It holds in the larger program, under any words of its own.
example : pointContract.Holds (standardGamma moreTypes) sumDictionary defaultCosts
    (prim (.node .make "Point" 0)) :=
  point_contract.imported more_types (by intro name entry h; cases h)

-- Another type under the same name is no extension, and the word faults there.
example : ¬ DeclsExtend otherTypes types := fun h => by
  have := h "Point" _ rfl
  revert this; decide

example : ¬ pointContract.Holds (standardGamma otherTypes) none_ defaultCosts
    (prim (.node .make "Point" 0)) := fun h => by
  obtain ⟨_, _, h, _⟩ := refute (h (1, 2) [] trivial) (result := none) rfl
  cases h

end Firth.DataLogicTest
