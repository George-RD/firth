pub const FORMAT_VERSION: u16 = 1;
pub const GAMMA_VERSION: u64 = 15;
/// The registry tag of an opaque linear value. No primitive takes or makes
/// one: it is the value the rules for linear values other than the `World`
/// are stated and tested with.
pub const LINEAR_TAG: u64 = 1;
/// The ownership class assigned by the kernel type system.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Usage {
    Many,
    Linear,
}

impl Usage {
    fn meet(self, other: Self) -> Self {
        if matches!(self, Self::Linear) || matches!(other, Self::Linear) {
            Self::Linear
        } else {
            Self::Many
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Value {
    Int(i64),
    Bool(bool),
    Bytes(Vec<u8>),
    /// A quotation, held by a reference as a node is.
    Quotation(SharedQuotation),
    /// The one value of `Unit`.
    Unit,
    /// A `Text`: any bytes, held by a reference as a node is.
    Text(Arc<Vec<u8>>),
    /// A sequence of data values.
    Seq(SeqValue),
    /// A value of a declared type. It is held by a reference, so copying one
    /// takes constant time, and two values can hold one node.
    Node(Arc<Node>),
    /// An opaque registry value. No primitive takes or makes one.
    PrimitiveValue {
        tag: u64,
        bytes: Vec<u8>,
    },
    /// The `World`, which carries nothing here: its state is the host's.
    /// Only `execute_world` and `execute_production_world` put one on a stack.
    World,
}

/// Quotations nest in their captures without a bound: a run can quote a
/// quotation as often as it has steps. So nothing that reads, compares, writes
/// or drops one may go into its captures by native recursion. In their code
/// they nest at most `MAX_NESTING` deep, since an image with more is refused
/// and no instruction writes a quotation into code.
#[derive(Clone)]
pub struct Quotation {
    pub code: Vec<Instruction>,
    pub captures: Vec<Value>,
    pub consumed: Vec<bool>,
}

impl Quotation {
    /// A quotation owns a capture exactly when one of its captures is linear.
    pub fn usage(&self, registry: &PrimitiveRegistry) -> Usage {
        self.captures.iter().fold(Usage::Many, |usage, value| {
            usage.meet(value.usage(registry))
        })
    }
}

impl PartialEq for Quotation {
    fn eq(&self, other: &Self) -> bool {
        /// Compares two values, and leaves two quotations for later.
        fn same<'a>(
            left: &'a Value,
            right: &'a Value,
            pending: &mut Vec<(&'a Quotation, &'a Quotation)>,
        ) -> bool {
            match (left, right) {
                (Value::Quotation(left), Value::Quotation(right)) => {
                    if !Arc::ptr_eq(&left.0, &right.0) {
                        pending.push((left, right));
                    }
                    true
                }
                (left, right) => left == right,
            }
        }
        let mut pending = vec![(self, other)];
        while let Some((left, right)) = pending.pop() {
            let same = left.consumed == right.consumed
                && left.captures.len() == right.captures.len()
                && left.code.len() == right.code.len()
                && (left.captures.iter())
                    .zip(&right.captures)
                    .all(|(left, right)| same(left, right, &mut pending))
                && left.code.iter().zip(&right.code).all(|(left, right)| {
                    left.op == right.op
                        && match (&left.operand, &right.operand) {
                            (Some(Operand::Quote(left)), Some(Operand::Quote(right))) => {
                                pending.push((left, right));
                                true
                            }
                            (Some(Operand::Literal(left)), Some(Operand::Literal(right))) => {
                                same(left, right, &mut pending)
                            }
                            (left, right) => left == right,
                        }
                });
            if !same {
                return false;
            }
        }
        true
    }
}

impl Eq for Quotation {}

/// A quotation among the captures is shown by the sizes of its parts, since it
/// may be deep.
impl core::fmt::Debug for Quotation {
    fn fmt(&self, out: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        struct Capture<'a>(&'a Value);
        impl core::fmt::Debug for Capture<'_> {
            fn fmt(&self, out: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
                match self.0 {
                    Value::Quotation(quotation) => write!(
                        out,
                        "Quotation({} instructions, {} captures)",
                        quotation.code.len(),
                        quotation.captures.len()
                    ),
                    value => value.fmt(out),
                }
            }
        }
        let captures: Vec<Capture<'_>> = self.captures.iter().map(Capture).collect();
        out.debug_struct("Quotation")
            .field("code", &self.code)
            .field("captures", &captures)
            .field("consumed", &self.consumed)
            .finish()
    }
}

/// A quotation as a value. Copying one takes constant time, and so does asking
/// for its usage, however deep it is.
#[derive(Clone, PartialEq, Eq)]
pub struct SharedQuotation(Arc<HeldQuotation>);

#[derive(PartialEq, Eq)]
struct HeldQuotation {
    quotation: Quotation,
    owns: Owns,
}

/// What decides a quotation's usage, found once from what it captures.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Owns {
    /// Only data, or nothing.
    Data,
    /// An opaque value, whose usage a registry says. No instruction makes one.
    Opaque,
    /// The `World`, so it is linear.
    World,
}

impl Drop for HeldQuotation {
    fn drop(&mut self) {
        let nested = |value: &Value| matches!(value, Value::Quotation(_));
        if !self.quotation.captures.iter().any(nested) {
            return;
        }
        let mut pending = core::mem::take(&mut self.quotation.captures);
        while let Some(value) = pending.pop() {
            if let Value::Quotation(shared) = value
                && let Some(mut held) = Arc::into_inner(shared.0)
            {
                queue_dropped(&mut pending, &mut held.quotation.captures, nested);
            }
        }
    }
}

impl From<Quotation> for SharedQuotation {
    fn from(quotation: Quotation) -> Self {
        let owns = |value: &Value| match value {
            Value::World => Owns::World,
            Value::PrimitiveValue { .. } => Owns::Opaque,
            Value::Quotation(quotation) => quotation.0.owns,
            _ => Owns::Data,
        };
        let owns = quotation.captures.iter().map(owns).max();
        Self(Arc::new(HeldQuotation {
            quotation,
            owns: owns.unwrap_or(Owns::Data),
        }))
    }
}

impl core::ops::Deref for SharedQuotation {
    type Target = Quotation;

    fn deref(&self) -> &Quotation {
        &self.0.quotation
    }
}

impl core::fmt::Debug for SharedQuotation {
    fn fmt(&self, out: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        self.0.quotation.fmt(out)
    }
}

impl SharedQuotation {
    /// The quotation itself. One held elsewhere too is copied, one level deep.
    pub fn into_quotation(self) -> Quotation {
        match Arc::try_unwrap(self.0) {
            Ok(mut held) => Quotation {
                code: core::mem::take(&mut held.quotation.code),
                captures: core::mem::take(&mut held.quotation.captures),
                consumed: core::mem::take(&mut held.quotation.consumed),
            },
            Err(shared) => shared.quotation.clone(),
        }
    }

    pub fn usage(&self, registry: &PrimitiveRegistry) -> Usage {
        match self.0.owns {
            Owns::Data => Usage::Many,
            Owns::World => Usage::Linear,
            Owns::Opaque => {
                let mut pending = vec![self];
                while let Some(quotation) = pending.pop() {
                    for value in &quotation.captures {
                        match value {
                            Value::Quotation(inside) => pending.push(inside),
                            value if value.usage(registry) == Usage::Linear => {
                                return Usage::Linear;
                            }
                            _ => {}
                        }
                    }
                }
                Usage::Many
            }
        }
    }
}

impl Value {
    pub fn quotation(quotation: Quotation) -> Self {
        Self::Quotation(quotation.into())
    }

    /// The `Text` with these bytes.
    pub fn text(bytes: Vec<u8>) -> Self {
        Self::Text(Arc::new(bytes))
    }

    /// Returns the encoded value's declared ownership class.
    pub fn usage(&self, registry: &PrimitiveRegistry) -> Usage {
        match self {
            Self::Quotation(quotation) => quotation.usage(registry),
            Self::PrimitiveValue { tag, .. } => registry.value_usage(*tag).unwrap_or(Usage::Linear),
            Self::World => Usage::Linear,
            Self::Int(_)
            | Self::Bool(_)
            | Self::Bytes(_)
            | Self::Unit
            | Self::Text(_)
            | Self::Seq(_)
            | Self::Node(_) => Usage::Many,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Op {
    PushLiteral,
    PushQuote,
    PushCapture,
    Dup,
    Drop,
    Swap,
    Call,
    Dip,
    Compose,
    Quote,
    If,
    CallWord,
    Prim,
    Pick,
    Roll,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Operand {
    Literal(Value),
    Quote(Quotation),
    Capture(u64),
    /// How many values below the top a `PICK` or `ROLL` reaches.
    Depth(u64),
    Word(String),
    Primitive(PrimKey),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Instruction {
    pub op: Op,
    pub operand: Option<Operand>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WordEntry {
    pub name: String,
    pub erased_word_type: String,
    pub code: Vec<Instruction>,
    pub body_digest: Vec<u8>,
    pub kernel_evidence_digest: Vec<u8>,
    pub refinement_evidence_digest: Vec<u8>,
    pub generation: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Image {
    pub format_version: u16,
    pub image_version: u64,
    pub gamma_version: u64,
    /// The types the program declares. A word that names another type is
    /// refused.
    pub types: Declarations,
    pub words: Vec<WordEntry>,
    pub dictionary_digest: Vec<u8>,
    pub image_digest: Vec<u8>,
}

/// One row from the Lean reference interpreter's differential corpus.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FixtureCase {
    pub name: String,
    /// `World` alone for a program row.
    pub initial_stack: Vec<Value>,
    pub image: Image,
    pub outcome: String,
    pub final_stack: String,
    pub lean_cost: u64,
    pub residual_frames: String,
    pub target_cost: u64,
    /// The world a program row starts from and the one it leaves.
    pub worlds: Option<(WorldState, WorldState)>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum VmError {
    Truncated,
    InvalidLeb128,
    NonCanonicalLeb128,
    InputTooLarge,
    InstructionLimit,
    NestingLimit,
    LengthLimit,
    UnsupportedFormat(u16),
    UnsupportedGamma(u64),
    InvalidUtf8,
    InvalidIdentifier,
    InvalidWordType,
    InvalidValueTag(u8),
    InvalidLiteralEncoding,
    InvalidBoolean(u8),
    InvalidPrimitiveTag,
    /// A `PRIM` operand that is not the spelling of a key.
    InvalidPrimitiveKey,
    /// The declared types of an image break this rule.
    InvalidDeclarations(DeclarationFault),
    InvalidOpcode(u8),
    InvalidDigestLength,
    InvalidDigest,
    InvalidCaptureBitmap,
    InvalidCaptureIndex(u64),
    FuelExhausted,
    /// Entering one more administrative call frame would exceed
    /// `MAX_CALL_DEPTH`. The failing instruction is charged and located; the
    /// residual frames are the callers that were in flight.
    CallDepthExceeded,
    DuplicateWord,
    UnsortedWords,
    TrailingBytes,
    UnsupportedOperation(Op),
    UnknownWord(String),
    UnknownPrimitive(PrimKey),
    TypeFault,
    ResourceFault,
    AllocationFailure,
    PrimitiveFault,
    StackFault,
    /// A `World` in an image or in a caller's initial stack. Its state is the
    /// host's, so neither can state one.
    WorldValue,
    /// The host could not carry out an effect. The reference has no such
    /// outcome. The effect may have been carried out in part and is not
    /// undone.
    HostError(HostError),
}

impl From<HostError> for VmError {
    fn from(error: HostError) -> Self {
        Self::HostError(error)
    }
}

impl From<DeclarationFault> for VmError {
    fn from(fault: DeclarationFault) -> Self {
        Self::InvalidDeclarations(fault)
    }
}

impl VmError {
    pub fn stable_code(&self) -> &'static str {
        match self {
            Self::Truncated
            | Self::InvalidLeb128
            | Self::NonCanonicalLeb128
            | Self::InputTooLarge
            | Self::InstructionLimit
            | Self::NestingLimit
            | Self::LengthLimit
            | Self::UnsupportedFormat(_)
            | Self::UnsupportedGamma(_)
            | Self::InvalidUtf8
            | Self::InvalidIdentifier
            | Self::InvalidWordType
            | Self::InvalidValueTag(_)
            | Self::InvalidLiteralEncoding
            | Self::InvalidBoolean(_)
            | Self::InvalidPrimitiveTag
            | Self::InvalidPrimitiveKey
            | Self::InvalidDeclarations(_)
            | Self::InvalidOpcode(_)
            | Self::InvalidDigestLength
            | Self::InvalidDigest
            | Self::InvalidCaptureBitmap
            | Self::InvalidCaptureIndex(_)
            | Self::WorldValue
            | Self::TrailingBytes => "malformed-instruction",
            Self::FuelExhausted => "fuel-exhausted",
            Self::UnknownWord(_) => "unknown-word",
            Self::UnknownPrimitive(_) => "unknown-primitive",
            Self::TypeFault => "type-fault",
            Self::ResourceFault => "resource-fault",
            Self::AllocationFailure | Self::CallDepthExceeded => "resource-fault",
            Self::PrimitiveFault => "primitive-fault",
            Self::HostError(_) => "host-error",
            Self::StackFault => "stack-fault",
            Self::DuplicateWord | Self::UnsortedWords | Self::UnsupportedOperation(_) => {
                "malformed-instruction"
            }
        }
    }

    pub fn stable_subcode(&self) -> &'static str {
        match self {
            Self::AllocationFailure => "allocation-failure",
            Self::CallDepthExceeded => "call-depth-exceeded",
            Self::HostError(HostError::Io) => "io",
            Self::HostError(HostError::OutputClosed) => "output-closed",
            Self::HostError(HostError::Allocation) => "allocation",
            _ => "",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrapLocation {
    pub word: String,
    pub pc: usize,
    pub image_version: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Trap {
    pub code: &'static str,
    pub error: VmError,
    pub location: Option<TrapLocation>,
    pub stack: Vec<Value>,
    /// How many times the run called the host. Zero means that it had no
    /// effect.
    pub io_ops: u64,
    pub cost: CostReport,
    pub trace: Vec<TraceEvent>,
    pub frames: Vec<FrameTrace>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ExecutionOutcome {
    Complete(ExecutionReport),
    Trap(Trap),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CostReport {
    pub total: u64,
    pub instructions: u64,
    pub word_entries: u64,
    pub primitives: u64,
    pub steps: Vec<CostStep>,
}

impl CostReport {
    /// Project recorded VM charges onto the implemented reference cost model.
    /// This does not alter target cost, instruction counts or fuel consumption.
    pub fn kernel_total(&self) -> u64 {
        self.steps
            .iter()
            .fold(0_u64, |total, step| total.saturating_add(step.kernel_cost))
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CostStep {
    pub cost: u64,
    /// Kernel-comparable charge; capture restoration and word entry are zero.
    pub kernel_cost: u64,
    /// Every step of one word shares its name, and every use of one primitive
    /// its spelling: there is a step for each unit of fuel.
    pub word: Arc<str>,
    pub pc: usize,
    pub image_version: u64,
    pub primitive: Option<Arc<str>>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExecutionReport {
    pub stack: Vec<Value>,
    pub cost: CostReport,
    pub trace: Vec<TraceEvent>,
    /// How many times the run called the host.
    pub io_ops: u64,
    pub frames: Vec<FrameTrace>,
}

/// One pre-step observation: the stack and frames before the instruction at
/// `word@pc` ran, plus that instruction's own charges.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TraceEvent {
    pub word: String,
    pub pc: usize,
    pub image_version: u64,
    pub stack: Vec<Value>,
    /// This event's own target charge, never a running total.
    pub cost: u64,
    /// This event's kernel-comparable charge: zero for `PUSH_CAPTURE`, which
    /// implements the reference interpreter's zero-cost administrative push.
    pub kernel_cost: u64,
    pub format_version: u16,
    pub gamma_version: u64,
    /// Calls of the host before this instruction.
    pub io_ops: u64,
    pub frames: Vec<FrameTrace>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FrameTrace {
    pub word: String,
    pub pc: usize,
    pub code_digest: Vec<u8>,
    pub captures: Vec<bool>,
    pub capture_values: Vec<Value>,
    pub saved: Vec<Value>,
    pub continuation: Continuation,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Continuation {
    Halt,
    Return,
    RestoreDip,
}

impl Continuation {
    /// The canonical wire spelling of this continuation tag.
    pub fn canonical(self) -> &'static str {
        match self {
            Self::Halt => "halt",
            Self::Return => "return",
            Self::RestoreDip => "restore-dip",
        }
    }
}

/// What this VM checked before executing an image, stated in the compiler's
/// own admission vocabulary so every observation surface says the same thing.
///
/// Image checks are structural: digests are recomputed from content, but the
/// two evidence digests name elaborator-owned payloads the VM never sees, so
/// nothing here authenticates a proof. A patch is exactly as trusted as the
/// caller's `PatchVerifier`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AdmissionLabel {
    /// How the image was admitted.
    pub admission: &'static str,
    /// What the kernel and refinement evidence digests are.
    pub image_evidence: &'static str,
    /// Whether refinements were checked.
    pub refinements: &'static str,
    /// How a verified patch is admitted.
    pub patch_admission: &'static str,
}

/// The one admission label this VM can state at M0.
pub const VM_ADMISSION: AdmissionLabel = AdmissionLabel {
    admission: "structural-digest-recheck",
    image_evidence: "legacy-content-identifiers-not-authenticated-proofs",
    refinements: "not-checked",
    patch_admission: "external-verifier-unauthenticated",
};

/// What a sequence of the conformance executor is made of.
trait Item: Clone {
    fn of_value(value: Value) -> Result<Self, VmError>;
    fn into_value(self) -> Value;
    fn items(sequence: SeqValue) -> Result<Arc<Vec<Self>>, VmError>;
    fn sequence(items: Arc<Vec<Self>>, element: &DataType) -> SeqValue;
}

macro_rules! packed_item {
    ($item:ty, $value:path, $sequence:path) => {
        impl Item for $item {
            fn of_value(value: Value) -> Result<Self, VmError> {
                match value {
                    $value(item) => Ok(item),
                    _ => Err(VmError::TypeFault),
                }
            }
            fn into_value(self) -> Value {
                $value(self)
            }
            fn items(sequence: SeqValue) -> Result<Arc<Vec<Self>>, VmError> {
                match sequence {
                    $sequence(items) => Ok(items),
                    _ => Err(VmError::TypeFault),
                }
            }
            fn sequence(items: Arc<Vec<Self>>, _: &DataType) -> SeqValue {
                $sequence(items)
            }
        }
    };
}

packed_item!(i64, Value::Int, SeqValue::Ints);
packed_item!(bool, Value::Bool, SeqValue::Bools);

impl Item for Value {
    fn of_value(value: Value) -> Result<Self, VmError> {
        Ok(value)
    }
    fn into_value(self) -> Value {
        self
    }
    fn items(sequence: SeqValue) -> Result<Arc<Vec<Self>>, VmError> {
        match sequence {
            SeqValue::Items { items, .. } => Ok(items),
            _ => Err(VmError::TypeFault),
        }
    }
    fn sequence(items: Arc<Vec<Self>>, element: &DataType) -> SeqValue {
        let element = element.clone();
        SeqValue::Items { element, items }
    }
}

fn pop_whole(stack: &mut Vec<Slot>) -> Result<Value, VmError> {
    match stack.pop().ok_or(VmError::StackFault)? {
        Slot::Value(value) => Ok(value),
        Slot::WorldMarker => Err(VmError::ResourceFault),
    }
}

/// An operation on a sequence of `element` on the stack of the conformance executor,
/// which has kept a copy of it.
fn whole_items<T: Item>(
    stack: &mut Vec<Slot>,
    op: SeqOp,
    element: &DataType,
) -> Result<(), VmError> {
    fn pop_index(stack: &mut Vec<Slot>) -> Result<usize, VmError> {
        match pop_whole(stack)? {
            Value::Int(index) => position(index),
            _ => Err(VmError::TypeFault),
        }
    }
    fn pop_items<T: Item>(stack: &mut Vec<Slot>) -> Result<Arc<Vec<T>>, VmError> {
        match pop_whole(stack)? {
            Value::Seq(sequence) => T::items(sequence),
            _ => Err(VmError::TypeFault),
        }
    }
    let items: Arc<Vec<T>> = match op {
        SeqOp::Empty => Arc::new(Vec::new()),
        SeqOp::Len => {
            let length = pop_items::<T>(stack)?.len();
            let length = i64::try_from(length).map_err(|_| VmError::PrimitiveFault)?;
            return push_reserved(stack, Slot::Value(Value::Int(length)));
        }
        SeqOp::At => {
            let index = pop_index(stack)?;
            let items = pop_items::<T>(stack)?;
            let item = items.get(index).cloned().ok_or(VmError::PrimitiveFault)?;
            return push_reserved(stack, Slot::Value(item.into_value()));
        }
        SeqOp::Set => {
            let item = T::of_value(pop_whole(stack)?)?;
            let index = pop_index(stack)?;
            let mut items = pop_items::<T>(stack)?;
            let place = Arc::make_mut(&mut items).get_mut(index);
            *place.ok_or(VmError::PrimitiveFault)? = item;
            items
        }
        SeqOp::Push => {
            let item = T::of_value(pop_whole(stack)?)?;
            let mut items = pop_items::<T>(stack)?;
            push_reserved(Arc::make_mut(&mut items), item)?;
            items
        }
        SeqOp::Slice => {
            let end = pop_index(stack)?;
            let start = pop_index(stack)?;
            let items = pop_items::<T>(stack)?;
            let part = items.get(start..end).ok_or(VmError::PrimitiveFault)?;
            Arc::new(part.to_vec())
        }
        SeqOp::Concat => {
            let right = pop_items::<T>(stack)?;
            let mut left = pop_items::<T>(stack)?;
            let items = Arc::make_mut(&mut left);
            reserve(items, right.len())?;
            items.extend_from_slice(&right);
            left
        }
    };
    push_reserved(stack, Slot::Value(Value::Seq(T::sequence(items, element))))
}

/// The operands of a primitive, for its handler: the same handlers run on
/// the stacks of both executors.
pub struct PrimitiveContext<'a> {
    /// The primitive that is running: a family's handler reads its type here.
    definition: &'a PrimitiveDefinition,
    types: &'a Declarations,
    stack: ContextStack<'a>,
}

enum ContextStack<'a> {
    /// The conformance executor's whole stack. It has kept a copy.
    Conformance(&'a mut Vec<Slot>),
    /// The production executor's stack, whose values may be shared. A handler
    /// reaches nothing below `floor`, where its own operands start.
    Production {
        stack: &'a mut Vec<ProdSlot>,
        floor: usize,
        /// `ProductionReport::copied_bytes`.
        copied: &'a mut u64,
    },
}

impl PrimitiveContext<'_> {
    pub fn pop_int(&mut self) -> Result<i64, VmError> {
        match self.pop_slot()? {
            ProdSlot::Int(value) => Ok(value),
            slot => Err(wrong_operand(&slot)),
        }
    }

    pub fn push_int(&mut self, value: i64) -> Result<(), VmError> {
        match &mut self.stack {
            ContextStack::Conformance(stack) => {
                push_reserved(stack, Slot::Value(Value::Int(value)))
            }
            ContextStack::Production { stack, .. } => push_reserved(stack, ProdSlot::Int(value)),
        }
    }

    pub fn push_bool(&mut self, value: bool) -> Result<(), VmError> {
        match &mut self.stack {
            ContextStack::Conformance(stack) => {
                push_reserved(stack, Slot::Value(Value::Bool(value)))
            }
            ContextStack::Production { stack, .. } => push_reserved(stack, ProdSlot::Bool(value)),
        }
    }

    pub fn pop_bool(&mut self) -> Result<bool, VmError> {
        match self.pop_slot()? {
            ProdSlot::Bool(value) => Ok(value),
            slot => Err(wrong_operand(&slot)),
        }
    }

    /// Pops a data value, written out whole: on the production executor this
    /// copies what the value shares.
    pub fn pop_value(&mut self) -> Result<Value, VmError> {
        let slot = self.pop_slot()?;
        let fault = wrong_operand(&slot);
        if let ContextStack::Production { copied, .. } = &mut self.stack {
            **copied = copied.saturating_add(slot.shared_bytes());
        }
        unshare_data(slot).ok_or(fault)
    }

    /// Pushes a data value. Anything else is a type fault.
    pub fn push_value(&mut self, value: Value) -> Result<(), VmError> {
        check_data(&value, self.types, None).map_err(|_| VmError::TypeFault)?;
        self.push_slot(share_data(value).ok_or(VmError::TypeFault)?)
    }

    /// Pops a text or a sequence.
    fn pop_run<T: Run>(&mut self) -> Result<Rc<T>, VmError> {
        T::of_slot(self.pop_slot()?).map_err(|slot| wrong_operand(&slot))
    }

    /// `value`, held by nothing else and with room for `additional` more
    /// units, to be changed. One that another value holds too is copied
    /// first, so that value does not change.
    fn held_once<T: Run>(&mut self, mut value: Rc<T>, additional: usize) -> Result<Rc<T>, VmError> {
        if let Some(own) = Rc::get_mut(&mut value) {
            // The production executor has made room before the operands were taken
            // (`PrimGuard`), so here nothing can fail and lose them.
            if matches!(self.stack, ContextStack::Conformance(_)) {
                own.grow(additional)?;
            }
            return Ok(value);
        }
        self.copy_of(&value, 0, value.len(), additional)
    }

    /// The units of `value` from `start` to `end`, which are inside it: cut
    /// down in place, or copied out of a value held elsewhere too.
    fn slice<T: Run>(
        &mut self,
        mut value: Rc<T>,
        start: usize,
        end: usize,
    ) -> Result<Rc<T>, VmError> {
        if let Some(own) = Rc::get_mut(&mut value) {
            let copied = own.cut(start, end);
            self.note_copied(&*value, copied);
            return Ok(value);
        }
        self.copy_of(&value, start, end, 0)
    }

    /// Adds `units` of `value` to `ProductionReport::copied_bytes`.
    fn note_copied<T: Run>(&mut self, value: &T, units: usize) {
        if let ContextStack::Production { copied, .. } = &mut self.stack {
            let bytes = units.saturating_mul(value.width());
            **copied = copied.saturating_add(bytes as u64);
        }
    }

    /// A counted copy of part of `value`, with room for `additional` more units.
    fn copy_of<T: Run>(
        &mut self,
        value: &T,
        start: usize,
        end: usize,
        additional: usize,
    ) -> Result<Rc<T>, VmError> {
        #[cfg(all(test, feature = "std"))]
        if NO_MEMORY.with(core::cell::Cell::get) {
            return Err(VmError::AllocationFailure);
        }
        let (copy, copied) = value.copy_range(start, end, additional)?;
        self.note_copied(value, copied);
        Ok(Rc::new(copy))
    }

    /// Runs `eq[T]`, or an operation on a sequence, on the values of the conformance
    /// executor as they are: the shared form would have to be made for each call. It
    /// gives `false`, and does nothing, for any other primitive and for the production
    /// executor.
    fn value_items(&mut self) -> Result<bool, VmError> {
        let ContextStack::Conformance(stack) = &mut self.stack else {
            return Ok(false);
        };
        match &self.definition.key {
            PrimKey::Eq(_) => {
                let (right, left) = (pop_whole(stack)?, pop_whole(stack)?);
                let equal =
                    compare_data(core::slice::from_ref(&left), core::slice::from_ref(&right))?;
                push_reserved(stack, Slot::Value(Value::Bool(equal)))?;
            }
            PrimKey::Seq(op, DataType::Int) => whole_items::<i64>(stack, *op, &DataType::Int)?,
            PrimKey::Seq(op, DataType::Bool) => whole_items::<bool>(stack, *op, &DataType::Bool)?,
            PrimKey::Seq(op, element) => whole_items::<Value>(stack, *op, element)?,
            _ => return Ok(false),
        }
        Ok(true)
    }

    /// Pops the fields of a node, `count` of them with the last on top, and
    /// pushes the node.
    fn make_node(&mut self, name: Arc<str>, case: u32, count: usize) -> Result<(), VmError> {
        match &mut self.stack {
            ContextStack::Conformance(stack) => {
                let base = stack.len().checked_sub(count).ok_or(VmError::StackFault)?;
                let fields = stack
                    .drain(base..)
                    .map(|slot| match slot {
                        Slot::Value(value) => Ok(value),
                        Slot::WorldMarker => Err(VmError::ResourceFault),
                    })
                    .collect::<Result<_, _>>()?;
                let node = Node::new(name, case, fields);
                push_reserved(stack, Slot::Value(Value::Node(Arc::new(node))))
            }
            ContextStack::Production { stack, floor, .. } => {
                let base = stack.len().checked_sub(count).ok_or(VmError::StackFault)?;
                if base < *floor {
                    return Err(VmError::StackFault);
                }
                let mut fields = Vec::new();
                reserve(&mut fields, count)?;
                fields.extend(stack.drain(base..));
                let node = ProdNode { name, case, fields };
                push_reserved(stack, ProdSlot::Node(Rc::new(node)))
            }
        }
    }

    /// Pops a node and pushes the index of its case.
    fn push_case(&mut self) -> Result<(), VmError> {
        let case = match self.pop_node()? {
            PoppedNode::Conformance(node) => node.case,
            PoppedNode::Production(node) => node.case,
        };
        self.push_int(i64::from(case))
    }

    /// Pops a node of `case`, or a primitive fault, and pushes a field of it,
    /// shared with it.
    fn push_field(&mut self, case: u32, field: usize) -> Result<(), VmError> {
        fn field_of<T: Clone>(right: bool, fields: &[T], field: usize) -> Result<T, VmError> {
            fields
                .get(field)
                .filter(|_| right)
                .cloned()
                .ok_or(VmError::PrimitiveFault)
        }
        match (self.pop_node()?, &mut self.stack) {
            (PoppedNode::Conformance(node), ContextStack::Conformance(stack)) => {
                let value = field_of(node.case == case, &node.fields, field)?;
                push_reserved(stack, Slot::Value(value))
            }
            (PoppedNode::Production(node), ContextStack::Production { stack, .. }) => {
                let value = field_of(node.case == case, &node.fields, field)?;
                // The node goes first, so that a field of one held once is
                // held once, unless the node waits to be freed (`garbage.rs`).
                drop(node);
                push_reserved(stack, value)
            }
            _ => Err(VmError::TypeFault),
        }
    }

    /// Pops a value and a node of `case`, or a primitive fault, and pushes the
    /// node with that value as a field. A node held elsewhere too is copied.
    fn put_field(&mut self, case: u32, field: usize) -> Result<(), VmError> {
        if let ContextStack::Conformance(stack) = &mut self.stack {
            let (Some(Slot::Value(value)), Some(Slot::Value(Value::Node(node)))) =
                (stack.pop(), stack.pop())
            else {
                return Err(VmError::TypeFault);
            };
            let mut fields = node.fields.clone();
            *fields
                .get_mut(field)
                .filter(|_| node.case == case)
                .ok_or(VmError::PrimitiveFault)? = value;
            let node = Node::new(Arc::clone(&node.name), case, fields);
            return push_reserved(stack, Slot::Value(Value::Node(Arc::new(node))));
        }
        let value = self.pop_slot()?;
        let PoppedNode::Production(mut node) = self.pop_node()? else {
            return Err(VmError::TypeFault);
        };
        if node.case != case || field >= node.fields.len() {
            return Err(VmError::PrimitiveFault);
        }
        if let Some(node) = Rc::get_mut(&mut node) {
            node.fields[field] = value;
        } else {
            let length = node.fields.len();
            let mut fields = Vec::new();
            reserve(&mut fields, length)?;
            fields.extend_from_slice(&node.fields);
            fields[field] = value;
            if let ContextStack::Production { copied, .. } = &mut self.stack {
                let bytes = length.saturating_mul(ITEM_BYTES);
                **copied = copied.saturating_add(bytes as u64);
            }
            node = Rc::new(ProdNode {
                name: Arc::clone(&node.name),
                case,
                fields,
            });
        }
        self.push_slot(ProdSlot::Node(node))
    }

    /// Pops a node as it is held, without converting it.
    fn pop_node(&mut self) -> Result<PoppedNode, VmError> {
        match &mut self.stack {
            ContextStack::Conformance(stack) => match stack.pop().ok_or(VmError::StackFault)? {
                Slot::Value(Value::Node(node)) => Ok(PoppedNode::Conformance(node)),
                Slot::Value(_) => Err(VmError::TypeFault),
                Slot::WorldMarker => Err(VmError::ResourceFault),
            },
            ContextStack::Production { .. } => match self.pop_slot()? {
                ProdSlot::Node(node) => Ok(PoppedNode::Production(node)),
                slot => Err(wrong_operand(&slot)),
            },
        }
    }

    /// Pops one of the handler's own operands. The conformance executor's
    /// becomes a value held once at every level.
    fn pop_slot(&mut self) -> Result<ProdSlot, VmError> {
        match &mut self.stack {
            ContextStack::Conformance(stack) => match stack.pop().ok_or(VmError::StackFault)? {
                Slot::Value(value) => share_data(value).ok_or(VmError::TypeFault),
                Slot::WorldMarker => Err(VmError::ResourceFault),
            },
            ContextStack::Production { stack, floor, .. } if stack.len() > *floor => {
                stack.pop().ok_or(VmError::StackFault)
            }
            ContextStack::Production { .. } => Err(VmError::StackFault),
        }
    }

    /// Whether the two operands of `eq` are equal, on the production executor;
    /// `value_items` compares the conformance executor's.
    fn compare_operands(&self) -> Result<bool, VmError> {
        match &self.stack {
            ContextStack::Production { stack, floor, .. } => match &stack[*floor..] {
                [left, right] => left.data_eq(right),
                _ => Err(VmError::StackFault),
            },
            ContextStack::Conformance(_) => Err(VmError::StackFault),
        }
    }

    /// Pushes a data value.
    fn push_slot(&mut self, slot: ProdSlot) -> Result<(), VmError> {
        match &mut self.stack {
            ContextStack::Conformance(stack) => {
                let value = unshare_data(slot).ok_or(VmError::TypeFault)?;
                push_reserved(stack, Slot::Value(value))
            }
            ContextStack::Production { stack, .. } => push_reserved(stack, slot),
        }
    }
}

enum PoppedNode {
    Conformance(Arc<Node>),
    Production(Rc<ProdNode>),
}

/// The fault of a handler that finds `slot` where it expects another type.
fn wrong_operand(slot: &ProdSlot) -> VmError {
    match slot {
        ProdSlot::World => VmError::ResourceFault,
        _ => VmError::TypeFault,
    }
}

fn push_reserved<S>(stack: &mut Vec<S>, slot: S) -> Result<(), VmError> {
    reserve(stack, 1)?;
    stack.push(slot);
    Ok(())
}

pub type PrimitiveHandler = for<'a> fn(&mut PrimitiveContext<'a>) -> Result<(), VmError>;

/// How a primitive runs: a function on its operands alone, or one call of
/// the host (`run_io`). A handler has no way to reach the host.
#[derive(Debug, Clone, Copy)]
pub enum PrimitiveBody {
    Pure(PrimitiveHandler),
    Io(IoOp),
}

/// What a primitive takes or gives: a data value of a type, or the `World`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PrimitiveType {
    Data(DataType),
    World,
}

/// One primitive of a registry. The stack below its operands is not its
/// concern: an executor hands it exactly `input`, the last on top, and checks
/// that it left exactly `output`.
#[derive(Debug, Clone)]
pub struct PrimitiveDefinition {
    pub key: PrimKey,
    pub cost: u64,
    pub body: PrimitiveBody,
    pub input: Vec<PrimitiveType>,
    pub output: Vec<PrimitiveType>,
}

#[derive(Clone)]
pub struct PrimitiveRegistry {
    pub version: u64,
    pub definitions: Vec<PrimitiveDefinition>,
    /// The primitives that exist at every type: the definition of a key that
    /// `definitions` does not have, given the declared types of the image, or
    /// `None` for an unknown primitive.
    pub family: fn(&PrimKey, &Declarations) -> Option<PrimitiveDefinition>,
    /// The usage of a registry value, by its tag. A tag that is not here is
    /// linear.
    pub value_tags: &'static [(u64, Usage)],
}

impl PrimitiveRegistry {
    /// The definition of `key` in an image that declares `types`. One in
    /// `definitions` stands before a family's.
    fn find(&self, key: &PrimKey, types: &Declarations) -> Option<PrimitiveDefinition> {
        self.definitions
            .iter()
            .find(|definition| definition.key == *key)
            .cloned()
            .or_else(|| (self.family)(key, types))
    }

    fn value_usage(&self, tag: u64) -> Option<Usage> {
        self.value_tags
            .iter()
            .find(|(value_tag, _)| *value_tag == tag)
            .map(|(_, usage)| *usage)
    }
}
