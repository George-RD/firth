import Firth.ProgramLogic
import exports.Programs.Orders

/-!
`line-total` from `examples/programs/orders.firth`, the first contract about a
word at a declared type. It is stated over the registry of the types the program
declares (`dec.proofs-over-declared-types`).
-/

namespace Firth.Proofs.Programs.Orders
open Firth.Interpreter
open Firth.Logic
open Firth.ReferenceRun
open Firth.Exports.Programs.Orders

/-- A value of the record `Line`, with its fields as the source declares them. -/
def line (item : List UInt8) (quantity price : Int) : Literal :=
  .node "Line" 0 [.text item, .int quantity, .int price]

/-- `line-total`'s contract: a line whose quantity times price is in i64 becomes
that product, in 5 transitions at a cost of 5. -/
def lineTotalContract : WordContract where
  Args := List UInt8 × Int × Int
  pre := fun (_, quantity, price) => InInt64 (quantity * price)
  input := fun (item, quantity, price) => [.literal (line item quantity price)]
  output := fun (_, quantity, price) => [.literal (.int (quantity * price))]
  steps _ := 5
  cost _ := 5
  witness := ⟨([], 0, 0), by simp only [InInt64]; omega⟩

theorem line_total_contract :
    lineTotalContract.Holds gamma dictionary defaultCosts «line-total».body := by
  intro ⟨item, quantity, price⟩ tail inRange
  let value := line item quantity price
  have quantityOf := runs_data (decls := types) (dictionary := dictionary) (costs := defaultCosts)
    (key := .node (.get 1) "Line" 0) (arguments := [value]) (results := [.int quantity])
    (.literal value :: tail) (by simp only [dataPrim, nodePrim, «Line».fields_0, Option.bind_some]; rfl) rfl
  have priceOf := runs_data (decls := types) (dictionary := dictionary) (costs := defaultCosts)
    (key := .node (.get 2) "Line" 0) (arguments := [value]) (results := [.int price])
    (.literal (.int quantity) :: tail)
    (by simp only [dataPrim, nodePrim, «Line».fields_0, Option.bind_some]; rfl) rfl
  exact (runs_cons (runs_dup _ _) (runs_cons quantityOf (runs_cons (runs_swap _ _ _)
    (runs_cons priceOf (runs_mul tail inRange))))).within

end Firth.Proofs.Programs.Orders
