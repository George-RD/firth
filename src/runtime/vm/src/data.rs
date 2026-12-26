// Data values: a unit, a text, a sequence at any element type and a value of
// a declared type (`target-spec.md` §2). `Value` holds the first three whole;
// the production executor holds the same values shared (`ProdSlot`,
// `ProdSeq`, `ProdNode`), at every level.
//
// The primitives over them are written once, on the shared form
// (`primitives.rs`). The conformance executor converts its own values to that
// form for one call and back. Its own copies of a text or a packed sequence share
// their contents, but no primitive changes one in place, so it stays a check on
// the sharing. The operations on a node and on a sequence of
// anything else are written for each (`PrimitiveContext`, `value_items`):
// converting such a value for every call would lose what it shares with the
// rest of the stack, and it can be too large to do without.
//
// A value of a type that names itself nests to any depth, so no function here
// recurses into a value: each keeps what is still to do in a vector. The same
// goes for dropping one. A type nests at most `MAX_VALUE_TYPE_NESTING` deep.

/// How deep the type of a value may nest: one deeper than the types a
/// primitive's key can name, since `seq.empty[T]` makes a `Seq(T)`.
const MAX_VALUE_TYPE_NESTING: usize = MAX_NESTING + 1;

/// How deep a value may nest that comes from outside, in an image or an
/// initial stack: a sequence counts one level and a node two, as they do in
/// the portable JSON of a value. A value that a program makes may be deeper.
/// Nothing in the VM needs this bound, but the Lean runners recurse over a
/// value and keep the same one (`maxValueNesting`).
pub const MAX_VALUE_NESTING: usize = 100_000;

/// The bytes one item of a sequence, or one field of a node, counts for in
/// `ProductionReport::copied_bytes`, when the items are not integers or
/// booleans. What an item refers to is not copied with it.
const ITEM_BYTES: usize = 16;

/// The items of a sequence. A sequence of integers or of booleans is packed
/// and has only that form. `Items` states its element type, so that an empty
/// one has a type too.
///
/// The items are shared when a sequence is copied, since the sequences in it
/// and in its nodes can hold one part many times over.
#[derive(Debug, Clone)]
pub enum SeqValue {
    Ints(Arc<Vec<i64>>),
    Bools(Arc<Vec<bool>>),
    Items {
        element: DataType,
        items: Arc<Vec<Value>>,
    },
}

impl PartialEq for SeqValue {
    fn eq(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Ints(items), Self::Ints(others)) => items == others,
            (Self::Bools(items), Self::Bools(others)) => items == others,
            (
                Self::Items { element, items },
                Self::Items {
                    element: other,
                    items: others,
                },
            ) => element == other && (Arc::ptr_eq(items, others) || same_data(items, others)),
            _ => false,
        }
    }
}

impl Eq for SeqValue {}

/// A value of a declared type: the index of its case, from 0 in the order
/// declared, and the case's fields. It does not change once it is made.
pub struct Node {
    name: Arc<str>,
    case: u32,
    fields: Vec<Value>,
}

impl Node {
    /// `name` is the canonical name of the type. The declarations say whether
    /// the case and the fields are right, and are not known here: an image or
    /// a stack with a wrong node in it is refused.
    pub fn new(name: impl Into<Arc<str>>, case: u32, fields: Vec<Value>) -> Self {
        Self {
            name: name.into(),
            case,
            fields,
        }
    }

    pub fn name(&self) -> &str {
        &self.name
    }

    pub fn case(&self) -> u32 {
        self.case
    }

    pub fn fields(&self) -> &[Value] {
        &self.fields
    }
}

impl PartialEq for Node {
    fn eq(&self, other: &Self) -> bool {
        self.name == other.name && self.case == other.case && same_data(&self.fields, &other.fields)
    }
}

impl Eq for Node {}

/// The number of the fields and not the fields, since a node may be deep.
impl core::fmt::Debug for Node {
    fn fmt(&self, out: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        write!(
            out,
            "Node({} case {}, {} fields)",
            self.name,
            self.case,
            self.fields.len()
        )
    }
}

impl Drop for Node {
    fn drop(&mut self) {
        drop_data(core::mem::take(&mut self.fields));
    }
}

/// `SeqValue` with its items shared.
#[derive(Debug, Clone)]
enum ProdSeq {
    Ints(Chunks<i64>),
    Bools(Chunks<bool>),
    Items {
        element: DataType,
        items: Chunks<ProdSlot>,
    },
}

/// `Node` with its fields shared.
#[derive(Clone)]
struct ProdNode {
    name: Arc<str>,
    case: u32,
    fields: Vec<ProdSlot>,
}

impl core::fmt::Debug for ProdNode {
    fn fmt(&self, out: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        write!(
            out,
            "ProdNode({} case {}, {} fields)",
            self.name,
            self.case,
            self.fields.len()
        )
    }
}

impl Drop for ProdNode {
    #[inline]
    fn drop(&mut self) {
        drop_slots(&mut self.fields);
    }
}

impl SeqValue {
    pub fn ints(items: Vec<i64>) -> Self {
        Self::Ints(Arc::new(items))
    }

    pub fn bools(items: Vec<bool>) -> Self {
        Self::Bools(Arc::new(items))
    }

    pub fn len(&self) -> usize {
        match self {
            Self::Ints(items) => items.len(),
            Self::Bools(items) => items.len(),
            Self::Items { items, .. } => items.len(),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    /// The element type.
    pub fn element(&self) -> &DataType {
        match self {
            Self::Ints(_) => &DataType::Int,
            Self::Bools(_) => &DataType::Bool,
            Self::Items { element, .. } => element,
        }
    }
}

/// One level of a data value, taken apart. `I` is the list of the values inside it.
enum Level<I> {
    Leaf(Leaf),
    Items(DataType, I),
    Node(Arc<str>, u32, I),
}

/// A data value with no other inside it.
enum Leaf {
    Int(i64),
    Bool(bool),
    Unit,
    Text(Vec<u8>),
    Ints(Vec<i64>),
    Bools(Vec<bool>),
}

/// `Level`, looked at.
enum View<'a, T> {
    Int(i64),
    Bool(bool),
    Unit,
    Text(&'a [u8]),
    Ints(Parts<'a, i64>),
    Bools(Parts<'a, bool>),
    Items(&'a DataType, Parts<'a, T>),
    Node(&'a Arc<str>, u32, Parts<'a, T>),
    /// Not a data value.
    Other,
}

/// What `Value` and `ProdSlot` have in common.
trait Data: Sized + Clone {
    /// The values inside one that is taken apart.
    type Inside: ExactSizeIterator<Item = Self>;

    fn view(&self) -> View<'_, Self>;

    /// Takes a data value apart. What is held elsewhere too is copied, one
    /// level deep. `None` for a value that is not data.
    fn open(self) -> Option<Level<Self::Inside>>;

    fn close(level: Level<Vec<Self>>) -> Self;

    /// Where the value is, if it is held by a reference, and whether it is
    /// held elsewhere too.
    fn place(&self) -> Option<(usize, bool)>;

    /// The equality of two values that are not data.
    fn same_other(&self, _other: &Self) -> bool {
        false
    }

    /// The values inside this one.
    fn inside(&self) -> Parts<'_, Self> {
        match self.view() {
            View::Items(_, inside) | View::Node(_, _, inside) => inside,
            _ => Parts::of(&[]),
        }
    }

    /// Whether this is a data value of `data_type`, going by what a sequence
    /// or a node says of itself.
    fn has_type(&self, data_type: &DataType) -> bool {
        match (self.view(), data_type) {
            (View::Int(_), DataType::Int)
            | (View::Bool(_), DataType::Bool)
            | (View::Unit, DataType::Unit)
            | (View::Text(_), DataType::Text) => true,
            (View::Ints(_), DataType::Seq(element)) => **element == DataType::Int,
            (View::Bools(_), DataType::Seq(element)) => **element == DataType::Bool,
            (View::Items(own, _), DataType::Seq(element)) => *own == **element,
            (View::Node(own, _, _), DataType::Named(name)) => own == name,
            _ => false,
        }
    }
}

impl Data for Value {
    type Inside = vec::IntoIter<Self>;

    fn view(&self) -> View<'_, Self> {
        match self {
            Self::Int(value) => View::Int(*value),
            Self::Bool(value) => View::Bool(*value),
            Self::Unit => View::Unit,
            Self::Text(bytes) => View::Text(bytes),
            Self::Seq(SeqValue::Ints(items)) => View::Ints(Parts::of(items)),
            Self::Seq(SeqValue::Bools(items)) => View::Bools(Parts::of(items)),
            Self::Seq(SeqValue::Items { element, items }) => View::Items(element, Parts::of(items)),
            Self::Node(node) => View::Node(&node.name, node.case, Parts::of(&node.fields)),
            Self::Bytes(_) | Self::Quotation(_) | Self::PrimitiveValue { .. } | Self::World => {
                View::Other
            }
        }
    }

    fn open(self) -> Option<Level<Self::Inside>> {
        Some(match self {
            Self::Int(value) => Level::Leaf(Leaf::Int(value)),
            Self::Bool(value) => Level::Leaf(Leaf::Bool(value)),
            Self::Unit => Level::Leaf(Leaf::Unit),
            Self::Text(bytes) => Level::Leaf(Leaf::Text(Arc::unwrap_or_clone(bytes))),
            Self::Seq(SeqValue::Ints(items)) => {
                Level::Leaf(Leaf::Ints(Arc::unwrap_or_clone(items)))
            }
            Self::Seq(SeqValue::Bools(items)) => {
                Level::Leaf(Leaf::Bools(Arc::unwrap_or_clone(items)))
            }
            Self::Seq(SeqValue::Items { element, items }) => {
                Level::Items(element, Arc::unwrap_or_clone(items).into_iter())
            }
            Self::Node(mut node) => {
                let fields = match Arc::get_mut(&mut node) {
                    Some(node) => core::mem::take(&mut node.fields),
                    None => node.fields.clone(),
                };
                Level::Node(Arc::clone(&node.name), node.case, fields.into_iter())
            }
            Self::Bytes(_) | Self::Quotation(_) | Self::PrimitiveValue { .. } | Self::World => {
                return None;
            }
        })
    }

    fn close(level: Level<Vec<Self>>) -> Self {
        match level {
            Level::Leaf(Leaf::Int(value)) => Self::Int(value),
            Level::Leaf(Leaf::Bool(value)) => Self::Bool(value),
            Level::Leaf(Leaf::Unit) => Self::Unit,
            Level::Leaf(Leaf::Text(bytes)) => Self::Text(Arc::new(bytes)),
            Level::Leaf(Leaf::Ints(items)) => Self::Seq(SeqValue::Ints(Arc::new(items))),
            Level::Leaf(Leaf::Bools(items)) => Self::Seq(SeqValue::Bools(Arc::new(items))),
            Level::Items(element, items) => Self::Seq(SeqValue::Items {
                element,
                items: Arc::new(items),
            }),
            Level::Node(name, case, fields) => Self::Node(Arc::new(Node { name, case, fields })),
        }
    }

    fn place(&self) -> Option<(usize, bool)> {
        match self {
            Self::Node(node) => Some((
                Arc::as_ptr(node).cast::<()>() as usize,
                Arc::strong_count(node) > 1,
            )),
            Self::Seq(SeqValue::Items { items, .. }) => Some((
                Arc::as_ptr(items).cast::<()>() as usize,
                Arc::strong_count(items) > 1,
            )),
            _ => None,
        }
    }

    fn same_other(&self, other: &Self) -> bool {
        self == other
    }
}

impl Data for ProdSlot {
    type Inside = Taken<Self>;

    /// As the default, but without the parts, which take time to make.
    #[inline]
    fn has_type(&self, data_type: &DataType) -> bool {
        match (self, data_type) {
            (Self::Int(_), DataType::Int)
            | (Self::Bool(_), DataType::Bool)
            | (Self::Unit, DataType::Unit)
            | (Self::Text(_), DataType::Text) => true,
            (Self::Seq(items), DataType::Seq(element)) => match &**items {
                ProdSeq::Ints(_) => **element == DataType::Int,
                ProdSeq::Bools(_) => **element == DataType::Bool,
                ProdSeq::Items { element: own, .. } => *own == **element,
            },
            (Self::Node(node), DataType::Named(name)) => node.name == *name,
            _ => false,
        }
    }

    fn view(&self) -> View<'_, Self> {
        match self {
            Self::Int(value) => View::Int(*value),
            Self::Bool(value) => View::Bool(*value),
            Self::Unit => View::Unit,
            Self::Text(bytes) => View::Text(bytes),
            Self::Seq(items) => match &**items {
                ProdSeq::Ints(items) => View::Ints(items.parts()),
                ProdSeq::Bools(items) => View::Bools(items.parts()),
                ProdSeq::Items { element, items } => View::Items(element, items.parts()),
            },
            Self::Node(node) => View::Node(&node.name, node.case, Parts::of(&node.fields)),
            Self::Bytes(_)
            | Self::Prim(_)
            | Self::Quote(_)
            | Self::Dyn(_)
            | Self::World
            | Self::Taken => View::Other,
        }
    }

    fn open(self) -> Option<Level<Self::Inside>> {
        Some(match self {
            Self::Int(value) => Level::Leaf(Leaf::Int(value)),
            Self::Bool(value) => Level::Leaf(Leaf::Bool(value)),
            Self::Unit => Level::Leaf(Leaf::Unit),
            Self::Text(bytes) => Level::Leaf(Leaf::Text(Rc::unwrap_or_clone(bytes).into_vec())),
            Self::Seq(items) => match Rc::unwrap_or_clone(items) {
                ProdSeq::Ints(items) => Level::Leaf(Leaf::Ints(items.into_vec())),
                ProdSeq::Bools(items) => Level::Leaf(Leaf::Bools(items.into_vec())),
                ProdSeq::Items { element, items } => Level::Items(element, Taken::of(items)),
            },
            Self::Node(mut node) => {
                let fields = match Rc::get_mut(&mut node) {
                    Some(node) => core::mem::take(&mut node.fields),
                    None => node.fields.clone(),
                };
                let fields = Taken::of(Chunks::Near(fields));
                Level::Node(Arc::clone(&node.name), node.case, fields)
            }
            Self::Bytes(_)
            | Self::Prim(_)
            | Self::Quote(_)
            | Self::Dyn(_)
            | Self::World
            | Self::Taken => return None,
        })
    }

    fn close(level: Level<Vec<Self>>) -> Self {
        let sequence = |items| Self::Seq(Rc::new(items));
        match level {
            Level::Leaf(Leaf::Int(value)) => Self::Int(value),
            Level::Leaf(Leaf::Bool(value)) => Self::Bool(value),
            Level::Leaf(Leaf::Unit) => Self::Unit,
            Level::Leaf(Leaf::Text(bytes)) => Self::Text(Rc::new(TextBytes(bytes))),
            Level::Leaf(Leaf::Ints(items)) => sequence(ProdSeq::Ints(Chunks::from_vec(items))),
            Level::Leaf(Leaf::Bools(items)) => sequence(ProdSeq::Bools(Chunks::from_vec(items))),
            Level::Items(element, items) => sequence(ProdSeq::Items {
                element,
                items: Chunks::from_vec(items),
            }),
            Level::Node(name, case, fields) => Self::Node(Rc::new(ProdNode { name, case, fields })),
        }
    }

    fn place(&self) -> Option<(usize, bool)> {
        match self {
            Self::Text(bytes) => Some((
                Rc::as_ptr(bytes).cast::<()>() as usize,
                Rc::strong_count(bytes) > 1,
            )),
            Self::Seq(items) => Some((
                Rc::as_ptr(items).cast::<()>() as usize,
                Rc::strong_count(items) > 1,
            )),
            Self::Node(node) => Some((
                Rc::as_ptr(node).cast::<()>() as usize,
                Rc::strong_count(node) > 1,
            )),
            _ => None,
        }
    }
}

/// Drops values however deep they nest.
fn drop_data(mut pending: Vec<Value>) {
    if pending.iter().all(|value| value.inside().is_done()) {
        return;
    }
    let nested = |value: &Value| !value.inside().is_done();
    while let Some(value) = pending.pop() {
        match value {
            Value::Node(node) => {
                if let Some(mut node) = Arc::into_inner(node) {
                    queue_dropped(&mut pending, &mut node.fields, nested);
                }
            }
            Value::Seq(SeqValue::Items { items, .. }) => {
                if let Some(mut items) = Arc::into_inner(items) {
                    queue_dropped(&mut pending, &mut items, nested);
                }
            }
            _ => {}
        }
    }
}

/// Whether two lists of values are equal, one for one. Two references to one
/// value are, without reading it, and no pair of places is compared twice. So
/// the time is at most the number of places in one times that in the other:
/// it is that much when equal parts are shared in different ways
/// (`todo.bulk-primitive-cost`), and never the size of the values written out.
fn same_data<T: Data>(left: &[T], right: &[T]) -> bool {
    compare_data(left, right).expect("memory to compare two values")
}

/// `same_data`, or an allocation failure: what it keeps grows with the values.
fn compare_data<T: Data>(left: &[T], right: &[T]) -> Result<bool, VmError> {
    if left.len() != right.len() {
        return Ok(false);
    }
    let mut compared = alloc::collections::BTreeSet::new();
    let mut top = Parts::of(left).zip(Parts::of(right));
    // What is still to do outside `top`, none of it finished, so that a long
    // list takes no room. Most comparisons are of two scalars or texts and
    // never make one.
    let mut pending = Vec::new();
    loop {
        let Some((left, right)) = top.next() else {
            match pending.pop() {
                Some(outside) => top = outside,
                None => return Ok(true),
            }
            continue;
        };
        // With nothing left to do but what is inside this pair, it cannot come
        // again, since no value is inside itself: it is looked up and not
        // recorded, which would allocate.
        let last = top.len() == 0 && pending.is_empty();
        #[cfg(test)]
        let last = last || top.len() == 0 && FORGETS_PENDING.with(core::cell::Cell::get);
        if let (Some((left, left_shared)), Some((right, right_shared))) =
            (left.place(), right.place())
        {
            if left == right {
                continue;
            }
            let pair = (left, right);
            let seen = if last {
                compared.contains(&pair)
            } else {
                (left_shared || right_shared) && {
                    // A pair in the set, which is a tree of small blocks.
                    memory_counted(3 * size_of_val(&pair))?;
                    !compared.insert(pair)
                }
            };
            #[cfg(test)]
            let seen = seen && !(last && COMPARES_LAST_AGAIN.with(core::cell::Cell::get));
            if seen {
                continue;
            }
        }
        #[cfg(test)]
        COMPARED_PAIRS.with(|pairs| pairs.set(pairs.get() + 1));
        let inside = match (left.view(), right.view()) {
            (View::Int(left), View::Int(right)) if left == right => continue,
            (View::Bool(left), View::Bool(right)) if left == right => continue,
            (View::Unit, View::Unit) => continue,
            (View::Text(left), View::Text(right)) if left == right => continue,
            (View::Ints(left), View::Ints(right)) if left == right => continue,
            (View::Bools(left), View::Bools(right)) if left == right => continue,
            (View::Other, View::Other) if left.same_other(right) => continue,
            (View::Items(left, inside), View::Items(right, others)) if left == right => {
                (inside, others)
            }
            (View::Node(left, case, inside), View::Node(right, other, others))
                if left == right && case == other =>
            {
                (inside, others)
            }
            _ => return Ok(false),
        };
        if inside.0.len() != inside.1.len() {
            return Ok(false);
        }
        let outside = core::mem::replace(&mut top, inside.0.zip(inside.1));
        if outside.len() > 0 {
            reserve(&mut pending, 1)?;
            pending.push(outside);
        }
    }
}

#[cfg(test)]
std::thread_local! {
    /// The pairs `same_data` has compared on this thread.
    static COMPARED_PAIRS: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
    /// A planted defect: `same_data` does not look up a pair it does not record.
    static COMPARES_LAST_AGAIN: core::cell::Cell<bool> = const { core::cell::Cell::new(false) };
    /// A planted defect: `same_data` takes the last pair of a list for the last
    /// of all, though the lists around it have more.
    static FORGETS_PENDING: core::cell::Cell<bool> = const { core::cell::Cell::new(false) };
}

/// Calls `visit` on a value and on everything inside it, a value before what
/// is inside it and in order.
fn walk<'a, T: Data, E>(
    value: &'a T,
    mut visit: impl FnMut(&'a T) -> Result<(), E>,
) -> Result<(), E> {
    let mut pending = vec![Parts::of(core::slice::from_ref(value))];
    while let Some(top) = pending.last_mut() {
        let Some(value) = top.next() else {
            pending.pop();
            continue;
        };
        if top.is_done() {
            pending.pop();
        }
        visit(value)?;
        if !value.inside().is_done() {
            pending.push(value.inside());
        }
    }
    Ok(())
}

/// What a value being built will be, once the values inside it are there.
enum Shape {
    Items(DataType),
    Node(Arc<str>, u32),
}

impl Shape {
    fn close<T: Data>(self, inside: Vec<T>) -> T {
        T::close(match self {
            Self::Items(element) => Level::Items(element, inside),
            Self::Node(name, case) => Level::Node(name, case, inside),
        })
    }
}

/// The same data value in the other form. A node or a sequence held in several
/// places in `value` is held in as many places in the result, so the result is
/// no larger. `None` for a value that is not data.
fn convert<A: Data, B: Data>(mut value: A) -> Option<B> {
    struct Open<A: Data, B> {
        shape: Shape,
        /// Where the value was, if it is held elsewhere too.
        shared: Option<usize>,
        rest: A::Inside,
        done: Vec<B>,
    }
    impl<A: Data, B> Open<A, B> {
        fn new(shape: Shape, shared: Option<usize>, inside: A::Inside) -> Self {
            Self {
                shape,
                shared,
                done: Vec::with_capacity(inside.len()),
                rest: inside,
            }
        }
    }
    let mut converted: alloc::collections::BTreeMap<usize, B> = alloc::collections::BTreeMap::new();
    let mut open: Vec<Open<A, B>> = Vec::new();
    loop {
        let place = match value.view() {
            View::Node(..) | View::Items(..) => value.place(),
            _ => None,
        };
        let shared = place.and_then(|(place, shared)| shared.then_some(place));
        let mut done = match place.and_then(|(place, _)| converted.get(&place)) {
            Some(known) => Some(known.clone()),
            None => match value.open()? {
                Level::Leaf(leaf) => Some(B::close(Level::Leaf(leaf))),
                Level::Items(element, items) => {
                    open.push(Open::new(Shape::Items(element), shared, items));
                    None
                }
                Level::Node(name, case, fields) => {
                    open.push(Open::new(Shape::Node(name, case), shared, fields));
                    None
                }
            },
        };
        // Puts what is done where it belongs, and ends each value that is
        // complete with it.
        value = loop {
            if let Some(done) = done.take() {
                match open.last_mut() {
                    Some(top) => top.done.push(done),
                    None => return Some(done),
                }
            }
            if let Some(next) = open.last_mut()?.rest.next() {
                break next;
            }
            let complete = open.pop()?;
            let closed: B = complete.shape.close(complete.done);
            if let Some(place) = complete.shared {
                converted.insert(place, closed.clone());
            }
            done = Some(closed);
        };
    }
}

/// The production form of a data value. `None` for a value that is not data.
fn share_data(value: Value) -> Option<ProdSlot> {
    convert(value)
}

/// The value a data slot stands for: every text and packed sequence written
/// out whole, and every other sequence and node held in as many places as it
/// was. `None` for a slot
/// that is not data.
fn unshare_data(slot: ProdSlot) -> Option<Value> {
    convert(slot)
}

impl ProdSlot {
    /// Whether another holder shares this value's bytes, items or fields.
    fn is_shared(&self) -> bool {
        self.place().is_some_and(|(_, shared)| shared)
    }

    /// The bytes `unshare_data` copies: those of every text, sequence and
    /// node in the value that is held elsewhere too, or that is inside one
    /// that is.
    fn shared_bytes(&self) -> u64 {
        let mut bytes = 0_u64;
        let mut seen = alloc::collections::BTreeSet::new();
        let mut pending = vec![(Parts::of(core::slice::from_ref(self)), false)];
        while let Some((top, kept)) = pending.last_mut() {
            let Some(slot) = top.next() else {
                pending.pop();
                continue;
            };
            let place = slot.place();
            let kept = *kept || place.is_some_and(|(_, shared)| shared);
            if top.is_done() {
                pending.pop();
            }
            // A node or a sequence of items is written out once, wherever it is
            // held.
            if let (View::Node(..) | View::Items(..), Some((place, true))) = (slot.view(), place)
                && !seen.insert(place)
            {
                continue;
            }
            if kept {
                bytes = bytes.saturating_add(match slot.view() {
                    View::Text(bytes) => bytes.len(),
                    View::Ints(items) => items.len().saturating_mul(8),
                    View::Bools(items) => items.len(),
                    View::Items(_, inside) | View::Node(_, _, inside) => {
                        inside.len().saturating_mul(ITEM_BYTES)
                    }
                    _ => 0,
                } as u64);
            }
            if !slot.inside().is_done() {
                pending.push((slot.inside(), kept));
            }
        }
        bytes
    }

    /// The length of a text or a sequence.
    fn data_len(&self) -> Option<usize> {
        match self {
            Self::Text(bytes) => Some(bytes.len()),
            Self::Seq(items) => Some(items.len()),
            _ => None,
        }
    }

    /// Makes room for `additional` more bytes or items in a value held once.
    /// One held elsewhere too is left alone: writing to it makes a copy.
    fn grow(&mut self, additional: usize) -> Result<(), VmError> {
        match self {
            Self::Text(bytes) => Rc::get_mut(bytes).map_or(Ok(()), |bytes| bytes.grow(additional)),
            Self::Seq(items) => Rc::get_mut(items).map_or(Ok(()), |items| items.grow(additional)),
            _ => Ok(()),
        }
    }

    /// Whether two data values are equal.
    fn data_eq(&self, other: &Self) -> Result<bool, VmError> {
        compare_data(core::slice::from_ref(self), core::slice::from_ref(other))
    }
}

/// What a text and a sequence have in common: a run of units that can be
/// cut, joined and copied.
trait Run: Sized {
    /// The run a slot holds, or the slot itself when it holds another value.
    fn of_slot(slot: ProdSlot) -> Result<Rc<Self>, ProdSlot>;
    fn slot(run: Rc<Self>) -> ProdSlot;
    fn len(&self) -> usize;
    /// The bytes one unit counts for when it is copied.
    fn width(&self) -> usize;
    /// The units from `start` to `end`, which are inside, with room for `additional`
    /// more, and how many were copied and not shared.
    fn copy_range(
        &self,
        start: usize,
        end: usize,
        additional: usize,
    ) -> Result<(Self, usize), VmError>;
    /// Before `cut`: memory for what it copies.
    fn cut_room(&self, start: usize, end: usize) -> Result<(), VmError>;
    /// Keeps only the units from `start` to `end`, which are inside. Gives how many it
    /// copied.
    fn cut(&mut self, start: usize, end: usize) -> usize;
    /// Makes room for `additional` more units.
    fn grow(&mut self, additional: usize) -> Result<(), VmError>;
    /// Adds the units of `other`, which is of the same type.
    fn append(&mut self, other: &Self) -> Result<(), VmError>;
}

fn copy_items<T: Clone>(
    items: &[T],
    start: usize,
    end: usize,
    capacity: usize,
) -> Result<Vec<T>, VmError> {
    let mut copy = Vec::new();
    reserve(&mut copy, capacity)?;
    copy.extend_from_slice(&items[start..end]);
    Ok(copy)
}

impl Run for TextBytes {
    fn of_slot(slot: ProdSlot) -> Result<Rc<Self>, ProdSlot> {
        match slot {
            ProdSlot::Text(bytes) => Ok(bytes),
            slot => Err(slot),
        }
    }

    fn slot(run: Rc<Self>) -> ProdSlot {
        ProdSlot::Text(run)
    }

    fn len(&self) -> usize {
        self.0.len()
    }

    fn width(&self) -> usize {
        1
    }

    fn copy_range(
        &self,
        start: usize,
        end: usize,
        additional: usize,
    ) -> Result<(Self, usize), VmError> {
        let length = end - start;
        let capacity = length
            .checked_add(additional)
            .ok_or(VmError::AllocationFailure)?;
        Ok((Self(copy_items(self, start, end, capacity)?), length))
    }

    fn cut_room(&self, _: usize, _: usize) -> Result<(), VmError> {
        Ok(())
    }

    fn cut(&mut self, start: usize, end: usize) -> usize {
        self.0.truncate(end);
        self.0.drain(..start);
        0
    }

    fn grow(&mut self, additional: usize) -> Result<(), VmError> {
        reserve(&mut self.0, additional)
    }

    fn append(&mut self, other: &Self) -> Result<(), VmError> {
        self.0.extend_from_slice(other);
        Ok(())
    }
}

impl Run for ProdSeq {
    fn of_slot(slot: ProdSlot) -> Result<Rc<Self>, ProdSlot> {
        match slot {
            ProdSlot::Seq(items) => Ok(items),
            slot => Err(slot),
        }
    }

    fn slot(run: Rc<Self>) -> ProdSlot {
        ProdSlot::Seq(run)
    }

    fn len(&self) -> usize {
        match self {
            Self::Ints(items) => items.len(),
            Self::Bools(items) => items.len(),
            Self::Items { items, .. } => items.len(),
        }
    }

    fn width(&self) -> usize {
        match self {
            Self::Ints(_) => 8,
            Self::Bools(_) => 1,
            Self::Items { .. } => ITEM_BYTES,
        }
    }

    fn copy_range(
        &self,
        start: usize,
        end: usize,
        additional: usize,
    ) -> Result<(Self, usize), VmError> {
        Ok(match self {
            Self::Ints(items) => {
                let (items, copied) = items.copy_range(start, end, additional)?;
                (Self::Ints(items), copied)
            }
            Self::Bools(items) => {
                let (items, copied) = items.copy_range(start, end, additional)?;
                (Self::Bools(items), copied)
            }
            Self::Items { element, items } => {
                let (items, copied) = items.copy_range(start, end, additional)?;
                let element = element.clone();
                (Self::Items { element, items }, copied)
            }
        })
    }

    fn cut_room(&self, start: usize, end: usize) -> Result<(), VmError> {
        match self {
            Self::Ints(items) => items.cut_room(start, end),
            Self::Bools(items) => items.cut_room(start, end),
            Self::Items { items, .. } => items.cut_room(start, end),
        }
    }

    fn cut(&mut self, start: usize, end: usize) -> usize {
        match self {
            Self::Ints(items) => items.cut(start, end),
            Self::Bools(items) => items.cut(start, end),
            Self::Items { items, .. } => items.cut(start, end),
        }
    }

    fn grow(&mut self, additional: usize) -> Result<(), VmError> {
        match self {
            Self::Ints(items) => items.grow(additional),
            Self::Bools(items) => items.grow(additional),
            Self::Items { items, .. } => items.grow(additional),
        }
    }

    fn append(&mut self, other: &Self) -> Result<(), VmError> {
        match (self, other) {
            (Self::Ints(items), Self::Ints(more)) => items.append(more),
            (Self::Bools(items), Self::Bools(more)) => items.append(more),
            (Self::Items { items, .. }, Self::Items { items: more, .. }) => {
                items.append(more);
            }
            _ => return Err(VmError::TypeFault),
        }
        Ok(())
    }
}

/// The types that a fast write does not look at: none, but for a planted defect.
#[derive(Clone, Copy)]
struct AnyType {
    sequence: bool,
    item: bool,
}

impl AnyType {
    /// Whether a sequence of `element` is one of `own`, and `item` belongs in it.
    #[inline(always)]
    fn fits(self, element: &DataType, item: &ProdSlot, own: &DataType) -> bool {
        (self.sequence || element == own) && (self.item || item.has_type(own))
    }
}

impl ProdSeq {
    fn empty(element: &DataType) -> Self {
        match element {
            DataType::Int => Self::Ints(Chunks::new()),
            DataType::Bool => Self::Bools(Chunks::new()),
            _ => Self::Items {
                element: element.clone(),
                items: Chunks::new(),
            },
        }
    }

    /// Before `set` at `index`, which is inside: memory for what it copies.
    fn write_room(&self, index: usize) -> Result<(), VmError> {
        match self {
            Self::Ints(items) => items.write_room(index),
            Self::Bools(items) => items.write_room(index),
            Self::Items { items, .. } => items.write_room(index),
        }
    }

    /// The item at `index`, shared.
    fn get(&self, index: usize) -> Option<ProdSlot> {
        match self {
            Self::Ints(items) => items.get(index).map(|item| ProdSlot::Int(*item)),
            Self::Bools(items) => items.get(index).map(|item| ProdSlot::Bool(*item)),
            Self::Items { items, .. } => items.get(index).cloned(),
        }
    }

    /// Replaces the item at `index`, and gives how many items were copied for that. An
    /// index past the end is a primitive fault, and an item of another type a type
    /// fault.
    fn set(&mut self, index: usize, item: ProdSlot) -> Result<usize, VmError> {
        fn put<T: Cell>(items: &mut Chunks<T>, index: usize, item: T) -> Result<usize, VmError> {
            let (place, copied) = items.get_mut(index).ok_or(VmError::PrimitiveFault)?;
            *place = item;
            Ok(copied)
        }
        match (self, item) {
            (Self::Ints(items), ProdSlot::Int(item)) => put(items, index, item),
            (Self::Bools(items), ProdSlot::Bool(item)) => put(items, index, item),
            (Self::Items { element, items }, item) if item.has_type(element) => {
                put(items, index, item)
            }
            _ => Err(VmError::TypeFault),
        }
    }

    /// Swaps `item` into the place at `index` of a sequence of type `own`. Where the
    /// index is outside, a type is another or something would have to be copied, it
    /// gives `false` and changes nothing.
    /// The old item is left in `item`. `any` is a planted defect: which types are
    /// not looked at.
    #[inline]
    fn swap_in(
        &mut self,
        index: usize,
        item: &mut ProdSlot,
        own: &PrimitiveType,
        any: AnyType,
    ) -> bool {
        fn put<T: Cell>(items: &mut Chunks<T>, index: usize, item: &mut T) -> bool {
            items
                .own_mut(index)
                .map(|place| core::mem::swap(place, item))
                .is_some()
        }
        let PrimitiveType::Data(DataType::Seq(own)) = own else {
            return false;
        };
        match (self, item, &**own) {
            (Self::Ints(items), ProdSlot::Int(item), DataType::Int) => put(items, index, item),
            (Self::Bools(items), ProdSlot::Bool(item), DataType::Bool) => put(items, index, item),
            (Self::Items { element, items }, item, own) => {
                any.fits(element, item, own) && put(items, index, item)
            }
            _ => false,
        }
    }

    /// Moves `item` to the end of a sequence of type `own` that has room for it, in
    /// the same way.
    #[inline]
    fn push_in_room(&mut self, item: &mut ProdSlot, own: &PrimitiveType, any: AnyType) -> bool {
        let PrimitiveType::Data(DataType::Seq(own)) = own else {
            return false;
        };
        match (self, item, &**own) {
            (Self::Ints(items), ProdSlot::Int(item), DataType::Int) => items.push_in_room(item),
            (Self::Bools(items), ProdSlot::Bool(item), DataType::Bool) => items.push_in_room(item),
            (Self::Items { element, items }, item, own) => {
                any.fits(element, item, own) && items.push_in_room(item)
            }
            _ => false,
        }
    }

    /// Adds an item at the end; the caller has made room for it.
    fn push(&mut self, item: ProdSlot) -> Result<(), VmError> {
        match (self, item) {
            (Self::Ints(items), ProdSlot::Int(item)) => items.push(item),
            (Self::Bools(items), ProdSlot::Bool(item)) => items.push(item),
            (Self::Items { element, items }, item) if item.has_type(element) => items.push(item),
            _ => return Err(VmError::TypeFault),
        }
        Ok(())
    }
}

// The canonical encoding (`target-spec.md` §7): the type, then the value at
// that type, which repeats no type of what is inside it.

fn put_data_type(bytes: &mut Vec<u8>, mut data_type: &DataType) {
    while let DataType::Seq(element) = data_type {
        bytes.push(4);
        data_type = element;
    }
    match data_type {
        DataType::Int => bytes.push(0),
        DataType::Bool => bytes.push(1),
        DataType::Unit => bytes.push(2),
        DataType::Text => bytes.push(3),
        DataType::Named(name) => {
            bytes.push(5);
            put_string(bytes, name);
        }
        DataType::Seq(_) => {}
    }
}

/// Appends the type and the value of a unit, a text, a sequence or a node.
/// It stops, and gives `false`, once there are more than `limit` bytes: a
/// value that a program made can hold one part so many times that its
/// encoding is larger than any memory. One from outside has been measured.
fn put_typed_data(bytes: &mut Vec<u8>, value: &Value, limit: usize) -> bool {
    match value.view() {
        View::Unit => bytes.push(2),
        View::Text(_) => bytes.push(3),
        View::Ints(_) => bytes.extend([4, 0]),
        View::Bools(_) => bytes.extend([4, 1]),
        View::Items(element, _) => {
            bytes.push(4);
            put_data_type(bytes, element);
        }
        View::Node(name, ..) => {
            bytes.push(5);
            put_string(bytes, name);
        }
        View::Int(_) | View::Bool(_) | View::Other => return true,
    }
    walk(value, |value| {
        match value.view() {
            View::Int(value) => put_signed(bytes, value),
            View::Bool(value) => bytes.push(u8::from(value)),
            View::Unit => bytes.push(0),
            View::Text(text) => put_string_bytes(bytes, text),
            View::Ints(items) => {
                put_unsigned(bytes, items.len() as u64);
                items.iter().for_each(|item| put_signed(bytes, *item));
            }
            View::Bools(items) => {
                put_unsigned(bytes, items.len() as u64);
                bytes.extend(items.iter().map(|item| u8::from(*item)));
            }
            View::Items(_, items) => put_unsigned(bytes, items.len() as u64),
            View::Node(_, case, _) => put_unsigned(bytes, u64::from(case)),
            // In no value that is well formed (`check_data`).
            View::Other => {}
        }
        if bytes.len() > limit { Err(()) } else { Ok(()) }
    })
    .is_ok()
}

fn put_signed(bytes: &mut Vec<u8>, value: i64) {
    put_unsigned(bytes, ((value as u64) << 1) ^ ((value >> 63) as u64));
}

/// Reads a type. Whether the types it names are declared is not checked.
fn read_data_type(reader: &mut Reader<'_>) -> Result<DataType, VmError> {
    let mut nesting = 0;
    let mut data_type = loop {
        match reader.byte()? {
            0 => break DataType::Int,
            1 => break DataType::Bool,
            2 => break DataType::Unit,
            3 => break DataType::Text,
            4 => nesting += 1,
            5 => break DataType::Named(Arc::from(reader.string()?)),
            _ => return Err(VmError::InvalidLiteralEncoding),
        }
        if nesting > MAX_VALUE_TYPE_NESTING {
            return Err(VmError::NestingLimit);
        }
    };
    for _ in 0..nesting {
        data_type = DataType::Seq(Arc::new(data_type));
    }
    // The name of a declared type nests too.
    if data_type.nesting() > MAX_VALUE_TYPE_NESTING {
        return Err(VmError::NestingLimit);
    }
    Ok(data_type)
}

/// Reads a type and a value of it. An integer or a boolean is refused here:
/// it has a value tag of its own.
fn read_typed_data(reader: &mut Reader<'_>, types: &Declarations) -> Result<Value, VmError> {
    let data_type = read_data_type(reader)?;
    if matches!(data_type, DataType::Int | DataType::Bool) || !types.covers(&data_type) {
        return Err(VmError::InvalidLiteralEncoding);
    }
    read_data(reader, &data_type, types)
}

fn read_bool(reader: &mut Reader<'_>) -> Result<bool, VmError> {
    match reader.byte()? {
        0 => Ok(false),
        1 => Ok(true),
        value => Err(VmError::InvalidBoolean(value)),
    }
}

/// The types of the values inside one that is being read or checked.
enum Expected<'a> {
    Items(&'a DataType, usize),
    Fields(core::slice::Iter<'a, (String, DataType)>),
}

impl<'a> Iterator for Expected<'a> {
    type Item = &'a DataType;

    fn next(&mut self) -> Option<&'a DataType> {
        match self {
            Self::Items(element, left) => {
                *left = left.checked_sub(1)?;
                Some(*element)
            }
            Self::Fields(fields) => fields.next().map(|(_, data_type)| data_type),
        }
    }
}

/// How many levels of `MAX_VALUE_NESTING` a value adds.
fn levels(value: &DataType) -> usize {
    match value {
        DataType::Named(_) => 2,
        DataType::Seq(_) => 1,
        _ => 0,
    }
}

/// Reads a value of `data_type`, whose types are declared. A vector grows as
/// what it holds is read, so a false count reserves nothing.
fn read_data(
    reader: &mut Reader<'_>,
    data_type: &DataType,
    types: &Declarations,
) -> Result<Value, VmError> {
    struct Open<'a> {
        shape: Shape,
        expected: Expected<'a>,
        levels: usize,
        done: Vec<Value>,
    }
    let mut known = KnownTypes::new(types);
    let mut open: Vec<Open<'_>> = Vec::new();
    let mut nesting = 0;
    let mut data_type = data_type;
    loop {
        nesting += levels(data_type);
        if nesting > MAX_VALUE_NESTING {
            return Err(VmError::NestingLimit);
        }
        let mut done = match data_type {
            DataType::Int => Some(Value::Int(reader.signed()?)),
            DataType::Bool => Some(Value::Bool(read_bool(reader)?)),
            DataType::Unit => match reader.byte()? {
                0 => Some(Value::Unit),
                _ => return Err(VmError::InvalidLiteralEncoding),
            },
            DataType::Text => Some(Value::text(reader.bytes()?.to_vec())),
            DataType::Seq(element) => match &**element {
                DataType::Int => {
                    let items = reader.counted(|reader| reader.signed())?;
                    Some(Value::Seq(SeqValue::ints(items)))
                }
                DataType::Bool => {
                    let items = reader.counted(read_bool)?;
                    Some(Value::Seq(SeqValue::bools(items)))
                }
                element => {
                    open.push(Open {
                        shape: Shape::Items(element.clone()),
                        expected: Expected::Items(element, reader.item_count()?),
                        levels: 1,
                        done: Vec::new(),
                    });
                    None
                }
            },
            DataType::Named(name) => {
                let case = u32::try_from(reader.unsigned()?)
                    .map_err(|_| VmError::InvalidLiteralEncoding)?;
                let fields = known
                    .fields(name, case)
                    .ok_or(VmError::InvalidLiteralEncoding)?;
                open.push(Open {
                    shape: Shape::Node(Arc::clone(name), case),
                    expected: Expected::Fields(fields.iter()),
                    levels: 2,
                    done: Vec::new(),
                });
                None
            }
        };
        if done.is_some() {
            nesting -= levels(data_type);
        }
        data_type = loop {
            if let Some(done) = done.take() {
                match open.last_mut() {
                    Some(top) => top.done.push(done),
                    None => return Ok(done),
                }
            }
            let top = open.last_mut().ok_or(VmError::InvalidLiteralEncoding)?;
            if let Some(next) = top.expected.next() {
                break next;
            }
            if let Some(complete) = open.pop() {
                nesting -= complete.levels;
                done = Some(complete.shape.close(complete.done));
            }
        };
    }
}

/// Checks that a data value is one of the language under `types`: a sequence
/// in its one form, at a known type that nests within the bound, with every
/// item of that type, and a node of a case that is declared, with fields of
/// the types declared there. The decoders make no other; a caller of this
/// library can.
///
/// With a `size`, the value comes from outside: its encoded size without its
/// type is added, and it may nest `MAX_VALUE_NESTING` levels.
fn check_data(
    value: &Value,
    types: &Declarations,
    mut size: Option<&mut usize>,
) -> Result<(), VmError> {
    const INVALID: VmError = VmError::InvalidLiteralEncoding;
    let valid = match value.view() {
        View::Items(element, _) => {
            element.nesting() < MAX_VALUE_TYPE_NESTING && types.covers(element)
        }
        View::Other => false,
        _ => true,
    };
    if !valid {
        return Err(INVALID);
    }
    let mut known = KnownTypes::new(types);
    let mut seen = alloc::collections::BTreeSet::new();
    let mut pending = vec![(Parts::of(core::slice::from_ref(value)), None, 0)];
    while let Some((top, expected, nesting)) = pending.last_mut() {
        let Some(value) = top.next() else {
            pending.pop();
            continue;
        };
        if let Some(expected) = expected {
            let expected: Option<&DataType> = Expected::next(expected);
            if !expected.is_some_and(|expected| value.has_type(expected)) {
                return Err(INVALID);
            }
        }
        let mut nesting = *nesting;
        if top.is_done() {
            pending.pop();
        }
        let expected = match value.view() {
            View::Items(element, items) => {
                if matches!(element, DataType::Int | DataType::Bool) {
                    return Err(INVALID);
                }
                nesting += 1;
                Some(Expected::Items(element, items.len()))
            }
            View::Node(name, case, inside) => {
                let fields = known.fields(name, case).ok_or(INVALID)?;
                if fields.len() != inside.len() {
                    return Err(INVALID);
                }
                nesting += 2;
                Some(Expected::Fields(fields.iter()))
            }
            View::Ints(_) | View::Bools(_) => {
                nesting += 1;
                None
            }
            _ => None,
        };
        if let Some(size) = &mut size {
            if nesting > MAX_VALUE_NESTING {
                return Err(VmError::NestingLimit);
            }
            measure_level(value, size)?;
        } else if let Some((place, true)) = value.place()
            && !seen.insert(place)
        {
            // Checked where it was seen first. (Its size counts each time.)
            continue;
        }
        if !value.inside().is_done() {
            pending.push((value.inside().iter(), expected, nesting));
        }
    }
    Ok(())
}

/// Adds the encoded size of a data value without its type and without the
/// values inside it.
fn measure_level(value: &Value, size: &mut usize) -> Result<(), VmError> {
    match value.view() {
        View::Int(value) => measure_signed(value, size),
        View::Text(bytes) => measure_bytes(bytes.len(), size),
        View::Ints(items) => {
            measure_add(size, unsigned_size(items.len() as u64))?;
            items
                .iter()
                .try_for_each(|item| measure_signed(*item, size))
        }
        View::Bools(items) => {
            measure_add(size, unsigned_size(items.len() as u64))?;
            measure_add(size, items.len())
        }
        View::Items(_, items) => measure_add(size, unsigned_size(items.len() as u64)),
        View::Node(_, case, _) => measure_add(size, unsigned_size(u64::from(case))),
        View::Bool(_) | View::Unit | View::Other => measure_add(size, 1),
    }
}

fn measure_data_type(mut data_type: &DataType, size: &mut usize) -> Result<(), VmError> {
    while let DataType::Seq(element) = data_type {
        measure_add(size, 1)?;
        data_type = element;
    }
    measure_add(size, 1)?;
    match data_type {
        DataType::Named(name) => measure_bytes(name.len(), size),
        _ => Ok(()),
    }
}

fn measure_signed(value: i64, size: &mut usize) -> Result<(), VmError> {
    let zigzag = ((value as u64) << 1) ^ ((value >> 63) as u64);
    measure_add(size, unsigned_size(zigzag))
}
