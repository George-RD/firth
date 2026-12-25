import Firth.KernelSafety
import Firth.Linearity

/-!
# Linearity of a run the kernel checker accepted

A module of its own: `Firth/Linearity.lean` and `Firth/CostInvariance.lean`
both declare `Trace`, so nothing can import this one beside the program logic.
-/

namespace Firth.Interpreter

/-- A run goes through the same configurations under any dictionary with the
same bodies. -/
theorem trace_bodies {Γ : Gamma} {D D' : Dictionary} (same : D.bodies = D'.bodies) {costs : CostTable} :
    ∀ {configs : List Config} {start : Config}, Trace Γ D costs start configs → Trace Γ D' costs start configs
  | [], _, _ => trivial
  | _ :: _, _, ⟨⟨cost, stepped⟩, rest⟩ =>
      ⟨⟨cost, step_bodies same costs _ ▸ stepped⟩, trace_bodies same rest⟩

/-- `standardGamma_run_linear` with the checker's two acceptances in place of
its typing premises, for a run under any dictionary with the bodies checked. -/
theorem checked_run_linear {decls : Decls} {entries : Entries} {certificate : String → Choices}
    {costs : CostTable} {start : Config} {configs : List Config} {choices : Choices} {output : StackType}
    {D : Dictionary}
    (words : checkDictionary (standardGamma decls) certificate entries = .ok ())
    (started : checkStart (standardGamma decls) entries.dictionary start choices = .ok output)
    (sameBodies : D.bodies = entries.dictionary.bodies)
    (trace : Trace (standardGamma decls) D costs start configs) :
    ∃ (taggedStart : AConfig) (tagged : List AConfig),
      eraseAConfig taggedStart = start ∧ tagged.map eraseAConfig = configs ∧
      InstrumentedTrace standardPolicy (standardGamma decls) entries.dictionary costs taggedStart tagged ∧
      (∀ config ∈ taggedStart :: tagged, InstrumentedWellFormed config) ∧
      (traceConsumed (taggedStart :: tagged)).Nodup ∧
      ∀ terminal, Last (start :: configs) terminal → terminal.program = .empty →
        ((∀ value ∈ terminal.stack, quotationUsage value = .many) →
          ∀ tag ∈ bornTags taggedStart tagged, tag ∈ traceConsumed (taggedStart :: tagged)) ∧
        (∀ above state below, terminal.stack = above ++ .world state :: below →
          (∀ value ∈ above ++ below, quotationUsage value = .many) →
          ∃ world taggedTerminal, Last (taggedStart :: tagged) taggedTerminal ∧
            taggedLinearTags taggedTerminal = [world] ∧
            (∀ tag ∈ bornTags taggedStart tagged, tag ≠ world →
              tag ∈ traceConsumed (taggedStart :: tagged)) ∧
            world ∉ traceConsumed (taggedStart :: tagged)) := by
  obtain ⟨_, stack, program⟩ := checkStart_sound started
  exact standardGamma_run_linear (checkDictionary_sound words)
    (specTypedConfig_iff.mpr ⟨_, _, stack, program⟩) (trace_bodies sameBodies trace)

end Firth.Interpreter
