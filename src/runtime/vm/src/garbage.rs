// What a run has let go of and has not freed yet. Letting go of a value takes a
// fixed time however large it is: its parts wait in a list, and the steps that come
// after free a few of them each (`pay`).
//
// 1. Time. A drop frees at most `UNITS_AT_DROP` parts, a step that allocates
//    `UNITS_AT_STEP` and one for each 16 bytes that it counts, and a pause of the run
//    `UNITS_AT_PAUSE`. A part is one value, or a piece of a block, and what is inside
//    a value is parts of its own. Only where memory seems to be out are all freed at
//    once (`waiting_or`).
// 2. Memory. A part is at least 16 bytes. So while anything waits, a step frees at
//    least what it allocates, before it allocates it (`memory_counted`, `memory_for`,
//    `grow`, and for the small ones `SMALL_PER_STEP`), and what the program holds and
//    what waits are together no more than what the program held at one time. A block
//    goes when its last item is freed, so at most one block for each level of the
//    list can be counted as free and still be there.
// 3. A run ends for want of memory only when nothing waits.
// 4. The list takes no more memory than what it frees: an entry is 32 bytes, and there
//    is one for each value that is being taken apart, whose own box of more than that
//    was freed first, and a few for the levels of a sequence. It is not counted
//    (`memory.rs`), and grows by blocks of `LISTED` entries, which are never moved.
//    Where the system has no memory for one, what it was to hold is never freed.
// 5. The list is one for each thread and is used only during a run (`Deferring`).
//    Outside one, and without `std`, a drop frees everything before it returns, in a
//    loop, so how deep values nest does not matter. Nothing is left when a run ends,
//    by a panic too, or when a thread does. A drop that comes while the list is in
//    use, which none does, would use a list of its own.

/// The most of a long text that is given back at once.
const PIECE: usize = 1 << 18;
#[cfg(feature = "std")]
const UNITS_AT_DROP: usize = 256;
const UNITS_AT_STEP: usize = 24;
/// What is freed at each pause of the run.
const UNITS_AT_PAUSE: usize = 256;
/// The steps between two pauses while anything waits. Otherwise a run pauses only to
/// check its memory (`STEPS_BETWEEN`).
const STEPS_BETWEEN_PAUSES: u64 = 1 << 10;
/// The parts of 16 bytes or more that a step frees, for what it takes without a count.
const _: () = assert!(UNITS_AT_STEP * 16 >= SMALL_PER_STEP);

/// The parts after which the allocator of glibc is made to join the small blocks that
/// it was given back. It puts that off until the next request of a kilobyte or more,
/// which would then take time that grows with their number.
#[cfg(target_env = "gnu")]
const JOINED_AFTER: usize = 512;

/// The most parts that a leaf is freed for in one piece: twice its items.
const PLAIN: usize = 512;

/// The entries in one block of the list.
const LISTED: usize = 32;

enum Garbage {
    Slots(Vec<ProdSlot>),
    /// A long text.
    Bytes(Vec<u8>),
    Ints(Part<i64>),
    Bools(Part<bool>),
    Items(Part<ProdSlot>),
}

const _: () = assert!(size_of::<Garbage>() <= 32);

/// A part of the tree of a sequence (`chunks.rs`): children of the root, or a leaf or a
/// branch and the first of its items or children that is still there.
enum Part<T: Cell> {
    Root(Vec<Option<Tree<T>>>),
    Leaf(Rc<T::Leaf>, u32),
    Branch(Rc<Branch<T>>, u32),
}

impl<T: Cell> From<Tree<T>> for Part<T> {
    fn from(tree: Tree<T>) -> Self {
        match tree {
            Tree::Leaf(leaf) => Self::Leaf(leaf, 0),
            Tree::Branch(branch) => Self::Branch(branch, 0),
        }
    }
}

/// A stack, since a value is taken apart before what came before it.
struct Waiting {
    top: Vec<Garbage>,
    below: Option<Box<Below>>,
    #[cfg(target_env = "gnu")]
    unjoined: usize,
}

struct Below {
    listed: Vec<Garbage>,
    below: Option<Box<Below>>,
}

/// Whether freeing the slot takes more than one part.
#[inline]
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
        ProdSlot::Text(bytes) => Rc::strong_count(bytes) == 1 && bytes.capacity() > PIECE,
        _ => false,
    }
}

/// The parts that a slot without any inside it counts for: giving the pages of a text
/// back takes time.
#[inline]
fn weight(slot: &ProdSlot) -> usize {
    match slot {
        ProdSlot::Text(bytes) if Rc::strong_count(bytes) == 1 => 1 + (bytes.capacity() >> 11),
        _ => 1,
    }
}

/// The parts that a leaf counts for where no item has any inside it, unless they are many.
#[inline]
fn plain_weight(items: &[ProdSlot]) -> Option<usize> {
    let mut weights = 0;
    for slot in items {
        if has_parts(slot) {
            return None;
        }
        weights += weight(slot);
    }
    (weights <= PLAIN).then_some(weights)
}

/// Whether slots are few and have no parts, so that they can be freed at once.
#[inline]
fn small(slots: &[ProdSlot]) -> bool {
    slots.len() <= 64 && !slots.iter().any(|slot| has_parts(slot) || weight(slot) > 8)
}

/// Drops slots: small ones now, and any others by and by.
#[inline]
fn drop_slots(slots: &mut Vec<ProdSlot>) {
    if !small(slots) {
        defer([Garbage::Slots(core::mem::take(slots))]);
    }
}

impl Waiting {
    const fn new() -> Self {
        Self {
            top: Vec::new(),
            below: None,
            #[cfg(target_env = "gnu")]
            unjoined: 0,
        }
    }

    fn is_empty(&self) -> bool {
        self.top.is_empty() && self.below.is_none()
    }

    fn push(&mut self, garbage: Garbage) {
        if self.top.len() == self.top.capacity() {
            let mut listed = Vec::new();
            if listed.try_reserve_exact(LISTED).is_err() {
                core::mem::forget(garbage);
                return;
            }
            let full = core::mem::replace(&mut self.top, listed);
            if !full.is_empty() {
                let below = self.below.take();
                self.below = Some(Box::new(Below {
                    listed: full,
                    below,
                }));
            }
        }
        self.top.push(garbage);
    }

    fn pop(&mut self) -> Option<Garbage> {
        if self.top.is_empty() {
            let mut below = self.below.take()?;
            self.top = core::mem::take(&mut below.listed);
            self.below = below.below.take();
        }
        self.top.pop()
    }

    /// Lists what is inside a slot that has parts, and frees the slot.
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
                    self.push(Garbage::Ints(Part::Root(items.take_parts().0)));
                }
                Some(ProdSeq::Bools(mut items)) => {
                    self.push(Garbage::Bools(Part::Root(items.take_parts().0)));
                }
                Some(ProdSeq::Items { mut items, .. }) => {
                    let (root, tail) = items.take_parts();
                    if !root.is_empty() {
                        self.push(Garbage::Items(Part::Root(root)));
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

    /// Frees up to about `units` parts. Gives `false` once nothing waits.
    fn free(&mut self, units: usize) -> bool {
        #[cfg(target_env = "gnu")]
        {
            self.unjoined += units;
            if self.unjoined >= JOINED_AFTER {
                self.unjoined = 0;
                // Longer than the blocks that it keeps apart.
                can_have(1 << 12);
            }
        }
        let mut left = Units(units);
        while left.0 > 0 {
            let Some(garbage) = self.pop() else {
                break;
            };
            left.take(1);
            match garbage {
                Garbage::Slots(slots) => self.free_slots(slots, &mut left),
                Garbage::Bytes(mut bytes) => {
                    left.take(128);
                    let kept = bytes.capacity().saturating_sub(PIECE);
                    if kept > 0 {
                        let block = bytes.as_ptr();
                        bytes.truncate(kept);
                        bytes.shrink_to(kept);
                        // An allocator that copies a block to shrink it would copy the
                        // rest again for each piece, so there it goes in one.
                        if bytes.as_ptr() == block {
                            self.push(Garbage::Bytes(bytes));
                        }
                    }
                }
                Garbage::Ints(part) => self.free_part(part, Garbage::Ints, &mut left),
                Garbage::Bools(part) => self.free_part(part, Garbage::Bools, &mut left),
                Garbage::Items(Part::Leaf(leaf, next)) => {
                    self.free_leaf(leaf, next as usize, &mut left);
                }
                Garbage::Items(part) => self.free_part(part, Garbage::Items, &mut left),
            }
        }
        !self.is_empty()
    }

    /// Frees slots from the last on.
    fn free_slots(&mut self, mut slots: Vec<ProdSlot>, left: &mut Units) {
        while let Some(slot) = slots.pop() {
            left.take(weight(&slot));
            let parts = has_parts(&slot);
            if slots.is_empty() {
                slots = Vec::new();
            } else if parts || left.0 == 0 {
                // The list of a quotation's captures can be long.
                if slots.capacity() - slots.len() > PIECE / size_of::<ProdSlot>() {
                    slots.shrink_to_fit();
                }
                self.push(Garbage::Slots(core::mem::take(&mut slots)));
            }
            if parts {
                self.take_apart(slot);
                return;
            }
        }
    }

    /// Frees the items of a leaf from `next` on, if nothing else holds it.
    fn free_leaf(
        &mut self,
        mut leaf: Rc<<ProdSlot as Cell>::Leaf>,
        mut next: usize,
        left: &mut Units,
    ) {
        let Some(items) = Rc::get_mut(&mut leaf) else {
            return;
        };
        // Most leaves have nothing more inside, and go in one piece.
        if next == 0
            && let Some(weight) = plain_weight(items)
        {
            left.take(weight);
            return;
        }
        let mut found = None;
        while let Some(item) = items.get_mut(next) {
            let slot = core::mem::replace(item, ProdSlot::Unit);
            next += 1;
            left.take(weight(&slot));
            if has_parts(&slot) {
                found = Some(slot);
            }
            if found.is_some() || left.0 == 0 {
                break;
            }
        }
        if next < items.len() {
            self.push(Garbage::Items(Part::Leaf(leaf, next as u32)));
        }
        if let Some(slot) = found {
            self.take_apart(slot);
        }
    }

    /// Frees a leaf of numbers, or lets go of one child and lists what is left.
    fn free_part<T: Cell>(&mut self, part: Part<T>, of: fn(Part<T>) -> Garbage, left: &mut Units) {
        match part {
            Part::Root(mut root) => {
                while let Some(child) = root.pop() {
                    if let Some(child) = child {
                        if !root.is_empty() {
                            self.push(of(Part::Root(root)));
                        }
                        self.push(of(child.into()));
                        return;
                    }
                }
            }
            Part::Leaf(..) => left.take(7),
            Part::Branch(mut branch, next) => {
                let Some(children) = Rc::get_mut(&mut branch) else {
                    return;
                };
                let mut rest = children.iter_mut().enumerate().skip(next as usize);
                if let Some((at, child)) =
                    rest.find_map(|(at, child)| child.take().map(|child| (at, child)))
                {
                    if at + 1 < BRANCH {
                        self.push(of(Part::Branch(branch, at as u32 + 1)));
                    }
                    self.push(of(child.into()));
                }
            }
        }
    }
}

/// The parts that may still be freed.
struct Units(usize);

impl Units {
    #[inline]
    fn take(&mut self, parts: usize) {
        #[cfg(test)]
        STEP_WORK.with(|work| {
            let (moved, freed) = work.get();
            work.set((moved, freed + parts));
        });
        self.0 = self.0.saturating_sub(parts);
    }
}

#[cfg(feature = "std")]
std::thread_local! {
    /// The runs that go on in this thread: one, or more where a host runs a program.
    static RUNS: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
    static WAITS: core::cell::Cell<bool> = const { core::cell::Cell::new(false) };
    /// Empty outside a run, so it needs no destructor, and can be reached from those of
    /// other values when the thread ends.
    static WAITING: core::cell::RefCell<core::mem::ManuallyDrop<Waiting>> =
        const { core::cell::RefCell::new(core::mem::ManuallyDrop::new(Waiting::new())) };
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
                WAITING.with(|waiting| {
                    if let Ok(mut waiting) = waiting.try_borrow_mut() {
                        waiting.top = Vec::new();
                    }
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
        let mut garbage = garbage.into_iter();
        let listed = WAITING.with(|waiting| {
            let Ok(mut waiting) = waiting.try_borrow_mut() else {
                return false;
            };
            garbage.by_ref().for_each(|garbage| waiting.push(garbage));
            while has(Defect::FreesAtOnce) && waiting.free(1 << 20) {}
            WAITS.set(waiting.free(UNITS_AT_DROP));
            true
        });
        if !listed {
            free_now(garbage);
        }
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

/// Frees `units` parts of what waits, if anything does. Gives `false` once nothing
/// waits.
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
    let waits = WAITING.with(|waiting| {
        waiting
            .try_borrow_mut()
            .is_ok_and(|mut waiting| waiting.free(units))
    });
    WAITS.set(waits);
    waits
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
        pay(copied / 16);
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
    /// The bytes that the running step has moved or copied, and the parts it has freed.
    static STEP_WORK: core::cell::Cell<(usize, usize)> = const { core::cell::Cell::new((0, 0)) };
    /// The most of each in one step or pause.
    static MOST_WORK: core::cell::Cell<(usize, usize)> = const { core::cell::Cell::new((0, 0)) };
    /// The step from which on that is kept.
    static WORK_FROM: core::cell::Cell<u64> = const { core::cell::Cell::new(0) };
}

/// Ends the count of one step, or of a pause before it.
#[cfg(test)]
fn step_worked(step: u64) {
    let (moved, freed) = STEP_WORK.take();
    if step < WORK_FROM.get() {
        return;
    }
    let most = MOST_WORK.get();
    MOST_WORK.set((most.0.max(moved), most.1.max(freed)));
}
