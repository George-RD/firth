fn decode_word(reader: &mut Reader<'_>) -> Result<WordEntry, VmError> {
    let name = reader.string()?;
    if !is_canonical_identifier(name.as_bytes()) {
        return Err(VmError::InvalidIdentifier);
    }
    let erased_word_type = reader.string()?;
    if !is_canonical_word_type(&erased_word_type) {
        return Err(VmError::InvalidWordType);
    }
    let code = decode_code(reader, 0)?;
    let body_digest = reader.digest()?;
    let kernel_evidence_digest = reader.digest()?;
    let refinement_evidence_digest = reader.digest()?;
    if body_digest != sha256(&canonical_code(&code))
        || is_zero_digest(&kernel_evidence_digest)
        || is_zero_digest(&refinement_evidence_digest)
    {
        return Err(VmError::InvalidDigest);
    }
    let generation = reader.unsigned()?;
    Ok(WordEntry {
        name,
        erased_word_type,
        code,
        body_digest,
        kernel_evidence_digest,
        refinement_evidence_digest,
        generation,
    })
}

fn decode_code(reader: &mut Reader<'_>, depth: usize) -> Result<Vec<Instruction>, VmError> {
    if depth > MAX_NESTING {
        return Err(VmError::NestingLimit);
    }
    let count = reader.count()?;
    let mut code = Vec::with_capacity(count);
    for _ in 0..count {
        code.push(decode_instruction(reader, depth)?);
    }
    Ok(code)
}

fn decode_instruction(reader: &mut Reader<'_>, depth: usize) -> Result<Instruction, VmError> {
    let opcode = reader.byte()?;
    let (op, operand) = match opcode {
        0 => (
            Op::PushLiteral,
            Some(Operand::Literal(decode_literal(reader)?)),
        ),
        1 => (
            Op::PushQuote,
            Some(Operand::Quote(decode_quotation(reader, depth + 1)?)),
        ),
        2 => (Op::PushCapture, Some(Operand::Capture(reader.unsigned()?))),
        3 => (Op::Dup, None),
        4 => (Op::Drop, None),
        5 => (Op::Swap, None),
        6 => (Op::Call, None),
        7 => (Op::Dip, None),
        8 => (Op::Compose, None),
        9 => (Op::Quote, None),
        10 => (Op::If, None),
        13 => (Op::Pick, Some(Operand::Depth(reader.unsigned()?))),
        14 => (Op::Roll, Some(Operand::Depth(reader.unsigned()?))),
        11 => {
            let name = reader.string()?;
            if !is_canonical_identifier(name.as_bytes()) {
                return Err(VmError::InvalidIdentifier);
            }
            (Op::CallWord, Some(Operand::Word(name)))
        }
        12 => {
            let name = reader.string()?;
            if !is_canonical_identifier(name.as_bytes()) {
                return Err(VmError::InvalidIdentifier);
            }
            (Op::Prim, Some(Operand::Primitive(name)))
        }
        other => return Err(VmError::InvalidOpcode(other)),
    };
    Ok(Instruction { op, operand })
}

fn decode_quotation(reader: &mut Reader<'_>, depth: usize) -> Result<Quotation, VmError> {
    let code = decode_code(reader, depth)?;
    let capture_count = reader.count()?;
    let bitmap_bytes = reader.count_for(capture_count.div_ceil(8))?;
    let mut consumed = Vec::with_capacity(capture_count);
    for index in 0..capture_count {
        consumed.push(bitmap_bytes[index / 8] & (1 << (index % 8)) != 0);
    }
    if capture_count % 8 != 0
        && bitmap_bytes
            .last()
            .is_some_and(|byte| byte & !((1 << (capture_count % 8)) - 1) != 0)
    {
        return Err(VmError::InvalidCaptureBitmap);
    }
    // Only an executing frame consumes a slot, and a consumed slot is never
    // pushed back as a value, so no static or input quotation can carry one.
    if consumed.iter().any(|flag| *flag) {
        return Err(VmError::InvalidCaptureBitmap);
    }
    let mut captures = Vec::with_capacity(capture_count);
    for _ in 0..capture_count {
        captures.push(decode_value(reader, depth)?);
    }
    validate_capture_indices(&code, capture_count as u64)?;
    Ok(Quotation {
        code,
        captures,
        consumed,
    })
}

fn validate_capture_indices(code: &[Instruction], count: u64) -> Result<(), VmError> {
    for instruction in code {
        match instruction.operand.as_ref() {
            Some(Operand::Capture(index)) if *index >= count => {
                return Err(VmError::InvalidCaptureIndex(*index));
            }
            Some(Operand::Quote(quotation)) => {
                validate_capture_indices(&quotation.code, quotation.captures.len() as u64)?;
                for capture in &quotation.captures {
                    validate_capture_value_indices(capture)?;
                }
            }
            _ => {}
        }
    }
    Ok(())
}

fn validate_capture_value_indices(value: &Value) -> Result<(), VmError> {
    if let Value::Quotation(quotation) = value {
        validate_capture_indices(&quotation.code, quotation.captures.len() as u64)?;
        for capture in &quotation.captures {
            validate_capture_value_indices(capture)?;
        }
    }
    Ok(())
}

fn decode_value(reader: &mut Reader<'_>, depth: usize) -> Result<Value, VmError> {
    match reader.byte()? {
        0 => Ok(Value::Int(reader.signed()?)),
        1 => match reader.byte()? {
            0 => Ok(Value::Bool(false)),
            1 => Ok(Value::Bool(true)),
            value => Err(VmError::InvalidBoolean(value)),
        },
        2 => Ok(Value::Bytes(reader.bytes()?.to_vec())),
        3 => Ok(Value::Quotation(decode_quotation(reader, depth + 1)?)),
        4 => Ok(Value::PrimitiveValue {
            tag: reader.unsigned()?,
            bytes: reader.bytes()?.to_vec(),
        }),
        5 => Ok(Value::World),
        tag => Err(VmError::InvalidValueTag(tag)),
    }
}

fn decode_literal(reader: &mut Reader<'_>) -> Result<Value, VmError> {
    match reader.byte()? {
        0 => Ok(Value::Int(reader.signed()?)),
        1 => match reader.byte()? {
            0 => Ok(Value::Bool(false)),
            1 => Ok(Value::Bool(true)),
            value => Err(VmError::InvalidBoolean(value)),
        },
        2 => Ok(Value::Bytes(reader.bytes()?.to_vec())),
        // Sequence literals (`{ 1 2 3 }`) are the only primitive values an
        // image may carry as literals; see `is_literal`.
        4 => {
            let tag = reader.unsigned()?;
            let value = Value::PrimitiveValue {
                tag,
                bytes: reader.bytes()?.to_vec(),
            };
            if !is_literal(&value) {
                return Err(VmError::InvalidLiteralEncoding);
            }
            Ok(value)
        }
        3 => Err(VmError::InvalidLiteralEncoding),
        tag => Err(VmError::InvalidValueTag(tag)),
    }
}

pub fn execute(image: &Image) -> Result<Vec<Value>, VmError> {
    Ok(execute_report(image, DEFAULT_FUEL)?.stack)
}

pub fn execute_with_fuel(image: &Image, fuel: u64) -> Result<Vec<Value>, VmError> {
    Ok(execute_report(image, fuel)?.stack)
}

pub fn execute_report(image: &Image, fuel: u64) -> Result<ExecutionReport, VmError> {
    execute_report_with_registry(image, fuel, &default_registry())
}

pub fn execute_report_with_registry(
    image: &Image,
    fuel: u64,
    registry: &PrimitiveRegistry,
) -> Result<ExecutionReport, VmError> {
    execute_report_with_stack(image, Vec::new(), fuel, registry)
}

/// Executes a checked image with an explicit bottom-to-top initial value stack.
/// This is the boundary used by the Lean differential fixture corpus.
pub fn execute_report_with_stack(
    image: &Image,
    initial_stack: Vec<Value>,
    fuel: u64,
    registry: &PrimitiveRegistry,
) -> Result<ExecutionReport, VmError> {
    execute_report_entry(image, "main", initial_stack, fuel, registry)
}

/// Executes a named entry word with an explicit bottom-to-top initial stack.
pub fn execute_report_entry(
    image: &Image,
    entry: &str,
    initial_stack: Vec<Value>,
    fuel: u64,
    registry: &PrimitiveRegistry,
) -> Result<ExecutionReport, VmError> {
    #[cfg(test)]
    let checked = initial_stack.clone();
    let result = (|| {
        validate_image_resource_bounds(image)?;
        let resolver = StaticWordResolver { image };
        let word = resolver.resolve(entry)?;
        execute_report_resolved(word, &resolver, initial_stack, fuel, registry)
    })();
    #[cfg(test)]
    production_cross_check_report(image, entry, checked, fuel, registry, &result);
    result
}

fn execute_report_resolved(
    resolved: ResolvedWord<'_>,
    resolver: &dyn WordResolver,
    initial_stack: Vec<Value>,
    fuel: u64,
    registry: &PrimitiveRegistry,
) -> Result<ExecutionReport, VmError> {
    let (image, word) = resolved.parts();
    validate_image(image)?;
    if registry.version != image.gamma_version {
        return Err(VmError::UnsupportedGamma(registry.version));
    }
    validate_initial_stack(&initial_stack)?;
    if initial_stack.iter().any(value_contains_world) {
        return Err(VmError::WorldValue);
    }
    let mut host = ScriptedHost::default();
    let mut state = new_machine(initial_stack, fuel, None, &mut host);
    let environment = ExecutionEnvironment { resolver, registry };
    run_code(
        &word.code,
        &mut [],
        &mut [],
        image,
        &environment,
        &mut state,
        &word.name,
    )?;
    Ok(ExecutionReport {
        stack: terminal_stack(state.stack, registry)?,
        cost: state.cost,
        trace: state.trace,
        io_ops: state.io_ops,
        frames: Vec::new(),
    })
}

/// Executes while retaining deterministic state and location information on a trap.
pub fn execute_diagnostic(
    image: &Image,
    fuel: u64,
    registry: &PrimitiveRegistry,
) -> ExecutionOutcome {
    execute_diagnostic_with_stack(image, Vec::new(), fuel, registry)
}

pub fn execute_diagnostic_with_stack(
    image: &Image,
    initial_stack: Vec<Value>,
    fuel: u64,
    registry: &PrimitiveRegistry,
) -> ExecutionOutcome {
    execute_diagnostic_with_stack_budget(image, initial_stack, fuel, registry, None)
}

pub fn execute_diagnostic_with_stack_budget(
    image: &Image,
    initial_stack: Vec<Value>,
    fuel: u64,
    registry: &PrimitiveRegistry,
    allocation_budget: Option<usize>,
) -> ExecutionOutcome {
    execute_diagnostic_entry(
        image,
        "main",
        initial_stack,
        fuel,
        registry,
        allocation_budget,
    )
}

/// Executes a named entry word while retaining deterministic state and
/// location information on a trap. `main` is the conventional entry; an
/// embedding that compiled a differently named word names it here rather than
/// wrapping it, so the cost report carries no administrative call it did not
/// really make.
pub fn execute_diagnostic_entry(
    image: &Image,
    entry: &str,
    initial_stack: Vec<Value>,
    fuel: u64,
    registry: &PrimitiveRegistry,
    allocation_budget: Option<usize>,
) -> ExecutionOutcome {
    #[cfg(test)]
    let checked = initial_stack.clone();
    let outcome = conformance_diagnostic_entry(
        image,
        entry,
        initial_stack,
        fuel,
        registry,
        allocation_budget,
        None,
    );
    // Every unit test that runs an image through the conformance executor
    // also runs it through the production executor and requires agreement.
    #[cfg(test)]
    production_cross_check(
        image,
        entry,
        checked,
        fuel,
        registry,
        allocation_budget.is_some(),
        &outcome,
    );
    outcome
}

/// Runs a program: `entry` starts with the `World` alone on the stack, and
/// every I/O primitive it runs is an effect of `host`. It should give the
/// `World` back, alone or below an exit status; the caller checks that, and
/// calls `Host::finish`.
pub fn execute_world(
    image: &Image,
    entry: &str,
    fuel: u64,
    registry: &PrimitiveRegistry,
    host: &mut dyn Host,
) -> ExecutionOutcome {
    conformance_diagnostic_entry(
        image,
        entry,
        vec![Value::World],
        fuel,
        registry,
        None,
        Some(host),
    )
}

/// With a host, `initial_stack` may hold the `World`; without one it may not,
/// and then no I/O primitive can pass validation.
#[allow(clippy::too_many_arguments)]
fn conformance_diagnostic_entry(
    image: &Image,
    entry: &str,
    initial_stack: Vec<Value>,
    fuel: u64,
    registry: &PrimitiveRegistry,
    allocation_budget: Option<usize>,
    host: Option<&mut dyn Host>,
) -> ExecutionOutcome {
    if let Err(error) = validate_image(image) {
        return refused_trap(error);
    }
    if registry.version != image.gamma_version {
        return refused_trap(VmError::UnsupportedGamma(registry.version));
    }
    let resolver = StaticWordResolver { image };
    let Ok(resolved) = resolver.resolve(entry) else {
        return refused_trap(VmError::UnknownWord(String::from(entry)));
    };
    let (_, word) = resolved.parts();
    if let Err(error) = validate_initial_stack(&initial_stack) {
        return refused_trap(error);
    }
    let mut no_world = ScriptedHost::default();
    let host = match host {
        Some(host) => host,
        None if initial_stack.iter().any(value_contains_world) => {
            return refused_trap(VmError::WorldValue);
        }
        None => &mut no_world,
    };
    let mut state = new_machine(initial_stack, fuel, allocation_budget, host);
    let environment = ExecutionEnvironment {
        resolver: &resolver,
        registry,
    };
    match run_code(
        &word.code,
        &mut [],
        &mut [],
        image,
        &environment,
        &mut state,
        entry,
    ) {
        Ok(()) => match terminal_stack(state.stack.clone(), registry) {
            Ok(stack) => ExecutionOutcome::Complete(ExecutionReport {
                stack,
                cost: state.cost,
                trace: state.trace,
                io_ops: state.io_ops,
                frames: state.frames,
            }),
            Err(error) => diagnostic_trap(error, state),
        },
        Err(error) => diagnostic_trap(error, state),
    }
}
