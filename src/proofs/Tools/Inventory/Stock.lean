import proofs.Tools.Inventory.Fields

/-!
# How `inventory` reads the stock file

What `read.stock-file` leaves is `readStock`, a function on the bytes. Its costs are bounded
loosely: each line is taken to be as long as the file.
-/

namespace Firth.Proofs.Tools.Inventory
section
open Firth.Interpreter Firth.Logic Firth.MapModel Firth.Exports.Tools.Inventory
open Firth.Logic.Seq (outcome)
open Firth.Logic.Map (textBefore Valid)
open Firth.Proofs.Stdlib.Decimal (showOf)

/-! ## The stock file -/

/-- What is wrong, as `problem.firth` has it: a code, a source, a line and a text. -/
structure Problem where
  code : Fin 3
  source : Fin 2
  line : Int
  what : Bytes

def Problem.literal (p : Problem) : Literal :=
  .node "Problem" 0 [.node "Code" p.code [], .node "Source" p.source [], .int p.line, .text p.what]

/-- `badly-written` -/
def badly (source : Fin 2) (line : Int) (what : Bytes) : Problem := ⟨0, source, line, what⟩

/-- A line of the stock file. -/
structure Good where
  name : Bytes
  available : Int
  line : Int

def Good.literal (p : Good) : Literal := .node "Product" 0
    [.text p.name, .int p.available, .int p.line]

/-- The products so far, and the place of each by its name. -/
structure Stock where
  products : List Good
  places : Tree Literal Literal

def Stock.literal (s : Stock) : Literal :=
  .node "Stock" 0 [.seq (.named "Product") (s.products.map (·.literal)), Logic.Map.literal names
      s.places]

/-- The place of the first product with a name. -/
def placeOf (products : List Good) (name : Bytes) : Option Nat :=
  products.findIdx? (·.name = name)

/-- `places` has the place of each product by its name, the names differ, and the lines are
`Int`s. -/
structure Stock.Ok (s : Stock) : Prop where
  valid : Valid names s.places
  size : s.places.size ≤ s.products.length
  find : ∀ name, s.places.get textBefore (.text name) =
    (placeOf s.products name).map fun i : Nat => .int i
  lines : ∀ p ∈ s.products, InInt64 p.line

/-- `log2` of the greatest size the map of `n` products can have. -/
abbrev depth (n : Nat) : Nat := (n + 1).log2

theorem log2_mono {a b : Nat} (h : a ≤ b) : a.log2 ≤ b.log2 := by
  by_cases ha : a = 0
  · simp [ha]
  · exact (Nat.le_log2 (by omega)).mpr (Nat.le_trans (Nat.log2_self_le ha) h)

theorem map_type (m : Tree Literal Literal) :
    (Logic.Map.literal names m).dataType = .named "Map(Text,Int)" := by cases m <;> rfl

theorem find_product {s : Stock} (ok : s.Ok) (name : Bytes) :
    Call "read.find-product..examples!tools!inventory!reading" [text name, .literal s.literal]
      [.literal (Seq.optional "Option(Int)" ((placeOf s.products name).map fun i : Nat => .int i))]
      (80 + 114 * depth s.products.length) (80 + 114 * depth s.products.length) := fun below => by
  have get := Logic.Map.get_text_rule map_types map_words ok.valid name below
  have small := log2_mono (show s.places.size + 1 ≤ s.products.length + 1 by have := ok.size; omega)
  rw [ok.find] at get
  have same : ∀ o : Option Literal, Logic.Map.optional names o = Seq.optional "Option(Int)" o := by
    rintro (_ | _) <;> rfl
  rw [same] at get
  unfold depth
  simp only [Stock.literal]
  data_chain [«read.find-product..examples!tools!inventory!reading».entry,
    get.word (name := "map.get[Int]") rfl]

/-- `put-product` -/
def Stock.put (s : Stock) (p : Good) : Stock :=
  ⟨s.products ++ [p], s.places.put textBefore (.text p.name) (.int s.products.length)⟩

theorem put_product {s : Stock} (ok : s.Ok) (h : s.products.length < 2 ^ 63) (p : Good) :
    Call "read.put-product..examples!tools!inventory!reading"
        [.literal p.literal, .literal s.literal]
      [.literal (s.put p).literal]
      (530 + 852 * depth s.products.length) (530 + 852 * depth s.products.length) := fun below => by
  have put := fun below => Logic.Map.put_text_rule map_types map_words rfl ok.valid p.name
    (value := .int (s.products.map (·.literal)).length) rfl below
  have small := log2_mono (show s.places.size + 1 ≤ s.products.length + 1 by have := ok.size; omega)
  have hl : (s.products.map (·.literal)).length = s.products.length := List.length_map ..
  unfold depth
  have hp : p.literal = .node "Product" 0 [.text p.name, .int p.available, .int p.line] := rfl
  simp only [Stock.literal, Stock.put, List.map_append, List.map_cons, List.map_nil, ← hl, hp]
  data_chain [«read.put-product..examples!tools!inventory!reading».entry,
    (put _).word (name := "map.put[Int]") rfl]
  · rw [hl]; omega
  · rw [hl]; omega
  · simp only [List.map_cons, map_type]; rfl

theorem placeOf_append {products : List Good} {p : Good} (new : placeOf products p.name = none)
    (name : Bytes) : placeOf (products ++ [p]) name =
      if p.name = name then some products.length else placeOf products name := by
  unfold placeOf at *
  rw [List.findIdx?_append]
  by_cases h : p.name = name
  · subst h; simp [new]
  · simp [h]

theorem Stock.Ok.put {s : Stock} (ok : s.Ok) (h : s.products.length + 1 < 2 ^ 63) {p : Good}
    (new : placeOf s.products p.name = none) (line : InInt64 p.line) : (s.put p).Ok where
  valid := ok.valid.put rfl p.name rfl (by have := ok.size; omega)
  size := by
    have := ok.size
    have := Tree.size_put textBefore (.text p.name) (.int s.products.length) s.places
    simp only [Stock.put, List.length_append, List.length_cons, List.length_nil]
    omega
  find name := by
    simp only [Stock.put]
    rw [Tree.get_put Logic.Map.textOrder ⟨_, rfl⟩ ⟨_, rfl⟩ ok.valid.ordered, placeOf_append new]
    by_cases h : p.name = name
    · simp [h]
    · simp [h, show ¬ name = p.name from fun e => h e.symm, ok.find]
  lines q hq := by
    rcases List.mem_append.mp hq with hq | hq
    · exact ok.lines q hq
    · rw [List.mem_singleton.mp hq]; exact line


/-! ## A line of the stock file -/

abbrev productOrText : Except Bytes Good → Literal := outcome "Result(@Product,Text)" (·.literal)
    .text

/-- The text that begins the message about a second line for one product. -/
def repeatsLine : Bytes := "product repeats line ".toUTF8.toList

/-- `product-from`, for a line of two fields. -/
def productFrom (s : Stock) (name number : Bytes) (line : Int) : Except Bytes Good :=
  if nameField name then
    match placeOf s.products name with
    | some i => .error (repeatsLine ++ showOf ((s.products.map (·.line))[i]?.getD 0))
    | none => match numberOf number with
      | .ok n => .ok ⟨name, n, line⟩
      | .error what => .error what
  else .error "bad product name".toUTF8.toList

theorem repeatsLine_eq : repeatsLine = [112, 114, 111, 100, 117, 99, 116, 32, 114, 101, 112, 101,
    97, 116, 115, 32, 108, 105, 110, 101, 32] := by
  decide +kernel
theorem badProductName : "bad product name".toUTF8.toList =
    [98, 97, 100, 32, 112, 114, 111, 100, 117, 99, 116, 32, 110, 97, 109, 101] := by
  decide +kernel

theorem product_from {s : Stock} (ok : s.Ok) (_ : s.products.length < 2 ^ 63) {name number : Bytes}
    (hn : name.length < 2 ^ 63) (hb : number.length < 2 ^ 63) (line : Int) :
    Call "read.product-from..examples!tools!inventory!reading"
      [int line, texts [name, number], .literal s.literal]
      [.literal (productOrText (productFrom s name number line))]
      (6000 + 100 * number.length + 114 * depth s.products.length)
      (6000 + 100 * number.length + 114 * depth s.products.length) := fun below => by
  have named := name_field hn
  have found := find_product ok name
  have whole := whole_number hb
  have first : ([name, number].map Literal.text)[0]? = some (.text name) := rfl
  have second : ([name, number].map Literal.text)[1]? = some (.text number) := rfl
  unfold productFrom
  cases hName : nameField name with
  | false =>
    rw [hName] at named
    simp only [Bool.false_eq_true, if_false, badProductName]
    data_chain [«read.product-from..examples!tools!inventory!reading».entry, named _]
  | true =>
    rw [hName] at named
    simp only [if_true]
    cases hPlace : placeOf s.products name with
    | some i =>
      have hi : i < s.products.length := (List.findIdx?_eq_some_iff_findIdx_eq.mp hPlace).1
      have item : (s.products.map (·.literal))[i]? = some s.products[i].literal := by simp [hi]
      have shown := show_call (ok.lines _ (List.getElem_mem hi))
      have hp : s.products[i].literal = .node "Product" 0
        [.text s.products[i].name, .int s.products[i].available, .int s.products[i].line] := rfl
      have value : (s.products.map (·.line))[i]?.getD 0 = s.products[i].line := by simp [hi]
      rw [hPlace] at found
      simp only [Option.map_some, Seq.optional, hp] at found item
      simp only [value, repeatsLine_eq]
      simp only [Stock.literal] at found ⊢
      data_chain [«read.product-from..examples!tools!inventory!reading».entry, named _, found _,
        shown _]
    | none =>
      rw [hPlace] at found
      simp only [Option.map_none, Seq.optional] at found
      cases hNumber : numberOf number with
      | ok n =>
        rw [hNumber] at whole
        simp only [intOrText, outcome] at whole
        data_chain [«read.product-from..examples!tools!inventory!reading».entry, named _, found _,
          whole _, «result.map[Int,@Product,Text]».entry]
      | error what =>
        rw [hNumber] at whole
        simp only [intOrText, outcome] at whole
        data_chain [«read.product-from..examples!tools!inventory!reading».entry, named _, found _,
          whole _, «result.map[Int,@Product,Text]».entry]

end

section
open Firth.Interpreter Firth.Logic Firth.MapModel Firth.Exports.Tools.Inventory
open Firth.Logic.Seq (outcome tryAll)
open Firth.Proofs.Stdlib.Text (linesOf wordsOf isSpace)

/-! ## Lengths -/

theorem split_lengths (p : UInt8 → Bool) (t : Bytes) :
    ((t.splitOnP p).map (·.length + 1)).sum = t.length + 1 := by
  induction t with
  | nil => simp
  | cons b t ih =>
    rw [List.splitOnP_cons_eq_if_modifyHead]
    split
    · simp [ih]; omega
    · cases h : t.splitOnP p with
      | nil => exact absurd h (List.splitOnP_ne_nil _ _)
      | cons a rest => rw [h] at ih; simp at ih ⊢; omega

theorem le_sum {xs : List Nat} {x : Nat} (h : x ∈ xs) : x ≤ xs.sum := by
  induction xs with
  | nil => cases h
  | cons a xs ih =>
    rw [List.sum_cons]
    rcases List.mem_cons.mp h with rfl | h
    · omega
    · have := ih h; omega

theorem length_le_sum : ∀ (xs : List Bytes), xs.length ≤ (xs.map (·.length + 1)).sum
  | [] => Nat.le_refl _
  | x :: xs => by
    have := length_le_sum xs
    simp only [List.length_cons, List.map_cons, List.sum_cons]; omega

theorem length_lt_sum {part : Bytes} (some : part ≠ []) : ∀ {xs : List Bytes}, part ∈ xs →
    xs.length + 1 ≤ (xs.map (·.length + 1)).sum
  | x :: xs, h => by
    simp only [List.length_cons, List.map_cons, List.sum_cons]
    rcases List.mem_cons.mp h with rfl | h
    · have := length_le_sum xs
      have := List.length_pos_iff.mpr some
      omega
    · have := length_lt_sum some h; omega

theorem split_le (p : UInt8 → Bool) (t : Bytes) : (t.splitOnP p).length ≤ t.length + 1 :=
  split_lengths p t ▸ length_le_sum _

theorem split_part {p : UInt8 → Bool} {t x : Bytes} (h : x ∈ t.splitOnP p) :
    x.length ≤ t.length := by
  have := le_sum (List.mem_map_of_mem (f := (·.length + 1)) h)
  rw [split_lengths] at this
  exact Nat.le_of_succ_le_succ this

theorem lines_le (t : Bytes) : (linesOf t).length ≤ t.length := by
  unfold linesOf
  split
  · simp
  · rename_i some
    split
    · have := split_le (· == 10) t.dropLast
      have := List.length_pos_iff.mpr some
      rw [List.length_dropLast] at *; omega
    · rename_i last
      -- A part is not empty, or the text would end with a newline.
      have : ∃ part ∈ t.splitOnP (· == 10), part ≠ [] := by
        refine Classical.byContradiction fun none => last ?_
        have none : ∀ part ∈ t.splitOnP (· == 10), part = [] := by simpa using none
        have all := (Stdlib.Text.split_lines t).all
        simp only [List.getLast?_concat, or_true, if_true] at all
        have ten : ∀ b ∈ t ++ [10], b = 10 := by
          intro b hb
          rw [← all] at hb
          simp only [List.mem_flatten, List.mem_map] at hb
          obtain ⟨_, ⟨part, hp, rfl⟩, hb⟩ := hb
          rw [none part hp] at hb
          simpa using hb
        rw [List.getLast?_eq_some_getLast some]
        exact congrArg _ (ten _ (List.mem_append_left _ (List.getLast_mem some)))
      obtain ⟨part, hp, long⟩ := this
      have := length_lt_sum long hp
      rw [split_lengths] at this
      exact Nat.le_of_succ_le_succ this

theorem line_le {t line : Bytes} (h : line ∈ linesOf t) : line.length ≤ t.length := by
  unfold linesOf at h
  split at h
  · cases h
  · have := split_part h
    split at this
    · rw [List.length_dropLast] at this; omega
    · exact this

theorem word_le {t word : Bytes} (h : word ∈ wordsOf t) : word.length ≤ t.length :=
  split_part (List.mem_filter.mp h).1

theorem words_le (t : Bytes) : 2 * (wordsOf t).length ≤ t.length + 1 := by
  rw [← split_lengths isSpace t]
  unfold wordsOf
  induction t.splitOnP isSpace with
  | nil => simp
  | cons part parts ih =>
    rw [List.filter_cons]
    cases part <;> simp at ih ⊢ <;> omega

theorem word_some {t word : Bytes} (h : word ∈ wordsOf t) : word ≠ [] := by
  simpa using (List.mem_filter.mp h).2

/-! ## Reading line by line -/

def bytesOf : Literal → Bytes
  | .text t => t
  | _ => []

/-- `with-fields`: a line with no field changes nothing. Lines are numbered from 1. -/
def withFields {σ : Type} (add : σ → List Bytes → Int → Except Problem σ) (i : Nat) (s : σ)
    (line : Literal) : Except Problem σ :=
  match wordsOf (bytesOf line) with
  | [] => .ok s
  | fields => add s fields (i + 1)

/-- `each-line` -/
def eachLine {σ : Type} (add : σ → List Bytes → Int → Except Problem σ) (s : σ) (t : Bytes) :
    Except Problem σ :=
  tryAll (withFields add) 0 s ((linesOf t).map .text)

/-- The bodies of `with-fields` and `each-line`, of which the program has two instances. -/
def withFieldsBody (result : String) : Program :=
  .cons (.roll 2) <| .cons (.word "text.words") <| .cons .dup <| .cons (.prim (.seq .len .text)) <|
  .cons (.lit (.int 0)) <| .cons (.prim (.eq .int)) <|
  .cons (.quotation (.cons .drop <| .cons .drop <| .cons .drop <|
    .cons (.prim (.node .make result 0)) .empty)) <|
  .cons (.quotation (.cons (.roll 3) <| .cons .swap <| .cons (.roll 3) <| .cons (.lit (.int 1)) <|
    .cons (.prim (.int .add)) <| .cons (.roll 3) <| .cons .call .empty)) <|
  .cons .ifThenElse .empty

def eachLineBody (withFields tryFold : String) : Program :=
  .cons (.roll 2) <| .cons (.word "text.lines") <| .cons (.roll 2) <| .cons (.roll 2) <|
  .cons .quote <| .cons (.quotation (.cons (.word withFields) .empty)) <| .cons .compose <|
  .cons (.word tryFold) .empty

theorem problem_type (p : Problem) : p.literal.dataType = .named "Problem" := rfl

theorem each_line {σ : Type} {withName each fold self result : String} {good : DataType}
    {type₁ type₂ type₃ type₄ : WordType}
    (hWith : dictionary withName = some ⟨type₁, withFieldsBody result⟩)
    (hEach : dictionary each = some ⟨type₂, eachLineBody withName fold⟩)
    (hFold : dictionary fold = some ⟨type₃, Fold.fold self⟩)
    (hSelf : dictionary self = some ⟨type₄, Seq.tryFoldFrom .text result self⟩)
    (hOk : types.fields? result 0 = some [good])
    (hError : types.fields? result 1 = some [.named "Problem"])
    (declared : (DataType.named result).declared types = true)
    {state : σ → Literal} (stateTyped : ∀ s, (state s).dataType = good)
    {add : σ → List Bytes → Int → Except Problem σ} {invariant : Nat → σ → Prop}
    {f : Program} {usage : Usage} {t : Bytes} (h : t.length < 2 ^ 63) {steps cost : Nat}
    (skip : ∀ i s, invariant i s → invariant (i + 1) s)
    (hAdd : ∀ (i : Nat) line s, (linesOf t)[i]? = some line → wordsOf line ≠ [] → invariant i s →
      Callback gamma dictionary f [int (i + 1), texts (wordsOf line), .literal (state s)]
        [.literal (outcome result state (·.literal) (add s (wordsOf line) (i + 1)))] steps cost ∧
      ∀ s', add s (wordsOf line) (i + 1) = .ok s' → invariant (i + 1) s')
    {s : σ} (hs : invariant 0 s) :
    Call each [.quotation f usage, .literal (state s), text t]
      [.literal (outcome result state (·.literal) (eachLine add s t))]
      (200 + 65 * t.length + (220 + 190 * t.length + steps) * t.length)
      (200 + 65 * t.length + (220 + 190 * t.length + cost) * t.length) := fun below => by
  have count := lines_le t
  have all := fun {usage'} below => Seq.try_fold_rule (decls := types) (dictionary := dictionary)
    (element := .text) rfl hSelf hOk hError declared
    (f := (Program.cons (.push (.quotation f usage)) .empty).append (.cons (.word withName) .empty))
    (usage := usage') (xs := (linesOf t).map .text)
    (by simp only [InInt64, List.length_map]; omega) (state := state) (error := (·.literal))
    (step := withFields add) stateTyped problem_type (invariant := invariant)
    (steps := 120 + 190 * t.length + steps) (cost := 120 + 190 * t.length + cost) ?_ hs below
  · have lines := lines_call (t := t) (by omega)
    simp only [List.length_map] at all
    have room : (120 + 190 * t.length + steps + 90) * (linesOf t).length ≤
        (220 + 190 * t.length + steps) * t.length := Nat.mul_le_mul (by omega) count
    have room' : (120 + 190 * t.length + cost + 90) * (linesOf t).length ≤
        (220 + 190 * t.length + cost) * t.length := Nat.mul_le_mul (by omega) count
    rw [show ∀ x, 90 + (120 + 190 * t.length + x) = 120 + 190 * t.length + x + 90 by omega,
      show ∀ x, 90 + (120 + 190 * t.length + x) = 120 + 190 * t.length + x + 90 by omega] at all
    data_chain [hEach, lines _, (all _).word hFold]
  · intro i x s hx hs
    simp only [List.getElem?_map, Option.map_eq_some_iff] at hx
    obtain ⟨line, hLine, rfl⟩ := hx
    have small := line_le (List.mem_of_getElem? hLine)
    have hi : i < (linesOf t).length := (List.getElem?_eq_some_iff.mp hLine).1
    have words := words_call (t := line) (by omega)
    have few := words_le line
    have hl : ((wordsOf line).map Literal.text).length = (wordsOf line).length := List.length_map ..
    simp only [withFields, bytesOf]
    cases hw : wordsOf line with
    | nil =>
      rw [hw] at words hl
      have : InInt64 ((([] : List Bytes).map Literal.text).length : Int) := by decide
      refine ⟨fun below => ?_, fun s' h => by cases h; exact skip i s hs⟩
      have := stateTyped s
      simp only [List.cons_append, List.nil_append, Program.append, outcome]
      data_chain [hWith, words _]
    | cons word more =>
      obtain ⟨run, next⟩ := hAdd i line s hLine (by rw [hw]; simp) hs
      rw [hw] at run next words hl few
      refine ⟨fun below => ?_, next⟩
      have := run below
      simp only [List.cons_append, List.nil_append, Program.append]
      data_chain [hWith, words _, this]

end

section
open Firth.Interpreter Firth.Logic Firth.MapModel Firth.Exports.Tools.Inventory
open Firth.Logic.Seq (outcome tryAll)
open Firth.Proofs.Stdlib.Text (linesOf wordsOf)

/-- `add-product` -/
def addProduct (s : Stock) (fields : List Bytes) (line : Int) : Except Problem Stock :=
  match fields with
  | [name, number] => match productFrom s name number line with
    | .ok p => .ok (s.put p)
    | .error what => .error (badly 0 line what)
  | _ => .error (badly 0 line "expected 2 fields".toUTF8.toList)

theorem expectedTwo : "expected 2 fields".toUTF8.toList =
    [101, 120, 112, 101, 99, 116, 101, 100, 32, 50, 32, 102, 105, 101, 108, 100, 115] := by
  decide +kernel

abbrev stockOrProblem : Except Problem Stock → Literal :=
  outcome "Result(@Stock,@Problem)" (·.literal) (·.literal)

theorem badly_written (what : Bytes) (source : Fin 2) (line : Int) :
    Call "read.badly-written..examples!tools!inventory!reading"
      [int line, .literal (.node "Source" source []), text what]
      [.literal (badly source line what).literal] 30 30 := fun below => by
  data_chain [«read.badly-written..examples!tools!inventory!reading».entry]

theorem products_items (s : Stock) : s.literal = .node "Stock" 0
  [.seq (.named "Product") (s.products.map (·.literal)), Logic.Map.literal names s.places] := rfl

theorem product_name {s : Stock} {name number : Bytes} {line : Int} {p : Good}
    (h : productFrom s name number line = .ok p) :
    p.name = name ∧ p.line = line ∧ placeOf s.products name = none ∧ nameField name = true ∧
      numberOf number = .ok p.available := by
  unfold productFrom at h
  split at h
  · rename_i named
    split at h
    · cases h
    · rename_i place
      split at h
      · rename_i n number; cases h; exact ⟨rfl, rfl, place, named, number⟩
      · cases h
  · cases h

theorem add_product {s : Stock} (ok : s.Ok) (h : s.products.length + 1 < 2 ^ 63)
    {fields : List Bytes} {n : Nat} (hn : n < 2 ^ 63) (short : ∀ f ∈ fields, f.length ≤ n)
    (few : fields.length < 2 ^ 63) (line : Int) :
    Call "read.add-product..examples!tools!inventory!reading"
      [int line, texts fields, .literal s.literal]
      [.literal (stockOrProblem (addProduct s fields line))]
      (6800 + 100 * n + 966 * depth s.products.length)
      (6800 + 100 * n + 966 * depth s.products.length) := fun below => by
  have hl : (fields.map Literal.text).length = fields.length := List.length_map ..
  by_cases two : fields.length = 2
  · match fields, two with
    | [name, number], _ =>
      have long : ([name, number].map Literal.text).length = 2 := rfl
      have hName := short name (by simp)
      have hNumber := short number (by simp)
      have made := product_from ok (by omega) (name := name) (number := number) (by omega)
          (by omega) line
      simp only [addProduct]
      cases hp : productFrom s name number line with
      | ok p =>
        rw [hp] at made
        have put := put_product ok (by omega) p
        simp only [productOrText, outcome] at made
        data_chain [«read.add-product..examples!tools!inventory!reading».entry, made _,
          «result.map[@Product,@Stock,Text]».entry, put _,
              «result.map-error[@Stock,Text,@Problem]».entry]
      | error what =>
        rw [hp] at made
        simp only [productOrText, outcome] at made
        have bad := badly_written what 0 line
        data_chain [«read.add-product..examples!tools!inventory!reading».entry, made _,
          «result.map[@Product,@Stock,Text]».entry, «result.map-error[@Stock,Text,@Problem]».entry,
          bad _]
  · have other : addProduct s fields line =
        .error (badly 0 line "expected 2 fields".toUTF8.toList) := by
      unfold addProduct
      split
      · exact absurd rfl two
      · rfl
    rw [other, expectedTwo]
    have bad := badly_written [101, 120, 112, 101, 99, 116, 101, 100, 32, 50, 32, 102, 105, 101,
        108, 100, 115] 0 line
    data_chain [«read.add-product..examples!tools!inventory!reading».entry,
      «result.map[@Product,@Stock,Text]».entry, «result.map-error[@Stock,Text,@Problem]».entry,
      bad _]

/-- `stock-file` -/
def readStock (t : Bytes) : Except Problem Stock := eachLine addProduct ⟨[], .empty⟩ t

theorem empty_ok : Stock.Ok ⟨[], .empty⟩ where
  valid := Logic.Map.valid_empty _
  size := Nat.le_refl _
  find _ := rfl
  lines _ h := by cases h

/-- What is so of the stock after `i` lines. -/
def StockAt (i : Nat) (s : Stock) : Prop := s.Ok ∧ s.products.length ≤ i

theorem add_ok {i : Nat} {s s' : Stock} {fields : List Bytes} (hi : i + 1 < 2 ^ 63)
    (h : StockAt i s) (added : addProduct s fields (i + 1) = .ok s') : StockAt (i + 1) s' := by
  obtain ⟨ok, size⟩ := h
  unfold addProduct at added
  split at added
  · split at added
    · rename_i p hp
      cases added
      obtain ⟨hName, hLine, new, -⟩ := product_name hp
      refine ⟨ok.put (by omega) (by rw [hName]; exact new)
          (by rw [hLine]; simp only [InInt64]; omega), ?_⟩
      simp only [Stock.put, List.length_append, List.length_cons, List.length_nil]; omega
    · cases added
  · cases added

theorem stock_file {t : Bytes} (h : t.length < 2 ^ 63) :
    Call "read.stock-file" [text t] [.literal (stockOrProblem (readStock t))]
      (250 + 65 * t.length + (7100 + 290 * t.length + 966 * depth t.length) * t.length)
      (250 + 65 * t.length + (7100 + 290 * t.length + 966 * depth t.length) * t.length) :=
  fun below => by
    have count := lines_le t
    have each := fun {usage} => each_line
      (withName := "read.with-fields..examples!tools!inventory!reading[@Stock]")
      (each := "read.each-line..examples!tools!inventory!reading[@Stock]")
      (fold := "seq.try-fold[Text,@Stock,@Problem]")
      (self := "seq.try-fold-from..std!!sequence[Text,@Stock,@Problem]")
      (result := "Result(@Stock,@Problem)") rfl rfl rfl rfl rfl rfl rfl
      (state := Stock.literal) (fun _ => rfl) (add := addProduct) (invariant := StockAt)
      (f := .cons (.word "read.add-product..examples!tools!inventory!reading") .empty)
      (usage := usage) h (steps := 6800 + 100 * t.length + 966 * depth t.length)
      (cost := 6800 + 100 * t.length + 966 * depth t.length)
      (fun i s h => ⟨h.1, Nat.le_succ_of_le h.2⟩) ?_ (s := ⟨[], .empty⟩) ⟨empty_ok, Nat.le_refl _⟩
    · have start : (Stock.literal ⟨[], .empty⟩) = .node "Stock" 0
        [.seq (.named "Product") [], .node "Map(Text,Int)" 0 []] := rfl
      rw [start] at each
      have room : (220 + 190 * t.length + (6800 + 100 * t.length + 966 * depth t.length)) *
          t.length ≤
        (7100 + 290 * t.length + 966 * depth t.length) * t.length := Nat.mul_le_mul_right _
            (by omega)
      unfold readStock
      data_chain [«read.stock-file».entry, each _]
    · intro i line s hLine _ hs
      have hi : i < (linesOf t).length := (List.getElem?_eq_some_iff.mp hLine).1
      have small := line_le (List.mem_of_getElem? hLine)
      have words := words_le line
      refine ⟨fun below => ?_, fun s' => add_ok (by omega) hs⟩
      have deep := log2_mono (show s.products.length + 1 ≤ t.length + 1 by have := hs.2; omega)
      refine (add_product hs.1 (by have := hs.2; omega) h (fun f hf =>
        Nat.le_trans (word_le hf) small) (by omega) _ below).weaken ?_ ?_ <;>
      · unfold depth; omega

end

end Firth.Proofs.Tools.Inventory
