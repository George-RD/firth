// Decoding one `firth.vm-execution.v1` request: the portable initial-stack
// values, the request envelope and its bounds, and the seal-encode-decode
// round trip that hands every structural rule to the trusted decoder.

/// The bytes of a portable text: a JSON string stands for its UTF-8 bytes,
/// and `{"bytes": [...]}` lists any bytes; it is the only form for bytes that
/// are not valid UTF-8.
/// Both hosts read and write this form, so any text round-trips. The JSON
/// reader has already refused a lone surrogate escape, which names no
/// character and so no bytes.
fn adapter_text(value: &Json, context: &str) -> Result<Vec<u8>, AdapterError> {
    match value {
        Json::Str(text) => Ok(text.as_bytes().to_vec()),
        Json::Object(_) => {
            object(value, context, &["bytes"])?;
            let Json::Array(items) = member(value, context, "bytes")? else {
                return Err(AdapterError::field(
                    "invalid-request",
                    context,
                    "expected array",
                ));
            };
            items
                .iter()
                .map(|item| {
                    u8::try_from(integer(item, context)?).map_err(|_| {
                        AdapterError::field(
                            "invalid-request",
                            context,
                            "expected a byte from 0 to 255",
                        )
                    })
                })
                .collect()
        }
        _ => Err(AdapterError::field(
            "invalid-request",
            context,
            "expected a string or {\"bytes\": [...]}",
        )),
    }
}

/// A value the reference adapter can also carry, so the same `initial_stack`
/// may be sent to both hosts.
///
/// The frozen kernel's `unit` literal has no v0.1 target representation, and a
/// kernel-shaped quotation would have to be lowered first, which is the
/// compiler's job and not this adapter's. Both are refused rather than
/// approximated.
fn adapter_reference_value(value: &Json, context: &str) -> Result<Value, AdapterError> {
    let kind = string(member(value, context, "kind")?, context)?;
    match kind.as_str() {
        "literal" => {
            object(value, context, &["kind", "literal"])?;
            let literal = member(value, context, "literal")?;
            let literal_type = string(member(literal, context, "type")?, context)?;
            match literal_type.as_str() {
                "int" => {
                    object(literal, context, &["type", "value"])?;
                    integer(member(literal, context, "value")?, context).map(Value::Int)
                }
                "bool" => {
                    object(literal, context, &["type", "value"])?;
                    match member(literal, context, "value")? {
                        Json::Bool(flag) => Ok(Value::Bool(*flag)),
                        _ => Err(AdapterError::field(
                            "invalid-request",
                            context,
                            "expected boolean",
                        )),
                    }
                }
                "seq-int" => {
                    object(literal, context, &["type", "value"])?;
                    let Json::Array(items) = member(literal, context, "value")? else {
                        return Err(AdapterError::field(
                            "invalid-request",
                            context,
                            "expected array",
                        ));
                    };
                    let mut bytes = Vec::new();
                    for item in items {
                        let number = integer(item, context)?;
                        bytes.extend_from_slice(&number.to_le_bytes());
                    }
                    Ok(Value::PrimitiveValue {
                        tag: SEQ_INT_TAG,
                        bytes,
                    })
                }
                "seq-bool" => {
                    object(literal, context, &["type", "value"])?;
                    let Json::Array(items) = member(literal, context, "value")? else {
                        return Err(AdapterError::field(
                            "invalid-request",
                            context,
                            "expected array",
                        ));
                    };
                    let mut bytes = Vec::new();
                    for item in items {
                        match item {
                            Json::Bool(flag) => bytes.push(u8::from(*flag)),
                            _ => {
                                return Err(AdapterError::field(
                                    "invalid-request",
                                    context,
                                    "expected boolean",
                                ));
                            }
                        }
                    }
                    Ok(Value::PrimitiveValue {
                        tag: SEQ_BOOL_TAG,
                        bytes,
                    })
                }
                "text" => {
                    object(literal, context, &["type", "value"])?;
                    adapter_text(member(literal, context, "value")?, context).map(|bytes| {
                        Value::PrimitiveValue {
                            tag: TEXT_TAG,
                            bytes,
                        }
                    })
                }
                "unit" => Err(AdapterError::field(
                    "unsupported-value",
                    context,
                    "the unit literal has no v0.1 target representation",
                )),
                _ => Err(AdapterError::field(
                    "invalid-request",
                    context,
                    "unknown literal type",
                )),
            }
        }
        "quotation" => Err(AdapterError::field(
            "unsupported-value",
            context,
            "a kernel quotation must be lowered by the compiler before execution",
        )),
        "world" => Err(AdapterError::field(
            "unsupported-value",
            context,
            "a world is supplied in the request's world member, not on the stack",
        )),
        _ => Err(AdapterError::field(
            "invalid-request",
            context,
            "unknown value kind",
        )),
    }
}

/// One decoded `firth.vm-execution.v1` request.
pub struct VmRunRequest {
    /// Correlator echoed in the response.
    pub request_id: String,
    /// The image the target program was sealed into.
    pub image: Image,
    /// The word the run enters at.
    pub entry: String,
    /// Bottom-to-top initial value stack.
    pub initial_stack: Vec<Value>,
    /// `Some` when the request runs a program over a scripted world: the
    /// entry then starts with the `World` alone on the stack.
    pub world: Option<WorldState>,
    /// The execution budget of the conformance executor. Zero, and unused,
    /// when the request selects the production executor.
    pub fuel: u64,
    /// `Some` when the request selects the production executor
    /// (`"executor": "production"`), with the run's limits.
    pub production: Option<ProductionLimits>,
}

/// Reads the optional `executor` member. Absent, or `"conformance"`, keeps
/// the `firth.vm-execution.v1` request exactly as it was; `"production"`
/// selects the production executor.
fn requested_executor(json: &Json) -> Result<bool, AdapterError> {
    match json.member("executor") {
        None => Ok(false),
        Some(value) => match string(value, "request.executor")?.as_str() {
            "conformance" => Ok(false),
            "production" => Ok(true),
            _ => Err(AdapterError::field(
                "invalid-request",
                "request.executor",
                "unknown executor",
            )),
        },
    }
}

/// Reads the optional `limits` member of a production request: any of
/// `steps`, `frames` and `stack`, each a non-negative integer. An absent
/// member keeps the default (`ProductionLimits::default`: no step limit).
fn production_limits(json: &Json) -> Result<ProductionLimits, AdapterError> {
    let mut limits = ProductionLimits::default();
    let Some(value) = json.member("limits") else {
        return Ok(limits);
    };
    let Json::Object(_) = value else {
        return Err(AdapterError::field(
            "invalid-request",
            "request.limits",
            "expected object",
        ));
    };
    for name in value.member_names() {
        let Some(member) = value.member(name) else {
            continue;
        };
        let number = unsigned(member, "request.limits")?;
        match name {
            "steps" => limits.max_steps = Some(number),
            "frames" => limits.max_frames = usize::try_from(number).unwrap_or(usize::MAX),
            "stack" => limits.max_stack = usize::try_from(number).unwrap_or(usize::MAX),
            _ => {
                return Err(AdapterError::field(
                    "invalid-request",
                    "request.limits",
                    "unknown member",
                ));
            }
        }
    }
    Ok(limits)
}

/// Decodes and seals a `firth.vm-execution.v1` request.
///
/// The word vector is sealed and encoded, then decoded again through the
/// trusted decoder, so every digest, ordering, identifier and word-type rule
/// in the target contract is checked by the same code path a real image takes.
pub fn decode_vm_run_request(input: &str) -> Result<VmRunRequest, AdapterError> {
    let json = parse_json(input).map_err(|error| {
        AdapterError::new(
            error.stable_code(),
            "the request is not an accepted JSON document",
        )
    })?;
    let production = requested_executor(&json)?;
    // Without `executor` the member set is the pinned one. With it, a
    // production request carries `limits` (optional) instead of `fuel`.
    let mut members = vec![
        "request_id",
        "target_program",
        "initial_stack",
        "image",
        "gamma_version",
    ];
    if json.member("executor").is_some() {
        members.push("executor");
    }
    if !production {
        members.push("fuel");
    } else if json.member("limits").is_some() {
        members.push("limits");
    }
    if json.member("world").is_some() {
        members.push("world");
    }
    object(&json, "request", &members)?;
    let request_id = nonempty_string(
        member(&json, "request", "request_id")?,
        "request.request_id",
    )?;
    let gamma_version = string(
        member(&json, "request", "gamma_version")?,
        "request.gamma_version",
    )?;
    if gamma_version != ADAPTER_GAMMA_VERSION {
        return Err(AdapterError::field(
            "unsupported-gamma",
            "request.gamma_version",
            "unsupported gamma version",
        ));
    }
    let (fuel, production) = if production {
        (0, Some(production_limits(&json)?))
    } else {
        let fuel = unsigned(member(&json, "request", "fuel")?, "request.fuel")?;
        if fuel > MAX_FUEL {
            return Err(AdapterError::field(
                "invalid-request",
                "request.fuel",
                "fuel exceeds the adapter budget",
            ));
        }
        (fuel, None)
    };

    let program = member(&json, "request", "target_program")?;
    object(
        program,
        "target_program",
        &["format_version", "entry", "words"],
    )?;
    let format_version = unsigned(
        member(program, "target_program", "format_version")?,
        "target_program.format_version",
    )?;
    if format_version != u64::from(FORMAT_VERSION) {
        return Err(AdapterError::field(
            "unsupported-format",
            "target_program.format_version",
            "unsupported target format version",
        ));
    }
    let entry = nonempty_string(
        member(program, "target_program", "entry")?,
        "target_program.entry",
    )?;
    let mut words = Vec::new();
    for word in array(
        member(program, "target_program", "words")?,
        "target_program.words",
    )? {
        words.push(adapter_word_entry(word, "target_program.words")?);
    }
    if !words.iter().any(|word| word.name == entry) {
        return Err(AdapterError::field(
            "unknown-entry",
            "target_program.entry",
            "the entry word is not in the target program",
        ));
    }

    let image_object = member(&json, "request", "image")?;
    object(image_object, "image", &["image_version", "gamma_version"])?;
    let image_version = unsigned(
        member(image_object, "image", "image_version")?,
        "image.image_version",
    )?;
    let image_gamma = unsigned(
        member(image_object, "image", "gamma_version")?,
        "image.gamma_version",
    )?;
    if image_gamma != GAMMA_VERSION {
        return Err(AdapterError::field(
            "unsupported-gamma",
            "image.gamma_version",
            "unsupported target registry version",
        ));
    }

    let mut initial_stack = Vec::new();
    for value in array(
        member(&json, "request", "initial_stack")?,
        "request.initial_stack",
    )? {
        initial_stack.push(adapter_reference_value(value, "request.initial_stack")?);
    }

    let world = match json.member("world") {
        None => None,
        Some(world) if initial_stack.is_empty() => {
            Some(decode_world_state(world, "request.world")?)
        }
        Some(_) => {
            return Err(AdapterError::field(
                "invalid-request",
                "request.initial_stack",
                "a run over a world starts with the World alone",
            ));
        }
    };

    let sealed = seal_image(image_version, words);
    let image = decode(&encode_image(&sealed)).map_err(|error| {
        AdapterError::field("invalid-image", "target_program", error.stable_code())
    })?;

    Ok(VmRunRequest {
        request_id,
        image,
        entry,
        initial_stack,
        world,
        fuel,
        production,
    })
}
