import Std.Data.HashMap
import elaborator.Firth.Imports

/-!
# One dictionary word for each use of a generic word

A generic word binds type variables, or takes a `^linear` quotation, whose
usage each call chooses (`dec.generic-words`). It is checked once, for every
type, with its file. The kernel has no such words: its word types quantify
rows only. So once every file of a program is checked, `monomorphise` makes
one word of the dictionary, an instance, for each choice of types and usages
the program reaches, and names it in each call: `map[Int,Bool]`.

The checker found what each call chooses (`Site`). This module puts those
names in the programs (`resolveCalls`), makes the instances, and then checks
every word it wrote against the instances' types with the ordinary checker, so
neither the resolution nor the substitution has to be trusted.

A primitive with a type parameter is resolved the same way, by the key the
environment gives it at those types (`prim seq.at` at `seq.at[Int]`). No
primitive has one yet.
-/

namespace Firth.Elaborator

open Firth.Interpreter (Atom Program Value)
open Firth.Elaborator.StackEffect

/-! ## Naming what a call chose -/

namespace StackEffect.Site

/-- The dictionary key of what the call runs: `none` while a type of the
caller's own is still in it. -/
def key? (site : Site) : Option String :=
  instanceName site.callee (site.types.map (·.2)) (site.usages.map (·.2))

/-- The call as it is in the instance of its word that `into` gives. -/
def subst (into : Substitution) (site : Site) : Site :=
  { site with
    types := site.types.map fun (name, type) => (name, into.type type)
    usages := site.usages.map fun (name, usage) => (name, into.usage usage) }

end StackEffect.Site

/-- The next `word` or `prim` atom's name: the one `names` gives for its
index, or its own. -/
private def nextName (names : List (Nat × String)) (own : String) : StateM Nat String := do
  let index ← getModify (· + 1)
  pure ((names.lookup index).getD own)

mutual
  private partial def renameAtom (names : List (Nat × String)) : Atom → StateM Nat Atom
    | .word name => .word <$> nextName names name
    | .prim name => .prim <$> nextName names name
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

/-! ## Asking for an instance by name -/

private partial def splitArguments (text : String) : List String :=
  let (_, last, parts) := text.toList.foldl (init := ((0 : Int), "", ([] : List String)))
    fun (depth, current, parts) c =>
      if c == ',' && depth == 0 then (depth, "", parts ++ [current])
      else (depth + (if c == '(' then 1 else if c == ')' then -1 else 0), current.push c, parts)
  parts ++ [last]

/-- The type `canonicalType` writes as `text`. -/
partial def readCanonicalType (text : String) : Option AType :=
  let named (name : String) : Bool := !name.isEmpty && !isTypeVariable name && name.all fun c =>
    c.isAlphanum || c == '-' || c == '.'
  match text.splitOn "(" with
  | [name] => if named name then some (.con name [] (if name == "World" then .linear else .many)) else none
  | name :: _ =>
      if !named name || !text.endsWith ")" then none else do
      let inner := ((text.drop (name.length + 1)).dropEnd 1).toString
      some (.con name (← (splitArguments inner).mapM readCanonicalType) .many)
  | [] => none

/-- The word, types and usages an instance's name gives. -/
def readInstanceName (name : String) : Option (String × List AType × List AUsage) := do
  let word := sourceWordOf name
  if word.isEmpty || word == name || !name.endsWith "]" then none else
  let arguments := splitArguments ((name.drop (word.length + 1)).dropEnd 1).toString
  let (types, usages) := arguments.partition (!·.startsWith "^")
  let types ← types.mapM readCanonicalType
  let usages ← usages.mapM fun
    | "^many" => some AUsage.many
    | "^linear" => some AUsage.linear
    | _ => none
  -- Only the one spelling is a name.
  if instanceName word types usages == some name then some (word, types, usages) else none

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
to be one whose values may be copied. -/
private structure Origin where
  word : String
  path : String
  span : Span

private abbrev Needs := Std.HashMap String (List (String × Origin))

/-- Every generic word's needs, those of the words it hands its variables to
included. -/
private partial def allNeeds (words : List (String × CheckedWord)) : Needs :=
  let start : Needs := words.foldl (init := {}) fun found (path, word) =>
    found.insert word.name (word.needs.foldl (init := []) fun needs need =>
      if needs.any (·.1 == need.typeVariable) then needs
      else needs ++ [(need.typeVariable, { word := word.name, path, span := need.span })])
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
type, that copies or drops a value of that type. -/
private def copiedArguments (needs : Needs) (word : CheckedWord) : List PipelineDiagnostic :=
  word.sites.filterMap fun site => do
    let (name, origin) ← ((needs.get? site.callee).getD []).find? fun (name, _) =>
      (site.types.lookup name).any (·.usage == .linear)
    let reason : TypeArgumentReason := .copied origin.word origin.path origin.span
    some (.stackEffect {
      code := reason.code, primary := site.span, state := .empty, subject := some site.callee
      word := some word.name
      typeArgument := some { callee := site.callee, typeVariable := name, type := site.types.lookup name, reason } })

/-- The program with one word for each instance it reaches, and every call of
a generic word naming one. `files` are its files in load order, each checked
(`elaborateWith`), and `env` the environment they were checked in, without
their words. `wanted` names instances to make whether or not the program
reaches them (`readInstanceName`), for a library that calls none itself; one
that names no generic word, or not all its arguments, is passed over.
Refused with reports, each in one of the files, when a call chooses a type its
callee cannot be used at, or when there are more than `limit`. -/
def monomorphise (env : Env) (files : List (Source × CheckedProgram))
    (wanted : List (String × List AType × List AUsage) := []) (limit : Nat := maxInstances) :
    Except (List (Source × PipelineDiagnostic)) (List (Source × CheckedProgram)) := do
  let all : List (Nat × Source × CheckedWord) := files.zipIdx.flatMap fun ((source, program), file) =>
    program.words.map fun word => (file, source, word)
  if !all.any (fun (_, _, word) => word.scheme.isGeneric || !word.sites.isEmpty) then return files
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
      queue := queue ++ [{
        callee, types := word.scheme.typeVariables.zip types, usages := word.scheme.usageParams.zip usages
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
    let some key := instanceName request.callee (request.types.map (·.2)) (request.usages.map (·.2))
      | throw <| refusal request.root {
          code := "firth.internal.instance-recheck", primary := request.root.span, state := .empty
          subject := some request.callee, instanceFailure := some (request.callee, "an argument is not known") }
    if made.contains key then continue
    if let some fault := argumentFault env request.callee template.scheme request.types then
      throw <| refusal request.root {
          code := fault.reason.code, primary := request.root.span, state := .empty
          subject := some ((request.via ++ [request.callee]).headD request.callee)
          typeArgument := some { fault with via := request.via } }
    if made.size ≥ limit then
      throw <| refusal request.root {
          code := "firth.type.instance-limit", primary := request.root.span, state := .empty
          subject := some ((request.via ++ [request.callee]).headD request.callee) }
    made := made.insert key ()
    let into : Substitution := { types := request.types, usages := request.usages }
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
  -- The soundness net: every word the pass wrote, against the instances' types.
  let schemes : Std.HashMap String Scheme := words.foldl (init := {}) fun found (_, words) =>
    words.foldl (init := found) fun found (_, word) => found.insert word.name word.scheme
  let final : Env := { env with word := fun name => (schemes.get? name).orElse fun _ => env.word name }
  for (_, words) in words do
    for (root, word) in words do
      let rewritten := made.contains word.name || !word.sites.isEmpty
      if rewritten then
        if let .error failure := check final word.scheme word.program word.boundary then
          throw <| refusal root {
          code := "firth.internal.instance-recheck", primary := root.span, state := .empty
          subject := some (sourceWordOf word.name)
          instanceFailure := some (word.name, failure.code) }
  pure ((files.zip words).map fun ((source, program), (_, words)) =>
    (source, { program with
      words := words.map (·.2), generic := program.words.filter (·.scheme.isGeneric) }))

end Firth.Elaborator
