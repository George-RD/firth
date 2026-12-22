import Std.Data.HashMap
import elaborator.Firth.Names
import elaborator.Firth.StackEffect

/-!
# Records, variants and `match`

What a type declaration means to the checker (`dec.typed-records-and-variants`,
`dec.declared-data`):

- `checkTypes` refuses a declaration that is no type;
- `generatedWords` gives the operations it generates, as words with stack
  effects, so names, erasure and the checker treat a call of `Item.qty` as
  they treat a call of any word;
- `typeTable` lets a stack effect name it;
- `writeMatches` writes a `match` as the `if`s it means, before erasure, and
  records which `if` belongs to which arm (`MatchInfo`), so that
  `matchFault` can say of an error at one of them what the author wrote.

`DataLowering.lean` then writes the operations as the kernel's primitives.
-/

namespace Firth.Elaborator

open Firth.Elaborator.StackEffect

/-! ## Types in stack effects -/

/-- The types whose values are no data: a field, a payload or an argument of
a declared type may not have one. -/
def effectTypes : List String := ["World"]

/-- `base` with the declared types, each taking as many arguments as its
declaration has parameters, all of them data. -/
def typeTable (base : String → Option TypeInfo) (types : List DeclaredType) :
    String → Option TypeInfo := fun name =>
  match types.find? (·.key == name) with
  | some type => some {
      arity := type.params.length
      admits := fun arguments => arguments.all fun
        | .con head _ _ => !effectTypes.contains head
        | .quotation .. => false
        | .var _ | .mvar .. => true }
  | none => base name

/-- Whether a declared type is part of `tree`, outside a quotation's type. -/
private partial def namesDeclared (types : List DeclaredType) : TypeTree → Bool
  | .name name _ => types.any (·.key == name)
  | .app head _ args _ => types.any (·.key == head) || args.any (namesDeclared types)
  | .quotation .. => false

/-- A usage or a refinement written on a declared type, or on a sequence of
one, in a stack effect. Such a value may always be copied and dropped, so a
usage has nothing to say. -/
partial def declaredSuffix (types : List DeclaredType) (effect : StackEffect) : Option ParseError :=
  let report (code : String) (tree : TypeTree) (primary : Span) : ParseError :=
    { code, primary, actual := some tree.render, cause := .validation }
  let rec inTree : TypeTree → Option ParseError
    | .quotation input output _ => (input ++ output).findSome? fun
        | .value _ type usage span =>
            if namesDeclared types type && (usage == .linear || span.stop != type.span.stop) then
              some (report "firth.type.composite-usage" type { start := type.span.stop, stop := span.stop })
            else inTree type
        | .row .. => none
    | _ => none
  (effect.input ++ effect.output).findSome? fun
    | .value _ type _ =>
        if !namesDeclared types type.tree then inTree type.tree
        else match type.refinements with
          | refinement :: _ => some (report "firth.syntax.refinement-in-type" type.tree refinement.span)
          | [] =>
              if type.span.stop != type.tree.span.stop then
                some (report "firth.type.composite-usage" type.tree
                  { start := type.tree.span.stop, stop := type.span.stop })
              else none
    | .row .. => none

/-! ## Declarations -/

/-- The checker's type for a field. -/
def fieldType (type : TypeExpr) : AType := typeOfTree type.tree .many

/-- What `type`'s cases hold when its parameters stand for `arguments`. -/
def DeclaredType.casesAt (type : DeclaredType) (arguments : List AType) :
    List (String × List (String × AType)) :=
  let into : Substitution := { types := type.params.zip arguments }
  type.cases.map fun «case» =>
    (case.name.name, case.fields.map fun (name, written) => (name.name, into.type (fieldType written)))

/-- The declared types in a type, each applied to its arguments, itself
first. -/
partial def declaredIn (types : List DeclaredType) : AType → List (DeclaredType × List AType)
  | .con name args _ =>
      ((types.find? (·.key == name)).map (·, args)).toList ++ args.flatMap (declaredIn types)
  | .quotation input output _ =>
      ((stackValues input).1 ++ (stackValues output).1).flatMap (declaredIn types)
  | .var _ | .mvar .. => []

/-- Every declared type that a value of one of `start` may hold, `start`
included, in the order they are met, up to `limit` of them: a caller that
gets `limit` has to refuse the program. The first field or payload whose type
is larger or nests deeper than a type may, if any, ends the search, since its
own fields could be larger again without end. No type in `start` has a
variable. -/
partial def reachableTypes (types : List DeclaredType) (start : List (DeclaredType × List AType))
    (limit : Nat) : Except (DeclaredType × List AType × String) (List (DeclaredType × List AType)) :=
  let table : Std.HashMap String DeclaredType :=
    types.foldl (init := {}) fun table type => table.insertIfNew type.key type
  let rec inside : AType → List (DeclaredType × List AType)
    | .con name args _ => ((table.get? name).map (·, args)).toList ++ args.flatMap inside
    | _ => []
  let rec go (found : Nat) (seen : Std.HashMap String Unit) (done : List (DeclaredType × List AType)) :
      List (DeclaredType × List AType) → Except (DeclaredType × List AType × String) (List (DeclaredType × List AType))
    | [] => .ok done.reverse
    | (type, args) :: rest =>
        if found ≥ limit then .ok done.reverse else
        let fields := (type.casesAt args).flatMap fun (name, fields) =>
          fields.map fun (field, held) => (if type.kind == .record then field else name, held)
        if !(AType.con type.key args .many).fits then .error (type, args, "") else
        if let some (field, _) := fields.find? (!·.2.fits) then .error (type, args, field) else
        let key := (canonicalType (.con type.key args .many)).getD ""
        if seen.contains key then go found seen done rest else
        go (found + 1) (seen.insert key ()) ((type, args) :: done) (fields.flatMap (inside ·.2) ++ rest)
  go 0 {} [] start

/-! ### Which types have a value

A declaration has a value when one of its cases does, and a case when each of
its fields does. Whether `Option (T)` in a field has one can depend on
whether `T` has, so the question is asked of a declaration with some of its
parameters taken to have a value and others not. It never follows a type at
its arguments, whose number and size have no useful bound. -/

/-- A declaration, and for each of its parameters whether it has a value. -/
private abbrev Asked := String × List Bool

/-- Whether a field has a value, where `parameter` says it of the
declaration's parameters and `declared` of a declaration asked about. A
sequence may be empty. The questions met are added to `asked`. -/
private partial def fieldHasValue (arity : Std.HashMap String Nat) (parameter : String → Bool)
    (declared : Asked → Bool) : TypeTree → StateM (List Asked) Bool
  | .name name _ => ask name []
  | .app name _ args _ => ask name args
  | .quotation .. => pure true
where
  ask (name : String) (args : List TypeTree) : StateM (List Asked) Bool := do
    if isTypeVariable name then return parameter name
    if !arity.contains name then return true
    let held ← args.mapM (fieldHasValue arity parameter declared)
    modify ((name, held) :: ·)
    pure (declared (name, held))

/-- The most questions about one program's declarations. One with ten
parameters that go round in a cycle can ask a thousand; ordinary ones ask one
for each type. -/
private def maxAsked : Nat := 4096

/-- The declarations that have a value when all their parameters do, or
the one most of the questions were about when finding out takes more than
`maxAsked` of them. -/
private def inhabitedTypes (types : List DeclaredType) : Except String (Std.HashMap String Unit) := Id.run do
  let arity : Std.HashMap String Nat := types.foldl (init := {}) fun table type =>
    table.insertIfNew type.key type.params.length
  let table : Std.HashMap String DeclaredType :=
    types.foldl (init := {}) fun table type => table.insertIfNew type.key type
  let holds (type : DeclaredType) (given : List Bool) (declared : Asked → Bool) : Bool × List Asked :=
    let parameter (name : String) := ((type.params.zip given).lookup name).getD true
    (type.cases.anyM (m := StateM (List Asked)) fun «case» =>
      case.fields.allM fun (_, written) => fieldHasValue arity parameter declared written.tree).run []
  -- Most types are settled here: with every type they name settled, whatever
  -- the arguments. Each round settles one or ends.
  let mut settled : Std.HashMap String Unit := {}
  let mut left := types
  repeat
    let before := left.length
    for type in left do
      let ofSettled (asked : Asked) : Bool := settled.contains asked.1 && asked.2.all id
      if (holds type (type.params.map fun _ => true) ofSettled).1 then settled := settled.insert type.key ()
    left := left.filter fun type => !settled.contains type.key
    if left.isEmpty then return .ok settled
    if left.length == before then break
  -- The others: the least answer to the questions they lead to.
  let mut answers : Std.HashMap Asked Bool := {}
  let mut order : List Asked := []
  let mut fresh : List Asked := left.map fun type => (type.key, type.params.map fun _ => true)
  repeat
    let mut changed := false
    for asked in fresh.reverse do
      if !answers.contains asked then
        answers := answers.insert asked (settled.contains asked.1 && asked.2.all id)
        order := asked :: order
        changed := true
    fresh := []
    if order.length > maxAsked then
      let count (key : String) := (order.filter (·.1 == key)).length
      return .error (types.foldl (init := ("", 0)) fun most type =>
        let found := count type.key
        if found > most.2 then (type.key, found) else most).1
    for asked in order do
      if (answers.get? asked).getD false then continue
      let some type := table.get? asked.1 | continue
      let known := answers
      let (value, met) := holds type asked.2 fun asked => (known.get? asked).getD false
      if value then
        answers := answers.insert asked true
        changed := true
      for asked in met do
        if !answers.contains asked then fresh := asked :: fresh
    if !changed && fresh.isEmpty then break
  return .ok <| types.foldl (init := {}) fun found type =>
    if settled.contains type.key || (answers.get? (type.key, type.params.map fun _ => true)).getD false
    then found.insert type.key () else found

/-- For each of `own`, the keys of the declarations whose fields lead to it. -/
private def leadingTo (types own : List DeclaredType) : List (Std.HashMap String Unit) :=
  let rec heads : TypeTree → List String
    | .name name _ => [name]
    | .app name _ args _ => name :: args.flatMap heads
    | .quotation .. => []
  let namedIn : Std.HashMap String (List String) := types.foldl (init := {}) fun table type =>
    (type.cases.flatMap fun «case» => case.fields.flatMap fun (_, written) => heads written.tree).eraseDups.foldl
      (init := table) fun table name => table.insert name (type.key :: (table.get? name).getD [])
  own.map fun type => Id.run do
    let mut found : Std.HashMap String Unit := {}
    let mut frontier := (namedIn.get? type.key).getD []
    repeat
      let key :: rest := frontier | break
      frontier := rest
      if found.contains key then continue
      found := found.insert key ()
      frontier := (namedIn.get? key).getD [] ++ frontier
    return found

/-- The parts of a type as written, itself first. -/
private partial def treeParts : TypeTree → List TypeTree
  | tree@(.app _ _ args _) => tree :: args.flatMap treeParts
  | tree => [tree]

/-- What is wrong with the type of a field or payload, if anything. -/
private def fieldFault (table : String → Option TypeInfo) (type : DeclaredType)
    (field : LocatedName) (written : TypeExpr) : Option ParseError :=
  let kind := type.kind.keyword
  let report (code : String) (primary : Span) (tree : TypeTree) (listed : List String := []) : ParseError :=
    { code, primary, actual := some tree.render, expected := some kind, cause := .validation, listed }
  let parts := treeParts written.tree
  if let some refinement := written.refinements.head? then
    some (report "firth.syntax.refinement-in-type" refinement.span written.tree) else
  -- A field that is no data is one whatever its usage.
  if let some part := parts.find? fun
      | .quotation .. => true
      | .name name _ | .app name _ _ _ => effectTypes.contains name then
    if part == written.tree then some (report "firth.type.non-data-field" written.span part)
    else some (report "firth.type.non-data-type-argument" part.span part) else
  if written.usage == .linear then
    some (report "firth.type.linear-field" written.span written.tree [field.name]) else
  -- What a field holds is always `many`, so no usage is written on it.
  if written.span.stop != written.tree.span.stop then
    some (report "firth.type.composite-usage" { start := written.tree.span.stop, stop := written.span.stop } written.tree [field.name]) else
  if let some part := parts.find? fun
      | .name name _ => isTypeVariable name && !type.params.contains name
      | _ => false then
    some { report "firth.type.unknown-type-parameter" part.span part type.params with
             expected := some type.key } else
  if !(fieldType written).fits then some (report "firth.type.type-size" written.span written.tree [field.name]) else
  (unknownPart table written.tree).map fun (part, reason) => match reason with
    | .wrongArity _ => typeArity part
    | _ => report "firth.type.unknown-type" part.span part
where
  typeArity (part : TypeTree) : ParseError :=
    { code := "firth.type.wrong-type-arity", primary := part.span, actual := some part.render
      cause := .validation
      expected := (part.head?.bind table).map fun info => toString info.arity }

/-- What is wrong with the types a file declares, `own`, where `types` are
all it can hold. -/
def checkTypes (table : String → Option TypeInfo) (types own : List DeclaredType) : List ParseError :=
  let report (code : String) (primary : Span) (actual : String) (expected : Option String := none)
      (listed : List String := []) : ParseError :=
    { code, primary, actual := some actual, expected, cause := .validation, listed }
  let single := own.flatMap fun type =>
    let kind := type.kind.keyword
    let members : List LocatedName := match type.kind with
      | .record => type.fields.map (·.1)
      | .variant => type.cases.map (·.name)
    let size := match type.kind, members with
      | .record, [] => [report "firth.type.empty-record" type.name.span type.name.name]
      | .variant, [] => [report "firth.type.too-few-cases" type.name.span type.name.name]
      | .variant, [only] => [report "firth.type.too-few-cases" type.name.span type.name.name (some only.name)]
      | _, _ => []
    let names := (members.foldl (init := (([] : List String), ([] : List ParseError)))
      fun (seen, errors) name =>
        -- The operation it would share with another member: `V.is-c` is what
        -- asks for the case `c`, and what makes the case `is-c`.
        let derived := if type.kind == .record then ["set-", "update-"] else ["is-"]
        if let some other := members.find? fun other => derived.any (· ++ other.name == name.name) then
          (seen, errors ++ [report "firth.type.operation-clash" name.span name.name (some type.key) [other.name, kind]])
        else if ["pack", "unpack", "seq"].contains name.name || reservedWord name.name ||
            (type.kind == .record && name.name.startsWith "set-") then
          (seen, errors ++ [report "firth.type.reserved-field-name" name.span name.name (some kind)
            (members.map (·.name))])
        else if seen.contains name.name then
          (seen, errors ++ [report (if type.kind == .record then "firth.type.duplicate-field"
            else "firth.type.duplicate-case") name.span name.name (some type.key)])
        else (name.name :: seen, errors)).2
    let long := (({ type.name with name := type.key } :: members).filter (·.name.utf8ByteSize > maxMemberName)).map fun name =>
      report "firth.type.name-too-long" name.span type.name.name (some kind)
    let fields := type.cases.flatMap fun «case» => case.fields.filterMap fun (name, written) =>
      fieldFault table type (if type.kind == .record then name else case.name) written
    size ++ names ++ long ++ fields
  if !single.isEmpty then single else
  -- What a type holds is only followed once every declaration is one.
  let growing := (own.zip (leadingTo types own)).filterMap fun (type, leading) => type.cases.findSome? fun «case» =>
    case.fields.findSome? fun (_, written) => (treeParts written.tree).findSome? fun part => do
      let head ← part.head?
      if !(head == type.key || leading.contains head) then none else
      let .con _ args _ := typeOfTree part .many | none
      if args.any fun argument => argument.hasVariable && !(argument matches .var _) then
        some (report "firth.type.non-regular-recursive-type" part.span part.render (some type.key))
      else none
  if !growing.isEmpty then growing else
  match inhabitedTypes types with
  | .error costly =>
      -- An imported one is asked about for a type of this file that leads to it.
      let leading := (leadingTo types (types.filter (·.key == costly))).headD {}
      (((own.find? (·.key == costly)).orElse fun _ => (own.find? (leading.contains ·.key)).orElse fun _ => own.head?).map fun type =>
      report "firth.type.recursion-limit" type.name.span type.name.name).toList
  | .ok inhabited => own.filterMap fun type =>
      if inhabited.contains type.key then none
      else some (report "firth.type.uninhabited-type" type.name.span type.name.name (some type.kind.keyword)
        (type.members))

/-! ## The operations a declaration generates -/

/-- What an operation on a declared type does. -/
inductive TypeOperation where
  /-- `R.pack` and `V.c`: a value of a case from its fields. -/
  | make («case» : Nat)
  /-- `R.f`, and what an arm of a `match` starts with: a field of a value. -/
  | get («case» field : Nat)
  /-- `R.set-f`: the value with a field replaced. -/
  | put («case» field : Nat)
  /-- `R.update-f`: the record with a field changed by a quotation, which has
  the only copy of the field while it runs. -/
  | update (field : Nat)
  /-- `R.unpack`: every field of a record, in order. -/
  | unpack
  /-- What a `match` tests: which case a value is. -/
  | caseOf
  /-- `V.is-c`: whether a value is of a case. -/
  | isCase («case» : Nat)
  deriving Repr, BEq

/-- The word that says which case a value of a type is. No source can write
it, since a name has no `#`. -/
def caseWord (key : String) : String := key ++ "#case"

/-- The word that takes the payload out of a value of a case. -/
def payloadWord (key «case» : String) : String := s!"{key}.{«case»}#value"

/-- The operations a declared type generates, by the words that name them. -/
def DeclaredType.generated (type : DeclaredType) : List (String × TypeOperation) :=
  match type.kind with
  | .record =>
      (type.key ++ ".pack", .make 0) :: (type.key ++ ".unpack", .unpack) ::
        type.fields.zipIdx.flatMap fun ((name, _), field) =>
          [(s!"{type.key}.{name.name}", .get 0 field), (s!"{type.key}.set-{name.name}", .put 0 field),
            (s!"{type.key}.update-{name.name}", .update field)]
  | .variant =>
      (caseWord type.key, .caseOf) :: type.cases.zipIdx.flatMap fun («case», index) =>
        (s!"{type.key}.{case.name.name}", .make index) ::
          (s!"{type.key}.is-{case.name.name}", .isCase index) ::
          (if case.fields.isEmpty then [] else [(payloadWord type.key case.name.name, .get index 0)])

/-- The type applied to its own parameters, as its operations declare it. -/
private def DeclaredType.selfTree (type : DeclaredType) : TypeTree :=
  let span := type.name.span
  if type.params.isEmpty then .name type.key span
  else .app type.key span (type.params.map (.name · span)) span

/-- The words a declared type generates, with their stack effects and no
bodies: `Option.some (forall ρ T; ρ value:T -- ρ option:Option T)`. -/
def generatedWords (type : DeclaredType) : List WordDefinition :=
  let span := type.name.span
  let value (name : String) (tree : TypeTree) : StackItem := .value name { tree, span } span
  let self := value type.name.name.decapitalize type.selfTree
  type.generated.map fun (name, operation) =>
    let fields (index : Nat) : List StackItem := ((type.cases[index]?.map (·.fields)).getD []).map
      fun (name, written) => value name.name written.tree
    let (input, output) := match operation with
      | .make index => (fields index, [self])
      | .get index field => ([self], (fields index)[field]?.toList)
      | .put index field => (self :: (fields index)[field]?.toList, [self])
      -- The quotation runs on the stack of the call, so that it can use what is below.
      | .update field =>
          let sides : List TypeItem := (type.fields[field]?.map fun (name, written) =>
            [.row "ρ" span true, .value name.name written.tree .many span]).getD []
          ([self, value "change" (.quotation sides sides span)], [self])
      | .unpack => ([self], fields 0)
      | .caseOf => ([self], [value "case" (.name "Int" span)])
      | .isCase _ => ([self], [value "result" (.name "Bool" span)])
    { name, body := [], span
      effect := {
        rowBinders := [{ name := "ρ", span }]
        typeBinders := type.params.map ({ name := ·, span })
        rows := ["ρ", "ρ"]
        input := .row "ρ" span :: input
        output := .row "ρ" span :: output
        span } }

/-! ## `match` -/

/-- What is wrong with a `match` before any type is checked: its type is no
variant, or its arms are not one for each case. -/
private def armsFault (type : DeclaredType) (written : LocatedName)
    (arms : List (MatchArm (List Item))) (keyword : Span) : Option ParseError :=
  let report (code : String) (primary : Span) (actual : String) (listed : List String)
      (expected : Option String := none) : ParseError :=
    { code, primary, actual := some actual, expected, cause := .validation, listed }
  if type.kind == .record then
    some (report "firth.type.match-not-type" written.span type.key type.operations (some "record")) else
  let names := arms.map (·.caseName)
  let missing := type.members.filter fun name => !names.any (·.name == name)
  if let some unknown := names.find? (!type.members.contains ·.name) then
    some { report "firth.type.match-unknown-case" unknown.span unknown.name type.members
      -- The one case left out is the one it stands for.
      (match missing with | [only] => some only | _ => none) with
        onlyCase := match names.filter (type.members.contains ·.name) with
          | [only] => some s!"{written.name}.is-{only.name}"
          | _ => none } else
  if let some (again, _) := names.zipIdx.find? fun (name, index) =>
      (names.take index).any (·.name == name.name) then
    some (report "firth.type.match-duplicate-case" again.span again.name type.members) else
  if let some (arm, braces) := arms.findSome? fun arm => do
      let braces ← arm.binder
      let declared ← type.cases.find? (·.name.name == arm.caseName.name)
      if declared.fields.isEmpty then some (arm, braces) else none then
    some (report "firth.type.match-no-payload" braces arm.caseName.name []) else
  if !missing.isEmpty then
    some { report "firth.type.match-non-exhaustive" keyword type.key missing with
      onlyCase := match names with
        | [only] => some s!"{written.name}.is-{only.name}"
        | _ => none } else none

/-- What an arm runs on the matched value: it takes the payload out of it or
drops it, and then its body. -/
private def armItems (type : DeclaredType) («case» : DeclaredCase) (arm : MatchArm (List Item)) : List Item :=
  (if case.fields.isEmpty then .atom "drop" arm.span
    else .word (payloadWord type.key case.name.name) arm.span) :: arm.body

/-- The `if`s a `match` means (`dec.data-and-match-syntax`): a tree that halves
the cases, in the order the type declares them, until one is left. With the
cases from `first` on, and `middle` the first of the later half:

    dup V#case middle prim < [ the cases before it ] [ the others ] if

So a match on n cases nests, and tests, about log₂ n deep. The first test has
the span of `V match` and its `if` the span of the whole match; every other
test and `if` has the span of its `middle` arm, which is the middle of no
other. An error at any of them is so told apart from the author's own words. -/
private partial def matchItems (type : DeclaredType) (arms : List (MatchArm (List Item) × List Item))
    (test whole : Span) (first : Nat := 0) : List Item :=
  match arms with
  | [] => []
  | [(_, items)] => items
  | _ =>
      let half := arms.length / 2
      let side (arms : List (MatchArm (List Item) × List Item)) (first : Nat) : Item :=
        match arms with
        | [(arm, items)] => .quotation items arm.bodySpan
        | _ =>
            let at_ := ((arms[arms.length / 2]?).map (·.1.span)).getD whole
            .quotation (matchItems type arms at_ at_ first) at_
      [.atom "dup" test, .word (caseWord type.key) test,
        .literal { span := test, value := .integer (first + half) } test, .primitive "<" test,
        side (arms.take half) first, side (arms.drop half) (first + half), .atom "if" whole]

/-- `items` with every `match` written as `if`s, and what each was. -/
partial def writeMatches (types : List DeclaredType) :
    List Item → Except ParseError (List Item × List MatchInfo)
  | [] => pure ([], [])
  | item :: rest => do
      let (written, found) ← match item with
        | .quotation body span => do
            let (body, found) ← writeMatches types body
            pure ([Item.quotation body span], found)
        | .locals names body span => do
            let (body, found) ← writeMatches types body
            pure ([Item.locals names body span], found)
        | .matchOn name arms keyword span => do
            let some type := types.find? (·.key == name.name)
              | throw { code := "firth.type.match-not-type", primary := name.span
                        actual := some name.name, cause := .validation }
            if let some error := armsFault type name arms keyword then throw error
            let mut found : List MatchInfo := []
            let mut written : List (DeclaredCase × MatchArm (List Item) × List Item) := []
            for «case» in type.cases do
              if let some arm := arms.find? (·.caseName.name == case.name.name) then
                let (body, inside) ← writeMatches types arm.body
                found := found ++ inside
                written := written ++ [(case, arm, armItems type «case» { arm with body })]
            pure (matchItems type (written.map (·.2)) keyword span,
              { type := type.key, keyword, span
                arms := written.map fun («case», arm, _) => (case.name.name, arm.span)
                bodies := written.map fun (_, _, items) => items
                bodySpans := written.map fun (_, arm, _) => arm.bodySpan } :: found)
        | other => pure ([other], [])
      let (rest, others) ← writeMatches types rest
      pure (written ++ rest, found ++ others)

/-- What the checker found wrong with a `match`. -/
inductive MatchReason where
  /-- The value is not of the match's type. `none` when there is none. -/
  | notVariant (actual : Option AType)
  /-- The value on top is one that must be used exactly once. -/
  | onLinear
  /-- One arm leaves another stack than the arms `others`, which agree. -/
  | leaves (others : List String) (this that : AStack)
  /-- One arm changes the depth of the stack by another number of values than
  the arms `others` do. The payload is not counted: what each changes is
  what its body leaves less what it takes from below it. -/
  | depth (others : List String) (this that : Int)
  /-- One arm takes other values than the arms `others`, in a place where the
  stack below the match is not known. Each stack has the match's value on
  top. -/
  | takes (others : List String) (this that : AStack)
  /-- The operation `operation` of an arm finds no value at all on the
  stack. -/
  | short (operation : String)
  /-- An arm uses a value that must be used exactly once and that it can only
  have from a local or a parameter: `name`, when it is known. -/
  | captures (name : Option String)
  /-- An arm copies or drops a value on the stack that must be used exactly
  once and that the arms `others` use once, or they do and it does not. -/
  | spends (others : List String)
  /-- The arms do not agree, and nothing more is known. -/
  | unlike
  /-- The match has too many quotations inside each other. -/
  | nesting
  deriving Repr, BEq

structure MatchFault where
  type : String
  /-- The arm the report is at, if it is at one. -/
  arm : Option String := none
  reason : MatchReason
  primary : Span
  deriving Repr, BEq

def MatchFault.code (fault : MatchFault) : String :=
  match fault.reason with
  | .notVariant _ | .onLinear => "firth.type.match-not-variant"
  | .leaves .. | .depth .. | .unlike => "firth.type.match-arm-mismatch"
  | .takes .. | .short _ => "firth.type.match-arm-input"
  | .captures _ => "firth.linearity.match-arm-capture"
  | .spends _ => "firth.linearity.match-arm-usage"
  | .nesting => "firth.type.match-nesting"

def Span.contains (outer inner : Span) : Bool :=
  outer.start.offset ≤ inner.start.offset && inner.stop.offset ≤ outer.stop.offset

/-- `items` with the `if`s of the match `info`, where they are, replaced by
`new`. -/
partial def replaceMatch (info : MatchInfo) (new : List Item) : List Item → List Item
  | [] => []
  | item :: rest =>
      if rest.length ≥ 6 && (rest[5]?.any fun last => last == .atom "if" info.span) then new ++ rest.drop 6 else
      (match item with
        | .quotation items span => .quotation (replaceMatch info new items) span
        | .locals names items span => .locals names (replaceMatch info new items) span
        | item => item) :: replaceMatch info new rest

/-- The match with an `if` at `span`, or an arm whose body is there: a body
that uses a local is joined to it at that place. -/
def matchAt (matches_ : List MatchInfo) (span : Span) : Option MatchInfo :=
  matches_.find? fun info => info.span == span || info.arms.any (·.2 == span) || info.bodySpans.contains span

/-- Where the payload is counted, an arm with one leaves it to its body. -/
private def armDepth (effect : Nat × Nat) : Int := (effect.2 : Int) - (effect.1 : Int) + 1

/-- An erasure error at the value of a match, or at a local that two of its
arms share. -/
def matchValueFault (matches_ : List MatchInfo) : ErasureError → Option MatchFault
  | .effectUnderflow _ span .. | .missingStackValue span _ | .hiddenLocal _ span => do
      let info ← matches_.find? (·.keyword == span)
      some { type := info.type, primary := span, reason := .notVariant none }
  | .linearCopy _ span none _ => do
      let info ← matches_.find? (·.keyword == span)
      some { type := info.type, primary := span, reason := .onLinear }
  -- A linear local used once in each of two arms of one match.
  | .linearCopy name span (some first) _ => matches_.findSome? fun info => do
      let (one, at_) ← info.arms.find? fun (_, arm) => arm.contains first
      let (other, otherAt) ← info.arms.find? fun (_, arm) => arm.contains span
      if one == other then none
      else some { type := info.type, reason := .captures (some name)
                  arm := some (if at_.start.offset < otherAt.start.offset then one else other)
                  primary := if at_.start.offset < otherAt.start.offset then at_ else otherAt }
  | _ => none

/-- A checker error at the value of a match. -/
def matchValueTypeFault (matches_ : List MatchInfo) (diagnostic : StackEffect.Diagnostic) : Option MatchFault := do
  let info ← matches_.find? (·.keyword == diagnostic.primary)
  let fault (reason : MatchReason) : MatchFault := { type := info.type, primary := diagnostic.primary, reason }
  if diagnostic.typeArgument.isSome then none
  else if diagnostic.code.startsWith "firth.linearity." then some (fault .onLinear)
  else some <| fault <| .notVariant <| match diagnostic.actual.getD diagnostic.state with
    | .snoc _ value => some value
    | _ => none

/-- How the two arms of an `if` that stands for a match disagree: the true
one against `others`, by the erasure error or the checker's at that `if`.
`captures` tells whether an arm uses a linear local. -/
def armsReason (others : List String) (captures : Bool) : ErasureError ⊕ StackEffect.Diagnostic → MatchReason
  | .inl (.branchShape _ onTrue onFalse ..) => .depth others (armDepth onTrue) (armDepth onFalse)
  | .inl _ => .unlike
  | .inr diagnostic => match diagnostic.branchOutputs, diagnostic.branchInput with
      | some (this, that), _ => .leaves others this that
      -- `state` is the stack one branch takes, for want of another.
      | none, some (onTrue, takes) =>
          if onTrue then .takes others takes diagnostic.state else .takes others diagnostic.state takes
      | none, none =>
          if diagnostic.code == "firth.linearity.usage-mismatch" then
            if captures then .captures diagnostic.linearQuotations.head? else .spends others
          else .unlike

end Firth.Elaborator
