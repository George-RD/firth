// The `firth.observation.v1` response of the `firth.vm-run.v2` adapter:
// values, traces, frames and the verification label, rendered from the
// execution report. Request decoding lives in `adapter.rs`.

/// The portable form of a text's bytes (`adapter_text`): a JSON string when
/// they are valid UTF-8, and `{"bytes": [...]}` otherwise.
fn text_json(bytes: &[u8]) -> Json {
    match core::str::from_utf8(bytes) {
        Ok(text) => Json::Str(String::from(text)),
        Err(_) => Json::Object(vec![(
            String::from("bytes"),
            Json::Array(
                bytes
                    .iter()
                    .map(|byte| Json::Int(i64::from(*byte)))
                    .collect(),
            ),
        )]),
    }
}

/// The most bytes one response has, unless the caller gives another limit
/// (`AdapterLimits`). A value that a program made can hold one
/// part so many times that writing it out would take more than any memory, and
/// a trace shows the stack before every step.
pub const MAX_RESPONSE_BYTES: usize = 64 << 20;

/// What a response is rendered with.
struct Rendering<'a> {
    registry: &'a PrimitiveRegistry,
    types: &'a Declarations,
    /// The bytes of the response's limit that are left, or `None` once they did
    /// not suffice, and the response is an error. Each part takes no more than
    /// it is written with, before it is built, and `vm_run` counts the whole
    /// response in the end: this keeps what is built within a few times that.
    left: core::cell::Cell<Option<usize>>,
}

impl<'a> Rendering<'a> {
    fn new(
        registry: &'a PrimitiveRegistry,
        types: &'a Declarations,
        max_response_bytes: usize,
    ) -> Self {
        Self {
            registry,
            types,
            left: core::cell::Cell::new(Some(max_response_bytes)),
        }
    }

    /// Takes `bytes` from what is left, and says whether they sufficed.
    fn take(&self, bytes: usize) -> bool {
        let left = self.left.get().and_then(|left| left.checked_sub(bytes));
        self.left.set(left);
        left.is_some()
    }

    /// A data value where its type is known from the outside: a number, a
    /// boolean, `null` for the unit, `text_json`, an array for a sequence and
    /// an object for a node (`adapter_node`).
    fn data(&self, value: &Value) -> Json {
        let Some(left) = self.left.get() else {
            return Json::Null;
        };
        let mut out = String::new();
        let complete = write_data(&mut out, value, self.types, left);
        self.left
            .set(complete.then(|| left.saturating_sub(out.len())));
        Json::Raw(if complete { out } else { String::from("null") })
    }
}

/// Writes a data value as JSON. It stops, and gives `false`, once there are
/// more than `limit` bytes.
fn write_data(out: &mut String, value: &Value, types: &Declarations, limit: usize) -> bool {
    /// A value that is being written: what is inside it and still to come,
    /// the names of a node's fields, and what ends it.
    struct Open<'a> {
        rest: core::slice::Iter<'a, Value>,
        names: Option<core::slice::Iter<'a, (String, DataType)>>,
        first: bool,
        end: &'static str,
    }
    let mut known = KnownTypes::new(types);
    let mut open: Vec<Open<'_>> = Vec::new();
    let mut value = value;
    loop {
        match value.view() {
            View::Int(value) => out.push_str(&value.to_string()),
            View::Bool(value) => out.push_str(if value { "true" } else { "false" }),
            View::Text(bytes) => write_json(out, &text_json(bytes)),
            View::Ints(items) => {
                let items = items.iter().map(|item| Json::Int(*item)).collect();
                write_json(out, &Json::Array(items));
            }
            View::Bools(items) => {
                let items = items.iter().map(|item| Json::Bool(*item)).collect();
                write_json(out, &Json::Array(items));
            }
            View::Items(_, items) => {
                out.push('[');
                open.push(Open {
                    rest: items.iter(),
                    names: None,
                    first: true,
                    end: "]",
                });
            }
            View::Node(name, case, fields) => {
                let cases = known.cases(name).unwrap_or_default();
                // A node on a stack is of a declared case, so there is one.
                if let Some(own) = cases.get(case as usize) {
                    out.push('{');
                    if cases.len() > 1 {
                        write_json_string(out, &own.name);
                        out.push_str(":{");
                    }
                    open.push(Open {
                        rest: fields.iter(),
                        names: Some(own.fields.iter()),
                        first: true,
                        end: if cases.len() > 1 { "}}" } else { "}" },
                    });
                } else {
                    out.push_str("null");
                }
            }
            View::Unit | View::Other => out.push_str("null"),
        }
        if out.len() > limit {
            return false;
        }
        value = loop {
            let Some(top) = open.last_mut() else {
                return true;
            };
            let Some(next) = top.rest.next() else {
                out.push_str(top.end);
                open.pop();
                continue;
            };
            if !core::mem::take(&mut top.first) {
                out.push(',');
            }
            if let Some((name, _)) = top.names.as_mut().and_then(Iterator::next) {
                write_json_string(out, name);
                out.push(':');
            }
            break next;
        };
    }
}

/// A data value with its type, as the portable literal both hosts report
/// (`adapter_literal` reads it back).
fn literal_json(kind: &str, value: &Value, rendering: &Rendering<'_>) -> Json {
    let named = match value {
        Value::Seq(SeqValue::Items { element, .. }) => match innermost(element) {
            DataType::Named(name) => name.len(),
            _ => 0,
        },
        Value::Node(node) => node.name().len(),
        _ => 0,
    };
    if !rendering.take(named) {
        return Json::Null;
    }
    let mut members = vec![(String::from("type"), Json::Str(String::from(kind)))];
    match value {
        Value::Seq(SeqValue::Items { element, .. }) => {
            members.push((String::from("element"), Json::Str(element.to_string())));
        }
        Value::Node(node) => {
            members.push((String::from("name"), Json::Str(String::from(node.name()))));
        }
        _ => {}
    }
    if !matches!(value, Value::Unit) {
        members.push((String::from("value"), rendering.data(value)));
    }
    Json::Object(vec![
        (String::from("kind"), Json::Str(String::from("literal"))),
        (String::from("literal"), Json::Object(members)),
    ])
}

/// What a value is written with at least, besides its literal, code and
/// captures: `{"kind":"int"}`, and two digits for each byte.
fn least_bytes(value: &Value) -> usize {
    match value {
        Value::Bytes(bytes) | Value::PrimitiveValue { bytes, .. } => {
            bytes.len().saturating_mul(2).saturating_add(14)
        }
        _ => 14,
    }
}

/// The names in an instruction, each written with it.
fn name_bytes(instruction: &Instruction) -> usize {
    match instruction.operand.as_ref() {
        Some(Operand::Word(name)) => name.len(),
        Some(Operand::Primitive(PrimKey::Node(_, name, _) | PrimKey::CaseOf(name))) => name.len(),
        Some(Operand::Primitive(PrimKey::Eq(data_type) | PrimKey::Seq(_, data_type))) => {
            match innermost(data_type) {
                DataType::Named(name) => name.len(),
                _ => 0,
            }
        }
        _ => 0,
    }
}

impl TraceEvent {
    /// A lower bound on what the event is written with, which counts everything
    /// it copies whose number or length has no bound of its own: the names, the
    /// bytes of texts, the items of packed sequences, the code of quotations,
    /// and the captures of quotations and of frames. It leaves out the slots of
    /// the stack, which are at most the 4096 a run can start with and two more
    /// for each step before the event, the frames (`MAX_CALL_DEPTH`) and the one
    /// value a frame can set aside; the contents of all these are counted. What
    /// is inside a node or an unpacked sequence is shared, as are the names of
    /// their types. The machine stops recording once a trace counts more than a
    /// response may hold, and `respond` refuses that trace by the same count.
    fn copied_bytes(&self) -> usize {
        fn live<'a>(values: &'a [Value], consumed: &'a [bool]) -> impl Iterator<Item = &'a Value> {
            let gone = |index: usize| consumed.get(index).copied().unwrap_or(false);
            let values = values.iter().enumerate();
            values.filter_map(move |(index, value)| (!gone(index)).then_some(value))
        }
        // `{"kind":"int"}` or more for each capture, consumed or not.
        let slots = |captures: &[Value]| captures.len().saturating_mul(14);
        let mut total = self.word.len();
        let mut values: Vec<&Value> = self.stack.iter().collect();
        for frame in &self.frames {
            total = total
                .saturating_add(frame.word.len())
                .saturating_add(slots(&frame.capture_values));
            values.extend(&frame.saved);
            values.extend(live(&frame.capture_values, &frame.captures));
        }
        let mut quotations: Vec<&Quotation> = Vec::new();
        loop {
            while let Some(value) = values.pop() {
                let copied = match value {
                    Value::Text(bytes) => bytes.len(),
                    // A digit and a comma, and `true` and a comma.
                    Value::Seq(SeqValue::Ints(items)) => items.len().saturating_mul(2),
                    Value::Seq(SeqValue::Bools(items)) => items.len().saturating_mul(5),
                    Value::Bytes(bytes) | Value::PrimitiveValue { bytes, .. } => {
                        bytes.len().saturating_mul(2)
                    }
                    Value::Quotation(quotation) => {
                        quotations.push(quotation);
                        0
                    }
                    _ => 0,
                };
                total = total.saturating_add(copied);
            }
            let Some(quotation) = quotations.pop() else {
                return total;
            };
            total = total.saturating_add(slots(&quotation.captures));
            values.extend(live(&quotation.captures, &quotation.consumed));
            for instruction in &quotation.code {
                // `{"op":"if"}`.
                total = total
                    .saturating_add(name_bytes(instruction))
                    .saturating_add(11);
                match instruction.operand.as_ref() {
                    Some(Operand::Literal(value)) => values.push(value),
                    Some(Operand::Quote(quotation)) => quotations.push(quotation),
                    _ => {}
                }
            }
        }
    }
}

/// `literal_json` of a unit, a text, a sequence or a node, which an operand and a
/// stack value show alike.
fn boxed_literal_json(value: &Value, rendering: &Rendering<'_>) -> Option<Json> {
    let kind = match value {
        Value::Unit => "unit",
        Value::Text(_) => "text",
        Value::Seq(SeqValue::Ints(_)) => "seq-int",
        Value::Seq(SeqValue::Bools(_)) => "seq-bool",
        Value::Seq(SeqValue::Items { .. }) => "seq",
        Value::Node(_) => "node",
        _ => return None,
    };
    Some(literal_json(kind, value, rendering))
}

fn value_json(value: &Value, rendering: &Rendering<'_>) -> Json {
    if !rendering.take(least_bytes(value)) {
        return Json::Null;
    }
    if let Some(literal) = boxed_literal_json(value, rendering) {
        return literal;
    }
    match value {
        Value::Int(_) => literal_json("int", value, rendering),
        Value::Bool(_) => literal_json("bool", value, rendering),
        Value::Bytes(bytes) => Json::Object(vec![
            (String::from("kind"), Json::Str(String::from("bytes"))),
            (String::from("value"), Json::Str(render_hex(bytes))),
        ]),
        // A quotation reports its usage, its canonical body digest, and its
        // complete body and capture state in the request grammar, so the
        // object minus `usage` and `body_digest` round-trips through
        // `adapter_operand_value`. A consumed slot and an administrative
        // `World` capture have no request spelling and are labelled as such.
        Value::Quotation(quotation) => Json::Object(vec![
            (String::from("kind"), Json::Str(String::from("quotation"))),
            (
                String::from("usage"),
                Json::Str(String::from(
                    if quotation.usage(rendering.registry) == Usage::Many {
                        "many"
                    } else {
                        "linear"
                    },
                )),
            ),
            (
                String::from("body_digest"),
                Json::Str(render_hex(&sha256(&canonical_code(&quotation.code)))),
            ),
            (String::from("code"), code_json(&quotation.code, rendering)),
            (
                String::from("captures"),
                capture_slots_json(&quotation.captures, &quotation.consumed, rendering),
            ),
            (String::from("consumed"), consumed_json(&quotation.consumed)),
        ]),
        Value::PrimitiveValue { tag, bytes } => Json::Object(vec![
            (String::from("kind"), Json::Str(String::from("primitive"))),
            (String::from("tag"), Json::Int(*tag as i64)),
            (String::from("value"), Json::Str(render_hex(bytes))),
        ]),
        Value::World | Value::Unit | Value::Text(_) | Value::Seq(_) | Value::Node(_) => {
            Json::Object(vec![(
                String::from("kind"),
                Json::Str(String::from("world")),
            )])
        }
    }
}

/// One value in the request operand grammar (`adapter_operand_value`), so a
/// reported quotation body can be fed back to the adapter unchanged.
fn operand_value_json(value: &Value, rendering: &Rendering<'_>) -> Json {
    if !rendering.take(least_bytes(value)) {
        return Json::Null;
    }
    if let Some(literal) = boxed_literal_json(value, rendering) {
        return literal;
    }
    match value {
        Value::Int(number) => Json::Object(vec![
            (String::from("kind"), Json::Str(String::from("int"))),
            (String::from("value"), Json::Int(*number)),
        ]),
        Value::Bool(flag) => Json::Object(vec![
            (String::from("kind"), Json::Str(String::from("bool"))),
            (String::from("value"), Json::Bool(*flag)),
        ]),
        Value::Bytes(bytes) => Json::Object(vec![
            (String::from("kind"), Json::Str(String::from("bytes"))),
            (String::from("value"), Json::Str(render_hex(bytes))),
        ]),
        Value::Quotation(quotation) => quotation_json(quotation, rendering),
        Value::PrimitiveValue { tag, bytes } => Json::Object(vec![
            (String::from("kind"), Json::Str(String::from("primitive"))),
            (String::from("tag"), Json::Int(*tag as i64)),
            (String::from("bytes"), Json::Str(render_hex(bytes))),
        ]),
        // Only a trap can retain a captured `World`; it has no request form.
        Value::World | Value::Unit | Value::Text(_) | Value::Seq(_) | Value::Node(_) => {
            Json::Object(vec![(
                String::from("kind"),
                Json::Str(String::from("world")),
            )])
        }
    }
}

/// A quotation in the request grammar, written out at once, since it can be too
/// deep to build. The caller has taken `least_bytes` for it from `rendering`.
fn quotation_json(quotation: &Quotation, rendering: &Rendering<'_>) -> Json {
    /// A quotation that is being written: how many of its instructions and
    /// captures have been, and what ends it.
    struct Open<'a> {
        quotation: &'a Quotation,
        written: usize,
        end: &'static str,
    }
    const START: &str = r#"{"kind":"quotation","code":["#;
    let mut out = String::from(START);
    let mut open = vec![Open {
        quotation,
        written: 0,
        end: "}",
    }];
    while let Some(top) = open.last_mut() {
        let quotation = top.quotation;
        let code = quotation.code.len();
        let index = top.written;
        top.written += 1;
        if index == code {
            out.push_str(r#"],"captures":["#);
        } else if index != 0 && index < code + quotation.captures.len() {
            out.push(',');
        }
        let inside = if let Some(instruction) = quotation.code.get(index) {
            if let (Op::PushQuote, Some(Operand::Quote(inside))) =
                (instruction.op, instruction.operand.as_ref())
            {
                // `{"op":"if"}`, and `least_bytes` of the quotation.
                if !rendering.take(11 + 14) {
                    return Json::Null;
                }
                out.push_str(r#"{"op":"push-quote","quotation":"#);
                Some((inside, "}}"))
            } else {
                write_json(&mut out, &instruction_json(instruction, rendering));
                None
            }
        } else if let Some(value) = quotation.captures.get(index - code) {
            if quotation.consumed.get(index - code) == Some(&true) {
                out.push_str(r#"{"kind":"consumed"}"#);
                None
            } else if let Value::Quotation(inside) = value {
                if !rendering.take(least_bytes(value)) {
                    return Json::Null;
                }
                Some((&**inside, "}"))
            } else {
                write_json(&mut out, &operand_value_json(value, rendering));
                None
            }
        } else {
            out.push_str(r#"],"consumed":"#);
            write_json(&mut out, &consumed_json(&quotation.consumed));
            out.push_str(top.end);
            open.pop();
            None
        };
        if rendering.left.get().is_none() {
            return Json::Null;
        }
        if let Some((quotation, end)) = inside {
            out.push_str(START);
            open.push(Open {
                quotation,
                written: 0,
                end,
            });
        }
    }
    Json::Raw(out)
}

/// Capture slots in the request grammar, with a consumed slot labelled
/// `{"kind":"consumed"}` since its value has been moved out.
fn capture_slots_json(captures: &[Value], consumed: &[bool], rendering: &Rendering<'_>) -> Json {
    Json::Array(
        captures
            .iter()
            .enumerate()
            .map(|(index, value)| {
                if consumed.get(index).copied().unwrap_or(false) {
                    Json::Object(vec![(
                        String::from("kind"),
                        Json::Str(String::from("consumed")),
                    )])
                } else {
                    operand_value_json(value, rendering)
                }
            })
            .collect(),
    )
}

fn consumed_json(consumed: &[bool]) -> Json {
    Json::Array(consumed.iter().map(|flag| Json::Bool(*flag)).collect())
}

/// One instruction in the request grammar (`adapter_instruction`).
fn instruction_json(instruction: &Instruction, rendering: &Rendering<'_>) -> Json {
    let op = |name: &str| (String::from("op"), Json::Str(String::from(name)));
    let named = name_bytes(instruction);
    // `{"op":"if"}`.
    if !rendering.take(named.saturating_add(11)) {
        return Json::Null;
    }
    match (instruction.op, instruction.operand.as_ref()) {
        (Op::PushLiteral, Some(Operand::Literal(value))) => Json::Object(vec![
            op("push-literal"),
            (
                String::from("literal"),
                operand_value_json(value, rendering),
            ),
        ]),
        (Op::PushQuote, Some(Operand::Quote(quotation))) => Json::Object(vec![
            op("push-quote"),
            (
                String::from("quotation"),
                // `least_bytes` of a quotation.
                if rendering.take(14) {
                    quotation_json(quotation, rendering)
                } else {
                    Json::Null
                },
            ),
        ]),
        (Op::PushCapture, Some(Operand::Capture(index))) => Json::Object(vec![
            op("push-capture"),
            (String::from("index"), Json::Int(*index as i64)),
        ]),
        (Op::CallWord, Some(Operand::Word(name))) => Json::Object(vec![
            op("call-word"),
            (String::from("name"), Json::Str(name.clone())),
        ]),
        (Op::Prim, Some(Operand::Primitive(key))) => Json::Object(vec![
            op("prim"),
            (String::from("primitive"), Json::Str(key.to_string())),
        ]),
        (Op::Pick, Some(Operand::Depth(depth))) => Json::Object(vec![
            op("pick"),
            (String::from("depth"), Json::Int(*depth as i64)),
        ]),
        (Op::Roll, Some(Operand::Depth(depth))) => Json::Object(vec![
            op("roll"),
            (String::from("depth"), Json::Int(*depth as i64)),
        ]),
        (Op::Dup, _) => Json::Object(vec![op("dup")]),
        (Op::Drop, _) => Json::Object(vec![op("drop")]),
        (Op::Swap, _) => Json::Object(vec![op("swap")]),
        (Op::Call, _) => Json::Object(vec![op("call")]),
        (Op::Dip, _) => Json::Object(vec![op("dip")]),
        (Op::Compose, _) => Json::Object(vec![op("compose")]),
        (Op::Quote, _) => Json::Object(vec![op("quote")]),
        (Op::If, _) => Json::Object(vec![op("if")]),
        // A decoded image never pairs these opcodes with another operand; the
        // opcode is still reported rather than silently dropped.
        (Op::PushLiteral, _) => Json::Object(vec![op("push-literal")]),
        (Op::PushQuote, _) => Json::Object(vec![op("push-quote")]),
        (Op::PushCapture, _) => Json::Object(vec![op("push-capture")]),
        (Op::CallWord, _) => Json::Object(vec![op("call-word")]),
        (Op::Prim, _) => Json::Object(vec![op("prim")]),
        (Op::Pick, _) => Json::Object(vec![op("pick")]),
        (Op::Roll, _) => Json::Object(vec![op("roll")]),
    }
}

fn code_json(code: &[Instruction], rendering: &Rendering<'_>) -> Json {
    Json::Array(
        code.iter()
            .map(|instruction| instruction_json(instruction, rendering))
            .collect(),
    )
}

fn stack_json(stack: &[Value], rendering: &Rendering<'_>) -> Json {
    Json::Array(
        stack
            .iter()
            .map(|value| value_json(value, rendering))
            .collect(),
    )
}

/// Frame capture slots in the observation grammar, with a consumed slot
/// labelled `{"kind":"consumed"}`.
fn frame_slots_json(values: &[Value], consumed: &[bool], rendering: &Rendering<'_>) -> Json {
    Json::Array(
        values
            .iter()
            .enumerate()
            .map(|(index, value)| {
                if consumed.get(index).copied().unwrap_or(false) {
                    Json::Object(vec![(
                        String::from("kind"),
                        Json::Str(String::from("consumed")),
                    )])
                } else {
                    value_json(value, rendering)
                }
            })
            .collect(),
    )
}

/// One administrative frame with every field `target-spec.md` §4 requires of
/// a residual configuration.
fn frame_json(frame: &FrameTrace, rendering: &Rendering<'_>) -> Json {
    // The names of the members and the digest are more than this.
    if !rendering.take(frame.word.len().saturating_add(100)) {
        return Json::Null;
    }
    Json::Object(vec![
        (String::from("word"), Json::Str(frame.word.clone())),
        (String::from("pc"), Json::Int(frame.pc as i64)),
        (
            String::from("code_digest"),
            Json::Str(render_hex(&frame.code_digest)),
        ),
        (
            String::from("continuation"),
            Json::Str(String::from(frame.continuation.canonical())),
        ),
        (String::from("saved"), stack_json(&frame.saved, rendering)),
        (
            String::from("captures"),
            frame_slots_json(&frame.capture_values, &frame.captures, rendering),
        ),
        (String::from("consumed"), consumed_json(&frame.captures)),
    ])
}

fn frames_json(frames: &[FrameTrace], rendering: &Rendering<'_>) -> Json {
    Json::Array(
        frames
            .iter()
            .map(|frame| frame_json(frame, rendering))
            .collect(),
    )
}

/// Every trace event with its own charges, never a running total, plus the
/// frames in flight before the instruction ran.
fn trace_json(trace: &[TraceEvent], rendering: &Rendering<'_>) -> Json {
    Json::Array(
        trace
            .iter()
            .enumerate()
            .map(|(index, event)| {
                // The names of the members alone are more than this.
                if !rendering.take(event.word.len().saturating_add(80)) {
                    return Json::Null;
                }
                Json::Object(vec![
                    (String::from("index"), Json::Int(index as i64)),
                    (String::from("word"), Json::Str(event.word.clone())),
                    (String::from("pc"), Json::Int(event.pc as i64)),
                    (String::from("stack"), stack_json(&event.stack, rendering)),
                    (String::from("cost"), Json::Int(event.cost as i64)),
                    (
                        String::from("kernel_cost"),
                        Json::Int(event.kernel_cost as i64),
                    ),
                    (
                        String::from("image_version"),
                        Json::Int(event.image_version as i64),
                    ),
                    (
                        String::from("frames"),
                        frames_json(&event.frames, rendering),
                    ),
                ])
            })
            .collect(),
    )
}

/// The `firth.vm-verification.v1` member: what this VM checked, stated in the
/// compiler's admission vocabulary so a consumer cannot mistake a structural
/// digest recheck for authenticated evidence.
fn verification_json() -> Json {
    Json::Object(vec![
        (
            String::from("schema"),
            Json::Str(String::from("firth.vm-verification.v1")),
        ),
        (
            String::from("admission"),
            Json::Str(String::from(VM_ADMISSION.admission)),
        ),
        (
            String::from("image_evidence"),
            Json::Str(String::from(VM_ADMISSION.image_evidence)),
        ),
        (
            String::from("refinements"),
            Json::Str(String::from(VM_ADMISSION.refinements)),
        ),
        (
            String::from("patch_admission"),
            Json::Str(String::from(VM_ADMISSION.patch_admission)),
        ),
    ])
}

/// The cost report.
///
/// `total` is this target's `kappa_vm` charge. `kernel` is the same total
/// projected from recorded per-step kernel charges. Administrative word entry
/// and capture restoration do not contribute to the implemented reference
/// model. Target charges and the existing VM fuel accounting are unchanged.
/// `steps` counts every charged instruction, including those past
/// `MAX_TRACE_EVENTS` that have no trace event.
fn cost_json(steps: u64, cost: &CostReport) -> Json {
    Json::Object(vec![
        (String::from("steps"), Json::Int(steps as i64)),
        (String::from("total"), Json::Int(cost.total as i64)),
        (
            String::from("kernel"),
            Json::Int(cost.kernel_total() as i64),
        ),
    ])
}

/// The `world_observation` member, in the reference runner's form: the state
/// of every world the run left, which is none for a run without a world and
/// the host's one otherwise.
fn world_observation_json(world: Option<&WorldState>) -> Json {
    Json::Object(vec![(
        String::from("states"),
        Json::Array(world.map(world_state_json).into_iter().collect()),
    )])
}

/// The `firth.observation.v1` members in their pinned order, followed by the
/// VM-only extensions `frames`, `trap_subcode` and `verification` that the
/// manifest declares for this adapter. An answer without a trace has the number
/// `live_frames` in place of `frames`.
#[allow(clippy::too_many_arguments)]
fn observation_json(
    request_id: &str,
    status: &str,
    stack: Json,
    trace: Json,
    cost: Json,
    trap: Json,
    world: Json,
    frames: (&str, Json),
    trap_subcode: Json,
) -> Json {
    Json::Object(vec![
        (
            String::from("request_id"),
            Json::Str(String::from(request_id)),
        ),
        (String::from("status"), Json::Str(String::from(status))),
        (String::from("stack"), stack),
        (String::from("trace"), trace),
        (String::from("cost"), cost),
        (String::from("trap"), trap),
        (String::from("world_observation"), world),
        (String::from(frames.0), frames.1),
        (String::from("trap_subcode"), trap_subcode),
        (String::from("verification"), verification_json()),
    ])
}

/// The response to a production request (`target-spec.md`, "Production
/// executor"): no trace and no frames. `status` is `success`, `trap` (with
/// the conformance executor's trap code and subcode, and the faulting
/// instruction's `location`, where the executor knows it, and kernel charge) or `limit` (with
/// the limit reached); `cost` carries the same `steps`, `total` and `kernel`
/// counters as a conformance observation, and `verification` the same
/// admission label.
fn production_json(
    request_id: &str,
    report: &ProductionReport,
    world: Option<&WorldState>,
    rendering: &Rendering<'_>,
) -> Json {
    let fault_cost = match &report.status {
        ProductionStatus::Trap { .. } => Json::Int(report.fault_kernel as i64),
        _ => Json::Null,
    };
    let (status, trap, subcode, limit, location) = match &report.status {
        ProductionStatus::Complete => ("success", Json::Null, Json::Null, Json::Null, Json::Null),
        ProductionStatus::Trap { error, location } => (
            "trap",
            Json::Str(String::from(error.stable_code())),
            Json::Str(String::from(error.stable_subcode())),
            Json::Null,
            location.as_ref().map_or(Json::Null, |location| {
                Json::Object(vec![
                    (String::from("word"), Json::Str(location.word.clone())),
                    (String::from("pc"), Json::Int(location.pc as i64)),
                    (
                        String::from("image_version"),
                        Json::Int(location.image_version as i64),
                    ),
                ])
            }),
        ),
        ProductionStatus::Limit(limit) => (
            "limit",
            Json::Null,
            Json::Null,
            Json::Str(String::from(limit.canonical())),
            Json::Null,
        ),
    };
    Json::Object(vec![
        (
            String::from("request_id"),
            Json::Str(String::from(request_id)),
        ),
        (
            String::from("executor"),
            Json::Str(String::from("production")),
        ),
        (String::from("status"), Json::Str(String::from(status))),
        (String::from("stack"), stack_json(&report.stack, rendering)),
        (
            String::from("cost"),
            Json::Object(vec![
                (String::from("steps"), Json::Int(report.cost.steps as i64)),
                (String::from("total"), Json::Int(report.cost.total as i64)),
                (String::from("kernel"), Json::Int(report.cost.kernel as i64)),
            ]),
        ),
        (String::from("trap"), trap),
        (String::from("trap_subcode"), subcode),
        (String::from("location"), location),
        (String::from("fault_kernel_cost"), fault_cost),
        (String::from("limit"), limit),
        (
            String::from("world_observation"),
            world_observation_json(world),
        ),
        (String::from("verification"), verification_json()),
    ])
}

/// Runs one decoded request and renders its `firth.observation.v1` response,
/// or, for a production request, the production response. `vm_run` refuses one
/// of more than `MAX_RESPONSE_BYTES`; one that is larger by far is refused
/// here, before it is built.
pub fn run_vm_request(
    request: &VmRunRequest,
    registry: &PrimitiveRegistry,
) -> Result<Json, AdapterError> {
    run_vm_request_within(request, registry, MAX_RESPONSE_BYTES)
}

fn run_vm_request_within(
    request: &VmRunRequest,
    registry: &PrimitiveRegistry,
    max_response_bytes: usize,
) -> Result<Json, AdapterError> {
    let rendering = Rendering::new(registry, &request.image.types, max_response_bytes);
    let response = respond(request, &rendering);
    if rendering.left.get().is_none() {
        return Err(too_large(max_response_bytes));
    }
    Ok(response)
}

fn too_large(max_response_bytes: usize) -> AdapterError {
    AdapterError::new(
        "output-too-large",
        &alloc::format!("the response is larger than {max_response_bytes} bytes"),
    )
}

fn respond(request: &VmRunRequest, rendering: &Rendering<'_>) -> Json {
    let registry = rendering.registry;
    let mut host = request.world.clone().map(ScriptedHost::new);
    if let Some(limits) = request.production {
        let report = match &mut host {
            Some(host) => {
                execute_production_world(&request.image, &request.entry, registry, limits, host)
            }
            None => execute_production(
                &request.image,
                &request.entry,
                request.initial_stack.clone(),
                registry,
                limits,
            ),
        };
        let world = host.map(ScriptedHost::into_state);
        return production_json(&request.request_id, &report, world.as_ref(), rendering);
    }
    let outcome = match &mut host {
        // Without a trace nothing is copied for it either, so the size of the
        // values on the stack does not limit how many steps can be answered.
        host if !request.traced => {
            let (stack, host) = match host {
                Some(host) => (vec![Value::World], Some(host as &mut dyn Host)),
                None => (request.initial_stack.clone(), None),
            };
            conformance_diagnostic_entry(
                &request.image,
                &request.entry,
                stack,
                request.fuel,
                registry,
                None,
                host,
                0,
            )
        }
        Some(host) => execute_world(&request.image, &request.entry, request.fuel, registry, host),
        None => execute_diagnostic_entry(
            &request.image,
            &request.entry,
            request.initial_stack.clone(),
            request.fuel,
            registry,
            None,
        ),
    };
    let trace = match &outcome {
        ExecutionOutcome::Complete(report) => &report.trace,
        ExecutionOutcome::Trap(trap) => &trap.trace,
    };
    let traced = trace.iter().map(TraceEvent::copied_bytes);
    if traced.fold(0, usize::saturating_add) > MAX_RESPONSE_BYTES {
        rendering.left.set(None);
        return Json::Null;
    }
    let trace = |events: &[TraceEvent]| {
        if request.traced {
            trace_json(events, rendering)
        } else {
            Json::Null
        }
    };
    // Without a trace only how many frames there are, whose values can be many
    // times the program's.
    let frames = |frames: &[FrameTrace]| {
        if request.traced {
            ("frames", frames_json(frames, rendering))
        } else {
            ("live_frames", Json::Int(frames.len() as i64))
        }
    };
    let world = world_observation_json(host.map(ScriptedHost::into_state).as_ref());
    match outcome {
        ExecutionOutcome::Complete(report) => observation_json(
            &request.request_id,
            "success",
            stack_json(&report.stack, rendering),
            trace(&report.trace),
            cost_json(report.cost.instructions, &report.cost),
            Json::Null,
            world,
            frames(&report.frames),
            Json::Null,
        ),
        ExecutionOutcome::Trap(trap) => observation_json(
            &request.request_id,
            "trap",
            // Where the run got to when its budget ended decides nothing, and it
            // can hold a copy of a text for every frame.
            if !request.traced
                && matches!(
                    trap.error,
                    VmError::FuelExhausted | VmError::CallDepthExceeded
                )
            {
                Json::Null
            } else {
                stack_json(&trap.stack, rendering)
            },
            trace(&trap.trace),
            cost_json(trap.cost.instructions, &trap.cost),
            Json::Str(String::from(trap.code)),
            world,
            frames(&trap.frames),
            Json::Str(String::from(trap.error.stable_subcode())),
        ),
    }
}

/// The whole `firth.vm-run.v2` adapter: request bytes in, response bytes out.
pub fn vm_run(input: &str) -> Result<String, AdapterError> {
    vm_run_within(input, AdapterLimits::default())
}

/// The most bytes the adapter reads and answers with. The caller sets them
/// (`firth-vm vm-run --max-request <n> --max-response <n>`), since only it knows
/// what it asks for and what the machine can hold. A trace keeps
/// `MAX_RESPONSE_BYTES`, whatever the caller gives.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AdapterLimits {
    pub max_request_bytes: usize,
    pub max_response_bytes: usize,
}

impl Default for AdapterLimits {
    fn default() -> Self {
        Self {
            max_request_bytes: MAX_INPUT_BYTES,
            max_response_bytes: MAX_RESPONSE_BYTES,
        }
    }
}

fn vm_run_within(input: &str, limits: AdapterLimits) -> Result<String, AdapterError> {
    let request = decode_vm_run_request_within(input, limits.max_request_bytes)?;
    let response = render_json(&run_vm_request_within(
        &request,
        &default_registry(),
        limits.max_response_bytes,
    )?);
    if response.len() > limits.max_response_bytes {
        return Err(too_large(limits.max_response_bytes));
    }
    Ok(response)
}

/// The adapter on raw bytes: an input over `MAX_INPUT_BYTES` is refused as
/// `input-too-large` before UTF-8 decoding, so a multibyte character cut by the
/// caller's read bound is classified as oversize rather than as unreadable, and
/// bytes that are not UTF-8 are not a JSON document.
pub fn vm_run_bytes(input: &[u8]) -> Result<String, AdapterError> {
    vm_run_bytes_within(input, AdapterLimits::default())
}

/// `vm_run_bytes` with the caller's limits.
pub fn vm_run_bytes_within(input: &[u8], limits: AdapterLimits) -> Result<String, AdapterError> {
    if input.len() > limits.max_request_bytes {
        return Err(AdapterError::new(
            JsonError::TooLarge.stable_code(),
            "the request exceeds the input bound",
        ));
    }
    let input = core::str::from_utf8(input).map_err(|_| {
        AdapterError::new(
            JsonError::Malformed.stable_code(),
            "the request is not an accepted JSON document",
        )
    })?;
    vm_run_within(input, limits)
}

/// Renders a refusal as the same `{"status":"error","error":...}` shape the
/// reference-run adapter uses, with the stable code alongside it.
pub fn render_adapter_error(error: &AdapterError) -> String {
    render_json(&Json::Object(vec![
        (String::from("status"), Json::Str(String::from("error"))),
        (String::from("code"), Json::Str(error.code.clone())),
        (String::from("error"), Json::Str(error.message.clone())),
    ]))
}
