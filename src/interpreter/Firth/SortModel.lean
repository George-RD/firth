/-!
# What a merge sort leaves

`sort` is the function that `seq.sort` of `stdlib/sequence.firth` computes, for elements of
any type and any test `before` of whether one element must come before another. For a test
that is an order (`Order`), what it leaves is the elements it was given, sorted, and
elements of which neither comes before the other are in the order they had.
-/

namespace Firth.SortModel
variable {α β : Type}

/-- `a` may stay in front of `b`. -/
def le (before : α → α → Bool) (a b : α) : Bool := !before b a

/-- The two halves, each sorted, put together. Of two elements that are next, the one from
the second half goes first only when it must. -/
def sort (before : α → α → Bool) (xs : List α) : List α :=
  if xs.length < 2 then xs
  else (sort before (xs.take (xs.length / 2))).merge (sort before (xs.drop (xs.length / 2)))
    (le before)
termination_by xs.length
decreasing_by all_goals simp only [List.length_take, List.length_drop]; omega

/-- `before` puts elements in an order. If `a` comes before `b`, then `b` does not come
before `a`, so no element comes before itself. If `b` does not come before `a`, and `c`
does not come before `b`, then `c` does not come before `a`. Two different elements may be
such that neither comes first. -/
structure Order (before : α → α → Bool) : Prop where
  asymm : ∀ a b, before a b = true → before b a = false
  trans : ∀ a b c, before b a = false → before c b = false → before c a = false

section
variable {before : α → α → Bool}

theorem sort_short {xs : List α} (h : xs.length < 2) : sort before xs = xs := by
  rw [sort, if_pos h]

theorem sort_halves {xs : List α} (h : ¬ xs.length < 2) :
    sort before xs = (sort before (xs.take (xs.length / 2))).merge
      (sort before (xs.drop (xs.length / 2))) (le before) := by
  rw [sort, if_neg h]

/-- To prove something of every list, prove it of one from its halves. -/
theorem halves {P : List α → Prop} (short : ∀ xs, xs.length < 2 → P xs)
    (long : ∀ xs, ¬ xs.length < 2 → P (xs.take (xs.length / 2)) → P (xs.drop (xs.length / 2)) →
      P xs) (xs : List α) : P xs := by
  suffices ∀ n (xs : List α), xs.length = n → P xs from this _ xs rfl
  intro n
  induction n using Nat.strongRecOn with
  | _ n ih =>
  intro xs hn
  by_cases h : xs.length < 2
  · exact short xs h
  · exact long xs h (ih _ (by simp only [List.length_take]; omega) _ rfl)
      (ih _ (by simp only [List.length_drop]; omega) _ rfl)

/-- The elements are the ones it was given, each as many times. -/
theorem sort_perm (xs : List α) : (sort before xs).Perm xs := by
  induction xs using halves with
  | short xs h => rw [sort_short h]
  | long xs h first second =>
    rw [sort_halves h]
    have := (List.merge_perm_append (le := le before)).trans (first.append second)
    rwa [List.take_append_drop] at this

theorem length_sort (xs : List α) : (sort before xs).length = xs.length := (sort_perm xs).length_eq

theorem le_trans (o : Order before) (a b c : α) (h : le before a b = true)
    (h' : le before b c = true) : le before a c = true := by
  simp only [le, Bool.not_eq_true'] at *
  exact o.trans a b c h h'

theorem le_total (o : Order before) (a b : α) : (le before a b || le before b a) = true := by
  cases h : before b a with
  | false => simp [le, h]
  | true => simp [le, o.asymm b a h]

/-- No element stands after one that it must come before. -/
theorem sort_pairwise (o : Order before) (xs : List α) :
    (sort before xs).Pairwise fun a b => before b a = false := by
  have : (sort before xs).Pairwise fun a b => le before a b = true := by
    induction xs using halves with
    | short xs h =>
      rw [sort_short h]
      match xs, h with
      | [], _ => exact .nil
      | [_], _ => exact List.pairwise_singleton ..
    | long xs h first second =>
      rw [sort_halves h]
      exact List.pairwise_merge (le_trans o) (le_total o) _ _ first second
  exact this.imp fun h => by simpa [le] using h

theorem sublist_merge (o : Order before) : ∀ {xs ys c d : List α},
    xs.Pairwise (fun a b => le before a b = true) → ys.Pairwise (fun a b => le before a b = true) →
    c.Sublist xs → d.Sublist ys → (∀ a ∈ c, ∀ b ∈ d, le before a b = true) →
      (c ++ d).Sublist (xs.merge ys (le before))
  | [], ys, c, d, _, _, hc, hd, _ => by
    rw [List.sublist_nil.mp hc, List.nil_append, List.nil_merge]; exact hd
  | x :: xs, [], c, d, _, _, hc, hd, _ => by
    rw [List.sublist_nil.mp hd, List.append_nil, List.merge_right]; exact hc
  | x :: xs, y :: ys, c, d, hx, hy, hc, hd, h => by
    rw [List.merge]
    split
    · rename_i hxy
      cases hc with
      | cons _ hc => exact .cons _ (sublist_merge o hx.of_cons hy hc hd h)
      | cons_cons _ hc =>
        exact .cons_cons _ (sublist_merge o hx.of_cons hy hc hd fun a ha => h a (by simp [ha]))
    · rename_i hxy
      cases hd with
      | cons _ hd => exact .cons _ (sublist_merge o hx hy.of_cons hc hd h)
      | cons_cons _ hd =>
        cases c with
        | nil =>
          exact .cons_cons _ (sublist_merge o (c := []) hx hy.of_cons (List.nil_sublist _) hd
            (by simp))
        | cons a c =>
          refine absurd ?_ hxy
          have ha : a ∈ x :: xs := hc.subset (by simp)
          have hay := h a (by simp) y (by simp)
          rcases List.mem_cons.mp ha with rfl | ha
          · exact hay
          · exact le_trans o _ _ _ ((List.pairwise_cons.mp hx).1 a ha) hay

/-- **The sort is stable.** Elements that already stood in the order, not only next to each
other, keep the places they had among themselves. So of two elements of which neither
comes before the other, the one that was in front still is. -/
theorem sublist_sort (o : Order before) {c xs : List α} (h : c.Sublist xs)
    (hc : c.Pairwise fun a b => before b a = false) : c.Sublist (sort before xs) := by
  induction xs using halves generalizing c with
  | short xs hs => rw [sort_short hs]; exact h
  | long xs hs first second =>
    rw [sort_halves hs]
    rw [← List.take_append_drop (xs.length / 2) xs] at h
    obtain ⟨c₁, c₂, rfl, h₁, h₂⟩ := List.sublist_append_iff.mp h
    obtain ⟨hc₁, hc₂, hc⟩ := List.pairwise_append.mp hc
    have sorted (ys : List α) := (sort_pairwise o ys).imp fun {a b} h =>
      show le before a b = true by simp [le, h]
    exact sublist_merge o (sorted _) (sorted _) (first h₁ hc₁) (second h₂ hc₂)
      fun a ha b hb => by simp [le, hc a ha b hb]

/-- Sorting what `f` makes of the elements, by a test that sees no more than `before` does. -/
theorem sort_map {f : α → β} {before' : β → β → Bool}
    (h : ∀ a b, before' (f a) (f b) = before a b) (xs : List α) :
    sort before' (xs.map f) = (sort before xs).map f := by
  induction xs using halves with
  | short xs hs => rw [sort_short hs, sort_short (by simpa using hs)]
  | long xs hs first second =>
    rw [sort_halves hs, sort_halves (by simpa using hs), List.length_map, ← List.map_take,
      ← List.map_drop, first, second, List.map_merge fun a _ b _ => ?_]
    simp [le, h]
end

/-! ## The time -/

/-- How many times `n` elements can be halved, the larger half each time, until one is left. -/
def levels (n : Nat) : Nat := if n < 2 then 0 else (n - 1).log2 + 1

theorem log2_mono {m n : Nat} (h : m ≤ n) : m.log2 ≤ n.log2 := by
  by_cases hm : m = 0
  · subst hm; simp
  · exact (Nat.le_log2 (by omega)).mpr (Nat.le_trans (Nat.log2_self_le hm) h)

theorem levels_le (n : Nat) : levels n ≤ n.log2 + 1 := by
  unfold levels; split
  · omega
  · have := log2_mono (show n - 1 ≤ n by omega); omega

theorem levels_half {n : Nat} (h : ¬ n < 2) :
    levels (n / 2) + 1 ≤ levels n ∧ levels (n - n / 2) + 1 ≤ levels n := by
  have larger : levels (n - n / 2) + 1 ≤ levels n := by
    unfold levels
    by_cases h' : n = 2
    · subst h'; decide
    · rw [if_neg h, if_neg (show ¬ n - n / 2 < 2 by omega), Nat.log2_def (n - 1),
        if_pos (show 2 ≤ n - 1 by omega), show (n - 1) / 2 = n - n / 2 - 1 by omega]
      omega
  refine ⟨Nat.le_trans (Nat.add_le_add_right ?_ 1) larger, larger⟩
  unfold levels
  have := log2_mono (show n / 2 - 1 ≤ n - n / 2 - 1 by omega)
  split <;> split <;> omega

/-- The time for `n` elements, when a turn of the word takes `each` for each of its elements
and no more than `turn` beside. -/
def time (turn each n : Nat) : Nat := turn * max 1 (2 * n - 1) + each * (n * levels n)

theorem time_halves {turn each n : Nat} (h : ¬ n < 2) :
    time turn each (n / 2) + time turn each (n - n / 2) + each * n + turn ≤ time turn each n := by
  obtain ⟨h₁, h₂⟩ := levels_half h
  unfold time
  have a : n / 2 * levels (n / 2) ≤ n / 2 * (levels n - 1) := Nat.mul_le_mul_left _ (by omega)
  have b : (n - n / 2) * levels (n - n / 2) ≤ (n - n / 2) * (levels n - 1) :=
    Nat.mul_le_mul_left _ (by omega)
  have c : n / 2 * (levels n - 1) + (n - n / 2) * (levels n - 1) + n = n * levels n := by
    rw [← Nat.add_mul, show n / 2 + (n - n / 2) = n by omega]
    conv => rhs; rw [show levels n = levels n - 1 + 1 by omega, Nat.mul_succ]
  have d := Nat.mul_le_mul_left each (Nat.add_le_add_right (Nat.add_le_add a b) n)
  rw [c, Nat.mul_add, Nat.mul_add] at d
  have e : turn * max 1 (2 * (n / 2) - 1) + turn * max 1 (2 * (n - n / 2) - 1) + turn =
      turn * max 1 (2 * n - 1) := by
    rw [← Nat.mul_add, ← Nat.mul_succ]; congr 1; omega
  omega

theorem time_le (turn each n : Nat) :
    time turn each n ≤ turn * (2 * n + 1) + each * (n * (n.log2 + 1)) :=
  Nat.add_le_add (Nat.mul_le_mul_left _ (by omega))
    (Nat.mul_le_mul_left _ (Nat.mul_le_mul_left _ (levels_le n)))

end Firth.SortModel
