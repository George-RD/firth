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

/// Counts `bytes` that were allocated, and checks now if that is due. Without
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
        let mut asked = Vec::<u8>::new();
        asked
            .try_reserve_exact(MEMORY_LEFT)
            .map_err(|_| VmError::AllocationFailure)?;
        // Without this the compiler may leave the allocation out.
        core::hint::black_box(&mut asked);
    }
    Ok(())
}

/// Makes room for `additional` more values.
#[inline]
fn reserve<T>(values: &mut Vec<T>, additional: usize) -> Result<(), VmError> {
    if values.capacity() - values.len() >= additional {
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
