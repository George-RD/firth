import proofs.Stdlib.Text

/-!
Checks beside `Text.lean`. The exported words run on known texts, with the expected
parts written by hand, and the costs are compared with the proved bounds. Versions of
the words with a planted fault do not meet the contracts, and `Lines` and `Words`
refuse parts that are nearly right.
-/

namespace Firth.Proofs.Stdlib.TextCheck
open Firth.Interpreter Firth.Logic
open Firth.Exports.Stdlib.Text Firth.Proofs.Stdlib.Text

private def outcome (dictionary : Dictionary) (program : Program) (t : Bytes) :
    Option (List Literal × Nat × Nat) :=
  match run gamma dictionary defaultCosts 100000 { stack := [text t], program } with
  | .terminal ⟨[.literal (.seq .text parts)], _⟩ steps cost => some (parts, steps, cost)
  | _ => none

private def parts (program : Program) (t : String) : Option (List Literal) :=
  (outcome dictionary program t.toUTF8.toList).map (·.1)

private def are (texts : List String) : Option (List Literal) :=
  some (texts.map fun t => .text t.toUTF8.toList)

#guard parts «text.lines».body "" == are []
#guard parts «text.lines».body "\n" == are [""]
#guard parts «text.lines».body "one\n\ntwo" == are ["one", "", "two"]
#guard parts «text.lines».body "one\ntwo\n" == are ["one", "two"]
#guard parts «text.lines».body "\r\n\n" == are ["\r", ""]
#guard parts «text.words».body "" == are []
#guard parts «text.words».body " \t\r\n" == are []
#guard parts «text.words».body "  one\ttwo\r\n" == are ["one", "two"]
#guard parts «text.words».body "é b" == are ["é", "b"]

/-! ## The bounds -/

/-- The measured steps and cost, and whether both are within the bounds. -/
private def within (contract : WordContract) (h : contract.Args = Bytes) (program : Program)
    (t : Bytes) : Option (Nat × Nat × Bool) := do
  let (_, steps, cost) ← outcome dictionary program t
  pure (steps, cost, steps ≤ contract.steps (h ▸ t) ∧ cost ≤ contract.cost (h ▸ t))

private def many (n : Nat) (t : String) : Bytes := (List.replicate n t.toUTF8.toList).flatten

-- Nine empty lines and a line of one letter, which cost the most of the texts of ten bytes
-- made of newlines and that letter. The bound on the cost is 143 + 62 * 10.
#guard within linesContract rfl «text.lines».body (many 9 "\n" ++ [97]) == some (700, 658, true)
-- Ten words of one letter. The bound on the cost is 79 + 180 * 20.
#guard within wordsContract rfl «text.words».body (many 10 "a ") == some (2429, 2308, true)
#guard ["", "a", "\n", " ", "a\n", "a b", "ab  \n"].all fun t => [0, 1, 7, 50].all fun n =>
  (within linesContract rfl «text.lines».body (many n t)).any (·.2.2) &&
    (within wordsContract rfl «text.words».body (many n t)).any (·.2.2)

/-! ## Planted faults -/

/-- What a contract says of a run, against what the run does. -/
private theorem refute {contract : WordContract} {dictionary : Dictionary} {program : Program}
    (h : contract.Holds gamma dictionary defaultCosts program) (a : contract.Args)
    (ha : contract.pre a) :
    ∃ steps cost, run gamma dictionary defaultCosts (contract.steps a)
      { stack := contract.input a, program } =
        .terminal ⟨contract.output a, .empty⟩ steps cost := by
  have := h a [] ha
  simp only [List.append_nil] at this
  obtain ⟨s, c, _, _, h⟩ := run_of_runsWithin this (Nat.le_refl _)
  exact ⟨s, c, h⟩

/-- A `bytes.space?` that takes no newline. -/
private def noNewline : Dictionary := fun name =>
  if name = "bytes.space?" then dictionary "bytes.blank?" else dictionary name

#guard outcome noNewline «text.words».body [97, 10, 98] |>.any (·.1 == [.text [97, 10, 98]])
example : ¬ wordsContract.Holds gamma noNewline defaultCosts «text.words».body := fun h => by
  obtain ⟨_, _, h⟩ := refute h [10] (show 1 < 2 ^ 63 by decide)
  exact absurd h (by intro h; cases h)

/-- A `text.ends-with?` that is always false, so that a last newline begins a line. -/
private def noEnd : Dictionary := fun name =>
  if name = "text.ends-with?" then
    (dictionary name).map ({ · with
      body := .cons .drop <| .cons .drop <| .cons (.lit (.bool false)) .empty })
  else dictionary name

#guard outcome noEnd «text.lines».body [97, 10] |>.any (·.1 == [.text [97], .text []])
example : ¬ linesContract.Holds gamma noEnd defaultCosts «text.lines».body := fun h => by
  obtain ⟨_, _, h⟩ := refute h [10] (show 1 < 2 ^ 63 by decide)
  exact absurd h (by intro h; cases h)

-- One line too many, a line with a newline in it, and a line left out.
example : ¬ Lines [97, 10] [[97], []] := fun h => absurd h.all (by decide)
example : ¬ Lines [97, 10, 98] [[97, 10, 98]] := fun h =>
  absurd (h.whole [97, 10, 98] (by simp)) (by decide)
example : ¬ Lines [97, 10, 98] [[97]] := fun h => absurd h.all (by decide)
-- A word cut in two, and a word left out.
example : ¬ Words [97, 98] [[97], [98]] := by
  rintro ⟨gap, rest, h, hGap, -, -, hRest, -⟩
  cases gap with
  | nil =>
    simp only [List.nil_append, List.cons_append, List.cons.injEq, true_and] at h
    subst h
    exact absurd (hRest 98 rfl) (by decide)
  | cons b gap =>
    simp only [List.cons_append, List.cons.injEq] at h
    exact absurd (hGap b (by simp)) (by rw [← h.1]; decide)
example : ¬ Words [97] [] := fun h => absurd (h 97 (by simp)) (by decide)

/-! ## Tests with arithmetic

`place_where_rule` asks a test only about the bytes from the start to the first that it holds
of. `Tests` is for one that answers for every byte, as `[ 1 prim + 256 prim mod 0 prim = ]`
does, which holds of the byte 255 alone. -/

example (dictionary : Dictionary) :
    Tests [] dictionary (.cons (.lit (.int 1)) <| .cons (.prim (.int .add)) <|
        .cons (.lit (.int 256)) <| .cons (.prim (.int .mod)) <| .cons (.lit (.int 0)) <|
        .cons (.prim (.eq .int)) .empty) (· == 255) 6 6 := by
  intro b below
  have small := b.toNat_lt
  have same : (b == 255) = decide (((b.toNat : Int) + 1) % 256 = 0) := by
    rw [Bool.eq_iff_iff]
    simp only [beq_iff_eq, decide_eq_true_eq, ← UInt8.toNat_inj]
    show b.toNat = 255 ↔ _
    omega
  simp only [List.cons_append, List.nil_append, same]
  data_chain

/-- `[ locals { b } { 100 b prim div 10 prim > } ]`, which faults on the byte 0, finds the
byte 5 before it comes to the 0. -/
private def overTen : Program :=
  .cons (.lit (.int 100)) <| .cons .swap <| .cons (.prim (.int .div)) <|
  .cons (.lit (.int 10)) <| .cons (.prim (.cmp .gt)) .empty

private def overTenPlace (t : Bytes) : Option Int :=
  let stack := [.quotation overTen .many, int 0, text t]
  match run gamma dictionary defaultCosts 1000 { stack, program := «text.place-where».body } with
  | .terminal ⟨[.literal (.int at_)], _⟩ _ _ => some at_
  | _ => none

#guard overTenPlace [50, 5, 0] == some 1
#guard overTenPlace [50, 0, 5] == none

example (dictionary : Dictionary) :
    TestsFrom [] dictionary overTen (fun b => decide (100 / (b.toNat : Int) > 10))
      [50, 5, 0] 0 5 5 := by
  intro k b _ hk hb below
  have : place (fun b => decide (100 / (b.toNat : Int) > 10)) [50, 5, 0] 0 = 1 := by decide
  rw [this] at hk
  match k, hk with
  | 0, _ | 1, _ =>
    cases hb
    simp only [overTen, List.cons_append, List.nil_append, show UInt8.toNat 50 = 50 from rfl,
      show UInt8.toNat 5 = 5 from rfl]
    data_chain

end Firth.Proofs.Stdlib.TextCheck
