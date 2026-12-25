import Firth.KernelComplete
import Firth.KernelLinear
import Firth.KernelSearch

/-!
Tests of the kernel type checker (`Firth/KernelCheck.lean`), its search and
what is proved of its acceptance. Every line is checked when this module is
built. Each refused case stands beside one that is accepted and differs from it
in the fault alone. The types and outputs are written by hand.

The planted faults of the checker and the search are at the end: a
search that guesses usages, choices that are wrong or missing, and a loosened
rule for (WORD), which accepts what has no typing.
-/

open Firth.Interpreter

namespace KernelCheckTest

abbrev Γ : Gamma := standardGamma []
abbrev ρ : StackType := .row "ρ"
abbrev I : ValueType := .base .int .many
abbrev B : ValueType := .base .bool .many
abbrev W : ValueType := .base .world .linear
abbrev add : Atom := .prim (.int .add)
abbrev one : Atom := .lit (.int 1)
/-- A state of the World. The typing does not depend on it. -/
abbrev state : Firth.World.State := default

def program (atoms : List Atom) : Program := atoms.foldr .cons .empty
def quot (atoms : List Atom) : Atom := .quotation (program atoms)
/-- `ρ` with the types on it, the last of them on top. -/
def stack (types : List ValueType) (row : StackType := ρ) : StackType := types.foldl .snoc row
def fn (input output : List ValueType) (usage : Usage := .many) : ValueType :=
  .quotation (stack input) (stack output) usage
def word (input output : List ValueType) (body : List Atom) : WordEntry :=
  { type := { rowVariables := ["ρ"], input := stack input, output := stack output }, body := program body }

/-- Checks a whole dictionary with the choices the search finds. -/
def accepts (entries : Entries) : Bool :=
  (checkDictionary Γ (fun name => ((entries.lookup name).map (Search.forEntry Γ entries.dictionary)).getD [])
    entries).toBool

/-- One word alone. -/
def typed (input output : List ValueType) (body : List Atom) : Bool :=
  accepts [("w", word input output body)]

/-! ## Declared outputs -/

#guard typed [I] [I] [one, add]
#guard !typed [I] [B] [one, add]
#guard !typed [I] [] [one, add]
#guard !typed [I] [I, I] [one, add]
#guard !typed [] [I] [one, add]

/-! ## Depths -/

#guard typed [I, B, W] [B, W, I] [.roll 2]
#guard !typed [I, B, W] [B, W, I] [.roll 1]
#guard !typed [I, B, W] [B, W, I] [.roll 3]
#guard typed [I, B] [I, B, I] [.pick 1]
#guard !typed [I, B] [I, B, I] [.pick 0]
#guard !typed [I, B] [I, B, I] [.pick 2]

/-! ## Linear values: copied, dropped, captured -/

#guard typed [I] [I, I] [.dup]
#guard !typed [W] [W, W] [.dup]
#guard !typed [W] [W, W] [.pick 0]
#guard typed [I] [] [.drop]
#guard !typed [W] [] [.drop]
#guard typed [I] [fn [I] []] [.drop, quot [.drop]]
#guard !typed [I] [fn [W] []] [.drop, quot [.drop]]
-- `quote` captures the value on top, and its quotation has its usage.
#guard typed [W] [fn [] [W] .linear] [.quote]
#guard !typed [W] [fn [] [W]] [.quote]
#guard typed [I] [fn [] [I], fn [] [I]] [.quote, .dup]
#guard !typed [W] [fn [] [W] .linear, fn [] [W] .linear] [.quote, .dup]
-- A quotation composed with a linear one is linear.
#guard typed [W] [fn [] [W, I] .linear] [.quote, quot [one], .compose]
#guard !typed [W] [fn [] [W, I]] [.quote, quot [one], .compose]

/-! ## Quotations and `if` -/

#guard typed [I, B] [I] [quot [one, add], quot [], .ifThenElse]
#guard !typed [I, B] [I] [quot [one, add], quot [.drop], .ifThenElse]
#guard !typed [I, I] [I] [quot [one, add], quot [], .ifThenElse]
#guard typed [I, B] [I, B] [quot [one, add], .dip]
#guard !typed [B, I] [B, I] [quot [one, add], .dip]
#guard typed [] [] [quot [.dup, .drop], .drop]
-- `[ dup call ] dup call` has no typing, in any dictionary: its quotation
-- would take itself.
#guard !typed [] [] [quot [.dup, .call], .dup, .call]

/-! ## Words and primitives -/

def inc : String × WordEntry := ("inc", word [I] [I] [one, add])

#guard accepts [inc, ("w", word [I] [I] [.word "inc", .word "inc"])]
#guard !accepts [inc, ("w", word [I] [I] [.word "inc", .word "dec"])]
#guard !accepts [inc, ("w", word [B] [I] [.word "inc"])]
-- Every word is checked, not only the first.
#guard !accepts [("w", word [I] [I] [.word "inc"]), ("inc", word [I] [I] [one])]
#guard typed [B] [B] [.prim (.bool .not)]
#guard !typed [B] [B] [.prim (.named "not")]
-- A word that calls itself for ever has any output.
#guard typed [I] [B, B] [.word "w"]

/-! ## A word with no row

`core.example ( -- result:Int )` is typed on the whole stack in source. Over
the row `·closed` the kernel types a call to it on a deeper stack too
(`dec.kernel-row-instantiation`), which the elaborator refuses. This is the
known width. -/

def example_ : String × WordEntry :=
  ("example", { type := { rowVariables := ["·closed"], input := .row "·closed", output := .snoc (.row "·closed") I },
                body := program [one] })

#guard accepts [example_, ("w", word [] [I] [.word "example"])]
#guard accepts [example_, ("w", word [] [I, I] [.lit (.int 5), .word "example"])]
#guard !accepts [example_, ("w", word [] [B] [.word "example"])]

/-! ## Usages found late

Three words about linear quotations. `k` has no typing (`meetBody_untyped`):
`compose` of two `many` quotations is not a `linear` one. The elaborator accepted
it once (`todo.linear-meet-unsolved`). `k2` and `k3` are typed, and a search that
settles a usage too early refuses them. -/

def callback : ValueType := fn [fn [] [] .linear] []

def k : WordEntry := word [fn [] [], fn [] [], callback] [] [quot [.compose], .swap, .compose, .call]
def k2 : WordEntry := word [callback] [] [quot [.compose], .swap, .compose, .drop]
def k3 : WordEntry := word [fn [] [] .linear, fn [] []] [] [quot [.compose], quot [.call], .compose, .call]

#guard !accepts [("k", k)]
#guard accepts [("k2", k2)]
#guard accepts [("k3", k3)]
#guard accepts [("k", word [fn [] [] .linear, fn [] [], callback] [] [quot [.compose], .swap, .compose, .call])]

theorem compose_many {Γ : Gamma} {D : Dictionary} {below output middle : StackType} {i m m' o : StackType}
    (typing : ProgramTyping Γ D (.cons .compose .empty)
      (.snoc (.snoc below (.quotation i m .many)) (.quotation m' o .many)) output)
    (same : output = .snoc middle (.quotation ρ ρ .linear)) : False := by
  cases typing with | cons composed done =>
  cases done
  cases composed
  simp [usageMeet] at same

/-- `k` has no typing at its declared input, in any dictionary. -/
theorem meetBody_untyped {Γ : Gamma} {D : Dictionary} (output : StackType) :
    ¬ ProgramTyping Γ D k.body k.type.input output := by
  intro typing
  cases typing with | cons first typing =>
  cases first with | quotation inner =>
  cases typing with | cons swapped typing =>
  cases swapped
  cases typing with | cons outer typing =>
  cases outer
  cases typing with | cons called _ =>
  cases called
  exact compose_many inner rfl

/-! ## The start -/

/-- `applied` runs a quotation from Int to Bool on an Int. -/
def applied : Entries := [("applied", word [I, fn [I] [B]] [B] [.call])]
def less : Program := program [one, .prim (.cmp .lt)]

/-- The output type of `applied` on a stack, top first, with the choices given:
the inputs of the quotations on it, from the bottom up, then what the program
leaves open. -/
def start (values : Stack) (choices : Choices := []) : Option StackType :=
  (checkStart Γ applied.dictionary { stack := values, program := program [.word "applied"] } choices).toOption

abbrev three : Value := .literal (.int 3)

#guard accepts applied
#guard start [.quotation less .many, three] [stack [I]] == some (stack [B])
-- Values below its input stay.
#guard start [.quotation less .many, three, .world state] [stack [W, I]] == some (stack [W, B])
-- Too short, of other types, and in the other order.
#guard start [.quotation less .many] [stack [I]] == none
#guard start [.quotation less .many, .literal (.bool true)] [stack [B]] == none
#guard start [.quotation less .many, .literal (.bool true)] [stack [I]] == none
#guard start [.quotation (program [one, add]) .many, three] [stack [I]] == none
#guard start [three, .quotation less .many] [stack [I]] == none
-- A quotation that stores a usage its body does not have is no value.
#guard start [.quotation less .linear, three] [stack [I]] == none

theorem applied_checked : checkDictionary Γ (fun _ => []) applied = .ok () := rfl

/-- What the acceptances give: this run stops at `ρ Bool`, at any fuel. -/
theorem applied_safe (costs : CostTable) (fuel : Nat) :
    SafeEnd Γ applied.dictionary costs (stack [B])
      (run Γ applied.dictionary costs fuel
        { stack := [.quotation less .many, three], program := program [.word "applied"] }) :=
  checked_run_safe (choices := [stack [I]]) costs applied_checked rfl rfl fuel

/-! ## Planted: choices that are wrong or missing -/

/-- `[ 1 + ] swap quote drop call` asks for the quotation's input, then the
frame of `quote`. -/
def chosen (choices : Choices) : Bool :=
  (checkEntry Γ emptyDictionary (word [I, B] [I] [quot [one, add], .swap, .quote, .drop, .call]) choices).toBool

#guard chosen [stack [I], ρ]
#guard Search.forEntry Γ emptyDictionary
  (word [I, B] [I] [quot [one, add], .swap, .quote, .drop, .call]) == [stack [I], ρ]
-- Any frame does where nothing calls the quotation.
#guard chosen [stack [I], stack [B, B]]
#guard !chosen [stack [B], ρ]
#guard !chosen [ρ, ρ]
#guard !chosen [stack [I]]
#guard !chosen []

/-! ## A search that stops

The word is typed, and the search needs more than 5 steps for it. One that is not
typed has another report, and its choices up to the fault. -/

def searched (output : ValueType) (limit : Nat) : List StackType × Option Search.Stop :=
  let found := Search.search Γ emptyDictionary (program [quot [one, add], .call]) (stack [I]) (some (stack [output])) limit
  (found.choices, found.stopped)

#guard searched I Search.workLimit == ([stack [I]], none)
#guard (searched I 5).2 == some .limit
#guard searched B Search.workLimit == ([stack [I]], some (.noTyping "types differ"))

/-- The stop and the steps left of a walk through a type of three parts. -/
def walkedWith (work : Nat) : Option Search.Stop × Nat :=
  let part : Search.MType := .quotation (.row "a") (.row "b") (.known .many)
  let (ended, s) := (Search.walked (Search.occursT · 0 part)).run.run { work }
  (match ended with | .ok _ => none | .error stop => some stop, s.work)

-- A walk that runs out has spent every step, so none is left to read choices with.
#guard walkedWith 4 == (none, 1)
#guard walkedWith 2 == (some .limit, 0)

/-! ## Planted: a search that guesses usages

The search leaves unification with usages it has not settled. The mutant takes
every one of them to be `many`. The checker then refuses `k2` and `k3`: a
wrong search costs a typed program its acceptance, and never gives one to an
untyped program. -/

def guessMany (entry : WordEntry) : Choices :=
  let search : Search.M Unit := do
    Search.unifyS (← Search.inferProgram Γ emptyDictionary entry.body (Search.ofStack [] entry.type.input))
      (Search.ofStack [] entry.type.output)
  let (_, s) := search.run.run {}
  ((s.choices.toList.mapM (Search.readS s (.ofList (List.range s.next)))).run s.work |>.map (·.1)).getD []

def guessed (entry : WordEntry) : Bool := (checkEntry Γ emptyDictionary entry (guessMany entry)).toBool

#guard guessed (word [] [] [quot [], quot [], .compose, .call])
#guard !guessed k
#guard !guessed k2
#guard !guessed k3

/-! ## Planted: a loosened checker

`instantiate` reads off what each row stands for and then compares the
signature's input with the stack. This copy does not compare. It takes a `Bool`
for the `Int` of `inc`, and its soundness statement, the one `instantiate_sound`
proves of the real rule, is false. -/

def looseInstantiate (input output actual : StackType) (choices : Choices) : Except Refusal (StackType × Choices) :=
  let free := outputRows input output
  .ok (output.subst (Bindings.on (free.zip choices ++ bindStack input actual [])), choices.drop free.length)

#guard (looseInstantiate (stack [I]) (stack [I]) (stack [B]) []).toBool
#guard !(instantiate (.word "inc") (stack [I]) (stack [I]) (stack [B]) []).toBool
#guard (instantiate (.word "inc") (stack [I]) (stack [I]) (stack [B, I]) []).toBool

theorem looseInstantiate_unsound :
    ¬ ∀ {input output actual result : StackType} {choices left : Choices},
      looseInstantiate input output actual choices = .ok (result, left) →
        ∃ σ : RowSubst, input.subst σ = actual ∧ output.subst σ = result := by
  intro sound
  obtain ⟨σ, taken, _⟩ := sound (input := stack [I]) (output := stack [I]) (actual := stack [B]) (choices := []) rfl
  simp [stack, StackType.subst, ValueType.subst] at taken

end KernelCheckTest

#print axioms Firth.Interpreter.checkProgram_iff
#print axioms Firth.Interpreter.checkDictionary_sound
#print axioms Firth.Interpreter.typed_safeAt
#print axioms Firth.Interpreter.checked_run_safe
#print axioms Firth.Interpreter.checked_run_linear
#print axioms KernelCheckTest.meetBody_untyped
#print axioms KernelCheckTest.applied_safe
#print axioms KernelCheckTest.looseInstantiate_unsound
