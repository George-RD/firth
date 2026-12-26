// The production executor: a second executor over the same decoded image,
// `Value` type and primitive table as the conformance executor in
// `execute.rs`, built to run programs rather than to be compared step by
// step with the Lean reference.
//
// The conformance executor is the oracle. It recurses natively, copies the
// stack before every instruction so it can roll a failed one back, records a
// trace and allocates a cost record per step. This one resolves words and
// primitives to indices once at load, keeps its frames on a heap stack,
// moves or shares values instead of cloning them, and counts cost as numbers. It is trusted and tested against
// the conformance executor (`tests_production.rs`, and every unit test that
// runs an image, through the cross-check in `execute_diagnostic_entry`). It is
// not proved: the Lean theorems are about the target semantics, which the
// conformance executor is tested against.
//
// A fault is reported with the stack as it was before the faulting
// instruction, as the conformance executor reports it. Instead of copying the
// stack, each instruction validates first and mutates second; a primitive
// whose handler may fail after taking its inputs gets a constant-time guard,
// or its inputs are kept, each a reference count (`run_primitive`).

/// The most frames the production executor holds unless told otherwise:
/// about 32 MiB of frame records. A deeper run stops with
/// `ProductionLimit::Frames`; a call does not use the native stack.
pub const DEFAULT_PRODUCTION_MAX_FRAMES: usize = 1 << 20;

/// The most values the production executor holds on its value stack
/// (including values set aside by `dip`) unless told otherwise: 64 MiB of
/// slots at their final size, not counting the bytes of sequences or
/// composed quotations, which are bounded only by the allocator. A larger
/// stack stops with `ProductionLimit::Stack`. A run measured to that stop
/// peaked at about 68 MB resident, and at about 360 MB when its report
/// writes the final stack out as `Value`s.
pub const DEFAULT_PRODUCTION_MAX_STACK: usize = 1 << 22;

/// The limits of one production run. None of them is a constant of the
/// language: each is an option of the run, and reaching one is a reported
/// stop (`ProductionStatus::Limit`), not a trap. There is no memory limit:
/// see `target-spec.md`, "Production executor".
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ProductionLimits {
    /// The most instructions the run executes. `None` is no limit.
    pub max_steps: Option<u64>,
    /// The most frames (the running one included) held at once.
    pub max_frames: usize,
    /// The most values held on the value stack and by `dip` at once.
    pub max_stack: usize,
}

impl Default for ProductionLimits {
    fn default() -> Self {
        Self {
            max_steps: None,
            max_frames: DEFAULT_PRODUCTION_MAX_FRAMES,
            max_stack: DEFAULT_PRODUCTION_MAX_STACK,
        }
    }
}

/// The limit a production run stopped at.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProductionLimit {
    Steps,
    Frames,
    Stack,
}

impl ProductionLimit {
    /// The stable spelling of this stop.
    pub fn canonical(self) -> &'static str {
        match self {
            Self::Steps => "step-limit",
            Self::Frames => "frame-limit",
            Self::Stack => "stack-limit",
        }
    }
}

/// How a production run ended.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ProductionStatus {
    /// The entry word returned and no linear value was left on the stack.
    Complete,
    /// The run trapped with the same code the conformance executor reports.
    /// `location` is the faulting instruction; it is `None` for a fault found
    /// when a frame or the run ends, and for a refusal before the run starts.
    Trap {
        error: VmError,
        location: Option<TrapLocation>,
    },
    /// The run reached one of its limits before the next instruction.
    Limit(ProductionLimit),
}

/// The cost of a production run, as numbers. `steps`, `total`,
/// `word_entries` and `primitives` are the conformance executor's
/// `CostReport` counters and `kernel` is its `kernel_total()`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ProductionCost {
    pub steps: u64,
    pub total: u64,
    pub kernel: u64,
    pub word_entries: u64,
    pub primitives: u64,
}

/// The result of a production run: no trace and no frames, only the final
/// stack (bottom to top), the status, the cost and how often the host was
/// called.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProductionReport {
    pub status: ProductionStatus,
    pub stack: Vec<Value>,
    pub cost: ProductionCost,
    /// The part of `cost.kernel` that the instruction that faulted was
    /// charged. It is 0 where the fault came before the charge, or when a
    /// frame or the run ended, and says nothing of a run without a fault. The
    /// reference charges only the steps it takes, so its cost is `cost.kernel`
    /// less this.
    pub fault_kernel: u64,
    /// How many times the run called the host.
    pub io_ops: u64,
    /// Bytes of sequences and texts the run copied because they were shared.
    /// When a primitive writes to a value that is held elsewhere too (`set`,
    /// `push`, the lower operand of `concat`) that is all of a text or of a
    /// sequence of one block, and of a longer sequence its last block and, for
    /// `set`, the leaf that it writes to (`chunks.rs`). When `slice` cuts such a
    /// value it is the slice, or of a long one the items at its two ends: of a leaf that
    /// something else holds, so none of an unshared one. A slice that is moved to blocks of
    /// its own, since its first leaf would hide more than one place for 16 items, counts
    /// whole, also where the value was held once. An item that is itself a text, a sequence or
    /// a unit counts as 16 bytes, the size of the reference that is copied.
    /// Copying or reading a value (`DUP`, `PICK`, a literal, a capture) shares it and adds zero,
    /// and so does writing to a value held
    /// once. One that only what waits to be freed
    /// holds too (`garbage.rs`) counts as shared. Not counted: the bytes a
    /// primitive reads or writes to build its result, the lists of captures
    /// and code ranges that `COMPOSE` copies when it extends a shared
    /// quotation (not the bytes the captures hold), the branches of a sequence,
    /// the block of at most a leaf that a `push` moves, a text that is moved
    /// when it grows (amortised by `Vec` growth), and turning the final
    /// stack into `stack`. A measure of copying, not part of the cost model.
    pub copied_bytes: u64,
    /// Test builds only: whether a trap without a location was found when a
    /// frame or the run ended (`leave_frame`, `terminal`), the only places a
    /// trap in a run has no faulting instruction. The cross-check accepts a
    /// missing location only then.
    #[cfg(test)]
    pub(crate) unlocated_at_end: bool,
}

/// A planted defect, for showing that the agreement tests reject a wrong
/// production executor. Only unit tests can set one.
#[cfg(test)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ProductionMutant {
    /// `ROLL n` takes the value one place nearer the top than it should.
    ShallowRoll,
    /// `PUSH_CAPTURE` is charged one kernel step instead of none.
    ChargedCapture,
    /// `PUSH_CAPTURE` moves every capture, even one read again later.
    AlwaysMove,
    /// A tail transfer out of a `dip` body forgets to restore the value set
    /// aside.
    DroppedDipRestore,
    /// The last instruction of a frame that owns linear captures is taken as
    /// a tail transfer, so the frame-end check of those captures is skipped.
    TailOutOfLinear,
    /// An index fault in a sequence or text primitive, or a range fault in
    /// `text.slice`, is reported without its location.
    DroppedFaultLocation,
    /// A text primitive runs with neither its guard nor a copy of its
    /// inputs, so a text fault reports the stack after the handler took
    /// them.
    UnguardedText,
    /// `DUP`, `DROP` or `PICK` of the World marker or a linear value is
    /// reported without its location.
    DroppedResourceLocation,
    /// One other instruction-level resource fault is reported without its
    /// location: planted at one site at a time.
    DroppedSiteLocation(ResourceSite),
    /// `DROP` of a linear value is skipped (no charge, no pop), so the value
    /// is found only when the run ends.
    SkippedLinearDrop,
    /// `IF` checks only the selected branch for linearity, not both.
    SelectedBranchOnly,
    /// A write to a shared sequence or text also changes the other copies of
    /// it that are held in one place.
    WriteThrough(CopySite),
    /// A linear quotation literal, or one from the initial stack, is copied
    /// one level deep, so a linear quotation nested in it stays shared.
    ShallowLiteral,
    /// The inputs of a write to a shared value are not kept for undo, so they
    /// are lost when the bytes cannot be copied.
    LostInputs,
    /// `DUP` and `PICK` copy the bytes of a sequence or text instead of
    /// sharing them. The results stay right, so only the copied bytes show it.
    CopiedBytes,
    /// `IF` keeps the branch it does not run, and with it a count of
    /// everything the branch captures. Only the copied bytes show it.
    KeptBranch,
    /// The fast paths of `int.add`, `int.sub` and `int.mul` wrap where the
    /// primitive faults.
    FastWraps,
    /// The fast paths of `seq.len`, `seq.at`, `seq.set` and `seq.push` take a
    /// sequence of another element type.
    FastAnyElement,
    /// Those of `seq.set` and `seq.push` put in an item of another type.
    FastAnyItem,
    /// The fast paths of `node.case` and `node.get` take a value of another
    /// declared type.
    FastAnyType,
    /// The fast path of `node.get` takes a value of another case.
    FastAnyCase,
    /// The fast paths of `seq.at` and `node.get` do not check the type of what
    /// they read.
    FastAnyResult,
    /// `fault_kernel` is 0 whatever the faulting instruction was charged.
    LostFaultCharge,
    /// A fast path that does not take the operands has already popped one.
    FastTakesOperand,
    /// A primitive keeps the default's fast path when the registry gives it
    /// another handler or another cost.
    FastReplaced,
    /// The step limit is not checked before a fast path.
    FastPastLimit,
    /// What a primitive costs beyond one is not added to the totals.
    LostExtraCost,
}

/// The instruction-level resource faults `DroppedSiteLocation` can plant at.
#[cfg(test)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ResourceSite {
    /// `PUSH_CAPTURE` of a capture already taken.
    TakenCapture,
    /// A linear quotation literal pushed a second time from one origin.
    LinearOrigin,
    /// `IF` with a linear branch.
    LinearIf,
}

/// Where the copies are that `WriteThrough` changes.
#[cfg(test)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum CopySite {
    Stack,
    /// Values set aside by `dip`.
    Dips,
    /// The captures of the running frame and its callers.
    Captures,
    /// The program's literals.
    Literals,
}

/// One stack value inside the production executor. Scalars and sequences are
/// the same data as `Value`; a quotation literal from the image is held as an
/// index instead of a copy of its code, and a quotation built at run time is
/// held as the code ranges and captures it was built from. `export` turns any
/// slot back into the `Value` the conformance executor would hold.
///
/// Texts, sequences and quotations are shared by a reference count, so copying
/// any slot takes constant time, and so does taking an item out of a sequence.
/// They are changed only after `PrimitiveContext::held_once` or `slice`, which
/// make one of its own of a value that another slot or sequence holds too, and a block
/// that two sequences share is copied before it is written to (`chunks.rs`), so no
/// program can tell a shared value from a copied one.
/// The count is `Rc`'s, so a loaded program stays on one thread.
#[derive(Debug, Clone)]
enum ProdSlot {
    Int(i64),
    Bool(bool),
    Bytes(Rc<Vec<u8>>),
    Unit,
    Text(Rc<TextBytes>),
    /// A sequence, whose items are slots that share in the same way.
    Seq(Rc<ProdSeq>),
    /// A value of a declared type, whose fields are slots that share in the
    /// same way.
    Node(Rc<ProdNode>),
    /// An opaque registry value (`Value::PrimitiveValue`): its tag and bytes.
    Prim(Rc<(u64, Vec<u8>)>),
    /// A quotation literal without captures, by its index in `quotes`.
    Quote(u32),
    /// A quotation with captures, or one built by `compose` or `quote`.
    Dyn(Rc<DynQuote>),
    /// The administrative World marker.
    World,
    /// A capture that has been moved out of its frame.
    Taken,
}

/// A quotation as a list of code ranges over its own captures. Each segment
/// reads the captures from `base` on, exactly as `rebase_captures` would
/// renumber them in the conformance executor; segments with no code are left
/// out, since they add nothing to the composed code.
///
/// A quotation that owns a linear capture, its own or one nested in it, is
/// held once: `DUP` and `PICK` refuse it, and its literal is pushed as a new
/// one each time (`unshared`).
#[derive(Debug, Clone)]
struct DynQuote {
    segments: Vec<Segment>,
    captures: Vec<ProdSlot>,
    linear: bool,
}

impl Drop for DynQuote {
    #[inline]
    fn drop(&mut self) {
        drop_slots(&mut self.captures);
    }
}

#[derive(Debug, Clone, Copy)]
struct Segment {
    range: u32,
    base: u32,
}

/// One resolved instruction. Operands are decoded once, at load.
#[derive(Debug, Clone, Copy)]
enum ProdInstr {
    PushInt(i64),
    PushBool(bool),
    PushConst(u32),
    PushQuote(u32),
    /// `last` is set when no later instruction of the same range reads this
    /// capture, so a non-linear value can be moved instead of copied.
    PushCapture {
        index: u32,
        last: bool,
    },
    Dup,
    Drop,
    Swap,
    /// Depths past `u32::MAX` are saturated: no stack is that deep, so both
    /// fault the same way.
    Pick(u32),
    Roll(u32),
    Call,
    Dip,
    Compose,
    Quote,
    If,
    CallWord(u32),
    /// A word the image does not define, by its index in `names`. It faults
    /// only if it is executed, as in the conformance executor.
    UnknownWord(u32),
    Prim(u32),
    /// `Prim` with a fast path (`production_fast.rs`), which leaves the operands
    /// it does not take to `Prim`.
    Fast(FastPrim, u32),
    UnknownPrim(u32),
}

/// A contiguous run of instructions, with the code it was compiled from.
#[derive(Debug, Clone)]
struct ProdRange {
    start: u32,
    end: u32,
    source: alloc::sync::Arc<[Instruction]>,
}

/// A quotation literal: its code range, the quotation it pushes if it has
/// captures, and the literal itself for reporting it as a `Value`.
#[derive(Debug, Clone)]
struct ProdQuote {
    range: u32,
    linear: bool,
    captured: Option<Rc<DynQuote>>,
    value: SharedQuotation,
    /// For one that owns a linear capture, the first such literal with the same
    /// code, by its index in `quotes`: the same origin when it is pushed.
    origin: Option<u32>,
}

/// The compiled code of a program. A run clones it (instructions are plain
/// data and sources are shared), so that a quotation arriving at run time
/// (in the initial stack, or from a primitive) can be compiled into it.
#[derive(Debug, Clone)]
struct ProdCode {
    instrs: Vec<ProdInstr>,
    ranges: Vec<ProdRange>,
    quotes: Vec<ProdQuote>,
    consts: Vec<ProdSlot>,
    names: Vec<String>,
    /// Primitives the image names and the registry does not have.
    unknown: Vec<PrimKey>,
    /// The primitives the code uses, each once.
    prims: Vec<Rc<ProdPrim>>,
    /// Where each is in `prims`, by its spelling. An image has room for tens
    /// of thousands of keys. It is copied only for one that is new to a run.
    prim_index: Rc<alloc::collections::BTreeMap<String, u32>>,
    /// `ProdQuote::origin`, by the digest of the code.
    origins: Rc<alloc::collections::BTreeMap<[u8; DIGEST_BYTES], u32>>,
    /// `ProductionMutant::ShallowLiteral`.
    #[cfg(test)]
    shallow: bool,
    /// `ProductionProgram::without_fast_paths`.
    #[cfg(test)]
    no_fast_paths: bool,
}

/// A copy of `slot` that shares nothing linear: every quotation in it that
/// owns a linear capture is a new one, since the frame that runs it marks the
/// linear captures it has taken. The rest is shared. It is for literals and
/// values from outside the run, whose nesting `MAX_NESTING` bounds.
fn unshared(slot: &ProdSlot) -> Result<ProdSlot, VmError> {
    Ok(match slot {
        ProdSlot::Dyn(quote) if quote.linear => {
            let mut copy = quote.copied(0, 0)?;
            for (slot, own) in quote.captures.iter().zip(&mut copy.captures) {
                *own = unshared(slot)?;
            }
            // One step can copy many of these boxes, one in the other.
            memory_counted(SMALL_PER_STEP)?;
            ProdSlot::Dyn(Rc::new(copy))
        }
        slot => slot.clone(),
    })
}

impl DynQuote {
    /// A copy with room for more segments and captures.
    fn copied(&self, segments: usize, captures: usize) -> Result<Self, VmError> {
        let (own_segments, own_captures) = (self.segments.len(), self.captures.len());
        Ok(Self {
            segments: copy_items(&self.segments, 0, own_segments, own_segments + segments)?,
            captures: copy_items(&self.captures, 0, own_captures, own_captures + captures)?,
            linear: self.linear,
        })
    }
}

/// How a primitive's inputs survive a handler that fails after taking them.
///
/// Inputs can always be kept for undo, since that is a reference count each.
/// But then every payload is held twice, and a handler that writes to its
/// first input would have to copy it. So a default handler that writes keeps
/// its inputs only if that input is shared already; when it is held once, the
/// guard rules the failure out before the call instead (`run_primitive`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PrimGuard {
    /// The inputs are kept: a handler that is not the default registry's, or
    /// a default one that builds a new value or takes only scalars.
    KeepInputs,
    /// The default handler cannot fail once its inputs are validated.
    Infallible,
    /// The default `eq`: fails only for want of memory, before it takes its
    /// inputs.
    Untaken,
    /// The default `seq.at`, `seq.set` or `text.at`: fails only
    /// on an index outside the sequence or text (first input), which is
    /// checked before the call.
    Index { writes: bool },
    /// The default `seq.push`: fails only if the sequence cannot grow by one
    /// item, which is reserved before the call.
    Reserve,
    /// The default `text.slice` or `seq.slice`: fails only unless `0 <= start <= end <=
    /// length` (the second and third inputs against the first), which is
    /// checked before the call.
    Range,
    /// The default `node.get` or `node.put`: fails only on a node of another
    /// case, which is checked before the call.
    Case { case: u32, writes: bool },
    /// The default `text.concat` or `seq.concat`: fails only if the lower
    /// operand cannot grow by the length of the upper one, which is reserved before the call.
    Append,
}

impl PrimGuard {
    /// Whether the handler writes to its first input, and so copies it, which
    /// can fail, when that input is shared.
    fn writes(self) -> bool {
        match self {
            Self::KeepInputs | Self::Infallible | Self::Untaken => false,
            Self::Index { writes } | Self::Case { writes, .. } => writes,
            Self::Reserve | Self::Range | Self::Append => true,
        }
    }
}

#[derive(Debug, Clone)]
struct ProdPrim {
    definition: PrimitiveDefinition,
    guard: PrimGuard,
    fast: Option<FastPrim>,
}

#[derive(Debug, Clone)]
struct ProdWord {
    name: String,
    range: u32,
}

/// The range that `quote` gives a quotation: `PUSH_CAPTURE 0`.
const QUOTE_RANGE: u32 = 0;

/// An image loaded for the production executor: checked once, with words and
/// primitives resolved to indices. It can run any number of times.
pub struct ProductionProgram {
    image_version: u64,
    words: Vec<ProdWord>,
    /// What a `PRIM` is looked up in when it is compiled.
    registry: PrimitiveRegistry,
    /// The default registry, which says what `prim_guard` knows.
    defaults: PrimitiveRegistry,
    /// The declared types of the image.
    types: Declarations,
    tags: &'static [(u64, Usage)],
    code: ProdCode,
}

/// Runs `entry` of `image` on the production executor. A refusal before the
/// run (an image, entry or initial stack the conformance executor would also
/// refuse) is a `Trap` with an empty stack and no cost, as there.
/// A run that memory ends has an empty stack too, here and in the two functions
/// below: there is no memory to write it out in.
pub fn execute_production(
    image: &Image,
    entry: &str,
    initial_stack: Vec<Value>,
    registry: &PrimitiveRegistry,
    limits: ProductionLimits,
) -> ProductionReport {
    match ProductionProgram::load(image, registry) {
        Ok(program) => program.run_reporting(
            entry,
            initial_stack,
            limits,
            None,
            ReportStack::UnlessOutOfMemory,
            #[cfg(test)]
            None,
        ),
        Err(error) => refused(error),
    }
}

/// Runs a program on the production executor: `entry` starts with the
/// `World` alone on the stack, and every I/O primitive it runs is an effect
/// of `host`. As with `execute_world`, the caller checks the stack it ends
/// with and calls `Host::finish`.
pub fn execute_production_world(
    image: &Image,
    entry: &str,
    registry: &PrimitiveRegistry,
    limits: ProductionLimits,
    host: &mut dyn Host,
) -> ProductionReport {
    match ProductionProgram::load(image, registry) {
        Ok(program) => program.run_reporting(
            entry,
            vec![Value::World],
            limits,
            Some(host),
            ReportStack::UnlessOutOfMemory,
            #[cfg(test)]
            None,
        ),
        Err(error) => refused(error),
    }
}

/// `execute_production_world` for a caller that reads the stack of a run
/// that completes as a program does, with the `World` and at most an `Int`
/// above it. Any other run reports an empty one. Values on a stack share their bytes and the report's
/// do not, so the stack such a run stops with can need far more memory
/// written out than the run did.
pub fn execute_production_program(
    image: &Image,
    entry: &str,
    registry: &PrimitiveRegistry,
    limits: ProductionLimits,
    host: &mut dyn Host,
) -> ProductionReport {
    match ProductionProgram::load(image, registry) {
        Ok(program) => program.run_reporting(
            entry,
            vec![Value::World],
            limits,
            Some(host),
            ReportStack::IfComplete,
            #[cfg(test)]
            None,
        ),
        Err(error) => refused(error),
    }
}

/// When a report has the stack that the run left.
#[derive(Clone, Copy, PartialEq, Eq)]
enum ReportStack {
    Always,
    UnlessOutOfMemory,
    IfComplete,
}

fn refused(error: VmError) -> ProductionReport {
    ProductionReport {
        status: ProductionStatus::Trap {
            error,
            location: None,
        },
        stack: Vec::new(),
        cost: ProductionCost::default(),
        fault_kernel: 0,
        io_ops: 0,
        copied_bytes: 0,
        #[cfg(test)]
        unlocated_at_end: false,
    }
}

impl ProductionProgram {
    /// Checks `image` exactly as the conformance executor does before a run
    /// and compiles it for `registry`.
    pub fn load(image: &Image, registry: &PrimitiveRegistry) -> Result<Self, VmError> {
        validate_image(image)?;
        if registry.version != image.gamma_version {
            return Err(VmError::UnsupportedGamma(registry.version));
        }
        let mut program = Self {
            image_version: image.image_version,
            words: Vec::new(),
            registry: registry.clone(),
            defaults: default_registry(),
            types: image.types.clone(),
            tags: registry.value_tags,
            code: ProdCode::empty(),
        };
        program.words = image
            .words
            .iter()
            .map(|word| ProdWord {
                name: word.name.clone(),
                range: 0,
            })
            .collect();
        let mut code = ProdCode::empty();
        let quote_code = [Instruction {
            op: Op::PushCapture,
            operand: Some(Operand::Capture(0)),
        }];
        let range = code.compile(&quote_code, &program);
        debug_assert_eq!(range, QUOTE_RANGE);
        for (index, word) in image.words.iter().enumerate() {
            program.words[index].range = code.compile(&word.code, &program);
        }
        program.code = code;
        Ok(program)
    }

    /// Runs `entry` with a bottom-to-top initial stack.
    pub fn run(
        &self,
        entry: &str,
        initial_stack: Vec<Value>,
        limits: ProductionLimits,
    ) -> ProductionReport {
        self.run_configured(
            entry,
            initial_stack,
            limits,
            None,
            #[cfg(test)]
            None,
        )
    }

    /// Runs `entry` with the `World` alone on the stack, over `host`.
    pub fn run_world(
        &self,
        entry: &str,
        limits: ProductionLimits,
        host: &mut dyn Host,
    ) -> ProductionReport {
        self.run_configured(
            entry,
            vec![Value::World],
            limits,
            Some(host),
            #[cfg(test)]
            None,
        )
    }

    /// With a host, `initial_stack` may hold the `World`; without one it may
    /// not, as in `conformance_diagnostic_entry`.
    fn run_configured(
        &self,
        entry: &str,
        initial_stack: Vec<Value>,
        limits: ProductionLimits,
        host: Option<&mut dyn Host>,
        #[cfg(test)] mutant: Option<ProductionMutant>,
    ) -> ProductionReport {
        self.run_reporting(
            entry,
            initial_stack,
            limits,
            host,
            ReportStack::Always,
            #[cfg(test)]
            mutant,
        )
    }

    fn run_reporting(
        &self,
        entry: &str,
        initial_stack: Vec<Value>,
        limits: ProductionLimits,
        host: Option<&mut dyn Host>,
        report_stack: ReportStack,
        #[cfg(test)] mutant: Option<ProductionMutant>,
    ) -> ProductionReport {
        // Dropped before the stack is written out, or after all that a run made that stops
        // sooner, so nothing waits when it has ended.
        let deferring = Deferring::start();
        let Ok(word) = self
            .words
            .binary_search_by(|word| word.name.as_bytes().cmp(entry.as_bytes()))
        else {
            return refused(VmError::UnknownWord(String::from(entry)));
        };
        if let Err(error) = validate_initial_stack(&initial_stack, &self.types) {
            return refused(error);
        }
        let mut no_world = ScriptedHost::default();
        let host = match host {
            Some(host) => host,
            None if initial_stack.iter().any(value_contains_world) => {
                return refused(VmError::WorldValue);
            }
            None => &mut no_world,
        };
        let mut code = self.code.clone();
        #[cfg(test)]
        {
            code.shallow = mutant == Some(ProductionMutant::ShallowLiteral);
            if mutant == Some(ProductionMutant::FastReplaced) {
                code.fast_by_name();
            }
        }
        let keeps_freed = KeepsFreed::start();
        let mut stack = Vec::new();
        if reserve(&mut stack, initial_stack.len()).is_err() {
            return refused(VmError::AllocationFailure);
        }
        for value in initial_stack {
            stack.push(code.import(value, self));
        }
        let range = &code.ranges[self.words[word].range as usize];
        let root = ProdFrame {
            pc: range.start,
            start: range.start,
            end: range.end,
            word: word as u32,
            segment: 0,
            flags: 0,
            quote: None,
        };
        let mut machine = ProdMachine {
            program: self,
            code,
            stack,
            dips: Vec::new(),
            frames: Vec::new(),
            current: root,
            host,
            io_ops: 0,
            cost: StepCounts::default(),
            kernel_before: 0,
            fault_kernel: 0,
            max_steps: limits.max_steps.unwrap_or(u64::MAX),
            pause: 0,
            max_frames: limits.max_frames,
            max_stack: limits.max_stack,
            linear_origins: Vec::new(),
            undo: Vec::new(),
            copied_bytes: 0,
            #[cfg(test)]
            mutant,
            #[cfg(test)]
            kept: Vec::new(),
            #[cfg(test)]
            unlocated_at_end: false,
        };
        // The root frame counts against the frame budget, so a budget of
        // zero frames stops the run before its first instruction.
        let status = if machine.max_frames == 0 {
            ProductionStatus::Limit(ProductionLimit::Frames)
        } else if machine.stack.len() > machine.max_stack {
            ProductionStatus::Limit(ProductionLimit::Stack)
        } else {
            match machine.run() {
                Ok(()) => {
                    let status = machine.terminal();
                    #[cfg(test)]
                    {
                        machine.unlocated_at_end = matches!(status, ProductionStatus::Trap { .. });
                    }
                    status
                }
                Err(Halt::Trap(trap)) => {
                    let (error, location) = *trap;
                    ProductionStatus::Trap { error, location }
                }
                Err(Halt::Limit(limit)) => ProductionStatus::Limit(limit),
            }
        };
        let mut stack = core::mem::take(&mut machine.stack);
        let reported = match report_stack {
            ReportStack::Always => true,
            ReportStack::UnlessOutOfMemory => !matches!(
                status,
                ProductionStatus::Trap {
                    error: VmError::AllocationFailure | VmError::HostError(HostError::Allocation),
                    ..
                }
            ),
            // Any other stack is not a program's, and may be too large to write out.
            ReportStack::IfComplete => {
                status == ProductionStatus::Complete
                    && matches!(
                        stack.as_slice(),
                        [ProdSlot::World] | [ProdSlot::World, ProdSlot::Int(_)]
                    )
            }
        };
        if !reported {
            stack = Vec::new();
        }
        // Their memory is needed to write the stack out.
        machine.frames = Vec::new();
        machine.dips = Vec::new();
        // From here on a drop frees all, but in a run inside another.
        free_all();
        drop(deferring);
        drop(keeps_freed);
        let stack = stack
            .into_iter()
            .map(|slot| {
                let value = machine.code.export(slot);
                #[cfg(test)]
                assert!(!waits(), "a value that was written out is still held");
                value
            })
            .collect();
        ProductionReport {
            status,
            stack,
            cost: machine.cost.report(),
            fault_kernel: machine.fault_kernel,
            io_ops: machine.io_ops,
            copied_bytes: machine.copied_bytes,
            #[cfg(test)]
            unlocated_at_end: machine.unlocated_at_end,
        }
    }

    fn tag_usage(&self, tag: u64) -> Usage {
        self.tags
            .iter()
            .find(|(known, _)| *known == tag)
            .map_or(Usage::Linear, |(_, usage)| *usage)
    }

    fn slot_usage(&self, code: &ProdCode, slot: &ProdSlot) -> Usage {
        match slot {
            ProdSlot::Int(_)
            | ProdSlot::Bool(_)
            | ProdSlot::Bytes(_)
            | ProdSlot::Unit
            | ProdSlot::Text(_)
            | ProdSlot::Seq(_)
            | ProdSlot::Node(_)
            | ProdSlot::Taken => Usage::Many,
            ProdSlot::Prim(value) => self.tag_usage(value.0),
            ProdSlot::Quote(id) => {
                if code.quotes[*id as usize].linear {
                    Usage::Linear
                } else {
                    Usage::Many
                }
            }
            ProdSlot::Dyn(quote) => {
                if quote.linear {
                    Usage::Linear
                } else {
                    Usage::Many
                }
            }
            ProdSlot::World => Usage::Linear,
        }
    }

    /// `Value::usage`, with registry tags looked up in the loaded table.
    fn value_usage(&self, value: &Value) -> Usage {
        match value {
            Value::Int(_)
            | Value::Bool(_)
            | Value::Bytes(_)
            | Value::Unit
            | Value::Text(_)
            | Value::Seq(_)
            | Value::Node(_) => Usage::Many,
            Value::PrimitiveValue { tag, .. } => self.tag_usage(*tag),
            Value::World => Usage::Linear,
            Value::Quotation(quotation) => {
                quotation.captures.iter().fold(Usage::Many, |usage, value| {
                    usage.meet(self.value_usage(value))
                })
            }
        }
    }
}

/// Whether `definition` runs the default registry's own handler for its name,
/// on the same types. Only then is anything known about the handler.
fn is_default(
    definition: &PrimitiveDefinition,
    types: &Declarations,
    defaults: &PrimitiveRegistry,
) -> bool {
    defaults
        .find(&definition.key, types)
        .is_some_and(|default| {
            matches!(
                (default.body, definition.body),
                (PrimitiveBody::Pure(default), PrimitiveBody::Pure(own))
                    if core::ptr::fn_addr_eq(default, own)
            ) && default.input == definition.input
                && default.output == definition.output
        })
}

/// Chooses how a primitive's inputs survive a failing handler. An I/O
/// primitive has no handler and no guard: see `run_io`. Only a default
/// handler gets a constant-time guard; anything else is treated as unknown.
fn prim_guard(definition: &PrimitiveDefinition, is_default: bool) -> PrimGuard {
    if !is_default {
        return PrimGuard::KeepInputs;
    }
    match &definition.key {
        PrimKey::Seq(SeqOp::Len, _) => PrimGuard::Infallible,
        PrimKey::Seq(op @ (SeqOp::At | SeqOp::Set), _) => PrimGuard::Index {
            writes: *op == SeqOp::Set,
        },
        PrimKey::Seq(SeqOp::Push, _) => PrimGuard::Reserve,
        PrimKey::Text(TextOp::Len | TextOp::Lt) => PrimGuard::Infallible,
        // What it keeps while it compares grows with the values.
        PrimKey::Eq(_) => PrimGuard::Untaken,
        PrimKey::Text(TextOp::At) => PrimGuard::Index { writes: false },
        PrimKey::Text(TextOp::Slice) | PrimKey::Seq(SeqOp::Slice, _) => PrimGuard::Range,
        PrimKey::Text(TextOp::Concat) | PrimKey::Seq(SeqOp::Concat, _) => PrimGuard::Append,
        PrimKey::Node(op @ (NodeOp::Get(_) | NodeOp::Put(_)), _, case) => PrimGuard::Case {
            case: *case,
            writes: matches!(op, NodeOp::Put(_)),
        },
        PrimKey::CaseOf(_) => PrimGuard::Infallible,
        // `text.to-bytes` and `text.from-bytes` build a new value of the size of
        // their input, so either can fail to allocate after taking it, as `node.make` can, and
        // `text.from-bytes` also faults on an element outside 0 to 255. Every
        // other default handler takes only scalars.
        _ => PrimGuard::KeepInputs,
    }
}

impl ProdCode {
    fn empty() -> Self {
        Self {
            instrs: Vec::new(),
            ranges: Vec::new(),
            quotes: Vec::new(),
            consts: Vec::new(),
            names: Vec::new(),
            unknown: Vec::new(),
            prims: Vec::new(),
            prim_index: Rc::default(),
            origins: Rc::default(),
            #[cfg(test)]
            shallow: false,
            #[cfg(test)]
            no_fast_paths: false,
        }
    }

    /// Compiles one code vector into a new range. Nested quotation literals
    /// get ranges of their own first, so each range is contiguous.
    fn compile(&mut self, source: &[Instruction], program: &ProductionProgram) -> u32 {
        let mut body = Vec::with_capacity(source.len());
        for (pc, instruction) in source.iter().enumerate() {
            body.push(self.compile_instruction(source, pc, instruction, program));
        }
        let start = self.instrs.len() as u32;
        self.instrs.extend(body);
        let end = self.instrs.len() as u32;
        self.ranges.push(ProdRange {
            start,
            end,
            source: alloc::sync::Arc::from(source),
        });
        (self.ranges.len() - 1) as u32
    }

    fn compile_instruction(
        &mut self,
        source: &[Instruction],
        pc: usize,
        instruction: &Instruction,
        program: &ProductionProgram,
    ) -> ProdInstr {
        let depth = |operand: Option<&Operand>| match operand {
            Some(Operand::Depth(depth)) => u32::try_from(*depth).unwrap_or(u32::MAX),
            _ => u32::MAX,
        };
        match instruction.op {
            Op::PushLiteral => match instruction.operand.as_ref() {
                Some(Operand::Literal(Value::Int(value))) => ProdInstr::PushInt(*value),
                Some(Operand::Literal(Value::Bool(value))) => ProdInstr::PushBool(*value),
                Some(Operand::Literal(value)) => {
                    let slot = self.import(value.clone(), program);
                    self.consts.push(slot);
                    ProdInstr::PushConst((self.consts.len() - 1) as u32)
                }
                // `validate_image` refuses a literal without its operand.
                _ => ProdInstr::PushConst(u32::MAX),
            },
            Op::PushQuote => match instruction.operand.as_ref() {
                Some(Operand::Quote(quotation)) => {
                    ProdInstr::PushQuote(self.quotation(quotation.clone(), program))
                }
                _ => ProdInstr::PushQuote(u32::MAX),
            },
            Op::PushCapture => {
                let index = match instruction.operand.as_ref() {
                    Some(Operand::Capture(index)) => *index,
                    _ => u64::MAX,
                };
                let last = !source[pc + 1..].iter().any(|later| {
                    later.op == Op::PushCapture
                        && matches!(
                            later.operand.as_ref(),
                            Some(Operand::Capture(other)) if *other == index
                        )
                });
                ProdInstr::PushCapture {
                    index: u32::try_from(index).unwrap_or(u32::MAX),
                    last,
                }
            }
            Op::Dup => ProdInstr::Dup,
            Op::Drop => ProdInstr::Drop,
            Op::Swap => ProdInstr::Swap,
            Op::Pick => ProdInstr::Pick(depth(instruction.operand.as_ref())),
            Op::Roll => ProdInstr::Roll(depth(instruction.operand.as_ref())),
            Op::Call => ProdInstr::Call,
            Op::Dip => ProdInstr::Dip,
            Op::Compose => ProdInstr::Compose,
            Op::Quote => ProdInstr::Quote,
            Op::If => ProdInstr::If,
            Op::CallWord => {
                let name = match instruction.operand.as_ref() {
                    Some(Operand::Word(name)) => name.as_str(),
                    _ => "",
                };
                let found = program
                    .words
                    .binary_search_by(|word| word.name.as_bytes().cmp(name.as_bytes()))
                    .ok();
                match found {
                    Some(index) => ProdInstr::CallWord(index as u32),
                    None => ProdInstr::UnknownWord(self.name(name)),
                }
            }
            Op::Prim => {
                let key = match instruction.operand.as_ref() {
                    Some(Operand::Primitive(key)) => key,
                    // `validate_image` refuses a `PRIM` without its operand.
                    _ => return ProdInstr::UnknownPrim(u32::MAX),
                };
                let spelling = key.to_string();
                if let Some(index) = self.prim_index.get(&spelling) {
                    return self.prim_instr(*index);
                }
                match program.registry.find(key, &program.types) {
                    Some(definition) => {
                        let default = is_default(&definition, &program.types, &program.defaults);
                        let guard = prim_guard(&definition, default);
                        // A fast path charges one.
                        let fast = (default && definition.cost == 1)
                            .then(|| FastPrim::of(&definition.key))
                            .flatten();
                        let index = self.prims.len() as u32;
                        self.prims.push(Rc::new(ProdPrim {
                            definition,
                            guard,
                            fast,
                        }));
                        Rc::make_mut(&mut self.prim_index).insert(spelling, index);
                        self.prim_instr(index)
                    }
                    None => {
                        self.unknown.push(key.clone());
                        ProdInstr::UnknownPrim((self.unknown.len() - 1) as u32)
                    }
                }
            }
        }
    }

    fn prim_instr(&self, index: u32) -> ProdInstr {
        #[cfg(test)]
        if self.no_fast_paths {
            return ProdInstr::Prim(index);
        }
        match self.prims[index as usize].fast {
            Some(op) => ProdInstr::Fast(op, index),
            None => ProdInstr::Prim(index),
        }
    }

    fn name(&mut self, name: &str) -> u32 {
        self.names.push(String::from(name));
        (self.names.len() - 1) as u32
    }

    /// Compiles a quotation literal into a new `quotes` entry.
    fn quotation(&mut self, quotation: Quotation, program: &ProductionProgram) -> u32 {
        let range = self.compile(&quotation.code, program);
        let captures: Vec<ProdSlot> = quotation
            .captures
            .iter()
            .map(|value| self.import(value.clone(), program))
            .collect();
        let linear = program.value_usage(&Value::quotation(quotation.clone())) == Usage::Linear;
        let captured = (!captures.is_empty()).then(|| {
            Rc::new(DynQuote {
                segments: self.segments_of(range, 0),
                captures,
                linear,
            })
        });
        let id = self.quotes.len() as u32;
        let origin = linear.then(|| {
            let code = sha256(&canonical_code(&quotation.code));
            *Rc::make_mut(&mut self.origins).entry(code).or_insert(id)
        });
        self.quotes.push(ProdQuote {
            range,
            linear,
            captured,
            value: quotation.into(),
            origin,
        });
        id
    }

    /// The production slot for a value.
    fn import(&mut self, value: Value, program: &ProductionProgram) -> ProdSlot {
        match value {
            Value::Bytes(bytes) => ProdSlot::Bytes(Rc::new(bytes)),
            Value::PrimitiveValue { tag, bytes } => ProdSlot::Prim(Rc::new((tag, bytes))),
            Value::World => ProdSlot::World,
            Value::Quotation(quotation) => {
                let id = self.quotation(quotation.into_quotation(), program);
                self.push_quote(id).expect("memory to load a value")
            }
            // `validate_image` and `validate_initial_stack` have checked that
            // what is left is data.
            data => share_data(data).unwrap_or(ProdSlot::Unit),
        }
    }

    /// The slot `PUSH_QUOTE` pushes for literal `id`.
    fn push_quote(&self, id: u32) -> Result<ProdSlot, VmError> {
        let quote = &self.quotes[id as usize];
        Ok(match &quote.captured {
            None => ProdSlot::Quote(id),
            #[cfg(test)]
            Some(captured) if quote.linear && self.shallow => {
                ProdSlot::Dyn(Rc::new((**captured).clone()))
            }
            Some(captured) => unshared(&ProdSlot::Dyn(Rc::clone(captured)))?,
        })
    }

    fn segments_of(&self, range: u32, base: u32) -> Vec<Segment> {
        let code = &self.ranges[range as usize];
        if code.start == code.end {
            Vec::new()
        } else {
            vec![Segment { range, base }]
        }
    }

    /// The `Value` a slot stands for. A quotation is made after the values it
    /// captures, which wait on a stack of our own: they nest as deep as the run
    /// made them.
    fn export(&self, slot: ProdSlot) -> Value {
        struct Open {
            code: Vec<Instruction>,
            rest: alloc::vec::IntoIter<ProdSlot>,
            captures: Vec<Value>,
        }
        let mut open: Vec<Open> = Vec::new();
        let mut slot = slot;
        loop {
            let mut made = match slot {
                ProdSlot::Dyn(quote) => {
                    let mut quote = Rc::unwrap_or_clone(quote);
                    let captures = core::mem::take(&mut quote.captures);
                    open.push(Open {
                        code: self.exported_code(&quote.segments),
                        captures: Vec::with_capacity(captures.len()),
                        rest: captures.into_iter(),
                    });
                    None
                }
                slot => Some(self.export_flat(slot)),
            };
            slot = loop {
                let Some(top) = open.last_mut() else {
                    // Without an open quotation, a value was made.
                    return made.unwrap_or(Value::Unit);
                };
                top.captures.extend(made.take());
                if let Some(next) = top.rest.next() {
                    break next;
                }
                made = open.pop().map(|done| {
                    Value::quotation(Quotation {
                        consumed: vec![false; done.captures.len()],
                        code: done.code,
                        captures: done.captures,
                    })
                });
            };
        }
    }

    /// The code of a quotation in segments, as the conformance executor has it.
    fn exported_code(&self, segments: &[Segment]) -> Vec<Instruction> {
        let mut code = Vec::new();
        for segment in segments {
            let source = &self.ranges[segment.range as usize].source;
            match rebase_captures(source, segment.base as usize) {
                Ok(rebased) => code.extend(rebased),
                Err(_) => code.extend(source.iter().cloned()),
            }
        }
        code
    }

    /// `export` of a slot that is not a quotation made at run time.
    fn export_flat(&self, slot: ProdSlot) -> Value {
        match slot {
            ProdSlot::Bytes(bytes) => Value::Bytes(Rc::unwrap_or_clone(bytes)),
            ProdSlot::Prim(value) => {
                let (tag, bytes) = Rc::unwrap_or_clone(value);
                Value::PrimitiveValue { tag, bytes }
            }
            ProdSlot::World => Value::World,
            ProdSlot::Quote(id) => Value::Quotation(self.quotes[id as usize].value.clone()),
            // What a moved capture leaves behind in the conformance executor.
            // `export` opens a `Dyn` itself.
            ProdSlot::Taken | ProdSlot::Dyn(_) => Value::Bytes(Vec::new()),
            // An item of a sequence is data, so this is never the default.
            data @ (ProdSlot::Int(_)
            | ProdSlot::Bool(_)
            | ProdSlot::Unit
            | ProdSlot::Text(_)
            | ProdSlot::Seq(_)
            | ProdSlot::Node(_)) => unshare_data(data).unwrap_or(Value::Unit),
        }
    }
}

/// Frame flags.
const RESTORE_DIP: u8 = 1;
const CHECK_LINEAR: u8 = 2;

/// One frame of the heap frame stack. `pc` runs from `start` to `end` over
/// the current range; a composed quotation moves on to its next segment.
struct ProdFrame {
    pc: u32,
    start: u32,
    end: u32,
    /// The word the code is attributed to.
    word: u32,
    segment: u32,
    flags: u8,
    quote: Option<Rc<DynQuote>>,
}

/// Why a run stopped. A trap is boxed so that the result of every
/// instruction stays small.
enum Halt {
    Trap(alloc::boxed::Box<(VmError, Option<TrapLocation>)>),
    Limit(ProductionLimit),
}

/// Out of the way of the instructions, which rarely trap.
#[cold]
fn trap_at(error: VmError, location: Option<TrapLocation>) -> Halt {
    Halt::Trap(alloc::boxed::Box::new((error, location)))
}

/// What a run counts, from which `ProductionCost` follows: nearly every
/// instruction costs one, to the target and to the kernel, so only the
/// exceptions are counted beside the steps.
#[derive(Debug, Clone, Copy, Default)]
struct StepCounts {
    steps: u64,
    /// Steps with no kernel cost (`PUSH_CAPTURE`).
    free: u64,
    /// Steps of a primitive that costs nothing.
    unpriced: u64,
    /// What primitives cost beyond one each.
    extra: u64,
    word_entries: u64,
    primitives: u64,
}

impl StepCounts {
    /// Totals stop at `u64::MAX`, as the conformance executor's do.
    fn report(&self) -> ProductionCost {
        let priced = self.steps - self.unpriced;
        ProductionCost {
            steps: self.steps,
            total: priced
                .saturating_add(self.extra)
                .saturating_add(self.word_entries),
            kernel: (priced - self.free).saturating_add(self.extra),
            word_entries: self.word_entries,
            primitives: self.primitives,
        }
    }
}

struct ProdMachine<'p, 'h> {
    program: &'p ProductionProgram,
    code: ProdCode,
    stack: Vec<ProdSlot>,
    /// Values set aside by `dip`, restored when its quotation returns.
    dips: Vec<ProdSlot>,
    /// The callers of `current`, innermost last.
    frames: Vec<ProdFrame>,
    current: ProdFrame,
    host: &'h mut (dyn Host + 'h),
    /// See `ProductionReport::io_ops`.
    io_ops: u64,
    cost: StepCounts,
    /// The kernel cost before the last primitive that does not cost one.
    kernel_before: u64,
    /// See `ProductionReport::fault_kernel`.
    fault_kernel: u64,
    max_steps: u64,
    /// The steps at which `run_to_pause` stops.
    pause: u64,
    max_frames: usize,
    max_stack: usize,
    /// Where each linear quotation literal was pushed, as the conformance
    /// executor's `linear_quotes`: a literal that owns a linear capture can
    /// be pushed once per origin.
    linear_origins: Vec<(u32, usize, u32)>,
    /// The inputs a primitive keeps for undo; reused.
    undo: Vec<ProdSlot>,
    /// See `ProductionReport::copied_bytes`.
    copied_bytes: u64,
    #[cfg(test)]
    mutant: Option<ProductionMutant>,
    /// The branches `ProductionMutant::KeptBranch` keeps.
    #[cfg(test)]
    kept: Vec<ProdSlot>,
    /// See `ProductionReport::unlocated_at_end`.
    #[cfg(test)]
    unlocated_at_end: bool,
}
