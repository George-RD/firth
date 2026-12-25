import Firth.KernelSafety
import Firth.KernelSearch
import compiler.Firth.WordType

/-!
# The kernel's typing of the words the elaborator emits

`check decls words` types every word's kernel program at the word's declared
type, by the kernel's own rules, and `check_sound` proves what its acceptance
gives: `DictionaryWellTyped`, the premise of preservation and progress, of the
dictionary with the declared types. `check_run_safe` says it of a run. The elaborator has a checker of its own
(`StackEffect`), which no theorem connects to the kernel, so a program the
elaborator accepts and this refuses shows a defect of the toolchain
(`dec.kernel-checked-elaboration`). Nothing calls it yet but its tests
(`todo.kernel-checked-elaboration`).

**Signatures with no row.** Every stack type of the kernel ends in a row, and
source can write one that has none: `core.example ( -- result:Int )` is typed
on the whole stack. Such a stack type, in a quotation type too, is written
here over the one row `closedRow`, which the word type binds. No source can
write that name. The kernel's (WORD) replaces every row, so it types a call to
such a word on top of a deeper stack too, where the elaborator refuses it
(`dec.kernel-row-instantiation`). That is safe, since preservation and progress
hold for what the kernel types. But an elaborator that wrongly accepted
`5 core.example` would not be caught here.
-/

namespace Firth.Compiler.KernelTyping
open Firth.Interpreter

/-- One word as the compiler has it: its name, its erased type and its kernel
program. -/
abbrev Word := String × WordType.Scheme × Program

/-- The row under a stack type that names none. -/
def closedRow : String := "·closed"

def kernelUsage : WordType.Usage → Usage
  | .many => .many
  | .linear => .linear

mutual
  /-- The kernel's type for an erased type; none if it names no data type. -/
  def kernelType : WordType.ValueType → Option ValueType
    | .base name usage =>
        if name = "World" then some (.base .world (kernelUsage usage))
        else (DataType.parse name).map fun type => .base (.data type) (kernelUsage usage)
    | .quotation input output usage =>
        match kernelStack input, kernelStack output with
        | some input, some output => some (.quotation input output (kernelUsage usage))
        | _, _ => none

  def kernelStack : WordType.StackType → Option StackType
    | .mk row items => kernelItems (.row (row.getD closedRow)) items

  /-- `below` with the items on it, the last of them on top. -/
  def kernelItems (below : StackType) : List WordType.ValueType → Option StackType
    | [] => some below
    | item :: rest => match kernelType item with
        | some type => kernelItems (.snoc below type) rest
        | none => none
end

/-- The dictionary entry of a word: its program at its declared type. -/
def entryOf : Word → Option (String × WordEntry)
  | (name, scheme, body) =>
    match kernelStack scheme.input, kernelStack scheme.output with
    | some input, some output =>
        some (name, { type := { rowVariables := closedRow :: scheme.rowVariables, input, output }, body })
    | _, _ => none

/-! ## Refusals -/

inductive Error where
  /-- A word's declared type names a type the kernel does not have. -/
  | noKernelType (word : String)
  /-- The kernel's rules do not give the word its declared type. -/
  | illTyped (word : String) (declared : WordType) (refusal : Refusal)
  deriving Repr

def Error.word : Error → String
  | .noKernelType word | .illTyped word _ _ => word

private def usageText : Usage → String
  | .many => "^many"
  | .linear => "^linear"

mutual
  /-- A type as source writes it, but for a declared type, which has the name
  the kernel gives it. -/
  def typeText : ValueType → String
    | .base .world usage => "World" ++ usageText usage
    | .base (.data type) usage => type.render ++ usageText usage
    | .quotation input output usage =>
        "[ " ++ stackText input ++ " -- " ++ stackText output ++ " ]" ++ usageText usage

  def stackText : StackType → String
    | .row name => if name = closedRow then "(no row)" else name
    | .snoc rest type => stackText rest ++ " " ++ typeText type
end

private def atomText : Atom → String
  | .lit _ => "a literal"
  | .push _ => "a pushed value"
  | .quotation _ => "a quotation"
  | .dup => "`dup`"
  | .drop => "`drop`"
  | .swap => "`swap`"
  | .pick depth => s!"`pick {depth}`"
  | .roll depth => s!"`roll {depth}`"
  | .dip => "`dip`"
  | .call => "`call`"
  | .compose => "`compose`"
  | .quote => "`quote`"
  | .ifThenElse => "`if`"
  | .word name => s!"`{name}`"
  | .prim key => s!"`prim {key.surfaceName}`"

def Error.message : Error → String
  | .noKernelType word => s!"the type declared for `{word}` has no kernel type"
  | .illTyped word declared refusal =>
      let place := match refusal.atom with
        | some atom => s!"at {atomText atom}"
        | none => "at its end"
      let wanted := match refusal.wanted with
        | some wanted => s!", where `{stackText wanted}` is wanted"
        | none => ""
      s!"the kernel's rules do not give `{word}` its declared type `( {stackText declared.input} -- {stackText declared.output} )`: {place} the stack is `{stackText refusal.stack}`{wanted}"

/-! ## The check -/

/-- Types every word at its declared type and gives the dictionary checked, or
the first word refused. The choices come from an unproved search
(`Search.forEntry`); the acceptance is the checker's. -/
def check (decls : Decls) (words : List Word) : Except Error Entries :=
  match words.mapM entryOf with
  | none => .error (.noKernelType (((words.find? fun word => (entryOf word).isNone).map (·.1)).getD ""))
  | some entries =>
      let D := Entries.dictionary entries
      let certificate := entries.map fun (name, entry) => (name, Search.forEntry (standardGamma decls) D entry)
      match checkDictionary (standardGamma decls) (fun name => (certificate.lookup name).getD []) entries with
      | .ok _ => .ok entries
      | .error (name, refusal) =>
          .error (.illTyped name (((entries.lookup name).map (·.type)).getD ⟨[], refusal.stack, refusal.stack⟩) refusal)

/-- What `check` accepts is a dictionary well typed in the kernel, whose
entries are the words given, each at its declared type. -/
theorem check_sound {decls : Decls} {words : List Word} {entries : Entries}
    (accepted : check decls words = .ok entries) :
    DictionaryWellTyped (standardGamma decls) entries.dictionary ∧ words.mapM entryOf = some entries := by
  simp only [check] at accepted
  split at accepted
  · cases accepted
  · rename_i mapped
    split at accepted
    · rename_i checked
      cases accepted
      exact ⟨checkDictionary_sound checked, mapped⟩
    · cases accepted

/-- So a run from a checked start is safe, under any dictionary with the
programs of the words given. -/
theorem check_run_safe {decls : Decls} {words : List Word} {entries : Entries} {config : Config}
    {choices : Choices} {output : StackType} {D : Dictionary} (costs : CostTable)
    (accepted : check decls words = .ok entries)
    (start : checkStart (standardGamma decls) entries.dictionary config choices = .ok output)
    (sameBodies : D.bodies = entries.dictionary.bodies) (fuel : Nat) :
    SafeEnd (standardGamma decls) entries.dictionary costs output
      (run (standardGamma decls) D costs fuel config) := by
  rw [run_bodies sameBodies]
  exact run_safe costs (check_sound accepted).1 fuel config (checkStart_sound start)

end Firth.Compiler.KernelTyping
