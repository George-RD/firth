import Firth.Data
import Firth.World

namespace Firth.Interpreter

/-!
The executable definitions in this file follow `files/firth-kernel-spec-draft.md`.
The comments on `step` name the corresponding frozen small-step rules.
Stacks are represented top-first internally, so the first list element is the
rightmost value in the specification's bottom-to-top notation.
-/

inductive Usage where
  | many
  | linear
  deriving BEq, DecidableEq, Repr

/-- The type of a base value: a data type, or the linear `World`. -/
inductive BaseType where
  | data (type : DataType)
  | world
  deriving DecidableEq, Repr

@[match_pattern] abbrev BaseType.int : BaseType := .data .int
@[match_pattern] abbrev BaseType.bool : BaseType := .data .bool
@[match_pattern] abbrev BaseType.unit : BaseType := .data .unit
@[match_pattern] abbrev BaseType.text : BaseType := .data .text
@[match_pattern] abbrev BaseType.intSeq : BaseType := .data (.seq .int)
@[match_pattern] abbrev BaseType.boolSeq : BaseType := .data (.seq .bool)

mutual
  inductive ValueType where
    | base (type : BaseType) (usage : Usage)
    | quotation (input output : StackType) (usage : Usage)
    deriving BEq, DecidableEq, Repr

  inductive StackType where
    | row (name : String)
    | snoc (rest : StackType) (value : ValueType)
    deriving BEq, DecidableEq, Repr
end

structure WordType where
  rowVariables : List String
  input : StackType
  output : StackType
  deriving BEq, Repr

mutual
  inductive Atom where
    | lit (value : Literal)
    | push (value : Value)
    | quotation (body : Program)
    | dup
    | drop
    | swap
    /-- Copy the value `depth` places below the top onto the top. -/
    | pick (depth : Nat)
    /-- Move the value `depth` places below the top onto the top. -/
    | roll (depth : Nat)
    | dip
    | call
    | compose
    | quote
    | ifThenElse
    | word (name : String)
    | prim (primitive : Prim)
    deriving BEq, Repr

  inductive Program where
    | empty
    | cons (head : Atom) (tail : Program)
    deriving BEq, Repr

  inductive Value where
    | literal (value : Literal)
    | quotation (body : Program) (usage : Usage)
    /-- The linear `World`, carrying the state of the outside it stands for.
    Only a caller puts one on the stack; no atom and no primitive makes one. -/
    | world (state : Firth.World.State)
    deriving BEq, Repr
end

abbrev Stack := List Value

structure WordEntry where
  type : WordType
  body : Program
  deriving Repr

abbrev Dictionary := String → Option WordEntry

structure Config where
  stack : Stack
  program : Program
  deriving BEq, Repr

structure CostTable where
  atom : Atom → Nat
  primitive : Prim → Nat
  unfold : Nat

def defaultCosts : CostTable :=
  { atom := fun _ => 1, primitive := fun _ => 1, unfold := 1 }

/-- The value `depth` places below the top, and the stack without it. -/
def rollOut : Stack → Nat → Option (Value × Stack)
  | value :: tail, 0 => some (value, tail)
  | value :: tail, depth + 1 => (rollOut tail depth).map fun (moved, rest) => (moved, value :: rest)
  | [], _ => none

def Program.append : Program → Program → Program
  | .empty, right => right
  | .cons head tail, right => .cons head (append tail right)

def literalUsage : Literal → Usage
  | _ => .many

def quotationUsage (captured : Value) : Usage :=
  match captured with
  | .quotation _ usage => usage
  | .world _ => .linear
  | .literal literal => literalUsage literal

def usageMeet : Usage → Usage → Usage
  | .many, .many => .many
  | _, _ => .linear

mutual
  /-- The ownership footprint of a program's statically captured values. -/
  def programUsage : Program → Usage
    | .empty => .many
    | .cons head tail => usageMeet (atomUsage head) (programUsage tail)

  def atomUsage : Atom → Usage
    | .push value => quotationUsage value
    | .quotation body => programUsage body
    | _ => .many
end

/-- The top `count` values, top first, and the stack below them. -/
def splitTop : Nat → Stack → Option (Stack × Stack)
  | 0, stack => some ([], stack)
  | count + 1, value :: tail =>
      match splitTop count tail with
      | some (top, rest) => some (value :: top, rest)
      | none => none
  | _ + 1, [] => none

/-- A stack type with `types` on it, the first of them on top. -/
def StackType.pushAll (base : StackType) : List ValueType → StackType
  | [] => base
  | type :: types => .snoc (base.pushAll types) type

/-- What `Γ` says of a primitive: the types of its arguments and results, top
first, and the function from the one to the other. The specification's
signature is `∀ρ. ρ·inputs → ρ·outputs` (`input`, `output`), and `delta`, the
transition of (S-PRIM), runs the function on the top of the stack and keeps
the rest. So no primitive can read, change or drop a value below its
arguments: that is true of the shape, not a property to prove of each. -/
structure PrimitiveSpec where
  inputs : List ValueType
  outputs : List ValueType
  run : List Value → Option (List Value)
  /-- A partial primitive may fault on a well-typed stack (an out-of-range
  sequence or text index to read or replace, a text range out of order or
  past the end, a byte outside 0 to 255, a zero divisor, an integer result
  outside the signed 64-bit range, or 2^63 or more arguments to count);
  `run` is then `none` and execution stops with a
  primitive fault. Every other primitive must be total on its typed input,
  and progress is stated with that exception only. -/
  faults : Bool := false

def PrimitiveSpec.input (specification : PrimitiveSpec) : StackType :=
  StackType.pushAll (.row "ρ") specification.inputs

def PrimitiveSpec.output (specification : PrimitiveSpec) : StackType :=
  StackType.pushAll (.row "ρ") specification.outputs

def PrimitiveSpec.delta (specification : PrimitiveSpec) (stack : Stack) : Option Stack :=
  match splitTop specification.inputs.length stack with
  | some (arguments, rest) => (specification.run arguments).map (· ++ rest)
  | none => none

structure Gamma where
  literalType : Literal → Option BaseType
  primitive : Prim → Option PrimitiveSpec

inductive StepResult where
  | terminal (config : Config)
  | stepped (config : Config) (cost : Nat)
  | stuck (config : Config)
  deriving Repr

def step (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable) : Config → StepResult
  | config@⟨_, .empty⟩ => .terminal config
  | config@⟨stack, .cons atom rest⟩ =>
      match atom with
      | .lit literal =>
          -- (S-LIT): literals are always many; no linear resource is made here.
          if (gamma.literalType literal).isSome then
            .stepped { stack := .literal literal :: stack, program := rest } (costs.atom atom)
          else .stuck config
      | .push value =>
          -- (S-PUSH): administrative push used by dip and quote. The frozen
          -- kappa table does not categorise this transition; the governed gap
          -- dec.gap-firth-language-kernel-kappa-cost-table-does-not-categorise
          -- records the current zero-cost interpreter choice.
          .stepped { stack := value :: stack, program := rest } 0
      | .quotation body =>
          -- (S-QUOT): closed quotations carry their recursive capture footprint.
          .stepped { stack := .quotation body (programUsage body) :: stack, program := rest }
            (costs.atom atom)
      | .dup =>
          -- (S-DUP): the type system admits this only for many values.
          match stack with
          | value :: tail => .stepped { stack := value :: value :: tail, program := rest } (costs.atom atom)
          | _ => .stuck config
      | .drop =>
          -- (S-DROP): the type system admits this only for many values.
          match stack with
          | _value :: tail => .stepped { stack := tail, program := rest } (costs.atom atom)
          | _ => .stuck config
      | .swap =>
          -- (S-SWAP): exchange the two top values.
          match stack with
          | second :: first :: tail =>
              .stepped { stack := first :: second :: tail, program := rest } (costs.atom atom)
          | _ => .stuck config
      | .pick depth =>
          -- (S-PICK): the type system admits this only for many values.
          match stack[depth]? with
          | some value => .stepped { stack := value :: stack, program := rest } (costs.atom atom)
          | none => .stuck config
      | .roll depth =>
          -- (S-ROLL): move one value to the top, keeping the others in order.
          match rollOut stack depth with
          | some (value, tail) => .stepped { stack := value :: tail, program := rest } (costs.atom atom)
          | none => .stuck config
      | .call =>
          -- (S-CALL): consume one quotation and concatenate its body.
          match stack with
          | .quotation body _ :: tail =>
              .stepped { stack := tail, program := body.append rest } (costs.atom atom)
          | _ => .stuck config
      | .dip =>
          -- (S-DIP): consume the quotation, burying the preserved value.
          match stack with
          | .quotation body _ :: value :: tail =>
              .stepped { stack := tail, program := body.append (.cons (.push value) rest) }
                (costs.atom atom)
          | _ => .stuck config
      | .compose =>
          -- (S-COMP): transfer both quotation owners to their composition.
          match stack with
          | .quotation second usage₂ :: .quotation first usage₁ :: tail =>
              let usage := if usage₁ == .linear || usage₂ == .linear then .linear else .many
              .stepped { stack := .quotation (first.append second) usage :: tail, program := rest }
                (costs.atom atom)
          | _ => .stuck config
      | .quote =>
          -- (S-QUOTE): capture the top value without copying it.
          match stack with
          | value :: tail =>
              .stepped { stack := .quotation (.cons (.push value) .empty) (quotationUsage value) :: tail,
                         program := rest } (costs.atom atom)
          | _ => .stuck config
      | .ifThenElse =>
          -- (S-IF-T)/(S-IF-F): branches are many and have equal effects by typing.
          match stack with
          | .quotation falseBranch _ :: .quotation trueBranch _ :: .literal (.bool condition) :: tail =>
              let chosen := if condition then trueBranch else falseBranch
              .stepped { stack := tail, program := chosen.append rest } (costs.atom atom)
          | _ => .stuck config
      | .word name =>
          -- (S-WORD): dictionary words unfold by program concatenation.
          match dictionary name with
          | some entry => .stepped { stack := stack, program := entry.body.append rest } costs.unfold
          | none => .stuck config
      | .prim primitive =>
          -- (S-PRIM): execute the deterministic total delta supplied by Γ.
          match gamma.primitive primitive with
          | some specification =>
              match specification.delta stack with
              | some result => .stepped { stack := result, program := rest } (costs.primitive primitive)
              | none => .stuck config
          | none => .stuck config

inductive RunResult where
  | terminal (config : Config) (steps cost : Nat)
  | stuck (config : Config) (steps cost : Nat)
  | outOfFuel (config : Config) (steps cost : Nat)
  deriving Repr

inductive OracleStatus where
  | terminal
  | stuck
  | fuelExhausted
  deriving BEq, DecidableEq, Repr

/- A canonical, serialisable summary of one bounded execution. The stack
   remains top-first, matching the executable representation and preserving
   the residual program exactly. -/
structure OracleResult where
  status : OracleStatus
  residualStack : Stack
  residualProgram : Program
  worldState : List Firth.World.State
  fuelBudget : Nat
  steps : Nat
  cost : Nat
  deriving BEq, Repr

mutual
  def observeWorld : Stack → List Firth.World.State
    | [] => []
    | value :: tail => observeWorldValue value ++ observeWorld tail

  def observeWorldValue : Value → List Firth.World.State
    | .literal _ => []
    | .world state => [state]
    | .quotation body _ => observeWorldProgram body

  def observeWorldProgram : Program → List Firth.World.State
    | .empty => []
    | .cons head tail => observeWorldAtom head ++ observeWorldProgram tail

  def observeWorldAtom : Atom → List Firth.World.State
    | .push value => observeWorldValue value
    | .quotation body => observeWorldProgram body
    | _ => []
end

private def oracleResult (fuel : Nat) : RunResult → OracleResult
  | .terminal config steps cost =>
      { status := .terminal
        residualStack := config.stack
        residualProgram := config.program
        worldState := observeWorld config.stack ++ observeWorldProgram config.program
        fuelBudget := fuel
        steps
        cost }
  | .stuck config steps cost =>
      { status := .stuck
        residualStack := config.stack
        residualProgram := config.program
        worldState := observeWorld config.stack ++ observeWorldProgram config.program
        fuelBudget := fuel
        steps
        cost }
  | .outOfFuel config steps cost =>
      { status := .fuelExhausted
        residualStack := config.stack
        residualProgram := config.program
        worldState := observeWorld config.stack ++ observeWorldProgram config.program
        fuelBudget := fuel
        steps
        cost }

inductive OracleComparison where
  | equivalent
  | inconclusive
  | mismatch
  deriving BEq, DecidableEq, Repr

def sameOracleObservation (left right : OracleResult) : Bool :=
  left.status == right.status &&
    left.residualStack == right.residualStack &&
    left.residualProgram == right.residualProgram &&
    left.worldState == right.worldState

def compareOracleResults (left right : OracleResult) : OracleComparison :=
  match left.status, right.status with
  | .fuelExhausted, .fuelExhausted =>
      if left.fuelBudget == right.fuelBudget then
        .inconclusive
      else
        .mismatch
  | .fuelExhausted, _ => .mismatch
  | _, .fuelExhausted => .mismatch
  | _, _ =>
      if sameOracleObservation left right then .equivalent else .mismatch

inductive TargetStatus where
  | terminal
  | stuck
  | fuelExhausted
  | trap
  | rejected
  deriving BEq, DecidableEq, Repr

/- A target report carries semantic residue separately from target-specific
   instruction accounting. `cost` is the aggregated target κ cost, not an
   interpreter step count. -/
structure TargetObservation where
  status : TargetStatus
  residualStack : Stack
  residualProgram : Program
  worldState : List Firth.World.State
  fuelBudget : Nat
  cost : Nat
  deriving BEq, Repr

def sameTargetObservation (oracle : OracleResult) (target : TargetObservation) : Bool :=
  oracle.residualStack == target.residualStack &&
    oracle.residualProgram == target.residualProgram &&
    oracle.worldState == target.worldState

def compareTargetObservation (oracle : OracleResult) (target : TargetObservation)
    (expectedCost : Nat) : OracleComparison :=
  if target.cost != expectedCost then
    .mismatch
  else
    match oracle.status, target.status with
    | .fuelExhausted, .fuelExhausted =>
        if oracle.fuelBudget == target.fuelBudget then .inconclusive else .mismatch
    | .fuelExhausted, _ => .mismatch
    | _, .fuelExhausted => .mismatch
    | .terminal, .terminal =>
        if sameTargetObservation oracle target then .equivalent else .mismatch
    | .stuck, .stuck =>
        if sameTargetObservation oracle target then .equivalent else .mismatch
    | _, _ => .mismatch

def run (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable) : Nat → Config → RunResult
  | fuel, config =>
      match step gamma dictionary costs config with
      | .terminal final => .terminal final 0 0
      | .stuck stuckConfig => .stuck stuckConfig 0 0
      | .stepped next stepCost =>
          match fuel with
          | 0 => .outOfFuel config 0 0
          | fuel + 1 =>
              match run gamma dictionary costs fuel next with
              | .terminal final steps cost => .terminal final (steps + 1) (cost + stepCost)
              | .stuck stuckConfig steps cost => .stuck stuckConfig (steps + 1) (cost + stepCost)
              | .outOfFuel last steps cost => .outOfFuel last (steps + 1) (cost + stepCost)

def runOracle (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (fuel : Nat) (config : Config) : OracleResult :=
  oracleResult fuel (run gamma dictionary costs fuel config)

/-! The shared kernel typing judgements. Concrete stacks are typed by extending
the symbolic row `ρ` from the bottom upwards; this matches the executable
top-first stack representation with the specification's bottom-to-top rules. -/

/-- The type `depth` places below the top of a stack type. -/
def StackType.pickAt : StackType → Nat → Option ValueType
  | .snoc _ type, 0 => some type
  | .snoc rest _, depth + 1 => rest.pickAt depth
  | .row _, _ => none

/-- The type `depth` places below the top, and the stack type without it. -/
def StackType.rollAt : StackType → Nat → Option (StackType × ValueType)
  | .snoc rest type, 0 => some (rest, type)
  | .snoc rest type, depth + 1 =>
      (rest.rollAt depth).map fun (remaining, moved) => (.snoc remaining type, moved)
  | .row _, _ => none

def ValueType.usage : ValueType → Usage
  | .base _ usage => usage
  | .quotation _ _ usage => usage

/-- A row substitution: the stack type each row variable stands for. The
identity substitution is `StackType.row`. -/
abbrev RowSubst := String → StackType

mutual
  /-- Replace every row variable in a value type, inside quotation types too. -/
  def ValueType.subst (σ : RowSubst) : ValueType → ValueType
    | .base type usage => .base type usage
    | .quotation input output usage =>
        .quotation (StackType.subst σ input) (StackType.subst σ output) usage

  /-- Replace every row variable in a stack type, inside quotation types too:
  the specification's `Σ[ρ⃗ := Σ⃗]`, for every row at once. -/
  def StackType.subst (σ : RowSubst) : StackType → StackType
    | .row name => σ name
    | .snoc rest value => .snoc (StackType.subst σ rest) (ValueType.subst σ value)
end

mutual
  /-- The row variables a value type mentions, inside quotation types too. -/
  def ValueType.rows : ValueType → List String
    | .base _ _ => []
    | .quotation input output _ => StackType.rows input ++ StackType.rows output

  /-- The row variables a stack type mentions, inside quotation types too. -/
  def StackType.rows : StackType → List String
    | .row name => [name]
    | .snoc rest value => StackType.rows rest ++ ValueType.rows value
end

/-- A word type is closed when every row it mentions is one of its declared
row variables, as the specification's prenex `∀ρ⃗. Σ₁ → Σ₂` intends.
`adapterWordType` is closed, and a signature written in source binds every row
it mentions (the parser refuses one it does not, `firth.syntax.unbound-row`). -/
def WordType.Closed (type : WordType) : Prop :=
  ∀ name, name ∈ type.input.rows ∨ name ∈ type.output.rows → name ∈ type.rowVariables

mutual
  inductive ValueTyping (gamma : Gamma) (dictionary : Dictionary) : Value → ValueType → Prop where
    | literal {literal : Literal} {base : BaseType}
        (h : gamma.literalType literal = some base) :
        ValueTyping gamma dictionary (.literal literal) (.base base .many)
    | quotation {body : Program} {input output : StackType}
        (h : ProgramTyping gamma dictionary body input output) :
        ValueTyping gamma dictionary (.quotation body (programUsage body))
          (.quotation input output (programUsage body))
    | world {state : Firth.World.State} :
        ValueTyping gamma dictionary (.world state) (.base .world .linear)

  inductive StackTyping (gamma : Gamma) (dictionary : Dictionary) : Stack → StackType → Prop where
    | empty : StackTyping gamma dictionary [] (.row "ρ")
    | cons {value : Value} {tail : Stack} {rest : StackType} {type : ValueType}
        (valueType : ValueTyping gamma dictionary value type)
        (tailType : StackTyping gamma dictionary tail rest) :
        StackTyping gamma dictionary (value :: tail) (.snoc rest type)

  inductive AtomTyping (gamma : Gamma) (dictionary : Dictionary) : Atom → StackType → StackType → Prop where
    | lit {literal : Literal} {base : BaseType} {stack : StackType}
        (h : gamma.literalType literal = some base) :
        AtomTyping gamma dictionary (.lit literal) stack
          (.snoc stack (.base base .many))
    | push {value : Value} {type : ValueType} {stack : StackType}
        (h : ValueTyping gamma dictionary value type) :
        AtomTyping gamma dictionary (.push value) stack (.snoc stack type)
    | quotation {body : Program} {input output stack : StackType}
        (h : ProgramTyping gamma dictionary body input output) :
        AtomTyping gamma dictionary (.quotation body) stack
          (.snoc stack (.quotation input output (programUsage body)))
    | dup {stack : StackType} {type : ValueType}
        (h : type.usage = .many) :
        AtomTyping gamma dictionary .dup (.snoc stack type)
          (.snoc (.snoc stack type) type)
    | drop {stack : StackType} {type : ValueType}
        (h : type.usage = .many) :
        AtomTyping gamma dictionary .drop (.snoc stack type) stack
    | swap {stack : StackType} {first second : ValueType} :
        AtomTyping gamma dictionary .swap (.snoc (.snoc stack first) second)
          (.snoc (.snoc stack second) first)
    | pick {stack : StackType} {depth : Nat} {type : ValueType}
        (h : stack.pickAt depth = some type) (many : type.usage = .many) :
        AtomTyping gamma dictionary (.pick depth) stack (.snoc stack type)
    | roll {stack rest : StackType} {depth : Nat} {type : ValueType}
        (h : stack.rollAt depth = some (rest, type)) :
        AtomTyping gamma dictionary (.roll depth) stack (.snoc rest type)
    | call {input output : StackType} {usage : Usage} :
        AtomTyping gamma dictionary .call
          (.snoc input (.quotation input output usage)) output
    | dip {input output : StackType} {type : ValueType} {usage : Usage} :
        AtomTyping gamma dictionary .dip
          (.snoc (.snoc input type) (.quotation input output usage))
          (.snoc output type)
    | compose {stack input middle output : StackType} {usage₁ usage₂ : Usage} :
        AtomTyping gamma dictionary .compose
          (.snoc (.snoc stack (.quotation input middle usage₁))
            (.quotation middle output usage₂))
          (.snoc stack (.quotation input output (usageMeet usage₁ usage₂)))
    /- (QUOTE): the quotation's frame `Σ'` is any stack type
       (`dec.kernel-row-instantiation`). A bare row variable is not enough
       once (WORD) instantiates rows: a word with body `quote call` called
       under a deeper stack unfolds to a `quote` whose frame is not a row. -/
    | quote {stack frame : StackType} {type : ValueType} :
        AtomTyping gamma dictionary .quote (.snoc stack type)
          (.snoc stack (.quotation frame (.snoc frame type)
            (usageMeet .many type.usage)))
    | ifThenElse {input output : StackType} :
        AtomTyping gamma dictionary .ifThenElse
          (.snoc (.snoc (.snoc input (.base .bool .many))
            (.quotation input output .many)) (.quotation input output .many)) output
    /- (WORD) and (PRIM) instantiate the rows of the declared signature by a
       substitution `σ`, which is unrestricted: on a closed word type it is the
       specification's `[ρ⃗ := Σ⃗]` (`word_rule_closed`). The equations are
       premises, so every index stays a plain variable and `cases` on a typing
       at concrete stack types still works. -/
    | word {name : String} {input output : StackType}
        (h : ∃ entry, ∃ σ : RowSubst, dictionary name = some entry ∧
          entry.type.input.subst σ = input ∧ entry.type.output.subst σ = output) :
        AtomTyping gamma dictionary (.word name) input output
    | prim {name : Prim} {input output : StackType}
        (h : ∃ specification, ∃ σ : RowSubst, gamma.primitive name = some specification ∧
          specification.input.subst σ = input ∧ specification.output.subst σ = output) :
        AtomTyping gamma dictionary (.prim name) input output

  inductive ProgramTyping (gamma : Gamma) (dictionary : Dictionary) :
      Program → StackType → StackType → Prop where
    | empty {stack : StackType} :
        ProgramTyping gamma dictionary .empty stack stack
    | cons {head : Atom} {tail : Program} {input middle output : StackType}
        (headType : AtomTyping gamma dictionary head input middle)
        (tailType : ProgramTyping gamma dictionary tail middle output) :
        ProgramTyping gamma dictionary (.cons head tail) input output
end

def TypedConfig (gamma : Gamma) (dictionary : Dictionary) (config : Config) : Prop :=
  ∃ stackType outputType,
    StackTyping gamma dictionary config.stack stackType ∧
      ProgramTyping gamma dictionary config.program stackType outputType

def DictionaryWellTyped (gamma : Gamma) (dictionary : Dictionary) : Prop :=
  ∀ name entry, dictionary name = some entry →
    ProgramTyping gamma dictionary entry.body entry.type.input entry.type.output

/-- Every primitive's delta maps a stack typed at any instance of its input
to one typed at the same instance of its output, as (PRIM) types it. -/
def PrimitivesPreserve (gamma : Gamma) (dictionary : Dictionary) : Prop :=
  ∀ name specification (σ : RowSubst) stack result,
    gamma.primitive name = some specification →
    StackTyping gamma dictionary stack (specification.input.subst σ) →
    specification.delta stack = some result →
    StackTyping gamma dictionary result (specification.output.subst σ)

def emptyDictionary : Dictionary := fun _ => none

end Firth.Interpreter
