// The outside world of a run, as a host the executors call.
//
// A program reaches the outside only through a linear `World` value. On the
// VM's stack that value is a marker with no payload; the state is the host's
// (`target-spec.md`, "Host interface"). `ScriptedHost` keeps the state in
// memory and is the transcription of `src/interpreter/Firth/World.lean`,
// which defines the behaviour; `RealHost` (`host_real.rs`) is the operating
// system. Both executors perform every effect through `run_io` below.

/// The two streams a program can write.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stream {
    Out,
    Err,
}

/// Why a host could not carry out an effect. It ends the run
/// (`VmError::HostError`): unlike a file that cannot be read, which the
/// program is told of by a flag, the program has no way to go on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HostError {
    /// A read of standard input or a write of standard output or standard
    /// error failed.
    Io,
    /// Nobody reads standard output any more (a closed pipe).
    OutputClosed,
    /// The host could not get the memory for the bytes it had to hold.
    Allocation,
}

/// What a run needs from its surroundings. Each method is one I/O primitive
/// and every byte string is raw bytes: no method decodes UTF-8, and `\r` is
/// an ordinary byte.
pub trait Host {
    /// Appends the next line of standard input to `out`, its `\n` kept. A
    /// last line without a `\n` is still a line. `Ok(false)`, with nothing
    /// appended, only at the end of input.
    fn read_line(&mut self, out: &mut Vec<u8>) -> Result<bool, HostError>;

    /// Appends all the standard input that is left to `out`.
    fn read_all(&mut self, out: &mut Vec<u8>) -> Result<(), HostError>;

    /// Writes every byte of `bytes` to `stream`.
    fn write(&mut self, stream: Stream, bytes: &[u8]) -> Result<(), HostError>;

    /// The number of the program's arguments, without its own name.
    fn arg_count(&self) -> u64;

    /// The argument at an index from 0, or `None` when there is none there.
    fn arg(&self, index: u64) -> Option<&[u8]>;

    /// Appends the contents of a file to `out`. `Ok(false)` when the name is
    /// not a valid one, does not exist or cannot be read.
    fn read_file(&mut self, name: &[u8], out: &mut Vec<u8>) -> Result<bool, HostError>;

    /// Replaces the whole contents of a file, creating it if it does not
    /// exist. `Ok(false)` when the name is not a valid one or the file cannot
    /// be written, and then no file has changed; only the real host, writing to
    /// something that is not replaced (a device, a pipe, its own standard
    /// output), may have written some of the bytes.
    fn write_file(&mut self, name: &[u8], contents: &[u8]) -> Result<bool, HostError>;

    /// Hands every byte written so far to its reader. The executors do not
    /// call it: whoever runs a program on a host that buffers calls it when
    /// the run has ended, however it ended.
    fn finish(&mut self) -> Result<(), HostError>;
}

/// One file of a scripted world. `contents` is `None` for a name that exists
/// but cannot be read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileEntry {
    pub contents: Option<Vec<u8>>,
    pub writable: bool,
}

/// The state of a scripted world: `Firth.World.State`. A name not in `files`
/// does not exist, and writing it creates it.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct WorldState {
    /// Standard input not yet read.
    pub stdin: Vec<u8>,
    /// The program's arguments, without its own name.
    pub args: Vec<Vec<u8>>,
    /// The files by name; a `BTreeMap` of byte strings iterates in the
    /// reference's bytewise order.
    pub files: alloc::collections::BTreeMap<Vec<u8>, FileEntry>,
    /// Every byte written to standard output, in order.
    pub stdout: Vec<u8>,
    /// Every byte written to standard error, in order.
    pub stderr: Vec<u8>,
}

/// A name a file can have: not empty and holding no zero byte.
pub fn valid_file_name(name: &[u8]) -> bool {
    !name.is_empty() && !name.contains(&0)
}

/// Appends `bytes`, reserving first, so a failure appends nothing.
fn append_bytes(out: &mut Vec<u8>, bytes: &[u8]) -> Result<(), HostError> {
    #[cfg(all(test, feature = "std"))]
    if NO_MEMORY.with(core::cell::Cell::get) {
        return Err(HostError::Allocation);
    }
    out.try_reserve(bytes.len())
        .map_err(|_| HostError::Allocation)?;
    out.extend_from_slice(bytes);
    Ok(())
}

/// A host whose world is data: the state a run starts from goes in, and the
/// state it leaves comes out. It fails only when memory runs out.
#[derive(Debug, Clone, Default)]
pub struct ScriptedHost {
    state: WorldState,
    /// How much of `state.stdin` has been read.
    read: usize,
    /// Test builds only: refuse the write that would pass this many bytes on
    /// the two streams together.
    #[cfg(test)]
    fail_writes_after: Option<usize>,
}

impl ScriptedHost {
    pub fn new(state: WorldState) -> Self {
        Self {
            state,
            ..Self::default()
        }
    }

    /// The state the run left: the input not read, the files as they now
    /// are, and everything written.
    pub fn into_state(self) -> WorldState {
        let mut state = self.state;
        state.stdin.drain(..self.read);
        state
    }
}

impl Host for ScriptedHost {
    fn read_line(&mut self, out: &mut Vec<u8>) -> Result<bool, HostError> {
        let rest = &self.state.stdin[self.read..];
        let length = rest
            .iter()
            .position(|byte| *byte == b'\n')
            .map_or(rest.len(), |newline| newline + 1);
        append_bytes(out, &rest[..length])?;
        self.read += length;
        Ok(length != 0)
    }

    fn read_all(&mut self, out: &mut Vec<u8>) -> Result<(), HostError> {
        append_bytes(out, &self.state.stdin[self.read..])?;
        self.read = self.state.stdin.len();
        Ok(())
    }

    fn write(&mut self, stream: Stream, bytes: &[u8]) -> Result<(), HostError> {
        #[cfg(test)]
        if self.fail_writes_after.is_some_and(|limit| {
            self.state.stdout.len() + self.state.stderr.len() + bytes.len() > limit
        }) {
            return Err(HostError::Io);
        }
        append_bytes(
            match stream {
                Stream::Out => &mut self.state.stdout,
                Stream::Err => &mut self.state.stderr,
            },
            bytes,
        )
    }

    fn arg_count(&self) -> u64 {
        self.state.args.len() as u64
    }

    fn arg(&self, index: u64) -> Option<&[u8]> {
        let index = usize::try_from(index).ok()?;
        self.state.args.get(index).map(Vec::as_slice)
    }

    fn read_file(&mut self, name: &[u8], out: &mut Vec<u8>) -> Result<bool, HostError> {
        if !valid_file_name(name) {
            return Ok(false);
        }
        match self.state.files.get(name) {
            Some(FileEntry {
                contents: Some(contents),
                ..
            }) => append_bytes(out, contents).map(|()| true),
            _ => Ok(false),
        }
    }

    fn write_file(&mut self, name: &[u8], contents: &[u8]) -> Result<bool, HostError> {
        if !valid_file_name(name)
            || self
                .state
                .files
                .get(name)
                .is_some_and(|entry| !entry.writable)
        {
            return Ok(false);
        }
        let (mut key, mut copy) = (Vec::new(), Vec::new());
        append_bytes(&mut key, name)?;
        append_bytes(&mut copy, contents)?;
        self.state.files.insert(
            key,
            FileEntry {
                contents: Some(copy),
                writable: true,
            },
        );
        Ok(true)
    }

    fn finish(&mut self) -> Result<(), HostError> {
        Ok(())
    }
}

/// The I/O primitives. Each takes the `World` from below its arguments and
/// gives it back below its results.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IoOp {
    /// `World -- World Text Bool`
    ReadLine,
    /// `World -- World Text`
    ReadAll,
    /// `World Text -- World`
    WriteOut,
    /// `World Text -- World`
    WriteErr,
    /// `World -- World Int`
    ArgCount,
    /// `World Int -- World Text Bool`
    Arg,
    /// `World Text -- World Text Bool`
    ReadFile,
    /// `World Text Text -- World Bool`
    WriteFile,
}

/// A stack slot as `run_io` sees it. The two executors hold different slot
/// types, and this is all an I/O primitive needs of either.
trait IoSlot: Sized {
    fn is_world(&self) -> bool;
    fn as_int(&self) -> Option<i64>;
    fn as_text(&self) -> Option<&[u8]>;
    fn of_int(value: i64) -> Self;
    fn of_bool(value: bool) -> Self;
    fn of_text(bytes: Vec<u8>) -> Self;
}

impl IoSlot for Slot {
    fn is_world(&self) -> bool {
        matches!(self, Slot::WorldMarker)
    }

    fn as_int(&self) -> Option<i64> {
        match self {
            Slot::Value(Value::Int(value)) => Some(*value),
            _ => None,
        }
    }

    fn as_text(&self) -> Option<&[u8]> {
        match self {
            Slot::Value(Value::PrimitiveValue {
                tag: TEXT_TAG,
                bytes,
            }) => Some(bytes),
            _ => None,
        }
    }

    fn of_int(value: i64) -> Self {
        Slot::Value(Value::Int(value))
    }

    fn of_bool(value: bool) -> Self {
        Slot::Value(Value::Bool(value))
    }

    fn of_text(bytes: Vec<u8>) -> Self {
        Slot::Value(Value::PrimitiveValue {
            tag: TEXT_TAG,
            bytes,
        })
    }
}

impl IoSlot for ProdSlot {
    fn is_world(&self) -> bool {
        matches!(self, ProdSlot::World)
    }

    fn as_int(&self) -> Option<i64> {
        match self {
            ProdSlot::Int(value) => Some(*value),
            _ => None,
        }
    }

    fn as_text(&self) -> Option<&[u8]> {
        match self {
            ProdSlot::Prim {
                tag: TEXT_TAG,
                bytes,
            } => Some(bytes),
            _ => None,
        }
    }

    fn of_int(value: i64) -> Self {
        ProdSlot::Int(value)
    }

    fn of_bool(value: bool) -> Self {
        ProdSlot::Bool(value)
    }

    fn of_text(bytes: Vec<u8>) -> Self {
        ProdSlot::Prim {
            tag: TEXT_TAG,
            bytes: Rc::new(bytes),
        }
    }
}

/// What an effect gave back, above the `World`: at most a value and a flag.
struct IoOutput<S> {
    value: Option<S>,
    flag: Option<bool>,
}

/// Runs one I/O primitive on a stack whose top is its validated operands:
/// the `World`, then `op`'s arguments.
///
/// An effect cannot be undone, so the order is fixed. Room for the results
/// is reserved first, and a failure there leaves the host untouched. Then the
/// host is called exactly once. After it returns nothing can fail: the
/// operands are dropped and the results pushed into the room reserved, and
/// the results are not validated, since this function builds them itself.
/// Every error therefore leaves the stack as it was before the instruction.
/// A `HostError` may follow an effect that was partly carried out; it ends
/// the run and undoes nothing.
///
/// `io_ops` counts the calls that reached the host, whatever they returned.
fn run_io<S: IoSlot>(
    op: IoOp,
    stack: &mut Vec<S>,
    budget: Option<&mut usize>,
    host: &mut dyn Host,
    io_ops: &mut u64,
) -> Result<(), VmError> {
    // The registry's shape was checked already; this holds for a definition
    // under any name, so no effect happens without a `World` below it.
    match stack.iter().nth_back(op.arguments()) {
        Some(slot) if slot.is_world() => {}
        Some(_) => return Err(VmError::TypeFault),
        None => return Err(VmError::StackFault),
    }
    if !op.accepts(&stack[stack.len() - op.arguments()..]) {
        return Err(VmError::TypeFault);
    }
    #[cfg(test)]
    if io_mutant() == Some(IoMutant::EffectBeforeReserve) {
        let output = io_effect(op, stack, host, io_ops)?;
        reserve_io_results(op, stack, budget)?;
        push_io_results(stack, op, output);
        return Ok(());
    }
    reserve_io_results(op, stack, budget)?;
    let output = io_effect(op, stack, host, io_ops)?;
    push_io_results(stack, op, output);
    Ok(())
}

/// Reserves only what the results need beyond the operands they replace, so
/// that an instruction that does not grow the stack asks for no memory.
fn reserve_io_results<S>(
    op: IoOp,
    stack: &mut Vec<S>,
    budget: Option<&mut usize>,
) -> Result<(), VmError> {
    if let Some(budget) = budget {
        *budget = budget.checked_sub(1).ok_or(VmError::AllocationFailure)?;
    }
    reserve(stack, op.results().saturating_sub(op.arguments()))
}

fn push_io_results<S>(stack: &mut Vec<S>, op: IoOp, output: IoOutput<S>)
where
    S: IoSlot,
{
    // The `World` itself stays where it is.
    stack.truncate(stack.len() - op.arguments());
    stack.extend(output.value);
    stack.extend(output.flag.map(S::of_bool));
}

fn io_effect<S: IoSlot>(
    op: IoOp,
    stack: &[S],
    host: &mut dyn Host,
    io_ops: &mut u64,
) -> Result<IoOutput<S>, VmError> {
    let arguments = &stack[stack.len() - op.arguments()..];
    let text = |index: usize| {
        arguments
            .get(index)
            .and_then(S::as_text)
            .ok_or(VmError::TypeFault)
    };
    let mut bytes = Vec::new();
    *io_ops += 1;
    let (value, flag) = match op {
        IoOp::ReadLine => {
            let ok = host.read_line(&mut bytes)?;
            (Some(S::of_text(bytes)), Some(ok))
        }
        IoOp::ReadAll => {
            host.read_all(&mut bytes)?;
            (Some(S::of_text(bytes)), None)
        }
        IoOp::WriteOut => {
            host.write(Stream::Out, text(0)?)?;
            (None, None)
        }
        IoOp::WriteErr => {
            host.write(Stream::Err, text(0)?)?;
            (None, None)
        }
        IoOp::ArgCount => {
            // 2^63 or more is no `Int`: a fault in the reference too.
            let count = i64::try_from(host.arg_count()).map_err(|_| VmError::PrimitiveFault)?;
            (Some(S::of_int(count)), None)
        }
        IoOp::Arg => {
            let index = arguments
                .first()
                .and_then(S::as_int)
                .ok_or(VmError::TypeFault)?;
            let argument = u64::try_from(index).ok().and_then(|index| host.arg(index));
            if let Some(argument) = argument {
                append_bytes(&mut bytes, argument)?;
            }
            let ok = argument.is_some();
            (Some(S::of_text(bytes)), Some(ok))
        }
        IoOp::ReadFile => {
            let ok = host.read_file(text(0)?, &mut bytes)?;
            if !ok {
                bytes.clear();
            }
            (Some(S::of_text(bytes)), Some(ok))
        }
        IoOp::WriteFile => (None, Some(host.write_file(text(0)?, text(1)?)?)),
    };
    Ok(IoOutput { value, flag })
}

impl IoOp {
    /// How many results it pushes above the `World`.
    fn results(self) -> usize {
        match self {
            Self::WriteOut | Self::WriteErr => 0,
            Self::ReadAll | Self::ArgCount | Self::WriteFile => 1,
            Self::ReadLine | Self::Arg | Self::ReadFile => 2,
        }
    }

    /// Whether these are its arguments, bottom first.
    fn accepts<S: IoSlot>(self, arguments: &[S]) -> bool {
        match self {
            Self::Arg => arguments.iter().all(|slot| slot.as_int().is_some()),
            _ => arguments.iter().all(|slot| slot.as_text().is_some()),
        }
    }

    /// How many arguments it takes above the `World`.
    fn arguments(self) -> usize {
        match self {
            Self::ReadLine | Self::ReadAll | Self::ArgCount => 0,
            Self::WriteOut | Self::WriteErr | Self::Arg | Self::ReadFile => 1,
            Self::WriteFile => 2,
        }
    }
}

/// A planted defect in `run_io`, for showing that the tests reject it.
#[cfg(test)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum IoMutant {
    /// The host is called before room for the results is reserved, so an
    /// allocation failure follows an effect the program is told did not
    /// happen.
    EffectBeforeReserve,
}

#[cfg(all(test, feature = "std"))]
std::thread_local! {
    /// Every `append_bytes`, and every copy of a shared value's bytes, fails,
    /// as when memory has run out.
    static NO_MEMORY: core::cell::Cell<bool> = const { core::cell::Cell::new(false) };
    static IO_MUTANT: core::cell::Cell<Option<IoMutant>> = const { core::cell::Cell::new(None) };
}

#[cfg(test)]
fn io_mutant() -> Option<IoMutant> {
    #[cfg(feature = "std")]
    return IO_MUTANT.with(core::cell::Cell::get);
    #[cfg(not(feature = "std"))]
    None
}
