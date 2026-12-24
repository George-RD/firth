import proofs.Stdlib.Map

/-!
Checks beside `Map.lean`. The exported words run on known maps, with the expected
values written by hand, and the costs are compared with the proved bounds. A version
of the words with a planted fault, `map.balance` that only joins, does not meet the
premise of the rules, and leaves a tree that is not a map.
-/

namespace Firth.Proofs.Stdlib.MapCheck
open Firth.Interpreter Firth.Logic Firth.Logic.Map Firth.MapModel
open Firth.Exports.Stdlib.Map Firth.Proofs.Stdlib.Map

private def outcome (dictionary : Dictionary) (program : Program) (stack : List Literal) :
    Option (Literal × Nat × Nat) :=
  match run gamma dictionary defaultCosts 100000 { stack := stack.map .literal, program } with
  | .terminal ⟨[.literal value], _⟩ steps cost => some (value, steps, cost)
  | _ => none

private def key (n : Nat) : Literal := .text [UInt8.ofNat n]
private def empty : Literal := .node "Map(Text,Int)" 0 []

/-- The map from `1` to `n`, put in that order, with each key's square. -/
private def squares (dictionary : Dictionary) (n : Nat) : Option Literal :=
  (List.range n).foldl (init := some empty) fun map i => do
    let map ← map
    let (after, _, _) ← outcome dictionary «map.put[Int]».body
      [.int ((i + 1 : Nat) * (i + 1 : Nat)), key (i + 1), map]
    pure after

private def find (map : Option Literal) (n : Nat) : Option Literal := do
  let (found, _, _) ← outcome dictionary «map.get[Int]».body [key n, ← map]
  pure found

/-- A node, written out. -/
private def node (left : Literal) (k : Nat) (v : Int) (right : Literal) (height : Int) : Literal :=
  .node "Map(Text,Int)" 1
    [.node "map.Node..std!!map(Text,Int)" 0 [left, key k, .int v, right, .int height]]

-- Three keys in order turn once: 2 is on top.
#guard squares dictionary 3 ==
  some (node (node empty 1 1 empty 1) 2 4 (node empty 3 9 empty 1) 2)
-- Another value under a key takes the place of the first.
#guard (squares dictionary 3).bind (fun map =>
    (outcome dictionary «map.put[Int]».body [.int 7, key 3, map]).map (·.1)) ==
  some (node (node empty 1 1 empty 1) 2 4 (node empty 3 7 empty 1) 2)
#guard find (squares dictionary 20) 13 == some (.node "Option(Int)" 0 [.int 169])
#guard find (squares dictionary 20) 21 == some (.node "Option(Int)" 1 [])

/-- The height a map says it has. -/
private def height : Literal → Option Int
  | .node _ 0 [] => some 0
  | .node _ _ [.node _ _ [_, _, _, _, .int h]] => some h
  | _ => none

-- 100 keys in order make a map 7 high: a key is found in 7 steps and not in 100.
#guard (squares dictionary 100).bind height == some 7

/-- The measured cost of finding the last of `n` keys, and the proved bound. -/
private def costs (n : Nat) : Option (Nat × Nat) := do
  let (_, _, cost) ← outcome dictionary «map.get[Int]».body [key n, ← squares dictionary n]
  pure (cost, 67 + 102 * (n + 1).log2)
#guard costs 1 == some (55, 169)
#guard [2, 3, 10, 100].all fun n => (costs n).any fun (cost, bound) => cost ≤ bound

/-! ## A planted fault -/

/-- `map.balance` that does not turn. -/
private def unbalanced : Dictionary := fun name =>
  if name = names.balance then dictionary names.join else dictionary name

example : ¬ Words unbalanced names := fun h => by
  obtain ⟨_, h⟩ := h.balance
  have h : some «map.join..std!!map[Text,Int]».body = some (Body.balance names) :=
    congrArg (·.map (·.body)) h
  simp [«map.join..std!!map[Text,Int]».body, Body.balance] at h

-- Its three keys lie in one line, which no balanced tree does.
#guard squares unbalanced 3 ==
  some (node empty 1 1 (node empty 2 4 (node empty 3 9 empty 1) 2) 3)
#guard (squares unbalanced 100).bind height == some 100

end Firth.Proofs.Stdlib.MapCheck
