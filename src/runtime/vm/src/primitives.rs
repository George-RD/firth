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

fn eq_int(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_int_pair(context)?;
    context.push_bool(left == right)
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

/// The element at `index` of a sequence whose elements are `width` bytes
/// wide. An index past the end is a primitive fault, never a default.
fn element(bytes: &[u8], index: i64, width: usize) -> Result<&[u8], VmError> {
    let index = usize::try_from(index).map_err(|_| VmError::PrimitiveFault)?;
    let start = index.checked_mul(width).ok_or(VmError::PrimitiveFault)?;
    let end = start.checked_add(width).ok_or(VmError::PrimitiveFault)?;
    bytes.get(start..end).ok_or(VmError::PrimitiveFault)
}

/// The same element of a sequence, writable. Faults exactly where `element`
/// does.
fn element_mut(bytes: &mut [u8], index: i64, width: usize) -> Result<&mut [u8], VmError> {
    let index = usize::try_from(index).map_err(|_| VmError::PrimitiveFault)?;
    let start = index.checked_mul(width).ok_or(VmError::PrimitiveFault)?;
    let end = start.checked_add(width).ok_or(VmError::PrimitiveFault)?;
    bytes.get_mut(start..end).ok_or(VmError::PrimitiveFault)
}

fn int_seq_empty(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    context.push_primitive(SEQ_INT_TAG, Vec::new())
}

fn int_seq_len(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let bytes = context.take_payload(SEQ_INT_TAG)?;
    context.push_int(i64::try_from(bytes.len() / 8).map_err(|_| VmError::PrimitiveFault)?)
}

fn int_seq_at(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let index = context.pop_int()?;
    let bytes = context.take_payload(SEQ_INT_TAG)?;
    let mut word = [0u8; 8];
    word.copy_from_slice(element(&bytes, index, 8)?);
    context.push_int(i64::from_le_bytes(word))
}

fn int_seq_push(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let value = context.pop_int()?;
    let mut bytes = context.take_payload(SEQ_INT_TAG)?;
    context
        .writable(&mut bytes, 8)?
        .extend_from_slice(&value.to_le_bytes());
    context.push_payload(SEQ_INT_TAG, bytes)
}

/// Replaces the element at an index, keeping the length. An index that is
/// negative or past the end is a primitive fault, like `intSeqAt`.
fn int_seq_set(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let value = context.pop_int()?;
    let index = context.pop_int()?;
    let mut bytes = context.take_payload(SEQ_INT_TAG)?;
    element_mut(context.writable(&mut bytes, 0)?, index, 8)?
        .copy_from_slice(&value.to_le_bytes());
    context.push_payload(SEQ_INT_TAG, bytes)
}

fn bool_seq_empty(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    context.push_primitive(SEQ_BOOL_TAG, Vec::new())
}

fn bool_seq_len(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let bytes = context.take_payload(SEQ_BOOL_TAG)?;
    context.push_int(i64::try_from(bytes.len()).map_err(|_| VmError::PrimitiveFault)?)
}

fn bool_seq_at(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let index = context.pop_int()?;
    let bytes = context.take_payload(SEQ_BOOL_TAG)?;
    let byte = element(&bytes, index, 1)?[0];
    context.push_bool(byte == 1)
}

fn bool_seq_push(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let value = context.pop_bool()?;
    let mut bytes = context.take_payload(SEQ_BOOL_TAG)?;
    context.writable(&mut bytes, 1)?.push(u8::from(value));
    context.push_payload(SEQ_BOOL_TAG, bytes)
}

fn bool_seq_set(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let value = context.pop_bool()?;
    let index = context.pop_int()?;
    let mut bytes = context.take_payload(SEQ_BOOL_TAG)?;
    element_mut(context.writable(&mut bytes, 0)?, index, 1)?[0] = u8::from(value);
    context.push_payload(SEQ_BOOL_TAG, bytes)
}

/// The number of bytes in a text. A length past `i64` is a primitive fault,
/// as the reference's checked `text.len` is; no text the VM can hold has one.
fn text_len(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let bytes = context.take_payload(TEXT_TAG)?;
    context.push_int(i64::try_from(bytes.len()).map_err(|_| VmError::PrimitiveFault)?)
}

/// The byte at an index, from 0 to 255. An index that is negative or past the
/// end is a primitive fault, like `intSeqAt`.
fn text_at(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let index = context.pop_int()?;
    let bytes = context.take_payload(TEXT_TAG)?;
    let byte = element(&bytes, index, 1)?[0];
    context.push_int(i64::from(byte))
}

/// The bytes from `start` up to but not including `end`. It is a primitive
/// fault unless `0 <= start <= end <= length`.
fn text_slice(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let end = context.pop_int()?;
    let start = context.pop_int()?;
    let bytes = context.take_payload(TEXT_TAG)?;
    let start = usize::try_from(start).map_err(|_| VmError::PrimitiveFault)?;
    let end = usize::try_from(end).map_err(|_| VmError::PrimitiveFault)?;
    if start > end || end > bytes.len() {
        return Err(VmError::PrimitiveFault);
    }
    let bytes = context.slice(bytes, start, end)?;
    context.push_payload(TEXT_TAG, bytes)
}

/// Pops two texts, `left` below `right`.
fn pop_text_pair(context: &mut PrimitiveContext<'_>) -> Result<(Payload, Payload), VmError> {
    let right = context.take_payload(TEXT_TAG)?;
    let left = context.take_payload(TEXT_TAG)?;
    Ok((left, right))
}

fn text_concat(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (mut left, right) = pop_text_pair(context)?;
    context
        .writable(&mut left, right.len())?
        .extend_from_slice(&right);
    context.push_payload(TEXT_TAG, left)
}

fn text_eq(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_text_pair(context)?;
    context.push_bool(*left == *right)
}

/// Bytewise lexicographic order: `[u8]` compares bytes as unsigned values and
/// puts a proper prefix first.
fn text_lt(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let (left, right) = pop_text_pair(context)?;
    context.push_bool(*left < *right)
}

/// The bytes of a text as a `Seq Int`, each from 0 to 255.
fn text_to_bytes(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let bytes = context.take_payload(TEXT_TAG)?;
    let size = bytes
        .len()
        .checked_mul(8)
        .ok_or(VmError::AllocationFailure)?;
    let mut sequence = Vec::new();
    reserve(&mut sequence, size)?;
    for byte in bytes.iter() {
        sequence.extend_from_slice(&i64::from(*byte).to_le_bytes());
    }
    context.push_primitive(SEQ_INT_TAG, sequence)
}

/// The text whose bytes are the elements of a `Seq Int`. An element outside
/// 0 to 255 is a primitive fault.
fn text_from_bytes(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
    let sequence = context.take_payload(SEQ_INT_TAG)?;
    let mut bytes = Vec::new();
    reserve(&mut bytes, sequence.len() / 8)?;
    for chunk in sequence.chunks_exact(8) {
        let mut word = [0u8; 8];
        word.copy_from_slice(chunk);
        let value = i64::from_le_bytes(word);
        bytes.push(u8::try_from(value).map_err(|_| VmError::PrimitiveFault)?);
    }
    context.push_primitive(TEXT_TAG, bytes)
}

pub fn default_registry() -> PrimitiveRegistry {
    PrimitiveRegistry {
        version: GAMMA_VERSION,
        opaque_tags: &[(LINEAR_TAG, Usage::Linear)],
        definitions: vec![
            PrimitiveDefinition {
                name: "addInt",
                cost: 1,
                body: PrimitiveBody::Pure(add_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "subInt",
                cost: 1,
                body: PrimitiveBody::Pure(sub_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "mulInt",
                cost: 1,
                body: PrimitiveBody::Pure(mul_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "ltInt",
                cost: 1,
                body: PrimitiveBody::Pure(lt_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "eqInt",
                cost: 1,
                body: PrimitiveBody::Pure(eq_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "leInt",
                cost: 1,
                body: PrimitiveBody::Pure(le_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "gtInt",
                cost: 1,
                body: PrimitiveBody::Pure(gt_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "geInt",
                cost: 1,
                body: PrimitiveBody::Pure(ge_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "divInt",
                cost: 1,
                body: PrimitiveBody::Pure(div_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "modInt",
                cost: 1,
                body: PrimitiveBody::Pure(mod_int),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "andBool",
                cost: 1,
                body: PrimitiveBody::Pure(and_bool),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "orBool",
                cost: 1,
                body: PrimitiveBody::Pure(or_bool),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "notBool",
                cost: 1,
                body: PrimitiveBody::Pure(not_bool),
                input: &[Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "intSeqEmpty",
                cost: 1,
                body: PrimitiveBody::Pure(int_seq_empty),
                input: &[],
                output: &[Usage::Many],
                value_tags: &[(SEQ_INT_TAG, Usage::Many)],
            },
            PrimitiveDefinition {
                name: "intSeqLen",
                cost: 1,
                body: PrimitiveBody::Pure(int_seq_len),
                input: &[Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "intSeqAt",
                cost: 1,
                body: PrimitiveBody::Pure(int_seq_at),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "intSeqPush",
                cost: 1,
                body: PrimitiveBody::Pure(int_seq_push),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "intSeqSet",
                cost: 1,
                body: PrimitiveBody::Pure(int_seq_set),
                input: &[Usage::Many, Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "boolSeqEmpty",
                cost: 1,
                body: PrimitiveBody::Pure(bool_seq_empty),
                input: &[],
                output: &[Usage::Many],
                value_tags: &[(SEQ_BOOL_TAG, Usage::Many)],
            },
            PrimitiveDefinition {
                name: "boolSeqLen",
                cost: 1,
                body: PrimitiveBody::Pure(bool_seq_len),
                input: &[Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "boolSeqAt",
                cost: 1,
                body: PrimitiveBody::Pure(bool_seq_at),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "boolSeqPush",
                cost: 1,
                body: PrimitiveBody::Pure(bool_seq_push),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "boolSeqSet",
                cost: 1,
                body: PrimitiveBody::Pure(bool_seq_set),
                input: &[Usage::Many, Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "textLen",
                cost: 1,
                body: PrimitiveBody::Pure(text_len),
                input: &[Usage::Many],
                output: &[Usage::Many],
                value_tags: &[(TEXT_TAG, Usage::Many)],
            },
            PrimitiveDefinition {
                name: "textAt",
                cost: 1,
                body: PrimitiveBody::Pure(text_at),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "textSlice",
                cost: 1,
                body: PrimitiveBody::Pure(text_slice),
                input: &[Usage::Many, Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "textConcat",
                cost: 1,
                body: PrimitiveBody::Pure(text_concat),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "textEq",
                cost: 1,
                body: PrimitiveBody::Pure(text_eq),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "textLt",
                cost: 1,
                body: PrimitiveBody::Pure(text_lt),
                input: &[Usage::Many, Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "textToBytes",
                cost: 1,
                body: PrimitiveBody::Pure(text_to_bytes),
                input: &[Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "textFromBytes",
                cost: 1,
                body: PrimitiveBody::Pure(text_from_bytes),
                input: &[Usage::Many],
                output: &[Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "ioReadLine",
                cost: 1,
                body: PrimitiveBody::Io(IoOp::ReadLine),
                input: &[Usage::Linear],
                output: &[Usage::Linear, Usage::Many, Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "ioReadAll",
                cost: 1,
                body: PrimitiveBody::Io(IoOp::ReadAll),
                input: &[Usage::Linear],
                output: &[Usage::Linear, Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "ioWriteOut",
                cost: 1,
                body: PrimitiveBody::Io(IoOp::WriteOut),
                input: &[Usage::Linear, Usage::Many],
                output: &[Usage::Linear],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "ioWriteErr",
                cost: 1,
                body: PrimitiveBody::Io(IoOp::WriteErr),
                input: &[Usage::Linear, Usage::Many],
                output: &[Usage::Linear],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "ioArgCount",
                cost: 1,
                body: PrimitiveBody::Io(IoOp::ArgCount),
                input: &[Usage::Linear],
                output: &[Usage::Linear, Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "ioArg",
                cost: 1,
                body: PrimitiveBody::Io(IoOp::Arg),
                input: &[Usage::Linear, Usage::Many],
                output: &[Usage::Linear, Usage::Many, Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "ioReadFile",
                cost: 1,
                body: PrimitiveBody::Io(IoOp::ReadFile),
                input: &[Usage::Linear, Usage::Many],
                output: &[Usage::Linear, Usage::Many, Usage::Many],
                value_tags: &[],
            },
            PrimitiveDefinition {
                name: "ioWriteFile",
                cost: 1,
                body: PrimitiveBody::Io(IoOp::WriteFile),
                input: &[Usage::Linear, Usage::Many, Usage::Many],
                output: &[Usage::Linear, Usage::Many],
                value_tags: &[],
            },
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
    let words = reader.vector(|reader| decode_word(reader))?;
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
