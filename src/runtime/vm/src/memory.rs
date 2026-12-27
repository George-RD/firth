// How a run stops before memory runs out. The growth of a vector can fail and
// be reported. A small allocation, such as the box around a new text or
// quotation, cannot: Rust ends the process there, and output that is still
// buffered is lost. So a run makes sure from time to time that memory for such
// allocations is left. That it always is rests on three facts:
//
// 1. A vector whose size the program chooses grows in `grow`, or in `grow_block` for
//    a block of a sequence, or in a host that counts it (`memory_counted`). That can
//    fail, and it is counted.
// 2. The other blocks of a sequence (`chunks.rs`) are made by calls that cannot fail.
//    None is larger than a leaf. An operation that makes any counts them all first
//    (`memory_for`), and if a check is then due it asks for them as well. The count is
//    right for glibc. That of musl takes a seventh more for a leaf, which is more than
//    `MEMORY_LEFT` from 128 MiB on (`todo.leaf-room-other-allocators`).
// 3. The rest is at most `SMALL_PER_STEP` bytes in one step: a boxed value,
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
// What a program lets go of is freed by and by (`garbage.rs`), and its memory stays
// with the process. So a check that finds too little frees all that waits, and then has
// the allocator give back what is free, before it fails (`waiting_or`). The list
// of what waits is not counted: it takes no more than what was freed for it, and where
// there is no memory for it, what it was to hold is freed at once or never (point 5 of
// `garbage.rs`). The list of a drop outside a run is not counted either, and what it was to
// hold is then never freed (`queue_dropped`). Neither is checked against a
// limit on real memory, which it can pass for that time.
//
// `limit_held_memory` puts a limit on the real memory of the process, for a system
// whose own limit cannot do it, and for `--memory`. An allocation does not fail
// there, so each check also reads what the process holds, and fails unless
// `MEMORY_LEFT` more fits. Real memory is taken when it is written to, not when it is
// allocated, so two more facts are needed:
//
// 4. Before room of `LARGE` bytes or more is made, all of it must fit, since the
//    step that asked may fill it before the next check. The blocks of fact 2 are
//    filled by the operation that made them.
// 5. A write of more than `SMALL_PER_STEP` bytes into room that was there already
//    is counted as an allocation is, and one of `LARGE` bytes or more must fit as in
//    fact 4: others may have taken what was left when the room was made. Smaller ones
//    are among those of fact 3.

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

#[cfg(test)]
std::thread_local! {
    /// All the bytes that were counted in this thread.
    static COUNTED_HERE: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
}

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

/// The real memory of this process in bytes: on Linux its pages that are resident or
/// swapped out, and on macOS its footprint, or what it has allocated if that is more,
/// since the footprint misses memory that was freed and is used again. `None` where the system does not say.
#[cfg(feature = "std")]
#[doc(hidden)]
#[must_use]
pub fn held_memory() -> Option<u64> {
    #[cfg(target_os = "macos")]
    let held =
        firth_vm_macos_memory::held().map(|held| held.max(firth_vm_macos_memory::allocated()));
    #[cfg(target_os = "linux")]
    let held = std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|status| {
            let kibibytes = |name: &str| -> Option<u64> {
                let line = status.lines().find_map(|line| line.strip_prefix(name))?;
                line.trim().strip_suffix("kB")?.trim().parse().ok()
            };
            // A kernel without swap may leave the second line out.
            let swapped = kibibytes("VmSwap:").unwrap_or(0);
            kibibytes("VmRSS:")?.checked_add(swapped)?.checked_mul(1024)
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

/// Counts `bytes` that are allocated, or written to room that was there, and
/// checks now if that is due. As much of what waits is freed first.
fn memory_counted(bytes: usize) -> Result<(), VmError> {
    pay_for(bytes);
    allocated(bytes)
}

/// The same, where it has been freed already. Without `std` it only counts for tests: a
/// small system may never have `MEMORY_LEFT`.
fn allocated(bytes: usize) -> Result<(), VmError> {
    #[cfg(test)]
    if planted_failure() {
        return Err(VmError::AllocationFailure);
    }
    #[cfg(test)]
    COUNTED_HERE.set(COUNTED_HERE.get() + bytes);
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

/// Makes sure of memory for `bytes` in blocks no larger than a leaf, made by calls that
/// cannot fail, and counts them (fact 2).
fn memory_for(bytes: usize) -> Result<(), VmError> {
    #[cfg(test)]
    if planted_failure() {
        return Err(VmError::AllocationFailure);
    }
    pay_for(bytes);
    #[cfg(test)]
    COUNTED_HERE.set(COUNTED_HERE.get() + bytes);
    #[cfg(feature = "std")]
    {
        use core::sync::atomic::Ordering::Relaxed;
        if COUNTED.fetch_add(bytes, Relaxed).saturating_add(bytes) >= COUNTED_BETWEEN {
            let left = bytes.saturating_add(MEMORY_LEFT);
            waiting_or(|| can_be_held(left))?;
            COUNTED.store(0, Relaxed);
        }
    }
    Ok(())
}

/// Whether `MEMORY_LEFT` can still be had.
#[cold]
#[inline(never)]
fn memory_left() -> Result<(), VmError> {
    #[cfg(feature = "std")]
    {
        COUNTED.store(0, core::sync::atomic::Ordering::Relaxed);
        waiting_or(|| can_be_held(MEMORY_LEFT))?;
    }
    Ok(())
}

/// Whether the process may hold `bytes` more and the allocator has them, in one block
/// or, where what is free lies between others, in several.
#[cfg(feature = "std")]
fn can_be_held(bytes: usize) -> bool {
    held_memory_fits(bytes) && (can_have(bytes) || can_have_blocks(bytes))
}

/// Whether the allocator has a block of `bytes`. It is given back at once.
#[cfg(feature = "std")]
fn can_have(bytes: usize) -> bool {
    let mut asked = Vec::<u8>::new();
    let had = asked.try_reserve_exact(bytes).is_ok();
    asked_outside(if had { bytes } else { 0 });
    // Without this the compiler may leave the allocation out.
    core::hint::black_box(&mut asked);
    had
}

/// Whether it has as many leaves as make `bytes`. They are asked for by 256 KiB, in
/// each of which the last leaf may not fit.
#[cfg(feature = "std")]
#[cold]
fn can_have_blocks(bytes: usize) -> bool {
    const BLOCK: usize = 1 << 18;
    const USED: usize = BLOCK - leaf_block::<i64>();
    let count = bytes.div_ceil(USED);
    let mut blocks = Vec::new();
    blocks.try_reserve_exact(count).is_ok()
        && (0..count).all(|_| {
            let mut block = Vec::<u8>::new();
            let had = block.try_reserve_exact(BLOCK).is_ok();
            blocks.push(core::hint::black_box(block));
            had
        })
}

/// Whether `keep_freed_memory` was called, and the runs that go on.
#[cfg(all(feature = "std", target_os = "linux", target_env = "gnu"))]
static KEEPS_FREED: std::sync::Mutex<(bool, usize)> = std::sync::Mutex::new((false, 0));

/// Has the allocator keep the memory that this process frees while a program runs, where
/// it is that of glibc, so that no step has to give a large part of it back. For a process
/// that is there to run programs: a check gives it back when memory seems to be out. No
/// other thread of it may allocate while its first run starts or its last one ends, when
/// the settings of the allocator change.
#[cfg(feature = "std")]
#[doc(hidden)]
pub fn keep_freed_memory() {
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    if let Ok(mut kept) = KEEPS_FREED.lock() {
        kept.0 = true;
    }
}

/// While one lives, the allocator keeps what is freed, if `keep_freed_memory` was called.
/// The settings are those of the process, so the last run that ends puts them back, one
/// that a panic of its host ends too, and one inside another leaves them.
struct KeepsFreed;

impl KeepsFreed {
    fn start() -> Self {
        #[cfg(all(feature = "std", target_os = "linux", target_env = "gnu"))]
        if let Ok(mut kept) = KEEPS_FREED.lock() {
            kept.1 += 1;
            if *kept == (true, 1) {
                firth_vm_glibc_memory::keep_freed();
            }
        }
        Self
    }
}

impl Drop for KeepsFreed {
    /// What was kept goes back too: to write the stack out takes a block for each
    /// sequence, which could not use what lies below it in the heap.
    fn drop(&mut self) {
        #[cfg(all(feature = "std", target_os = "linux", target_env = "gnu"))]
        if let Ok(mut kept) = KEEPS_FREED.lock() {
            kept.1 -= 1;
            if *kept == (true, 0) {
                firth_vm_glibc_memory::return_freed();
                firth_vm_glibc_memory::give_back();
            }
        }
    }
}

/// Makes room for `additional` more values, which are written before the next step.
#[inline]
fn reserve<T>(values: &mut Vec<T>, additional: usize) -> Result<(), VmError> {
    if values.capacity() - values.len() >= additional {
        let written = additional.saturating_mul(size_of::<T>());
        if written > SMALL_PER_STEP {
            large_fits(written)?;
            return memory_counted(written);
        }
        return Ok(());
    }
    grow(values, additional)
}

/// Before `bytes` are written: whether they fit, if they are many (facts 4 and 5).
fn large_fits(bytes: usize) -> Result<(), VmError> {
    #[cfg(feature = "std")]
    if bytes >= LARGE {
        return waiting_or(|| held_memory_fits(bytes.saturating_add(MEMORY_LEFT)));
    }
    let _ = bytes;
    Ok(())
}

#[cold]
#[inline(never)]
fn grow<T>(values: &mut Vec<T>, additional: usize) -> Result<(), VmError> {
    #[cfg(test)]
    if planted_failure() {
        return Err(VmError::AllocationFailure);
    }
    // As much as `try_reserve` makes, beside the old room, which may be copied.
    let room = (values.len().saturating_add(additional))
        .max(values.capacity().saturating_mul(2))
        .saturating_mul(size_of::<T>());
    // First, so that the new block can go where the freed ones were.
    pay_for(room);
    large_fits(room)?;
    waiting_or(|| values.try_reserve(additional).is_ok())?;
    allocated(values.capacity().saturating_mul(size_of::<T>()))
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
