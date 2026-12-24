import exports.Tools.Inventory
import Firth.SequenceLogic
import proofs.Stdlib.Map
import proofs.Stdlib.Decimal
import proofs.Tools.Batch

/-!
# The library's words and the batch, inside the `inventory` tool

The proofs of `text.lines`, `text.words`, `decimal.show`, `decimal.parse` and
`batch.allocate` are about each file compiled by itself. The tool's program has the same
bodies and declarations under the same names, so they hold in it too.
-/

namespace Firth.Proofs.Tools.Inventory
section
open Firth.Interpreter Firth.Logic Firth.Exports.Tools.Inventory

theorem decimal_types : DeclsExtend types Firth.Exports.Stdlib.Decimal.types := .of_all (by decide)
theorem batch_types : DeclsExtend types Firth.Exports.Tools.InventoryBatch.types := .of_all
    (by decide)
set_option maxHeartbeats 4000000 in
theorem decimal_words : DictionaryExtends dictionary Firth.Exports.Stdlib.Decimal.dictionary := by
  intro name entry h
  unfold Firth.Exports.Stdlib.Decimal.dictionary at h
  split at h <;> first | (cases h; rfl) | cases h
set_option maxHeartbeats 4000000 in
theorem batch_words : DictionaryExtends dictionary Firth.Exports.Tools.InventoryBatch.dictionary :=
    by
  intro name entry h
  unfold Firth.Exports.Tools.InventoryBatch.dictionary at h
  split at h <;> first | (cases h; rfl) | cases h
theorem text_types : DeclsExtend types Firth.Exports.Stdlib.Text.types := .of_all (by decide)
set_option maxHeartbeats 4000000 in
theorem text_words : DictionaryExtends dictionary Firth.Exports.Stdlib.Text.dictionary := by
  intro name entry h
  unfold Firth.Exports.Stdlib.Text.dictionary at h
  split at h <;> first | (cases h; rfl) | cases h

end

section
open Firth.Interpreter Firth.Logic Firth.MapModel Firth.Exports.Tools.Inventory
open Firth.Proofs.Stdlib.Text (linesOf wordsOf)
open Firth.Proofs.Stdlib.Decimal (showOf digits parseOf)

abbrev Bytes := List UInt8

/-- A bound on a run of this program. -/
abbrev RW (program : Program) (before after : Stack) (steps cost : Nat) : Prop :=
  RunsWithin gamma dictionary defaultCosts program before after steps cost

/-- A bound on a call of a word. -/
abbrev Call (word : String) (before after : Stack) (steps cost : Nat) : Prop :=
  ∀ below, RW (.cons (.word word) .empty) (before ++ below) (after ++ below) steps cost

abbrev int (value : Int) : Value := .literal (.int value)
abbrev text (bytes : Bytes) : Value := .literal (.text bytes)
abbrev bool (value : Bool) : Value := .literal (.bool value)
abbrev texts (parts : List Bytes) : Value := .literal (.seq .text (parts.map .text))

/-! ## The library's words -/

theorem lines_call {t : Bytes} (h : t.length < 2 ^ 63) :
    Call "text.lines" [text t] [texts (linesOf t)] (151 + 65 * t.length) (144 + 62 * t.length) :=
  fun below => by
    have := (Stdlib.Text.lines_contract.imported text_types text_words) t below h
    exact (this.word «text.lines».entry).weaken
      (by simp only [Stdlib.Text.linesContract]; omega)
      (by simp only [Stdlib.Text.linesContract]; omega)

theorem words_call {t : Bytes} (h : t.length < 2 ^ 63) :
    Call "text.words" [text t] [texts (wordsOf t)] (84 + 190 * t.length) (80 + 180 * t.length) :=
  fun below => by
    have := (Stdlib.Text.words_contract.imported text_types text_words) t below h
    exact (this.word «text.words».entry).weaken
      (by simp only [Stdlib.Text.wordsContract]; omega)
      (by simp only [Stdlib.Text.wordsContract]; omega)

theorem digits_length (m : Nat) (h : m ≤ 2 ^ 63) : (digits m).length ≤ 19 := by
  suffices ∀ k m, m < 10 ^ (k + 1) → (digits m).length ≤ k + 1 from this 18 m (by omega)
  intro k
  induction k with
  | zero => intro m h; unfold digits; simp [show m < 10 by omega]
  | succ k ih =>
    intro m h
    unfold digits
    split
    · simp
    · have := ih (m / 10) (by omega)
      simp only [List.length_append, List.length_cons, List.length_nil]
      omega

theorem show_call {n : Int} (h : InInt64 n) :
    Call "decimal.show" [int n] [text (showOf n)] 773 773 := fun below => by
  have := (Stdlib.Decimal.show_contract.imported decimal_types decimal_words) n below h
  have d := digits_length n.natAbs (by simp only [InInt64] at h; omega)
  exact (this.word «decimal.show».entry).weaken
    (by simp only [Stdlib.Decimal.showContract]; omega)
    (by simp only [Stdlib.Decimal.showContract]; omega)

theorem parse_call {t : Bytes} (h : t.length < 2 ^ 63) :
    Call "decimal.parse" [text t] [.literal (parseOf t).literal] (301 + 100 * t.length)
      (301 + 100 * t.length) := fun below => by
  have := (Stdlib.Decimal.parse_contract.imported decimal_types decimal_words) t below h
  exact (this.word «decimal.parse».entry).weaken
    (by simp only [Stdlib.Decimal.parseContract]; omega)
    (by simp only [Stdlib.Decimal.parseContract]; omega)

/-- The instance of the map, whose names are those in `map.firth` compiled by itself. -/
abbrev names := Stdlib.Map.names

theorem map_types : Logic.Map.Types types names := ⟨rfl, rfl, rfl, rfl, rfl⟩
theorem map_words : Logic.Map.Words dictionary names :=
  ⟨⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩,
    ⟨_, rfl⟩⟩

end

end Firth.Proofs.Tools.Inventory
