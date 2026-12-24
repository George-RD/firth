import Firth.CostInvariance
import Firth.PrimitiveSafety
import Lean.Elab.Tactic

/-!
A program logic for kernel programs, with cost.

`Runs gamma dictionary costs program before after steps cost` says that
`program`, started on the stack `before` and followed by any continuation,
executes to exactly that continuation on the stack `after`, in `steps`
transitions charging `cost`. Quantifying over the continuation is what makes
the relation compose: a word body, a quotation body or a program prefix is
proved once and reused wherever it runs.

The rules below cover every kernel atom, sequencing, `if`, `dip`, quotation
calls and word unfolding. Recursion is proved by induction on a measure
(`induction_on_measure`), which is ordinary well-founded induction. There is no
separate recursion rule to trust.

`run_of_runs` is the adequacy theorem: whatever a `Runs` fact says is what the
reference interpreter's `run` returns, given at least `steps` fuel. So a proof
stated with `Runs` about an exported word (`src/exports/`) is a statement about
what the reference runner, and by differential testing the VM, does with the
program whose body digest the export records.

The logic is total correctness: a `Runs` fact includes termination and the
absence of any stuck state, including a faulting sequence index.
-/

namespace Firth.Logic
open Firth.Interpreter

section Reaches
variable {gamma : Gamma} {dictionary : Dictionary} {costs : CostTable}

/-- `start` reaches `finish` in exactly `steps` transitions charging `cost`. -/
def Reaches (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (start finish : Config) (steps cost : Nat) : Prop :=
  ∃ trace : Trace gamma dictionary costs start finish,
    traceLength trace = steps ∧ traceCost trace = cost

theorem Reaches.refl (config : Config) : Reaches gamma dictionary costs config config 0 0 :=
  ⟨.nil config, rfl, rfl⟩

theorem Reaches.head {start middle finish : Config} {stepCost steps cost : Nat}
    (first : step gamma dictionary costs start = .stepped middle stepCost)
    (rest : Reaches gamma dictionary costs middle finish steps cost) :
    Reaches gamma dictionary costs start finish (steps + 1) (stepCost + cost) := by
  rcases rest with ⟨trace, hLength, hCost⟩
  exact ⟨.cons stepCost first trace, by simp [traceLength, hLength],
    by simp [traceCost, hCost]⟩

theorem traceLength_trans {start middle finish : Config}
    (first : Trace gamma dictionary costs start middle)
    (second : Trace gamma dictionary costs middle finish) :
    traceLength (Trace.trans first second) = traceLength first + traceLength second := by
  induction first with
  | nil config => simp [Trace.trans, traceLength]
  | cons stepCost stepProof tail ih =>
      simp only [Trace.trans, traceLength, ih second]
      omega

theorem Reaches.trans {start middle finish : Config} {steps₁ cost₁ steps₂ cost₂ : Nat}
    (left : Reaches gamma dictionary costs start middle steps₁ cost₁)
    (right : Reaches gamma dictionary costs middle finish steps₂ cost₂) :
    Reaches gamma dictionary costs start finish (steps₁ + steps₂) (cost₁ + cost₂) := by
  rcases left with ⟨first, hLength₁, hCost₁⟩
  rcases right with ⟨second, hLength₂, hCost₂⟩
  exact ⟨Trace.trans first second, by rw [traceLength_trans, hLength₁, hLength₂],
    by rw [traceCost_trans, hCost₁, hCost₂]⟩

end Reaches

theorem programAppend_empty : (program : Program) → program.append .empty = program
  | .empty => rfl
  | .cons head tail => by simp [Program.append, programAppend_empty tail]

/-- More fuel never changes a terminal result. -/
theorem run_terminal_more_fuel (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    {fuel : Nat} {start finish : Config} {steps cost : Nat}
    (h : run gamma dictionary costs fuel start = .terminal finish steps cost) (extra : Nat) :
    run gamma dictionary costs (fuel + extra) start = .terminal finish steps cost := by
  induction fuel generalizing start finish steps cost with
  | zero =>
      rw [run] at h
      rw [Nat.zero_add]
      cases hs : step gamma dictionary costs start with
      | terminal config =>
          simp only [hs, RunResult.terminal.injEq] at h
          obtain ⟨rfl, rfl, rfl⟩ := h
          cases extra <;> simp [run, hs]
      | stuck config => simp [hs] at h
      | stepped next stepCost => simp [hs] at h
  | succ fuel ih =>
      rw [Nat.add_right_comm, run]
      rw [run] at h
      cases hs : step gamma dictionary costs start with
      | terminal config => simpa [hs] using h
      | stuck config => simp [hs] at h
      | stepped next stepCost =>
          simp only [hs] at h ⊢
          cases recursive : run gamma dictionary costs fuel next with
          | terminal final tailSteps tailCost =>
              rw [ih recursive]
              simpa [recursive] using h
          | stuck config tailSteps tailCost => simp [recursive] at h
          | outOfFuel config tailSteps tailCost => simp [recursive] at h

section Runs
variable {gamma : Gamma} {dictionary : Dictionary} {costs : CostTable}

/-- `program` takes `before` to `after` in `steps` transitions charging `cost`,
whatever continuation follows it. -/
def Runs (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (program : Program) (before after : Stack) (steps cost : Nat) : Prop :=
  ∀ rest, Reaches gamma dictionary costs
    { stack := before, program := program.append rest } { stack := after, program := rest }
    steps cost

/-- Adequacy: the reference interpreter's `run` returns what `Runs` states. -/
theorem run_of_runs {program : Program} {before after : Stack} {steps cost : Nat}
    (h : Runs gamma dictionary costs program before after steps cost) (extra : Nat) :
    run gamma dictionary costs (steps + extra) { stack := before, program := program } =
      .terminal { stack := after, program := .empty } steps cost := by
  have h := h .empty
  rw [programAppend_empty] at h
  rcases h with ⟨trace, hLength, hCost⟩
  have exact := run_agrees_with_terminal_trace gamma dictionary costs trace rfl
  rw [hLength, hCost] at exact
  exact run_terminal_more_fuel gamma dictionary costs exact extra

/-- Restates the step and cost indices, typically after `omega`. -/
theorem Runs.congr {program : Program} {before after : Stack} {steps cost steps' cost' : Nat}
    (h : Runs gamma dictionary costs program before after steps cost)
    (hSteps : steps = steps') (hCost : cost = cost') :
    Runs gamma dictionary costs program before after steps' cost' := by
  subst hSteps hCost
  exact h

/-- Restates the stacks, typically after arithmetic on the values in them. -/
theorem Runs.congr_stacks {program : Program} {before after before' after' : Stack}
    {steps cost : Nat}
    (h : Runs gamma dictionary costs program before after steps cost)
    (hBefore : before = before') (hAfter : after = after') :
    Runs gamma dictionary costs program before' after' steps cost := by
  subst hBefore hAfter
  exact h

theorem runs_empty (stack : Stack) : Runs gamma dictionary costs .empty stack stack 0 0 :=
  fun rest => Reaches.refl { stack := stack, program := rest }

/-- Sequencing. -/
theorem runs_append {first second : Program} {before middle after : Stack}
    {steps₁ cost₁ steps₂ cost₂ : Nat}
    (left : Runs gamma dictionary costs first before middle steps₁ cost₁)
    (right : Runs gamma dictionary costs second middle after steps₂ cost₂) :
    Runs gamma dictionary costs (first.append second) before after
      (steps₁ + steps₂) (cost₁ + cost₂) := by
  intro rest
  rw [← programAppend_assoc]
  exact (left (second.append rest)).trans (right rest)

/-- Sequencing one atom in front of a program. -/
theorem runs_cons {atom : Atom} {tail : Program} {before middle after : Stack}
    {steps₁ cost₁ steps₂ cost₂ : Nat}
    (head : Runs gamma dictionary costs (.cons atom .empty) before middle steps₁ cost₁)
    (rest : Runs gamma dictionary costs tail middle after steps₂ cost₂) :
    Runs gamma dictionary costs (.cons atom tail) before after
      (steps₁ + steps₂) (cost₁ + cost₂) :=
  runs_append (first := .cons atom .empty) head rest

/-- Any atom whose single step leaves the continuation untouched. -/
theorem runs_simple {atom : Atom} {before after : Stack} {cost : Nat}
    (h : ∀ rest, step gamma dictionary costs { stack := before, program := .cons atom rest } =
      .stepped { stack := after, program := rest } cost) :
    Runs gamma dictionary costs (.cons atom .empty) before after 1 cost := by
  intro rest
  have := Reaches.head (h rest) (Reaches.refl (gamma := gamma) (dictionary := dictionary)
    (costs := costs) { stack := after, program := rest })
  simpa [Program.append] using this

theorem runs_lit {literal : Literal} {type : BaseType} (stack : Stack)
    (h : gamma.literalType literal = some type) :
    Runs gamma dictionary costs (.cons (.lit literal) .empty) stack (.literal literal :: stack) 1
      (costs.atom (.lit literal)) :=
  runs_simple fun _ => by simp [step, h]

theorem runs_push (value : Value) (stack : Stack) :
    Runs gamma dictionary costs (.cons (.push value) .empty) stack (value :: stack) 1 0 :=
  runs_simple fun _ => by simp [step]

theorem runs_quotation (body : Program) (stack : Stack) :
    Runs gamma dictionary costs (.cons (.quotation body) .empty) stack
      (.quotation body (programUsage body) :: stack) 1 (costs.atom (.quotation body)) :=
  runs_simple fun _ => by simp [step]

theorem runs_dup (value : Value) (tail : Stack) :
    Runs gamma dictionary costs (.cons .dup .empty) (value :: tail) (value :: value :: tail) 1
      (costs.atom .dup) :=
  runs_simple fun _ => by simp [step]

theorem runs_drop (value : Value) (tail : Stack) :
    Runs gamma dictionary costs (.cons .drop .empty) (value :: tail) tail 1 (costs.atom .drop) :=
  runs_simple fun _ => by simp [step]

theorem runs_swap (second first : Value) (tail : Stack) :
    Runs gamma dictionary costs (.cons .swap .empty) (second :: first :: tail)
      (first :: second :: tail) 1 (costs.atom .swap) :=
  runs_simple fun _ => by simp [step]

/-- `pick depth` copies the value `depth` places below the top. -/
theorem runs_pick {depth : Nat} {stack : Stack} {value : Value}
    (h : stack[depth]? = some value) :
    Runs gamma dictionary costs (.cons (.pick depth) .empty) stack (value :: stack) 1
      (costs.atom (.pick depth)) :=
  runs_simple fun _ => by simp [step, h]

/-- `roll depth` moves the value `depth` places below the top to the top. -/
theorem runs_roll {depth : Nat} {stack tail : Stack} {value : Value}
    (h : rollOut stack depth = some (value, tail)) :
    Runs gamma dictionary costs (.cons (.roll depth) .empty) stack (value :: tail) 1
      (costs.atom (.roll depth)) :=
  runs_simple fun _ => by simp [step, h]

theorem runs_quote (value : Value) (tail : Stack) :
    Runs gamma dictionary costs (.cons .quote .empty) (value :: tail)
      (.quotation (.cons (.push value) .empty) (quotationUsage value) :: tail) 1
      (costs.atom .quote) :=
  runs_simple fun _ => by simp [step]

theorem runs_compose (first second : Program) (usage₁ usage₂ : Usage) (tail : Stack) :
    Runs gamma dictionary costs (.cons .compose .empty)
      (.quotation second usage₂ :: .quotation first usage₁ :: tail)
      (.quotation (first.append second)
        (if usage₁ == .linear || usage₂ == .linear then .linear else .many) :: tail) 1
      (costs.atom .compose) :=
  runs_simple fun _ => by simp [step]

/-- A primitive whose delta succeeds. A delta that returns `none` is stuck, and
a stuck program has no `Runs` fact. -/
theorem runs_prim {primitive : Prim} {specification : PrimitiveSpec} {before after : Stack}
    (hSpec : gamma.primitive primitive = some specification)
    (hDelta : specification.delta before = some after) :
    Runs gamma dictionary costs (.cons (.prim primitive) .empty) before after 1
      (costs.primitive primitive) :=
  runs_simple fun _ => by simp [step, hSpec, hDelta]

/-- Calling a quotation runs its body. -/
theorem runs_call {body : Program} {usage : Usage} {tail after : Stack} {steps cost : Nat}
    (h : Runs gamma dictionary costs body tail after steps cost) :
    Runs gamma dictionary costs (.cons .call .empty) (.quotation body usage :: tail) after
      (steps + 1) (costs.atom .call + cost) := by
  intro rest
  have first : step gamma dictionary costs
      { stack := .quotation body usage :: tail, program := .cons .call rest } =
      .stepped { stack := tail, program := body.append rest } (costs.atom .call) := by
    simp [step]
  simpa [Program.append] using Reaches.head first (h rest)

/-- `dip` runs the quotation under the value below it, then restores the value. -/
theorem runs_dip {body : Program} {usage : Usage} {value : Value} {tail after : Stack}
    {steps cost : Nat}
    (h : Runs gamma dictionary costs body tail after steps cost) :
    Runs gamma dictionary costs (.cons .dip .empty) (.quotation body usage :: value :: tail)
      (value :: after) (steps + 2) (costs.atom .dip + cost) := by
  intro rest
  have first : step gamma dictionary costs
      { stack := .quotation body usage :: value :: tail, program := .cons .dip rest } =
      .stepped { stack := tail, program := body.append (.cons (.push value) rest) }
        (costs.atom .dip) := by
    simp [step]
  have pushed : step gamma dictionary costs
      { stack := after, program := .cons (.push value) rest } =
      .stepped { stack := value :: after, program := rest } 0 := by
    simp [step]
  have body := (h (.cons (.push value) rest)).trans
    (Reaches.head pushed (Reaches.refl { stack := value :: after, program := rest }))
  simpa [Program.append, Nat.add_assoc] using Reaches.head first body

/-- `if` runs the branch its condition selects. -/
theorem runs_if {condition : Bool} {trueBranch falseBranch : Program} {usage₁ usage₂ : Usage}
    {tail after : Stack} {steps cost : Nat}
    (h : Runs gamma dictionary costs (if condition then trueBranch else falseBranch) tail after
      steps cost) :
    Runs gamma dictionary costs (.cons .ifThenElse .empty)
      (.quotation falseBranch usage₂ :: .quotation trueBranch usage₁ ::
        .literal (.bool condition) :: tail) after (steps + 1) (costs.atom .ifThenElse + cost) := by
  intro rest
  have first : step gamma dictionary costs
      { stack := .quotation falseBranch usage₂ :: .quotation trueBranch usage₁ ::
          .literal (.bool condition) :: tail, program := .cons .ifThenElse rest } =
      .stepped
        { stack := tail
          program := (if condition then trueBranch else falseBranch).append rest }
        (costs.atom .ifThenElse) := by
    simp [step]
  simpa [Program.append] using Reaches.head first (h rest)

theorem runs_if_true {trueBranch falseBranch : Program} {usage₁ usage₂ : Usage}
    {tail after : Stack} {steps cost : Nat}
    (h : Runs gamma dictionary costs trueBranch tail after steps cost) :
    Runs gamma dictionary costs (.cons .ifThenElse .empty)
      (.quotation falseBranch usage₂ :: .quotation trueBranch usage₁ ::
        .literal (.bool true) :: tail) after (steps + 1) (costs.atom .ifThenElse + cost) :=
  runs_if (condition := true) (by simpa using h)

theorem runs_if_false {trueBranch falseBranch : Program} {usage₁ usage₂ : Usage}
    {tail after : Stack} {steps cost : Nat}
    (h : Runs gamma dictionary costs falseBranch tail after steps cost) :
    Runs gamma dictionary costs (.cons .ifThenElse .empty)
      (.quotation falseBranch usage₂ :: .quotation trueBranch usage₁ ::
        .literal (.bool false) :: tail) after (steps + 1) (costs.atom .ifThenElse + cost) :=
  runs_if (condition := false) (by simpa using h)

/-- Calling a dictionary word runs its body, charging one unfold. -/
theorem runs_word {name : String} {entry : WordEntry} {before after : Stack} {steps cost : Nat}
    (hEntry : dictionary name = some entry)
    (h : Runs gamma dictionary costs entry.body before after steps cost) :
    Runs gamma dictionary costs (.cons (.word name) .empty) before after
      (steps + 1) (costs.unfold + cost) := by
  intro rest
  have first : step gamma dictionary costs
      { stack := before, program := .cons (.word name) rest } =
      .stepped { stack := before, program := entry.body.append rest } costs.unfold := by
    simp [step, hEntry]
  simpa [Program.append] using Reaches.head first (h rest)

end Runs

/-- Recursion by a measure: to prove `P x` for every `x`, prove it for `x`
assuming it for everything of smaller measure. A recursive word's `Runs` fact
is proved this way, with the word call inside its body discharged by the
induction hypothesis. -/
theorem induction_on_measure {α : Sort _} (size : α → Nat) {P : α → Prop}
    (step : ∀ x, (∀ y, size y < size x → P y) → P x) (x : α) : P x :=
  (_root_.measure size).wf.induction x step

/-!
## Primitives

One rule for each primitive a program can name, and `runs_data` and `runs_io`
for any other. They are stated under `standardGamma decls`, the registry the reference
runner executes under, whose integers are the VM's: `+`, `-`, `*` and `div`
fault on a result outside `i64` (for `div`, only `-2^63 div -1`) and a length
of 2^63 or more faults. So a `Runs` fact also says that no step overflowed.
Literals and starting values need no check here: the compiler and the
reference runner refuse one outside `i64` (`firth.compile.unsupported-literal`,
`ReferenceRun.decodeRequest`).
-/

section Primitives
variable {decls : Decls} {dictionary : Dictionary} {costs : CostTable}

theorem runs_literal_int (value : Int) (stack : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.lit (.int value)) .empty) stack
      (.literal (.int value) :: stack) 1 (costs.atom (.lit (.int value))) :=
  runs_lit (type := .int) stack rfl

theorem runs_literal_bool (value : Bool) (stack : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.lit (.bool value)) .empty) stack
      (.literal (.bool value) :: stack) 1 (costs.atom (.lit (.bool value))) :=
  runs_lit (type := .bool) stack rfl

theorem runs_literal_text (bytes : List UInt8) (stack : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.lit (.text bytes)) .empty) stack
      (.literal (.text bytes) :: stack) 1 (costs.atom (.lit (.text bytes))) :=
  runs_lit (type := .text) stack rfl

/-- A data primitive runs as its function on data computes. -/
theorem runs_data {key : PrimKey} {primitive : DataPrim} {arguments results : List Literal}
    (tail : Stack) (hFound : dataPrim decls key = some primitive)
    (hComputed : primitive.eval arguments = some results) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim key) .empty)
      (arguments.map .literal ++ tail) (results.map .literal ++ tail) 1
      (costs.primitive key) :=
  runs_prim (standardPrimitive_of_data hFound)
    (DataPrim.toSpec_delta (dataPrim_sound hFound) hComputed tail)

/-- An I/O primitive runs as its function on the world's state computes. -/
theorem runs_io {op : IoOp} {world after : Firth.World.State} {arguments results : List Literal}
    (tail : Stack) (hComputed : (ioPrim op).eval world arguments = some (after, results)) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.io op)) .empty)
      (arguments.map .literal ++ .world world :: tail)
      (results.map .literal ++ .world after :: tail) 1 (costs.primitive (.io op)) :=
  runs_prim rfl (IoPrim.toSpec_delta (ioPrim_sound (decls := decls) op) hComputed tail)

/-! ### Integers and booleans -/

/-- `div` is Euclidean division, Lean's `Int./` (`Int.ediv`). A zero divisor
faults, so it has no rule. -/
theorem runs_div {left right : Int} (tail : Stack) (hNonzero : right ≠ 0)
    (hRange : InInt64 (left / right)) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.int .div)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.int (left / right)) :: tail) 1 (costs.primitive (.int .div)) :=
  runs_data (arguments := [.int right, .int left]) (results := [.int _]) tail rfl
    (by simp [intPrim, IntOp.eval, checkedInt, hNonzero, hRange])

/-- `mod` is the Euclidean remainder, Lean's `Int.%` (`Int.emod`): at least 0
and below `|right|`, so it needs no range. -/
theorem runs_mod {left right : Int} (tail : Stack) (hNonzero : right ≠ 0) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.int .mod)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.int (left % right)) :: tail) 1 (costs.primitive (.int .mod)) :=
  runs_data (arguments := [.int right, .int left]) (results := [.int _]) tail rfl
    (by simp [intPrim, IntOp.eval, hNonzero])

theorem runs_add {left right : Int} (tail : Stack) (hRange : InInt64 (left + right)) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.int .add)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.int (left + right)) :: tail) 1 (costs.primitive (.int .add)) :=
  runs_data (arguments := [.int right, .int left]) (results := [.int _]) tail rfl
    (by simp [intPrim, IntOp.eval, checkedInt, hRange])

theorem runs_sub {left right : Int} (tail : Stack) (hRange : InInt64 (left - right)) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.int .sub)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.int (left - right)) :: tail) 1 (costs.primitive (.int .sub)) :=
  runs_data (arguments := [.int right, .int left]) (results := [.int _]) tail rfl
    (by simp [intPrim, IntOp.eval, checkedInt, hRange])

theorem runs_mul {left right : Int} (tail : Stack) (hRange : InInt64 (left * right)) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.int .mul)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.int (left * right)) :: tail) 1 (costs.primitive (.int .mul)) :=
  runs_data (arguments := [.int right, .int left]) (results := [.int _]) tail rfl
    (by simp [intPrim, IntOp.eval, checkedInt, hRange])

theorem runs_lt (left right : Int) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.cmp .lt)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.bool (decide (left < right))) :: tail) 1 (costs.primitive (.cmp .lt)) :=
  runs_data (arguments := [.int right, .int left]) (results := [.bool _]) tail rfl rfl

theorem runs_le (left right : Int) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.cmp .le)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.bool (decide (left ≤ right))) :: tail) 1 (costs.primitive (.cmp .le)) :=
  runs_data (arguments := [.int right, .int left]) (results := [.bool _]) tail rfl rfl

theorem runs_gt (left right : Int) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.cmp .gt)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.bool (decide (right < left))) :: tail) 1 (costs.primitive (.cmp .gt)) :=
  runs_data (arguments := [.int right, .int left]) (results := [.bool _]) tail rfl rfl

theorem runs_ge (left right : Int) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.cmp .ge)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.bool (decide (right ≤ left))) :: tail) 1 (costs.primitive (.cmp .ge)) :=
  runs_data (arguments := [.int right, .int left]) (results := [.bool _]) tail rfl rfl

/-- `eq` at any type: whether the two are the same value. -/
theorem runs_eq_at {left right : Literal} (known : left.dataType.declared decls = true)
    (same : right.dataType = left.dataType) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.eq left.dataType)) .empty)
      (.literal right :: .literal left :: tail)
      (.literal (.bool (decide (left = right))) :: tail) 1
      (costs.primitive (.eq left.dataType)) :=
  runs_data (arguments := [right, left]) (results := [.bool _]) tail (if_pos known)
    (by simp only [eqPrim, same, and_self, if_true])

theorem runs_eq (left right : Int) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.eq .int)) .empty)
      (.literal (.int right) :: .literal (.int left) :: tail)
      (.literal (.bool (decide (left = right))) :: tail) 1 (costs.primitive (.eq .int)) := by
  have := runs_eq_at (decls := decls) (dictionary := dictionary) (costs := costs) (left := .int left)
    (right := .int right) rfl rfl tail
  simpa only [Literal.int.injEq] using this

/-! ### Sequences

`at`, `set` and `slice` have a rule at an index or a range inside the sequence.
Outside it the primitive faults, and no `Runs` fact holds. The index is an
`Int`, as arithmetic on the stack leaves it. The rules at every type come
first, and those for `Seq Int` and `Seq Bool` over lists of integers and
booleans follow from them. -/

section Family
variable {element : DataType} (known : element.declared decls = true)
include known

theorem runs_seq_empty (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .empty element)) .empty) tail
      (.literal (.seq element []) :: tail) 1 (costs.primitive (.seq .empty element)) :=
  runs_data (arguments := []) (results := [.seq element []]) tail (if_pos known) rfl

theorem runs_seq_len {items : List Literal} (tail : Stack) (hRange : InInt64 items.length) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .len element)) .empty)
      (.literal (.seq element items) :: tail) (.literal (.int items.length) :: tail) 1
      (costs.primitive (.seq .len element)) :=
  runs_data (arguments := [.seq element items]) (results := [.int _]) tail (if_pos known)
    (by simp [seqPrim, lengthOf, checkedInt, hRange])

theorem runs_seq_at {items : List Literal} {index : Nat} {item : Literal} (tail : Stack)
    (h : items[index]? = some item) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .at element)) .empty)
      (.literal (.int index) :: .literal (.seq element items) :: tail)
      (.literal item :: tail) 1 (costs.primitive (.seq .at element)) :=
  runs_data (arguments := [.int index, .seq element items]) (results := [item]) tail
    (if_pos known) (by simp [seqPrim, elementAt?, h])

theorem runs_seq_push (items : List Literal) {item : Literal} (hItem : item.dataType = element)
    (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .push element)) .empty)
      (.literal item :: .literal (.seq element items) :: tail)
      (.literal (.seq element (items ++ [item])) :: tail) 1
      (costs.primitive (.seq .push element)) :=
  runs_data (arguments := [item, .seq element items]) (results := [.seq _ _]) tail
    (if_pos known) (by simp [seqPrim, hItem])

theorem runs_seq_set {items : List Literal} {index : Int} {item : Literal}
    (hItem : item.dataType = element) (tail : Stack)
    (hIndex : 0 ≤ index) (hBound : index.toNat < items.length) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .set element)) .empty)
      (.literal item :: .literal (.int index) :: .literal (.seq element items) :: tail)
      (.literal (.seq element (items.set index.toNat item)) :: tail) 1
      (costs.primitive (.seq .set element)) := by
  obtain ⟨n, rfl⟩ := Int.eq_ofNat_of_zero_le hIndex
  exact runs_data (arguments := [item, .int _, .seq element items]) (results := [.seq _ _])
    tail (if_pos known) (by simp_all [seqPrim, replaceAt?])

theorem runs_seq_slice {items : List Literal} {start stop : Int} (tail : Stack)
    (hStart : 0 ≤ start) (hOrder : start ≤ stop) (hStop : stop ≤ items.length) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .slice element)) .empty)
      (.literal (.int stop) :: .literal (.int start) :: .literal (.seq element items) :: tail)
      (.literal (.seq element ((items.drop start.toNat).take (stop.toNat - start.toNat))) :: tail)
      1 (costs.primitive (.seq .slice element)) :=
  runs_data (arguments := [.int stop, .int start, .seq element items]) (results := [.seq _ _])
    tail (if_pos known) (by simp [seqPrim, sliceAt?, hStart, hOrder, hStop])

theorem runs_seq_concat (left right : List Literal) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .concat element)) .empty)
      (.literal (.seq element right) :: .literal (.seq element left) :: tail)
      (.literal (.seq element (left ++ right)) :: tail) 1
      (costs.primitive (.seq .concat element)) :=
  runs_data (arguments := [.seq element right, .seq element left]) (results := [.seq _ _])
    tail (if_pos known) (by simp [seqPrim])

end Family

theorem runs_intSeq_empty (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .empty .int)) .empty) tail
      (.literal (.intSeq []) :: tail) 1 (costs.primitive (.seq .empty .int)) :=
  runs_seq_empty rfl tail

theorem runs_intSeq_len {values : List Int} (tail : Stack) (hRange : InInt64 values.length) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .len .int)) .empty)
      (.literal (.intSeq values) :: tail) (.literal (.int values.length) :: tail) 1
      (costs.primitive (.seq .len .int)) := by
  have := runs_seq_len (decls := decls) (dictionary := dictionary) (costs := costs) (element := .int)
    (items := values.map .int) rfl tail (by rwa [List.length_map])
  rwa [List.length_map] at this

theorem runs_intSeq_at {values : List Int} {index : Nat} {value : Int} (tail : Stack)
    (h : values[index]? = some value) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .at .int)) .empty)
      (.literal (.int index) :: .literal (.intSeq values) :: tail)
      (.literal (.int value) :: tail) 1 (costs.primitive (.seq .at .int)) :=
  runs_seq_at (element := .int) rfl tail (by simp [h])

theorem runs_intSeq_at_int {values : List Int} {index : Int} {value : Int} (tail : Stack)
    (hIndex : 0 ≤ index) (h : values[index.toNat]? = some value) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .at .int)) .empty)
      (.literal (.int index) :: .literal (.intSeq values) :: tail)
      (.literal (.int value) :: tail) 1 (costs.primitive (.seq .at .int)) := by
  have := runs_intSeq_at (decls := decls) (dictionary := dictionary) (costs := costs) tail h
  rwa [Int.toNat_of_nonneg hIndex] at this

theorem runs_intSeq_push (values : List Int) (value : Int) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .push .int)) .empty)
      (.literal (.int value) :: .literal (.intSeq values) :: tail)
      (.literal (.intSeq (values ++ [value])) :: tail) 1 (costs.primitive (.seq .push .int)) := by
  have := runs_seq_push (decls := decls) (dictionary := dictionary) (costs := costs) (element := .int) rfl
    (values.map .int) (item := .int value) rfl tail
  rwa [show values.map Literal.int ++ [.int value] = (values ++ [value]).map .int by simp] at this

theorem runs_intSeq_set {values : List Int} {index : Int} {value : Int} (tail : Stack)
    (hIndex : 0 ≤ index) (hBound : index.toNat < values.length) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .set .int)) .empty)
      (.literal (.int value) :: .literal (.int index) :: .literal (.intSeq values) :: tail)
      (.literal (.intSeq (values.set index.toNat value)) :: tail) 1
      (costs.primitive (.seq .set .int)) := by
  have := runs_seq_set (decls := decls) (dictionary := dictionary) (costs := costs) (element := .int)
    (items := values.map .int) (item := .int value) rfl rfl tail hIndex (by rwa [List.length_map])
  rwa [← List.map_set] at this

theorem runs_boolSeq_empty (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .empty .bool)) .empty) tail
      (.literal (.boolSeq []) :: tail) 1 (costs.primitive (.seq .empty .bool)) :=
  runs_seq_empty rfl tail

theorem runs_boolSeq_len {values : List Bool} (tail : Stack) (hRange : InInt64 values.length) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .len .bool)) .empty)
      (.literal (.boolSeq values) :: tail) (.literal (.int values.length) :: tail) 1
      (costs.primitive (.seq .len .bool)) := by
  have := runs_seq_len (decls := decls) (dictionary := dictionary) (costs := costs) (element := .bool)
    (items := values.map .bool) rfl tail (by rwa [List.length_map])
  rwa [List.length_map] at this

theorem runs_boolSeq_at {values : List Bool} {index : Nat} {value : Bool} (tail : Stack)
    (h : values[index]? = some value) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .at .bool)) .empty)
      (.literal (.int index) :: .literal (.boolSeq values) :: tail)
      (.literal (.bool value) :: tail) 1 (costs.primitive (.seq .at .bool)) :=
  runs_seq_at (element := .bool) rfl tail (by simp [h])

theorem runs_boolSeq_at_int {values : List Bool} {index : Int} {value : Bool} (tail : Stack)
    (hIndex : 0 ≤ index) (h : values[index.toNat]? = some value) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .at .bool)) .empty)
      (.literal (.int index) :: .literal (.boolSeq values) :: tail)
      (.literal (.bool value) :: tail) 1 (costs.primitive (.seq .at .bool)) := by
  have := runs_boolSeq_at (decls := decls) (dictionary := dictionary) (costs := costs) tail h
  rwa [Int.toNat_of_nonneg hIndex] at this

theorem runs_boolSeq_push (values : List Bool) (value : Bool) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .push .bool)) .empty)
      (.literal (.bool value) :: .literal (.boolSeq values) :: tail)
      (.literal (.boolSeq (values ++ [value])) :: tail) 1 (costs.primitive (.seq .push .bool)) := by
  have := runs_seq_push (decls := decls) (dictionary := dictionary) (costs := costs) (element := .bool) rfl
    (values.map .bool) (item := .bool value) rfl tail
  rwa [show values.map Literal.bool ++ [.bool value] = (values ++ [value]).map .bool by simp] at this

theorem runs_boolSeq_set {values : List Bool} {index : Int} {value : Bool} (tail : Stack)
    (hIndex : 0 ≤ index) (hBound : index.toNat < values.length) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .set .bool)) .empty)
      (.literal (.bool value) :: .literal (.int index) :: .literal (.boolSeq values) :: tail)
      (.literal (.boolSeq (values.set index.toNat value)) :: tail) 1
      (costs.primitive (.seq .set .bool)) := by
  have := runs_seq_set (decls := decls) (dictionary := dictionary) (costs := costs) (element := .bool)
    (items := values.map .bool) (item := .bool value) rfl rfl tail hIndex (by rwa [List.length_map])
  rwa [← List.map_set] at this

/-! ### Text -/

theorem runs_text_len {bytes : List UInt8} (tail : Stack) (hRange : InInt64 bytes.length) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.text .len)) .empty)
      (.literal (.text bytes) :: tail) (.literal (.int bytes.length) :: tail) 1
      (costs.primitive (.text .len)) :=
  runs_data (arguments := [.text bytes]) (results := [.int _]) tail rfl
    (by simp [textPrim, lengthOf, checkedInt, hRange])

/-- `text.at` at an index inside the text: the byte there, from 0 to 255. -/
theorem runs_text_at {bytes : List UInt8} {index : Nat} {byte : UInt8} (tail : Stack)
    (h : bytes[index]? = some byte) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.text .at)) .empty)
      (.literal (.int index) :: .literal (.text bytes) :: tail)
      (.literal (.int byte.toNat) :: tail) 1 (costs.primitive (.text .at)) :=
  runs_data (arguments := [.int index, .text bytes]) (results := [.int _]) tail rfl
    (by simp [textPrim, elementAt?, h])

/-- `text.slice` of a range inside the text. -/
theorem runs_text_slice {bytes : List UInt8} {start stop : Int} (tail : Stack)
    (hStart : 0 ≤ start) (hOrder : start ≤ stop) (hStop : stop ≤ bytes.length) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.text .slice)) .empty)
      (.literal (.int stop) :: .literal (.int start) :: .literal (.text bytes) :: tail)
      (.literal (.text ((bytes.drop start.toNat).take (stop.toNat - start.toNat))) :: tail) 1
      (costs.primitive (.text .slice)) :=
  runs_data (arguments := [.int stop, .int start, .text bytes]) (results := [.text _]) tail rfl
    (by simp [textPrim, sliceAt?, hStart, hOrder, hStop])

theorem runs_text_concat (left right : List UInt8) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.text .concat)) .empty)
      (.literal (.text right) :: .literal (.text left) :: tail)
      (.literal (.text (left ++ right)) :: tail) 1 (costs.primitive (.text .concat)) :=
  runs_data (arguments := [.text right, .text left]) (results := [.text _]) tail rfl rfl

theorem runs_text_eq (left right : List UInt8) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.eq .text)) .empty)
      (.literal (.text right) :: .literal (.text left) :: tail)
      (.literal (.bool (decide (left = right))) :: tail) 1 (costs.primitive (.eq .text)) := by
  have := runs_eq_at (decls := decls) (dictionary := dictionary) (costs := costs) (left := .text left)
    (right := .text right) rfl rfl tail
  simpa only [Literal.text.injEq] using this

theorem runs_text_lt (left right : List UInt8) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.text .lt)) .empty)
      (.literal (.text right) :: .literal (.text left) :: tail)
      (.literal (.bool (bytesLt left right)) :: tail) 1 (costs.primitive (.text .lt)) :=
  runs_data (arguments := [.text right, .text left]) (results := [.bool _]) tail rfl rfl

theorem runs_text_to_bytes (bytes : List UInt8) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.text .toBytes)) .empty)
      (.literal (.text bytes) :: tail)
      (.literal (.intSeq (bytes.map fun byte => (byte.toNat : Int))) :: tail) 1
      (costs.primitive (.text .toBytes)) :=
  runs_data (arguments := [.text bytes]) (results := [.intSeq _]) tail rfl rfl

/-- `text.from-bytes` of a sequence whose elements are all bytes. -/
theorem runs_text_from_bytes {values : List Int} {bytes : List UInt8} (tail : Stack)
    (h : bytesOfInts? values = some bytes) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.text .fromBytes)) .empty)
      (.literal (.intSeq values) :: tail) (.literal (.text bytes) :: tail) 1
      (costs.primitive (.text .fromBytes)) :=
  runs_data (arguments := [.intSeq values]) (results := [.text bytes]) tail rfl
    (by simp [textPrim, Literal.intSeq, ints?_map, h])

/-! ### The outside world

The world in the result is the model's (`Firth.World`), so a proof about an
I/O word is a statement about the input it took, every byte it wrote and the
files it left. -/

/-- Read a line of standard input. -/
theorem runs_ioReadLine (world : Firth.World.State) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.io .readLine)) .empty)
      (.world world :: tail)
      (.literal (.bool world.readLine.2.2) :: .literal (.text world.readLine.2.1) ::
        .world world.readLine.1 :: tail) 1 (costs.primitive (.io .readLine)) :=
  runs_io (arguments := []) (results := [.bool _, .text _]) tail rfl

/-- Read the rest of standard input. -/
theorem runs_ioReadAll (world : Firth.World.State) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.io .readAll)) .empty)
      (.world world :: tail)
      (.literal (.text world.readAll.2) :: .world world.readAll.1 :: tail) 1
      (costs.primitive (.io .readAll)) :=
  runs_io (arguments := []) (results := [.text _]) tail rfl

/-- Write a text to standard output. -/
theorem runs_ioWriteOut (text : List UInt8) (world : Firth.World.State) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.io .writeOut)) .empty)
      (.literal (.text text) :: .world world :: tail)
      (.world (world.writeOut text) :: tail) 1 (costs.primitive (.io .writeOut)) :=
  runs_io (arguments := [.text text]) (results := []) tail rfl

/-- Write a text to standard error. -/
theorem runs_ioWriteErr (text : List UInt8) (world : Firth.World.State) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.io .writeErr)) .empty)
      (.literal (.text text) :: .world world :: tail)
      (.world (world.writeErr text) :: tail) 1 (costs.primitive (.io .writeErr)) :=
  runs_io (arguments := [.text text]) (results := []) tail rfl

/-- Count the arguments, of which there are fewer than 2^63. -/
theorem runs_ioArgCount (world : Firth.World.State) (tail : Stack)
    {count : Int} (hCount : world.argCount = some count) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.io .argCount)) .empty)
      (.world world :: tail) (.literal (.int count) :: .world world :: tail) 1
      (costs.primitive (.io .argCount)) :=
  runs_io (arguments := []) (results := [.int count]) tail (by simp [ioPrim, hCount])

/-- Take the argument at an index. -/
theorem runs_ioArg (index : Int) (world : Firth.World.State) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.io .arg)) .empty)
      (.literal (.int index) :: .world world :: tail)
      (.literal (.bool (world.arg index).2) :: .literal (.text (world.arg index).1) ::
        .world world :: tail) 1 (costs.primitive (.io .arg)) :=
  runs_io (arguments := [.int index]) (results := [.bool _, .text _]) tail rfl

/-- Read a whole file. -/
theorem runs_ioReadFile (name : List UInt8) (world : Firth.World.State) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.io .readFile)) .empty)
      (.literal (.text name) :: .world world :: tail)
      (.literal (.bool (world.readFile name).2) :: .literal (.text (world.readFile name).1) ::
        .world world :: tail) 1 (costs.primitive (.io .readFile)) :=
  runs_io (arguments := [.text name]) (results := [.bool _, .text _]) tail rfl

/-- Replace a whole file. -/
theorem runs_ioWriteFile (contents name : List UInt8) (world : Firth.World.State)
    (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.io .writeFile)) .empty)
      (.literal (.text contents) :: .literal (.text name) :: .world world :: tail)
      (.literal (.bool (world.writeFile name contents).2) ::
        .world (world.writeFile name contents).1 :: tail) 1
      (costs.primitive (.io .writeFile)) :=
  runs_io (arguments := [.text contents, .text name]) (results := [.bool _]) tail rfl

end Primitives

/-!
## Costs, conditions and upper bounds

`defaultCosts` charges 1 for every atom, primitive and unfold; the simp lemmas
below say so, and `runs_arith` closes the step and cost equations a chain of
rules leaves behind.
-/

@[simp] theorem defaultCosts_atom (atom : Atom) : defaultCosts.atom atom = 1 := rfl
@[simp] theorem defaultCosts_primitive (primitive : Prim) :
    defaultCosts.primitive primitive = 1 := rfl
@[simp] theorem defaultCosts_unfold : defaultCosts.unfold = 1 := rfl

open Lean Meta in
/-- Whether `omega` reads an equation or disequation over `carrier`. This
mirrors the `match_expr` on the carrier in `omega`'s own frontend
(`Lean.Elab.Tactic.Omega.Frontend`, `omegaNat`/`asLinearCombo` facts for
`Eq` and `Not (Eq ..)`), which accepts exactly `Int`, `Nat` and `Fin n` and
matches them without unfolding definitions. `Firth.LogicTest` pins both
directions: each accepted carrier's equation is used, and `omega` itself
still cannot use an equation over the nearest carriers it refuses
(`UInt8`, `BitVec`, `Int8`, an `abbrev` for `Int`), so a Lean upgrade that teaches `omega` a new
carrier fails that test instead of silently losing facts here. -/
def omegaEqCarrier (carrier : Expr) : Bool :=
  match_expr carrier with
  | Int => true
  | Nat => true
  | Fin _ => true
  | _ => false

open Lean Elab Tactic Meta in
/-- Clears every hypothesis that is an equation (or disequation) between
values of a type `omega` does not read (see `omegaEqCarrier`): the
condition `decide (x < y) = true` of an `if`, or a list lookup
`xs[i]? = some q` from `seq-int.at`. `omega` cannot use one, and with one in
context it can run out of heartbeats normalising a long step or cost sum;
`Firth.LogicTest` has both cases. Equations over `Int`, `Nat` or `Fin n`,
and every other hypothesis, stay. -/
elab "runs_clear_nonarith" : tactic => withMainContext do
  let mut goal ← getMainGoal
  for decl in ← getLCtx do
    if decl.isImplementationDetail then continue
    let type ← instantiateMVars decl.type
    let carrier? :=
      if type.isAppOfArity ``Eq 3 then some (type.getArg! 0)
      else if type.isAppOfArity ``Ne 3 then some (type.getArg! 0)
      else none
    if let some carrier := carrier? then
      unless omegaEqCarrier (← instantiateMVars carrier) do
        goal ← goal.tryClear decl.fvarId
  replaceMainGoal [goal]

/-- Closes a step or cost equation or inequality under `defaultCosts`.
Equations over types other than `Int`, `Nat` and `Fin n` are cleared first
(see `runs_clear_nonarith`), so a fact `omega` needs must be stated over one
of those, not as a `decide` or a lookup. -/
macro "runs_arith" : tactic =>
  `(tactic| ((try simp only [defaultCosts_atom, defaultCosts_primitive, defaultCosts_unfold]) <;>
    (runs_clear_nonarith; omega)))

section Bounds
variable {gamma : Gamma} {dictionary : Dictionary} {costs : CostTable}

/-- `if` on a condition known to be true. -/
theorem runs_if_of_true {condition : Bool} (hCondition : condition = true)
    {trueBranch falseBranch : Program} {usage₁ usage₂ : Usage}
    {tail after : Stack} {steps cost : Nat}
    (h : Runs gamma dictionary costs trueBranch tail after steps cost) :
    Runs gamma dictionary costs (.cons .ifThenElse .empty)
      (.quotation falseBranch usage₂ :: .quotation trueBranch usage₁ ::
        .literal (.bool condition) :: tail) after (steps + 1) (costs.atom .ifThenElse + cost) := by
  subst hCondition
  exact runs_if_true h

/-- `if` on a condition known to be false. -/
theorem runs_if_of_false {condition : Bool} (hCondition : condition = false)
    {trueBranch falseBranch : Program} {usage₁ usage₂ : Usage}
    {tail after : Stack} {steps cost : Nat}
    (h : Runs gamma dictionary costs falseBranch tail after steps cost) :
    Runs gamma dictionary costs (.cons .ifThenElse .empty)
      (.quotation falseBranch usage₂ :: .quotation trueBranch usage₁ ::
        .literal (.bool condition) :: tail) after (steps + 1) (costs.atom .ifThenElse + cost) := by
  subst hCondition
  exact runs_if_false h

/-- `program` takes `before` to `after` in at most `maxSteps` transitions
charging at most `maxCost`. This is the form for words whose exact cost depends
on the data; `Runs.within` and `RunsWithin.weaken` move between the two. -/
def RunsWithin (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (program : Program) (before after : Stack) (maxSteps maxCost : Nat) : Prop :=
  ∃ steps cost, Runs gamma dictionary costs program before after steps cost ∧
    steps ≤ maxSteps ∧ cost ≤ maxCost

theorem Runs.within {program : Program} {before after : Stack} {steps cost : Nat}
    (h : Runs gamma dictionary costs program before after steps cost) :
    RunsWithin gamma dictionary costs program before after steps cost :=
  ⟨steps, cost, h, Nat.le_refl _, Nat.le_refl _⟩

theorem RunsWithin.weaken {program : Program} {before after : Stack}
    {maxSteps maxCost maxSteps' maxCost' : Nat}
    (h : RunsWithin gamma dictionary costs program before after maxSteps maxCost)
    (hSteps : maxSteps ≤ maxSteps') (hCost : maxCost ≤ maxCost') :
    RunsWithin gamma dictionary costs program before after maxSteps' maxCost' := by
  rcases h with ⟨steps, cost, h, hs, hc⟩
  exact ⟨steps, cost, h, Nat.le_trans hs hSteps, Nat.le_trans hc hCost⟩

theorem RunsWithin.congr_stacks {program : Program} {before after before' after' : Stack}
    {maxSteps maxCost : Nat}
    (h : RunsWithin gamma dictionary costs program before after maxSteps maxCost)
    (hBefore : before = before') (hAfter : after = after') :
    RunsWithin gamma dictionary costs program before' after' maxSteps maxCost := by
  subst hBefore hAfter
  exact h

theorem runsWithin_append {first second : Program} {before middle after : Stack}
    {steps₁ cost₁ steps₂ cost₂ : Nat}
    (left : RunsWithin gamma dictionary costs first before middle steps₁ cost₁)
    (right : RunsWithin gamma dictionary costs second middle after steps₂ cost₂) :
    RunsWithin gamma dictionary costs (first.append second) before after
      (steps₁ + steps₂) (cost₁ + cost₂) := by
  rcases left with ⟨s₁, c₁, h₁, hs₁, hc₁⟩
  rcases right with ⟨s₂, c₂, h₂, hs₂, hc₂⟩
  exact ⟨s₁ + s₂, c₁ + c₂, runs_append h₁ h₂, Nat.add_le_add hs₁ hs₂, Nat.add_le_add hc₁ hc₂⟩

theorem runsWithin_cons {atom : Atom} {tail : Program} {before middle after : Stack}
    {steps₁ cost₁ steps₂ cost₂ : Nat}
    (head : RunsWithin gamma dictionary costs (.cons atom .empty) before middle steps₁ cost₁)
    (rest : RunsWithin gamma dictionary costs tail middle after steps₂ cost₂) :
    RunsWithin gamma dictionary costs (.cons atom tail) before after
      (steps₁ + steps₂) (cost₁ + cost₂) :=
  runsWithin_append (first := .cons atom .empty) head rest

theorem runsWithin_word {name : String} {entry : WordEntry} {before after : Stack}
    {maxSteps maxCost : Nat} (hEntry : dictionary name = some entry)
    (h : RunsWithin gamma dictionary costs entry.body before after maxSteps maxCost) :
    RunsWithin gamma dictionary costs (.cons (.word name) .empty) before after
      (maxSteps + 1) (costs.unfold + maxCost) := by
  rcases h with ⟨steps, cost, h, hs, hc⟩
  exact ⟨steps + 1, costs.unfold + cost, runs_word hEntry h, by omega, by omega⟩

theorem runsWithin_call {body : Program} {usage : Usage} {tail after : Stack}
    {maxSteps maxCost : Nat}
    (h : RunsWithin gamma dictionary costs body tail after maxSteps maxCost) :
    RunsWithin gamma dictionary costs (.cons .call .empty) (.quotation body usage :: tail) after
      (maxSteps + 1) (costs.atom .call + maxCost) := by
  rcases h with ⟨steps, cost, h, hs, hc⟩
  exact ⟨steps + 1, costs.atom .call + cost, runs_call h, by omega, by omega⟩

theorem runsWithin_dip {body : Program} {usage : Usage} {value : Value} {tail after : Stack}
    {maxSteps maxCost : Nat}
    (h : RunsWithin gamma dictionary costs body tail after maxSteps maxCost) :
    RunsWithin gamma dictionary costs (.cons .dip .empty) (.quotation body usage :: value :: tail)
      (value :: after) (maxSteps + 2) (costs.atom .dip + maxCost) := by
  rcases h with ⟨steps, cost, h, hs, hc⟩
  exact ⟨steps + 2, costs.atom .dip + cost, runs_dip h, by omega, by omega⟩

theorem runsWithin_if {condition : Bool} {trueBranch falseBranch : Program}
    {usage₁ usage₂ : Usage} {tail after : Stack} {maxSteps maxCost : Nat}
    (h : RunsWithin gamma dictionary costs (if condition then trueBranch else falseBranch)
      tail after maxSteps maxCost) :
    RunsWithin gamma dictionary costs (.cons .ifThenElse .empty)
      (.quotation falseBranch usage₂ :: .quotation trueBranch usage₁ ::
        .literal (.bool condition) :: tail) after
      (maxSteps + 1) (costs.atom .ifThenElse + maxCost) := by
  rcases h with ⟨steps, cost, h, hs, hc⟩
  exact ⟨steps + 1, costs.atom .ifThenElse + cost, runs_if h, by omega, by omega⟩

/-- Adequacy for bounds: with at least `maxSteps` fuel, `run` terminates on
`after` within both bounds. -/
theorem run_of_runsWithin {program : Program} {before after : Stack} {maxSteps maxCost : Nat}
    (h : RunsWithin gamma dictionary costs program before after maxSteps maxCost)
    {fuel : Nat} (hFuel : maxSteps ≤ fuel) :
    ∃ steps cost, steps ≤ maxSteps ∧ cost ≤ maxCost ∧
      run gamma dictionary costs fuel { stack := before, program := program } =
        .terminal { stack := after, program := .empty } steps cost := by
  rcases h with ⟨steps, cost, h, hs, hc⟩
  refine ⟨steps, cost, hs, hc, ?_⟩
  have := run_of_runs h (fuel - steps)
  rwa [Nat.add_sub_cancel' (Nat.le_trans hs hFuel)] at this

end Bounds

/-!
## Word contracts

A proof record admits exactly one shape of statement: a `WordContract` holds
of an exported word's body. The contract names its arguments, a precondition
on them, the stack the word starts from and the stack it leaves (top first,
above any `tail`), and bounds on steps and cost. `witness` is a proof that
some arguments meet the precondition, so a contract cannot be vacuous: a
precondition no input satisfies cannot be declared.

`output` is a function, so on its own it says that the word returns what some
Lean function returns. `property` says what the contract is for, such as that
the output is sorted, and `property_holds` proves it of every argument that
meets the precondition. A contract that has nothing to add leaves both out.
-/

/-- What a word does, for every argument that meets `pre`. -/
structure WordContract where
  Args : Type
  pre : Args → Prop
  input : Args → Stack
  output : Args → Stack
  steps : Args → Nat
  cost : Args → Nat
  witness : ∃ args, pre args
  property : Args → Stack → Prop := fun _ _ => True
  property_holds : ∀ args, pre args → property args (output args) := by intros; trivial

/-- `contract` holds of `program`: from `input args` above any `tail`, for
every `args` meeting `pre`, it leaves `output args` above the same `tail`
within the contract's bounds. -/
def WordContract.Holds (contract : WordContract) (gamma : Gamma) (dictionary : Dictionary)
    (costs : CostTable) (program : Program) : Prop :=
  ∀ (args : contract.Args) (tail : Stack), contract.pre args →
    RunsWithin gamma dictionary costs program (contract.input args ++ tail)
      (contract.output args ++ tail) (contract.steps args) (contract.cost args)

/-!
## Dictionary extension

A run only consults the dictionary to unfold a word it defines, so a run under
one dictionary is the same run, step for step and at the same cost, under any
dictionary that gives each of those words the same entry. This is what lets a
contract proved of a word in its own file's export hold of the same word in a
program that imports that file (`dec.multi-file-imports`): the importing
program's dictionary extends the imported file's.
-/

/-- `larger` gives every word `smaller` defines the same entry. -/
def DictionaryExtends (larger smaller : Dictionary) : Prop :=
  ∀ name entry, smaller name = some entry → larger name = some entry

section Extension
variable {gamma : Gamma} {larger smaller : Dictionary} {costs : CostTable}

theorem step_of_extends (hExt : DictionaryExtends larger smaller) {start next : Config}
    {cost : Nat} (h : step gamma smaller costs start = .stepped next cost) :
    step gamma larger costs start = .stepped next cost := by
  rcases start with ⟨stack, _ | ⟨atom, rest⟩⟩
  · simp [step] at h
  · cases atom with
    | word name =>
        cases hName : smaller name with
        | none => simp [step, hName] at h
        | some entry => simpa [step, hName, hExt name entry hName] using h
    | _ => exact h

theorem Reaches.extend (hExt : DictionaryExtends larger smaller) {start finish : Config}
    {steps cost : Nat} (h : Reaches gamma smaller costs start finish steps cost) :
    Reaches gamma larger costs start finish steps cost := by
  rcases h with ⟨trace, rfl, rfl⟩
  induction trace with
  | nil config => exact Reaches.refl config
  | cons stepCost stepProof _ ih =>
      simpa [traceLength, traceCost] using Reaches.head (step_of_extends hExt stepProof) ih

theorem Runs.extend (hExt : DictionaryExtends larger smaller) {program : Program}
    {before after : Stack} {steps cost : Nat}
    (h : Runs gamma smaller costs program before after steps cost) :
    Runs gamma larger costs program before after steps cost :=
  fun rest => (h rest).extend hExt

theorem RunsWithin.extend (hExt : DictionaryExtends larger smaller) {program : Program}
    {before after : Stack} {maxSteps maxCost : Nat}
    (h : RunsWithin gamma smaller costs program before after maxSteps maxCost) :
    RunsWithin gamma larger costs program before after maxSteps maxCost := by
  rcases h with ⟨steps, cost, h, hs, hc⟩
  exact ⟨steps, cost, h.extend hExt, hs, hc⟩

/-- A contract that holds of a program under one dictionary holds of it under
any dictionary that extends that one. -/
theorem WordContract.Holds.extend {contract : WordContract} {program : Program}
    (hExt : DictionaryExtends larger smaller) (h : contract.Holds gamma smaller costs program) :
    contract.Holds gamma larger costs program :=
  fun args tail hpre => (h args tail hpre).extend hExt

end Extension

/-!
## A larger registry

A program that imports a file declares the file's types and its own, so its registry
gives more literals a type and has more primitives. A run under the smaller registry
is the same run under the larger one, if that keeps all the smaller one has.
-/

/-- `larger` types every literal `smaller` types, and has each of its primitives. -/
structure GammaExtends (larger smaller : Gamma) : Prop where
  literals : ∀ literal, (smaller.literalType literal).isSome → (larger.literalType literal).isSome
  primitives : ∀ name spec, smaller.primitive name = some spec → larger.primitive name = some spec

section GammaExtension
variable {larger smaller : Gamma} {dictionary : Dictionary} {costs : CostTable}

theorem step_of_gammaExtends (hExt : GammaExtends larger smaller) {start next : Config}
    {cost : Nat} (h : step smaller dictionary costs start = .stepped next cost) :
    step larger dictionary costs start = .stepped next cost := by
  rcases start with ⟨stack, _ | ⟨atom, rest⟩⟩
  · simp [step] at h
  · cases atom with
    | lit literal =>
        by_cases hType : (smaller.literalType literal).isSome
        · simpa [step, hType, hExt.literals literal hType] using h
        · simp [step, hType] at h
    | prim name =>
        cases hName : smaller.primitive name with
        | none => simp [step, hName] at h
        | some spec => simpa [step, hName, hExt.primitives name spec hName] using h
    | _ => exact h

theorem Reaches.extendGamma (hExt : GammaExtends larger smaller) {start finish : Config}
    {steps cost : Nat} (h : Reaches smaller dictionary costs start finish steps cost) :
    Reaches larger dictionary costs start finish steps cost := by
  rcases h with ⟨trace, rfl, rfl⟩
  induction trace with
  | nil config => exact Reaches.refl config
  | cons stepCost stepProof _ ih =>
      simpa [traceLength, traceCost] using Reaches.head (step_of_gammaExtends hExt stepProof) ih

theorem RunsWithin.extendGamma (hExt : GammaExtends larger smaller) {program : Program}
    {before after : Stack} {maxSteps maxCost : Nat}
    (h : RunsWithin smaller dictionary costs program before after maxSteps maxCost) :
    RunsWithin larger dictionary costs program before after maxSteps maxCost := by
  rcases h with ⟨steps, cost, h, hs, hc⟩
  exact ⟨steps, cost, fun rest => (h rest).extendGamma hExt, hs, hc⟩

/-- A contract that holds under one registry holds under any that extends it. -/
theorem WordContract.Holds.extendGamma {contract : WordContract} {program : Program}
    (hExt : GammaExtends larger smaller)
    (h : contract.Holds smaller dictionary costs program) :
    contract.Holds larger dictionary costs program :=
  fun args tail hpre => (h args tail hpre).extendGamma hExt

end GammaExtension

/-!
## Straight-line chains

`runs_chain` proves a `Runs` goal for a straight-line program by applying one
rule per atom: the structural atoms (with `pick` and `roll` on a stack deep
enough), literals, the arithmetic, comparison and
sequence-length primitives (`+`, `-`, `*` and the
lengths leave an `InInt64` side goal, closed from the assumptions when linear
arithmetic suffices), `dip` and `call` of a literal quotation, `if` on a
condition `rfl`, `decide` or an assumption settles, and any word call or atom
for which a matching `Runs` hypothesis is in context. It then closes the step
and cost equations with `runs_arith`. Whatever it cannot settle, such as a
stack that is only equal up to arithmetic, is left as a goal.
-/

/-- Closes a side goal a chain leaves: step and cost arithmetic, or an i64
range condition that is an assumption or follows from the assumptions by
linear arithmetic. The assumption must match up to reducible unfolding only:
at default transparency, matching a hypothesis against a long cost sum can run
out of heartbeats. -/
macro "runs_side" : tactic => `(tactic| first
  | with_reducible assumption
  | runs_arith
  | (runs_clear_nonarith; simp only [InInt64] at *; omega))

/-- Settles the condition of an `if` in a chain, or fails. -/
macro "runs_condition" : tactic => `(tactic| first
  | rfl
  | decide
  | assumption
  | (simp_all; done))

/-- One rule of a chain; fails when no rule applies. -/
macro "runs_atom" : tactic => `(tactic| first
  | exact runs_empty _
  | apply runs_cons (by assumption)
  | apply runs_cons (runs_dup _ _)
  | apply runs_cons (runs_drop _ _)
  | apply runs_cons (runs_swap _ _ _)
  | apply runs_cons (runs_pick (by rfl))
  | apply runs_cons (runs_roll (by rfl))
  | apply runs_cons (runs_quote _ _)
  | apply runs_cons (runs_compose _ _ _ _ _)
  | apply runs_cons (runs_push _ _)
  | apply runs_cons (runs_quotation _ _)
  | apply runs_cons (runs_literal_int _ _)
  | apply runs_cons (runs_literal_bool _ _)
  | apply runs_cons (runs_literal_text _ _)
  | apply runs_cons (runs_add _ ?_)
  | apply runs_cons (runs_sub _ ?_)
  | apply runs_cons (runs_mul _ ?_)
  | apply runs_cons (runs_div _ ?_ ?_)
  | apply runs_cons (runs_mod _ ?_)
  | apply runs_cons (runs_lt _ _ _)
  | apply runs_cons (runs_eq _ _ _)
  | apply runs_cons (runs_le _ _ _)
  | apply runs_cons (runs_gt _ _ _)
  | apply runs_cons (runs_ge _ _ _)
  | apply runs_cons (runs_intSeq_empty _)
  | apply runs_cons (runs_intSeq_len _ ?_)
  | apply runs_cons (runs_intSeq_push _ _ _)
  | apply runs_cons (runs_boolSeq_empty _)
  | apply runs_cons (runs_boolSeq_len _ ?_)
  | apply runs_cons (runs_boolSeq_push _ _ _)
  | apply runs_cons (runs_text_concat _ _ _)
  | apply runs_cons (runs_text_eq _ _ _)
  | apply runs_cons (runs_text_lt _ _ _)
  | apply runs_cons (runs_text_to_bytes _ _)
  | apply runs_cons (runs_text_len _ ?_)
  | apply runs_cons (runs_dip ?_)
  | apply runs_cons (runs_call ?_)
  | (apply runs_cons (runs_if_of_true ?condition ?_); case condition => runs_condition)
  | (apply runs_cons (runs_if_of_false ?condition ?_); case condition => runs_condition))

open Lean Elab Tactic Meta in
/-- Unfolds the named program in a `Runs` goal, such as an exported
`«w».body`, into its atoms. Does nothing when the program is already atoms. -/
elab "runs_expand" : tactic => withMainContext do
  let goal ← getMainGoal
  let target ← instantiateMVars (← goal.getType)
  let args := target.getAppArgs
  if h : 3 < args.size then
    if let .const name _ := args[3].getAppFn then
      replaceMainGoal [← goal.deltaTarget (· == name)]

/-- Proves `Runs (.cons (.word name) .empty) …` by unfolding that one call
through its dictionary entry and chaining its body. Calls inside the body are
not unfolded; they need `Runs` hypotheses, so recursion stays explicit. -/
macro "runs_unfold" : tactic => `(tactic| (
  apply Runs.congr
  focus
    apply runs_word (by rfl)
    dsimp only
    runs_expand
  repeat' runs_atom
  all_goals try runs_side))

/-- Proves a straight-line `Runs` goal; see the section comment. -/
macro "runs_chain" : tactic => `(tactic| (
  apply Runs.congr
  runs_expand
  repeat' runs_atom
  all_goals try runs_side))

end Firth.Logic
