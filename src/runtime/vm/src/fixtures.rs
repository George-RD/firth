fn fixture_stack(encoded: &str) -> Result<Vec<Value>, VmError> {
    if encoded == "-" || encoded.is_empty() {
        return Ok(Vec::new());
    }
    encoded
        .split(',')
        .map(|item| {
            if let Some(value) = item.strip_prefix("i:") {
                value
                    .parse()
                    .map(Value::Int)
                    .map_err(|_| VmError::InvalidLeb128)
            } else if item == "true" {
                Ok(Value::Bool(true))
            } else if item == "false" {
                Ok(Value::Bool(false))
            } else if item.contains(':') {
                fixture_value(item)
            } else {
                item.parse()
                    .map(Value::Int)
                    .map_err(|_| VmError::InvalidLeb128)
            }
        })
        .collect()
}

fn fixture_world(encoded: &str) -> Result<WorldState, VmError> {
    parse_json(encoded)
        .ok()
        .and_then(|json| decode_world_state(&json, "world").ok())
        .ok_or(VmError::InvalidLiteralEncoding)
}

fn fixture_dictionary(encoded: &str) -> Result<Vec<WordEntry>, VmError> {
    if encoded == "-" || encoded.is_empty() {
        return Ok(Vec::new());
    }
    encoded
        .split(';')
        .map(|entry| {
            let (name, code) = entry.split_once('=').ok_or(VmError::Truncated)?;
            Ok(fixture_word(name, fixture_code(code)?))
        })
        .collect()
}

fn fixture_code(encoded: &str) -> Result<Vec<Instruction>, VmError> {
    fixture_tokens(encoded)
        .into_iter()
        .filter(|token| !token.is_empty() && token != "-")
        .map(|token| fixture_instruction(&token))
        .collect()
}

fn fixture_tokens(encoded: &str) -> Vec<String> {
    let mut tokens = Vec::new();
    let mut start = 0;
    let mut depth = 0;
    for (index, byte) in encoded.bytes().enumerate() {
        match byte {
            b'[' => depth += 1,
            b']' => depth -= 1,
            b',' if depth == 0 => {
                tokens.push(String::from(&encoded[start..index]));
                start = index + 1;
            }
            _ => {}
        }
    }
    tokens.push(String::from(&encoded[start..]));
    tokens
}

fn fixture_instruction(token: &str) -> Result<Instruction, VmError> {
    let bare = token.trim_matches('"');
    let instruction = |op| Instruction { op, operand: None };
    match bare {
        "dup" => Ok(instruction(Op::Dup)),
        "drop" => Ok(instruction(Op::Drop)),
        "swap" => Ok(instruction(Op::Swap)),
        "call" => Ok(instruction(Op::Call)),
        "dip" => Ok(instruction(Op::Dip)),
        "compose" => Ok(instruction(Op::Compose)),
        "quote" => Ok(instruction(Op::Quote)),
        "if" => Ok(instruction(Op::If)),
        token if token.starts_with("pick:") || token.starts_with("roll:") => Ok(Instruction {
            op: if token.starts_with("pick:") {
                Op::Pick
            } else {
                Op::Roll
            },
            operand: Some(Operand::Depth(
                token[5..].parse().map_err(|_| VmError::InvalidLeb128)?,
            )),
        }),
        token if token.starts_with("word:") => Ok(Instruction {
            op: Op::CallWord,
            operand: Some(Operand::Word(String::from(&token[5..]))),
        }),
        token if token.starts_with("prim:") => Ok(Instruction {
            op: Op::Prim,
            operand: Some(Operand::Primitive(
                PrimKey::parse(token[5..].trim_matches('"')).ok_or(VmError::InvalidPrimitiveKey)?,
            )),
        }),
        token if token.starts_with("pushi:") => Ok(Instruction {
            op: Op::PushLiteral,
            operand: Some(Operand::Literal(Value::Int(
                token[6..].parse().map_err(|_| VmError::InvalidLeb128)?,
            ))),
        }),
        token if token.starts_with("pushb:") => Ok(Instruction {
            op: Op::PushLiteral,
            operand: Some(Operand::Literal(Value::Bool(&token[6..] == "true"))),
        }),
        token if token.starts_with("pushv:") => Ok(Instruction {
            op: Op::PushLiteral,
            operand: Some(Operand::Literal(fixture_value(&token[6..])?)),
        }),
        token if token.starts_with("pushq:[") && token.ends_with(']') => Ok(Instruction {
            op: Op::PushQuote,
            operand: Some(Operand::Quote(Quotation {
                code: fixture_code(&token[7..token.len() - 1])?,
                captures: Vec::new(),
                consumed: Vec::new(),
            })),
        }),
        _ => Err(VmError::InvalidOpcode(255)),
    }
}

/// A value in the conformance grammar's `text:HEX`, `data:HEX` or
/// `primitive:TAG:HEX` form, such as `text:6869` for the text `hi`.
fn fixture_value(encoded: &str) -> Result<Value, VmError> {
    let (kind, rest) = encoded.split_once(':').ok_or(VmError::Truncated)?;
    match kind {
        "text" => fixture_hex(rest).map(Value::text),
        "data" => {
            let bytes = fixture_hex(rest)?;
            let mut reader = Reader::new(&bytes);
            let value = read_typed_data(&mut reader, &Declarations::default())?;
            if matches!(value, Value::Text(_)) || !reader.remaining().is_empty() {
                return Err(VmError::InvalidLiteralEncoding);
            }
            Ok(value)
        }
        "primitive" => {
            let (tag, hex) = rest.split_once(':').ok_or(VmError::Truncated)?;
            Ok(Value::PrimitiveValue {
                tag: tag.parse().map_err(|_| VmError::InvalidLeb128)?,
                bytes: fixture_hex(hex)?,
            })
        }
        _ => Err(VmError::InvalidLiteralEncoding),
    }
}

fn fixture_hex(hex: &str) -> Result<Vec<u8>, VmError> {
    if !hex.len().is_multiple_of(2) || !hex.is_ascii() {
        return Err(VmError::InvalidLiteralEncoding);
    }
    (0..hex.len())
        .step_by(2)
        .map(|index| u8::from_str_radix(&hex[index..index + 2], 16))
        .collect::<Result<Vec<u8>, _>>()
        .map_err(|_| VmError::InvalidLiteralEncoding)
}

fn fixture_word(name: &str, code: Vec<Instruction>) -> WordEntry {
    WordEntry {
        name: String::from(name),
        erased_word_type: String::from("(--)"),
        body_digest: body_digest(&code),
        code,
        kernel_evidence_digest: evidence_digest(&[]),
        refinement_evidence_digest: evidence_digest(&[]),
        generation: 0,
    }
}

fn fixture_image(words: Vec<WordEntry>) -> Image {
    seal_image(1, words)
}
