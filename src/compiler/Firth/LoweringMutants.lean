import compiler.Firth.LoweringFacts
import FirthKernelCheckTest

/-! Planted faults for `compileWords_ok` and `compileWords_wellTyped` in
`LoweringFacts.lean`.

`agrees` evaluates the theorem's conclusion on a concrete dictionary: each
entry, in order, carries its word's mapped target name and the lowering of
its body. The real `compileWords` passes it. Each `#guard_msgs` block plants a
wrong image (entries out of order, a word published under its unmangled source
name, a body lowered under a different name map) and fails the build unless
`#guard` rejects it, so the property the theorem states holds of the real
image and fails for each wrong one. -/

namespace Firth.Compiler.LoweringMutants
open Firth.Compiler Firth.Compiler.Lowering

def intScheme : WordType.Scheme :=
  { rowVariables := [], input := .mk none [], output := .mk none [.base "Int" .many] }

def oneWord : CheckedWord :=
  { name := "one-word", scheme := intScheme, program := .cons (.lit (.int 1)) .empty }

def twoWord : CheckedWord :=
  { name := "two", scheme := intScheme, program := .cons (.word "one-word") .empty }

def dictionary : List CheckedWord := [oneWord, twoWord]

def sameCode (left right : List Target.Instruction) : Bool :=
  (Target.canonicalCode left).data == (Target.canonicalCode right).data

/-- `compileWords_ok`'s conclusion, evaluated. -/
def agrees (words : List CheckedWord) (entries : List Target.WordEntry) : Bool :=
  match nameMap words with
  | .error _ => false
  | .ok mapping =>
      words.length == entries.length && (words.zip entries).all fun (word, entry) =>
        mapping.find? (fun e => e.1 == word.name) == some (word.name, entry.name) &&
        match lowerProgram { word := word.name, words := mapping } word.program with
        | .ok code => sameCode code entry.code
        | .error _ => false

def compiled : List Target.WordEntry :=
  match compileWords dictionary with
  | .ok entries => entries
  | .error e => panic! s!"compileWords dictionary failed: {e.code} in {e.word}: {e.message}"

-- The real compiler: two entries, the second calling the first by its mangled name.
#guard compiled.length == 2
#guard compiled.map (·.name) == ["one_hword", "two"]
#guard agrees dictionary compiled

-- Entries out of order.
/--
error: Expression
  agrees dictionary compiled.reverse
did not evaluate to `true`
-/
#guard_msgs in
#guard agrees dictionary compiled.reverse

-- A word published under its source name rather than its mangled one.
def unmangled : List Target.WordEntry :=
  compiled.map fun entry =>
    { entry with name := if entry.name == "one_hword" then "one-word" else entry.name }

/--
error: Expression
  agrees dictionary unmangled
did not evaluate to `true`
-/
#guard_msgs in
#guard agrees dictionary unmangled

-- The caller lowered against an unmangled name map, so its `CALL_WORD` names a
-- word the image does not publish.
def wrongCall : List Target.WordEntry :=
  compiled.map fun entry =>
    if entry.name == "two" then { entry with code := [.callWord "one-word"] } else entry

/--
error: Expression
  agrees dictionary wrongCall
did not evaluate to `true`
-/
#guard_msgs in
#guard agrees dictionary wrongCall

/-! ## A recheck that accepts everything

`compileWords_wellTyped` is about any checker the elaborator may have. The
planted one accepts every word. There is still no image of `k`, which has no
kernel typing (`meetBody_untyped`), and there is one of its typed neighbour,
which takes a `linear` quotation first. -/

private def row (items : List WordType.ValueType) : WordType.StackType := .mk (some "ρ") items

def composed (first : WordType.Usage) : CheckedWord :=
  let quotation := WordType.ValueType.quotation (row []) (row [])
  { name := "k", program := KernelCheckTest.k.body
    scheme := {
      rowVariables := ["ρ"]
      input := row [quotation first, quotation .many, .quotation (row [quotation .linear]) (row []) .many]
      output := row [] } }

def acceptAll : Firth.Interpreter.Decls → List CheckedWord → Except CompileError Unit := fun _ _ => .ok ()

#guard (compileWordsWith acceptAll 1000 [composed .linear]).toBool
#guard (match compileWordsWith acceptAll 1000 [composed .many] with | .error (.kernelRefused "k" _) => true | _ => false)

/-- No checker of the elaborator's, and no limit, gives an image of `k`. -/
theorem no_image_of_k {recheck : Firth.Interpreter.Decls → List CheckedWord → Except CompileError Unit}
    {limit : Nat} {decls : Firth.Interpreter.Decls} {image : List Target.WordEntry} :
    compileWordsWith recheck limit [composed .many] decls ≠ .ok image := by
  intro compiled
  obtain ⟨typed, _, wellTyped, entries⟩ := compileWordsWith_wellTyped compiled
  obtain ⟨entry, same, found⟩ := entries _ (.head _)
  cases same
  have typing := wellTyped _ _ found
  exact KernelCheckTest.meetBody_untyped _ typing

end Firth.Compiler.LoweringMutants
