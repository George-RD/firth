import proofs.Tools.Inventory.Words

/-!
# The fields of a line

`reading.firth` takes a field for a name or for a number. `nameField` and `numberOf` say
which ones it takes, and `Meaning.lean` that they are those of `SPEC.md`.
-/

namespace Firth.Proofs.Tools.Inventory
open Firth.Interpreter Firth.Logic Firth.MapModel Firth.Exports.Tools.Inventory
open Firth.Logic.Seq (outcome)
open Firth.Proofs.Stdlib.Decimal (parseOf)

/-! ## Fields -/

/-- A letter, a digit, `_` or `-`. -/
def nameByte (b : UInt8) : Bool :=
  (65 ≤ b && b ≤ 90) || (97 ≤ b && b ≤ 122) || (48 ≤ b && b ≤ 57) || b == 95 || b == 45

theorem name_byte (b : UInt8) :
    Call "read.name-byte?..examples!tools!inventory!reading" [int b.toNat] [bool (nameByte b)]
      70 70 := fun below => by
  data_chain [«read.name-byte?..examples!tools!inventory!reading».entry,
    «bytes.letter?».entry, «bytes.digit?».entry, «bytes.between?».entry]
  simp only [List.cons_append, List.nil_append, List.cons.injEq, Value.literal.injEq,
    Literal.bool.injEq]
  refine ⟨?_, rfl⟩
  rw [Bool.eq_iff_iff]
  simp [nameByte, ← UInt8.toNat_inj, UInt8.le_iff_toNat_le]
  omega

/-- What `name?` asks of a field, which is never empty. -/
def nameField (field : Bytes) : Bool := decide (field.length ≤ 32) && field.all nameByte

theorem name_field {field : Bytes} (h : field.length < 2 ^ 63) :
    Call "read.name?..examples!tools!inventory!reading" [text field] [bool (nameField field)]
      4000 4000 := fun below => by
  have all := fun {usage} below => Seq.all_rule (decls := types) (dictionary := dictionary)
    (element := .int) rfl (any := "seq.any?[Int]")
    (index := "seq.index-from..std!!sequence[Int]") rfl rfl
    (f := .cons (.word "read.name-byte?..examples!tools!inventory!reading") .empty)
    (usage := usage) (xs := field.map fun b => .int b.toNat)
    (by simp only [InInt64, List.length_map]; omega)
    (p := fun | .int n => nameByte (UInt8.ofNat n.toNat) | _ => false)
    (steps := 70) (cost := 70) (by
      intro _ x hx _
      obtain ⟨b, -, rfl⟩ := List.mem_map.mp (List.mem_of_getElem? hx)
      simpa using name_byte b) below
  have values : field.map (fun b => Literal.int b.toNat) =
      (field.map fun b => (b.toNat : Int)).map .int := by rw [List.map_map]; rfl
  simp only [List.length_map, List.all_map, Function.comp_def, Int.toNat_natCast,
    UInt8.ofNat_toNat, values] at all
  replace all := fun {usage} below => (show RW _ (_ :: .literal (.intSeq _) :: _) _ _ _ from
    all (usage := usage) below)
  by_cases short : field.length ≤ 32
  · data_chain [«read.name?..examples!tools!inventory!reading».entry,
      (all _).word (name := "seq.all?[Int]") rfl]
    simp [nameField, short]
  · data_chain [«read.name?..examples!tools!inventory!reading».entry]
    simp [nameField, short]

/-- Whether a zero stands before other digits, after a `-` if there is one. -/
def leadingZero (field : Bytes) : Bool :=
  let digits := if field.head? = some 45 then field.tail else field
  decide (1 < digits.length) && digits.head? == some 48

theorem starts_minus {t : Bytes} (h : t.length < 2 ^ 63) :
    Call "text.starts-with?" [text [45], text t] [bool (decide (t.head? = some 45))] 30 30 :=
  fun below => by
    have one : ([45] : Bytes).length = 1 := rfl
    cases t with
    | nil =>
      have none : ([] : Bytes).length = 0 := rfl
      data_chain [«text.starts-with?».entry, «text.holds-at?».entry]
    | cons a t =>
      have more : (a :: t).length = t.length + 1 := rfl
      have start : ((a :: t).drop (0 : Int).toNat).take
          ((0 + (([45] : Bytes).length : Int)).toNat - (0 : Int).toNat) = [a] := rfl
      data_chain [«text.starts-with?».entry, «text.holds-at?».entry]
      all_goals simp_all

theorem leading_zero {field : Bytes} (h : field.length < 2 ^ 63) :
    Call "read.leading-zero?..examples!tools!inventory!reading" [text field]
      [bool (leadingZero field)] 80 80 := fun below => by
  have minus := starts_minus h
  match field with
  | [] =>
    have none : ([] : Bytes).length = 0 := rfl
    simp only [List.head?_nil, reduceCtorEq, decide_false] at minus
    data_chain [«read.leading-zero?..examples!tools!inventory!reading».entry, minus _]
  | [a] =>
    have none : ([a] : Bytes).length = 1 := rfl
    simp only [List.head?_cons, Option.some.injEq] at minus
    by_cases ha : a = 45
    · subst ha
      simp only [decide_true] at minus
      data_chain [«read.leading-zero?..examples!tools!inventory!reading».entry, minus _]
    · simp only [ha, decide_false] at minus
      data_chain [«read.leading-zero?..examples!tools!inventory!reading».entry, minus _]
      simp [leadingZero, ha]
  | a :: b :: rest =>
    have more : (a :: b :: rest).length = rest.length + 2 := rfl
    simp only [List.head?_cons, Option.some.injEq] at minus
    have zero (c : UInt8) : ((c.toNat : Int) = 48) = (c = 48) := by
      rw [← UInt8.toNat_inj, eq_iff_iff]; show _ ↔ c.toNat = 48; omega
    by_cases ha : a = 45
    · subst ha
      have second : (45 :: b :: rest)[1]? = some b := rfl
      simp only [decide_true] at minus
      data_chain [«read.leading-zero?..examples!tools!inventory!reading».entry, minus _]
      · cases rest <;> simp_all [leadingZero]
        exact Bool.eq_iff_iff.mpr (by simp)
      · cases rest <;> simp_all [leadingZero]
        omega
    · have first : (a :: b :: rest)[0]? = some a := rfl
      simp only [ha, decide_false] at minus
      data_chain [«read.leading-zero?..examples!tools!inventory!reading».entry, minus _]
      simp [leadingZero, ha, zero]
      exact Bool.eq_iff_iff.mpr (by simp)

/-- The number that a field writes, or `none` when it is badly written. A number that no
`Int` holds is -1, which is out of every range as that one is. -/
def numberOf (field : Bytes) : Except Bytes Int :=
  if leadingZero field then .error "bad number".toUTF8.toList
  else match parseOf field with
    | .ok n => .ok n
    | .malformed => .error "bad number".toUTF8.toList
    | .tooLarge => .ok (-1)

abbrev intOrText : Except Bytes Int → Literal := outcome "Result(Int,Text)" .int .text

theorem badNumber : "bad number".toUTF8.toList = [98, 97, 100, 32, 110, 117, 109, 98, 101, 114] :=
    by
  decide +kernel

theorem whole_number {field : Bytes} (h : field.length < 2 ^ 63) :
    Call "read.whole-number..examples!tools!inventory!reading" [text field]
      [.literal (intOrText (numberOf field))] (450 + 100 * field.length)
      (450 + 100 * field.length) := fun below => by
  have zero := leading_zero h
  have parse := parse_call h
  unfold numberOf
  cases hz : leadingZero field with
  | true =>
    rw [hz] at zero
    simp only [if_true, badNumber]
    data_chain [«read.whole-number..examples!tools!inventory!reading».entry, zero _]
  | false =>
    rw [hz] at zero
    simp only [Bool.false_eq_true, if_false]
    cases hp : parseOf field with
    | ok n =>
      rw [hp] at parse
      simp only [Stdlib.Decimal.Read.literal] at parse
      data_chain [«read.whole-number..examples!tools!inventory!reading».entry, zero _, parse _]
    | malformed =>
      rw [hp] at parse
      simp only [Stdlib.Decimal.Read.literal] at parse
      simp only [badNumber]
      data_chain [«read.whole-number..examples!tools!inventory!reading».entry, zero _, parse _]
    | tooLarge =>
      rw [hp] at parse
      simp only [Stdlib.Decimal.Read.literal] at parse
      data_chain [«read.whole-number..examples!tools!inventory!reading».entry, zero _, parse _,
        «read.out-of-every-range..examples!tools!inventory!reading».entry]

end Firth.Proofs.Tools.Inventory
