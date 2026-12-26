// The items of a sequence in the production executor. A sequence of at most one leaf
// (1,024 integers, 8,192 booleans or 256 other values) is a single block, `Near`. A
// longer one is `Far`: its last items are in a block of their own, the tail, and the
// others in leaves under a tree of branches with 128 children. Each leaf and branch has
// a reference count, so two sequences share those that they have in common.
//
// What holds between two operations:
//
// 1. No block has more than a leaf's items, or 128 children, and only a block that has
//    fewer is ever moved to a larger one. So an append moves at most a leaf, and one
//    path to it, however long the sequence is.
// 2. `in_tree` is a whole number of leaves. The tail has at most a leaf's items: a full
//    one goes into the tree at the next append, so that items added and removed one
//    at a time at the edge of a leaf do not move it each time. A `Far` that has been cut has a tree.
// 3. A slice leaves a tree as it is, but for the paths to its two ends. The leaves before
//    `start` and after the end are gone, and so are the items before `start` in its
//    leaf: `BLANK` is there instead. Nothing outside a sequence is kept by it, but for
//    numbers. The places before `start` in its leaf are at most one for each `HIDDEN`
//    items. The items of a slice that would have more are moved to blocks of their own.
// 4. A leaf or a branch is written to only while nothing else holds it, nor any branch
//    above it. One that something holds is copied first, so a write copies at most
//    one path, also where only what waits to be freed (`garbage.rs`) holds the rest.
// 5. The memory for all that an operation makes is counted before the first change
//    (`memory_for`), and then its blocks, of which none is larger than a leaf and its
//    counts, are allocated by calls that cannot fail (`memory.rs`).

/// The bits of an index that each branch takes.
const BRANCH_BITS: u32 = 7;
const BRANCH: usize = 1 << BRANCH_BITS;

/// A slice of a sequence that something else holds too is copied whole if it has at most
/// this many bytes. A longer one shares its leaves and copies the paths to its ends; it
/// then keeps up to a leaf and some branches that it does not need. A slice of all shares
/// them too.
const COPIED_WHOLE: usize = 1 << 17;
/// The places that a sequence hides in its first leaf are at most one for this many items.
/// A cut that would leave more copies the items instead, less than 16 leaves. That hides
/// nothing, so before the next such copy more than one place is cut off for each 16 items
/// that it copies.
const HIDDEN: usize = 16;
/// `copy_range` relies on it: a slice longer than what it copies whole hides less.
const _: () = {
    assert!((HIDDEN << 10) * size_of::<i64>() <= COPIED_WHOLE);
    assert!((HIDDEN << 13) * size_of::<bool>() <= COPIED_WHOLE);
    assert!((HIDDEN << 8) * size_of::<ProdSlot>() <= COPIED_WHOLE);
};
/// The room that a last block gets when a cut leaves it `length` items and room for more than
/// four times as many. As many again can be added before it grows, so that items cut off
/// and added by turns do not move it each time.
fn less_room(capacity: usize, length: usize) -> Option<usize> {
    (capacity > 4 * length.max(4)).then_some(2 * length)
}

/// What a freed leaf or branch counts for in `let_go`. The allocator looks at one longer
/// than at a small block, and sorts it among others.
const BLOCK_UNJOINED: usize = 16;

/// What a sequence is made of: integers, booleans or slots.
trait Cell: Clone + 'static {
    /// What a place holds that no item is in.
    const BLANK: Self;
    /// The bits of an index that a leaf takes.
    const LEAF_BITS: u32;
    /// `[Self; 1 << LEAF_BITS]`.
    type Leaf: AsRef<[Self]> + AsMut<[Self]> + Clone;
    /// As many items as a leaf has, in the box that they are in.
    fn whole_leaf(items: Rc<[Self]>) -> Rc<Self::Leaf>;
    /// A leaf of what is in `tail`, which is then empty, and of two lists, which together
    /// are as many items as a leaf has.
    fn leaf(tail: &mut Vec<Self>, one: &[Self], two: &[Self]) -> Rc<Self::Leaf>;
    /// What the list of `garbage.rs` holds of a tree.
    fn garbage(children: Children<Self>) -> Garbage;
    /// Frees a leaf that nothing else holds.
    fn free_leaf(leaf: Rc<Self::Leaf>, waiting: &mut Waiting, left: &mut Units);
    /// What is left to free of items that were let go, or none if they are gone.
    fn let_go(items: Vec<Self>) -> Option<Garbage>;
}

/// `Cell::leaf` for numbers: copies of memory, which are several times as fast as an
/// iterator over the lists.
fn packed_leaf<T: Copy, const LEAF: usize>(
    blank: T,
    tail: &mut Vec<T>,
    one: &[T],
    two: &[T],
) -> Rc<[T; LEAF]> {
    let mut leaf = Rc::new([blank; LEAF]);
    if let Some(items) = Rc::get_mut(&mut leaf) {
        let (first, rest) = items.split_at_mut(tail.len());
        let (second, third) = rest.split_at_mut(one.len());
        first.copy_from_slice(tail);
        second.copy_from_slice(one);
        third.copy_from_slice(two);
    }
    tail.clear();
    leaf
}

macro_rules! packed_cell {
    ($item:ty, $blank:expr, $bits:expr, $garbage:path) => {
        impl Cell for $item {
            const BLANK: Self = $blank;
            const LEAF_BITS: u32 = $bits;
            type Leaf = [Self; 1 << $bits];
            fn whole_leaf(items: Rc<[Self]>) -> Rc<Self::Leaf> {
                items.try_into().expect("as many items as a leaf has")
            }
            fn leaf(tail: &mut Vec<Self>, one: &[Self], two: &[Self]) -> Rc<Self::Leaf> {
                packed_leaf($blank, tail, one, two)
            }
            fn garbage(children: Children<Self>) -> Garbage {
                $garbage(children)
            }
            fn free_leaf(_: Rc<Self::Leaf>, _: &mut Waiting, left: &mut Units) {
                left.take(7);
                let_go_of_block();
            }
            #[inline]
            fn let_go(_: Vec<Self>) -> Option<Garbage> {
                None
            }
        }
    };
}

packed_cell!(i64, 0, 10, Garbage::Ints);
packed_cell!(bool, false, 13, Garbage::Bools);

impl Cell for ProdSlot {
    const BLANK: Self = Self::Unit;
    const LEAF_BITS: u32 = 8;
    type Leaf = [Self; 1 << 8];
    fn whole_leaf(items: Rc<[Self]>) -> Rc<Self::Leaf> {
        items.try_into().expect("as many items as a leaf has")
    }
    fn leaf(tail: &mut Vec<Self>, one: &[Self], two: &[Self]) -> Rc<Self::Leaf> {
        if one.is_empty() && two.is_empty() {
            return Self::whole_leaf(tail.drain(..).collect());
        }
        // A list and a copy of it are faster than an iterator over all three.
        // `room_for_leaves` counts one of them for all the leaves of an operation.
        asked_outside(size_of::<Self::Leaf>());
        let mut items = Vec::with_capacity(1 << Self::LEAF_BITS);
        items.append(tail);
        items.extend_from_slice(one);
        items.extend_from_slice(two);
        Self::whole_leaf(items.into())
    }
    fn garbage(children: Children<Self>) -> Garbage {
        Garbage::Items(children)
    }
    fn free_leaf(leaf: Rc<Self::Leaf>, waiting: &mut Waiting, left: &mut Units) {
        waiting.free_leaf(leaf, left);
    }
    #[inline]
    fn let_go(mut items: Vec<Self>) -> Option<Garbage> {
        let_go_of_few(&mut items);
        (!items.is_empty()).then_some(Garbage::Slots(items))
    }
}

type Branch<T> = [Option<Tree<T>>; BRANCH];

/// A leaf, or a branch. The depth says which it is, so that reading one is a loop over
/// a number that the sequence keeps.
enum Tree<T: Cell> {
    Leaf(Rc<T::Leaf>),
    Branch(Rc<Branch<T>>),
}

impl<T: Cell> Tree<T> {
    /// Whether something else holds it too.
    #[inline]
    fn is_shared(&self) -> bool {
        match self {
            Self::Leaf(leaf) => Rc::strong_count(leaf) > 1,
            Self::Branch(branch) => Rc::strong_count(branch) > 1,
        }
    }
}

impl<T: Cell> Clone for Tree<T> {
    fn clone(&self) -> Self {
        match self {
            Self::Leaf(leaf) => Self::Leaf(Rc::clone(leaf)),
            Self::Branch(branch) => Self::Branch(Rc::clone(branch)),
        }
    }
}

/// The items of a sequence. A short one takes no more room than a `Vec`.
#[derive(Clone)]
enum Chunks<T: Cell> {
    Near(Vec<T>),
    Far(Box<Far<T>>),
}

const _: () = assert!(size_of::<Chunks<ProdSlot>>() == size_of::<Vec<ProdSlot>>());

/// A sequence longer than a leaf, or one that was.
struct Far<T: Cell> {
    tail: Vec<T>,
    /// The places before the tail.
    in_tree: usize,
    /// The place of the first item.
    start: usize,
    /// The children of the root of the tree. It is a list, since the tree of most
    /// sequences has few leaves.
    root: Children<T>,
    /// How far a place is shifted for its index in `root`: `LEAF_BITS` where the
    /// children are leaves, and `BRANCH_BITS` more for each level of branches.
    shift: u32,
}

/// What a leaf takes, and a branch, with two counts and what the allocator adds.
const fn leaf_block<T: Cell>() -> usize {
    size_of::<T::Leaf>() + 32
}
const BRANCH_BLOCK: usize = size_of::<Branch<ProdSlot>>() + 32;

/// Notes bytes that a step moves or copies.
#[inline(always)]
fn moved(_bytes: usize) {
    #[cfg(test)]
    work(|work| work.moved += _bytes);
}

/// The same where they are copies: each reference among them raises a count, which lies in
/// the block that it refers to.
#[inline(always)]
fn copied<C>(_count: usize) {
    moved(_count * size_of::<C>());
    raised::<C>(_count);
}

/// The counts that copies raise, where the bytes are noted elsewhere.
#[inline(always)]
fn raised<C>(_count: usize) {
    #[cfg(test)]
    if core::mem::needs_drop::<C>() {
        work(|work| work.raised += _count);
    }
}

impl<T: Cell> Drop for Chunks<T> {
    #[inline]
    fn drop(&mut self) {
        if core::mem::needs_drop::<T>()
            && let Self::Near(items) = self
            && !items.is_empty()
            && let Some(garbage) = T::let_go(core::mem::take(items))
        {
            defer([garbage]);
        }
    }
}

impl<T: Cell> Drop for Far<T> {
    fn drop(&mut self) {
        let root = core::mem::take(&mut self.root);
        let root = (!root.is_empty()).then(|| T::garbage(root));
        let tail = T::let_go(core::mem::take(&mut self.tail));
        if root.is_some() || tail.is_some() {
            defer(root.into_iter().chain(tail));
        }
    }
}

impl<T: Cell> Clone for Far<T> {
    fn clone(&self) -> Self {
        Self {
            tail: self.tail.clone(),
            root: self.root.clone(),
            ..*self
        }
    }
}

impl<T: Cell + core::fmt::Debug> core::fmt::Debug for Chunks<T> {
    fn fmt(&self, out: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        out.debug_list().entries(self.parts()).finish()
    }
}

/// Room for `additional` more in a block that will have at most a leaf's items.
fn grow_block<T: Cell>(items: &mut Vec<T>, additional: usize) -> Result<(), VmError> {
    let needed = items.len() + additional;
    if items.capacity() >= needed {
        let written = additional * size_of::<T>();
        if written > SMALL_PER_STEP {
            return memory_counted(written);
        }
        return Ok(());
    }
    #[cfg(test)]
    if planted_failure() {
        return Err(VmError::AllocationFailure);
    }
    let room = needed.max(items.capacity() * 2).clamp(4, 1 << T::LEAF_BITS);
    pay_for(room * size_of::<T>());
    waiting_or(|| items.try_reserve_exact(room - items.len()).is_ok())?;
    moved(items.len() * size_of::<T>());
    allocated(room * size_of::<T>())
}

/// Memory for what `extend` makes when it adds `additional` items to a tail of `length`,
/// which are more than fit there, after `in_tree` places under `root`, each child of which
/// has `1 << shift` of them.
fn room_for_leaves<T: Cell>(
    length: usize,
    additional: usize,
    (in_tree, root, shift): (usize, &Children<T>, u32),
) -> Result<(), VmError> {
    let items = length
        .checked_add(additional)
        .ok_or(VmError::AllocationFailure)?;
    let leaves = (items - 1) >> T::LEAF_BITS;
    let levels = ((shift - T::LEAF_BITS) / BRANCH_BITS) as usize;
    let places = in_tree.saturating_add(leaves << T::LEAF_BITS);
    let children = places.div_ceil(1 << shift);
    // A branch for each 128 leaves, those of one path, which may be shared, one that is
    // not filled, and a new root.
    let branches = if levels > 0 || children > BRANCH {
        leaves / BRANCH + levels + 2
    } else {
        0
    };
    // The list of the children of the root becomes twice as long each time that it is
    // full: in all that is less than four times what it is for in the end.
    let list = if children > root.capacity() {
        4 * children.clamp(4, BRANCH) * size_of::<Option<Tree<T>>>()
    } else {
        0
    };
    let tail = if additional > 1 {
        // And the list that `Cell::leaf` makes for slots, one at a time.
        size_of::<T::Leaf>() << u32::from(core::mem::needs_drop::<T>())
    } else {
        // The full one, which is empty then.
        0
    };
    memory_for(
        leaves
            .saturating_mul(leaf_block::<T>())
            .saturating_add(branches.saturating_mul(BRANCH_BLOCK))
            .saturating_add(list + tail + size_of::<Far<T>>()),
    )
}

/// Empties `items` and gives what is then to be freed.
fn blank<T: Cell>(items: &mut [T]) -> Option<Garbage> {
    if let [item] = items {
        // Its own drop leaves it to be freed, if it is large.
        *item = T::BLANK;
        return None;
    }
    let taken = |item: &mut T| core::mem::replace(item, T::BLANK);
    T::let_go(items.iter_mut().map(taken).collect())
}

impl<T: Cell> Chunks<T> {
    const LEAF: usize = 1 << T::LEAF_BITS;

    const fn new() -> Self {
        Self::Near(Vec::new())
    }

    fn is_far(&self) -> bool {
        matches!(self, Self::Far(_))
    }

    #[inline(always)]
    fn len(&self) -> usize {
        match self {
            Self::Near(items) => items.len(),
            Self::Far(far) => far.len(),
        }
    }

    #[inline(always)]
    fn get(&self, index: usize) -> Option<&T> {
        match self {
            Self::Near(items) => items.get(index),
            Self::Far(far) => far.get(index),
        }
    }

    /// The item at `index`, to be written to, and how many items were copied for that.
    /// `write_room` has made sure of the memory.
    #[inline]
    fn get_mut(&mut self, index: usize) -> Option<(&mut T, usize)> {
        match self {
            Self::Near(items) => Some((items.get_mut(index)?, 0)),
            Self::Far(far) => far.get_mut(index),
        }
    }

    /// The same, if nothing has to be copied.
    #[inline(always)]
    fn own_mut(&mut self, index: usize) -> Option<&mut T> {
        match self {
            Self::Near(items) => items.get_mut(index),
            Self::Far(far) => far.own_mut(index),
        }
    }

    /// Moves `item` to the end, if there is room in the last block.
    #[inline(always)]
    fn push_in_room(&mut self, item: &mut T) -> bool {
        let block = match self {
            Self::Near(items) => items,
            Self::Far(far) => &mut far.tail,
        };
        let room = block.len() < block.capacity().min(Self::LEAF);
        if room {
            block.push(core::mem::replace(item, T::BLANK));
        }
        room
    }

    /// Before a write at `index`, which is inside: memory for what it copies.
    #[inline]
    fn write_room(&self, index: usize) -> Result<(), VmError> {
        if let Self::Far(far) = self
            && let place = far.start + index
            && place < far.in_tree
            && let copied = far.shared_bytes(place)
            && copied > 0
        {
            return memory_for(copied);
        }
        Ok(())
    }

    /// Before a cut to the items from `start` to `end`, which are inside: the same.
    fn cut_room(&self, start: usize, end: usize) -> Result<(), VmError> {
        let bytes = match self {
            Self::Near(items) => {
                let gone = if core::mem::needs_drop::<T>() {
                    (items.len() - (end - start)).saturating_sub(1)
                } else {
                    0
                };
                let room = less_room(items.capacity(), end - start).unwrap_or(0);
                (gone + room) * size_of::<T>()
            }
            Self::Far(far) => far.cut_bytes(start, end, false),
        };
        if bytes > 0 {
            memory_for(bytes)?;
        }
        Ok(())
    }

    /// Makes sure of the memory for `additional` more items, so that `push` for one, or
    /// `extend` for any number, cannot fail.
    fn grow(&mut self, additional: usize) -> Result<(), VmError> {
        if has(Defect::Doubles)
            && let Self::Near(items) = self
        {
            if items.capacity() - items.len() < additional {
                // Into a new block, as when another lies after the old one. An allocator
                // that can make the old one longer hides the defect.
                moved(items.len() * size_of::<T>());
                let room = (2 * items.capacity()).max(items.len() + additional);
                let mut longer = Vec::with_capacity(room);
                longer.append(items);
                *items = longer;
            }
            return Ok(());
        }
        match self {
            Self::Near(items) if items.len().saturating_add(additional) <= Self::LEAF => {
                grow_block(items, additional)
            }
            Self::Near(items) => {
                room_for_leaves::<T>(items.len(), additional, Far::NO_TREE)?;
                let mut far = Far::new(core::mem::take(items));
                if additional == 1 {
                    far.plant();
                }
                *self = Self::Far(Box::new(far));
                Ok(())
            }
            Self::Far(far) => far.grow(additional),
        }
    }

    /// Adds an item; `grow` has made room for one.
    #[inline]
    fn push(&mut self, item: T) {
        match self {
            Self::Near(items) => items.push(item),
            Self::Far(far) => far.tail.push(item),
        }
    }

    /// Adds `items`, and maybe the first of `next` too: a leaf that is made of two others
    /// is written once. It gives how many of those. `grow` has made sure of the memory
    /// for the items and for the `more` to come after them, which `next` is a part of.
    fn extend(&mut self, items: &[T], next: &[T], more: usize) -> usize {
        let taken = match self {
            Self::Near(block) => {
                block.extend_from_slice(items);
                0
            }
            Self::Far(far) => far.extend(items, next, more),
        };
        copied::<T>(items.len() + taken);
        taken
    }

    /// The same with the items of `other`.
    fn append(&mut self, other: &Self) {
        self.append_range(other, 0, other.len(), 0);
    }

    fn append_range(&mut self, other: &Self, start: usize, end: usize, more: usize) {
        let run_at = |at: usize| {
            let run = if at < end { other.run(at) } else { &[] };
            &run[..run.len().min(end - at)]
        };
        let mut at = start;
        while at < end {
            let run = run_at(at);
            at += run.len();
            at += self.extend(run, run_at(at), end - at + more);
        }
    }

    /// The items from `index` to the end of the block that it is in.
    fn run(&self, index: usize) -> &[T] {
        match self {
            Self::Near(items) => &items[index..],
            Self::Far(far) => far.run(index),
        }
    }

    fn parts(&self) -> Parts<'_, T> {
        match self {
            Self::Near(items) => Parts::of(items),
            Self::Far(far) => {
                let first = far.run(0);
                Parts {
                    now: first.iter(),
                    more: far.len() - first.len(),
                    of: Some(&**far as &dyn Runs<T>),
                }
            }
        }
    }

    /// Keeps the items from `start` to `end`, which are inside. Gives how many were
    /// copied. `cut_room` has made sure of the memory.
    fn cut(&mut self, start: usize, end: usize) -> usize {
        let copied = self.cut_to(start, end);
        let block = match self {
            Self::Near(items) => items,
            Self::Far(far) => &mut far.tail,
        };
        if let Some(room) = less_room(block.capacity(), block.len())
            && !has(Defect::KeepsRoom)
        {
            let mut less = Vec::new();
            if less.try_reserve_exact(room).is_ok() {
                less.append(block);
                *block = less;
            }
        }
        copied
    }

    fn cut_to(&mut self, start: usize, end: usize) -> usize {
        match self {
            Self::Near(items) => {
                let mut gone: Vec<T> = if core::mem::needs_drop::<T>() && end - start < items.len()
                {
                    let mut gone = Vec::with_capacity(items.len() - (end - start));
                    gone.extend(items.drain(end..));
                    gone
                } else {
                    items.truncate(end);
                    Vec::new()
                };
                gone.extend(
                    items
                        .drain(..start)
                        .filter(|_| core::mem::needs_drop::<T>()),
                );
                if let Some(garbage) = T::let_go(gone) {
                    defer([garbage]);
                }
                0
            }
            Self::Far(far) => {
                let copied = far.cut(start, end);
                if far.root.is_empty() {
                    *self = Self::Near(core::mem::take(&mut far.tail));
                }
                copied
            }
        }
    }

    /// The items from `start` to `end`, with memory made sure of for `additional` more,
    /// and how many were copied. It shares the leaves with this sequence, unless it is a
    /// short part of it.
    fn copy_range(
        &self,
        start: usize,
        end: usize,
        additional: usize,
    ) -> Result<(Self, usize), VmError> {
        let length = end - start;
        if let Self::Far(far) = self
            && (length == far.len() || length > (COPIED_WHOLE / size_of::<T>()).max(Self::LEAF))
            && !has(Defect::CopiesWhole)
        {
            let (far, copied) = far.sharing(start, end, additional)?;
            return Ok((Self::Far(Box::new(far)), copied));
        }
        let mut copy = Self::new();
        copy.grow(
            length
                .checked_add(additional)
                .ok_or(VmError::AllocationFailure)?,
        )?;
        copy.append_range(self, start, end, additional);
        Ok((copy, length))
    }

    /// The items of a vector, whose memory is not counted: a value from outside the
    /// run, or one that a handler of another registry made.
    fn from_vec(items: Vec<T>) -> Self {
        if items.len() <= Self::LEAF {
            return Self::Near(items);
        }
        Self::Far(Box::new(Far::of_items(items.into_iter())))
    }

    /// Items that a primitive makes.
    fn of_items(items: impl ExactSizeIterator<Item = T>) -> Result<Self, VmError> {
        let length = items.len();
        if length <= Self::LEAF {
            let mut block = Vec::new();
            reserve(&mut block, length)?;
            block.extend(items);
            return Ok(Self::Near(block));
        }
        room_for_leaves::<T>(0, length, Far::NO_TREE)?;
        Ok(Self::Far(Box::new(Far::of_items(items))))
    }

    /// Takes out what is inside.
    fn take_parts(&mut self) -> (Children<T>, Vec<T>) {
        match self {
            Self::Near(items) => (Vec::new(), core::mem::take(items)),
            Self::Far(far) => (
                core::mem::take(&mut far.root),
                core::mem::take(&mut far.tail),
            ),
        }
    }

    #[cfg(test)]
    fn each_mut(&mut self, mut change: impl FnMut(&mut T)) {
        for index in 0..self.len() {
            change(self.get_mut(index).expect("an item").0);
        }
    }
}

impl<T: Cell> Far<T> {
    const LEAF: usize = 1 << T::LEAF_BITS;

    /// For `room_for_leaves`.
    const NO_TREE: (usize, &'static Children<T>, u32) = (0, &Vec::new(), T::LEAF_BITS);

    const fn new(tail: Vec<T>) -> Self {
        Self {
            tail,
            in_tree: 0,
            start: 0,
            root: Vec::new(),
            shift: T::LEAF_BITS,
        }
    }

    fn of_items(mut items: impl ExactSizeIterator<Item = T>) -> Self {
        let mut far = Self::new(Vec::new());
        moved(items.len() * size_of::<T>());
        while items.len() > Self::LEAF {
            let leaf: Rc<[T]> = items.by_ref().take(Self::LEAF).collect();
            far.plant_leaf(T::whole_leaf(leaf));
        }
        far.tail = Vec::with_capacity(items.len());
        far.tail.extend(items);
        far
    }

    #[inline(always)]
    fn len(&self) -> usize {
        self.in_tree + self.tail.len() - self.start
    }

    /// The levels of branches below the root.
    fn levels(&self) -> usize {
        ((self.shift - T::LEAF_BITS) / BRANCH_BITS) as usize
    }

    #[inline(always)]
    fn get(&self, index: usize) -> Option<&T> {
        let place = index.checked_add(self.start)?;
        if place >= self.in_tree {
            self.tail.get(place - self.in_tree)
        } else {
            self.leaf_at(place)?.get(place & (Self::LEAF - 1))
        }
    }

    /// The leaf that has a place of the tree.
    #[inline(always)]
    fn leaf_at(&self, place: usize) -> Option<&[T]> {
        let mut shift = self.shift;
        let mut node = self.root.get(place >> shift)?.as_ref()?;
        loop {
            match node {
                Tree::Leaf(leaf) => return Some((**leaf).as_ref()),
                Tree::Branch(branch) => {
                    shift -= BRANCH_BITS;
                    node = branch[(place >> shift) & (BRANCH - 1)].as_ref()?;
                }
            }
        }
    }

    /// The same, to be written to: what something else holds is copied first. Gives how
    /// many items were.
    fn leaf_mut(&mut self, place: usize) -> Option<(&mut [T], usize)> {
        let mut shift = self.shift;
        let mut node = self.root.get_mut(place >> shift)?.as_mut()?;
        loop {
            match node {
                Tree::Leaf(leaf) => {
                    let copied = if Rc::strong_count(leaf) > 1 {
                        copied::<T>(Self::LEAF);
                        Self::LEAF
                    } else {
                        0
                    };
                    return Some((Rc::make_mut(leaf).as_mut(), copied));
                }
                Tree::Branch(branch) => {
                    shift -= BRANCH_BITS;
                    if Rc::strong_count(branch) > 1 {
                        copied::<Option<Tree<T>>>(BRANCH);
                    }
                    node = Rc::make_mut(branch)[(place >> shift) & (BRANCH - 1)].as_mut()?;
                }
            }
        }
    }

    /// The same, if nothing else holds any of the path.
    #[inline(always)]
    fn own_leaf(&mut self, place: usize) -> Option<&mut [T]> {
        let mut shift = self.shift;
        let mut node = self.root.get_mut(place >> shift)?.as_mut()?;
        loop {
            match node {
                Tree::Leaf(leaf) => return Some(Rc::get_mut(leaf)?.as_mut()),
                Tree::Branch(branch) => {
                    shift -= BRANCH_BITS;
                    node = Rc::get_mut(branch)?[(place >> shift) & (BRANCH - 1)].as_mut()?;
                }
            }
        }
    }

    /// What `leaf_mut` allocates: the blocks from the first that something else holds.
    fn shared_bytes(&self, place: usize) -> usize {
        let mut shift = self.shift;
        let mut node = self.root.get(place >> shift).and_then(Option::as_ref);
        let (mut shared, mut bytes) = (false, 0);
        while let Some(tree) = node {
            match tree {
                Tree::Leaf(leaf) => {
                    if shared || Rc::strong_count(leaf) > 1 {
                        bytes += leaf_block::<T>();
                    }
                    break;
                }
                Tree::Branch(branch) => {
                    shared |= Rc::strong_count(branch) > 1;
                    if shared {
                        bytes += BRANCH_BLOCK;
                    }
                    shift -= BRANCH_BITS;
                    node = branch[(place >> shift) & (BRANCH - 1)].as_ref();
                }
            }
        }
        bytes
    }

    #[inline]
    fn get_mut(&mut self, index: usize) -> Option<(&mut T, usize)> {
        let place = index.checked_add(self.start)?;
        if place >= self.in_tree {
            return Some((self.tail.get_mut(place - self.in_tree)?, 0));
        }
        let (leaf, copied) = self.leaf_mut(place)?;
        Some((leaf.get_mut(place & (Self::LEAF - 1))?, copied))
    }

    #[inline(always)]
    fn own_mut(&mut self, index: usize) -> Option<&mut T> {
        let place = index.checked_add(self.start)?;
        if place >= self.in_tree {
            self.tail.get_mut(place - self.in_tree)
        } else {
            self.own_leaf(place)?.get_mut(place & (Self::LEAF - 1))
        }
    }

    fn grow(&mut self, additional: usize) -> Result<(), VmError> {
        let length = self.tail.len();
        if length.saturating_add(additional) <= Self::LEAF {
            return grow_block(&mut self.tail, additional);
        }
        room_for_leaves::<T>(length, additional, (self.in_tree, &self.root, self.shift))?;
        if additional == 1 {
            self.plant();
        }
        Ok(())
    }

    /// Moves the full tail into the tree. Its block stays, for the items to come.
    fn plant(&mut self) {
        moved(size_of::<T::Leaf>());
        let leaf = T::leaf(&mut self.tail, &[], &[]);
        self.plant_leaf(leaf);
    }

    /// Adds a leaf at the end of the tree. The tail is empty.
    fn plant_leaf(&mut self, leaf: Rc<T::Leaf>) {
        let place = self.in_tree;
        self.in_tree += Self::LEAF;
        if place >> self.shift >= BRANCH {
            let mut children = core::mem::take(&mut self.root).into_iter();
            let branch: Branch<T> = core::array::from_fn(|_| children.next().flatten());
            self.root = vec![Some(Tree::Branch(Rc::new(branch)))];
            self.shift += BRANCH_BITS;
        }
        let mut shift = self.shift;
        let at = place >> shift;
        if at >= self.root.len() {
            self.root.resize(at + 1, None);
        }
        let mut child = &mut self.root[at];
        while shift > T::LEAF_BITS {
            shift -= BRANCH_BITS;
            let empty = || Tree::Branch(Rc::new([const { None }; BRANCH]));
            let Tree::Branch(branch) = child.get_or_insert_with(empty) else {
                unreachable!("a leaf above the last level");
            };
            if Rc::strong_count(branch) > 1 {
                copied::<Option<Tree<T>>>(BRANCH);
            }
            child = &mut Rc::make_mut(branch)[(place >> shift) & (BRANCH - 1)];
        }
        *child = Some(Tree::Leaf(leaf));
    }

    /// `Chunks::extend`.
    fn extend(&mut self, mut items: &[T], next: &[T], more: usize) -> usize {
        loop {
            let room = Self::LEAF - self.tail.len();
            if self.tail.is_empty()
                && items.len() < room
                && items.len() + next.len() >= room
                && items.len() + more > room
            {
                let taken = room - items.len();
                let leaf = T::leaf(&mut self.tail, items, &next[..taken]);
                self.plant_leaf(leaf);
                return taken;
            }
            if items.len() < room || items.len() + more == room {
                // The tail that is left has the room that it needs. One of a whole leaf
                // was made by appends, and stays for the next ones.
                let length = self.tail.len() + (items.len() + more).min(room);
                if self.tail.capacity() < length {
                    self.tail.reserve_exact(length - self.tail.len());
                }
                self.tail.extend_from_slice(items);
                return 0;
            }
            let (now, rest) = items.split_at(room);
            let leaf = T::leaf(&mut self.tail, now, &[]);
            self.plant_leaf(leaf);
            items = rest;
        }
    }

    fn run(&self, index: usize) -> &[T] {
        let place = index + self.start;
        if place >= self.in_tree {
            self.tail.get(place - self.in_tree..).unwrap_or(&[])
        } else {
            let leaf = self.leaf_at(place).unwrap_or(&[]);
            leaf.get(place & (Self::LEAF - 1)..).unwrap_or(&[])
        }
    }

    /// A sequence of the items from `start` to `end` that shares the leaves of this one.
    fn sharing(
        &self,
        start: usize,
        end: usize,
        additional: usize,
    ) -> Result<(Self, usize), VmError> {
        let in_tail = (self.start + end).saturating_sub(self.in_tree);
        // More than the tail has room for gets it from `grow`.
        let length = (in_tail + additional).clamp(in_tail, Self::LEAF);
        memory_for(
            (length + self.root.len() * 2) * size_of::<T>().max(8)
                + size_of::<Self>()
                + self.cut_bytes(start, end, true),
        )?;
        let mut tail = Vec::with_capacity(length);
        tail.extend_from_slice(&self.tail[..in_tail]);
        copied::<T>(in_tail);
        copied::<Option<Tree<T>>>(self.root.len());
        let mut copy = Self {
            tail,
            root: self.root.clone(),
            ..*self
        };
        // The tail ends where the items do, if they reach it.
        let copied = in_tail + copy.cut(start, end);
        // A cut that ends in the tree has made another tail.
        if copy.tail.capacity() < copy.tail.len() + additional {
            copy.grow(additional)?;
        }
        Ok((copy, copied))
    }

    /// What a cut allocates, at most. `shared` says that a copy is cut, whose tree this
    /// sequence holds too.
    fn cut_bytes(&self, start: usize, end: usize, shared: bool) -> usize {
        let item = if core::mem::needs_drop::<T>() {
            size_of::<T>()
        } else {
            0
        };
        // For each level a branch, or a list of the children that go, and two lists where
        // the level is not needed any more.
        let path = (3 * self.levels() + 1) * BRANCH_BLOCK + 1024;
        let (start, end) = (self.start + start, self.start + end);
        if self.hides_much(start, end) {
            let items = end - start;
            // The leaves, the block that they are filled in, the last block, and the list
            // of up to 16 leaves, which doubles.
            return items / Self::LEAF * leaf_block::<T>()
                + (items.min(Self::LEAF) + items % Self::LEAF) * size_of::<T>()
                + 32 * size_of::<Option<Tree<T>>>();
        }
        let leaf_of = |place: usize| place >> T::LEAF_BITS;
        // The last block again, if it would have much room to spare.
        let less = |capacity: usize, in_tree: usize| {
            less_room(capacity, end - in_tree.max(start)).unwrap_or(0) * size_of::<T>()
        };
        let mut bytes = 0;
        let mut in_tree = self.in_tree;
        if end < in_tree {
            in_tree = end & !(Self::LEAF - 1);
            bytes += size_of::<T::Leaf>() + path + less(end - in_tree, in_tree);
        } else if !shared {
            let gone = in_tree + self.tail.len() - end;
            bytes += gone.saturating_sub(1) * item + less(self.tail.capacity(), in_tree);
        }
        if start >= in_tree {
            return bytes + (start - in_tree) * item;
        }
        if leaf_of(start) > leaf_of(self.start) {
            bytes += path;
        }
        if item > 0 && start > self.start {
            bytes += if shared {
                leaf_block::<T>() + path
            } else {
                let from = self.start.max(start & !(Self::LEAF - 1));
                (start - from).saturating_sub(1) * item + self.shared_bytes(start)
            };
        }
        bytes
    }

    /// Whether a cut to these places would hide more than a part in `HIDDEN` of what it
    /// keeps, before it in its first leaf. Each version of it would then copy that too.
    fn hides_much(&self, start: usize, end: usize) -> bool {
        let in_tree = if end < self.in_tree {
            end & !(Self::LEAF - 1)
        } else {
            self.in_tree
        };
        start < in_tree
            && (start & (Self::LEAF - 1)) * HIDDEN > end - start
            && !has(Defect::HidesMuch)
    }

    /// Moves the items at these places to blocks of their own, which hide nothing. They
    /// are fewer than `HIDDEN` leaves. Gives how many they are.
    fn cut_out(&mut self, start: usize, end: usize) -> usize {
        let mut own = Self::new(Vec::with_capacity((end - start).min(Self::LEAF)));
        let mut place = start;
        while place < end {
            if own.tail.len() == Self::LEAF {
                own.plant();
                if end - place < Self::LEAF {
                    // It has no room to spare, since it may be kept, and others like it.
                    own.tail = Vec::new();
                    own.tail = Vec::with_capacity(end - place);
                }
            }
            let most = (Self::LEAF - own.tail.len()).min(end - place);
            let in_leaf = place & (Self::LEAF - 1);
            let of_leaf = in_leaf..Self::LEAF.min(in_leaf + most);
            let length = own.tail.len();
            if place >= self.in_tree {
                let from = place - self.in_tree;
                let items = self.tail[from..from + most].iter_mut();
                own.tail
                    .extend(items.map(|item| core::mem::replace(item, T::BLANK)));
            } else if core::mem::needs_drop::<T>()
                && let Some(leaf) = self.own_leaf(place)
            {
                let items = leaf[of_leaf].iter_mut();
                own.tail
                    .extend(items.map(|item| core::mem::replace(item, T::BLANK)));
            } else {
                let leaf = self.leaf_at(place).unwrap_or(&[]);
                raised::<T>(of_leaf.len());
                own.tail.extend_from_slice(&leaf[of_leaf]);
            }
            place += own.tail.len() - length;
        }
        moved((end - start) * size_of::<T>());
        *self = own;
        end - start
    }

    /// Keeps the items from `start` to `end`: what is on the two paths changes, and the
    /// rest of the tree is let go in one piece for each level. Gives the items copied.
    fn cut(&mut self, start: usize, end: usize) -> usize {
        let (start, end) = (self.start + start, self.start + end);
        if self.hides_much(start, end) {
            return self.cut_out(start, end);
        }
        let mut start = start;
        let mut gone: Vec<Garbage> = Vec::new();
        let mut copied = 0;
        if end >= self.in_tree {
            let kept = end - self.in_tree;
            if core::mem::needs_drop::<T>() && self.tail.len() - kept > 1 {
                gone.extend(T::let_go(self.tail.split_off(kept)));
            } else {
                self.tail.truncate(kept);
            }
        } else {
            let place = end & !(Self::LEAF - 1);
            let mut tail = Vec::with_capacity(end - place);
            moved((end - place) * size_of::<T>());
            if let Some(leaf) = self.own_leaf(place) {
                let items = leaf[..end - place].iter_mut();
                tail.extend(items.map(|item| core::mem::replace(item, T::BLANK)));
            } else {
                let leaf = if has(Defect::MissesStart) {
                    self.run(place.saturating_sub(self.start))
                } else {
                    self.leaf_at(place).unwrap_or(&[])
                };
                raised::<T>(end - place);
                tail.extend_from_slice(&leaf[..end - place]);
                copied += end - place;
            }
            gone.extend(T::let_go(core::mem::replace(&mut self.tail, tail)));
            self.in_tree = place;
            self.prune_after(&mut gone);
            if start < place {
                start -= self.lower(&mut gone);
            }
        }
        if start >= self.in_tree {
            let front = start - self.in_tree;
            let root = core::mem::take(&mut self.root);
            if !root.is_empty() {
                gone.push(T::garbage(root));
            }
            let front = self.tail.drain(..front);
            if core::mem::needs_drop::<T>() {
                gone.extend(T::let_go(front.collect()));
            }
            (self.start, self.in_tree, self.shift) = (0, 0, T::LEAF_BITS);
        } else if start > self.start {
            let from = self.start.max(start & !(Self::LEAF - 1));
            let count = start - from;
            let leaf_goes = start >> T::LEAF_BITS > self.start >> T::LEAF_BITS;
            self.start = start;
            // Without that nothing goes, and no branch need be copied.
            if leaf_goes {
                self.prune_before(&mut gone);
            }
            if core::mem::needs_drop::<T>() && count > 0 {
                copied += self.blank_before(count, &mut gone);
            }
        }
        if !gone.is_empty() {
            defer(gone);
        }
        copied
    }

    /// Empties the `count` places before `start` in its leaf. Gives the items copied.
    fn blank_before(&mut self, count: usize, gone: &mut Vec<Garbage>) -> usize {
        if has(Defect::KeepsHidden) {
            return 0;
        }
        let place = self.start;
        let end = (place & (Self::LEAF - 1)) + usize::from(has(Defect::LosesFirst));
        if let Some(leaf) = self.own_leaf(place) {
            gone.extend(blank(&mut leaf[end - count..end]));
            return 0;
        }
        // A new leaf, without the items that go.
        let leaf: Rc<[T]> = {
            let items = self.leaf_at(place).unwrap_or(&[]).iter().enumerate();
            items
                .map(|(at, item)| if at < end { T::BLANK } else { item.clone() })
                .collect()
        };
        moved(end * size_of::<T>());
        copied::<T>(Self::LEAF - end);
        let mut shift = self.shift;
        let mut child = &mut self.root[place >> shift];
        while let Some(Tree::Branch(branch)) = child {
            shift -= BRANCH_BITS;
            if Rc::strong_count(branch) > 1 {
                copied::<Option<Tree<T>>>(BRANCH);
            }
            child = &mut Rc::make_mut(branch)[(place >> shift) & (BRANCH - 1)];
        }
        *child = Some(Tree::Leaf(T::whole_leaf(leaf)));
        Self::LEAF - end
    }

    /// Lets go of every leaf from `in_tree` on.
    fn prune_after(&mut self, gone: &mut Vec<Garbage>) {
        let kept = self.in_tree.checked_sub(1);
        let length = kept.map_or(0, |kept| (kept >> self.shift) + 1);
        let root = self.root.split_off(length);
        if !root.is_empty() {
            gone.push(T::garbage(root));
        }
        let (Some(kept), Some(child)) = (kept, self.root.last_mut()) else {
            return;
        };
        let mut shift = self.shift;
        let mut child = child;
        while let Some(Tree::Branch(branch)) = child {
            shift -= BRANCH_BITS;
            let at = (kept >> shift) & (BRANCH - 1);
            keep(branch, 0..at + 1, gone);
            let Some(branch) = Rc::get_mut(branch) else {
                return;
            };
            child = &mut branch[at];
        }
    }

    /// Lets go of the children of the root before that of `start`, and of the levels that
    /// are not needed any more. The places are then counted from the first child that is
    /// left. Gives how many come before it.
    fn lower(&mut self, gone: &mut Vec<Garbage>) -> usize {
        let start = self.start;
        while !self.root.is_empty() {
            let before = self.start >> self.shift;
            if before > 0 {
                let root = self.root.drain(..before).collect();
                gone.push(T::garbage(root));
                self.start -= before << self.shift;
                self.in_tree -= before << self.shift;
            }
            if self.shift == T::LEAF_BITS || self.root.len() > 1 {
                break;
            }
            let Some(Some(Tree::Branch(branch))) = self.root.pop() else {
                unreachable!("a leaf above the last level");
            };
            self.shift -= BRANCH_BITS;
            let used = self.in_tree.div_ceil(1 << self.shift);
            self.root = match Rc::try_unwrap(branch) {
                Ok(children) => children.into_iter().take(used).collect(),
                Err(branch) => {
                    copied::<Option<Tree<T>>>(used);
                    branch[..used].to_vec()
                }
            };
        }
        start - self.start
    }

    /// Lets go of every leaf before that of `start`.
    fn prune_before(&mut self, gone: &mut Vec<Garbage>) {
        self.lower(gone);
        let mut shift = self.shift;
        let mut child = self.root.first_mut();
        while let Some(Some(Tree::Branch(branch))) = child {
            shift -= BRANCH_BITS;
            let at = (self.start >> shift) & (BRANCH - 1);
            if at > 0 || Rc::strong_count(branch) > 1 {
                keep(branch, at..BRANCH, gone);
            }
            child = Rc::get_mut(branch).map(|branch| &mut branch[at]);
        }
    }
}

/// Lets go of the children that are not in `kept`, and leaves a branch that nothing else
/// holds.
fn keep<T: Cell>(
    branch: &mut Rc<Branch<T>>,
    kept: core::ops::Range<usize>,
    gone: &mut Vec<Garbage>,
) {
    if let Some(children) = Rc::get_mut(branch) {
        let children = children.iter_mut().enumerate();
        let others: Vec<_> = children
            .filter(|(at, child)| !kept.contains(at) && child.is_some())
            .map(|(_, child)| child.take())
            .collect();
        if !others.is_empty() {
            gone.push(T::garbage(others));
        }
        return;
    }
    copied::<Option<Tree<T>>>(kept.len());
    let kept: Branch<T> = core::array::from_fn(|at| {
        if kept.contains(&at) {
            branch[at].clone()
        } else {
            None
        }
    });
    *branch = Rc::new(kept);
}

impl<T: Cell + Copy> Chunks<T> {
    /// The items in one block. Each leaf goes when it is copied, but for one that
    /// something else holds.
    fn into_vec(mut self) -> Vec<T> {
        fn take<T: Cell>(tree: Tree<T>, skip: &mut usize, items: &mut Vec<T>) {
            match tree {
                Tree::Leaf(leaf) => {
                    let leaf = (*leaf).as_ref();
                    items.extend_from_slice(&leaf[core::mem::take(skip)..]);
                }
                Tree::Branch(branch) => {
                    let branch = Rc::unwrap_or_clone(branch);
                    for child in branch.into_iter().flatten() {
                        take(child, skip, items);
                    }
                }
            }
        }
        match &mut self {
            Self::Near(items) => core::mem::take(items),
            Self::Far(far) => {
                let mut items = Vec::with_capacity(far.len());
                let mut skip = far.start & (Self::LEAF - 1);
                for child in core::mem::take(&mut far.root).into_iter().flatten() {
                    take(child, &mut skip, &mut items);
                }
                items.append(&mut far.tail);
                items
            }
        }
    }
}

/// The items of a sequence, taken out one after the other. Each leaf goes when the items
/// after it are reached.
struct Taken<T: Cell> {
    block: vec::IntoIter<T>,
    /// What comes after `block`: from `start` on.
    rest: Option<Box<Far<T>>>,
}

impl<T: Cell> Taken<T> {
    fn of(mut items: Chunks<T>) -> Self {
        let (block, rest) = match &mut items {
            Chunks::Near(items) => (core::mem::take(items), None),
            Chunks::Far(far) => {
                let far = core::mem::replace(&mut **far, Far::new(Vec::new()));
                (Vec::new(), Some(Box::new(far)))
            }
        };
        Self {
            block: block.into_iter(),
            rest,
        }
    }

    #[cold]
    fn next_block(&mut self) -> Option<T> {
        let far = self.rest.as_mut()?;
        let place = far.start;
        self.block = if place >= far.in_tree {
            let tail = core::mem::take(&mut far.tail);
            self.rest = None;
            tail
        } else {
            let from = place & (Far::<T>::LEAF - 1);
            far.start = place - from + Far::<T>::LEAF;
            let taken = |item: &mut T| core::mem::replace(item, T::BLANK);
            let items = match far.own_leaf(place) {
                Some(leaf) => leaf[from..].iter_mut().map(taken).collect(),
                None => far.leaf_at(place).unwrap_or(&[])[from..].to_vec(),
            };
            far.forget_leaf(place);
            items
        }
        .into_iter();
        self.block.next()
    }
}

impl<T: Cell> Far<T> {
    /// Drops the leaf of a place that is not read again, if nothing holds its path.
    fn forget_leaf(&mut self, place: usize) {
        let mut shift = self.shift;
        let mut child = self.root.get_mut(place >> shift);
        while let Some(Some(Tree::Branch(branch))) = child {
            shift -= BRANCH_BITS;
            child = Rc::get_mut(branch).map(|branch| &mut branch[(place >> shift) & (BRANCH - 1)]);
        }
        if let Some(child) = child {
            *child = None;
        }
    }
}

impl<T: Cell> Iterator for Taken<T> {
    type Item = T;

    #[inline]
    fn next(&mut self) -> Option<T> {
        match self.block.next() {
            None if self.rest.is_some() => self.next_block(),
            item => item,
        }
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        let length = self.block.len() + self.rest.as_ref().map_or(0, |far| far.len());
        (length, Some(length))
    }
}

impl<T: Cell> ExactSizeIterator for Taken<T> {}

/// A list whose items are in several blocks.
trait Runs<T> {
    /// The last `left` items, as far as the first of them is in one block with others.
    fn run_to_end(&self, left: usize) -> &[T];
}

impl<T: Cell> Runs<T> for Far<T> {
    fn run_to_end(&self, left: usize) -> &[T] {
        self.run(self.len() - left)
    }
}

/// Items in order, one block after the other.
struct Parts<'a, T> {
    now: core::slice::Iter<'a, T>,
    /// How many come after `now`, in the blocks of `of`.
    more: usize,
    of: Option<&'a dyn Runs<T>>,
}

impl<T> Clone for Parts<'_, T> {
    fn clone(&self) -> Self {
        Self {
            now: self.now.clone(),
            ..*self
        }
    }
}

impl<'a, T> Parts<'a, T> {
    fn of(items: &'a [T]) -> Self {
        Self {
            now: items.iter(),
            more: 0,
            of: None,
        }
    }

    fn is_done(&self) -> bool {
        self.len() == 0
    }

    fn iter(&self) -> Self {
        self.clone()
    }

    #[cold]
    fn next_run(&mut self) -> Option<&'a T> {
        let run = self.of?.run_to_end(self.more);
        self.more -= run.len();
        self.now = run.iter();
        self.now.next()
    }
}

impl<'a, T> Iterator for Parts<'a, T> {
    type Item = &'a T;

    #[inline]
    fn next(&mut self) -> Option<&'a T> {
        match self.now.next() {
            None if self.more > 0 => self.next_run(),
            item => item,
        }
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        let length = self.now.len() + self.more;
        (length, Some(length))
    }
}

impl<T> ExactSizeIterator for Parts<'_, T> {}

/// Block by block, as fast as for two slices.
impl<T: PartialEq> PartialEq for Parts<'_, T> {
    fn eq(&self, other: &Self) -> bool {
        if self.len() != other.len() {
            return false;
        }
        let (mut left, mut right) = (self.clone(), other.clone());
        loop {
            let run = left.now.len().min(right.now.len());
            let (a, b) = (left.now.as_slice(), right.now.as_slice());
            if a[..run] != b[..run] {
                return false;
            }
            (left.now, right.now) = (a[run..].iter(), b[run..].iter());
            match (left.next(), right.next()) {
                (None, None) => return true,
                (a, b) if a != b => return false,
                _ => {}
            }
        }
    }
}

/// The bytes of a text: one block, which is freed in pieces if it is long.
#[derive(Clone)]
struct TextBytes(Vec<u8>);

impl core::ops::Deref for TextBytes {
    type Target = Vec<u8>;
    fn deref(&self) -> &Vec<u8> {
        &self.0
    }
}

impl core::fmt::Debug for TextBytes {
    fn fmt(&self, out: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        self.0.fmt(out)
    }
}

impl Drop for TextBytes {
    #[inline]
    fn drop(&mut self) {
        if self.0.capacity() > PIECE {
            defer([Garbage::Bytes(Block::of(core::mem::take(&mut self.0)))]);
        }
    }
}

impl TextBytes {
    fn into_vec(mut self) -> Vec<u8> {
        core::mem::take(&mut self.0)
    }
}

/// The planted defects of this file and of `garbage.rs`.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Defect {
    /// A sequence is one block, which moves to one twice as long when it is full.
    Doubles,
    /// A write to a sequence that something else holds copies all of it.
    CopiesWhole,
    /// A slice keeps the items before it in its first leaf.
    KeepsHidden,
    /// It loses its first item with them.
    LosesFirst,
    /// It is not moved out of a leaf of which it needs little.
    HidesMuch,
    /// It keeps the room of its last block, however few items are left there.
    KeepsRoom,
    /// One that is cut inside its first leaf reads that from its own start on.
    MissesStart,
    /// A drop frees all that was in its value.
    #[cfg(feature = "std")]
    FreesAtOnce,
    /// A branch that is freed loses the last of its children.
    LosesChild,
    /// The allocator is left to join the small blocks that were freed.
    #[cfg(feature = "std")]
    NeverJoins,
    /// It joins those that `let_go` counts, and not those that single steps free.
    PauseNeverJoins,
    /// Leaves and branches are not counted.
    BlocksUncounted,
    /// The allocator is asked for a size that a freed block can have.
    #[cfg(feature = "std")]
    JoinsUpToOneThatFits,
}

#[cfg(any(test, feature = "steptime"))]
std::thread_local! {
    static DEFECT: core::cell::Cell<Option<Defect>> = const { core::cell::Cell::new(None) };
}

/// Whether the defect is planted in this thread.
#[inline(always)]
fn has(defect: Defect) -> bool {
    #[cfg(any(test, feature = "steptime"))]
    return DEFECT.get() == Some(defect);
    #[cfg(not(any(test, feature = "steptime")))]
    {
        let _ = defect;
        false
    }
}
