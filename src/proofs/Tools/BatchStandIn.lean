import FirthReferenceRun

/-!
# A STAND-IN for the export of `examples/tools/inventory/batch.firth`

**Not evidence.** The exporter does not export a program that declares types
until `dec.proofs-over-declared-types` is built. This file holds the kernel
code of `batch.firth` at 952f998 so that its proofs can be written before then.
A script made it from the output of `firthElaborate` (the elaborator of
claude/if-in-place). Nothing checks it against the source, so no theorem over it
may be named in `contracts.json`. The real export has the same names and
replaces this file.
-/

namespace Firth.Proofs.Tools.BatchStandIn
open Firth.Interpreter Firth.ReferenceRun

/-- The declarations of the program. -/
def types : Decls := [
  { name := "Option(@Repeat)", cases := [{ name := "some", fields := [("value", (.named "Repeat"))] }, { name := "none", fields := [] }] },
  { name := "Option(@Refusal)", cases := [{ name := "some", fields := [("value", (.named "Refusal"))] }, { name := "none", fields := [] }] },
  { name := "Result(@Allocation,@Refusal)", cases := [{ name := "ok", fields := [("value", (.named "Allocation"))] }, { name := "error", fields := [("value", (.named "Refusal"))] }] },
  { name := "Repeat", cases := [{ name := "pack", fields := [("first", .int), ("second", .int)] }] },
  { name := "Refusal", cases := [{ name := "available-out-of-range", fields := [] }, { name := "quantity-out-of-range", fields := [("value", .int)] }, { name := "too-many-orders", fields := [("value", .int)] }, { name := "repeated-id", fields := [("value", (.named "Repeat"))] }] },
  { name := "Allocation", cases := [{ name := "pack", fields := [("left", .int), ("grants", (.seq (.named "Grant")))] }] },
  { name := "Grant", cases := [{ name := "pack", fields := [("quantity", .int), ("reason", (.named "Reason"))] }] },
  { name := "Reason", cases := [{ name := "fulfilled", fields := [] }, { name := "partial", fields := [] }, { name := "out-of-stock", fields := [] }, { name := "insufficient-stock", fields := [] }] },
  { name := "Policy", cases := [{ name := "partial", fields := [] }, { name := "all-or-nothing", fields := [] }] }]
abbrev gamma : Gamma := standardGamma types

def «option.map[@Repeat,@Refusal]».body : Program :=
  .cons .swap <|
  .cons .dup <|
  .cons (.prim (.caseOf "Option(@Repeat)")) <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons (.prim (.node (.get 0) "Option(@Repeat)" 0)) <|
  .cons .swap <|
  .cons .call <|
  .cons (.prim (.node .make "Option(@Refusal)" 0)) <|
  .empty)) <|
  .cons (.quotation (.cons .swap <|
  .cons .drop <|
  .cons .drop <|
  .cons (.prim (.node .make "Option(@Refusal)" 1)) <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty

def «seq.fold[Int,@Allocation]».body : Program :=
  .cons (.roll 2) <|
  .cons (.lit (.int (0))) <|
  .cons (.roll 3) <|
  .cons (.roll 3) <|
  .cons (.word "seq.fold-from[Int,@Allocation]") <|
  .empty

def «seq.fold-from[Int,@Allocation]».body : Program :=
  .cons (.pick 3) <|
  .cons (.pick 3) <|
  .cons (.roll 3) <|
  .cons (.roll 3) <|
  .cons (.roll 4) <|
  .cons (.roll 5) <|
  .cons (.prim (.seq .len .int)) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons (.word "seq.fold-next[Int,@Allocation]") <|
  .empty)) <|
  .cons (.quotation (.cons .swap <|
  .cons .swap <|
  .cons .drop <|
  .cons .swap <|
  .cons .drop <|
  .cons .swap <|
  .cons .drop <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty

def «seq.fold-next[Int,@Allocation]».body : Program :=
  .cons (.pick 3) <|
  .cons (.pick 3) <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.int .add)) <|
  .cons (.roll 3) <|
  .cons (.roll 5) <|
  .cons (.roll 5) <|
  .cons (.prim (.seq .at .int)) <|
  .cons (.pick 4) <|
  .cons (.roll 5) <|
  .cons (.roll 5) <|
  .cons (.roll 5) <|
  .cons (.quotation (.cons (.quotation (.cons (.quotation (.cons .call <|
  .empty)) <|
  .cons .dip <|
  .empty)) <|
  .cons .dip <|
  .empty)) <|
  .cons .dip <|
  .cons (.roll 3) <|
  .cons (.roll 3) <|
  .cons (.word "seq.fold-from[Int,@Allocation]") <|
  .empty

def «seq.range».body : Program :=
  .cons (.quotation (.cons (.quotation (.cons (.prim (.seq .empty .int)) <|
  .empty)) <|
  .cons .dip <|
  .empty)) <|
  .cons .dip <|
  .cons .swap <|
  .cons .swap <|
  .cons (.word "seq.push-range") <|
  .empty

def «seq.push-range».body : Program :=
  .cons (.pick 1) <|
  .cons (.pick 1) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons (.roll 2) <|
  .cons (.pick 2) <|
  .cons (.prim (.seq .push .int)) <|
  .cons (.roll 2) <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.int .add)) <|
  .cons (.roll 2) <|
  .cons (.word "seq.push-range") <|
  .empty)) <|
  .cons (.quotation (.cons .drop <|
  .cons .drop <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty

def «batch.allocate».body : Program :=
  .cons (.pick 3) <|
  .cons (.roll 2) <|
  .cons (.pick 2) <|
  .cons (.word "batch.refusal") <|
  .cons .dup <|
  .cons (.prim (.caseOf "Option(@Refusal)")) <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons .swap <|
  .cons .drop <|
  .cons .swap <|
  .cons .drop <|
  .cons .swap <|
  .cons .drop <|
  .cons (.prim (.node (.get 0) "Option(@Refusal)" 0)) <|
  .cons (.prim (.node .make "Result(@Allocation,@Refusal)" 1)) <|
  .empty)) <|
  .cons (.quotation (.cons .drop <|
  .cons (.roll 2) <|
  .cons (.roll 2) <|
  .cons (.roll 2) <|
  .cons (.word "batch.grant-all") <|
  .cons (.prim (.node .make "Result(@Allocation,@Refusal)" 0)) <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty

def «batch.most-orders».body : Program :=
  .cons (.lit (.int (64))) <|
  .empty

def «batch.most-units».body : Program :=
  .cons (.lit (.int (1000000))) <|
  .empty

def «batch.refusal».body : Program :=
  .cons (.roll 2) <|
  .cons .swap <|
  .cons (.word "batch.range-refusal") <|
  .cons .dup <|
  .cons (.prim (.caseOf "Option(@Refusal)")) <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons .swap <|
  .cons .drop <|
  .cons (.prim (.node (.get 0) "Option(@Refusal)" 0)) <|
  .cons (.prim (.node .make "Option(@Refusal)" 0)) <|
  .empty)) <|
  .cons (.quotation (.cons .drop <|
  .cons (.lit (.int (1))) <|
  .cons (.word "batch.repeat-from") <|
  .cons (.quotation (.cons (.prim (.node .make "Refusal" 3)) <|
  .empty)) <|
  .cons (.word "option.map[@Repeat,@Refusal]") <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty

def «batch.range-refusal».body : Program :=
  .cons (.pick 1) <|
  .cons (.lit (.int (0))) <|
  .cons (.prim (.cmp .ge)) <|
  .cons (.roll 2) <|
  .cons (.word "batch.most-units") <|
  .cons (.prim (.cmp .le)) <|
  .cons (.prim (.bool .and)) <|
  .cons (.quotation (.cons (.lit (.int (0))) <|
  .cons (.word "batch.order-refusal") <|
  .empty)) <|
  .cons (.quotation (.cons .drop <|
  .cons (.prim (.node .make "Refusal" 0)) <|
  .cons (.prim (.node .make "Option(@Refusal)" 0)) <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty

def «batch.order-refusal».body : Program :=
  .cons .dup <|
  .cons (.pick 2) <|
  .cons (.prim (.seq .len .int)) <|
  .cons (.prim (.eq .int)) <|
  .cons (.quotation (.cons .drop <|
  .cons .drop <|
  .cons (.prim (.node .make "Option(@Refusal)" 1)) <|
  .empty)) <|
  .cons (.quotation (.cons (.pick 1) <|
  .cons (.pick 1) <|
  .cons (.prim (.seq .at .int)) <|
  .cons (.word "batch.orderable?") <|
  .cons (.quotation (.cons .dup <|
  .cons (.word "batch.most-orders") <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons .swap <|
  .cons .swap <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.int .add)) <|
  .cons (.word "batch.order-refusal") <|
  .empty)) <|
  .cons (.quotation (.cons .swap <|
  .cons .drop <|
  .cons (.prim (.node .make "Refusal" 2)) <|
  .cons (.prim (.node .make "Option(@Refusal)" 0)) <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty)) <|
  .cons (.quotation (.cons .swap <|
  .cons .drop <|
  .cons (.prim (.node .make "Refusal" 1)) <|
  .cons (.prim (.node .make "Option(@Refusal)" 0)) <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty

def «batch.orderable?».body : Program :=
  .cons .dup <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.cmp .ge)) <|
  .cons .swap <|
  .cons (.word "batch.most-units") <|
  .cons (.prim (.cmp .le)) <|
  .cons (.prim (.bool .and)) <|
  .empty

def «batch.repeat-from».body : Program :=
  .cons .dup <|
  .cons (.pick 2) <|
  .cons (.prim (.seq .len .text)) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons (.pick 1) <|
  .cons (.pick 2) <|
  .cons (.pick 2) <|
  .cons (.prim (.seq .at .text)) <|
  .cons (.lit (.int (0))) <|
  .cons (.word "batch.place-of") <|
  .cons .dup <|
  .cons (.pick 2) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons (.roll 2) <|
  .cons .drop <|
  .cons .swap <|
  .cons (.prim (.node .make "Repeat" 0)) <|
  .cons (.prim (.node .make "Option(@Repeat)" 0)) <|
  .empty)) <|
  .cons (.quotation (.cons .drop <|
  .cons .swap <|
  .cons .swap <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.int .add)) <|
  .cons (.word "batch.repeat-from") <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty)) <|
  .cons (.quotation (.cons .drop <|
  .cons .drop <|
  .cons (.prim (.node .make "Option(@Repeat)" 1)) <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty

def «batch.place-of».body : Program :=
  .cons (.pick 2) <|
  .cons (.pick 1) <|
  .cons (.prim (.seq .at .text)) <|
  .cons (.pick 2) <|
  .cons (.prim (.eq .text)) <|
  .cons (.quotation (.cons .swap <|
  .cons .drop <|
  .cons .swap <|
  .cons .drop <|
  .empty)) <|
  .cons (.quotation (.cons (.roll 2) <|
  .cons (.roll 2) <|
  .cons (.roll 2) <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.int .add)) <|
  .cons (.word "batch.place-of") <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty

def «batch.grant-all».body : Program :=
  .cons (.roll 2) <|
  .cons (.prim (.seq .empty (.named "Grant"))) <|
  .cons (.prim (.node .make "Allocation" 0)) <|
  .cons (.roll 2) <|
  .cons .quote <|
  .cons (.quotation (.cons (.word "batch.grant-next") <|
  .empty)) <|
  .cons .compose <|
  .cons (.word "seq.fold[Int,@Allocation]") <|
  .empty

def «batch.grant-next».body : Program :=
  .cons (.roll 2) <|
  .cons .dup <|
  .cons (.prim (.node (.get 0) "Allocation" 0)) <|
  .cons .swap <|
  .cons (.prim (.node (.get 1) "Allocation" 0)) <|
  .cons (.pick 1) <|
  .cons (.roll 4) <|
  .cons (.roll 4) <|
  .cons (.word "batch.grant") <|
  .cons (.roll 2) <|
  .cons (.pick 1) <|
  .cons (.prim (.node (.get 0) "Grant" 0)) <|
  .cons (.prim (.int .sub)) <|
  .cons (.roll 2) <|
  .cons (.roll 2) <|
  .cons (.prim (.seq .push (.named "Grant"))) <|
  .cons (.prim (.node .make "Allocation" 0)) <|
  .empty

def «batch.grant».body : Program :=
  .cons (.pick 2) <|
  .cons (.lit (.int (0))) <|
  .cons (.prim (.eq .int)) <|
  .cons (.quotation (.cons .drop <|
  .cons .drop <|
  .cons .drop <|
  .cons (.lit (.int (0))) <|
  .cons (.prim (.node .make "Reason" 2)) <|
  .empty)) <|
  .cons (.quotation (.cons (.pick 1) <|
  .cons (.pick 3) <|
  .cons (.prim (.cmp .le)) <|
  .cons (.quotation (.cons .drop <|
  .cons .swap <|
  .cons .drop <|
  .cons (.prim (.node .make "Reason" 0)) <|
  .empty)) <|
  .cons (.quotation (.cons .swap <|
  .cons .drop <|
  .cons .dup <|
  .cons (.prim (.caseOf "Policy")) <|
  .cons (.lit (.int (1))) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons .drop <|
  .cons (.prim (.node .make "Reason" 1)) <|
  .empty)) <|
  .cons (.quotation (.cons .swap <|
  .cons .drop <|
  .cons .drop <|
  .cons (.lit (.int (0))) <|
  .cons (.prim (.node .make "Reason" 3)) <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty)) <|
  .cons .ifThenElse <|
  .empty)) <|
  .cons .ifThenElse <|
  .cons (.prim (.node .make "Grant" 0)) <|
  .empty

/-- Every word, in the form of an export. The body digest and the erased type are
not computed here. -/
def words : List (String × Program × String × String) := [
  ("option.map[@Repeat,@Refusal]", «option.map[@Repeat,@Refusal]».body, "", ""),
  ("seq.fold[Int,@Allocation]", «seq.fold[Int,@Allocation]».body, "", ""),
  ("seq.fold-from[Int,@Allocation]", «seq.fold-from[Int,@Allocation]».body, "", ""),
  ("seq.fold-next[Int,@Allocation]", «seq.fold-next[Int,@Allocation]».body, "", ""),
  ("seq.range", «seq.range».body, "", ""),
  ("seq.push-range", «seq.push-range».body, "", ""),
  ("batch.allocate", «batch.allocate».body, "", ""),
  ("batch.most-orders", «batch.most-orders».body, "", ""),
  ("batch.most-units", «batch.most-units».body, "", ""),
  ("batch.refusal", «batch.refusal».body, "", ""),
  ("batch.range-refusal", «batch.range-refusal».body, "", ""),
  ("batch.order-refusal", «batch.order-refusal».body, "", ""),
  ("batch.orderable?", «batch.orderable?».body, "", ""),
  ("batch.repeat-from", «batch.repeat-from».body, "", ""),
  ("batch.place-of", «batch.place-of».body, "", ""),
  ("batch.grant-all", «batch.grant-all».body, "", ""),
  ("batch.grant-next", «batch.grant-next».body, "", ""),
  ("batch.grant", «batch.grant».body, "", "")]

def dictionary : Dictionary
  | "option.map[@Repeat,@Refusal]" => some { type := adapterWordType, body := «option.map[@Repeat,@Refusal]».body }
  | "seq.fold[Int,@Allocation]" => some { type := adapterWordType, body := «seq.fold[Int,@Allocation]».body }
  | "seq.fold-from[Int,@Allocation]" => some { type := adapterWordType, body := «seq.fold-from[Int,@Allocation]».body }
  | "seq.fold-next[Int,@Allocation]" => some { type := adapterWordType, body := «seq.fold-next[Int,@Allocation]».body }
  | "seq.range" => some { type := adapterWordType, body := «seq.range».body }
  | "seq.push-range" => some { type := adapterWordType, body := «seq.push-range».body }
  | "batch.allocate" => some { type := adapterWordType, body := «batch.allocate».body }
  | "batch.most-orders" => some { type := adapterWordType, body := «batch.most-orders».body }
  | "batch.most-units" => some { type := adapterWordType, body := «batch.most-units».body }
  | "batch.refusal" => some { type := adapterWordType, body := «batch.refusal».body }
  | "batch.range-refusal" => some { type := adapterWordType, body := «batch.range-refusal».body }
  | "batch.order-refusal" => some { type := adapterWordType, body := «batch.order-refusal».body }
  | "batch.orderable?" => some { type := adapterWordType, body := «batch.orderable?».body }
  | "batch.repeat-from" => some { type := adapterWordType, body := «batch.repeat-from».body }
  | "batch.place-of" => some { type := adapterWordType, body := «batch.place-of».body }
  | "batch.grant-all" => some { type := adapterWordType, body := «batch.grant-all».body }
  | "batch.grant-next" => some { type := adapterWordType, body := «batch.grant-next».body }
  | "batch.grant" => some { type := adapterWordType, body := «batch.grant».body }
  | _ => none

theorem «option.map[@Repeat,@Refusal]».entry : dictionary "option.map[@Repeat,@Refusal]" = some { type := adapterWordType, body := «option.map[@Repeat,@Refusal]».body } := rfl
theorem «seq.fold[Int,@Allocation]».entry : dictionary "seq.fold[Int,@Allocation]" = some { type := adapterWordType, body := «seq.fold[Int,@Allocation]».body } := rfl
theorem «seq.fold-from[Int,@Allocation]».entry : dictionary "seq.fold-from[Int,@Allocation]" = some { type := adapterWordType, body := «seq.fold-from[Int,@Allocation]».body } := rfl
theorem «seq.fold-next[Int,@Allocation]».entry : dictionary "seq.fold-next[Int,@Allocation]" = some { type := adapterWordType, body := «seq.fold-next[Int,@Allocation]».body } := rfl
theorem «seq.range».entry : dictionary "seq.range" = some { type := adapterWordType, body := «seq.range».body } := rfl
theorem «seq.push-range».entry : dictionary "seq.push-range" = some { type := adapterWordType, body := «seq.push-range».body } := rfl
theorem «batch.allocate».entry : dictionary "batch.allocate" = some { type := adapterWordType, body := «batch.allocate».body } := rfl
theorem «batch.most-orders».entry : dictionary "batch.most-orders" = some { type := adapterWordType, body := «batch.most-orders».body } := rfl
theorem «batch.most-units».entry : dictionary "batch.most-units" = some { type := adapterWordType, body := «batch.most-units».body } := rfl
theorem «batch.refusal».entry : dictionary "batch.refusal" = some { type := adapterWordType, body := «batch.refusal».body } := rfl
theorem «batch.range-refusal».entry : dictionary "batch.range-refusal" = some { type := adapterWordType, body := «batch.range-refusal».body } := rfl
theorem «batch.order-refusal».entry : dictionary "batch.order-refusal" = some { type := adapterWordType, body := «batch.order-refusal».body } := rfl
theorem «batch.orderable?».entry : dictionary "batch.orderable?" = some { type := adapterWordType, body := «batch.orderable?».body } := rfl
theorem «batch.repeat-from».entry : dictionary "batch.repeat-from" = some { type := adapterWordType, body := «batch.repeat-from».body } := rfl
theorem «batch.place-of».entry : dictionary "batch.place-of" = some { type := adapterWordType, body := «batch.place-of».body } := rfl
theorem «batch.grant-all».entry : dictionary "batch.grant-all" = some { type := adapterWordType, body := «batch.grant-all».body } := rfl
theorem «batch.grant-next».entry : dictionary "batch.grant-next" = some { type := adapterWordType, body := «batch.grant-next».body } := rfl
theorem «batch.grant».entry : dictionary "batch.grant" = some { type := adapterWordType, body := «batch.grant».body } := rfl
theorem «Option(@Repeat)».fields_0 : types.fields? "Option(@Repeat)" 0 = some [(.named "Repeat")] := rfl
theorem «Option(@Repeat)».fields_1 : types.fields? "Option(@Repeat)" 1 = some [] := rfl
theorem «Option(@Refusal)».fields_0 : types.fields? "Option(@Refusal)" 0 = some [(.named "Refusal")] := rfl
theorem «Option(@Refusal)».fields_1 : types.fields? "Option(@Refusal)" 1 = some [] := rfl
theorem «Result(@Allocation,@Refusal)».fields_0 : types.fields? "Result(@Allocation,@Refusal)" 0 = some [(.named "Allocation")] := rfl
theorem «Result(@Allocation,@Refusal)».fields_1 : types.fields? "Result(@Allocation,@Refusal)" 1 = some [(.named "Refusal")] := rfl
theorem «Repeat».fields_0 : types.fields? "Repeat" 0 = some [.int, .int] := rfl
theorem «Refusal».fields_0 : types.fields? "Refusal" 0 = some [] := rfl
theorem «Refusal».fields_1 : types.fields? "Refusal" 1 = some [.int] := rfl
theorem «Refusal».fields_2 : types.fields? "Refusal" 2 = some [.int] := rfl
theorem «Refusal».fields_3 : types.fields? "Refusal" 3 = some [(.named "Repeat")] := rfl
theorem «Allocation».fields_0 : types.fields? "Allocation" 0 = some [.int, (.seq (.named "Grant"))] := rfl
theorem «Grant».fields_0 : types.fields? "Grant" 0 = some [.int, (.named "Reason")] := rfl
theorem «Reason».fields_0 : types.fields? "Reason" 0 = some [] := rfl
theorem «Reason».fields_1 : types.fields? "Reason" 1 = some [] := rfl
theorem «Reason».fields_2 : types.fields? "Reason" 2 = some [] := rfl
theorem «Reason».fields_3 : types.fields? "Reason" 3 = some [] := rfl
theorem «Policy».fields_0 : types.fields? "Policy" 0 = some [] := rfl
theorem «Policy».fields_1 : types.fields? "Policy" 1 = some [] := rfl
end Firth.Proofs.Tools.BatchStandIn
