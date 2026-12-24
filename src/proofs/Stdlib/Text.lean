import Firth.SeqLogic
import compiler.Firth.ContractTarget
import exports.Stdlib.Text

/-!
# `text.lines` and `text.words` of `stdlib/text.firth`

Both cut a text at the bytes a test holds of, as `List.splitOnP` does. `text.lines` first
leaves out a last newline and gives no lines for the empty text, and `text.words` leaves
out the empty parts. Under them is
`text.place-where`, the search for the first such byte. Its rule here is for any test
with a bound and any program that has the word.
-/

namespace Firth.Proofs.Stdlib.Text
open Firth.Interpreter Firth.Logic
open Firth.Compiler.ContractTarget
open Firth.Exports.Stdlib.Text

abbrev Bytes := List UInt8
abbrev int (value : Int) : Value := .literal (.int value)
abbrev text (bytes : Bytes) : Value := .literal (.text bytes)
abbrev bool (value : Bool) : Value := .literal (.bool value)
abbrev texts (parts : List Bytes) : Value := .literal (.seq .text (parts.map .text))

/-- `f` is a program that says of a byte whether `p` holds of it. -/
def Tests (decls : Decls) (dictionary : Dictionary) (f : Program) (p : UInt8 → Bool)
    (steps cost : Nat) : Prop :=
  ∀ b : UInt8, Callback (standardGamma decls) dictionary f [int b.toNat] [bool (p b)] steps cost

/-- The first place from `i` whose byte `p` holds of, or the length of the text. -/
def place (p : UInt8 → Bool) (t : Bytes) (i : Nat) : Nat := i + (t.drop i).findIdx p

theorem place_le (p : UInt8 → Bool) {t : Bytes} {i : Nat} (h : i ≤ t.length) :
    i ≤ place p t i ∧ place p t i ≤ t.length := by
  have := List.findIdx_le_length (xs := t.drop i) (p := p)
  rw [List.length_drop] at this
  unfold place; omega

/-- `f` says whether `p` holds of each byte of `t` from `i` up to the first it holds of. -/
def TestsFrom (decls : Decls) (dictionary : Dictionary) (f : Program) (p : UInt8 → Bool)
    (t : Bytes) (i steps cost : Nat) : Prop :=
  ∀ (k : Nat) b, i ≤ k → k ≤ place p t i → t[k]? = some b →
    Callback (standardGamma decls) dictionary f [int b.toNat] [bool (p b)] steps cost

theorem Tests.on {decls : Decls} {dictionary : Dictionary} {f : Program} {p : UInt8 → Bool}
    {steps cost : Nat} (h : Tests decls dictionary f p steps cost) (t : Bytes) (i : Nat) :
    TestsFrom decls dictionary f p t i steps cost := fun _ b _ _ _ => h b

/-- `text.place-where` in any program that has it. The search stops at the first byte that
`p` holds of, so the test need say nothing of the bytes after it. -/
theorem place_where_rule {decls : Decls} {dictionary : Dictionary}
    (entry : dictionary "text.place-where" = Exports.Stdlib.Text.dictionary "text.place-where")
    {f : Program} {usage : Usage} {p : UInt8 → Bool} {steps cost : Nat}
    {t : Bytes} (hLength : InInt64 t.length) :
    ∀ (left i : Nat), i + left = t.length →
      TestsFrom decls dictionary f p t i steps cost → ∀ below,
      RunsWithin (standardGamma decls) dictionary defaultCosts «text.place-where».body
        (.quotation f usage :: int i :: text t :: below) (int (place p t i) :: below)
        (31 + steps + (34 + steps) * (place p t i - i))
        (28 + cost + (31 + cost) * (place p t i - i))
  | 0, i, hi, _, below => by
    have : place p t i = i := by
      have := place_le p (show i ≤ t.length by omega); omega
    rw [this, show i = t.length by omega]
    data_chain
  | left + 1, i, hi, hf, below => by
    have hLt : i < t.length := by omega
    have hItem : t[i]? = some t[i] := List.getElem?_eq_getElem hLt
    have hOne := hf i t[i] (Nat.le_refl i) (place_le p (Nat.le_of_lt hLt)).1 hItem
    have hDrop := List.drop_eq_getElem_cons hLt
    cases hp : p t[i] with
    | true =>
      have : place p t i = i := by simp only [place, hDrop, List.findIdx_cons, hp, cond_true]; omega
      rw [this, Nat.sub_self, Nat.mul_zero, Nat.mul_zero]
      rw [hp] at hOne
      data_chain [hOne _]
    | false =>
      have next : place p t i = place p t (i + 1) := by
        simp only [place, hDrop, List.findIdx_cons, hp, cond_false]; omega
      have later := place_where_rule entry (usage := usage) hLength left (i + 1) (by omega)
        fun k b hk hp => hf k b (by omega) (by rw [next]; exact hp)
      have := (place_le p (show i + 1 ≤ t.length by omega)).1
      rw [← next] at later this
      rw [hp] at hOne
      have s : (34 + steps) * (place p t i - i) =
          (34 + steps) * (place p t i - (i + 1)) + (34 + steps) := by
        rw [show place p t i - i = place p t i - (i + 1) + 1 by omega, Nat.mul_succ]
      have c : (31 + cost) * (place p t i - i) =
          (31 + cost) * (place p t i - (i + 1)) + (31 + cost) := by
        rw [show place p t i - i = place p t i - (i + 1) + 1 by omega, Nat.mul_succ]
      rw [Int.natCast_add] at later
      simp only [InInt64] at hLength
      data_chain [hOne _, (later _).word entry]

/-! ## Cutting at the places a test holds of -/

theorem before_place {p : UInt8 → Bool} {t : Bytes} {i : Nat} :
    ∀ b ∈ (t.drop i).take (place p t i - i), p b = false := by
  intro b hb
  obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hb
  rw [List.getElem_take]
  have : j < (t.drop i).findIdx p := by
    rw [List.length_take] at hj; unfold place at hj; omega
  simpa using List.not_of_lt_findIdx this

theorem place_holds {p : UInt8 → Bool} {t : Bytes} {i : Nat} (h : place p t i < t.length) :
    p t[place p t i] = true := by
  have hw : (t.drop i).findIdx p < (t.drop i).length := by
    rw [List.length_drop]; unfold place at h; omega
  simpa [place] using List.findIdx_getElem (w := hw)

/-- The rest of a text, cut at the place. -/
theorem cut_place {p : UInt8 → Bool} {t : Bytes} {i : Nat} (hi : i ≤ t.length)
    (h : place p t i < t.length) :
    t.drop i = (t.drop i).take (place p t i - i) ++ t[place p t i] :: t.drop (place p t i + 1) := by
  have := (place_le p hi).1
  rw [← List.drop_eq_getElem_cons h]
  conv => lhs; rw [← List.take_append_drop (place p t i - i) (t.drop i), List.drop_drop]
  congr 2; omega

theorem split_place {p : UInt8 → Bool} {t : Bytes} {i : Nat} (hi : i ≤ t.length) :
    (t.drop i).splitOnP p = (t.drop i).take (place p t i - i) ::
      if place p t i < t.length then (t.drop (place p t i + 1)).splitOnP p else [] := by
  split
  · rename_i h
    conv => lhs; rw [cut_place hi h]
    exact List.splitOnP_append_cons_of_forall_mem before_place _ (place_holds h) _
  · rename_i h
    have all : (t.drop i).take (place p t i - i) = t.drop i := by
      apply List.take_of_length_le
      rw [List.length_drop]; omega
    have none := before_place (p := p) (t := t) (i := i)
    rw [all] at none ⊢
    exact List.splitOnP_eq_singleton none

/-! ## `text.split-from` and `text.lines` -/

/-- A test of a byte against one byte, as `text.byte-from` builds it. -/
theorem is_byte {decls : Decls} {dictionary : Dictionary} (sep : UInt8) :
    Tests decls dictionary (.cons (.push (int sep.toNat)) <| .cons (.prim (.eq .int)) .empty)
      (· == sep) 2 1 := by
  intro b below
  have : (b == sep) = decide ((b.toNat : Int) = sep.toNat) := by
    rw [Bool.eq_iff_iff]; simp [← UInt8.toNat_inj]; omega
  simp only [this]
  data_chain

theorem split_from_rule (sep : UInt8) {t : Bytes} (hLength : InInt64 t.length) :
    ∀ (left i : Nat), i + left = t.length → ∀ (parts : List Bytes) below,
      RunsWithin gamma dictionary defaultCosts «text.split-from..std!!text».body
        (int i :: int sep.toNat :: text t :: texts parts :: below)
        (texts (parts ++ (t.drop i).splitOnP (· == sep)) :: below)
        (75 + 65 * left) (70 + 62 * left) := by
  intro left
  induction left using Nat.strongRecOn with
  | _ left ih =>
  intro i hi parts below
  have hp := place_le (· == sep) (show i ≤ t.length by omega)
  have hSplit := split_place (p := (· == sep)) (show i ≤ t.length by omega)
  have cut := fun {usage} below => place_where_rule (decls := types) (dictionary := dictionary) rfl
    (usage := usage) hLength left i hi ((is_byte sep).on t i) below
  generalize place (· == sep) t i = stop at hp hSplit cut
  have later := fun (h : stop < t.length) => ih (t.length - (stop + 1)) (by omega) (stop + 1)
    (by omega) (parts ++ [(t.drop i).take (stop - i)]) below
  rw [hSplit]
  simp only [InInt64] at hLength
  have call : RunsWithin gamma dictionary defaultCosts (.cons (.word "text.byte-from") .empty)
      (int i :: int sep.toNat :: text t :: int i :: int sep.toNat :: text t :: texts parts :: below)
      (int stop :: int i :: int sep.toNat :: text t :: texts parts :: below)
      (41 + 36 * (stop - i) + 1) (37 + 32 * (stop - i) + 1) := by
    refine (RunsWithin.word (gamma := gamma) (dictionary := dictionary)
      (name := "text.byte-from") rfl ?_)
    data_chain [(cut _).word (name := "text.place-where") rfl]
  by_cases h : stop < t.length
  · have later := later h
    rw [Int.natCast_add] at later
    simp only [h, if_true, texts, List.map_append, List.append_assoc, List.map_cons, List.map_nil,
      List.cons_append, List.nil_append] at later ⊢
    data_chain [call, later.word rfl]
  · simp only [h, if_false, texts, List.map_append, List.map_cons, List.map_nil]
    data_chain [call]

/-- `text.split-byte`: the parts between the bytes `sep`, one more than there are of them. -/
theorem split_byte_rule (sep : UInt8) {t : Bytes} (hLength : InInt64 t.length) (below : Stack) :
    RunsWithin gamma dictionary defaultCosts «text.split-byte».body
      (int sep.toNat :: text t :: below) (texts (t.splitOnP (· == sep)) :: below)
      (87 + 65 * t.length) (80 + 62 * t.length) := by
  have := split_from_rule sep hLength t.length 0 (by omega) [] below
  simp only [List.nil_append, List.drop_zero] at this
  data_chain [this.word rfl]

/-- The lines of a text. A newline ends a line, and the last line need not have one. -/
def linesOf (t : Bytes) : List Bytes :=
  if t = [] then []
  else (if t.getLast? = some 10 then t.dropLast else t).splitOnP (· == 10)

theorem lines_rule {t : Bytes} (hLength : InInt64 t.length) (below : Stack) :
    RunsWithin gamma dictionary defaultCosts «text.lines».body (text t :: below)
      (texts (linesOf t) :: below) (150 + 65 * t.length) (143 + 62 * t.length) := by
  by_cases hEmpty : t = []
  · subst hEmpty
    simp only [linesOf, if_true]
    data_chain
  · have hPos : 0 < t.length := List.length_pos_iff.mpr hEmpty
    simp only [InInt64] at hLength
    have last : t.getLast? = some 10 ↔ (t.drop (t.length - 1)).take 1 = [10] := by
      rw [List.getLast?_eq_getElem?, List.drop_eq_getElem_cons (by omega),
        List.getElem?_eq_getElem (by omega)]
      simp only [Option.some.injEq, List.take_succ_cons, List.take_zero, List.cons.injEq, and_true]
    have ends : RunsWithin gamma dictionary defaultCosts
        (.cons (.word "text.ends-with?") .empty) (text [10] :: text t :: text t :: below)
        (bool (decide (t.getLast? = some 10)) :: text t :: below) 34 34 := by
      simp only [last]
      data_chain [(rfl : dictionary "text.ends-with?" = some _),
        (rfl : dictionary "text.holds-at?" = some _)]
      all_goals simp only [InInt64, show (([10] : Bytes).length : Int) = 1 from rfl] at *
      all_goals try omega
      rw [show ((t.length : Int) - 1).toNat = t.length - 1 by omega,
        show ((t.length : Int) - 1 + 1).toNat - (t.length - 1) = 1 by omega]
    have newline : dictionary "bytes.newline" = some _ := rfl
    simp only [linesOf, hEmpty, if_false]
    by_cases h : t.getLast? = some 10
    · have := split_byte_rule 10 (t := t.dropLast)
        (by simp only [InInt64, List.length_dropLast]; omega) below
      have cut : (t.drop (Int.toNat 0)).take (((t.length : Int) - 1).toNat - Int.toNat 0) =
          t.dropLast := by
        rw [List.dropLast_eq_take, show ((t.length : Int) - 1).toNat = t.length - 1 by omega]; rfl
      rw [List.length_dropLast, ← cut] at this
      simp only [h, if_true, decide_true] at ends ⊢
      rw [← cut]
      data_chain [ends, newline, this.word (name := "text.split-byte") rfl]
    · have := split_byte_rule 10 (t := t) (by simp only [InInt64]; omega) below
      simp only [h, if_false, decide_false] at ends ⊢
      data_chain [ends, newline, this.word (name := "text.split-byte") rfl]

/-- `lines` are the lines of `t`: none has a newline in it, and with one after each they
are `t`, or `t` with the newline that its last line lacked. The empty text has no lines. -/
structure Lines (t : Bytes) (lines : List Bytes) : Prop where
  whole : ∀ line ∈ lines, 10 ∉ line
  all : (lines.map (· ++ [10])).flatten =
    if t = [] ∨ t.getLast? = some 10 then t else t ++ [10]

theorem split_lines (t : Bytes) : Lines (t ++ [10]) (t.splitOnP (· == 10)) := by
  suffices ∀ (left i : Nat), i + left = t.length →
      (∀ line ∈ (t.drop i).splitOnP (· == 10), 10 ∉ line) ∧
        (((t.drop i).splitOnP (· == 10)).map (· ++ [10])).flatten = t.drop i ++ [10] by
    have := this t.length 0 (by omega)
    exact ⟨this.1, by simpa using this.2⟩
  intro left
  induction left using Nat.strongRecOn with
  | _ left ih =>
  intro i hi
  have hp := place_le (· == 10) (show i ≤ t.length by omega)
  have first : 10 ∉ (t.drop i).take (place (· == 10) t i - i) := fun h => by
    have := before_place 10 h
    simp at this
  rw [split_place (show i ≤ t.length by omega)]
  split
  · rename_i h
    have := ih (t.length - (place (· == 10) t i + 1)) (by omega)
      (place (· == 10) t i + 1) (by omega)
    refine ⟨List.forall_mem_cons.mpr ⟨first, this.1⟩, ?_⟩
    rw [List.map_cons, List.flatten_cons, this.2]
    conv => rhs; rw [cut_place (by omega) h]
    have here := place_holds h
    simp only [beq_iff_eq] at here
    simp [here]
  · rename_i h
    refine ⟨by simpa using first, ?_⟩
    rw [List.take_of_length_le (by rw [List.length_drop]; omega)]
    simp

theorem lines_linesOf (t : Bytes) : Lines t (linesOf t) := by
  unfold linesOf
  split
  · rename_i h; subst h; exact ⟨by simp, by simp⟩
  · rename_i h
    split
    · rename_i last
      obtain ⟨start, rfl⟩ := List.getLast?_eq_some_iff.mp last
      rw [List.dropLast_concat]
      exact split_lines start
    · rename_i last
      have := split_lines t
      exact ⟨this.whole, by rw [this.all]; simp [h, last]⟩

/-! ## `text.words` -/

/-- Space, tab, carriage return and newline. -/
def isSpace (b : UInt8) : Bool := b == 32 || b == 9 || b == 13 || b == 10

/-- The longest runs of bytes that are not white space. -/
def wordsOf (t : Bytes) : List Bytes := (t.splitOnP isSpace).filter (· ≠ [])

theorem wordsOf_cons {b : UInt8} (hb : isSpace b = true) (t : Bytes) :
    wordsOf (b :: t) = wordsOf t := by
  have := List.splitOnP_append_cons_of_forall_mem (p := isSpace) (xs := []) (by simp) b hb t
  rw [List.nil_append] at this
  simp [wordsOf, this]

theorem wordsOf_append {space : Bytes} (h : ∀ b ∈ space, isSpace b = true) (t : Bytes) :
    wordsOf (space ++ t) = wordsOf t := by
  induction space with
  | nil => rfl
  | cons b space ih =>
    rw [List.cons_append, wordsOf_cons (h b (by simp)), ih fun b hb => h b (by simp [hb])]

theorem wordsOf_start {t : Bytes} {i : Nat} (hi : i ≤ t.length) :
    wordsOf (t.drop i) = wordsOf (t.drop (place (!isSpace ·) t i)) := by
  have hp := place_le (!isSpace ·) hi
  have := before_place (p := (!isSpace ·)) (t := t) (i := i)
  conv => lhs; rw [← List.take_append_drop (place (!isSpace ·) t i - i) (t.drop i)]
  rw [wordsOf_append (by simpa using this), List.drop_drop]
  congr 2; omega

theorem wordsOf_word {t : Bytes} {i : Nat} (hi : i < t.length) (hWord : isSpace t[i] = false) :
    i < place isSpace t i ∧ wordsOf (t.drop i) =
      (t.drop i).take (place isSpace t i - i) :: wordsOf (t.drop (place isSpace t i)) := by
  have hp := place_le isSpace (Nat.le_of_lt hi)
  have more : i < place isSpace t i := by
    simp only [place, List.drop_eq_getElem_cons hi, List.findIdx_cons, hWord, cond_false]; omega
  refine ⟨more, ?_⟩
  have some : (t.drop i).take (place isSpace t i - i) ≠ [] := by
    intro h
    have := congrArg List.length h
    simp only [List.length_take, List.length_drop, List.length_nil] at this
    omega
  have cut := split_place (p := isSpace) (Nat.le_of_lt hi)
  conv => lhs; rw [wordsOf, cut]
  rw [List.filter_cons_of_pos (by simpa using some)]
  congr 1
  split
  · rename_i h
    rw [List.drop_eq_getElem_cons h, wordsOf_cons (place_holds h)]; rfl
  · rename_i h
    rw [List.drop_eq_nil_of_le (by omega)]; rfl

/-- `words` are the words of `t`: white space, a word, and so on. A word is not empty, has
no white space in it, and ends with the text or before white space. -/
def Words (t : Bytes) : List Bytes → Prop
  | [] => ∀ b ∈ t, isSpace b = true
  | word :: words => ∃ gap rest, t = gap ++ (word ++ rest) ∧ (∀ b ∈ gap, isSpace b = true) ∧
      word ≠ [] ∧ (∀ b ∈ word, isSpace b = false) ∧ (∀ b ∈ rest.head?, isSpace b = true) ∧
      Words rest words

theorem words_wordsOf (t : Bytes) : Words t (wordsOf t) := by
  suffices ∀ (left i : Nat), i + left = t.length → Words (t.drop i) (wordsOf (t.drop i)) by
    simpa using this t.length 0 (by omega)
  intro left
  induction left using Nat.strongRecOn with
  | _ left ih =>
  intro i hi
  have hs := place_le (!isSpace ·) (show i ≤ t.length by omega)
  have gap := before_place (p := (!isSpace ·)) (t := t) (i := i)
  have holds := place_holds (p := (!isSpace ·)) (t := t) (i := i)
  rw [wordsOf_start (show i ≤ t.length by omega)]
  have cut : t.drop i = (t.drop i).take (place (!isSpace ·) t i - i) ++
      t.drop (place (!isSpace ·) t i) := by
    conv =>
      lhs; rw [← List.take_append_drop (place (!isSpace ·) t i - i) (t.drop i), List.drop_drop]
    congr 2; omega
  generalize place (!isSpace ·) t i = s at *
  simp only [Bool.not_eq_eq_eq_not, Bool.not_false, Bool.not_true] at gap holds
  by_cases h : s < t.length
  · obtain ⟨more, next⟩ := wordsOf_word h (holds h)
    have he := place_le isSpace (Nat.le_of_lt h)
    rw [next]
    refine ⟨_, t.drop (place isSpace t s), ?_, gap, ?_, before_place, ?_,
      ih (t.length - place isSpace t s) (by omega) _ (by omega)⟩
    · conv => lhs; rw [cut]
      congr 1
      conv => lhs; rw [← List.take_append_drop (place isSpace t s - s) (t.drop s), List.drop_drop]
      congr 2; omega
    · intro h
      have := congrArg List.length h
      simp only [List.length_take, List.length_drop, List.length_nil] at this
      omega
    · intro b hb
      rw [List.head?_drop] at hb
      obtain ⟨here, rfl⟩ := List.getElem?_eq_some_iff.mp hb
      exact place_holds here
  · rw [List.drop_eq_nil_of_le (show t.length ≤ s by omega)] at cut ⊢
    rw [cut, List.append_nil]
    exact gap

theorem is_space : Tests types dictionary (.cons (.word "bytes.space?") .empty) isSpace 21 21 := by
  intro b below
  have : isSpace b = decide ((((b.toNat : Int) = 32 ∨ (b.toNat : Int) = 9) ∨ (b.toNat : Int) = 13) ∨
      (b.toNat : Int) = 10) := by
    rw [Bool.eq_iff_iff]
    simp [isSpace, ← UInt8.toNat_inj]; omega
  rw [this]
  data_chain [(rfl : dictionary "bytes.space?" = some _),
    (rfl : dictionary "bytes.blank?" = some _),
    (rfl : dictionary "bytes.tab" = some _), (rfl : dictionary "bytes.carriage-return" = some _),
    (rfl : dictionary "bytes.newline" = some _)]

theorem is_word : Tests types dictionary
    (.cons (.word "bytes.space?") <| .cons (.prim (.bool .not)) .empty) (!isSpace ·) 22 22 := by
  intro b below
  data_chain [is_space b _]

theorem words_from_rule {t : Bytes} (hLength : InInt64 t.length) :
    ∀ (left i : Nat), i + left = t.length → ∀ (parts : List Bytes) below,
      RunsWithin gamma dictionary defaultCosts «text.words-from..std!!text».body
        (int i :: text t :: texts parts :: below)
        (texts (parts ++ wordsOf (t.drop i)) :: below) (75 + 190 * left) (72 + 180 * left) := by
  intro left
  induction left using Nat.strongRecOn with
  | _ left ih =>
  intro i hi parts below
  have hi' : i ≤ t.length := by omega
  have hs := place_le (!isSpace ·) hi'
  have skip := wordsOf_start hi'
  have start := fun {usage} => place_where_rule (decls := types) (dictionary := dictionary) rfl
    (usage := usage) hLength left i hi (is_word.on t i)
  have atStart := place_holds (p := (!isSpace ·)) (t := t) (i := i)
  generalize place (!isSpace ·) t i = s at hs skip start atStart
  rw [skip]
  by_cases h : s < t.length
  · have hWord : isSpace t[s] = false := by simpa using atStart h
    have hp := place_le isSpace (Nat.le_of_lt h)
    obtain ⟨more, next⟩ := wordsOf_word h hWord
    have stop := fun {usage} => place_where_rule (decls := types) (dictionary := dictionary) rfl
      (usage := usage) hLength (t.length - s) s (by omega) (is_space.on t s)
    generalize place isSpace t s = e at hp more next stop
    have later := ih (t.length - e) (by omega) e (by omega)
      (parts ++ [(t.drop s).take (e - s)]) below
    rw [next]
    simp only [texts, List.map_append, List.append_assoc, List.map_cons, List.map_nil,
      List.cons_append, List.nil_append] at later ⊢
    simp only [InInt64] at hLength
    data_chain [(start _).word (name := "text.place-where") rfl,
      (stop _).word (name := "text.place-where") rfl, later.word rfl]
  · have : s = t.length := by omega
    subst this
    rw [List.drop_length, show wordsOf [] = [] from rfl, List.append_nil]
    simp only [InInt64] at hLength
    data_chain [(start _).word (name := "text.place-where") rfl]

theorem words_rule {t : Bytes} (hLength : InInt64 t.length) (below : Stack) :
    RunsWithin gamma dictionary defaultCosts «text.words».body (text t :: below)
      (texts (wordsOf t) :: below) (83 + 190 * t.length) (79 + 180 * t.length) := by
  have := words_from_rule hLength t.length 0 (by omega) [] below
  simp only [List.nil_append, List.drop_zero] at this
  data_chain [this.word rfl]

/-! ## The contracts -/

/-- `text.lines` leaves the lines of a text. The bounds are close for a text of empty lines. -/
def linesContract : WordContract where
  Args := Bytes
  pre t := t.length < 2 ^ 63
  input t := [text t]
  output t := [texts (linesOf t)]
  steps t := 150 + 65 * t.length
  cost t := 143 + 62 * t.length
  witness := ⟨[], by decide⟩
  property t left := ∃ lines, left = [texts lines] ∧ Lines t lines
  property_holds t _ := ⟨_, rfl, lines_linesOf t⟩

theorem lines_contract : linesContract.Holds gamma dictionary defaultCosts «text.lines».body :=
  fun t below h => lines_rule (by simp only [linesContract] at h; simp only [InInt64]; omega) below

/-- `text.words` leaves the words of a text. The bounds are loose. -/
def wordsContract : WordContract where
  Args := Bytes
  pre t := t.length < 2 ^ 63
  input t := [text t]
  output t := [texts (wordsOf t)]
  steps t := 83 + 190 * t.length
  cost t := 79 + 180 * t.length
  witness := ⟨[], by decide⟩
  property t left := ∃ words, left = [texts words] ∧ Words t words
  property_holds t _ := ⟨_, rfl, words_wordsOf t⟩

theorem words_contract : wordsContract.Holds gamma dictionary defaultCosts «text.words».body :=
  fun t below h => words_rule (by simp only [wordsContract] at h; simp only [InInt64]; omega) below

/-! ## On the target -/

theorem dictionary_bodies :
    ∀ p ∈ exportPrograms words, ∃ e, dictionary p.1 = some e ∧ e.body = p.2 := by
  intro p hp
  obtain ⟨⟨name, body, _⟩, hw, rfl⟩ := List.mem_map.mp hp
  simp only [words, List.mem_cons, List.not_mem_nil, or_false] at hw
  repeat (rcases hw with hw | hw; · cases hw; exact ⟨_, rfl, rfl⟩)
  cases hw; exact ⟨_, rfl, rfl⟩

theorem lines_target : TargetHolds linesContract (exportPrograms words) "text.lines" types :=
  targetHolds_of_holds lines_contract dictionary_bodies (by simp [exportPrograms, words])

theorem words_target : TargetHolds wordsContract (exportPrograms words) "text.words" types :=
  targetHolds_of_holds words_contract dictionary_bodies (by simp [exportPrograms, words])

end Firth.Proofs.Stdlib.Text
