// One function per opcode, so that only the active path's temporaries
// occupy native stack at each level of quotation or word nesting (see the
// note above `run_code` in `execute.rs`).

fn step_push_literal(instruction: &Instruction, machine: &mut Machine) -> Result<(), VmError> {
    match instruction.operand.as_ref() {
        Some(Operand::Literal(value)) if is_literal(value) => {
            reserve_stack(machine, 1)?;
            machine.stack.push(Slot::Value(value.clone()));
            Ok(())
        }
        _ => Err(VmError::InvalidLiteralEncoding),
    }
}

fn step_push_quote(
    instruction: &Instruction,
    pc: usize,
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
    current_word: &str,
) -> Result<(), VmError> {
    let Some(Operand::Quote(quotation)) = instruction.operand.as_ref() else {
        return Err(VmError::StackFault);
    };
    reserve_stack(machine, 1)?;
    if quotation.usage(environment.registry) == Usage::Linear {
        let origin = (
            String::from(current_word),
            pc,
            canonical_code(&quotation.code),
        );
        if machine.linear_quotes.contains(&origin) {
            return Err(VmError::ResourceFault);
        }
        consume_allocation_budget(machine)?;
        reserve(&mut machine.linear_quotes, 1)?;
        machine.linear_quotes.push(origin);
    }
    machine
        .stack
        .push(Slot::Value(Value::quotation(quotation.clone())));
    Ok(())
}

fn step_push_capture(
    instruction: &Instruction,
    captures: &mut [Value],
    consumed: &mut [bool],
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
) -> Result<(), VmError> {
    let Some(Operand::Capture(index)) = instruction.operand.as_ref() else {
        return Err(VmError::StackFault);
    };
    let index = usize::try_from(*index).map_err(|_| VmError::InvalidCaptureIndex(*index))?;
    let Some(value) = captures.get_mut(index) else {
        return Err(VmError::InvalidCaptureIndex(index as u64));
    };
    let Some(used) = consumed.get_mut(index) else {
        return Err(VmError::InvalidCaptureIndex(index as u64));
    };
    if *used {
        return Err(VmError::ResourceFault);
    }
    if value.usage(environment.registry) == Usage::Linear {
        reserve_stack(machine, 1)?;
        *used = true;
        let moved = core::mem::replace(value, Value::Bytes(Vec::new()));
        machine.stack.push(if matches!(moved, Value::World) {
            Slot::WorldMarker
        } else {
            Slot::Value(moved)
        });
    } else {
        reserve_stack(machine, 1)?;
        machine.stack.push(Slot::Value(value.clone()));
    }
    Ok(())
}

fn step_dup(environment: &ExecutionEnvironment<'_>, machine: &mut Machine) -> Result<(), VmError> {
    let value = machine.stack.last().ok_or(VmError::StackFault)?;
    let Slot::Value(value) = value else {
        return Err(VmError::ResourceFault);
    };
    if value.usage(environment.registry) == Usage::Linear {
        return Err(VmError::ResourceFault);
    }
    let copy = value.clone();
    reserve_stack(machine, 1)?;
    machine.stack.push(Slot::Value(copy));
    Ok(())
}

fn step_drop(environment: &ExecutionEnvironment<'_>, machine: &mut Machine) -> Result<(), VmError> {
    match machine.stack.pop().ok_or(VmError::StackFault)? {
        Slot::Value(value) if value.usage(environment.registry) == Usage::Many => Ok(()),
        Slot::Value(_) | Slot::WorldMarker => Err(VmError::ResourceFault),
    }
}

fn step_swap(machine: &mut Machine) -> Result<(), VmError> {
    let n = machine.stack.len();
    if n < 2 {
        return Err(VmError::StackFault);
    }
    machine.stack.swap(n - 1, n - 2);
    Ok(())
}

/// The stack index `depth` values below the top.
fn depth_index(instruction: &Instruction, machine: &Machine) -> Result<usize, VmError> {
    let Some(Operand::Depth(depth)) = instruction.operand.as_ref() else {
        return Err(VmError::StackFault);
    };
    let depth = usize::try_from(*depth).map_err(|_| VmError::StackFault)?;
    machine
        .stack
        .len()
        .checked_sub(depth)
        .and_then(|above| above.checked_sub(1))
        .ok_or(VmError::StackFault)
}

/// `PICK n` copies the value `n` below the top; validation has already
/// checked that it is a `many` value.
fn step_pick(instruction: &Instruction, machine: &mut Machine) -> Result<(), VmError> {
    let index = depth_index(instruction, machine)?;
    let copy = machine.stack[index].clone();
    reserve_stack(machine, 1)?;
    machine.stack.push(copy);
    Ok(())
}

/// `ROLL n` moves the value `n` below the top to the top.
fn step_roll(instruction: &Instruction, machine: &mut Machine) -> Result<(), VmError> {
    let index = depth_index(instruction, machine)?;
    let moved = machine.stack.remove(index);
    machine.stack.push(moved);
    Ok(())
}

fn step_call(
    image: &Image,
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
    current_word: &str,
) -> Result<(), VmError> {
    let mut quotation = pop_quotation(machine)?;
    run_code(
        &quotation.code,
        &mut quotation.captures,
        &mut quotation.consumed,
        image,
        environment,
        machine,
        current_word,
    )?;
    ensure_captures_consumed(&quotation, environment.registry)
}

fn step_dip(
    image: &Image,
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
    current_word: &str,
) -> Result<(), VmError> {
    let mut dip = enter_dip(machine)?;
    run_code(
        &dip.quotation.code,
        &mut dip.quotation.captures,
        &mut dip.quotation.consumed,
        image,
        environment,
        machine,
        current_word,
    )?;
    leave_dip(dip, environment, machine)
}

/// What a `DIP` keeps while its quotation runs.
struct Dip {
    quotation: Quotation,
    protected: Slot,
    /// The frame's own continuation, to restore once the dipped quotation has
    /// run. The root frame is `Halt`, so resetting to `Return` unconditionally
    /// would publish a residual configuration that cannot be resumed.
    restored: Continuation,
}

// It is boxed, and both ends of a `DIP` are functions of their own, so that
// `step_dip` keeps a pointer on the native stack at each level, not a value.
#[inline(never)]
fn enter_dip(machine: &mut Machine) -> Result<Box<Dip>, VmError> {
    reserve_stack(machine, 1)?;
    let quotation = pop_quotation(machine)?;
    let protected = machine.stack.pop().ok_or(VmError::StackFault)?;
    let restored = machine
        .frames
        .last()
        .map_or(Continuation::Return, |frame| frame.continuation);
    if let Some(frame) = machine.frames.last_mut() {
        frame.continuation = Continuation::RestoreDip;
        frame.saved.clear();
        reserve(&mut frame.saved, 1)?;
        frame.saved.push(slot_value(protected.clone()));
    }
    Ok(Box::new(Dip {
        quotation,
        protected,
        restored,
    }))
}

#[inline(never)]
#[allow(clippy::boxed_local)]
fn leave_dip(
    dip: Box<Dip>,
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
) -> Result<(), VmError> {
    let Dip {
        quotation,
        protected,
        restored,
    } = *dip;
    ensure_captures_consumed(&quotation, environment.registry)?;
    if let Some(frame) = machine.frames.last_mut() {
        frame.saved.clear();
        frame.continuation = restored;
    }
    reserve_stack(machine, 1)?;
    machine.stack.push(protected);
    Ok(())
}

fn step_compose(machine: &mut Machine) -> Result<(), VmError> {
    reserve_stack(machine, 1)?;
    let right = pop_quotation(machine)?;
    let left = pop_quotation(machine)?;
    let right_capture_count = right.captures.len();
    let mut consumed = left.consumed;
    reserve_target(machine, &mut consumed, right.consumed.len())?;
    consumed.extend(right.consumed.iter().copied());
    let mut captures = left.captures;
    reserve_target(machine, &mut captures, right.captures.len())?;
    captures.extend(right.captures);
    let offset = captures.len() - right_capture_count;
    let mut code = left.code;
    reserve_target(machine, &mut code, right.code.len())?;
    code.extend(rebase_captures(&right.code, offset)?);
    machine.stack.push(Slot::Value(Value::quotation(Quotation {
        code,
        captures,
        consumed,
    })));
    Ok(())
}

fn step_quote(machine: &mut Machine) -> Result<(), VmError> {
    reserve_stack(machine, 1)?;
    let value = slot_value(machine.stack.pop().ok_or(VmError::StackFault)?);
    machine.stack.push(Slot::Value(Value::quotation(Quotation {
        code: vec![Instruction {
            op: Op::PushCapture,
            operand: Some(Operand::Capture(0)),
        }],
        captures: vec![value],
        consumed: vec![false],
    })));
    Ok(())
}

fn owns_linear_captures(captures: &[Value], registry: &PrimitiveRegistry) -> bool {
    captures
        .iter()
        .any(|value| value.usage(registry) == Usage::Linear)
}

fn top_is_tail_quotation(machine: &Machine, registry: &PrimitiveRegistry) -> bool {
    matches!(
        machine.stack.last(),
        Some(Slot::Value(Value::Quotation(quotation)))
            if !owns_linear_captures(&quotation.captures, registry)
    )
}

/// Pops the condition and both branches and returns the chosen branch.
fn take_if_branch(
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
) -> Result<Quotation, VmError> {
    let false_branch = pop_quotation(machine)?;
    let true_branch = pop_quotation(machine)?;
    let condition = match machine.stack.pop().ok_or(VmError::StackFault)? {
        Slot::Value(Value::Bool(value)) => value,
        _ => return Err(VmError::TypeFault),
    };
    if true_branch.usage(environment.registry) == Usage::Linear
        || false_branch.usage(environment.registry) == Usage::Linear
    {
        return Err(VmError::ResourceFault);
    }
    Ok(if condition { true_branch } else { false_branch })
}

fn step_if(
    image: &Image,
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
    current_word: &str,
) -> Result<(), VmError> {
    let branch = take_if_branch(environment, machine)?;
    run_branch(branch, image, environment, machine, current_word)
}

fn run_branch(
    mut branch: Quotation,
    image: &Image,
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
    current_word: &str,
) -> Result<(), VmError> {
    run_code(
        &branch.code,
        &mut branch.captures,
        &mut branch.consumed,
        image,
        environment,
        machine,
        current_word,
    )
}

/// Resolves a word and charges its entry. A nested entry adds a frame, so it
/// is refused past `MAX_CALL_DEPTH` before being charged; a tail entry
/// replaces the current frame and needs no depth check.
fn enter_word<'x>(
    instruction: &Instruction,
    environment: &ExecutionEnvironment<'x>,
    machine: &mut Machine,
    nested: bool,
) -> Result<ResolvedWord<'x>, VmError> {
    let Some(Operand::Word(name)) = instruction.operand.as_ref() else {
        return Err(VmError::StackFault);
    };
    let resolved = environment.resolver.resolve(name)?;
    let (word_image, word) = resolved.parts();
    // A frame that will be refused is not an entry, so it is not charged
    // as one.
    if nested {
        ensure_call_depth(machine)?;
    }
    reserve(&mut machine.cost.steps, 1)?;
    machine.cost.total = machine.cost.total.saturating_add(1);
    machine.cost.word_entries += 1;
    let name = shared_name(machine, &word.name);
    machine.cost.steps.push(CostStep {
        cost: 1,
        kernel_cost: 0,
        word: name,
        pc: 0,
        image_version: word_image.image_version,
        primitive: None,
    });
    Ok(resolved)
}

fn step_call_word(
    instruction: &Instruction,
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
) -> Result<(), VmError> {
    let resolved = enter_word(instruction, environment, machine, true)?;
    let (word_image, word) = resolved.parts();
    run_code(
        &word.code,
        &mut [],
        &mut [],
        word_image,
        environment,
        machine,
        &word.name,
    )
}

fn step_prim(
    instruction: &Instruction,
    image: &Image,
    environment: &ExecutionEnvironment<'_>,
    machine: &mut Machine,
) -> Result<(), VmError> {
    let Some(Operand::Primitive(key)) = instruction.operand.as_ref() else {
        return Err(VmError::InvalidPrimitiveTag);
    };
    run_primitive(key, &image.types, environment.registry, machine)
}
