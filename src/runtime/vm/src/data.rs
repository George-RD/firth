// Data values: a unit, a text and a sequence at any element type
// (`target-spec.md` §2). `Value` holds them whole; the production executor
// holds the same values shared (`ProdSlot`, `ProdSeq`), at every level.
//
// The primitives over them are written once, on the shared form
// (`primitives.rs`). The conformance executor converts its own values to that
// form for one call and back, so it shares nothing and stays a check on the
// sharing.
//
// Functions here recurse once for each level of a value's type, which
// `MAX_VALUE_TYPE_NESTING` bounds.

/// How deep the type of a value may nest: one deeper than the types a
/// primitive's key can name, since `seq.empty[T]` makes a `Seq(T)`.
const MAX_VALUE_TYPE_NESTING: usize = MAX_NESTING + 1;

/// The bytes one item of a sequence counts for in
/// `ProductionReport::copied_bytes`, when the items are not integers or
/// booleans. A text or a sequence inside another is held by a reference, so
/// copying the outer one copies the reference and not what it refers to.
const ITEM_BYTES: usize = 16;

/// The items of a sequence. A sequence of integers or of booleans is packed
/// and has only that form. `Items` states its element type, so that an empty
/// one has a type too.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SeqValue {
    Ints(Vec<i64>),
    Bools(Vec<bool>),
    Items {
        element: DataType,
        items: Vec<Value>,
    },
}

/// `SeqValue` with its items shared.
#[derive(Debug, Clone)]
enum ProdSeq {
    Ints(Vec<i64>),
    Bools(Vec<bool>),
    Items {
        element: DataType,
        items: Vec<ProdSlot>,
    },
}

/// How deep a type nests: the number of `Seq` around its innermost type.
fn type_nesting(mut data_type: &DataType) -> usize {
    let mut depth = 0;
    while let DataType::Seq(element) = data_type {
        depth += 1;
        data_type = element;
    }
    depth
}

/// Whether every type `data_type` names is known. No type can be declared
/// yet, so one that names another is not (`todo.first-class-data`).
fn type_declared(mut data_type: &DataType) -> bool {
    while let DataType::Seq(element) = data_type {
        data_type = element;
    }
    !matches!(data_type, DataType::Named(_))
}

impl SeqValue {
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

    /// Whether the sequence is a value of the language: in its one form, at a
    /// known type that nests within the bound, with every item of that type.
    /// The decoders make no other; a caller of this library can.
    fn well_formed(&self) -> bool {
        let Self::Items { element, .. } = self else {
            return true;
        };
        type_nesting(element) < MAX_VALUE_TYPE_NESTING
            && type_declared(element)
            && self.items_well_formed()
    }

    fn items_well_formed(&self) -> bool {
        let Self::Items { element, items } = self else {
            return true;
        };
        !matches!(element, DataType::Int | DataType::Bool)
            && items.iter().all(|item| {
                item.has_type(element)
                    && match item {
                        Value::Seq(inner) => inner.items_well_formed(),
                        _ => true,
                    }
            })
    }
}

impl Value {
    /// Whether this is a data value of `data_type`, going by what a sequence
    /// says of itself.
    fn has_type(&self, data_type: &DataType) -> bool {
        match (self, data_type) {
            (Self::Int(_), DataType::Int)
            | (Self::Bool(_), DataType::Bool)
            | (Self::Unit, DataType::Unit)
            | (Self::Text(_), DataType::Text) => true,
            (Self::Seq(sequence), DataType::Seq(element)) => sequence.element() == &**element,
            _ => false,
        }
    }
}

impl ProdSlot {
    /// `Value::has_type` for a production slot.
    fn has_type(&self, data_type: &DataType) -> bool {
        match (self, data_type) {
            (Self::Int(_), DataType::Int)
            | (Self::Bool(_), DataType::Bool)
            | (Self::Unit, DataType::Unit)
            | (Self::Text(_), DataType::Text) => true,
            (Self::Seq(sequence), DataType::Seq(element)) => sequence.has_element(element),
            _ => false,
        }
    }

    /// Whether another holder shares this value's bytes or items.
    fn is_shared(&self) -> bool {
        match self {
            Self::Text(bytes) => Rc::strong_count(bytes) > 1,
            Self::Seq(items) => Rc::strong_count(items) > 1,
            _ => false,
        }
    }

    /// The bytes `unshare_data` copies: those of every text and sequence in
    /// the value that is held elsewhere too, `kept` for one inside such a
    /// sequence.
    fn shared_bytes(&self, kept: bool) -> u64 {
        let kept = kept || self.is_shared();
        let own = match self {
            Self::Text(bytes) if kept => bytes.len(),
            Self::Seq(items) if kept => items.len() * items.width(),
            _ => 0,
        };
        let inside = match self {
            Self::Seq(items) => match &**items {
                ProdSeq::Items { items, .. } => {
                    items.iter().map(|item| item.shared_bytes(kept)).sum()
                }
                _ => 0,
            },
            _ => 0,
        };
        own as u64 + inside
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

    /// Whether two data values are equal. Two references to one value are,
    /// without reading it.
    fn data_eq(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Int(left), Self::Int(right)) => left == right,
            (Self::Bool(left), Self::Bool(right)) => left == right,
            (Self::Unit, Self::Unit) => true,
            (Self::Text(left), Self::Text(right)) => Rc::ptr_eq(left, right) || left == right,
            (Self::Seq(left), Self::Seq(right)) => {
                Rc::ptr_eq(left, right)
                    || match (&**left, &**right) {
                        (ProdSeq::Ints(left), ProdSeq::Ints(right)) => left == right,
                        (ProdSeq::Bools(left), ProdSeq::Bools(right)) => left == right,
                        (
                            ProdSeq::Items { element, items },
                            ProdSeq::Items {
                                element: other,
                                items: others,
                            },
                        ) => {
                            element == other
                                && items.len() == others.len()
                                && items
                                    .iter()
                                    .zip(others)
                                    .all(|(left, right)| left.data_eq(right))
                        }
                        _ => false,
                    }
            }
            _ => false,
        }
    }
}

/// The production form of a data value, held once at every level. `None` for
/// a value that is not data.
fn share_data(value: Value) -> Option<ProdSlot> {
    Some(match value {
        Value::Int(value) => ProdSlot::Int(value),
        Value::Bool(value) => ProdSlot::Bool(value),
        Value::Unit => ProdSlot::Unit,
        Value::Text(bytes) => ProdSlot::Text(Rc::new(bytes)),
        Value::Seq(sequence) => ProdSlot::Seq(Rc::new(match sequence {
            SeqValue::Ints(items) => ProdSeq::Ints(items),
            SeqValue::Bools(items) => ProdSeq::Bools(items),
            SeqValue::Items { element, items } => ProdSeq::Items {
                element,
                items: items.into_iter().map(share_data).collect::<Option<_>>()?,
            },
        })),
        _ => return None,
    })
}

/// The value a data slot stands for, written out whole. `None` for a slot
/// that is not data.
fn unshare_data(slot: ProdSlot) -> Option<Value> {
    Some(match slot {
        ProdSlot::Int(value) => Value::Int(value),
        ProdSlot::Bool(value) => Value::Bool(value),
        ProdSlot::Unit => Value::Unit,
        ProdSlot::Text(bytes) => Value::Text(Rc::unwrap_or_clone(bytes)),
        ProdSlot::Seq(items) => Value::Seq(match Rc::unwrap_or_clone(items) {
            ProdSeq::Ints(items) => SeqValue::Ints(items),
            ProdSeq::Bools(items) => SeqValue::Bools(items),
            ProdSeq::Items { element, items } => SeqValue::Items {
                element,
                items: items
                    .into_iter()
                    .map(unshare_data)
                    .collect::<Option<_>>()?,
            },
        }),
        _ => return None,
    })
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
    /// The units from `start` to `end`, which are inside, with room for
    /// `capacity`.
    fn copy_range(&self, start: usize, end: usize, capacity: usize) -> Result<Self, VmError>;
    /// Keeps only the units from `start` to `end`, which are inside.
    fn cut(&mut self, start: usize, end: usize);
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

fn cut_items<T>(items: &mut Vec<T>, start: usize, end: usize) {
    items.truncate(end);
    items.drain(..start);
}

impl Run for Vec<u8> {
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
        Vec::len(self)
    }

    fn width(&self) -> usize {
        1
    }

    fn copy_range(&self, start: usize, end: usize, capacity: usize) -> Result<Self, VmError> {
        copy_items(self, start, end, capacity)
    }

    fn cut(&mut self, start: usize, end: usize) {
        cut_items(self, start, end);
    }

    fn grow(&mut self, additional: usize) -> Result<(), VmError> {
        reserve(self, additional)
    }

    fn append(&mut self, other: &Self) -> Result<(), VmError> {
        self.extend_from_slice(other);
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

    fn copy_range(&self, start: usize, end: usize, capacity: usize) -> Result<Self, VmError> {
        Ok(match self {
            Self::Ints(items) => Self::Ints(copy_items(items, start, end, capacity)?),
            Self::Bools(items) => Self::Bools(copy_items(items, start, end, capacity)?),
            Self::Items { element, items } => Self::Items {
                element: element.clone(),
                items: copy_items(items, start, end, capacity)?,
            },
        })
    }

    fn cut(&mut self, start: usize, end: usize) {
        match self {
            Self::Ints(items) => cut_items(items, start, end),
            Self::Bools(items) => cut_items(items, start, end),
            Self::Items { items, .. } => cut_items(items, start, end),
        }
    }

    fn grow(&mut self, additional: usize) -> Result<(), VmError> {
        match self {
            Self::Ints(items) => reserve(items, additional),
            Self::Bools(items) => reserve(items, additional),
            Self::Items { items, .. } => reserve(items, additional),
        }
    }

    fn append(&mut self, other: &Self) -> Result<(), VmError> {
        match (self, other) {
            (Self::Ints(items), Self::Ints(more)) => items.extend_from_slice(more),
            (Self::Bools(items), Self::Bools(more)) => items.extend_from_slice(more),
            (Self::Items { items, .. }, Self::Items { items: more, .. }) => {
                items.extend_from_slice(more);
            }
            _ => return Err(VmError::TypeFault),
        }
        Ok(())
    }
}

impl ProdSeq {
    fn empty(element: &DataType) -> Self {
        match element {
            DataType::Int => Self::Ints(Vec::new()),
            DataType::Bool => Self::Bools(Vec::new()),
            _ => Self::Items {
                element: element.clone(),
                items: Vec::new(),
            },
        }
    }

    fn has_element(&self, element: &DataType) -> bool {
        match self {
            Self::Ints(_) => *element == DataType::Int,
            Self::Bools(_) => *element == DataType::Bool,
            Self::Items { element: own, .. } => own == element,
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

    /// Replaces the item at `index`. An index past the end is a primitive
    /// fault, and an item of another type a type fault.
    fn set(&mut self, index: usize, item: ProdSlot) -> Result<(), VmError> {
        fn put<T>(items: &mut [T], index: usize, item: T) -> Result<(), VmError> {
            *items.get_mut(index).ok_or(VmError::PrimitiveFault)? = item;
            Ok(())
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
// that type, which repeats no type of an item.

fn put_data_type(bytes: &mut Vec<u8>, data_type: &DataType) {
    match data_type {
        DataType::Int => bytes.push(0),
        DataType::Bool => bytes.push(1),
        DataType::Unit => bytes.push(2),
        DataType::Text => bytes.push(3),
        DataType::Seq(element) => {
            bytes.push(4);
            put_data_type(bytes, element);
        }
        DataType::Named(name) => {
            bytes.push(5);
            put_string(bytes, name);
        }
    }
}

/// Appends the type and the value of a unit, a text or a sequence.
fn put_typed_data(bytes: &mut Vec<u8>, value: &Value) {
    match value {
        Value::Unit => put_data_type(bytes, &DataType::Unit),
        Value::Text(_) => put_data_type(bytes, &DataType::Text),
        Value::Seq(sequence) => {
            bytes.push(4);
            put_data_type(bytes, sequence.element());
        }
        _ => return,
    }
    put_data(bytes, value);
}

fn put_signed(bytes: &mut Vec<u8>, value: i64) {
    put_unsigned(bytes, ((value as u64) << 1) ^ ((value >> 63) as u64));
}

fn put_data(bytes: &mut Vec<u8>, value: &Value) {
    match value {
        Value::Int(value) => put_signed(bytes, *value),
        Value::Bool(value) => bytes.push(u8::from(*value)),
        Value::Unit => bytes.push(0),
        Value::Text(text) => put_string_bytes(bytes, text),
        Value::Seq(sequence) => {
            put_unsigned(bytes, sequence.len() as u64);
            match sequence {
                SeqValue::Ints(items) => items.iter().for_each(|item| put_signed(bytes, *item)),
                SeqValue::Bools(items) => bytes.extend(items.iter().map(|item| u8::from(*item))),
                SeqValue::Items { items, .. } => {
                    items.iter().for_each(|item| put_data(bytes, item));
                }
            }
        }
        // Not data, so in no well-formed sequence (`SeqValue::well_formed`).
        Value::Bytes(_) | Value::Quotation(_) | Value::PrimitiveValue { .. } | Value::World => {}
    }
}

fn read_data_type(reader: &mut Reader<'_>) -> Result<DataType, VmError> {
    let mut nesting = 0;
    let mut data_type = loop {
        match reader.byte()? {
            0 => break DataType::Int,
            1 => break DataType::Bool,
            2 => break DataType::Unit,
            3 => break DataType::Text,
            4 => nesting += 1,
            // 5 names a declared type, and no type can be declared yet.
            _ => return Err(VmError::InvalidLiteralEncoding),
        }
        if nesting > MAX_VALUE_TYPE_NESTING {
            return Err(VmError::NestingLimit);
        }
    };
    for _ in 0..nesting {
        data_type = DataType::Seq(Box::new(data_type));
    }
    Ok(data_type)
}

/// Reads a type and a value of it. An integer or a boolean is refused here:
/// it has a value tag of its own.
fn read_typed_data(reader: &mut Reader<'_>) -> Result<Value, VmError> {
    let data_type = read_data_type(reader)?;
    if matches!(data_type, DataType::Int | DataType::Bool) {
        return Err(VmError::InvalidLiteralEncoding);
    }
    read_data(reader, &data_type)
}

fn read_bool(reader: &mut Reader<'_>) -> Result<bool, VmError> {
    match reader.byte()? {
        0 => Ok(false),
        1 => Ok(true),
        value => Err(VmError::InvalidBoolean(value)),
    }
}

fn read_data(reader: &mut Reader<'_>, data_type: &DataType) -> Result<Value, VmError> {
    // The vector grows as items are read, so a false count reserves nothing.
    fn items<T>(
        reader: &mut Reader<'_>,
        mut read: impl FnMut(&mut Reader<'_>) -> Result<T, VmError>,
    ) -> Result<Vec<T>, VmError> {
        let count = reader.unsigned()?;
        // Every item takes at least a byte.
        if count > reader.remaining().len() as u64 {
            return Err(VmError::Truncated);
        }
        let mut items = Vec::new();
        for _ in 0..count {
            items.push(read(reader)?);
        }
        Ok(items)
    }
    match data_type {
        DataType::Int => reader.signed().map(Value::Int),
        DataType::Bool => read_bool(reader).map(Value::Bool),
        DataType::Unit => match reader.byte()? {
            0 => Ok(Value::Unit),
            _ => Err(VmError::InvalidLiteralEncoding),
        },
        DataType::Text => Ok(Value::Text(reader.bytes()?.to_vec())),
        DataType::Seq(element) => Ok(Value::Seq(match &**element {
            DataType::Int => SeqValue::Ints(items(reader, |reader| reader.signed())?),
            DataType::Bool => SeqValue::Bools(items(reader, |reader| read_bool(reader))?),
            element => SeqValue::Items {
                element: element.clone(),
                items: items(reader, |reader| read_data(reader, element))?,
            },
        })),
        DataType::Named(_) => Err(VmError::InvalidLiteralEncoding),
    }
}

/// Adds the encoded size of a well-formed data value, without its type.
fn measure_data(value: &Value, size: &mut usize) -> Result<(), VmError> {
    match value {
        Value::Int(value) => measure_signed(*value, size),
        Value::Text(bytes) => measure_bytes(bytes.len(), size),
        Value::Seq(sequence) => {
            measure_add(size, unsigned_size(sequence.len() as u64))?;
            match sequence {
                SeqValue::Ints(items) => items
                    .iter()
                    .try_for_each(|item| measure_signed(*item, size)),
                SeqValue::Bools(items) => measure_add(size, items.len()),
                SeqValue::Items { items, .. } => {
                    items.iter().try_for_each(|item| measure_data(item, size))
                }
            }
        }
        _ => measure_add(size, 1),
    }
}

fn measure_signed(value: i64, size: &mut usize) -> Result<(), VmError> {
    let zigzag = ((value as u64) << 1) ^ ((value >> 63) as u64);
    measure_add(size, unsigned_size(zigzag))
}
