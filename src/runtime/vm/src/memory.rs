// How a run stops before memory runs out. The growth of a vector can fail and
// be reported. A small allocation, such as the box around a new text or
// quotation, cannot: Rust ends the process there, and output that is still
// buffered is lost. So a run makes sure from time to time that memory for such
// allocations is left. That it always is rests on two facts:
//
// 1. An allocation whose size the program chooses is made by `reserve`, or by
//    a host that counts it (`memory_counted`). It can fail, and it is counted.
//    What a dropped value needs is not (`queue_dropped` does without it).
// 2. The others take at most `SMALL_PER_STEP` bytes in one step: a boxed value,
//    or a quotation built by `QUOTE` with its two short lists.
//
// Between two checks there are at most `STEPS_BETWEEN` steps, and less than
// `COUNTED_BETWEEN` bytes are counted without a check. Together they fit in
// `MEMORY_LEFT`, which each check asks for and gives back.

/// What a check asks for.
#[cfg(feature = "std")]
const MEMORY_LEFT: usize = 16 << 20;
/// The bytes counted at which a check is made.
#[cfg(feature = "std")]
const COUNTED_BETWEEN: usize = 8 << 20;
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

/// The bytes counted since the last check. It is one for the process, as its
/// memory is: a check on any thread answers for all of them.
#[cfg(feature = "std")]
static COUNTED: core::sync::atomic::AtomicUsize = core::sync::atomic::AtomicUsize::new(0);

/// Counts `bytes` that were allocated, and checks now if that is due. Without
/// `std` it does nothing: a small system may never have `MEMORY_LEFT`.
fn memory_counted(bytes: usize) -> Result<(), VmError> {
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
    values
        .try_reserve(additional)
        .map_err(|_| VmError::AllocationFailure)?;
    memory_counted(values.capacity().saturating_mul(size_of::<T>()))
}

/// Moves the values inside one that is dropped to `pending`, which drops them
/// later. Where there is no memory for that they are never freed: the process
/// has almost none left, and the run ends at its next check.
fn queue_dropped<T>(pending: &mut Vec<T>, inside: &mut Vec<T>) {
    if pending.try_reserve(inside.len()).is_ok() {
        pending.append(inside);
    } else {
        core::mem::forget(core::mem::take(inside));
    }
}
