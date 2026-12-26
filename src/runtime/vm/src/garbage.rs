// What a run has let go of and has not freed yet. Letting go of a value takes a
// fixed time however large it is: its parts wait in a list, and the steps that come
// after free a few of them each (`pay`).
//
// 1. Time. Work is counted in units. A unit lets go of one reference, and what that was
//    the last reference to is freed with it, if it is one or two blocks, or listed in
//    turn. A drop pays `UNITS_AT_DROP`, a step that allocates `UNITS_AT_STEP` and one for
//    each 16 bytes that it counts, and a pause of the run `UNITS_AT_PAUSE`. Each may take
//    up to `WINDOW` units more, to finish the block that it is at. There are two
//    exceptions. Where memory seems to be out everything is freed at once (`waiting_or`).
//    And a text, however long, goes in one step where texts do not go in pieces
//    (`TEXT_IN_PIECES`), as on macOS. It takes a unit for each 2 KiB then.
// 2. Ownership is looked at when a reference is let go of, one reference at a time
//    (`has_parts`, `Tree::is_shared`). If another is left, only the count goes down. So a
//    value that a block holds twice is let go of once, and then listed. Everything in the
//    list is held by the list alone, and nothing that Rust drops has a value with parts
//    inside. So nothing calls itself for each level, and no drop lists more while the
//    list is worked on, which `with_list` checks.
// 3. Memory. The sizes here are those asked for. While anything waits, a step pays for
//    what it allocates, before it does, and a unit gives 16 bytes back or more:
//    - A list of slots (fields, captures, the last block of a sequence) takes 16 bytes for
//      each. It is freed from its end, up to `WINDOW` slots at a time, and is then made
//      shorter before anything else is freed.
//    - A slot with parts gives back a box as well: 40 bytes or more for a long text and 72
//      for any other, for the 34 that an entry of the list takes, or for the 68 of two
//      where the sequence had a `Far` too.
//    - A leaf of slots goes in one piece: 4,112 bytes for 256 units. One of numbers gives
//      back 8 KiB for 8.
//    - The children of a branch are 16 bytes each. They become a list just as long as they
//      need, which is made shorter for each that goes. Its entry and the counts of the
//      branch are paid by the first child.
//    - A long text gives back `PIECE` bytes for 128 units, and one that goes at once 2 KiB
//      for each, but for the first.
//    So the units that were paid never are more than the memory that came back, but for
//    what is under way in one step. What a program holds and what waits are together no
//    more than the program held at one time and 3 KiB: 1 for a block of the list that is
//    not full, and 2 for the list of the children of the branch that is being freed. That
//    is so for any program, however its values share their parts.
// 4. A run ends for want of memory only when nothing waits.
// 5. The entries of the list are in blocks of `LISTED`, which are never moved, and are not
//    counted (`memory.rs`), but point 3 has them. All the lists of this file are asked for
//    by calls that can fail. Where the system has no memory for one, what it was to hold is
//    freed at once if that needs no list (`Garbage::free_unlisted`), and else never.
// 6. The list is one for each thread and is used only during a run (`Deferring`).
//    Outside one, and without `std`, a drop frees everything before it returns, in a
//    loop. Nothing is left when a run ends, by a panic too, or when a thread does.

/// The most of a long text that is given back at once, if texts go in pieces.
const PIECE: usize = 1 << 18;
/// Whether a long text goes in pieces from its end on. The `realloc` of glibc makes a block
/// shorter where it is. That of macOS and others may copy what is left, and may give nothing
/// back, so there a text goes at once (`dec.sequence-blocks`, "Measured").
const TEXT_IN_PIECES: bool = cfg!(all(
    feature = "std",
    target_os = "linux",
    target_env = "gnu"
));
/// The largest text that a slot is let go of with. A larger one is listed.
const TEXT_AT_ONCE: usize = 1 << 14;
#[cfg(feature = "std")]
const UNITS_AT_DROP: usize = 256;
const UNITS_AT_STEP: usize = 24;
/// What is freed at each pause of the run.
const UNITS_AT_PAUSE: usize = 256;
/// The steps between two pauses.
const STEPS_BETWEEN_PAUSES: u64 = 1 << 10;
/// The units that a step pays, for what it takes without a count.
const _: () = assert!(UNITS_AT_STEP * 16 >= SMALL_PER_STEP);

/// The most slots that are let go of without a look at how many units are left: a leaf.
const WINDOW: usize = 1 << <ProdSlot as Cell>::LEAF_BITS;
/// The most slots of one list that a drop frees itself, if none of them has parts.
const FEW: usize = 64;

/// The slots after which the allocator of glibc is made to join the small blocks that
/// it was given back. It puts that off until the next request of a kilobyte or more,
/// which would then take time that grows with their number. A pause does it too, for the
/// few blocks that each step frees by itself. The time still grows with the number of
/// different sizes that the free blocks have (`dec.sequence-blocks`, "What glibc does").
#[cfg(all(feature = "std", target_env = "gnu"))]
const JOINED_AFTER: usize = 512;

/// Half of what a pointer can name, less some pages: no block of a process is so large. With
/// more glibc refuses the request before it joins anything.
#[cfg(feature = "std")]
const NO_BLOCK: usize = isize::MAX as usize - (1 << 16);

/// The entries in one block of the list.
const LISTED: usize = 32;

/// The children of a branch or of the root of a sequence (`chunks.rs`).
type Children<T> = Vec<Option<Tree<T>>>;

enum Garbage {
    Slots(Vec<ProdSlot>),
    /// A long text.
    Bytes(Vec<u8>),
    Ints(Children<i64>),
    Bools(Children<bool>),
    Items(Children<ProdSlot>),
}

const _: () = assert!(size_of::<Garbage>() <= 32);

/// A stack, since a value is taken apart before what came before it.
struct Waiting {
    top: Vec<Garbage>,
    /// None or one.
    below: Vec<Below>,
}

struct Below {
    listed: Vec<Garbage>,
    /// None or one.
    below: Vec<Below>,
}

/// Whether the slot is the last to hold something that has values or many blocks inside
/// it. Any other can be dropped: at most a value and its block go with it.
#[inline(always)]
fn has_parts(slot: &ProdSlot) -> bool {
    match slot {
        ProdSlot::Node(node) => Rc::strong_count(node) == 1 && !node.fields.is_empty(),
        ProdSlot::Dyn(quote) => Rc::strong_count(quote) == 1 && !quote.captures.is_empty(),
        ProdSlot::Seq(items) => {
            Rc::strong_count(items) == 1
                && match &**items {
                    ProdSeq::Ints(items) => items.is_far(),
                    ProdSeq::Bools(items) => items.is_far(),
                    ProdSeq::Items { items, .. } => items.len() != 0 || items.is_far(),
                }
        }
        ProdSlot::Text(bytes) => Rc::strong_count(bytes) == 1 && bytes.capacity() > TEXT_AT_ONCE,
        _ => false,
    }
}

/// Lets go of slots from the last on, if they are few, up to one with parts. That one
/// and those before it are left, to be listed.
#[inline]
fn let_go_of_few(slots: &mut Vec<ProdSlot>) {
    let count = slots.len();
    if count <= FEW {
        while slots.pop_if(|slot| !has_parts(slot)).is_some() {}
    }
    let_go(count - slots.len());
}

/// Drops slots: few now, and any others by and by.
#[inline]
fn drop_slots(slots: &mut Vec<ProdSlot>) {
    if !slots.is_empty() {
        let_go_of_few(slots);
        if !slots.is_empty() {
            defer([Garbage::Slots(core::mem::take(slots))]);
        }
    }
}

/// Notes bytes that are asked for and need no count: those of the lists of this file
/// (point 5), and what is given back at once.
#[inline(always)]
fn asked_outside(_bytes: usize) {
    #[cfg(test)]
    OUTSIDE_BYTES.set(OUTSIDE_BYTES.get() + _bytes);
}

/// Counts slots that were let go of, each of which may have freed a few small blocks, and
/// has the allocator join those when they are many. A leaf or a branch counts for
/// `BLOCK_UNJOINED`.
#[inline]
fn let_go(slots: usize) {
    #[cfg(all(feature = "std", target_env = "gnu"))]
    {
        let unjoined = UNJOINED.get() + slots;
        UNJOINED.set(unjoined);
        if unjoined >= JOINED_AFTER {
            join_freed();
        }
    }
    let _ = slots;
}

/// The same for a leaf without slots, or a branch.
#[inline]
fn let_go_of_block() {
    if !has(Defect::BlocksUncounted) {
        let_go(BLOCK_UNJOINED);
    }
}

/// Has the allocator of glibc join the blocks that it was given back, and sort them by size
/// (`dec.sequence-blocks`, "What glibc does"). It does so in a request of a kilobyte or
/// more that is not met from a block of just that size on the way. So this asks for one
/// that is larger than any block can be, which it refuses after that.
/// AddressSanitizer ends a process that asks for it, unless `allocator_may_return_null=1` is set.
#[inline(never)]
fn join_freed() {
    #[cfg(all(feature = "std", target_env = "gnu"))]
    UNJOINED.set(0);
    #[cfg(test)]
    note_unjoined(0);
    #[cfg(feature = "std")]
    if cfg!(target_env = "gnu") && !has(Defect::NeverJoins) {
        let smaller = has(Defect::JoinsUpToOneThatFits);
        can_have(if smaller { 1 << 12 } else { NO_BLOCK });
    }
    #[cfg(test)]
    note_unjoined(1);
}

impl Waiting {
    const fn new() -> Self {
        Self {
            top: Vec::new(),
            below: Vec::new(),
        }
    }

    fn is_empty(&self) -> bool {
        self.top.is_empty() && self.below.is_empty()
    }

    fn push(&mut self, garbage: Garbage) {
        if self.top.len() == self.top.capacity() {
            let (mut listed, mut below) = (Vec::new(), Vec::new());
            if planted_full()
                || listed.try_reserve_exact(LISTED).is_err()
                || below.try_reserve_exact(1).is_err()
            {
                self.free_unlisted(garbage);
                return;
            }
            asked_outside(LISTED * size_of::<Garbage>() + size_of::<Below>());
            let full = core::mem::replace(&mut self.top, listed);
            if !full.is_empty() {
                below.push(Below {
                    listed: full,
                    below: core::mem::take(&mut self.below),
                });
                self.below = below;
            }
        }
        self.top.push(garbage);
    }

    /// Frees at once what there is no memory to list, which takes time with its size. The
    /// leaves and branches of numbers hold no values, so calls inside each other are as many
    /// as a tree has levels, and one more for a text or numbers in a slot. Any other value in
    /// a slot that has parts of its own may be nested to any depth: it is never freed, and
    /// neither are trees of slots.
    #[cold]
    fn free_unlisted(&mut self, garbage: Garbage) {
        match garbage {
            Garbage::Bytes(_) | Garbage::Ints(_) | Garbage::Bools(_) => {}
            Garbage::Slots(slots) => {
                for slot in slots {
                    let is_flat = match &slot {
                        ProdSlot::Text(_) => true,
                        ProdSlot::Seq(items) => !matches!(**items, ProdSeq::Items { .. }),
                        _ => false,
                    };
                    if is_flat || !has_parts(&slot) {
                        self.let_go_of(slot);
                    } else {
                        core::mem::forget(slot);
                    }
                }
            }
            Garbage::Items(_) => core::mem::forget(garbage),
        }
    }

    fn pop(&mut self) -> Option<Garbage> {
        if self.top.is_empty() {
            let below = self.below.pop()?;
            self.top = below.listed;
            self.below = below.below;
        }
        self.top.pop()
    }

    /// Lets go of a slot: lists what is inside it, or drops it if that is little.
    #[inline(always)]
    fn let_go_of(&mut self, slot: ProdSlot) {
        if has_parts(&slot) {
            self.take_apart(slot);
        }
    }

    /// Lists what is inside a slot that has parts, and frees the slot.
    #[inline(never)]
    fn take_apart(&mut self, slot: ProdSlot) {
        match slot {
            ProdSlot::Node(node) => {
                if let Some(mut node) = Rc::into_inner(node) {
                    self.push(Garbage::Slots(core::mem::take(&mut node.fields)));
                }
            }
            ProdSlot::Dyn(quote) => {
                if let Some(mut quote) = Rc::into_inner(quote) {
                    self.push(Garbage::Slots(core::mem::take(&mut quote.captures)));
                }
            }
            ProdSlot::Text(bytes) => {
                if let Some(bytes) = Rc::into_inner(bytes) {
                    self.push(Garbage::Bytes(bytes.into_vec()));
                }
            }
            ProdSlot::Seq(items) => match Rc::into_inner(items) {
                Some(ProdSeq::Ints(mut items)) => {
                    self.push(Garbage::Ints(items.take_parts().0));
                }
                Some(ProdSeq::Bools(mut items)) => {
                    self.push(Garbage::Bools(items.take_parts().0));
                }
                Some(ProdSeq::Items { mut items, .. }) => {
                    let (root, tail) = items.take_parts();
                    if !root.is_empty() {
                        self.push(Garbage::Items(root));
                    }
                    if !tail.is_empty() {
                        self.push(Garbage::Slots(tail));
                    }
                }
                None => {}
            },
            _ => {}
        }
    }

    /// Frees until `units` are used up. Gives `false` once nothing waits.
    fn free(&mut self, units: usize) -> bool {
        let mut left = Units(units);
        while left.0 > 0 {
            let Some(garbage) = self.pop() else {
                break;
            };
            match garbage {
                Garbage::Slots(slots) => self.free_slots(slots, &mut left),
                Garbage::Bytes(bytes) => self.free_bytes(bytes, &mut left),
                Garbage::Ints(children) => self.free_children(children, &mut left),
                Garbage::Bools(children) => self.free_children(children, &mut left),
                Garbage::Items(children) => self.free_children(children, &mut left),
            }
        }
        !self.is_empty()
    }

    /// Frees the end of a long text, or the whole of one that is short or does not go in
    /// pieces.
    fn free_bytes(&mut self, mut bytes: Vec<u8>, left: &mut Units) {
        let size = bytes.capacity();
        if TEXT_IN_PIECES && size > PIECE {
            let block = bytes.as_ptr();
            bytes.truncate(size - PIECE);
            bytes.shrink_to(size - PIECE);
            // If another allocator stands in for that of glibc and copies, that is once.
            if bytes.as_ptr() == block {
                left.take(128);
                self.push(Garbage::Bytes(bytes));
                return;
            }
        }
        #[cfg(feature = "steptime")]
        if !TEXT_IN_PIECES {
            step_times::text_freed();
        }
        left.take(1 + size / 2048);
    }

    /// Frees slots from the last on. What is inside them goes below the rest, whose
    /// block is given back as far as it is empty.
    fn free_slots(&mut self, mut slots: Vec<ProdSlot>, left: &mut Units) {
        let count = slots.len().min(WINDOW);
        for slot in slots.drain(slots.len() - count..).rev() {
            self.let_go_of(slot);
        }
        left.take(count);
        let_go(count);
        if !slots.is_empty() {
            give_back_end(&mut slots);
            self.push(Garbage::Slots(slots));
        }
    }

    /// Lets go of the children up to the first that nothing else holds, and frees that
    /// one, or lists what is inside it.
    fn free_children<T: Cell>(&mut self, mut children: Children<T>, left: &mut Units) {
        while left.0 > 0
            && let Some(child) = children.pop()
        {
            let shared = child.as_ref().is_none_or(Tree::is_shared);
            left.take(1);
            if shared {
                continue;
            }
            if !children.is_empty() {
                give_back_end(&mut children);
                self.push(T::garbage(core::mem::take(&mut children)));
            }
            match child {
                Some(Tree::Leaf(leaf)) => T::free_leaf(leaf, self, left),
                Some(Tree::Branch(branch)) => self.free_branch(branch),
                None => {}
            }
        }
        if !children.is_empty() {
            give_back_end(&mut children);
            self.push(T::garbage(children));
        }
    }

    /// Lists the children of a branch. None is looked at before its turn: each has its count in
    /// a block of its own, and those lie far apart in memory.
    fn free_branch<T: Cell>(&mut self, mut branch: Rc<Branch<T>>) {
        let Some(children) = Rc::get_mut(&mut branch) else {
            return;
        };
        let_go_of_block();
        let count = children.iter().flatten().count();
        let mut list = Vec::new();
        let listed = !planted_full() && list.try_reserve_exact(count).is_ok();
        asked_outside(count * size_of::<Option<Tree<T>>>());
        for child in children.iter_mut().filter(|child| child.is_some()) {
            if listed {
                list.push(child.take());
            } else if core::mem::needs_drop::<T>() {
                core::mem::forget(child.take());
            } else {
                *child = None;
            }
        }
        if has(Defect::LosesChild) {
            core::mem::forget(list.pop());
        }
        if !list.is_empty() {
            self.push(T::garbage(list));
        }
    }

    /// Frees a leaf of slots, or lists what is inside them.
    fn free_leaf(&mut self, mut leaf: Rc<<ProdSlot as Cell>::Leaf>, left: &mut Units) {
        left.take(WINDOW);
        if let Some(items) = Rc::get_mut(&mut leaf) {
            for item in items {
                self.let_go_of(core::mem::replace(item, ProdSlot::Unit));
            }
            let_go(WINDOW);
        }
    }
}

/// Gives the end of a list that holds nothing any more back to the allocator, which has
/// the rest stay where it is, but for some that copy it to a smaller block. Without
/// `std` it is not known to do so, and nothing waits then.
#[inline]
fn give_back_end<T>(list: &mut Vec<T>) {
    #[cfg(feature = "std")]
    list.shrink_to_fit();
    let _ = list;
}

/// Whether a test has the lists of what waits and of the children of a branch find no memory.
#[inline(always)]
fn planted_full() -> bool {
    #[cfg(test)]
    return LIST_IS_FULL.get();
    #[cfg(not(test))]
    false
}

/// The units that are left.
struct Units(usize);

impl Units {
    #[inline]
    fn take(&mut self, units: usize) {
        #[cfg(test)]
        work(|work| work.freed += units);
        self.0 = self.0.saturating_sub(units);
    }
}

#[cfg(feature = "std")]
std::thread_local! {
    /// The runs that go on in this thread: one, or more where a host runs a program.
    static RUNS: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
    static WAITS: core::cell::Cell<bool> = const { core::cell::Cell::new(false) };
    /// Empty outside a run, so it needs no destructor, and can be reached from those of
    /// other values when the thread ends.
    static WAITING: core::cell::Cell<core::mem::ManuallyDrop<Waiting>> =
        const { core::cell::Cell::new(core::mem::ManuallyDrop::new(Waiting::new())) };
    /// The slots let go of since the blocks that they freed were joined.
    #[cfg(target_env = "gnu")]
    static UNJOINED: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
}

/// Works on the list, which is out of its place meanwhile. So a drop could list more
/// then, but none does (point 2). `WAITS` is set to what `work` gives.
#[cfg(feature = "std")]
fn with_list(work: impl FnOnce(&mut Waiting) -> bool) -> bool {
    let empty = || core::mem::ManuallyDrop::new(Waiting::new());
    let mut waiting = WAITING.replace(empty());
    let mut waits = work(&mut waiting);
    let mut more = WAITING.replace(empty());
    debug_assert!(more.is_empty(), "a drop inside a drop that lists more");
    while let Some(garbage) = more.pop() {
        waiting.push(garbage);
        waits = true;
    }
    WAITING.set(waiting);
    WAITS.set(waits);
    waits
}

/// While one lives, what is dropped waits. The last one of a thread frees all.
struct Deferring;

impl Deferring {
    fn start() -> Self {
        #[cfg(feature = "std")]
        RUNS.set(RUNS.get() + 1);
        Self
    }
}

impl Drop for Deferring {
    fn drop(&mut self) {
        #[cfg(feature = "std")]
        {
            RUNS.set(RUNS.get() - 1);
            if RUNS.get() == 0 {
                free_all();
                with_list(|waiting| {
                    waiting.top = Vec::new();
                    false
                });
            }
        }
    }
}

/// Leaves `garbage` to be freed, and frees some of what waits.
#[inline(never)]
fn defer(garbage: impl IntoIterator<Item = Garbage>) {
    #[cfg(feature = "std")]
    if RUNS.get() > 0 {
        with_list(|waiting| {
            garbage
                .into_iter()
                .for_each(|garbage| waiting.push(garbage));
            while has(Defect::FreesAtOnce) && waiting.free(1 << 20) {}
            waiting.free(UNITS_AT_DROP)
        });
        return;
    }
    free_now(garbage);
}

fn free_now(garbage: impl IntoIterator<Item = Garbage>) {
    let mut waiting = Waiting::new();
    garbage
        .into_iter()
        .for_each(|garbage| waiting.push(garbage));
    while waiting.free(1 << 20) {}
}

#[inline(always)]
fn waits() -> bool {
    #[cfg(feature = "std")]
    return WAITS.get();
    #[cfg(not(feature = "std"))]
    false
}

/// Frees what `units` pay for, if anything waits. Gives `false` once nothing does.
#[inline(always)]
fn pay(units: usize) -> bool {
    #[cfg(feature = "std")]
    if WAITS.get() {
        return free_some(units);
    }
    let _ = units;
    false
}

#[cfg(feature = "std")]
#[inline(never)]
fn free_some(units: usize) -> bool {
    with_list(|waiting| waiting.free(units))
}

/// `pay` for `bytes` that are to be allocated.
#[inline(always)]
fn pay_for(bytes: usize) -> bool {
    pay(bytes.div_ceil(16))
}

fn free_all() {
    while pay(1 << 12) {}
}

/// Whether `fits`, now or after some or all that waits has been freed, and then after
/// the allocator has given back what it keeps.
#[inline]
fn waiting_or(mut fits: impl FnMut() -> bool) -> Result<(), VmError> {
    while !fits() {
        if !pay(1 << 12) {
            return if fits() || give_back() && fits() {
                Ok(())
            } else {
                Err(VmError::AllocationFailure)
            };
        }
    }
    Ok(())
}

/// Has the allocator give the memory that is free in it back to the system. Gives
/// `false` where there was none, or the allocator has no such call.
#[cold]
fn give_back() -> bool {
    #[cfg(all(feature = "std", target_os = "linux", target_env = "gnu"))]
    return firth_vm_glibc_memory::give_back();
    #[cfg(not(all(feature = "std", target_os = "linux", target_env = "gnu")))]
    false
}

/// Before a block of `bytes` that `others` hold too is copied, whole or in part, to be
/// written to: if only what waits holds it besides the program, no copy is needed. The
/// copy of `copied` bytes takes time with its size, so that much is freed first, and
/// all that waits where there is no memory for it.
#[inline(never)]
fn settle(others: impl Fn() -> bool, copied: usize) {
    if others() {
        pay_for(copied);
    }
    #[cfg(feature = "std")]
    if copied >= LARGE {
        let room = copied.saturating_add(MEMORY_LEFT);
        while others() && !(held_memory_fits(room) && can_have(room)) {
            if !pay(1 << 12) {
                return;
            }
        }
    }
}

#[cfg(test)]
std::thread_local! {
    /// `planted_full`, in this thread.
    static LIST_IS_FULL: core::cell::Cell<bool> = const { core::cell::Cell::new(false) };
    /// `asked_outside`, in this thread.
    static OUTSIDE_BYTES: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
    /// What the running step has done.
    static STEP_WORK: core::cell::Cell<Work> = const { core::cell::Cell::new(Work::NONE) };
    /// The most of each in one step or pause.
    static MOST_WORK: core::cell::Cell<Work> = const { core::cell::Cell::new(Work::NONE) };
    /// The steps for which that is kept.
    static WORK_IN: core::cell::Cell<(u64, u64)> = const { core::cell::Cell::new((0, u64::MAX)) };
    /// `allocator()` when the last step ended.
    static AT_STEP: core::cell::Cell<(usize, usize)> = const { core::cell::Cell::new((0, 0)) };
}

/// What a step does, or a pause.
#[cfg(test)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Work {
    /// Bytes that it moves or copies.
    moved: usize,
    /// References that it copies, each of which raises a count somewhere else.
    raised: usize,
    /// Units that it pays for what it frees.
    freed: usize,
    /// Blocks that it asks the allocator for, and gives back to it. They are 0 where
    /// the allocator does not count.
    allocated: usize,
    given_back: usize,
}

#[cfg(test)]
impl Work {
    const NONE: Self = Self {
        moved: 0,
        raised: 0,
        freed: 0,
        allocated: 0,
        given_back: 0,
    };
}

#[cfg(test)]
fn work(change: impl FnOnce(&mut Work)) {
    let mut work = STEP_WORK.get();
    change(&mut work);
    STEP_WORK.set(work);
}

/// The blocks that this thread has asked for, and those that it has given back.
#[cfg(test)]
fn allocator() -> (usize, usize) {
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    return (
        firth_vm_glibc_memory::allocated(),
        firth_vm_glibc_memory::freed(),
    );
    #[cfg(not(all(target_os = "linux", target_env = "gnu")))]
    (0, 0)
}

#[cfg(all(test, target_os = "linux", target_env = "gnu"))]
std::thread_local! {
    /// Asks the allocator what it has not joined, while a test wants to know.
    static ASKS_UNJOINED: core::cell::RefCell<Option<firth_vm_glibc_memory::Unjoined>> =
        const { core::cell::RefCell::new(None) };
    /// The most blocks not joined yet, at a pause or before `join_freed`, and after that.
    static MOST_UNJOINED: core::cell::Cell<[[usize; 2]; 2]> =
        const { core::cell::Cell::new([[0; 2]; 2]) };
}

/// Asks the allocator which blocks it has not joined, if a test wants to know, and keeps
/// the most: those before it was made to, or `after`.
#[cfg(test)]
fn note_unjoined(_after: usize) {
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    ASKS_UNJOINED.with_borrow(|asks| {
        if let Some(asks) = asks {
            let (mut most, now) = (MOST_UNJOINED.get(), asks.blocks());
            most[_after] = [0, 1].map(|kind| most[_after][kind].max(now[kind]));
            MOST_UNJOINED.set(most);
        }
    });
}

/// Ends the count of one step, or of a pause before it.
#[cfg(test)]
fn step_worked(step: u64) {
    let mut done = STEP_WORK.replace(Work::NONE);
    let now = allocator();
    let then = AT_STEP.replace(now);
    done.allocated = now.0 - then.0;
    done.given_back = now.1 - then.1;
    let (from, to) = WORK_IN.get();
    if !(from..to).contains(&step) {
        return;
    }
    let most = MOST_WORK.get();
    MOST_WORK.set(Work {
        moved: most.moved.max(done.moved),
        raised: most.raised.max(done.raised),
        freed: most.freed.max(done.freed),
        allocated: most.allocated.max(done.allocated),
        given_back: most.given_back.max(done.given_back),
    });
}
