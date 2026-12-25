import Firth.Primitives
import compiler.Firth.Target
import compiler.Firth.WordType
import compiler.Firth.KernelTyping
import agent.Firth.Agent.ElaborateAdapter

/-!
Total, deterministic lowering of a checked kernel program into target code.

`src/runtime/vm/target-spec.md` §3 gives the lowering table and states that it
is total over the frozen atom grammar. This file implements exactly that table
and nothing else: concatenation lowers by concatenating, an empty program
lowers to an empty sequence, and every atom maps to the single instruction
sequence the table names.

Two things the table cannot cover are refused rather than approximated,
because the alternative is putting a claim into an image that the checked
program never made:

* a `World` value pushed as data, since the frozen kernel says the token
  compiles to nothing and it is never a target value;
* a primitive with no entry in `standardGamma`.

Two more refusals keep a lowered program inside what the VM will load. A
code vector longer than `Target.maxInstructions` or a quotation nested deeper
than `Target.maxNesting` is refused as `firth.compile.target-bound-exceeded`
rather than emitted as an image the VM decoder would reject, and a quotation
whose capture and consumed lists disagree in length is refused as an
unsupported value rather than encoded with a silently truncated bitmap.

Names are mangled because the two grammars differ. Firth surface words may
contain characters such as `-` that the frozen target `Name` grammar
(`[A-Za-z_][A-Za-z0-9_]*`) excludes, so `literal-int` cannot be a target word
name as written.
-/

namespace Firth.Compiler.Lowering

open Firth.Interpreter

/-- Why a checked program could not be lowered. Every case is a refusal that
names the word it came from, so a caller can report it against a source. -/
inductive CompileError where
  /-- A literal with no v0.1 target representation. -/
  | unsupportedLiteral (word : String) (detail : String)
  /-- A value with no v0.1 target representation. -/
  | unsupportedValue (word : String) (detail : String)
  /-- A dictionary word the request never defined. -/
  | unknownWord (word : String) (name : String)
  /-- A primitive outside the language registry. -/
  | unknownPrimitive (word : String) (name : String)
  /-- A source name that cannot be mangled into a target name. -/
  | invalidName (word : String) (detail : String)
  /-- Two words that mangle to the same target name. -/
  | collidingName (word : String) (name : String)
  /-- An erased word type that could not be rendered canonically. -/
  | invalidWordType (word : String) (detail : String)
  /-- The supplied kernel body does not have its declared type or ownership. -/
  | checkingFailed (word : String) (detail : String)
  /-- The kernel's rules do not give the body its declared type, and the
  elaborator's checker accepted it: a defect of the toolchain
  (`dec.kernel-checked-elaboration`). -/
  | kernelRefused (word : String) (detail : String)
  /-- The kernel check stopped at a limit before it decided. -/
  | kernelGaveUp (word : String) (detail : String)
  /-- The lowered code exceeds an admission bound of the VM. -/
  | targetBoundExceeded (word : String) (detail : String)
  /-- A primitive or a literal at a data type nested deeper than
  `maxTypeNesting` lets the name of a primitive, or the element type of a
  sequence value, be. -/
  | typeTooDeep (word : String) (type : String)
  deriving Repr, BEq

/-- The stable code a refusal reports on the wire. -/
def CompileError.code : CompileError → String
  | .unsupportedLiteral .. => "firth.compile.unsupported-literal"
  | .unsupportedValue .. => "firth.compile.unsupported-value"
  | .unknownWord .. => "firth.compile.unknown-word"
  | .unknownPrimitive .. => "firth.compile.unknown-primitive"
  | .invalidName .. => "firth.compile.invalid-name"
  | .collidingName .. => "firth.compile.colliding-name"
  | .invalidWordType .. => "firth.compile.invalid-word-type"
  | .checkingFailed .. => "firth.compile.typecheck-failed"
  | .kernelRefused .. => "firth.compile.kernel-check-refused"
  | .kernelGaveUp .. => "firth.compile.kernel-check-gave-up"
  | .targetBoundExceeded .. => "firth.compile.target-bound-exceeded"
  | .typeTooDeep .. => "firth.compile.type-too-deep"

/-- The word a refusal came from. -/
def CompileError.word : CompileError → String
  | .unsupportedLiteral word _ | .unsupportedValue word _
  | .unknownWord word _ | .unknownPrimitive word _
  | .invalidName word _
  | .collidingName word _ | .invalidWordType word _
  | .checkingFailed word _ | .kernelRefused word _ | .kernelGaveUp word _
  | .targetBoundExceeded word _ | .typeTooDeep word _ => word

/-- A deterministic message naming what was refused. -/
def CompileError.message : CompileError → String
  | .unsupportedLiteral _ detail => s!"literal has no v0.1 target representation: {detail}"
  | .unsupportedValue _ detail => s!"value has no v0.1 target representation: {detail}"
  | .unknownWord _ name => s!"unknown dictionary word: {name}"
  | .unknownPrimitive _ name => s!"unknown primitive: {name}"
  | .invalidName _ detail => s!"name cannot be mangled into a target name: {detail}"
  | .collidingName _ name => s!"two source words mangle to the same target name: {name}"
  | .invalidWordType _ detail => s!"erased word type is not canonical: {detail}"
  | .checkingFailed _ detail => s!"kernel recheck failed: {detail}"
  | .kernelRefused _ detail =>
      s!"this is a defect of the Firth toolchain and not an error in the program, so please report it with the source: the checker accepts the word, but {detail}"
  | .kernelGaveUp _ detail =>
      s!"the kernel check gave up before it could tell whether the word is well typed: {detail}"
  | .targetBoundExceeded _ detail => s!"target admission bound exceeded: {detail}"
  | .typeTooDeep _ type => s!"a data type nests too deep for the VM to read: {type}"

private def hexDigits : Array Char :=
  #['0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f']

private def isTargetAlpha (byte : UInt8) : Bool :=
  (65 ≤ byte && byte ≤ 90) || (97 ≤ byte && byte ≤ 122)

private def isTargetDigit (byte : UInt8) : Bool := 48 ≤ byte && byte ≤ 57

/-- Mangles one source byte into target-name characters.

The mapping is injective by construction: an underscore in the result is
always a tag prefix, never a source underscore, so no two distinct source
names can produce the same target name. `_` becomes `_u`, `-` becomes `_h`,
and every other byte becomes `_x` followed by two lowercase hex digits. -/
private def mangleByte (byte : UInt8) : String :=
  if isTargetAlpha byte || isTargetDigit byte then
    String.singleton (Char.ofNat byte.toNat)
  else if byte == 95 then "_u"
  else if byte == 45 then "_h"
  else
    "_x" ++ String.singleton hexDigits[byte.toNat / 16]!
      ++ String.singleton hexDigits[byte.toNat % 16]!

/-- Maps a Firth surface word name onto a canonical target word name.

A mangled name that would start with a digit is prefixed with `_d`, which no
mangled source name can otherwise produce, so injectivity survives the fix. -/
def mangle (name : String) : Except String String := Id.run do
  let bytes := name.toUTF8
  if bytes.size == 0 then return .error "empty name"
  let mut mangled := ""
  for index in [0:bytes.size] do
    mangled := mangled ++ mangleByte (bytes.get! index)
  if isTargetDigit (bytes.get! 0) then
    mangled := "_d" ++ mangled
  return .ok mangled

/-- The lowering environment: the word being lowered, for error attribution,
and the mangled name of every word the request defines. -/
structure Context where
  word : String
  words : List (String × String)
  /-- The types the program declares. -/
  decls : Decls := []
  deriving Repr

/- `resolveWord`, `lowerLiteral` and the lowering functions below are public
so that `LoweringFacts.lean` and the compiler simulation proof can unfold
them. Keep them public. -/
def resolveWord (context : Context) (name : String) : Except CompileError String :=
  match context.words.find? (fun entry => entry.1 == name) with
  | some entry => .ok entry.2
  | none => .error (.unknownWord context.word name)

def lowerLiteral (context : Context) : Literal → Except CompileError Target.Value
  | .int value =>
      -- The target integer is a signed 64-bit value (§2).
      if Target.isInt64 value then .ok (.int value)
      else .error (.unsupportedLiteral context.word s!"int literal exceeds the target integer: {value}")
  | .bool value => .ok (.bool value)
  | literal =>
      -- Any other data value is one target value, whole (§2).
      if maxTypeNesting + 1 < literal.dataType.nesting then
        .error (.typeTooDeep context.word literal.dataType.render)
      else if !literal.wellTyped context.decls then .error (.unsupportedLiteral context.word
        s!"a sequence holds a value that is not of its element type: {literal.dataType.render}")
      else if literal.inRange then .ok (.data literal)
      else .error (.unsupportedLiteral context.word
        s!"sequence element exceeds the target integer: {literal.firstOutOfRange.getD 0}")

/-- The target runs every primitive of `standardGamma`, under the same key. Any
other key is refused, and so is one whose type nests deeper than a spelling
may: the VM would not read it back. -/
def lowerPrimitive (context : Context) (key : PrimKey) :
    Except CompileError (List Target.Instruction) :=
  if maxTypeNesting < key.nesting then .error (.typeTooDeep context.word key.render)
  else if ((standardGamma context.decls).primitive key).isSome then .ok [.prim key]
  else .error (.unknownPrimitive context.word key.surfaceName)

mutual

/-- Unchecked representation helper for `lower(p)`, per the §3 table.
This does not authenticate typing, source origin or proofs. Call `compileWords`
for dictionary-wide type and ownership admission before emitting an image. -/
def lowerProgram (context : Context) :
    Firth.Interpreter.Program → Except CompileError (List Target.Instruction)
  | .empty => .ok []
  | .cons head tail => do
      let first ← lowerAtom context head
      let rest ← lowerProgram context tail
      pure (first ++ rest)

def lowerAtom (context : Context) :
    Atom → Except CompileError (List Target.Instruction)
  | .lit value => do pure [.pushLiteral (← lowerLiteral context value)]
  -- `push` is the interpreter's own run-time step for `dip` and `quote`, at no
  -- cost; the elaborator never writes one, and no target instruction pushes a
  -- value for free (`todo.compiler-source-push-atoms`).
  | .push _ =>
      .error (.unsupportedValue context.word
        "an administrative push atom is a run-time step of the interpreter, not source")
  | .quotation body => do pure [.pushQuote (← lowerProgram context body) [] []]
  | .dup => .ok [.dup]
  | .drop => .ok [.drop]
  | .swap => .ok [.swap]
  | .pick depth => .ok [.pick depth]
  | .roll depth => .ok [.roll depth]
  | .dip => .ok [.dip]
  | .call => .ok [.call]
  | .compose => .ok [.compose]
  | .quote => .ok [.quote]
  | .ifThenElse => .ok [.ifThenElse]
  | .word name => do pure [.callWord (← resolveWord context name)]
  | .prim key => lowerPrimitive context key

end

/-- One caller-supplied word. The historical name is not evidence of checking.
`compileWords` rechecks this public structure on every invocation. -/
structure CheckedWord where
  name : String
  scheme : WordType.Scheme
  program : Firth.Interpreter.Program
  deriving BEq

/-- `nameMapOf` after the names in `mapping` have been mapped: each further
name is mangled and appended, unless another name already took its target. -/
def nameMapFrom (mapping : List (String × String)) :
    List String → Except CompileError (List (String × String))
  | [] => .ok mapping
  | name :: rest =>
      match mangle name with
      | .error detail => .error (.invalidName name detail)
      | .ok mangled =>
          if mapping.any (fun entry => entry.2 == mangled) then
            .error (.collidingName name mangled)
          else nameMapFrom (mapping ++ [(name, mangled)]) rest

/-- Builds the source-to-target name map from source word names, refusing an
unmanglable or colliding name before any lowering happens. -/
def nameMapOf (names : List String) : Except CompileError (List (String × String)) :=
  nameMapFrom [] names

/-- `nameMapOf` over a dictionary's words, in declaration order. -/
def nameMap (words : List CheckedWord) : Except CompileError (List (String × String)) :=
  nameMapOf (words.map (·.name))

private def checkingUsage : WordType.Usage → Firth.Elaborator.StackEffect.AUsage
  | .many => .many
  | .linear => .linear

mutual
  private partial def checkingType : WordType.ValueType → Firth.Elaborator.StackEffect.AType
    | .base "World" usage => Firth.Agent.Elaborate.surfaceBase (checkingUsage usage) .world
    | .base name usage =>
        match DataType.parse name with
        | some type => Firth.Agent.Elaborate.surfaceBase (checkingUsage usage) (.data type)
        -- `WordType.render` has refused such a name before.
        | none => .con name [] (checkingUsage usage)
    | .quotation input output usage =>
        .quotation (checkingStack input) (checkingStack output) (checkingUsage usage)

  private partial def checkingStack : WordType.StackType → Firth.Elaborator.StackEffect.AStack
    | .mk row items =>
        let initial := match row with
          | none => Firth.Elaborator.StackEffect.AStack.empty
          | some name => .row (.rigid name)
        items.foldl (fun stack item => .snoc stack (checkingType item)) initial
end

private def checkingScheme (scheme : WordType.Scheme) : Firth.Elaborator.StackEffect.Scheme :=
  { rowVariables := scheme.rowVariables
    input := checkingStack scheme.input
    output := checkingStack scheme.output }

private def checkingSpan : Firth.Elaborator.Span :=
  { start := { offset := 0, line := 1, column := 1 }
    stop := { offset := 0, line := 1, column := 1 } }

private def locatedProgram : Firth.Interpreter.Program → Firth.Elaborator.KernelProgram
  | .empty => []
  | .cons atom tail => { span := checkingSpan, atom } :: locatedProgram tail

/-- Rechecks every body against the complete dictionary, never just the entry.
All types have been rendered first, which refuses duplicate/unbound rows and
unrepresentable quotation nesting before conversion to the real checker. -/
private def recheckWords (decls : Decls) (words : List CheckedWord) : Except CompileError Unit := do
  let env : Firth.Elaborator.StackEffect.Env :=
    { Firth.Agent.Elaborate.kernelTyping decls with
      word := fun name => (words.find? (·.name == name)).map (fun word => checkingScheme word.scheme) }
  for word in words do
    match Firth.Elaborator.StackEffect.check env (checkingScheme word.scheme)
        (locatedProgram word.program) checkingSpan with
    | .error diagnostic => throw (.checkingFailed word.name diagnostic.code)
    | .ok _ => pure ()

/-- The target `body_digest` of one word's kernel program: the program lowered
exactly as `compileWords` lowers it, in a dictionary whose source word names
are `names` in declaration order.

This does not recheck typing. It exists so a kernel program exported to Lean
(`src/exports/`) can be rebound to the digest in the image the VM runs. -/
def bodyDigest (names : List String) (word : String) (program : Firth.Interpreter.Program)
    (decls : Decls := []) : Except CompileError ByteArray := do
  let code ← lowerProgram { word, words := ← nameMapOf names, decls } program
  pure (Target.bodyDigest code)

/-- One word lowered and its type rendered, refusing what the VM would not
load. `compileWords` prepares every word before rechecking any. -/
def prepareWord (decls : Decls) (mapping : List (String × String)) (word : CheckedWord) :
    Except CompileError (CheckedWord × String × List Target.Instruction) := do
  let code ← lowerProgram { word := word.name, words := mapping, decls } word.program
  if !Target.wellFormedCode code then
    throw (.unsupportedValue word.name "quotation capture and consumed lists differ in length")
  if let some detail := Target.boundViolation code then
    throw (.targetBoundExceeded word.name detail)
  let erased ←
    match WordType.render word.scheme decls with
    | .error detail => throw (.invalidWordType word.name detail)
    | .ok rendered => pure rendered
  pure (word, erased, code)

/-- The published entry of one prepared word, under its mangled name. -/
def wordEntry (mapping : List (String × String)) :
    CheckedWord × String × List Target.Instruction → Except CompileError Target.WordEntry
  | (word, erased, code) => do
      let target ←
        match mapping.find? (fun entry => entry.1 == word.name) with
        | some entry => pure entry.2
        | none => throw (.invalidName word.name "name was not mapped")
      pure {
        name := target
        erasedWordType := erased
        code
        kernelEvidenceDigest := Digest.sha256 (Target.canonicalCode code)
        refinementEvidenceDigest := Digest.sha256 erased.toUTF8
        generation := 0 }

/-- A word as the kernel check takes it. -/
def CheckedWord.kernelWord (word : CheckedWord) : KernelTyping.Word := (word.name, word.scheme, word.program)

/-- Types every body at its declared type by the kernel's own rules
(`KernelTyping.check`, `dec.kernel-checked-elaboration`). -/
def kernelCheck (decls : Decls) (words : List CheckedWord) (limit : Nat) : Except CompileError Unit :=
  match KernelTyping.check decls (words.map (·.kernelWord)) limit with
  | .ok _ => .ok ()
  | .error error => match error with
      | .gaveUp word _ => .error (.kernelGaveUp word error.message)
      | _ => .error (.kernelRefused error.word error.message)

/-- `compileWords`, with the elaborator's checker given as `recheck`, and the
steps that the kernel check's search may take. Whatever `recheck` accepts, the
kernel check follows it, so `compileWordsWith_wellTyped`
(`LoweringFacts.lean`) holds for any `recheck` and any limit. Only the tests
give other ones: a checker with a fault, and a small limit. -/
def compileWordsWith (recheck : Decls → List CheckedWord → Except CompileError Unit)
    (kernelLimit : Nat) (words : List CheckedWord) (decls : Decls := []) : Except CompileError (List Target.WordEntry) := do
  let mapping ← nameMap words
  let prepared ← words.mapM (prepareWord decls mapping)
  recheck decls words
  kernelCheck decls words kernelLimit
  prepared.mapM (wordEntry mapping)

/-- Admits a dictionary by actual type/ownership checking, then emits entries.
Two checkers run: the elaborator's (`recheckWords`), and then the one for the
kernel's own rules (`kernelCheck`), which is proved sound. So an image exists
only for a dictionary that is well typed in the kernel (`compileWords_wellTyped`,
`LoweringFacts.lean`).

Representation checks keep their existing stable errors. No partially lowered
entry escapes when another word fails checking. Callers cannot bypass this
check by constructing `CheckedWord` or by writing JSON evidence markers.

The target v1 evidence slots are legacy content identifiers: the first hashes
canonical code, the second the erased type. Neither is an authenticated proof,
and the second does not establish a refinement. The adapter reports that
limitation separately; target-image/patch authentication remains a different
boundary. `compileWords_correct` (`LoweringSimulation.lean`) is the
correctness theorem about what this function emits. -/
def compileWords (words : List CheckedWord) (decls : Decls := []) : Except CompileError (List Target.WordEntry) :=
  compileWordsWith recheckWords Search.workLimit words decls

end Firth.Compiler.Lowering
