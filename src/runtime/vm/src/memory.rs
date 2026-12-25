// How a run stops before memory runs out. The growth of a vector can fail and
// be reported. A small allocation, such as the box around a new text or
// quotation, cannot: Rust ends the process there, and output that is still
// buffered is lost. So a run makes sure from time to time that memory for such
// allocations is left. That it always is rests on two facts:
//
// 1. An allocation whose size the program chooses is made by `reserve`, or by
//    a host that counts it (`memory_counted`). It can fail, and it is counted.
//    What a dropped value needs is not: it is given back at once, and a drop
//    does without it where there is none (`queue_dropped`).
// 2. The others take at most `SMALL_PER_STEP` bytes in one step: a boxed value,
//    or a quotation built by `QUOTE` with its two short lists. A linear literal
//    can hold many quotations, one in the other, and each that a push copies
//    is counted with that many bytes (`unshared`).
//
// Between two checks there are at most `STEPS_BETWEEN` steps, and less than
// `COUNTED_BETWEEN` bytes are counted without a check. Together they fit in
// `MEMORY_LEFT`, which each check asks for and gives back, and leave 1 MiB of it
// for the message of a run that stops. This is so for one run at a time in a
// process: the bytes are counted for all of its threads and the steps for each.
// Loading an image comes before the first check and is not covered.
//
// `limit_held_memory` puts a limit on the real memory of the process, for a system
// whose own limit cannot do it, and for `--memory`. An allocation does not fail
// there, so each check also reads what the process holds, and fails unless
// `MEMORY_LEFT` more fits. Real memory is taken when it is written to, not when it is
// allocated, so two more facts are needed:
//
// 3. Before room of `LARGE` bytes or more is made, all of it must fit, since the
//    step that asked may fill it before the next check.
// 4. A write of more than `SMALL_PER_STEP` bytes into room that was there already
//    is counted as an allocation is, and one of `LARGE` bytes or more must fit as in
//    fact 3: others may have taken what was left when the room was made. Smaller ones
//    are among those of fact 2.

/// What a check asks for.
#[cfg(feature = "std")]
const MEMORY_LEFT: usize = 16 << 20;
/// The bytes counted at which a check is made.
#[cfg(feature = "std")]
const COUNTED_BETWEEN: usize = 7 << 20;
/// The steps after which the production executor makes one.
const STEPS_BETWEEN: u64 = 1 << 15;
/// The most a step allocates without a count, with 16 bytes for each of its
/// blocks that the allocator may add.
const SMALL_PER_STEP: usize = 256;

#[cfg(feature = "std")]
const _: () = assert!(STEPS_BETWEEN as usize * SMALL_PER_STEP + COUNTED_BETWEEN <= MEMORY_LEFT);

/// The room, or the write into room that was there, that is checked against the limit
/// of real memory first.
#[cfg(feature = "std")]
const LARGE: usize = 1 << 20;

/// The room `with_room` makes.
const SHORT_LIST: usize = 4;

const _: () = {
    // The two counts of a reference-counted box.
    const COUNTS: usize = 2 * size_of::<usize>() + 16;
    let quotation = COUNTS
        + size_of::<DynQuote>()
        + SHORT_LIST * (size_of::<Segment>() + size_of::<ProdSlot>())
        + 2 * 16;
    let node = COUNTS + size_of::<ProdNode>();
    let sequence = COUNTS + size_of::<ProdSeq>();
    assert!(quotation <= SMALL_PER_STEP && node <= SMALL_PER_STEP && sequence <= SMALL_PER_STEP);
};

/// The bytes counted since the last check, in the whole process.
#[cfg(feature = "std")]
static COUNTED: core::sync::atomic::AtomicUsize = core::sync::atomic::AtomicUsize::new(0);

/// The most real memory this process may hold, or `usize::MAX` for no such limit.
#[cfg(feature = "std")]
static MOST_HELD: core::sync::atomic::AtomicUsize =
    core::sync::atomic::AtomicUsize::new(usize::MAX);

/// From now on a run on the production executor ends as one without memory before
/// this process holds more than about `bytes` of real memory.
#[cfg(feature = "std")]
#[doc(hidden)]
pub fn limit_held_memory(bytes: u64) {
    let bytes = usize::try_from(bytes).unwrap_or(usize::MAX);
    MOST_HELD.store(bytes, core::sync::atomic::Ordering::Relaxed);
}

#[cfg(all(feature = "std", target_os = "macos"))]
pub static CHECKS: core::sync::atomic::AtomicU64 = core::sync::atomic::AtomicU64::new(0);

#[cfg(all(feature = "std", target_os = "macos"))]
fn trial() -> Option<u64> {
    use firth_vm_macos_memory as m;
    static HOW: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    CHECKS.fetch_add(1, core::sync::atomic::Ordering::Relaxed);
    let held = m::held()?;
    Some(match HOW.get_or_init(|| std::env::var("TRY").unwrap_or_default()).as_str() {
        "stats" => held.max(m::in_use()),
        "count" => held.max(m::live()),
        "resident" => { let d = m::detail(); held.max(d[0] + d[3]) }
        "sum" => { let d = m::detail(); d[4] + d[2] }
        _ => held,
    })
}

/// The real memory of this process in bytes: its footprint on macOS and its
/// resident pages on Linux. `None` where the system does not say.
#[cfg(feature = "std")]
#[doc(hidden)]
#[must_use]
pub fn held_memory() -> Option<u64> {
    #[cfg(target_os = "macos")]
    let held = trial();
    #[cfg(target_os = "linux")]
    let held = std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|status| {
            let line = status
                .lines()
                .find_map(|line| line.strip_prefix("VmRSS:"))?;
            let kibibytes: u64 = line.trim().strip_suffix("kB")?.trim().parse().ok()?;
            kibibytes.checked_mul(1024)
        });
    #[cfg(not(any(target_os = "macos", target_os = "linux")))]
    let held = None;
    held
}

/// Whether `more` bytes fit in the limit of real memory, if there is one. They do
/// not where what is held can no longer be read: a run does not go on without a
/// limit.
#[cfg(feature = "std")]
fn held_memory_fits(more: usize) -> bool {
    let most = MOST_HELD.load(core::sync::atomic::Ordering::Relaxed);
    most == usize::MAX
        || held_memory().is_some_and(|held| held.saturating_add(more as u64) <= most as u64)
}

/// Counts `bytes` that were allocated, or written to room that was there, and
/// checks now if that is due. Without
/// `std` it does nothing: a small system may never have `MEMORY_LEFT`.
fn memory_counted(bytes: usize) -> Result<(), VmError> {
    #[cfg(test)]
    if planted_failure() {
        return Err(VmError::AllocationFailure);
    }
    #[cfg(feature = "std")]
    {
        use core::sync::atomic::Ordering::Relaxed;
        if COUNTED.fetch_add(bytes, Relaxed).saturating_add(bytes) >= COUNTED_BETWEEN {
            return memory_left();
        }
    }
    #[cfg(not(feature = "std"))]
    let _ = bytes;
    Ok(())
}

/// Whether `MEMORY_LEFT` can still be had.
#[cold]
#[inline(never)]
fn memory_left() -> Result<(), VmError> {
    #[cfg(feature = "std")]
    {
        COUNTED.store(0, core::sync::atomic::Ordering::Relaxed);
        if !held_memory_fits(MEMORY_LEFT) {
            return Err(VmError::AllocationFailure);
        }
        let mut asked = Vec::<u8>::new();
        asked
            .try_reserve_exact(MEMORY_LEFT)
            .map_err(|_| VmError::AllocationFailure)?;
        // Without this the compiler may leave the allocation out.
        core::hint::black_box(&mut asked);
    }
    Ok(())
}

/// Makes room for `additional` more values, which are written before the next step.
#[inline]
fn reserve<T>(values: &mut Vec<T>, additional: usize) -> Result<(), VmError> {
    if values.capacity() - values.len() >= additional {
        let written = additional.saturating_mul(size_of::<T>());
        if written > SMALL_PER_STEP {
            #[cfg(feature = "std")]
            if written >= LARGE && !held_memory_fits(written.saturating_add(MEMORY_LEFT)) {
                return Err(VmError::AllocationFailure);
            }
            return memory_counted(written);
        }
        return Ok(());
    }
    grow(values, additional)
}

#[cold]
#[inline(never)]
fn grow<T>(values: &mut Vec<T>, additional: usize) -> Result<(), VmError> {
    #[cfg(test)]
    if planted_failure() {
        return Err(VmError::AllocationFailure);
    }
    #[cfg(feature = "std")]
    {
        // As much as `try_reserve` makes, beside the old room, which may be copied.
        let room = (values.len().saturating_add(additional))
            .max(values.capacity().saturating_mul(2))
            .saturating_mul(size_of::<T>());
        if room >= LARGE && !held_memory_fits(room.saturating_add(MEMORY_LEFT)) {
            return Err(VmError::AllocationFailure);
        }
    }
    values
        .try_reserve(additional)
        .map_err(|_| VmError::AllocationFailure)?;
    memory_counted(values.capacity().saturating_mul(size_of::<T>()))
}

/// Moves the values inside one that is dropped to `pending`, which drops them
/// later, or drops them now if none of them is `nested`, which needs no memory.
/// The two lists become one in the longer, so the room this needs is for the
/// shorter only. Without that much the shorter is never freed: a run can then
/// reach its memory limit early, but does not end the process.
fn queue_dropped<T>(pending: &mut Vec<T>, inside: &mut Vec<T>, nested: impl Fn(&T) -> bool) {
    if !inside.iter().any(nested) {
        inside.clear();
        return;
    }
    if inside.len() > pending.len() {
        core::mem::swap(pending, inside);
    }
    if pending.try_reserve(inside.len()).is_ok() || pending.try_reserve_exact(inside.len()).is_ok()
    {
        pending.append(inside);
    } else {
        core::mem::forget(core::mem::take(inside));
    }
}

#[cfg(test)]
std::thread_local! {
    /// A planted failure: the allocation after this many more fails, once.
    static ALLOCATIONS_LEFT: core::cell::Cell<Option<usize>> = const { core::cell::Cell::new(None) };
}

#[cfg(test)]
fn planted_failure() -> bool {
    ALLOCATIONS_LEFT.with(|left| {
        let now = left.get();
        left.set(now.and_then(|now| now.checked_sub(1)));
        now == Some(0)
    })
}
