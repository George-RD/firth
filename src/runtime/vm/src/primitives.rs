fn add_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    context.push_int(left.checked_add(right).ok_or(VmError::PrimitiveFault)?)
}

/// Pops the two integer operands of a binary primitive, `left` below `right`.
fn pop_int_pair(context: &mut PrimitiveContext<'_>) -> Result<(i64, i64), VmError> {
    let right = context.pop_int()?;
    let left = context.pop_int()?;
    Ok((left, right))
}

fn sub_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    context.push_int(left.checked_sub(right).ok_or(VmError::PrimitiveFault)?)
}

fn mul_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    context.push_int(left.checked_mul(right).ok_or(VmError::PrimitiveFault)?)
}

/// Euclidean division, as Lean's `Int./`: `left = right * q + r` with
/// `0 <= r < |right|`. A zero divisor is a primitive fault, and so is
/// `i64::MIN / -1`, whose quotient is past `i64`.
fn div_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    context.push_int(
        left.checked_div_euclid(right)
            .ok_or(VmError::PrimitiveFault)?,
    )
}

/// The Euclidean remainder, as Lean's `Int.%`: never negative. A zero divisor
/// is a primitive fault. Every remainder by `-1` is `0`, including that of
/// `i64::MIN`, which `checked_rem_euclid` would refuse only because the
/// quotient beside it overflows; the remainder itself is in range.
fn mod_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    if right == 0 {
        return Err(VmError::PrimitiveFault);
    }
    if right == -1 {
        return context.push_int(0);
    }
    context.push_int(left.rem_euclid(right))
}

fn lt_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    context.push_bool(left < right)
}

fn le_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    context.push_bool(left <= right)
}

fn gt_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    context.push_bool(left > right)
}

fn ge_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    context.push_bool(left >= right)
}

fn and_bool(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let right = context.pop_bool()?;
    let left = context.pop_bool()?;
    context.push_bool(left && right)
}

fn or_bool(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let right = context.pop_bool()?;
    let left = context.pop_bool()?;
    context.push_bool(left || right)
}

fn not_bool(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let value = context.pop_bool()?;
    context.push_bool(!value)
}

/// An index as a position. One that is negative, or past what an address can
/// be, is a primitive fault, as one past the end is.
fn position(index: i64) -> Result<usize, VmError> {
    usize::try_from(index).map_err(|_| VmError::PrimitiveFault)
}

/// `text.slice` and `seq.slice[T]`: the units from `start` up to but not
/// including `end`. It is a primitive fault unless
/// `0 <= start <= end <= length`.
fn slice_run<T: Run>(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    if context.value_items()? {
        return Ok(());
    }
    let end = context.pop_int()?;
    let start = context.pop_int()?;
    let value = context.pop_run::<T>()?;
    let (start, end) = (position(start)?, position(end)?);
    if start > end || end > value.len() {
        return Err(VmError::PrimitiveFault);
    }
    let value = context.slice(value, start, end)?;
    context.push_slot(T::slot(value))
}

/// `text.concat` and `seq.concat[T]`: the upper value at the end of the lower.
fn concat_runs<T: Run>(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    if context.value_items()? {
        return Ok(());
    }
    let right = context.pop_run::<T>()?;
    let left = context.pop_run::<T>()?;
    let mut joined = context.held_once(left, right.len())?;
    only(&mut joined)?.append(&right)?;
    context.push_slot(T::slot(joined))
}

/// `text.len` and `seq.len[T]`. A length past `i64` is a primitive fault, as
/// the reference's is; no value the VM can hold has one.
fn len_run<T: Run>(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    if context.value_items()? {
        return Ok(());
    }
    let length = context.pop_run::<T>()?.len();
    context.push_int(i64::try_from(length).map_err(|_| VmError::PrimitiveFault)?)
}

/// The value inside a reference `held_once` gave.
fn only<T>(value: &mut Rc<T>) -> Result<&mut T, VmError> {
    Rc::get_mut(value).ok_or(VmError::PrimitiveFault)
}

/// The empty sequence of the element type its key names.
fn seq_empty(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    if context.value_items()? {
        return Ok(());
    }
    let PrimKey::Seq(_, element) = &context.definition.key else {
        return Err(VmError::PrimitiveFault);
    };
    let empty = ProdSeq::empty(element);
    context.push_slot(ProdSlot::Seq(Rc::new(empty)))
}

/// The item at an index, shared with the sequence it is in. An index past the
/// end is a primitive fault, never a default.
fn seq_at(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    if context.value_items()? {
        return Ok(());
    }
    let index = context.pop_int()?;
    let items = context.pop_run::<ProdSeq>()?;
    let item = items.get(position(index)?).ok_or(VmError::PrimitiveFault)?;
    // The sequence goes first. A short one is freed here, so its item is then held once.
    // One that waits to be freed (`garbage.rs`) holds the item until then.
    drop(items);
    context.push_slot(item)
}

fn seq_push(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    if context.value_items()? {
        return Ok(());
    }
    let item = context.pop_slot()?;
    let items = context.pop_run::<ProdSeq>()?;
    let mut items = context.held_once(items, 1)?;
    only(&mut items)?.push(item)?;
    context.push_slot(ProdSlot::Seq(items))
}

/// Replaces the item at an index, keeping the length. An index that is
/// negative or past the end is a primitive fault, like `seq.at`.
fn seq_set(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    if context.value_items()? {
        return Ok(());
    }
    let item = context.pop_slot()?;
    let index = context.pop_int()?;
    let items = context.pop_run::<ProdSeq>()?;
    let index = position(index)?;
    let shared = Rc::strong_count(&items) > 1;
    #[cfg(feature = "steptime")]
    let mut lap = step_times::Lap::start();
    let mut items = context.held_once(items, 0)?;
    #[cfg(feature = "steptime")]
    lap.end("last block and root copied");
    if shared && index < items.len() {
        // Of one held once the guard has made sure (`PrimGuard::Index`).
        items.write_room(index)?;
    }
    #[cfg(feature = "steptime")]
    lap.end("room for the path");
    let copied = only(&mut items)?.set(index, item)?;
    #[cfg(feature = "steptime")]
    lap.end("path copied");
    context.note_copied(&*items, copied);
    context.push_slot(ProdSlot::Seq(items))
}

/// Whether two data values of one type are equal. The operands stay where they
/// are until they are compared, which can fail for want of memory
/// (`PrimGuard::Untaken`).
fn data_eq(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    if context.value_items()? {
        return Ok(());
    }
    let equal = context.compare_operands()?;
    context.pop_slot()?;
    context.pop_slot()?;
    context.push_bool(equal)
}

/// `node.make[N,c]`: the value of case `c` of `N` with its operands as the
/// fields, the last on top.
fn node_make(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let definition = context.definition;
    let (PrimKey::Node(_, _, case), [PrimitiveType::Data(DataType::Named(name))]) =
        (&definition.key, definition.output.as_slice())
    else {
        return Err(VmError::PrimitiveFault);
    };
    context.make_node(Arc::clone(name), *case, definition.input.len())
}

/// `node.case[N]`: the index of the case, from 0 in the order declared.
fn node_case(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    context.push_case()
}

/// `node.get[N,c,i]`: field `i` of a value of case `c`. A value of another
/// case is a primitive fault.
fn node_get(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let PrimKey::Node(NodeOp::Get(field), _, case) = context.definition.key else {
        return Err(VmError::PrimitiveFault);
    };
    context.push_field(case, field as usize)
}

/// `node.put[N,c,i]`: a value of case `c` with field `i` replaced. A value of
/// another case is a primitive fault.
fn node_put(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let PrimKey::Node(NodeOp::Put(field), _, case) = context.definition.key else {
        return Err(VmError::PrimitiveFault);
    };
    context.put_field(case, field as usize)
}

/// The byte at an index, from 0 to 255. An index that is negative or past the
/// end is a primitive fault, like `seq.at`.
fn text_at(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let index = context.pop_int()?;
    let bytes = context.pop_run::<TextBytes>()?;
    let byte = *bytes.get(position(index)?).ok_or(VmError::PrimitiveFault)?;
    context.push_int(i64::from(byte))
}

/// Bytewise lexicographic order: `[u8]` compares bytes as unsigned values and
/// puts a proper prefix first.
fn text_lt(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let right = context.pop_run::<TextBytes>()?;
    let left = context.pop_run::<TextBytes>()?;
    context.push_bool(left.0 < right.0)
}

/// The bytes of a text as a `Seq Int`, each from 0 to 255.
fn text_to_bytes(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let bytes = context.pop_run::<TextBytes>()?;
    let items = Chunks::of_items(bytes.iter().map(|byte| i64::from(*byte)))?;
    context.push_slot(ProdSlot::Seq(Rc::new(ProdSeq::Ints(items))))
}

/// The text whose bytes are the elements of a `Seq Int`. An element outside
/// 0 to 255 is a primitive fault.
fn text_from_bytes(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let items = context.pop_run::<ProdSeq>()?;
    let ProdSeq::Ints(items) = &*items else {
        return Err(VmError::TypeFault);
    };
    let mut bytes = Vec::new();
    reserve(&mut bytes, items.len())?;
    for item in items.parts() {
        bytes.push(u8::try_from(*item).map_err(|_| VmError::PrimitiveFault)?);
    }
    context.push_slot(ProdSlot::Text(Rc::new(TextBytes(bytes))))
}

/// A primitive that costs one unit, as every primitive does.
fn definition(
    key: PrimKey,
    body: PrimitiveBody,
    input: &[PrimitiveType],
    output: &[PrimitiveType],
) -> PrimitiveDefinition {
    PrimitiveDefinition {
        key,
        cost: 1,
        body,
        input: input.to_vec(),
        output: output.to_vec(),
    }
}

/// The operations on a value of a declared type, for the cases and the fields
/// it has.
fn node_family(key: &PrimKey, types: &Declarations) -> Option<PrimitiveDefinition> {
    let (PrimKey::Node(_, name, _) | PrimKey::CaseOf(name)) = key else {
        return None;
    };
    let node = PrimitiveType::Data(DataType::Named(Arc::from(name.as_str())));
    let pure = |handler: PrimitiveHandler, input: &[PrimitiveType], output: PrimitiveType| {
        definition(key.clone(), PrimitiveBody::Pure(handler), input, &[output])
    };
    let PrimKey::Node(op, _, case) = key else {
        types.cases(name)?;
        return Some(pure(node_case, &[node], PrimitiveType::Data(DataType::Int)));
    };
    let fields = types.fields(name, *case)?;
    let field = |index: u32| {
        let (_, data_type) = fields.get(index as usize)?;
        Some(PrimitiveType::Data(data_type.clone()))
    };
    Some(match op {
        NodeOp::Make => {
            let input: Vec<_> = fields
                .iter()
                .map(|(_, data_type)| PrimitiveType::Data(data_type.clone()))
                .collect();
            pure(node_make, &input, node)
        }
        NodeOp::Get(index) => pure(node_get, &[node], field(*index)?),
        NodeOp::Put(index) => pure(node_put, &[node.clone(), field(*index)?], node),
    })
}

/// The primitives that exist at every known type: `eq[T]`, the seven
/// operations of a sequence of `T`, and those of a declared type.
fn data_family(key: &PrimKey, types: &Declarations) -> Option<PrimitiveDefinition> {
    const INT: PrimitiveType = PrimitiveType::Data(DataType::Int);
    let (PrimKey::Eq(data_type) | PrimKey::Seq(_, data_type)) = key else {
        return node_family(key, types);
    };
    // The same bound as a key read from its spelling has.
    if !types.covers(data_type) || data_type.nesting() > MAX_TYPE_NESTING {
        return None;
    }
    let item = PrimitiveType::Data(data_type.clone());
    let seq = PrimitiveType::Data(DataType::Seq(Arc::new(data_type.clone())));
    let pure = |handler: PrimitiveHandler, input: &[PrimitiveType], output: PrimitiveType| {
        definition(key.clone(), PrimitiveBody::Pure(handler), input, &[output])
    };
    Some(match key {
        PrimKey::Seq(op, _) => match op {
            SeqOp::Empty => pure(seq_empty, &[], seq),
            SeqOp::Len => pure(len_run::<ProdSeq>, &[seq], INT),
            SeqOp::At => pure(seq_at, &[seq, INT], item),
            SeqOp::Set => pure(seq_set, &[seq.clone(), INT, item], seq),
            SeqOp::Push => pure(seq_push, &[seq.clone(), item], seq),
            SeqOp::Slice => pure(slice_run::<ProdSeq>, &[seq.clone(), INT, INT], seq),
            SeqOp::Concat => pure(concat_runs::<ProdSeq>, &[seq.clone(), seq.clone()], seq),
        },
        _ => pure(
            data_eq,
            &[item.clone(), item],
            PrimitiveType::Data(DataType::Bool),
        ),
    })
}

pub fn default_registry() -> PrimitiveRegistry {
    use PrimitiveType::World;
    const INT: PrimitiveType = PrimitiveType::Data(DataType::Int);
    const BOOL: PrimitiveType = PrimitiveType::Data(DataType::Bool);
    const TEXT: PrimitiveType = PrimitiveType::Data(DataType::Text);
    let ints = PrimitiveType::Data(DataType::Seq(Arc::new(DataType::Int)));
    let pure = |key, handler: PrimitiveHandler, input: &[PrimitiveType], output| {
        definition(key, PrimitiveBody::Pure(handler), input, &[output])
    };
    let arithmetic = |op, handler| pure(PrimKey::Int(op), handler, &[INT, INT], INT);
    let comparison = |op, handler| pure(PrimKey::Cmp(op), handler, &[INT, INT], BOOL);
    let logic =
        |op, handler, input: &[PrimitiveType]| pure(PrimKey::Bool(op), handler, input, BOOL);
    let text = |op, handler, input: &[PrimitiveType], output| {
        pure(PrimKey::Text(op), handler, input, output)
    };
    let io = |op, input: &[PrimitiveType], output: &[PrimitiveType]| {
        definition(PrimKey::Io(op), PrimitiveBody::Io(op), input, output)
    };
    PrimitiveRegistry {
        version: GAMMA_VERSION,
        value_tags: &[(LINEAR_TAG, Usage::Linear)],
        family: data_family,
        definitions: vec![
            arithmetic(IntOp::Add, add_int),
            arithmetic(IntOp::Sub, sub_int),
            arithmetic(IntOp::Mul, mul_int),
            arithmetic(IntOp::Div, div_int),
            arithmetic(IntOp::Mod, mod_int),
            comparison(CmpOp::Lt, lt_int),
            comparison(CmpOp::Le, le_int),
            comparison(CmpOp::Gt, gt_int),
            comparison(CmpOp::Ge, ge_int),
            logic(BoolOp::And, and_bool, &[BOOL, BOOL]),
            logic(BoolOp::Or, or_bool, &[BOOL, BOOL]),
            logic(BoolOp::Not, not_bool, &[BOOL]),
            text(TextOp::Len, len_run::<TextBytes>, &[TEXT], INT),
            text(TextOp::At, text_at, &[TEXT, INT], INT),
            text(
                TextOp::Slice,
                slice_run::<TextBytes>,
                &[TEXT, INT, INT],
                TEXT,
            ),
            text(
                TextOp::Concat,
                concat_runs::<TextBytes>,
                &[TEXT, TEXT],
                TEXT,
            ),
            text(TextOp::Lt, text_lt, &[TEXT, TEXT], BOOL),
            text(TextOp::ToBytes, text_to_bytes, &[TEXT], ints.clone()),
            text(TextOp::FromBytes, text_from_bytes, &[ints], TEXT),
            io(IoOp::ReadLine, &[World], &[World, TEXT, BOOL]),
            io(IoOp::ReadAll, &[World], &[World, TEXT]),
            io(IoOp::WriteOut, &[World, TEXT], &[World]),
            io(IoOp::WriteErr, &[World, TEXT], &[World]),
            io(IoOp::ArgCount, &[World], &[World, INT]),
            io(IoOp::Arg, &[World, INT], &[World, TEXT, BOOL]),
            io(IoOp::ReadFile, &[World, TEXT], &[World, TEXT, BOOL]),
            io(IoOp::WriteFile, &[World, TEXT, TEXT], &[World, BOOL]),
        ],
    }
}

pub fn decode(bytes: &[u8]) -> Result<Image, VmError> {
    if bytes.len() > MAX_BYTES {
        return Err(VmError::InputTooLarge);
    }
    let mut reader = Reader::new(bytes);
    let format_version = u16::try_from(reader.unsigned()?).map_err(|_| VmError::InvalidLeb128)?;
    if format_version != FORMAT_VERSION {
        return Err(VmError::UnsupportedFormat(format_version));
    }
    let image_version = reader.unsigned()?;
    let gamma_version = reader.unsigned()?;
    if gamma_version != GAMMA_VERSION {
        return Err(VmError::UnsupportedGamma(gamma_version));
    }
    let types = Declarations::decode(&mut reader)?;
    let words = reader.vector(|reader| decode_word(reader, &types))?;
    for pair in words.windows(2) {
        if pair[0].name.as_bytes() >= pair[1].name.as_bytes() {
            return Err(if pair[0].name == pair[1].name {
                VmError::DuplicateWord
            } else {
                VmError::UnsortedWords
            });
        }
    }
    let dictionary_digest = reader.digest()?;
    let image_digest = reader.digest()?;
    if dictionary_digest != sha256(&canonical_dictionary(&words))
        || image_digest
            != sha256(&canonical_image_identity(
                format_version,
                image_version,
                gamma_version,
                &types,
                &dictionary_digest,
            ))
    {
        return Err(VmError::InvalidDigest);
    }
    if !reader.remaining().is_empty() {
        return Err(VmError::TrailingBytes);
    }
    let image = Image {
        format_version,
        image_version,
        gamma_version,
        types,
        words,
        dictionary_digest,
        image_digest,
    };
    validate_image(&image)?;
    Ok(image)
}

/// Decode a generated Lean fixture row through the same binary image decoder
/// used for real VM images. This is production support for the differential
/// harness, not a test-only alternate image representation.
///
/// A row has nine fields. A program's row states its initial stack as `world`
/// and has two more: the world the run starts from and the one it leaves, in
/// the portable JSON of `world_json.rs`.
pub fn decode_fixture_line(line: &str) -> Result<FixtureCase, VmError> {
    let fields: Vec<&str> = line.split('|').collect();
    let (initial_stack, worlds) = match fields[..] {
        [_, "world", _, _, _, _, _, _, _, initial, terminal] => (
            vec![Value::World],
            Some((fixture_world(initial)?, fixture_world(terminal)?)),
        ),
        [_, stack, _, _, _, _, _, _, _] => (fixture_stack(stack)?, None),
        _ => return Err(VmError::Truncated),
    };
    let mut words = fixture_dictionary(fields[2])?;
    words.push(fixture_word("main", fixture_code(fields[3])?));
    let image = fixture_image(words);
    let image = decode(&encode_image(&image))?;
    Ok(FixtureCase {
        name: String::from(fields[0]),
        initial_stack,
        image,
        outcome: String::from(fields[4]),
        final_stack: String::from(fields[5]),
        lean_cost: fields[6].parse().map_err(|_| VmError::InvalidLeb128)?,
        residual_frames: String::from(fields[7]),
        target_cost: fields[8].parse().map_err(|_| VmError::InvalidLeb128)?,
        worlds,
    })
}
