import proofs.Tools.Inventory.Stock

/-!
# How `inventory` reads the orders

What `read.order-list` leaves is `readOrders`: the orders as they came, and a batch for each
product with the IDs, the quantities and the lines of its orders.
-/

namespace Firth.Proofs.Tools.Inventory
open Firth.Interpreter Firth.Logic Firth.MapModel Firth.Exports.Tools.Inventory
open Firth.Logic.Seq (outcome tryAll)
open Firth.Proofs.Stdlib.Text (linesOf wordsOf)

/-! ## The orders -/

/-- An order line: the order's ID, the place of its product, the quantity and the line. -/
structure Want where
  id : Bytes
  product : Nat
  quantity : Int
  line : Int

def Want.literal (o : Want) : Literal := .node "OrderLine..examples!tools!inventory!reading" 0
  [.text o.id, .int o.product, .int o.quantity, .int o.line]

/-- An order as the report needs it: its ID, its product, and its place in the batch. -/
structure Placed where
  id : Bytes
  product : Nat
  place : Nat

def Placed.literal (o : Placed) : Literal :=
  .node "Order" 0 [.text o.id, .int o.product, .int o.place]

/-- The orders for one product. -/
structure Batch where
  ids : List Bytes
  quantities : List Int
  lines : List Int

def Batch.empty : Batch := ⟨[], [], []⟩

def Batch.literal (b : Batch) : Literal := .node "Batch" 0
  [.seq .text (b.ids.map .text), .seq .int (b.quantities.map .int), .seq .int (b.lines.map .int)]

structure Orders where
  orders : List Placed
  batches : List Batch

def Orders.literal (o : Orders) : Literal := .node "Orders" 0
  [.seq (.named "Order") (o.orders.map (·.literal)), .seq (.named "Batch")
      (o.batches.map (·.literal))]

abbrev wantOrText : Except Bytes Want → Literal :=
  outcome "Result(@OrderLine..examples!tools!inventory!reading,Text)" (·.literal) .text

/-- `order-from`, for a line of three fields. -/
def orderFrom (s : Stock) (id name number : Bytes) (line : Int) : Except Bytes Want :=
  if nameField id then
    match placeOf s.products name with
    | some product => match numberOf number with
      | .ok n => .ok ⟨id, product, n, line⟩
      | .error what => .error what
    | none => .error (if nameField name then "product not in stock file".toUTF8.toList
        else "bad product name".toUTF8.toList)
  else .error "bad order ID".toUTF8.toList

theorem notInStock : "product not in stock file".toUTF8.toList =
    [112, 114, 111, 100, 117, 99, 116, 32, 110, 111, 116, 32, 105, 110, 32, 115, 116, 111, 99, 107,
        32, 102, 105, 108, 101] := by
  decide +kernel
theorem badOrder : "bad order ID".toUTF8.toList =
    [98, 97, 100, 32, 111, 114, 100, 101, 114, 32, 73, 68] := by
  decide +kernel

theorem order_from {s : Stock} (ok : s.Ok) {id name number : Bytes} (hi : id.length < 2 ^ 63)
    (hn : name.length < 2 ^ 63) (hb : number.length < 2 ^ 63) (line : Int) :
    Call "read.order-from..examples!tools!inventory!reading"
      [int line, texts [id, name, number], .literal s.literal]
      [.literal (wantOrText (orderFrom s id name number line))]
      (9000 + 100 * number.length + 114 * depth s.products.length)
      (9000 + 100 * number.length + 114 * depth s.products.length) := fun below => by
  have named := name_field hi
  have product := name_field hn
  have found := find_product ok name
  have whole := whole_number hb
  have first : ([id, name, number].map Literal.text)[0]? = some (.text id) := rfl
  have second : ([id, name, number].map Literal.text)[1]? = some (.text name) := rfl
  have third : ([id, name, number].map Literal.text)[2]? = some (.text number) := rfl
  unfold orderFrom
  cases hName : nameField id with
  | false =>
    rw [hName] at named
    simp only [Bool.false_eq_true, if_false, badOrder]
    data_chain [«read.order-from..examples!tools!inventory!reading».entry, named _]
  | true =>
    rw [hName] at named
    simp only [if_true]
    cases hPlace : placeOf s.products name with
    | none =>
      rw [hPlace] at found
      simp only [Option.map_none, Seq.optional] at found
      cases hProduct : nameField name with
      | false =>
        rw [hProduct] at product
        simp only [Bool.false_eq_true, if_false, badProductName]
        data_chain [«read.order-from..examples!tools!inventory!reading».entry, named _, found _,
          product _]
      | true =>
        rw [hProduct] at product
        simp only [if_true, notInStock]
        data_chain [«read.order-from..examples!tools!inventory!reading».entry, named _, found _,
          product _]
    | some i =>
      rw [hPlace] at found
      simp only [Option.map_some, Seq.optional] at found
      cases hNumber : numberOf number with
      | ok n =>
        rw [hNumber] at whole
        simp only [intOrText, outcome] at whole
        data_chain [«read.order-from..examples!tools!inventory!reading».entry, named _, found _,
          whole _, «result.map[Int,@OrderLine..examples!tools!inventory!reading,Text]».entry]
      | error what =>
        rw [hNumber] at whole
        simp only [intOrText, outcome] at whole
        data_chain [«read.order-from..examples!tools!inventory!reading».entry, named _, found _,
          whole _, «result.map[Int,@OrderLine..examples!tools!inventory!reading,Text]».entry]

/-! ## Putting an order in its batch -/

/-- `put-in-batch` -/
def Batch.put (b : Batch) (o : Want) : Batch :=
  ⟨b.ids ++ [o.id], b.quantities ++ [o.quantity], b.lines ++ [o.line]⟩

theorem put_in_batch (b : Batch) (o : Want) :
    Call "read.put-in-batch..examples!tools!inventory!reading"
        [.literal o.literal, .literal b.literal]
      [.literal (b.put o).literal] 40 40 := fun below => by
  have ho : o.literal = .node "OrderLine..examples!tools!inventory!reading" 0
    [.text o.id, .int o.product, .int o.quantity, .int o.line] := rfl
  simp only [Batch.literal, Batch.put, ho, List.map_append, List.map_cons, List.map_nil]
  data_chain [«read.put-in-batch..examples!tools!inventory!reading».entry]

theorem no_orders : Call "read.no-orders..examples!tools!inventory!reading" []
    [.literal Batch.empty.literal] 5 5 := fun below => by
  have : Batch.empty.literal = .node "Batch" 0 [.seq .text [], .seq .int [], .seq .int []] := rfl
  rw [this]
  data_chain [«read.no-orders..examples!tools!inventory!reading».entry]

/-- `put-order` -/
def Orders.put (o : Orders) (w : Want) : Orders :=
  let batch := o.batches[w.product]?.getD .empty
  ⟨o.orders ++ [⟨w.id, w.product, batch.ids.length⟩], o.batches.set w.product (batch.put w)⟩

theorem put_order {o : Orders} {w : Want} (hw : w.product < o.batches.length)
    (short : ∀ b ∈ o.batches, b.ids.length < 2 ^ 63) :
    Call "read.put-order..examples!tools!inventory!reading" [.literal w.literal, .literal o.literal]
      [.literal (o.put w).literal] 100 100 := fun below => by
  have hWant : w.literal = .node "OrderLine..examples!tools!inventory!reading" 0
    [.text w.id, .int w.product, .int w.quantity, .int w.line] := rfl
  have batch : (o.batches.map (·.literal))[w.product]? = some (o.batches[w.product].literal) := by
    simp [hw]
  have hBatch : o.batches[w.product].literal = .node "Batch" 0
    [.seq .text (o.batches[w.product].ids.map .text), .seq .int
        (o.batches[w.product].quantities.map .int),
      .seq .int (o.batches[w.product].lines.map .int)] := rfl
  have none := no_orders
  have put := put_in_batch o.batches[w.product] w
  have hShort := short _ (List.getElem_mem hw)
  have hl : (o.batches[w.product].ids.map Literal.text).length = o.batches[w.product].ids.length :=
    List.length_map ..
  have value : o.put w = ⟨o.orders ++ [⟨w.id, w.product, o.batches[w.product].ids.length⟩],
      o.batches.set w.product (o.batches[w.product].put w)⟩ := by
    simp [Orders.put, hw]
  have hOrders : (o.put w).literal = .node "Orders" 0
      [.seq (.named "Order") (o.orders.map (·.literal) ++
          [.node "Order" 0 [.text w.id, .int w.product,
        .int (o.batches[w.product].ids.map Literal.text).length]]),
       .seq (.named "Batch") (((o.batches.map (·.literal)).set w.product Batch.empty.literal).set
           w.product
        (o.batches[w.product].put w).literal)] := by
    rw [value, hl]; simp [Orders.literal, List.map_set, Placed.literal]
  rw [hOrders, hWant]
  rw [hWant, hBatch] at put
  rw [hBatch] at batch
  simp only [Orders.literal]
  data_chain [«read.put-order..examples!tools!inventory!reading».entry, none _, put _]
  all_goals simp [hw]

/-- `add-order` -/
def addOrder (s : Stock) (o : Orders) (fields : List Bytes) (line : Int) : Except Problem Orders :=
  match fields with
  | [id, name, number] => match orderFrom s id name number line with
    | .ok w => .ok (o.put w)
    | .error what => .error (badly 1 line what)
  | _ => .error (badly 1 line "expected 3 fields".toUTF8.toList)

theorem expectedThree : "expected 3 fields".toUTF8.toList =
    [101, 120, 112, 101, 99, 116, 101, 100, 32, 51, 32, 102, 105, 101, 108, 100, 115] := by
  decide +kernel

abbrev ordersOrProblem : Except Problem Orders → Literal :=
  outcome "Result(@Orders,@Problem)" (·.literal) (·.literal)

/-- What is so of the orders after `i` lines, for `count` products. -/
structure OrdersAt (count i : Nat) (o : Orders) : Prop where
  batches : o.batches.length = count
  size : o.orders.length ≤ i
  each : ∀ b ∈ o.batches, b.ids.length ≤ i ∧ b.quantities.length = b.ids.length ∧
    b.lines.length = b.ids.length ∧ ∀ l ∈ b.lines, InInt64 l
  placed : ∀ p ∈ o.orders, ∃ b, o.batches[p.product]? = some b ∧ p.place < b.ids.length

theorem orderFrom_ok {s : Stock} {id name number : Bytes} {line : Int} {w : Want}
    (h : orderFrom s id name number line = .ok w) :
    w.id = id ∧ w.line = line ∧ placeOf s.products name = some w.product ∧ nameField id = true ∧
      numberOf number = .ok w.quantity := by
  unfold orderFrom at h
  split at h
  · rename_i named
    split at h
    · rename_i product hp
      split at h
      · rename_i n hn; cases h; exact ⟨rfl, rfl, hp, named, hn⟩
      · cases h
    · cases h
  · cases h

theorem placeOf_lt {products : List Good} {name : Bytes} {i : Nat}
    (h : placeOf products name = some i) : i < products.length :=
  (List.findIdx?_eq_some_iff_findIdx_eq.mp h).1

theorem OrdersAt.next {count i : Nat} {o : Orders} (h : OrdersAt count i o) :
    OrdersAt count (i + 1) o :=
  ⟨h.batches, Nat.le_succ_of_le h.size,
    fun b hb => ⟨Nat.le_succ_of_le (h.each b hb).1, (h.each b hb).2⟩, h.placed⟩

theorem OrdersAt.put {count i : Nat} {o : Orders} (h : OrdersAt count i o) {w : Want}
    (hw : w.product < count) (line : InInt64 w.line) : OrdersAt count (i + 1) (o.put w) := by
  have hw' : w.product < o.batches.length := h.batches ▸ hw
  have value : o.put w = ⟨o.orders ++ [⟨w.id, w.product, o.batches[w.product].ids.length⟩],
      o.batches.set w.product (o.batches[w.product].put w)⟩ := by simp [Orders.put, hw']
  rw [value]
  have own := h.each _ (List.getElem_mem hw')
  refine ⟨by simpa using h.batches, by simpa using h.size, fun b hb => ?_, fun p hp => ?_⟩
  · rcases List.mem_or_eq_of_mem_set hb with hb | rfl
    · exact h.next.each b hb
    · refine ⟨by simpa [Batch.put] using own.1, by simpa [Batch.put] using own.2.1,
        by simpa [Batch.put] using own.2.2.1, fun l hl => ?_⟩
      rcases List.mem_append.mp hl with hl | hl
      · exact own.2.2.2 l hl
      · rw [List.mem_singleton.mp hl]; exact line
  · by_cases same : p.product = w.product
    · refine ⟨o.batches[w.product].put w, by simp [same, hw'], ?_⟩
      rcases List.mem_append.mp hp with hp | hp
      · obtain ⟨b, hb, small⟩ := h.placed p hp
        rw [same, List.getElem?_eq_getElem hw'] at hb
        cases hb
        simp only [Batch.put, List.length_append]; omega
      · rw [List.mem_singleton.mp hp]; simp [Batch.put]
    · rcases List.mem_append.mp hp with hp | hp
      · obtain ⟨b, hb, small⟩ := h.placed p hp
        exact ⟨b, by simpa [List.getElem?_set, Ne.symm same] using hb, small⟩
      · rw [List.mem_singleton.mp hp] at same; exact absurd rfl same

theorem add_order {s : Stock} (ok : s.Ok) {o : Orders} {i : Nat} (hi : i < 2 ^ 63)
    (h : OrdersAt s.products.length i o) {fields : List Bytes} {n : Nat} (hn : n < 2 ^ 63)
    (short : ∀ f ∈ fields, f.length ≤ n) (few : fields.length < 2 ^ 63) (line : Int) :
    Call "read.add-order..examples!tools!inventory!reading"
      [.literal s.literal, int line, texts fields, .literal o.literal]
      [.literal (ordersOrProblem (addOrder s o fields line))]
      (9400 + 100 * n + 114 * depth s.products.length)
      (9400 + 100 * n + 114 * depth s.products.length) := fun below => by
  have hl : (fields.map Literal.text).length = fields.length := List.length_map ..
  by_cases three : fields.length = 3
  · match fields, three with
    | [id, name, number], _ =>
      have long : ([id, name, number].map Literal.text).length = 3 := rfl
      have hId := short id (by simp)
      have hName := short name (by simp)
      have hNumber := short number (by simp)
      have made := order_from ok (id := id) (name := name) (number := number) (by omega) (by omega)
        (by omega) line
      simp only [addOrder]
      cases hp : orderFrom s id name number line with
      | ok w =>
        rw [hp] at made
        have put := put_order (o := o) (w := w)
          (h.batches ▸ placeOf_lt (orderFrom_ok hp).2.2.1)
          (fun b hb => Nat.lt_of_le_of_lt (h.each b hb).1 hi)
        simp only [wantOrText, outcome] at made
        data_chain [«read.add-order..examples!tools!inventory!reading».entry, made _,
          «result.map[@OrderLine..examples!tools!inventory!reading,@Orders,Text]».entry, put _,
          «result.map-error[@Orders,Text,@Problem]».entry]
      | error what =>
        rw [hp] at made
        simp only [wantOrText, outcome] at made
        have bad := badly_written what 1 line
        data_chain [«read.add-order..examples!tools!inventory!reading».entry, made _,
          «result.map[@OrderLine..examples!tools!inventory!reading,@Orders,Text]».entry,
          «result.map-error[@Orders,Text,@Problem]».entry, bad _]
  · have other : addOrder s o fields line =
        .error (badly 1 line "expected 3 fields".toUTF8.toList) := by
      unfold addOrder
      split
      · exact absurd rfl three
      · rfl
    rw [other, expectedThree]
    have bad := badly_written [101, 120, 112, 101, 99, 116, 101, 100, 32, 51, 32, 102, 105, 101,
        108, 100, 115] 1 line
    data_chain [«read.add-order..examples!tools!inventory!reading».entry,
      «result.map[@OrderLine..examples!tools!inventory!reading,@Orders,Text]».entry,
      «result.map-error[@Orders,Text,@Problem]».entry, bad _]

/-- No orders yet, for `count` products. -/
def noOrders (count : Nat) : Orders := ⟨[], .replicate count .empty⟩

/-- `order-list` -/
def readOrders (s : Stock) (t : Bytes) : Except Problem Orders :=
  eachLine (addOrder s) (noOrders s.products.length) t

theorem noOrders_at (count : Nat) : OrdersAt count 0 (noOrders count) where
  batches := List.length_replicate ..
  size := Nat.le_refl _
  each b hb := by
    rw [List.eq_of_mem_replicate hb]
    exact ⟨Nat.le_refl _, rfl, rfl, fun _ h => by cases h⟩
  placed _ h := by cases h

theorem addOrder_at {s : Stock} {o o' : Orders} {i : Nat} (hi : i + 1 < 2 ^ 63)
    (h : OrdersAt s.products.length i o) {fields : List Bytes}
    (added : addOrder s o fields (i + 1) = .ok o') : OrdersAt s.products.length (i + 1) o' := by
  unfold addOrder at added
  split at added
  · split at added
    · rename_i w hw
      cases added
      obtain ⟨-, hLine, place, -⟩ := orderFrom_ok hw
      exact h.put (placeOf_lt place) (by rw [hLine]; simp only [InInt64]; omega)
    · cases added
  · cases added

theorem order_list {s : Stock} (ok : s.Ok) (hs : s.products.length < 2 ^ 63) {t : Bytes}
    (h : t.length < 2 ^ 63) :
    Call "read.order-list" [.literal s.literal, text t]
      [.literal (ordersOrProblem (readOrders s t))]
      (300 + 65 * t.length + 60 * s.products.length +
        (9700 + 290 * t.length + 114 * depth s.products.length) * t.length)
      (300 + 65 * t.length + 60 * s.products.length +
        (9700 + 290 * t.length + 114 * depth s.products.length) * t.length) :=
  fun below => by
    have count := lines_le t
    have hl : (s.products.map (·.literal)).length = s.products.length := List.length_map ..
    have none := no_orders
    have blank := fun {usage} below => Seq.map_rule (decls := types) (dictionary := dictionary)
      (element := .named "Product") (result := .named "Batch") rfl rfl
      (fold := "seq.fold[@Product,Seq(@Batch)]")
      (from_ := "seq.fold-from..std!!sequence[@Product,Seq(@Batch)]") rfl rfl
      (f := .cons .drop <| .cons (.word "read.no-orders..examples!tools!inventory!reading") .empty)
      (usage := usage) (xs := s.products.map (·.literal))
      (ys := .replicate s.products.length Batch.empty.literal)
      (by simp only [InInt64, List.length_map]; omega) (by simp)
      (by intro y hy; rw [List.eq_of_mem_replicate hy]; rfl) (steps := 6) (cost := 6)
      (by
        intro i x y hx hy below
        rw [List.eq_of_mem_replicate (List.mem_of_getElem? hy)]
        simp only [List.cons_append, List.nil_append]
        data_chain [none _]) below
    rw [hl] at blank
    have each := fun {usage} => each_line
      (withName := "read.with-fields..examples!tools!inventory!reading[@Orders]")
      (each := "read.each-line..examples!tools!inventory!reading[@Orders]")
      (fold := "seq.try-fold[Text,@Orders,@Problem]")
      (self := "seq.try-fold-from..std!!sequence[Text,@Orders,@Problem]")
      (result := "Result(@Orders,@Problem)") rfl rfl rfl rfl rfl rfl rfl
      (state := Orders.literal) (fun _ => rfl) (add := addOrder s)
      (invariant := OrdersAt s.products.length)
      (f := (Program.cons (.push (.literal s.literal)) .empty).append
        (.cons (.word "read.add-order..examples!tools!inventory!reading") .empty))
      (usage := usage) h (steps := 9401 + 100 * t.length + 114 * depth s.products.length)
      (cost := 9401 + 100 * t.length + 114 * depth s.products.length)
      (fun i s h => h.next) ?_ (s := noOrders s.products.length) (noOrders_at _)
    · have start : (noOrders s.products.length).literal = .node "Orders" 0
          [.seq (.named "Order") [], .seq (.named "Batch")
            (.replicate s.products.length Batch.empty.literal)] := by
        simp [noOrders, Orders.literal]
      rw [start] at each
      have room : (220 + 190 * t.length + (9401 + 100 * t.length + 114 * depth s.products.length)) *
          t.length ≤ (9700 + 290 * t.length + 114 * depth s.products.length) * t.length :=
        Nat.mul_le_mul_right _ (by omega)
      unfold readOrders
      have hs : s.literal = .node "Stock" 0 [.seq (.named "Product") (s.products.map (·.literal)),
        Logic.Map.literal names s.places] := rfl
      rw [hs] at each ⊢
      data_chain [«read.order-list».entry, (blank _).word (name := "seq.map[@Product,@Batch]") rfl,
        each _]
    · intro i line o hLine _ ho
      have hi : i < (linesOf t).length := (List.getElem?_eq_some_iff.mp hLine).1
      have small := line_le (List.mem_of_getElem? hLine)
      have words := words_le line
      refine ⟨fun below => ?_, fun o' => addOrder_at (by omega) ho⟩
      have added := add_order ok (by omega) ho h (fun f hf => Nat.le_trans (word_le hf) small)
        (by omega) (i + 1 : Int)
      simp only [List.cons_append, List.nil_append, Program.append]
      data_chain [added _]

end Firth.Proofs.Tools.Inventory
