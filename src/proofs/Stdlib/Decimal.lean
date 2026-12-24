import proofs.Stdlib.Text
import exports.Stdlib.Decimal

/-!
# `decimal.show` and `decimal.parse` of `stdlib/decimal.firth`

What a decimal text is, and what number it writes, is said here without the program
(`Digits`, `number`, `Shows`, `Writes`, `Answers`); `showOf` and `parseOf` compute the
answers. `decimal.show` leaves the one text of a number that has no needless zero
(`shows_unique`), and `decimal.parse` reads every text that writes an `Int`, says which
texts write no number, and refuses a number that no `Int` can hold.
-/

namespace Firth.Proofs.Stdlib.Decimal
open Firth.Interpreter Firth.Logic
open Firth.Compiler.ContractTarget
open Firth.Exports.Stdlib.Decimal
open Firth.Proofs.Stdlib.Text (Bytes int text bool Tests place place_le place_where_rule)

/-! ## Decimal text -/

/-- One digit or more. -/
def Digits (ds : Bytes) : Prop := ds ≠ [] ∧ ∀ b ∈ ds, 48 ≤ b ∧ b ≤ 57

/-- The number that digits write: each counts ten times what the next does. -/
def number (ds : Bytes) : Nat := ds.foldl (fun value b => 10 * value + (b.toNat - 48)) 0

/-- `t` writes `n` with no zero that could be left out, and `-` before a negative one. -/
def Shows (n : Int) (t : Bytes) : Prop :=
  ∃ ds, t = (if n < 0 then 45 :: ds else ds) ∧ Digits ds ∧ number ds = n.natAbs ∧
    (ds.head? = some 48 → ds = [48])

/-- The digits of a number, without a needless zero. -/
def digits (m : Nat) : Bytes :=
  (if m < 10 then [] else digits (m / 10)) ++ [UInt8.ofNat (48 + m % 10)]
termination_by m
decreasing_by omega

theorem digit_toNat (m : Nat) : (UInt8.ofNat (48 + m % 10)).toNat = 48 + m % 10 := by
  rw [UInt8.toNat_ofNat']; omega

theorem digits_digits (m : Nat) : Digits (digits m) := by
  induction m using Nat.strongRecOn with
  | _ m ih =>
  rw [digits]
  refine ⟨by simp, fun b hb => ?_⟩
  rcases List.mem_append.mp hb with hb | hb
  · split at hb
    · cases hb
    · exact (ih _ (by omega)).2 b hb
  · rw [List.mem_singleton] at hb
    subst hb
    rw [UInt8.le_iff_toNat_le, UInt8.le_iff_toNat_le, digit_toNat]
    exact ⟨show 48 ≤ _ by omega, show _ ≤ 57 by omega⟩

theorem number_digits (m : Nat) : number (digits m) = m := by
  induction m using Nat.strongRecOn with
  | _ m ih =>
  rw [digits, number, List.foldl_append, ← number]
  simp only [List.foldl_cons, List.foldl_nil, digit_toNat]
  split
  · simp only [number, List.foldl_nil]; omega
  · rw [ih _ (by omega)]; omega

theorem head_digits (m : Nat) (h : (digits m).head? = some 48) : digits m = [48] := by
  induction m using Nat.strongRecOn with
  | _ m ih =>
  rw [digits] at h ⊢
  split
  · rename_i small
    simp only [small, if_true, List.nil_append, List.head?_cons, Option.some.injEq] at h ⊢
    rw [h]
  · rename_i large
    exfalso
    simp only [large, if_false] at h
    rw [List.head?_append, Option.or_of_isSome (by simp [(digits_digits (m / 10)).1])] at h
    have := ih _ (by omega) h
    have := congrArg number this
    rw [number_digits] at this
    simp [number] at this
    omega

/-- The text of a number. -/
def showOf (n : Int) : Bytes := if n < 0 then 45 :: digits n.natAbs else digits n.natAbs

theorem shows_showOf (n : Int) : Shows n (showOf n) :=
  ⟨digits n.natAbs, rfl, digits_digits _, number_digits _, head_digits _⟩

/-- Digits with no needless zero are the text of the number they write. -/
theorem digits_number {ds : Bytes} (h : Digits ds) (zero : ds.head? = some 48 → ds = [48]) :
    ds = digits (number ds) := by
  suffices ∀ (left : Nat) (ds : Bytes), ds.length = left → Digits ds →
      (ds.head? = some 48 → ds = [48]) → ds = digits (number ds) from this _ ds rfl h zero
  intro left
  induction left with
  | zero => intro ds hl h _; exact absurd (List.length_eq_zero_iff.mp hl) h.1
  | succ left ih =>
    intro ds hl h zero
    obtain ⟨front, b, rfl⟩ : ∃ front b, ds = front ++ [b] :=
      ⟨_, _, (List.dropLast_concat_getLast h.1).symm⟩
    have hb := h.2 b (by simp)
    rw [UInt8.le_iff_toNat_le, UInt8.le_iff_toNat_le] at hb
    have hb : 48 ≤ b.toNat ∧ b.toNat ≤ 57 := hb
    have value : number (front ++ [b]) = 10 * number front + (b.toNat - 48) := by
      simp [number, List.foldl_append]
    have last : UInt8.ofNat (48 + (b.toNat - 48)) = b := by
      rw [show 48 + (b.toNat - 48) = b.toNat by omega, UInt8.ofNat_toNat]
    by_cases none : front = []
    · subst none
      rw [value, digits, show number [] = 0 from rfl, if_pos (by omega),
        show (10 * 0 + (b.toNat - 48)) % 10 = b.toNat - 48 by omega, last]
    · have hf : Digits front := ⟨none, fun c hc => h.2 c (by simp [hc])⟩
      have head : front.head? ≠ some 48 := by
        intro hh
        have one : (front ++ [b]).length = 1 := by
          rw [zero (by simp [List.head?_append, hh])]; rfl
        have := List.length_pos_iff.mpr none
        rw [List.length_append, List.length_cons, List.length_nil] at one
        omega
      have same := ih front (by simpa using hl) hf fun hh => absurd hh head
      have positive : number front ≠ 0 := by
        intro hz
        rw [hz] at same
        rw [same] at head
        exact head (by decide +kernel)
      rw [value, digits, if_neg (by omega),
        show (10 * number front + (b.toNat - 48)) / 10 = number front by omega,
        show (10 * number front + (b.toNat - 48)) % 10 = b.toNat - 48 by omega, last, ← same]

/-- One text only shows a number. -/
theorem shows_unique {n : Int} {t : Bytes} (h : Shows n t) : t = showOf n := by
  obtain ⟨ds, rfl, hd, value, least⟩ := h
  have := digits_number hd least
  rw [value] at this
  simp only [showOf, ← this]

/-! ## `decimal.show` -/

theorem digit_call (d : Nat) (hd : d < 10) (below : Stack) :
    RunsWithin gamma dictionary defaultCosts (.cons (.word "decimal.digit..std!!decimal") .empty)
      (int d :: below) (text [UInt8.ofNat (48 + d)] :: below) 8 8 := by
  refine RunsWithin.word (gamma := gamma) (dictionary := dictionary)
    (name := "decimal.digit..std!!decimal") rfl ?_
  have : (([48, 49, 50, 51, 52, 53, 54, 55, 56, 57] : Bytes).drop (Int.toNat d)).take
      (Int.toNat (d + 1) - Int.toNat d) = [UInt8.ofNat (48 + d)] := by
    revert hd; revert d; decide
  rw [← this]
  data_chain

theorem show_digits_rule (m : Nat) (hm : m ≤ 2 ^ 63) : ∀ below,
    RunsWithin gamma dictionary defaultCosts «decimal.show-digits..std!!decimal».body
      (int (-(m : Int)) :: below) (text (digits m) :: below) (40 * (digits m).length)
      (40 * (digits m).length) := by
  induction m using Nat.strongRecOn with
  | _ m ih =>
  intro below
  have last : ((10 : Int) - -(m : Int) % 10) % 10 = (m % 10 : Nat) := by omega
  have digit := digit_call (m % 10) (by omega)
  rw [← last] at digit
  have cut : digits m =
      (if m < 10 then [] else digits (m / 10)) ++ [UInt8.ofNat (48 + m % 10)] := by
    conv => lhs; rw [digits]
  by_cases h : m < 10
  · rw [if_pos h] at cut
    rw [cut]
    simp only [List.nil_append, List.length_singleton]
    data_chain [digit _]
  · have more := ih (m / 10) (by omega) (by omega)
    rw [show -((m / 10 : Nat) : Int) = (-(m : Int) + (10 - -(m : Int) % 10) % 10) / 10 by
      omega] at more
    rw [if_neg h] at cut
    rw [cut, List.length_append, List.length_singleton]
    data_chain [digit _, (more _).word (name := "decimal.show-digits..std!!decimal") rfl]

theorem show_rule {n : Int} (hn : InInt64 n) (below : Stack) :
    RunsWithin gamma dictionary defaultCosts «decimal.show».body (int n :: below)
      (text (showOf n) :: below) (12 + 40 * (digits n.natAbs).length)
      (12 + 40 * (digits n.natAbs).length) := by
  simp only [InInt64] at hn
  have rule := show_digits_rule n.natAbs (by omega)
  unfold showOf
  by_cases h : n < 0
  · rw [show -(n.natAbs : Int) = n by omega] at rule
    rw [if_pos h, show (45 :: digits n.natAbs : Bytes) = [45] ++ digits n.natAbs from rfl]
    data_chain [(rule _).word (name := "decimal.show-digits..std!!decimal") rfl]
  · rw [show -(n.natAbs : Int) = 0 - n by omega] at rule
    rw [if_neg h]
    data_chain [(rule _).word (name := "decimal.show-digits..std!!decimal") rfl]

/-! ## Reading -/

/-- What a text gives: a number, or why it gives none. -/
inductive Read where
  | ok (n : Int)
  | malformed
  | tooLarge

/-- What `t` writes. It is an optional `-` and then digits, as many as there are. -/
def parseOf (t : Bytes) : Read :=
  let ds := if t.head? = some 45 then t.tail else t
  if ds = [] ∨ ds.any (fun b => b < 48 || 57 < b) then .malformed
  else
    let n : Int := if t.head? = some 45 then -(number ds : Int) else number ds
    if InInt64 n then .ok n else .tooLarge

/-- As a value of `Result Int DecimalError`. -/
def Read.literal : Read → Literal
  | .ok n => .node "Result(Int,@DecimalError)" 0 [.int n]
  | .malformed => .node "Result(Int,@DecimalError)" 1 [.node "DecimalError" 0 []]
  | .tooLarge => .node "Result(Int,@DecimalError)" 1 [.node "DecimalError" 1 []]

/-- `value`, which is at most 0, with the digits after it, still negated. -/
def down (value : Int) (ds : Bytes) : Int :=
  ds.foldl (fun value b => value * 10 - ((b.toNat : Int) - 48)) value

theorem down_le {ds : Bytes} (h : ∀ b ∈ ds, 48 ≤ b ∧ b ≤ 57) :
    ∀ {value : Int}, value ≤ 0 → down value ds ≤ value := by
  induction ds with
  | nil => intro value _; exact Int.le_refl _
  | cons b ds ih =>
    intro value hv
    have hb := (h b (by simp)).1
    rw [UInt8.le_iff_toNat_le] at hb
    have hb : 48 ≤ b.toNat := hb
    have := ih (fun b hb => h b (by simp [hb])) (value := value * 10 - ((b.toNat : Int) - 48))
      (by omega)
    rw [down, List.foldl_cons, ← down]
    omega

theorem down_zero {ds : Bytes} (h : ∀ b ∈ ds, 48 ≤ b ∧ b ≤ 57) :
    down 0 ds = -(number ds : Int) := by
  suffices ∀ (ds : Bytes), (∀ b ∈ ds, 48 ≤ b ∧ b ≤ 57) → ∀ m : Nat,
      down (-(m : Int)) ds =
        -((ds.foldl (fun value b => 10 * value + (b.toNat - 48)) m : Nat) : Int) from
    this ds h 0
  intro ds
  induction ds with
  | nil => intro _ m; rfl
  | cons b ds ih =>
    intro h m
    have hb : 48 ≤ b.toNat := UInt8.le_iff_toNat_le.mp (h b (by simp)).1
    rw [down, List.foldl_cons, ← down, List.foldl_cons,
      ← ih (fun b hb => h b (by simp [hb]))]
    congr 1; omega

/-- What the digits after `value` give. -/
def rest (value : Int) (ds : Bytes) : Read :=
  if -9223372036854775808 ≤ down value ds then .ok (down value ds) else .tooLarge

theorem add_digits_rule {t : Bytes} (hLength : InInt64 t.length) :
    ∀ (left i : Nat), i + left = t.length → (∀ b ∈ t.drop i, 48 ≤ b ∧ b ≤ 57) →
      ∀ value : Int, -9223372036854775808 ≤ value → value ≤ 0 → ∀ below,
      RunsWithin gamma dictionary defaultCosts «decimal.add-digits..std!!decimal».body
        (int value :: int i :: text t :: below)
        (.literal (rest value (t.drop i)).literal :: below) (40 + 50 * left) (40 + 50 * left)
  | 0, i, hi, _, value, hLow, hHigh, below => by
    obtain rfl : i = t.length := by omega
    rw [List.drop_length, rest, down, List.foldl_nil, if_pos hLow, Read.literal]
    data_chain
  | left + 1, i, hi, hDigits, value, hLow, hHigh, below => by
    have hLt : i < t.length := by omega
    have hItem : t[i]? = some t[i] := List.getElem?_eq_getElem hLt
    have hDrop := List.drop_eq_getElem_cons hLt
    rw [hDrop] at hDigits ⊢
    obtain ⟨h1, h2⟩ := hDigits t[i] List.mem_cons_self
    rw [UInt8.le_iff_toNat_le] at h1 h2
    have h1 : 48 ≤ t[i].toNat := h1
    have h2 : t[i].toNat ≤ 57 := h2
    have hRest := fun b hb => hDigits b (List.mem_cons_of_mem _ hb)
    have step : down value (t[i] :: t.drop (i + 1)) =
        down (value * 10 - ((t[i].toNat : Int) - 48)) (t.drop (i + 1)) := rfl
    simp only [InInt64] at hLength
    have room : dictionary "decimal.room?..std!!decimal" = some _ := rfl
    by_cases fits : -9223372036854775808 ≤ value * 10 - ((t[i].toNat : Int) - 48)
    · have later := add_digits_rule (by simpa only [InInt64] using hLength) left (i + 1) (by omega)
        hRest _ fits (by omega)
      rw [rest, step, ← rest]
      rw [Int.natCast_add] at later
      data_chain [room, (later _).word (name := "decimal.add-digits..std!!decimal") rfl]
    · have : down value (t[i] :: t.drop (i + 1)) < -9223372036854775808 := by
        rw [step]
        have := down_le hRest (value := value * 10 - ((t[i].toNat : Int) - 48)) (by omega)
        omega
      rw [rest, if_neg (by omega), Read.literal]
      data_chain [room]

/-- `bytes.digit?` negated, as `decimal.digits-to-end?` uses it. -/
theorem no_digit : Tests types dictionary
    (.cons (.word "bytes.digit?") <| .cons (.prim (.bool .not)) .empty)
    (fun b => b < 48 || 57 < b) 14 14 := by
  intro b below
  have : (decide (b < 48) || decide (57 < b)) =
      decide (¬ ((b.toNat : Int) ≥ 48 ∧ (b.toNat : Int) ≤ 57)) := by
    rw [Bool.eq_iff_iff]
    simp only [Bool.or_eq_true, decide_eq_true_eq, UInt8.lt_iff_toNat_lt]
    show b.toNat < 48 ∨ 57 < b.toNat ↔ _
    omega
  simp only [this]
  data_chain [(rfl : dictionary "bytes.digit?" = some _),
    (rfl : dictionary "bytes.between?" = some _)]

/-- Whether a text is no digits at all, or has a byte that is none. -/
def Bad (ds : Bytes) : Prop := ds = [] ∨ ds.any (fun b => b < 48 || 57 < b)

instance (ds : Bytes) : Decidable (Bad ds) := inferInstanceAs (Decidable (_ ∨ _))

theorem digits_of_not_bad {ds : Bytes} (h : ¬ Bad ds) : ∀ b ∈ ds, 48 ≤ b ∧ b ≤ 57 := by
  intro b hb
  simp only [Bad, List.any_eq_true, not_or, not_exists, not_and] at h
  have := h.2 b hb
  simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, UInt8.not_lt] at this
  exact this

theorem to_end_rule {t : Bytes} (hLength : InInt64 t.length) {i : Nat} (hi : i ≤ t.length)
    (below : Stack) :
    RunsWithin gamma dictionary defaultCosts
      (.cons (.word "decimal.digits-to-end?..std!!decimal") .empty)
      (int i :: text t :: below) (bool (decide ¬ Bad (t.drop i)) :: below)
      (70 + 50 * (t.length - i)) (70 + 50 * (t.length - i)) := by
  have hp := place_le (fun b => b < 48 || 57 < b) hi
  have start := fun {usage} => place_where_rule (decls := types) (dictionary := dictionary) rfl
    (usage := usage) hLength (t.length - i) i (by omega) (no_digit.on t i)
  have answer : (decide ¬ Bad (t.drop i)) =
      decide ((i : Int) < t.length ∧ (place (fun b => b < 48 || 57 < b) t i : Int) = t.length) := by
    rw [decide_eq_decide]
    have : (t.drop i).any (fun b => b < 48 || 57 < b) = true ↔
        place (fun b => b < 48 || 57 < b) t i < t.length := by
      rw [List.any_eq_true, ← List.findIdx_lt_length, List.length_drop, place]; omega
    rw [Bad, this, List.drop_eq_nil_iff]
    omega
  rw [answer]
  generalize place (fun b => b < 48 || 57 < b) t i = stop at hp start
  refine (RunsWithin.word (gamma := gamma) (dictionary := dictionary)
    (name := "decimal.digits-to-end?..std!!decimal") (steps := 69 + 50 * (t.length - i))
    (cost := 69 + 50 * (t.length - i)) rfl ?_).weaken (by omega) (by omega)
  data_chain [(start _).word (name := "text.place-where") rfl]

/-- What the digits of `t` from `i` on give, still negated. -/
def negated (ds : Bytes) : Read := if Bad ds then .malformed else rest 0 ds

theorem negated_rule {t : Bytes} (hLength : InInt64 t.length) {i : Nat} (hi : i ≤ t.length)
    (below : Stack) :
    RunsWithin gamma dictionary defaultCosts (.cons (.word "decimal.negated..std!!decimal") .empty)
      (int i :: text t :: below) (.literal (negated (t.drop i)).literal :: below)
      (130 + 100 * t.length) (130 + 100 * t.length) := by
  have first := to_end_rule hLength hi
  refine (RunsWithin.word (gamma := gamma) (dictionary := dictionary)
    (name := "decimal.negated..std!!decimal") (steps := 129 + 100 * t.length)
    (cost := 129 + 100 * t.length) rfl ?_).weaken (by omega) (by omega)
  by_cases h : Bad (t.drop i)
  · simp only [negated, h, not_true, decide_false, if_true, Read.literal] at first ⊢
    data_chain [first _]
  · have later := add_digits_rule hLength (t.length - i) i (by omega) (digits_of_not_bad h) 0
      (by omega) (by omega)
    simp only [negated, h, not_false_eq_true, decide_true, if_false] at first ⊢
    data_chain [first _, (later _).word (name := "decimal.add-digits..std!!decimal") rfl]

/-- `text.starts-with?` for `-`. -/
theorem minus_rule {t : Bytes} (hLength : InInt64 t.length) (below : Stack) :
    RunsWithin gamma dictionary defaultCosts (.cons (.word "text.starts-with?") .empty)
      (text [45] :: text t :: below) (bool (decide (t.head? = some 45)) :: below) 40 40 := by
  have one : (([45] : Bytes).length : Int) = 1 := rfl
  cases t with
  | nil =>
    simp only [List.head?_nil, reduceCtorEq, decide_false]
    data_chain [(rfl : dictionary "text.starts-with?" = some _),
      (rfl : dictionary "text.holds-at?" = some _)]
  | cons b t =>
    have : (((b :: t).drop (Int.toNat 0)).take (Int.toNat (0 + (([45] : Bytes).length : Int)) -
        Int.toNat 0) = [45]) ↔ (b :: t).head? = some 45 := by
      rw [one]; simp
    simp only [← this]
    simp only [InInt64, List.length_cons, Int.natCast_add] at hLength
    data_chain [(rfl : dictionary "text.starts-with?" = some _),
      (rfl : dictionary "text.holds-at?" = some _)]
    all_goals first
      | (simp only [InInt64, List.length_cons, List.length_nil]; omega)
      | (refine absurd ?_ ‹¬ (_ ∧ _)›; simp only [List.length_cons, List.length_nil]; omega)

theorem positive_rule {n : Int} (hLow : -9223372036854775808 ≤ n) (hHigh : n ≤ 0) (below : Stack) :
    RunsWithin gamma dictionary defaultCosts (.cons (.word "decimal.positive..std!!decimal") .empty)
      (int n :: below)
      (.literal (if InInt64 (-n) then Read.ok (-n) else .tooLarge).literal :: below) 70 70 := by
  refine RunsWithin.word (gamma := gamma) (dictionary := dictionary)
    (name := "decimal.positive..std!!decimal") rfl ?_
  by_cases h : InInt64 (-n)
  · rw [if_pos h, Read.literal, show -n = 0 - n by omega]
    simp only [InInt64] at h
    data_chain [(rfl : dictionary "checked.negate" = some _),
      (rfl : dictionary "checked.sub" = some _),
      (rfl : dictionary "checked.least..std!!checked" = some _),
      (rfl : dictionary "checked.greatest..std!!checked" = some _),
      (rfl : dictionary "result.from-option[Int,@DecimalError]" = some _)]
  · rw [if_neg h, Read.literal]
    simp only [InInt64] at h
    data_chain [(rfl : dictionary "checked.negate" = some _),
      (rfl : dictionary "checked.sub" = some _),
      (rfl : dictionary "checked.least..std!!checked" = some _),
      (rfl : dictionary "checked.greatest..std!!checked" = some _),
      (rfl : dictionary "result.from-option[Int,@DecimalError]" = some _)]

theorem parse_rule {t : Bytes} (hLength : InInt64 t.length) (below : Stack) :
    RunsWithin gamma dictionary defaultCosts «decimal.parse».body (text t :: below)
      (.literal (parseOf t).literal :: below) (300 + 100 * t.length) (300 + 100 * t.length) := by
  have minus := minus_rule hLength
  by_cases h : t.head? = some 45
  · cases t with
    | nil => cases h
    | cons b t =>
    have rule := negated_rule hLength (i := 1) (by simp)
    simp only [h, decide_true] at minus
    have : parseOf (b :: t) = negated ((b :: t).drop 1) := by
      simp only [parseOf, h, if_true, List.tail_cons, List.drop_succ_cons, List.drop_zero, negated,
        ← Bad.eq_def]
      by_cases bad : Bad t
      · simp only [bad, if_true]
      · simp only [bad, if_false, rest, down_zero (digits_of_not_bad bad), InInt64]
        congr 1
        rw [eq_iff_iff]; omega
    rw [this]
    data_chain [minus _, rule _]
  · have rule := negated_rule hLength (i := 0) (by omega)
    simp only [h, decide_false] at minus
    rw [List.drop_zero] at rule
    simp only [parseOf, h, if_false, ← Bad.eq_def]
    by_cases bad : Bad t
    · simp only [negated, bad, if_true, Read.literal] at rule ⊢
      data_chain [minus _, rule _,
        (rfl : dictionary "result.and-then[Int,Int,@DecimalError]" = some _)]
    · simp only [negated, bad, if_false, rest, down_zero (digits_of_not_bad bad)] at rule ⊢
      by_cases fits : -9223372036854775808 ≤ -(number t : Int)
      · have last := positive_rule fits (by omega)
        rw [Int.neg_neg] at last
        simp only [fits, if_true, show (Read.ok (-(number t : Int))).literal =
          .node "Result(Int,@DecimalError)" 0 [.int (-(number t : Int))] from rfl] at rule
        data_chain [minus _, rule _, last _,
          (rfl : dictionary "result.and-then[Int,Int,@DecimalError]" = some _)]
      · rw [if_neg (show ¬ InInt64 (number t) by simp only [InInt64]; omega)]
        simp only [fits, if_false, Read.literal] at rule ⊢
        data_chain [minus _, rule _,
          (rfl : dictionary "result.and-then[Int,Int,@DecimalError]" = some _)]

/-! ## The contracts -/

/-- `t` writes `n`: digits, with a `-` before them for a negative number. Zeros before the
other digits are allowed, and so is `-0`. -/
def Writes (t : Bytes) (n : Int) : Prop :=
  ∃ ds, Digits ds ∧ (t = ds ∧ n = number ds ∨ t = 45 :: ds ∧ n = -(number ds : Int))

/-- The right answer to a text: the number it writes, if an `Int` holds it, or else whether
it writes one. -/
def Answers (t : Bytes) : Read → Prop
  | .ok n => Writes t n ∧ InInt64 n
  | .malformed => ¬ ∃ n, Writes t n
  | .tooLarge => ∃ n, Writes t n ∧ ¬ InInt64 n

theorem digits_iff {ds : Bytes} : Digits ds ↔ ¬ Bad ds := by
  constructor
  · rintro ⟨some, all⟩ (none | bad)
    · exact some none
    · obtain ⟨b, hb, bad⟩ := List.any_eq_true.mp bad
      have := all b hb
      simp only [Bool.or_eq_true, decide_eq_true_eq] at bad
      rcases bad with bad | bad
      · exact absurd this.1 (UInt8.not_le.mpr bad)
      · exact absurd this.2 (UInt8.not_le.mpr bad)
  · intro h
    exact ⟨fun none => h (.inl none), digits_of_not_bad h⟩

theorem answers_parseOf (t : Bytes) : Answers t (parseOf t) := by
  simp only [parseOf, ← Bad.eq_def]
  have minus (ds : Bytes) (hd : Digits ds) : ds.head? ≠ some 45 := by
    intro h
    exact absurd (hd.2 45 (List.mem_of_mem_head? h)).1 (by decide)
  by_cases h : t.head? = some 45
  · obtain ⟨ds, rfl⟩ : ∃ ds, t = 45 :: ds := by
      cases t with
      | nil => cases h
      | cons b t => simp only [List.head?_cons, Option.some.injEq] at h; exact ⟨t, by rw [h]⟩
    simp only [h, if_true, List.tail_cons]
    by_cases bad : Bad ds
    · simp only [bad, if_true, Answers]
      rintro ⟨n, ds', hd, ⟨same, -⟩ | ⟨same, -⟩⟩
      · exact minus _ hd (same ▸ h)
      · cases same; exact digits_iff.mp hd bad
    · have writes : Writes (45 :: ds) (-(number ds : Int)) :=
        ⟨ds, digits_iff.mpr bad, .inr ⟨rfl, rfl⟩⟩
      simp only [bad, if_false]
      split
      · exact ⟨writes, ‹_›⟩
      · exact ⟨_, writes, ‹_›⟩
  · simp only [h, if_false]
    by_cases bad : Bad t
    · simp only [bad, if_true, Answers]
      rintro ⟨n, ds', hd, ⟨same, -⟩ | ⟨same, -⟩⟩
      · exact digits_iff.mp hd (same ▸ bad)
      · exact h (by rw [same]; rfl)
    · have writes : Writes t (number t) := ⟨t, digits_iff.mpr bad, .inl ⟨rfl, rfl⟩⟩
      simp only [bad, if_false]
      split
      · exact ⟨writes, ‹_›⟩
      · exact ⟨_, writes, ‹_›⟩

/-- A text writes one number at most. -/
theorem writes_unique {t : Bytes} {m n : Int} (hm : Writes t m) (hn : Writes t n) : m = n := by
  have no (ds : Bytes) (h : Digits (45 :: ds)) : False :=
    absurd (h.2 45 List.mem_cons_self).1 (by decide)
  obtain ⟨as, ha, ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩⟩ := hm <;>
    obtain ⟨bs, hb, ⟨same, rfl⟩ | ⟨same, rfl⟩⟩ := hn
  · rw [same]
  · exact (no _ (same ▸ ha)).elim
  · exact (no _ (same ▸ hb)).elim
  · cases same; rfl

/-- So `Answers` allows one answer to each text: `ok n` exactly when it writes `n` and an
`Int` holds that, `tooLarge` exactly when it writes a number that none holds, and
`malformed` exactly when it writes none. -/
theorem answers_unique {t : Bytes} {a b : Read} (ha : Answers t a) (hb : Answers t b) :
    a = b := by
  cases a <;> cases b <;> simp only [Answers] at ha hb
  · rw [writes_unique ha.1 hb.1]
  · exact (hb ⟨_, ha.1⟩).elim
  · obtain ⟨n, hn, large⟩ := hb
    exact (large (writes_unique hn ha.1 ▸ ha.2)).elim
  · exact (ha ⟨_, hb.1⟩).elim
  · rfl
  · obtain ⟨n, hn, -⟩ := hb
    exact (ha ⟨n, hn⟩).elim
  · obtain ⟨n, hn, large⟩ := ha
    exact (large (writes_unique hn hb.1 ▸ hb.2)).elim
  · obtain ⟨n, hn, -⟩ := ha
    exact (hb ⟨n, hn⟩).elim
  · rfl

/-- What `decimal.show` writes, `decimal.parse` reads back. -/
theorem parseOf_showOf {n : Int} (h : InInt64 n) : (parseOf (showOf n)) = .ok n := by
  have good : ¬ Bad (digits n.natAbs) := digits_iff.mp (digits_digits _)
  simp only [parseOf, ← Bad.eq_def, showOf]
  by_cases neg : n < 0
  · simp only [neg, if_true, List.head?_cons, List.tail_cons, good, if_false, number_digits]
    rw [show -(n.natAbs : Int) = n by omega, if_pos h]
  · have : (digits n.natAbs).head? ≠ some 45 := by
      intro h
      exact absurd ((digits_digits _).2 45 (List.mem_of_mem_head? h)).1 (by decide)
    simp only [neg, if_false, this, good, number_digits]
    rw [show (n.natAbs : Int) = n by omega, if_pos h]

/-- `decimal.show` leaves the text of a number. The bounds are loose. -/
def showContract : WordContract where
  Args := Int
  pre n := InInt64 n
  input n := [int n]
  output n := [text (showOf n)]
  steps n := 12 + 40 * (digits n.natAbs).length
  cost n := 12 + 40 * (digits n.natAbs).length
  witness := ⟨0, by decide⟩
  property n left := ∃ t, left = [text t] ∧ Shows n t
  property_holds n _ := ⟨_, rfl, shows_showOf n⟩

theorem show_contract : showContract.Holds gamma dictionary defaultCosts «decimal.show».body :=
  fun _ below h => show_rule h below

/-- `decimal.parse` leaves what a text writes. The bounds are loose. -/
def parseContract : WordContract where
  Args := Bytes
  pre t := t.length < 2 ^ 63
  input t := [text t]
  output t := [.literal (parseOf t).literal]
  steps t := 300 + 100 * t.length
  cost t := 300 + 100 * t.length
  witness := ⟨[], by decide⟩
  property t left := ∃ read : Read, left = [.literal read.literal] ∧ Answers t read
  property_holds t _ := ⟨_, rfl, answers_parseOf t⟩

theorem parse_contract : parseContract.Holds gamma dictionary defaultCosts «decimal.parse».body :=
  fun t below h => parse_rule (by simp only [parseContract] at h; simp only [InInt64]; omega) below

/-! ## On the target -/

theorem dictionary_bodies :
    ∀ p ∈ exportPrograms words, ∃ e, dictionary p.1 = some e ∧ e.body = p.2 := by
  intro p hp
  obtain ⟨⟨name, body, _⟩, hw, rfl⟩ := List.mem_map.mp hp
  simp only [words, List.mem_cons, List.not_mem_nil, or_false] at hw
  repeat (rcases hw with hw | hw; · cases hw; exact ⟨_, rfl, rfl⟩)
  cases hw; exact ⟨_, rfl, rfl⟩

theorem show_target : TargetHolds showContract (exportPrograms words) "decimal.show" types :=
  targetHolds_of_holds show_contract dictionary_bodies (by simp [exportPrograms, words])

theorem parse_target : TargetHolds parseContract (exportPrograms words) "decimal.parse" types :=
  targetHolds_of_holds parse_contract dictionary_bodies (by simp [exportPrograms, words])

end Firth.Proofs.Stdlib.Decimal
