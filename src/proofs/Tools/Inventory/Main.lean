import proofs.Tools.Inventory.Report

/-!
# What `main` of `inventory` does

`mainOf` gives the status and the world after a run, for every world, and `main_body` that
the program does that, within `mainBound`. `Meaning.lean` says what it amounts to.
-/

namespace Firth.Proofs.Tools.Inventory
open Firth.Interpreter Firth.Logic Firth.MapModel Firth.Exports.Tools.Inventory
open Firth.Logic.Seq (outcome tryAll)
open Firth.Proofs.Stdlib.Decimal (showOf)
open Firth.Proofs.Stdlib.Text (linesOf wordsOf)
open Firth.Proofs.Tools.Batch (policy batchSteps batchCost)
open Firth.World (State)

/-! ## What holds of the parts -/

/-- `good` of the value or `bad` of the error, whichever there is. -/
def Ends {ε σ : Type} (good : σ → Prop) (bad : ε → Prop) : Except ε σ → Prop
  | .ok s => good s
  | .error e => bad e

theorem Ends.intro {ε σ : Type} {good : σ → Prop} {bad : ε → Prop} {r : Except ε σ}
    (h1 : ∀ s, r = .ok s → good s) (h2 : ∀ e, r = .error e → bad e) : Ends good bad r := by
  cases r with
  | ok s => exact h1 s rfl
  | error e => exact h2 e rfl

theorem tryAll_holds {σ ε : Type} {step : Nat → σ → Literal → Except ε σ} {n : Nat}
    {invariant : Nat → σ → Prop} {bad : ε → Prop}
    (next : ∀ i s x, i < n → invariant i s → Ends (fun s' => invariant (i + 1) s') (fun e => bad e)
        (step i s x)) :
    ∀ (xs : List Literal) (i : Nat) (s : σ), i + xs.length = n → invariant i s →
      Ends (fun s' => invariant n s') (fun e => bad e) (tryAll step i s xs)
  | [], i, s, hi, h => by
    obtain rfl : i = n := by simpa using hi
    exact h
  | x :: xs, i, s, hi, h => by
    rw [List.length_cons] at hi
    have one := next i s x (by omega) h
    unfold tryAll
    cases hs : step i s x with
    | ok s' => rw [hs] at one; exact tryAll_holds next xs (i + 1) s' (by omega) one
    | error e => rw [hs] at one; exact one

theorem eachLine_holds {σ : Type} {add : σ → List Bytes → Int → Except Problem σ}
    {invariant : Nat → σ → Prop} {t : Bytes} (h : t.length < 2 ^ 63)
    (skip : ∀ i s, invariant i s → invariant (i + 1) s)
    (next : ∀ (i : Nat) s fields, i + 1 < 2 ^ 63 → invariant i s →
      Ends (fun s' => invariant (i + 1) s') (fun e => InInt64 e.line) (add s fields (i + 1)))
    {s : σ} (hs : invariant 0 s) :
    Ends (fun s' => invariant (linesOf t).length s') (fun e => InInt64 e.line) (eachLine add s t)
        := by
  have count := lines_le t
  refine tryAll_holds (step := withFields add) (n := (linesOf t).length) ?_
    ((linesOf t).map .text) 0 s (by simp) hs
  intro i s x hi h
  unfold withFields
  split
  · exact skip i s h
  · exact next i s _ (by omega) h

theorem readStock_holds {t : Bytes} (h : t.length < 2 ^ 63) :
    Ends (fun s => s.Ok ∧ s.products.length ≤ t.length) (fun e => InInt64 e.line) (readStock t) :=
        by
  have := eachLine_holds (add := addProduct) (invariant := StockAt) h
    (fun i s h => ⟨h.1, Nat.le_succ_of_le h.2⟩) (by
      intro i s fields hi hs
      refine Ends.intro (fun _ heq => ?_) (fun _ heq => ?_)
      · exact add_ok hi hs heq
      · unfold addProduct at heq
        split at heq
        · split at heq
          · cases heq
          · cases heq; simp only [badly, InInt64]; omega
        · cases heq; simp only [badly, InInt64]; omega) (s := ⟨[], .empty⟩)
              ⟨empty_ok, Nat.le_refl _⟩
  unfold readStock
  refine Ends.intro (fun _ heq => ?_) (fun _ heq => ?_)
  · rw [heq] at this; exact ⟨this.1, Nat.le_trans this.2 (lines_le t)⟩
  · rw [heq] at this; exact this

theorem readOrders_holds (s : Stock) {t : Bytes} (h : t.length < 2 ^ 63) :
    Ends (fun o => OrdersAt s.products.length (linesOf t).length o) (fun e => InInt64 e.line)
        (readOrders s t) := by
  unfold readOrders
  exact eachLine_holds (add := addOrder s) (invariant := OrdersAt s.products.length) h
    (fun i s h => h.next) (by
      intro i o fields hi ho
      refine Ends.intro (fun _ heq => ?_) (fun _ heq => ?_)
      · exact addOrder_at hi ho heq
      · unfold addOrder at heq
        split at heq
        · split at heq
          · cases heq
          · cases heq; simp only [badly, InInt64]; omega
        · cases heq; simp only [badly, InInt64]; omega) (noOrders_at _)

theorem gather_ok : ∀ (results : List (Except Problem Got)) (done all : List Got),
    results.foldl gather (.ok done) = .ok all ↔ ∃ gots, results = gots.map .ok ∧ all = done ++ gots
  | [], done, all => by
    simp only [List.foldl_nil, Except.ok.injEq]
    exact ⟨fun h => ⟨[], rfl, by simp [h]⟩, fun ⟨gots, h, e⟩ => by
      cases gots with
      | nil => simp [e]
      | cons => cases h⟩
  | .ok g :: results, done, all => by
    rw [List.foldl_cons, gather, gather_ok results]
    constructor
    · rintro ⟨gots, rfl, rfl⟩; exact ⟨g :: gots, rfl, by simp⟩
    · rintro ⟨gots, h, rfl⟩
      cases gots with
      | nil => cases h
      | cons g' gots => cases h; exact ⟨gots, rfl, by simp⟩
  | .error e :: results, done, all => by
    rw [List.foldl_cons, gather]
    constructor
    · intro h
      exfalso
      have : ∀ (results : List (Except Problem Got)) e, results.foldl gather (.error e) ≠ .ok all
          := by
        intro results
        induction results with
        | nil => intro e h; cases h
        | cons r results ih => intro e; cases r <;> exact ih _
      exact this results e h
    · rintro ⟨gots, h, -⟩
      cases gots <;> cases h

theorem gather_error {results : List (Except Problem Got)}
    (h : ∀ e, .error e ∈ results → InInt64 e.line) {start : Except Problem (List Got)}
    (hs : ∀ e, start = .error e → InInt64 e.line) {e : Problem}
    (he : results.foldl gather start = .error e) : InInt64 e.line := by
  induction results generalizing start with
  | nil => exact hs e he
  | cons r results ih =>
    refine ih (fun e he => h e (by simp [he])) (start := gather start r) ?_ he
    intro e' he'
    cases start with
    | ok done =>
      cases r with
      | ok g => cases he'
      | error b => cases he'; exact h _ (by simp)
    | error a =>
      cases r with
      | ok g => cases he'; exact hs _ rfl
      | error b =>
        cases he'
        unfold Problem.first
        split
        · split
          · exact h _ (by simp)
          · exact hs _ rfl
        · split
          · exact h _ (by simp)
          · exact hs _ rfl

theorem allocateAll_ok {wholeOnly : Bool} {s : Stock} {o : Orders} {all : List Got} :
    allocateAll wholeOnly s o = .ok all ↔
      List.zipWith (allocateProduct wholeOnly) s.products o.batches = all.map .ok := by
  unfold allocateAll
  rw [gather_ok]
  exact ⟨fun ⟨gots, h, e⟩ => by rw [h, e]; rfl, fun h => ⟨all, h, rfl⟩⟩

theorem allocateAll_holds {wholeOnly : Bool} {s : Stock} {o : Orders} {n : Nat}
    (good : ∀ p ∈ s.products, InInt64 p.line) (ho : OrdersAt s.products.length n o) :
    Ends (fun all => AllOk s o all) (fun e => InInt64 e.line) (allocateAll wholeOnly s o) := by
  refine Ends.intro (fun all h => ?_) (fun e h => ?_)
  · have h := allocateAll_ok.mp h
    have same : all.length = s.products.length := by
      have := congrArg List.length h
      rw [List.length_zipWith, List.length_map, ho.batches] at this; omega
    have each : ∀ (i : Nat) (b : Batch), o.batches[i]? = some b → ∃ g, all[i]? = some g ∧ GotOk
        b.ids.length g := by
      intro i b hb
      have hi : i < s.products.length := ho.batches ▸ (List.getElem?_eq_some_iff.mp hb).1
      have at_ := congrArg (·[i]?) h
      have hg : all[i]? = some (all[i]'(by omega)) := List.getElem?_eq_getElem (by omega)
      simp only [List.getElem?_zipWith, List.getElem?_map, hb, List.getElem?_eq_getElem hi, hg,
        Option.map_some, Option.some.injEq] at at_
      exact ⟨_, hg, got_ok (ho.each b (List.mem_of_getElem? hb)).2.1 at_⟩
    refine ⟨same, fun p hp => ?_, fun g hg => ?_⟩
    · obtain ⟨b, hb, place⟩ := ho.placed p hp
      obtain ⟨g, hg, ok⟩ := each _ b hb
      exact ⟨g, _, hg, ok, place⟩
    · obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem hg
      have hb : o.batches[i]? = some (o.batches[i]'(by rw [ho.batches]; omega)) :=
        List.getElem?_eq_getElem _
      obtain ⟨g, hg, ok⟩ := each i _ hb
      rw [List.getElem?_eq_getElem hi] at hg
      cases hg; exact ok.left
  · refine gather_error (fun e he => ?_) (fun _ h => by cases h) h
    obtain ⟨i, hi, he⟩ := List.getElem_of_mem he
    simp only [List.getElem_zipWith] at he
    rw [List.length_zipWith] at hi
    have hp := good _ (List.getElem_mem (show i < s.products.length by omega))
    have hb := ho.each _ (List.getElem_mem (show i < o.batches.length by omega))
    have small : ∀ j : Nat, InInt64 (o.batches[i].lines[j]?.getD 0) := fun j => by
      cases hj : o.batches[i].lines[j]? with
      | none => simp only [Option.getD_none, InInt64]; omega
      | some l => exact hb.2.2.2 l (List.mem_of_getElem? hj)
    unfold allocateProduct at he
    split at he
    · cases he
    · cases he
      unfold explain
      split
      · exact hp
      · exact small _
      · exact small _
      · exact small _

/-! ## The tool -/

/-- `allocate` -/
def allocateTexts (wholeOnly : Bool) (stock orders : Bytes) : Except Problem Bytes :=
  match readStock stock with
  | .error e => .error e
  | .ok s => match readOrders s orders with
    | .error e => .error e
    | .ok o => match allocateAll wholeOnly s o with
      | .error e => .error e
      | .ok all => .ok (reportOf s o all)

abbrev textOrProblem : Except Problem Bytes → Literal :=
  outcome "Result(Text,@Problem)" .text (·.literal)

/-- The bound of `allocate` on a stock file of `a` bytes and orders of `b` bytes, where
`batch` bounds one batch of `b` orders. It is loose: it takes every byte for a line and
every product to have every order. -/
def allocateBound (batch a b : Nat) : Nat :=
  1100 + 65 * a + (7100 + 290 * a + 966 * depth a) * a + 65 * b + 60 * a +
    (9700 + 290 * b + 114 * depth a) * b + (1500 + batch) * a + 1050 * b + 1050 * a

theorem allocate_call (wholeOnly : Bool) {stock orders : Bytes} (hs : stock.length < 2 ^ 63)
    (ho : orders.length < 2 ^ 63) :
    Call "allocate" [text orders, text stock, .literal (policy wholeOnly)]
      [.literal (textOrProblem (allocateTexts wholeOnly stock orders))]
      (allocateBound (batchSteps orders.length) stock.length orders.length)
      (allocateBound (batchCost orders.length) stock.length orders.length) := fun below => by
  have read := stock_file hs
  have holds := readStock_holds hs
  unfold allocateTexts allocateBound
  cases h : readStock stock with
  | error e =>
    rw [h] at read
    simp only [outcome] at read ⊢
    data_chain [«allocate».entry, read _, «result.and-then[@Stock,Text,@Problem]».entry]
  | ok s =>
    rw [h] at read holds
    obtain ⟨ok, size⟩ := holds
    have list := order_list ok (by omega) ho
    have holds := readOrders_holds s ho
    have deep : depth s.products.length ≤ depth stock.length := log2_mono (by omega)
    have e1 : (9700 + 290 * orders.length + 114 * depth s.products.length) * orders.length ≤
      (9700 + 290 * orders.length + 114 * depth stock.length) * orders.length :=
      Nat.mul_le_mul_right _ (by omega)
    simp only [outcome] at read
    cases h : readOrders s orders with
    | error e =>
      rw [h] at list
      simp only [outcome, h] at list ⊢
      data_chain [«allocate».entry, read _, «result.and-then[@Stock,Text,@Problem]».entry, list _,
        «result.and-then[@Orders,Text,@Problem]».entry]
    | ok o =>
      rw [h] at list holds
      have lines := lines_le orders
      have all := allocate_all wholeOnly (n := orders.length) (s := s) (o := o) ho (by omega)
          holds.batches
        (fun b hb => ⟨by have := (holds.each b hb).1; omega, (holds.each b hb).2.1,
          (holds.each b hb).2.2.1, (holds.each b hb).2.2.2⟩)
      have e2 : (1500 + batchSteps orders.length) * s.products.length ≤
        (1500 + batchSteps orders.length) * stock.length := Nat.mul_le_mul_left _ size
      have e3 : (1500 + batchCost orders.length) * s.products.length ≤
        (1500 + batchCost orders.length) * stock.length := Nat.mul_le_mul_left _ size
      have holds' := allocateAll_holds (wholeOnly := wholeOnly) ok.lines holds
      have few := holds.size
      simp only [outcome] at list
      cases h : allocateAll wholeOnly s o with
      | error e =>
        rw [h] at all
        simp only [outcome] at all ⊢
        data_chain [«allocate».entry, read _, «result.and-then[@Stock,Text,@Problem]».entry, list _,
          «result.and-then[@Orders,Text,@Problem]».entry, all _,
          «result.map[Seq(@Allocation),Text,@Problem]».entry]
      | ok all' =>
        rw [h] at all holds'
        have report := report_of holds' (by omega) (by omega)
        simp only [outcome] at all ⊢
        data_chain [«allocate».entry, read _, «result.and-then[@Stock,Text,@Problem]».entry, list _,
          «result.and-then[@Orders,Text,@Problem]».entry, all _,
          «result.map[Seq(@Allocation),Text,@Problem]».entry, report _]

theorem allocateTexts_line {wholeOnly : Bool} {stock orders : Bytes} (hs : stock.length < 2 ^ 63)
    (ho : orders.length < 2 ^ 63) {e : Problem}
        (h : allocateTexts wholeOnly stock orders = .error e) :
    InInt64 e.line := by
  have holds := readStock_holds hs
  unfold allocateTexts at h
  split at h
  · rename_i h'; rw [h'] at holds; cases h; exact holds
  · rename_i s h'
    rw [h'] at holds
    have holds' := readOrders_holds s ho
    split at h
    · rename_i h'; rw [h'] at holds'; cases h; exact holds'
    · rename_i o h'
      rw [h'] at holds'
      have last := allocateAll_holds (wholeOnly := wholeOnly) holds.1.lines holds'
      split at h
      · rename_i h'; rw [h'] at last; cases h; exact last
      · cases h

/-- `problem.message` -/
def Problem.message (p : Problem) : Bytes :=
  (match p.code with
    | 0 => "invalid-input: ".toUTF8.toList
    | 1 => "invalid-range: ".toUTF8.toList
    | 2 => "duplicate-id: ".toUTF8.toList) ++
  (match p.source with
    | 0 => "stock line ".toUTF8.toList
    | 1 => "orders line ".toUTF8.toList) ++ showOf p.line ++ ": ".toUTF8.toList ++ p.what

theorem inputText : "invalid-input: ".toUTF8.toList =
    [105, 110, 118, 97, 108, 105, 100, 45, 105, 110, 112, 117, 116, 58, 32] := by decide +kernel
theorem rangeText : "invalid-range: ".toUTF8.toList =
    [105, 110, 118, 97, 108, 105, 100, 45, 114, 97, 110, 103, 101, 58, 32] := by decide +kernel
theorem duplicateText : "duplicate-id: ".toUTF8.toList =
    [100, 117, 112, 108, 105, 99, 97, 116, 101, 45, 105, 100, 58, 32] := by decide +kernel
theorem stockText : "stock line ".toUTF8.toList =
    [115, 116, 111, 99, 107, 32, 108, 105, 110, 101, 32] := by decide +kernel
theorem ordersText : "orders line ".toUTF8.toList =
    [111, 114, 100, 101, 114, 115, 32, 108, 105, 110, 101, 32] := by decide +kernel
theorem colonText : ": ".toUTF8.toList = [58, 32] := by decide +kernel

theorem problem_message {p : Problem} (h : InInt64 p.line) :
    Call "problem.message" [.literal p.literal] [text p.message] 900 900 := fun below => by
  have shown := show_call h
  obtain ⟨code, source, line, what⟩ := p
  match code, source with
  | 0, 0 | 0, 1 | 1, 0 | 1, 1 | 2, 0 | 2, 1 =>
    simp only [Problem.literal, Problem.message, inputText, rangeText, duplicateText, stockText,
      ordersText, colonText]
    data_chain [«problem.message».entry, shown _]

/-- What `fail` writes. -/
def failText (message : Bytes) : Bytes :=
  "inventory: ".toUTF8.toList ++ message ++ [10]

theorem inventoryText : "inventory: ".toUTF8.toList =
    [105, 110, 118, 101, 110, 116, 111, 114, 121, 58, 32] := by decide +kernel

theorem fail_call (world : State) (message : Bytes) (status : Int) :
    Call "fail" [int status, text message, .world world]
      [int status, .world (world.writeErr (failText message))] 30 30 := fun below => by
  rw [failText, inventoryText]
  data_chain [«fail».entry]

/-- `policy-named` -/
def policyNamed (word : Bytes) : Option Bool :=
  if word = "partial".toUTF8.toList then some false
  else if word = "all-or-nothing".toUTF8.toList then some true else none

theorem partialText : "partial".toUTF8.toList = [112, 97, 114, 116, 105, 97, 108] := by
    decide +kernel
theorem wholeText : "all-or-nothing".toUTF8.toList =
    [97, 108, 108, 45, 111, 114, 45, 110, 111, 116, 104, 105, 110, 103] := by decide +kernel

theorem policy_named (word : Bytes) :
    Call "policy-named" [text word] [.literal
        (Seq.optional "Option(@Policy)" ((policyNamed word).map policy))]
      40 40 := fun below => by
  rw [policyNamed, partialText, wholeText]
  by_cases h1 : word = [112, 97, 114, 116, 105, 97, 108]
  · rw [if_pos h1]
    simp only [Option.map_some, Seq.optional, policy]
    data_chain [«policy-named».entry]
  · rw [if_neg h1]
    by_cases h2 : word = [97, 108, 108, 45, 111, 114, 45, 110, 111, 116, 104, 105, 110, 103]
    · rw [if_pos h2]
      simp only [Option.map_some, Seq.optional, policy]
      data_chain [«policy-named».entry]
    · rw [if_neg h2]
      simp only [Option.map_none, Seq.optional]
      data_chain [«policy-named».entry]

theorem argument_call {world : State} {i : Int} {value : Bytes} {there : Bool}
    (h : world.arg i = (value, there)) :
    Call "argument" [int i, .world world] [text value, .world world] 5 5 := fun below => by
  have h1 : (world.arg i).1 = value := by rw [h]
  rw [← h1]
  data_chain [«argument».entry]

/-- What `with-stock-file` does: the status and the world after. -/
def withStockFile (wholeOnly : Bool) (file : Bytes) (world : State) : Int × State :=
  match world.readFile file with
  | (stock, true) => match allocateTexts wholeOnly stock world.stdin with
    | .ok out => (0, world.readAll.1.writeOut out)
    | .error e => (1, world.readAll.1.writeErr (failText e.message))
  | (_, false) => (3, world.writeErr (failText ("cannot read ".toUTF8.toList ++ file)))

theorem cannotText : "cannot read ".toUTF8.toList =
    [99, 97, 110, 110, 111, 116, 32, 114, 101, 97, 100, 32] := by decide +kernel

theorem with_stock_file (wholeOnly : Bool) {file : Bytes} {world : State}
    (hFile : (world.readFile file).1.length < 2 ^ 63) (hIn : world.stdin.length < 2 ^ 63) :
    Call "with-stock-file" [.literal (policy wholeOnly), text file, .world world]
      [int (withStockFile wholeOnly file world).1, .world (withStockFile wholeOnly file world).2]
      (1100 + allocateBound (batchSteps world.stdin.length) (world.readFile file).1.length
          world.stdin.length)
      (1100 + allocateBound (batchCost world.stdin.length) (world.readFile file).1.length
          world.stdin.length) :=
  fun below => by
    have call := allocate_call wholeOnly hFile hIn
    have bad := fun e => allocateTexts_line (wholeOnly := wholeOnly) hFile hIn (e := e)
    have cannot := fail_call world ([99, 97, 110, 110, 111, 116, 32, 114, 101, 97, 100, 32] ++
        file) 3
    unfold withStockFile
    rw [cannotText]
    have back : world.readFile file = ((world.readFile file).1, (world.readFile file).2) := rfl
    cases flag : (world.readFile file).2 with
    | false =>
      rw [flag] at back
      rw [back]
      data_chain [«with-stock-file».entry, cannot _]
    | true =>
      rw [flag] at back
      rw [back]
      dsimp only
      have hAll : world.readAll.2 = world.stdin := rfl
      cases h : allocateTexts wholeOnly (world.readFile file).1 world.stdin with
      | ok out =>
        rw [h] at call
        simp only [outcome] at call
        data_chain [«with-stock-file».entry, call _]
      | error e =>
        rw [h] at call
        simp only [outcome] at call
        have told := problem_message (bad e h)
        have fails := fail_call world.readAll.1 e.message 1
        data_chain [«with-stock-file».entry, call _, told _, fails _]

/-- What `main` does: the status and the world after. -/
def mainOf (world : State) : Int × State :=
  match world.args with
  | [word, file] => match policyNamed word with
    | some wholeOnly => withStockFile wholeOnly file world
    | none => (1, world.writeErr (failText
        "invalid-input: policy must be partial or all-or-nothing".toUTF8.toList))
  | _ => (2, world.writeErr "usage: inventory <policy> <stock-file>\n".toUTF8.toList)

theorem usageText : "usage: inventory <policy> <stock-file>\n".toUTF8.toList =
    [117, 115, 97, 103, 101, 58, 32, 105, 110, 118, 101, 110, 116, 111, 114, 121, 32, 60, 112, 111,
        108, 105, 99, 121, 62, 32, 60, 115, 116, 111, 99, 107, 45, 102, 105, 108, 101, 62, 10] :=
            by decide +kernel
theorem policyText : "invalid-input: policy must be partial or all-or-nothing".toUTF8.toList =
    [105, 110, 118, 97, 108, 105, 100, 45, 105, 110, 112, 117, 116, 58, 32, 112, 111, 108, 105, 99,
        121, 32, 109, 117, 115, 116, 32, 98, 101, 32, 112, 97, 114, 116, 105, 97, 108, 32, 111,
            114, 32, 97, 108, 108, 45, 111, 114, 45, 110, 111, 116, 104, 105, 110, 103] := by
  decide +kernel

/-- The bound of `main`: with two arguments it is that of the file they name. -/
def mainBound (batch : Nat → Nat) (world : State) : Nat :=
  match world.args with
  | [_, file] => 1300 + allocateBound (batch world.stdin.length) (world.readFile file).1.length
      world.stdin.length
  | _ => 1300

theorem main_body {world : State} (hArgs : world.args.length < 2 ^ 63)
    (hIn : world.stdin.length < 2 ^ 63)
    (hFile : ∀ file ∈ world.args, (world.readFile file).1.length < 2 ^ 63) (below : Stack) :
    RW «main».body (.world world :: below) (int (mainOf world).1 :: .world (mainOf world).2 ::
        below)
      (mainBound batchSteps world) (mainBound batchCost world) := by
  have count : world.argCount = some (world.args.length : Int) := by simp [State.argCount, hArgs]
  by_cases two : world.args.length = 2
  · match h : world.args, two with
    | [word, file], _ =>
      rw [h] at count
      have count : world.argCount = some 2 := count
      have first := argument_call (world := world) (i := 0) (value := word) (there := true)
        (by simp [State.arg, h])
      have second := argument_call (world := world) (i := 1) (value := file) (there := true)
        (by simp [State.arg, h])
      have named := policy_named word
      simp only [mainOf, mainBound, h]
      cases hp : policyNamed word with
      | none =>
        rw [hp] at named
        simp only [Option.map_none, Seq.optional] at named
        rw [policyText]
        have fails := fail_call world [105, 110, 118, 97, 108, 105, 100, 45, 105, 110, 112, 117,
            116, 58, 32, 112, 111, 108, 105, 99, 121, 32, 109, 117, 115, 116, 32, 98, 101, 32, 112,
                97, 114, 116, 105, 97, 108, 32, 111, 114, 32, 97, 108, 108, 45, 111, 114, 45, 110,
                    111, 116, 104, 105, 110, 103] 1
        data_chain [first _, named _, fails _]
      | some wholeOnly =>
        rw [hp] at named
        simp only [Option.map_some, Seq.optional] at named
        have rest := with_stock_file wholeOnly (hFile file (by simp [h])) hIn
        data_chain [first _, named _, second _, rest _]
  · have other : mainOf world = (2, world.writeErr
        "usage: inventory <policy> <stock-file>\n".toUTF8.toList) := by
      unfold mainOf
      split
      · rename_i h; rw [h] at two; exact absurd rfl two
      · rfl
    have least : ∀ batch, 1300 ≤ mainBound batch world := by
      intro batch; unfold mainBound; split <;> omega
    have := least batchSteps
    have := least batchCost
    rw [other, usageText]
    data_chain

end Firth.Proofs.Tools.Inventory
