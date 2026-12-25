import compiler.Firth.Lowering
import compiler.Firth.KernelStart
import Firth.ReferenceLoop

/-!
What `compileWords` guarantees about the image it emits, stated so a proof
about the lowering can be carried to the dictionary the VM runs.

* `nameMapOf_ok`: the name map lists the source names in order, each with its
  mangled target name, and no two source words share a target name.
* `compileWords_ok`: every emitted entry is, in order, one source word lowered
  by `lowerProgram` under that same name map, published under the target name
  the map gives it.
* `compileWords_wellTyped`: there is an image only of words that are well typed
  in the kernel at their declared types, which the kernel check decides and not
  the elaborator's checker. `compileWords_run_safe` says it of a run, and
  `compileWords_start_safe` of a run in the reference runner's own loop, from a
  stack that the commands accept.

So a `CALL_WORD` that `lowerAtom` emits for a source word resolves, in the
emitted dictionary, to exactly the lowering of that word's body.
-/

namespace Firth.Compiler.Lowering

open Firth.Interpreter
open Firth.ReferenceRun (SafeExecution execute execute_safe)

/-- Two lists of equal length related element by element, in order. -/
inductive ListRel {α β : Type} (R : α → β → Prop) : List α → List β → Prop where
  | nil : ListRel R [] []
  | cons {a b as bs} : R a b → ListRel R as bs → ListRel R (a :: as) (b :: bs)

theorem nameMapFrom_ok :
    ∀ (names : List String) (acc mapping : List (String × String)),
      (acc.map Prod.snd).Nodup → (∀ p ∈ acc, mangle p.1 = .ok p.2) →
      nameMapFrom acc names = .ok mapping →
      mapping.map Prod.fst = acc.map Prod.fst ++ names ∧ (mapping.map Prod.snd).Nodup ∧
        ∀ p ∈ mapping, mangle p.1 = .ok p.2
  | [], acc, mapping, hnodup, hmangle, h => by
      simp only [nameMapFrom, Except.ok.injEq] at h
      subst h
      exact ⟨by simp, hnodup, hmangle⟩
  | name :: rest, acc, mapping, hnodup, hmangle, h => by
      simp only [nameMapFrom] at h
      split at h
      · cases h
      · rename_i mangled hm
        split at h
        · cases h
        · rename_i hfresh
          have hnodup' : ((acc ++ [(name, mangled)]).map Prod.snd).Nodup := by
            rw [List.map_append, List.nodup_append]
            refine ⟨hnodup, by simp, ?_⟩
            intro a ha b hb
            simp only [List.map_cons, List.map_nil, List.mem_singleton] at hb
            subst hb
            intro hab
            subst hab
            apply hfresh
            simp only [List.any_eq_true, beq_iff_eq]
            obtain ⟨p, hp, rfl⟩ := List.mem_map.mp ha
            exact ⟨p, hp, rfl⟩
          have hmangle' : ∀ p ∈ acc ++ [(name, mangled)], mangle p.1 = .ok p.2 := by
            intro p hp
            rcases List.mem_append.mp hp with hp | hp
            · exact hmangle p hp
            · simp only [List.mem_singleton] at hp
              subst hp
              exact hm
          obtain ⟨hnames, hnd, hall⟩ := nameMapFrom_ok rest _ mapping hnodup' hmangle' h
          refine ⟨?_, hnd, hall⟩
          rw [hnames]
          simp

/-- The name map lists the source names in order, each paired with its
mangled name, and the mangled names are distinct. -/
theorem nameMapOf_ok {names : List String} {mapping : List (String × String)}
    (h : nameMapOf names = .ok mapping) :
    mapping.map Prod.fst = names ∧ (mapping.map Prod.snd).Nodup ∧
      ∀ p ∈ mapping, mangle p.1 = .ok p.2 := by
  obtain ⟨hnames, hnd, hall⟩ :=
    nameMapFrom_ok names [] mapping (by simp) (by simp) h
  exact ⟨by simpa using hnames, hnd, hall⟩

/-- The source names of a name map are distinct too, since equal names mangle
to equal targets. -/
theorem nameMapOf_names_nodup {names : List String} {mapping : List (String × String)}
    (h : nameMapOf names = .ok mapping) : names.Nodup := by
  obtain ⟨hnames, hnd, hall⟩ := nameMapOf_ok h
  have hsnd : mapping.map Prod.snd =
      (mapping.map Prod.fst).map (fun name => match mangle name with
        | .ok mangled => mangled
        | .error _ => "") := by
    rw [List.map_map]
    apply List.map_congr_left
    intro p hp
    simp [hall p hp]
  rw [hsnd] at hnd
  rw [← hnames]
  exact List.Pairwise.of_map _ (fun _ _ hne heq => hne (by rw [heq])) hnd

/-- In a map whose source names are distinct, looking a member's name up
finds that member. -/
theorem find_of_mem {mapping : List (String × String)} (hnodup : (mapping.map Prod.fst).Nodup)
    {p : String × String} (hp : p ∈ mapping) :
    mapping.find? (fun entry => entry.1 == p.1) = some p := by
  induction mapping with
  | nil => cases hp
  | cons q rest ih =>
      rw [List.map_cons, List.nodup_cons] at hnodup
      rcases List.mem_cons.mp hp with rfl | hp
      · simp
      · have hne : q.1 ≠ p.1 := by
          intro heq
          exact hnodup.1 (heq ▸ List.mem_map_of_mem hp)
        simp [hne, ih hnodup.2 hp]

theorem mapM_except_ok {α β ε : Type} {f : α → Except ε β} :
    ∀ {xs : List α} {ys : List β}, xs.mapM f = .ok ys → ListRel (fun x y => f x = .ok y) xs ys
  | [], ys, h => by
      simp only [List.mapM_nil] at h
      cases h
      exact .nil
  | x :: xs, ys, h => by
      simp only [List.mapM_cons, bind, Except.bind] at h
      split at h
      · cases h
      · rename_i y hy
        split at h
        · cases h
        · rename_i ys' hys
          simp only [pure, Except.pure, Except.ok.injEq] at h
          subst h
          exact .cons hy (mapM_except_ok hys)

theorem prepareWord_ok {decls : Firth.Interpreter.Decls} {mapping : List (String × String)} {word : CheckedWord}
    {prepared : CheckedWord × String × List Target.Instruction}
    (h : prepareWord decls mapping word = .ok prepared) :
    prepared.1 = word ∧
      lowerProgram { word := word.name, words := mapping, decls } word.program = .ok prepared.2.2 := by
  unfold prepareWord at h
  cases hc : lowerProgram { word := word.name, words := mapping, decls } word.program with
  | error e => simp [hc, bind, Except.bind] at h
  | ok code =>
      cases hw : Target.wellFormedCode code <;> cases hb : Target.boundViolation code <;>
        cases hr : WordType.render word.scheme decls <;>
        simp_all [bind, Except.bind, pure, Except.pure]
      all_goals (subst h; exact ⟨rfl, rfl⟩)

theorem wordEntry_ok {mapping : List (String × String)}
    {prepared : CheckedWord × String × List Target.Instruction} {entry : Target.WordEntry}
    (h : wordEntry mapping prepared = .ok entry) :
    entry.code = prepared.2.2 ∧
      ∃ source, mapping.find? (fun e => e.1 == prepared.1.name) = some (source, entry.name) := by
  obtain ⟨word, erased, code⟩ := prepared
  cases hfind : mapping.find? (fun e => e.1 == word.name) with
  | none => simp [wordEntry, hfind, bind, Except.bind] at h
  | some found =>
      simp only [wordEntry, hfind, bind, Except.bind, pure, Except.pure, Except.ok.injEq] at h
      subst h
      exact ⟨rfl, found.1, by simp⟩

theorem entries_of_prepared {decls : Firth.Interpreter.Decls} {mapping : List (String × String)} :
    ∀ {words : List CheckedWord} {prepared : List (CheckedWord × String × List Target.Instruction)}
      {entries : List Target.WordEntry},
      ListRel (fun word p => prepareWord decls mapping word = .ok p) words prepared →
      ListRel (fun p entry => wordEntry mapping p = .ok entry) prepared entries →
      ListRel (fun word entry =>
        mapping.find? (fun e => e.1 == word.name) = some (word.name, entry.name) ∧
        lowerProgram { word := word.name, words := mapping, decls } word.program = .ok entry.code)
        words entries
  | _, _, _, .nil, .nil => .nil
  | _, _, _, .cons hw hp, .cons he hrest => by
      obtain ⟨hword, hlower⟩ := prepareWord_ok hw
      obtain ⟨hcode, source, hfind⟩ := wordEntry_ok he
      refine .cons ⟨?_, ?_⟩ (entries_of_prepared hp hrest)
      · rw [hword] at hfind
        have hsrc := List.find?_some hfind
        simp only [beq_iff_eq] at hsrc
        rw [hsrc] at hfind
        exact hfind
      · rw [hcode, hlower]

/-- The three things an image of `compileWordsWith` needs: the name map, the
words prepared, and the kernel check's acceptance. -/
private theorem compileWordsWith_ok {recheck : Decls → List CheckedWord → Except CompileError Unit} {limit : Nat}
    {decls : Decls} {words : List CheckedWord} {entries : List Target.WordEntry}
    (h : compileWordsWith recheck limit words decls = .ok entries) :
    ∃ mapping prepared, nameMap words = .ok mapping ∧ words.mapM (prepareWord decls mapping) = .ok prepared ∧
      kernelCheck decls words limit = .ok () ∧ prepared.mapM (wordEntry mapping) = .ok entries := by
  simp only [compileWordsWith, bind, Except.bind] at h
  split at h
  · cases h
  · rename_i mapping hmapping
    split at h
    · cases h
    · rename_i prepared hprepared
      split at h
      · cases h
      · split at h
        · cases h
        · rename_i hkernel
          exact ⟨mapping, prepared, hmapping, hprepared, hkernel, h⟩

/-- Every emitted entry is one source word, in order, lowered by
`lowerProgram` under the dictionary's name map and published under the target
name that map gives it. -/
theorem compileWords_ok {decls : Firth.Interpreter.Decls} {words : List CheckedWord} {entries : List Target.WordEntry}
    (h : compileWords words decls = .ok entries) :
    ∃ mapping, nameMap words = .ok mapping ∧
      ListRel (fun word entry =>
        mapping.find? (fun e => e.1 == word.name) = some (word.name, entry.name) ∧
        lowerProgram { word := word.name, words := mapping, decls } word.program = .ok entry.code)
        words entries := by
  obtain ⟨mapping, prepared, hmapping, hprepared, _, h⟩ := compileWordsWith_ok h
  exact ⟨mapping, hmapping, entries_of_prepared (mapM_except_ok hprepared) (mapM_except_ok h)⟩

/-! ## An image is of a dictionary that is well typed in the kernel -/

private theorem lookup_of_mapM : ∀ {words : List CheckedWord} {typed : Entries},
    (words.map (·.kernelWord)).mapM KernelTyping.entryOf = some typed → (words.map (·.name)).Nodup →
    ∀ word ∈ words, ∃ entry, KernelTyping.entryOf word.kernelWord = some (word.name, entry) ∧
      typed.lookup word.name = some entry
  | [], _, _, _, _, member => by cases member
  | first :: rest, typed, mapped, distinct, word, member => by
      simp only [List.map_cons, List.mapM_cons, bind, Option.bind] at mapped
      split at mapped
      · cases mapped
      · rename_i head hhead
        dsimp only at mapped
        split at mapped
        · cases mapped
        · rename_i tail htail
          cases mapped
          obtain ⟨name, entry⟩ := head
          have named : name = first.name := by
            simp only [KernelTyping.entryOf, CheckedWord.kernelWord] at hhead
            split at hhead <;> cases hhead
            rfl
          subst named
          rw [List.map_cons, List.nodup_cons] at distinct
          rcases List.mem_cons.mp member with rfl | later
          · exact ⟨entry, hhead, by simp [List.lookup]⟩
          · obtain ⟨found, typedAs, lookedUp⟩ := lookup_of_mapM htail distinct.2 word later
            have other : (word.name == first.name) = false := by
              simp only [beq_eq_false_iff_ne]
              intro same
              exact distinct.1 (same ▸ List.mem_map_of_mem later)
            exact ⟨found, typedAs, by simp [List.lookup, other, lookedUp]⟩

/-- If there is an image, the words it was made from are well typed in the
kernel, each at its declared type: `typed` holds every word's entry, its
program at the type `KernelTyping.entryOf` reads, and `DictionaryWellTyped`,
the premise of preservation and progress, holds of it. This does not rest on
the elaborator's checker: `recheck` may be any function. -/
theorem compileWordsWith_wellTyped {recheck : Decls → List CheckedWord → Except CompileError Unit} {limit : Nat}
    {decls : Decls} {words : List CheckedWord} {image : List Target.WordEntry}
    (h : compileWordsWith recheck limit words decls = .ok image) :
    ∃ typed : Entries, KernelTyping.check decls (words.map (·.kernelWord)) limit = .ok typed ∧
      DictionaryWellTyped (standardGamma decls) typed.dictionary ∧
      ∀ word ∈ words, ∃ entry, KernelTyping.entryOf word.kernelWord = some (word.name, entry) ∧
        typed.dictionary word.name = some entry := by
  obtain ⟨mapping, _, hmapping, _, hkernel, _⟩ := compileWordsWith_ok h
  simp only [kernelCheck] at hkernel
  split at hkernel
  · rename_i typed accepted
    obtain ⟨wellTyped, mapped⟩ := KernelTyping.check_sound accepted
    exact ⟨typed, accepted, wellTyped, lookup_of_mapM mapped (nameMapOf_names_nodup hmapping)⟩
  · split at hkernel <;> cases hkernel

/-- `compileWordsWith_wellTyped` of `compileWords`, which every image comes from. -/
theorem compileWords_wellTyped {decls : Decls} {words : List CheckedWord} {image : List Target.WordEntry}
    (h : compileWords words decls = .ok image) :
    ∃ typed : Entries, KernelTyping.check decls (words.map (·.kernelWord)) = .ok typed ∧
      DictionaryWellTyped (standardGamma decls) typed.dictionary ∧
      ∀ word ∈ words, ∃ entry, KernelTyping.entryOf word.kernelWord = some (word.name, entry) ∧
        typed.dictionary word.name = some entry :=
  compileWordsWith_wellTyped h

/-- So a run of the reference semantics from a start that fits is safe, under
any dictionary with the programs that were compiled: it ends with a stack of
the output type, or stops at a fault of a primitive declared partial, or is
still typed when the fuel is spent (`SafeEnd`). -/
theorem compileWords_run_safe {decls : Decls} {words : List CheckedWord} {image : List Target.WordEntry}
    (h : compileWords words decls = .ok image) :
    ∃ typed : Entries, KernelTyping.check decls (words.map (·.kernelWord)) = .ok typed ∧
      ∀ {config : Config} {choices : Choices} {output : StackType} {D : Dictionary} (costs : CostTable),
        checkStart (standardGamma decls) typed.dictionary config choices = .ok output →
        D.bodies = typed.dictionary.bodies → ∀ fuel,
          SafeEnd (standardGamma decls) typed.dictionary costs output
            (run (standardGamma decls) D costs fuel config) := by
  obtain ⟨typed, accepted, _⟩ := compileWords_wellTyped h
  exact ⟨typed, accepted, fun costs start same fuel => KernelTyping.check_run_safe costs accepted start same fuel⟩

/-- Type safety of the reference runner on a compiled program: a compiled word
started on a stack that `checkEntry` accepts at the word's declared type, as the
commands ask it (`Pipeline.checkStart`), ends with a stack of its declared output,
at the instance at which the starting stack fits its declared input (`Fits`), or
at a fault of a primitive declared partial, or when its fuel is spent
(`SafeExecution`). It has no other trap. `D` is any dictionary with the programs
that were compiled, whatever types it gives them. -/
theorem compileWords_start_safe {decls : Decls} {words : List CheckedWord} {image : List Target.WordEntry}
    (h : compileWords words decls = .ok image) {word : CheckedWord} (member : word ∈ words)
    {shape : String × WordEntry} (shown : KernelTyping.entryOf (word.name, word.scheme, .empty) = some shape)
    {stack : Stack} (plain : ∀ value ∈ stack, value.isQuotation = false) {output : StackType}
    (accepted : KernelTyping.checkEntry decls [shape] word.name stack = .ok output) :
    ∃ typed : Entries, KernelTyping.check decls (words.map (·.kernelWord)) = .ok typed ∧
      KernelTyping.Fits (standardGamma decls) typed.dictionary shape.2.type stack output ∧
      ∀ {D : Dictionary}, D.bodies = typed.dictionary.bodies → ∀ traced fuel,
        SafeExecution (standardGamma decls) typed.dictionary D output fuel
          (execute (standardGamma decls) D traced fuel { stack, program := word.program }) := by
  obtain ⟨typed, checked, wellTyped, found⟩ := compileWords_wellTyped h
  obtain ⟨entry, entryIs, known⟩ := found word member
  simp only [KernelTyping.entryOf, CheckedWord.kernelWord] at entryIs shown
  split at entryIs
  · rename_i input output inputIs outputIs
    simp only [inputIs, outputIs, Option.some.injEq] at shown
    cases shown
    cases entryIs
    obtain ⟨fits, here⟩ := KernelTyping.checkEntry_of_type wellTyped known
      (shape := { type := _, body := .empty }) (by simp [Entries.dictionary, List.lookup]) rfl plain accepted
    exact ⟨typed, checked, fits, fun same traced fuel => execute_safe wellTyped same here traced fuel⟩
  · cases entryIs

end Firth.Compiler.Lowering
