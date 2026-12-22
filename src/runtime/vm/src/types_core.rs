pub const FORMAT_VERSION: u16 = 1;
pub const GAMMA_VERSION: u64 = 13;
/// The registry tag of an opaque linear value. No primitive takes or makes
/// one: it is the value the rules for linear values other than the `World`
/// are stated and tested with.
pub const LINEAR_TAG: u64 = 1;
/// The registry tag of a `Seq Int` value: each element as eight little-endian
/// bytes of a two's-complement 64-bit integer.
pub const SEQ_INT_TAG: u64 = 2;
/// The registry tag of a `Seq Bool` value: one byte, 0 or 1, per element.
pub const SEQ_BOOL_TAG: u64 = 3;
/// The registry tag of a `Text` value: the text's bytes, one byte each. Every
/// byte string is a canonical text.
pub const TEXT_TAG: u64 = 4;

/// Whether `bytes` is the canonical encoding of a registry value with `tag`.
/// Values with other known tags carry no byte-level invariant here.
pub fn canonical_primitive_bytes(tag: u64, bytes: &[u8]) -> bool {
    match tag {
        // Each element is a little-endian two's-complement i64.
        SEQ_INT_TAG => bytes.len().is_multiple_of(8),
        SEQ_BOOL_TAG => bytes.iter().all(|byte| *byte <= 1),
        // Any bytes are a text, and so are the values of unknown tags here.
        _ => true,
    }
}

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
    Quotation(Quotation),
    PrimitiveValue {
        tag: u64,
        bytes: Vec<u8>,
    },
    /// The `World`, which carries nothing here: its state is the host's.
    /// Only `execute_world` and `execute_production_world` put one on a stack.
    World,
}

#[derive(Debug, Clone, PartialEq, Eq)]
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

impl Value {
    /// Returns the encoded value's declared ownership class.
    pub fn usage(&self, registry: &PrimitiveRegistry) -> Usage {
        match self {
            Self::Quotation(quotation) => quotation.usage(registry),
            Self::PrimitiveValue { tag, .. } => registry.value_usage(*tag).unwrap_or(Usage::Linear),
            Self::World => Usage::Linear,
            Self::Int(_) | Self::Bool(_) | Self::Bytes(_) => Usage::Many,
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
    Primitive(String),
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
    UnknownPrimitive(String),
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
    pub word: String,
    pub pc: usize,
    pub image_version: u64,
    pub primitive: Option<String>,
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

pub struct PrimitiveContext<'a> {
    stack: &'a mut Vec<Slot>,
}

impl PrimitiveContext<'_> {
    pub fn pop_int(&mut self) -> Result<i64, VmError> {
        pop_int_from(self.stack)
    }

    pub fn push_int(&mut self, value: i64) -> Result<(), VmError> {
        reserve(self.stack, 1)?;
        self.stack.push(Slot::Value(Value::Int(value)));
        Ok(())
    }

    pub fn push_bool(&mut self, value: bool) -> Result<(), VmError> {
        reserve(self.stack, 1)?;
        self.stack.push(Slot::Value(Value::Bool(value)));
        Ok(())
    }

    pub fn pop_bool(&mut self) -> Result<bool, VmError> {
        match self.stack.pop().ok_or(VmError::StackFault)? {
            Slot::Value(Value::Bool(value)) => Ok(value),
            Slot::Value(_) => Err(VmError::TypeFault),
            Slot::WorldMarker => Err(VmError::ResourceFault),
        }
    }

    /// Pops a registry value with `tag`, returning its canonical bytes.
    pub fn pop_primitive(&mut self, tag: u64) -> Result<Vec<u8>, VmError> {
        match self.stack.pop().ok_or(VmError::StackFault)? {
            Slot::Value(Value::PrimitiveValue { tag: found, bytes }) if found == tag => Ok(bytes),
            Slot::Value(_) => Err(VmError::TypeFault),
            Slot::WorldMarker => Err(VmError::ResourceFault),
        }
    }

    pub fn push_primitive(&mut self, tag: u64, bytes: Vec<u8>) -> Result<(), VmError> {
        reserve(self.stack, 1)?;
        self.stack
            .push(Slot::Value(Value::PrimitiveValue { tag, bytes }));
        Ok(())
    }
}

pub type PrimitiveHandler = for<'a> fn(&mut PrimitiveContext<'a>) -> Result<(), VmError>;

/// How a primitive runs: a function on its operands alone, or one call of
/// the host (`run_io`). A handler has no way to reach the host.
#[derive(Clone, Copy)]
pub enum PrimitiveBody {
    Pure(PrimitiveHandler),
    Io(IoOp),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PrimitiveType {
    Int,
    Bool,
    /// `PrimitiveValue` with `SEQ_INT_TAG`.
    IntSeq,
    /// `PrimitiveValue` with `SEQ_BOOL_TAG`.
    BoolSeq,
    /// `PrimitiveValue` with `TEXT_TAG`.
    Text,
    Bytes,
    Quotation,
    World,
    Any,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PrimitiveSignature {
    pub input: &'static [PrimitiveType],
    pub output: &'static [PrimitiveType],
}

#[derive(Clone, Copy)]
pub struct PrimitiveDefinition {
    pub name: &'static str,
    pub cost: u64,
    pub body: PrimitiveBody,
    pub input: &'static [Usage],
    pub output: &'static [Usage],
    pub value_tags: &'static [(u64, Usage)],
}

impl PrimitiveDefinition {
    pub fn signature(&self) -> PrimitiveSignature {
        match self.name {
            "addInt" | "subInt" | "mulInt" | "divInt" | "modInt" => PrimitiveSignature {
                input: &[PrimitiveType::Int, PrimitiveType::Int],
                output: &[PrimitiveType::Int],
            },
            "ltInt" | "eqInt" | "leInt" | "gtInt" | "geInt" => PrimitiveSignature {
                input: &[PrimitiveType::Int, PrimitiveType::Int],
                output: &[PrimitiveType::Bool],
            },
            "andBool" | "orBool" => PrimitiveSignature {
                input: &[PrimitiveType::Bool, PrimitiveType::Bool],
                output: &[PrimitiveType::Bool],
            },
            "notBool" => PrimitiveSignature {
                input: &[PrimitiveType::Bool],
                output: &[PrimitiveType::Bool],
            },
            "intSeqEmpty" => PrimitiveSignature {
                input: &[],
                output: &[PrimitiveType::IntSeq],
            },
            "intSeqLen" => PrimitiveSignature {
                input: &[PrimitiveType::IntSeq],
                output: &[PrimitiveType::Int],
            },
            "intSeqAt" => PrimitiveSignature {
                input: &[PrimitiveType::IntSeq, PrimitiveType::Int],
                output: &[PrimitiveType::Int],
            },
            "intSeqPush" => PrimitiveSignature {
                input: &[PrimitiveType::IntSeq, PrimitiveType::Int],
                output: &[PrimitiveType::IntSeq],
            },
            "intSeqSet" => PrimitiveSignature {
                input: &[
                    PrimitiveType::IntSeq,
                    PrimitiveType::Int,
                    PrimitiveType::Int,
                ],
                output: &[PrimitiveType::IntSeq],
            },
            "boolSeqEmpty" => PrimitiveSignature {
                input: &[],
                output: &[PrimitiveType::BoolSeq],
            },
            "boolSeqLen" => PrimitiveSignature {
                input: &[PrimitiveType::BoolSeq],
                output: &[PrimitiveType::Int],
            },
            "boolSeqAt" => PrimitiveSignature {
                input: &[PrimitiveType::BoolSeq, PrimitiveType::Int],
                output: &[PrimitiveType::Bool],
            },
            "textLen" => PrimitiveSignature {
                input: &[PrimitiveType::Text],
                output: &[PrimitiveType::Int],
            },
            "textAt" => PrimitiveSignature {
                input: &[PrimitiveType::Text, PrimitiveType::Int],
                output: &[PrimitiveType::Int],
            },
            "textSlice" => PrimitiveSignature {
                input: &[PrimitiveType::Text, PrimitiveType::Int, PrimitiveType::Int],
                output: &[PrimitiveType::Text],
            },
            "textConcat" => PrimitiveSignature {
                input: &[PrimitiveType::Text, PrimitiveType::Text],
                output: &[PrimitiveType::Text],
            },
            "textEq" | "textLt" => PrimitiveSignature {
                input: &[PrimitiveType::Text, PrimitiveType::Text],
                output: &[PrimitiveType::Bool],
            },
            "textToBytes" => PrimitiveSignature {
                input: &[PrimitiveType::Text],
                output: &[PrimitiveType::IntSeq],
            },
            "textFromBytes" => PrimitiveSignature {
                input: &[PrimitiveType::IntSeq],
                output: &[PrimitiveType::Text],
            },
            "boolSeqPush" => PrimitiveSignature {
                input: &[PrimitiveType::BoolSeq, PrimitiveType::Bool],
                output: &[PrimitiveType::BoolSeq],
            },
            "boolSeqSet" => PrimitiveSignature {
                input: &[
                    PrimitiveType::BoolSeq,
                    PrimitiveType::Int,
                    PrimitiveType::Bool,
                ],
                output: &[PrimitiveType::BoolSeq],
            },
            "ioReadLine" => PrimitiveSignature {
                input: &[PrimitiveType::World],
                output: &[
                    PrimitiveType::World,
                    PrimitiveType::Text,
                    PrimitiveType::Bool,
                ],
            },
            "ioReadAll" => PrimitiveSignature {
                input: &[PrimitiveType::World],
                output: &[PrimitiveType::World, PrimitiveType::Text],
            },
            "ioWriteOut" | "ioWriteErr" => PrimitiveSignature {
                input: &[PrimitiveType::World, PrimitiveType::Text],
                output: &[PrimitiveType::World],
            },
            "ioArgCount" => PrimitiveSignature {
                input: &[PrimitiveType::World],
                output: &[PrimitiveType::World, PrimitiveType::Int],
            },
            "ioArg" => PrimitiveSignature {
                input: &[PrimitiveType::World, PrimitiveType::Int],
                output: &[
                    PrimitiveType::World,
                    PrimitiveType::Text,
                    PrimitiveType::Bool,
                ],
            },
            "ioReadFile" => PrimitiveSignature {
                input: &[PrimitiveType::World, PrimitiveType::Text],
                output: &[
                    PrimitiveType::World,
                    PrimitiveType::Text,
                    PrimitiveType::Bool,
                ],
            },
            "ioWriteFile" => PrimitiveSignature {
                input: &[
                    PrimitiveType::World,
                    PrimitiveType::Text,
                    PrimitiveType::Text,
                ],
                output: &[PrimitiveType::World, PrimitiveType::Bool],
            },
            _ => PrimitiveSignature {
                input: &[],
                output: &[],
            },
        }
    }
}

#[derive(Clone)]
pub struct PrimitiveRegistry {
    pub version: u64,
    pub definitions: Vec<PrimitiveDefinition>,
    /// Tags of values that no primitive makes or takes. An image or a
    /// starting stack may still hold one, so the registry gives its usage.
    pub opaque_tags: &'static [(u64, Usage)],
}

impl PrimitiveRegistry {
    /// Every value tag of the registry, with its usage.
    fn value_tags(&self) -> impl Iterator<Item = &'static (u64, Usage)> + '_ {
        self.definitions
            .iter()
            .flat_map(|definition| definition.value_tags)
            .chain(self.opaque_tags)
    }

    fn value_usage(&self, tag: u64) -> Option<Usage> {
        self.value_tags()
            .find(|(value_tag, _)| *value_tag == tag)
            .map(|(_, usage)| *usage)
    }
}
