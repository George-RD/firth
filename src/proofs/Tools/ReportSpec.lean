import proofs.Tools.BatchSpec
import proofs.Inventory.Host

/-!
# What `inventory` prints

This says from `examples/tools/inventory/SPEC.md`, without the program, which output
belongs to two input texts under a policy: a line for each order line, with that
order's own ID, product, allocated quantity and reason, and then a line for each product.

It leaves out what `SPEC.md` says of a refused run beyond the refusal: which status
other than 0 it has, what it writes to standard error, and how much of standard input it
has read. The cases test those.
-/

namespace Firth.Proofs.Tools.ReportSpec
open Firth.Interpreter Firth.Logic Firth.World
open Firth.Proofs.Inventory

/-! ## The input -/

/-- The fields of each line that has any. A line ends at a newline, and a field is a
longest run of bytes other than tab, carriage return and space. -/
def rows (text : Bytes) : List (List Bytes) :=
  ((text.splitOnP (· == 10)).map fun line =>
    (line.splitOnP fun b => b == 9 || b == 13 || b == 32).filter (· ≠ [])).filter (· ≠ [])

/-- A number in plain decimal, `-` before a negative one, with no leading zero. -/
def decimal (n : Int) : Bytes := (toString n).toUTF8.toList

/-- The field is a number of `SPEC.md`'s grammar, and `n` is its value. -/
def IsNumber (field : Bytes) (n : Int) : Prop :=
  field = decimal n ∨ field = "-0".toUTF8.toList ∧ n = 0

/-- An order ID or a product: 1 to 32 letters, digits, `_` and `-`. -/
def IsName (field : Bytes) : Prop :=
  1 ≤ field.length ∧ field.length ≤ 32 ∧ ∀ b ∈ field,
    (65 ≤ b ∧ b ≤ 90) ∨ (97 ≤ b ∧ b ≤ 122) ∨ (48 ≤ b ∧ b ≤ 57) ∨ b = 95 ∨ b = 45

structure Product where
  name : Bytes
  available : Int

structure Order where
  id : Bytes
  product : Bytes
  quantity : Int

/-- The lists are of one length, and `R` holds of the elements at each place. -/
def Each {α β : Type} (R : α → β → Prop) : List α → List β → Prop
  | [], [] => True
  | a :: as, b :: bs => R a b ∧ Each R as bs
  | _, _ => False

/-- The two texts are well written, and say these products and these orders, in this
order. -/
structure Reads (stockText orderText : Bytes) (products : List Product)
    (orders : List Order) : Prop where
  stock : Each (fun row p => ∃ number, row = [p.name, number] ∧ IsName p.name ∧
    IsNumber number p.available) (rows stockText) products
  different : (products.map (·.name)).Nodup
  lines : Each (fun row o => ∃ number, row = [o.id, o.product, number] ∧
    IsName o.id ∧ IsNumber number o.quantity) (rows orderText) orders
  known : ∀ o ∈ orders, o.product ∈ products.map (·.name)

/-! ## The output -/

/-- What one order gets, and v1's code of the reason. -/
structure Grant where
  quantity : Int
  reason : Int

/-- `order ID PRODUCT ALLOCATED REASON`. A batch gives only the reasons 0 to 3, which have
names, so the empty one never shows. -/
def orderLine (o : Order) (g : Grant) : Bytes :=
  "order ".toUTF8.toList ++ o.id ++ [32] ++ o.product ++ [32] ++ decimal g.quantity ++ [32] ++
    ((Host.reasonName g.reason).getD "").toUTF8.toList ++ [10]

/-- `remaining PRODUCT LEFT` -/
def remainingLine (p : Product) (left : Int) : Bytes :=
  "remaining ".toUTF8.toList ++ p.name ++ [32] ++ decimal left ++ [10]

/-- The orders for a product, each with its grant, in the order of the lines. -/
def own (orders : List Order) (grants : List Grant) (p : Product) : List (Order × Grant) :=
  (orders.zip grants).filter (·.1.product = p.name)

/-- **The output that belongs to two texts.** There is one grant for each order line.
For each product, the grants of its own orders and what is left are the answer of
`BatchSpec.batch` for the product's stock and the IDs and quantities of those orders,
which is an allocation and no refusal. The output is a line for each order line, in
order, with that order's ID and product and the allocated quantity and reason of its grant, and
then a line for each product. -/
def Report (wholeOnly : Bool) (stockText orderText out : Bytes) : Prop :=
  ∃ (products : List Product) (orders : List Order) (grants : List Grant) (left : List Int),
    Reads stockText orderText products orders ∧
    grants.length = orders.length ∧ left.length = products.length ∧
    (∀ p rest, (p, rest) ∈ products.zip left →
      BatchSpec.batch p.available wholeOnly ((own orders grants p).map (·.1.id))
          ((own orders grants p).map (·.1.quantity)) =
        .ok (rest, (own orders grants p).map (·.2.quantity),
          (own orders grants p).map (·.2.reason))) ∧
    out = (List.zipWith orderLine orders grants).flatten ++
      (List.zipWith remainingLine products left).flatten

/-! ## The world -/

/-- The run has a policy and a stock file that can be read, and `out` is the output
that belongs to that file and to standard input. -/
def Answer (world : State) (out : Bytes) : Prop :=
  ∃ word wholeOnly file stockText,
    world.args = [word, file] ∧
    (word = "partial".toUTF8.toList ∧ wholeOnly = false ∨
      word = "all-or-nothing".toUTF8.toList ∧ wholeOnly = true) ∧
    world.readFile file = (stockText, true) ∧
    Report wholeOnly stockText world.stdin out

/-- What a run of the program does with the world, by its status. With status 0 it has
written exactly the output that belongs to the input, and nothing to standard error,
and has read all of standard input.
With any other it has written nothing to standard output, and no output belongs to the
input. No file is changed. -/
def Printed (before : State) (stack : Stack) : Prop :=
  ∃ status after, stack = [.literal (.int status), .world after] ∧
    after.files = before.files ∧
    (status = 0 → after.stdin = [] ∧ after.stderr = before.stderr ∧
      ∃ out, Answer before out ∧ after.stdout = before.stdout ++ out) ∧
    (status ≠ 0 → after.stdout = before.stdout ∧ ¬ ∃ out, Answer before out)

/-- The lengths that the program takes are below 2^63, as those of every host are. -/
def Fits (world : State) : Prop :=
  world.args.length < 2 ^ 63 ∧ world.stdin.length < 2 ^ 63 ∧
    ∀ file ∈ world.args, (world.readFile file).1.length < 2 ^ 63

end Firth.Proofs.Tools.ReportSpec
