import proofs.Stdlib.Decimal

/-!
Checks beside `Decimal.lean`. The exported words run on known numbers and texts, with the
expected values written by hand, and the costs are compared with the proved bounds.
Versions of the words with a planted fault leave what `Shows` and `Answers` refuse, or
leave nothing.
-/

namespace Firth.Proofs.Stdlib.DecimalCheck
open Firth.Interpreter Firth.Logic
open Firth.Exports.Stdlib.Decimal Firth.Proofs.Stdlib.Decimal
open Firth.Proofs.Stdlib.Text (Bytes int text)

private def outcome (dictionary : Dictionary) (program : Program) (input : Value) :
    Option (Literal × Nat × Nat) :=
  match run gamma dictionary defaultCosts 100000 { stack := [input], program } with
  | .terminal ⟨[.literal left], _⟩ steps cost => some (left, steps, cost)
  | _ => none

private def bytes (t : String) : Bytes := t.toUTF8.toList

private def shown (n : Int) : Option Literal :=
  (outcome dictionary «decimal.show».body (int n)).map (·.1)

#guard shown 0 == some (.text (bytes "0"))
#guard shown 7 == some (.text (bytes "7"))
#guard shown (-10) == some (.text (bytes "-10"))
#guard shown 1090 == some (.text (bytes "1090"))
#guard shown (2 ^ 63 - 1) == some (.text (bytes "9223372036854775807"))
#guard shown (-2 ^ 63) == some (.text (bytes "-9223372036854775808"))

private def parsed (t : String) : Option Literal :=
  (outcome dictionary «decimal.parse».body (text (bytes t))).map (·.1)

private def ok (n : Int) : Option Literal := some (.node "Result(Int,@DecimalError)" 0 [.int n])
private def malformed : Option Literal :=
  some (.node "Result(Int,@DecimalError)" 1 [.node "DecimalError" 0 []])
private def tooLarge : Option Literal :=
  some (.node "Result(Int,@DecimalError)" 1 [.node "DecimalError" 1 []])

#guard ["", "-", "+1", " 1", "1 ", "--1", "1-", "0x1", "1.0", "a"].all (parsed · == malformed)
#guard parsed "0" == ok 0
#guard parsed "-0" == ok 0
#guard parsed "0042" == ok 42
#guard parsed "-17" == ok (-17)
#guard parsed "9223372036854775807" == ok (2 ^ 63 - 1)
#guard parsed "9223372036854775808" == tooLarge
#guard parsed "-9223372036854775808" == ok (-2 ^ 63)
#guard parsed "-9223372036854775809" == tooLarge
#guard parsed "99999999999999999999999999" == tooLarge
#guard parsed "9999999999999999999999999x" == malformed

/-! ## The bounds -/

/-- The measured cost of showing `n`, and the proved bound. -/
private def showCosts (n : Int) : Option (Nat × Nat) :=
  (outcome dictionary «decimal.show».body (int n)).map fun (_, _, cost) =>
    (cost, showContract.cost n)

private def parseCosts (t : String) : Option (Nat × Nat) :=
  (outcome dictionary «decimal.parse».body (text (bytes t))).map fun (_, _, cost) =>
    (cost, parseContract.cost (bytes t))

#guard [0, 9, -9, 10, 12345, -12345, 2 ^ 63 - 1, -2 ^ 63].all fun n =>
  (showCosts n).any fun (cost, bound) => cost ≤ bound
#guard ["", "-", "x", "7", "-7", "123456789x", "9223372036854775807", "9223372036854775808",
    "-9223372036854775808"].all fun t => (parseCosts t).any fun (cost, bound) => cost ≤ bound

/-! ## Planted faults -/

/-- `decimal.room?` that always says there is room, so that a large number faults. -/
private def alwaysRoom : Dictionary := fun name =>
  if name = "decimal.room?..std!!decimal" then
    (dictionary name).map ({ · with
      body := .cons .drop <| .cons .drop <| .cons (.lit (.bool true)) .empty })
  else dictionary name

#guard (outcome alwaysRoom «decimal.parse».body (text (bytes "9223372036854775809"))).isNone
#guard (outcome alwaysRoom «decimal.parse».body (text (bytes "12"))).any (some ·.1 == ok 12)

/-- `decimal.digit` that writes 0 for every digit. -/
private def zeros : Dictionary := fun name =>
  if name = "decimal.digit..std!!decimal" then
    (dictionary name).map ({ · with
      body := .cons .drop <| .cons (.lit (.text [48])) .empty })
  else dictionary name

#guard (outcome zeros «decimal.show».body (int 7)).any (·.1 == .text [48])
example : ¬ Shows 7 [48] := by rintro ⟨ds, h, -, h', -⟩; cases h; exact absurd h' (by decide)

/-- `decimal.digits-to-end?` that always says yes. -/
private def anyDigits : Dictionary := fun name =>
  if name = "decimal.digits-to-end?..std!!decimal" then
    (dictionary name).map ({ · with
      body := .cons .drop <| .cons .drop <| .cons (.lit (.bool true)) .empty })
  else dictionary name

#guard (outcome anyDigits «decimal.parse».body (text [55, 97])).any (some ·.1 == ok 119)
example : ¬ Answers [55, 97] (.ok 119) := by
  rintro ⟨⟨ds, hd, ⟨h, -⟩ | ⟨h, -⟩⟩, -⟩
  · subst h; exact absurd (hd.2 97 (by simp)).2 (by decide)
  · cases h

/-- `decimal.room?` that always says there is none. -/
private def noRoom : Dictionary := fun name =>
  if name = "decimal.room?..std!!decimal" then
    (dictionary name).map ({ · with
      body := .cons .drop <| .cons .drop <| .cons (.lit (.bool false)) .empty })
  else dictionary name

#guard (outcome noRoom «decimal.parse».body (text (bytes "7"))).any (some ·.1 == tooLarge)
example : ¬ Answers [55] .tooLarge := by
  rintro ⟨n, hn, large⟩
  exact large (writes_unique hn (n := 7) ⟨[55], ⟨by decide, by decide⟩, .inl ⟨rfl, rfl⟩⟩ ▸
    by decide)

-- A zero too many, a sign left out, and another number.
example : ¬ Shows 7 [48, 55] := by
  rintro ⟨ds, h, -, -, least⟩
  cases h
  exact absurd (least rfl) (by decide)
example : ¬ Shows (-7) [55] := by rintro ⟨ds, h, -⟩; cases h
example : ¬ Shows 7 [56] := by rintro ⟨ds, h, -, h', -⟩; cases h; exact absurd h' (by decide)

-- `-7` is a number, and is not 7. `7a` is none.
example : ¬ Answers [45, 55] .malformed := fun h =>
  h ⟨-7, [55], ⟨by decide, by decide⟩, .inr ⟨rfl, rfl⟩⟩
example : ¬ Answers [45, 55] (.ok 7) := by
  rintro ⟨⟨ds, hd, ⟨h, -⟩ | ⟨h, h'⟩⟩, -⟩
  · subst h; exact absurd (hd.2 45 (by simp)).1 (by decide)
  · cases h; exact absurd h' (by decide)
example : ¬ Answers [55, 97] (.ok 7) := by
  rintro ⟨⟨ds, hd, ⟨h, -⟩ | ⟨h, -⟩⟩, -⟩
  · subst h; exact absurd (hd.2 97 (by simp)).2 (by decide)
  · cases h

end Firth.Proofs.Stdlib.DecimalCheck
