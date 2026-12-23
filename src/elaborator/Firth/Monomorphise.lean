import Std.Data.HashMap
import elaborator.Firth.DataLowering

/-!
# One dictionary word for each use of a generic word

A generic word binds type variables, or takes a `^linear` quotation, whose
usage each call chooses (`dec.generic-words`). It is checked once, for every
type, with its file. The kernel has no such words: its word types quantify
rows only. So once every file of a program is checked, `monomorphise` makes
one word of the dictionary, an instance, for each choice of types and usages
the program reaches, and names it in each call: `map[Int,Bool]`.

The checker found what each call chooses (`Site`). This module puts those
names in the programs (`resolveCalls`) and makes the instances. It then checks
two things of every word it wrote: that it is the source's word with nothing
changed but calls of `f` made calls of an instance of `f` (`onlyNamed`), and
that the ordinary checker accepts it against the instances' types.

Last, each operation on a declared type is written as the kernel's primitives
at the closed types the program reaches (`DataLowering.lean`), and each word
that has one is checked again, against the types those declarations give the
primitives.

A primitive with a type parameter is resolved the same way, to its key at
those types (`prim seq.at` to `seq.at[Int]`).
-/

namespace Firth.Elaborator

open Firth.Interpreter (Atom Program Value)
open Firth.Elaborator.StackEffect

/-! ## Naming what a call chose -/

namespace StackEffect.Site

/-- The dictionary key of what the call runs: `none` while a type of the
caller's own is still in it. -/
def key? (site : Site) : Option String :=
  let member := if !site.primitive then none else match site.types with
    | [(_, type)] => genericKey? site.callee type
    | _ => none
  (member.map (·.render)).orElse fun _ => instanceName site.callee (site.types.map (·.2)) (site.usages.map (·.2))

/-- The call as it is in the instance of its word that `into` gives. -/
def subst (into : Substitution) (site : Site) : Site :=
  { site with
    types := site.types.map fun (name, type) => (name, into.type type)
    usages := site.usages.map fun (name, usage) => (name, into.usage usage) }

end StackEffect.Site

/-- The name `names` gives the next `word` or `prim` atom, if any. -/
private def nextName (names : List (Nat × String)) : StateM Nat (Option String) := do
  pure (names.lookup (← getModify (· + 1)))

mutual
  private partial def renameAtom (names : List (Nat × String)) : Atom → StateM Nat Atom
    | .word name => return .word ((← nextName names).getD name)
    | .prim key => return .prim (match ← nextName names with
        | some name => (Firth.Interpreter.PrimKey.parse name).getD (.named name)
        | none => key)
    | .quotation body => .quotation <$> renameProgram names body
    | .push (.quotation body usage) => do pure (.push (.quotation (← renameProgram names body) usage))
    | atom => pure atom

  private partial def renameProgram (names : List (Nat × String)) : Program → StateM Nat Program
    | .empty => pure .empty
    | .cons atom rest => do
        let atom ← renameAtom names atom
        pure (.cons atom (← renameProgram names rest))
end

/-- A quotation's located atoms and its body say the same thing twice, and the
checker refuses the program unless they agree. -/
private partial def renameLocated (names : List (Nat × String)) (program : KernelProgram) :
    StateM Nat KernelProgram :=
  program.mapM fun item => do
    if item.children.isEmpty then pure { item with atom := ← renameAtom names item.atom } else
    match item.atom with
    | .quotation _ =>
        let children ← renameLocated names item.children
        pure { item with children, atom := .quotation (toProgram children) }
    | _ => pure { item with atom := ← renameAtom names item.atom }

/-- `program` with the key of each call in `sites` whose types are known in
place of the name the source gives it. Atoms are counted in the order the
checker counted them (`Site.index`). -/
def resolveCalls (sites : List Site) (program : KernelProgram) : KernelProgram :=
  ((renameLocated (sites.filterMap fun site => site.key?.map (site.index, ·)) program).run 0).1

mutual
  /-- Whether `after` is `before` with nothing changed but the names of
  called words and primitives, each into the name of an instance of the same
  one. It is written apart from `resolveCalls`, which it checks. -/
  private partial def onlyNamedAtom : Atom → Atom → Bool
    | .word before, .word after => after == before || sourceWordOf after == before
    | .prim before, .prim after => after == before || sourceWordOf after.render == before.render ||
        inFamily before.surfaceName after
    | .quotation before, .quotation after => onlyNamedProgram before after
    | .push (.quotation before usage), .push (.quotation after usage') =>
        usage == usage' && onlyNamedProgram before after
    | before, after => before == after

  private partial def onlyNamedProgram : Program → Program → Bool
    | .empty, .empty => true
    | .cons before rest, .cons after rest' => onlyNamedAtom before after && onlyNamedProgram rest rest'
    | _, _ => false
end

/-- `onlyNamedAtom` for a word's located program, its quotations' located
atoms included. -/
partial def onlyNamed (before after : KernelProgram) : Bool :=
  before.length == after.length && (before.zip after).all fun (before, after) =>
    before.span == after.span && before.childSpans == after.childSpans &&
      onlyNamedAtom before.atom after.atom && onlyNamed before.children after.children

/-! ## The pass -/

/-- The most instances one program may need. -/
def maxInstances : Nat := 4096

/-- Where in the source an instance was first asked for: the call, outside
every generic word, that leads to it. -/
private structure Root where
  file : Nat
  word : String
  span : Span

/-- An instance the program needs. `via` are the generic words between the
root's call and this one, outermost first. -/
private structure Request where
  callee : String
  types : List (String × AType)
  usages : List (String × AUsage)
  root : Root
  via : List String := []

/-- Where a generic word, or one it calls with its own variable, needs a type
to be data: one whose values may be copied, or held in the type `holder`. -/
private structure Origin where
  word : String
  path : String
  span : Span
  holder : Option AType

private abbrev Needs := Std.HashMap String (List (String × Origin))

/-- Every generic word's needs, those of the words it hands its variables to
included. -/
private partial def allNeeds (words : List (String × CheckedWord)) : Needs :=
  let start : Needs := words.foldl (init := {}) fun found (path, word) =>
    found.insert word.name (word.needs.foldl (init := []) fun needs need =>
      if needs.any (·.1 == need.typeVariable) then needs
      else needs ++ [(need.typeVariable, { word := word.name, path, span := need.span, holder := need.holder })])
  let rec settle (needs : Needs) : Needs :=
    let (next, changed) := words.foldl (init := (needs, false)) fun (needs, changed) (_, word) =>
      word.sites.foldl (init := (needs, changed)) fun (needs, changed) site =>
        ((needs.get? site.callee).getD []).foldl (init := (needs, changed)) fun (needs, changed) (name, origin) =>
          match site.types.lookup name with
          | some (.var own) =>
              let mine := (needs.get? word.name).getD []
              if mine.any (·.1 == own) then (needs, changed)
              else (needs.insert word.name (mine ++ [(own, origin)]), true)
          | _ => (needs, changed)
    if changed then settle next else next
  settle start

/-- The calls in `word` of a generic word at the world, or another linear
type, that copies or drops a value of that type or holds it in another. -/
private def copiedArguments (needs : Needs) (word : CheckedWord) : List PipelineDiagnostic :=
  word.sites.filterMap fun site => do
    let (name, origin) ← ((needs.get? site.callee).getD []).find? fun (name, _) =>
      (site.types.lookup name).any (·.usage == .linear)
    let reason : TypeArgumentReason := match origin.holder with
      | none => .copied origin.word origin.path origin.span
      | some holder => .held origin.word origin.path origin.span holder
    some (.stackEffect {
      code := reason.code, primary := site.span, state := .empty, subject := some site.callee
      word := some word.name
      typeArgument := some { callee := site.callee, typeVariable := name, type := site.types.lookup name, reason } })

/-- The program with one word for each instance it reaches, and every call of
a generic word naming one. `files` are its files in load order, each checked
(`elaborateWith`), and `env` the environment they were checked in, without
their words. `wanted` names instances to make whether or not the program
reaches them (`readInstanceName`), for a library that calls none itself; one
that names no generic word, not all its arguments, or a type the word cannot
be used at, is passed over.
Refused with reports, each in one of the files, when a call chooses a type its
callee cannot be used at, or when there are more than `limit`. The declared
types the program reaches are in `CheckedProgram.instances` of the file that
declares each. -/
def monomorphise (env : Env) (files : List (Source × CheckedProgram))
    (wanted : List (String × List AType × List AUsage) := []) (limit : Nat := maxInstances) :
    Except (List (Source × PipelineDiagnostic)) (List (Source × CheckedProgram)) := do
  let all : List (Nat × Source × CheckedWord) := files.zipIdx.flatMap fun ((source, program), file) =>
    program.words.map fun word => (file, source, word)
  let types := files.flatMap fun (_, program) => program.types
  if types.isEmpty && !all.any (fun (_, _, word) => word.scheme.isGeneric || !word.sites.isEmpty) then
    return files
  let operations := operationTable types
  let operationSchemes : Std.HashMap String Scheme := types.foldl (init := {}) fun table type =>
    (generatedWords type).foldl (init := table) fun table word =>
      match schemeOfEffect word.effect with
      | .ok scheme => table.insert word.name scheme
      | .error _ => table
  -- An operation at given types, by the name `resolveCalls` gives it.
  let operationScheme (name : String) : Option Scheme := do
    let scheme ← operationSchemes.get? (sourceWordOf name)
    let ((_, arguments), _) ← operationNamed operations name
    let into : Substitution := { types := scheme.typeVariables.zip arguments }
    some { scheme with
      input := into.stack scheme.input, output := into.stack scheme.output, typeVariables := [] }
  let env : Env := { env with
    typeInfo := env.typeInfo.map (typeTable · types)
    word := fun name => (operationScheme name).orElse fun _ => env.word name }
  let templates : Std.HashMap String (Nat × CheckedWord) := all.foldl (init := {}) fun found (file, _, word) =>
    if word.scheme.isGeneric then found.insert word.name (file, word) else found
  let needs := allNeeds ((all.filter fun (_, _, word) => word.scheme.isGeneric).map
    fun (_, source, word) => (source.path, word))
  match all.flatMap fun (_, source, word) => (copiedArguments needs word).map (source, ·) with
  | faults@(_ :: _) => throw faults
  | [] =>
  let refusal (root : Root) (diagnostic : StackEffect.Diagnostic) : List (Source × PipelineDiagnostic) :=
    ((files[root.file]?.map fun (source, _) =>
      (source, PipelineDiagnostic.stackEffect { diagnostic with
        primary := root.span, word := some root.word })).toList)
  -- The marks of private names came after each file was checked, and count in
  -- the size of a type. What a generic word is used at is sized below, but one
  -- that nothing uses, and the fields of a type, are sized here.
  for (file, _, word) in all do
    if !word.scheme.isGeneric then continue
    let root : Root := { file, word := word.name, span := word.boundary }
    if let some type := (word.scheme.input.oversized?).orElse fun _ => word.scheme.output.oversized? then
      throw <| refusal root {
        code := "firth.type.type-size", primary := root.span, state := .empty
        subject := some (match type with | .con name .. => name | _ => word.name), typePlace := some "" }
    for site in word.sites do
      let scheme? := if site.primitive then env.primitive site.callee else
        ((templates.get? site.callee).map (·.2.scheme)).orElse fun _ => operationSchemes.get? site.callee
      if scheme?.any (callTooLarge · site.types) then
        throw <| refusal { root with span := site.span } {
          code := "firth.type.type-size", primary := site.span, state := .empty, subject := some site.callee }
  for (source, program) in files do
    for type in program.types do
      for (field, written) in type.cases.flatMap (·.fields) do
        if !(fieldType written).fits then
          throw [(source, .stackEffect {
            code := "firth.type.type-size", primary := written.span, state := .empty
            subject := some type.key, typePlace := some field.name })]
  let callsOf (word : CheckedWord) (root : Site → Root) (via : List String) : List Request :=
    word.sites.filterMap fun site =>
      if site.primitive || !templates.contains site.callee then none
      else some { callee := site.callee, types := site.types, usages := site.usages, root := root site, via }
  let resolved (word : CheckedWord) : CheckedWord :=
    if word.sites.isEmpty then word else { word with program := resolveCalls word.sites word.program }
  let mut queue : List Request := all.flatMap fun (file, _, word) =>
    if word.scheme.isGeneric then [] else
      callsOf word (fun site => { file, word := word.name, span := site.span }) []
  for (callee, types, usages) in wanted do
    if let some (file, word) := templates.get? callee then
      -- One with another number of arguments names no instance.
      if types.length != word.scheme.typeVariables.length ||
          usages.length != word.scheme.usageParams.length then continue
      let types := word.scheme.typeVariables.zip types
      if (argumentFault env callee word.scheme types).isSome ||
          ((needs.get? callee).getD []).any fun (name, _) => (types.lookup name).any (·.usage == .linear) then continue
      queue := queue ++ [{
        callee, types, usages := word.scheme.usageParams.zip usages
        root := { file, word := callee, span := word.boundary } }]
  -- The instances made so far, by key, and for each generic word its own in
  -- the order they were asked for.
  let mut made : Std.HashMap String Unit := {}
  let mut instances : List (String × Root × CheckedWord) := []
  let mut pending : List Request := []
  repeat
    if queue.isEmpty then
      if pending.isEmpty then break
      queue := pending.reverse
      pending := []
    let request :: rest := queue | break
    queue := rest
    let some (_, template) := templates.get? request.callee | continue
    let tooLarge (maker : Option (String × String)) := refusal request.root {
      code := "firth.type.type-size", primary := request.root.span, state := .empty
      subject := some ((request.via ++ [request.callee]).headD request.callee), typeMaker := maker }
    if callTooLarge template.scheme request.types then throw <| tooLarge none
    -- Before its name: a type that is no data type, `Seq World`, has none.
    if let some fault := argumentFault env request.callee template.scheme request.types then
      throw <| refusal request.root {
          code := fault.reason.code, primary := request.root.span, state := .empty
          subject := some ((request.via ++ [request.callee]).headD request.callee)
          typeArgument := some { fault with via := request.via } }
    let some key := instanceName request.callee (request.types.map (·.2)) (request.usages.map (·.2))
      | throw <| refusal request.root {
          code := "firth.internal.instance-recheck", primary := request.root.span, state := .empty
          subject := some request.callee, instanceFailure := some (request.callee, "an argument is not known") }
    if made.contains key then continue
    if made.size ≥ limit then
      throw <| refusal request.root {
          code := "firth.type.instance-limit", primary := request.root.span, state := .empty
          subject := some ((request.via ++ [request.callee]).headD request.callee) }
    made := made.insert key ()
    let into : Substitution := { types := request.types, usages := request.usages }
    -- What the word's own calls are at these types: each type is sized before
    -- it is built, and held to its callee as the source's calls were, though
    -- the needs found above leave nothing for that to refuse.
    let sizes := request.types.map fun (name, type) => (name, type.measure)
    for site in template.sites do
      if site.types.any (!·.2.fits fun name => (sizes.lookup name).getD (1, 0)) then
        throw <| tooLarge (some (request.callee, site.callee))
      let scheme? := if site.primitive then env.primitive site.callee else
        ((templates.get? site.callee).map (·.2.scheme)).orElse fun _ => operationSchemes.get? site.callee
      let some scheme := scheme? | continue
      let types := (site.subst into).types
      if callTooLarge scheme types then throw <| tooLarge (some (request.callee, site.callee))
      if templates.contains site.callee then continue
      if let some fault := argumentFault env site.callee scheme types site.primitive then
        throw <| refusal request.root {
          code := "firth.internal.instance-recheck", primary := request.root.span, state := .empty
          subject := some request.callee, instanceFailure := some (key, fault.reason.code) }
    let word : CheckedWord := { template with
      name := key
      scheme := { template.scheme with
        input := into.stack template.scheme.input, output := into.stack template.scheme.output
        typeVariables := [], usageParams := [] }
      sites := template.sites.map (·.subst into)
      warnings := [], needs := [] }
    instances := (request.callee, request.root, resolved word) :: instances
    pending := (callsOf word (fun _ => request.root)
      (if request.via.contains request.callee then request.via else request.via ++ [request.callee])).reverse ++ pending
  let ordered := instances.reverse
  let words : List (Nat × List (Root × CheckedWord)) := files.zipIdx.map fun ((_, program), file) =>
    (file, program.words.flatMap fun word =>
      if word.scheme.isGeneric then
        ordered.filterMap fun (callee, root, made) => if callee == word.name then some (root, made) else none
      else [({ file, word := word.name, span := word.boundary }, resolved word)])
  -- What the result rests on: every word the pass wrote is the source's word
  -- with its calls named, and is accepted against the instances' types.
  let written : Std.HashMap String KernelProgram := all.foldl (init := {}) fun found (_, _, word) =>
    found.insert word.name word.program
  let schemes : Std.HashMap String Scheme := words.foldl (init := {}) fun found (_, words) =>
    words.foldl (init := found) fun found (_, word) => found.insert word.name word.scheme
  let final : Env := { env with
    word := fun name => (schemes.get? name).orElse fun _ => env.word name
    primitive := fun name => (memberScheme? name).orElse fun _ => env.primitive name }
  for (_, words) in words do
    for (root, word) in words do
      let rewritten := made.contains word.name || !word.sites.isEmpty
      if rewritten then
        let failed (reason : String) := refusal root {
          code := "firth.internal.instance-recheck", primary := root.span, state := .empty
          subject := some (sourceWordOf word.name)
          instanceFailure := some (word.name, reason) }
        if !(written.get? (sourceWordOf word.name)).any (onlyNamed · word.program) then
          throw <| failed "its program is not the one written"
        if let .error failure := check final word.scheme word.program word.boundary then
          throw <| failed failure.code
  let generic (program : CheckedProgram) := program.words.filter (·.scheme.isGeneric)
  if types.isEmpty then
    return (files.zip words).map fun ((source, program), (_, words)) =>
      (source, { program with words := words.map (·.2), generic := generic program })
  -- The declared types each word names an operation of, declares or calls a
  -- word at, and those that their values hold.
  let mut reached : List TypeUse := []
  let mut instanceOf : Std.HashMap String Unit := {}
  for (_, words) in words do
    for (root, word) in words do
      let mentioned := (stackValues word.scheme.input).1 ++ (stackValues word.scheme.output).1 ++
        word.sites.flatMap (·.types.map (·.2))
      let start := usedTypes operations word.program ++ mentioned.flatMap (declaredIn types)
      let fresh := start.filter fun (type, arguments) =>
        (typeName? type.key arguments).any fun name => !instanceOf.contains name
      if fresh.isEmpty then continue
      let found ← match reachableTypes types fresh (limit + 1) with
        | .ok found => pure found
        | .error (type, _, field) => throw <| refusal root {
            code := "firth.type.type-size", primary := root.span, state := .empty
            subject := some type.key, typePlace := if field.isEmpty then none else some field }
      for (type, arguments) in found do
        let some name := typeName? type.key arguments | continue
        if instanceOf.contains name then continue
        if instanceOf.size ≥ limit then
          throw <| refusal root {
            code := "firth.type.instance-limit", primary := root.span, state := .empty, subject := some type.key }
        instanceOf := instanceOf.insert name ()
        reached := (type, arguments) :: reached
  let inFile (program : CheckedProgram) : Firth.Interpreter.Decls :=
    typeInstances (reached.reverse.filter fun (type, _) => program.types.any (·.key == type.key))
  let decls := files.flatMap fun (_, program) => inFile program
  let lowered : Env := { final with
    -- No operation is a word any longer.
    word := fun name => (schemes.get? name).orElse fun _ =>
      if operations.contains (sourceWordOf name) then none else env.word name
    primitive := fun name => (keyScheme? decls name).orElse fun _ => env.primitive name }
  let words ← words.mapM fun (file, words) => do
    let words ← words.mapM fun (root, word) => do
      if (usedTypes operations word.program).isEmpty && !word.sites.any (·.primitive) then pure (root, word) else
      let word := { word with program := lowerOperations operations word.program, sites := [] }
      if let .error failure := check lowered word.scheme word.program word.boundary then
        throw <| refusal root {
          code := "firth.internal.instance-recheck", primary := root.span, state := .empty
          subject := some (sourceWordOf word.name), instanceFailure := some (word.name, failure.code) }
      pure (root, word)
    pure (file, words)
  pure ((files.zip words).map fun ((source, program), (_, words)) =>
    (source, { program with
      words := words.map (·.2), generic := generic program, instances := inFile program }))

end Firth.Elaborator
