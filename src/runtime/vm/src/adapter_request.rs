// Decoding one `firth.vm-execution.v1` request: the portable initial-stack
// values, the request envelope and its bounds, and the seal-encode-decode
// round trip that hands every structural rule to the trusted decoder.

/// A data value with its type, in the form both hosts share
/// (`src/agent/Firth/Agent/DataJson.lean`). A sequence of integers or booleans
/// has its own type name, and only that one, so each value has one spelling.
fn adapter_literal(
    literal: &Json,
    types: &Declarations,
    context: &str,
) -> Result<Value, AdapterError> {
    let invalid = |detail| AdapterError::field("invalid-request", context, detail);
    let literal_type = string(member(literal, context, "type")?, context)?;
    let sequence = |element| DataType::Seq(Arc::new(element));
    let data_type = match literal_type.as_str() {
        "unit" => {
            object(literal, context, &["type"])?;
            return Ok(Value::Unit);
        }
        "seq" => {
            object(literal, context, &["type", "element", "value"])?;
            let element = string(member(literal, context, "element")?, context)?;
            match PrimKey::parse(&alloc::format!("eq[{element}]")) {
                Some(PrimKey::Eq(DataType::Int | DataType::Bool)) => {
                    return Err(invalid(
                        "a sequence of Int or Bool has a type name of its own",
                    ));
                }
                Some(PrimKey::Eq(element)) if types.covers(&element) => sequence(element),
                _ => return Err(invalid("unknown element type")),
            }
        }
        "node" => {
            object(literal, context, &["type", "name", "value"])?;
            let name = string(member(literal, context, "name")?, context)?;
            DataType::Named(Arc::from(name))
        }
        "int" => DataType::Int,
        "bool" => DataType::Bool,
        "text" => DataType::Text,
        "seq-int" => sequence(DataType::Int),
        "seq-bool" => sequence(DataType::Bool),
        _ => return Err(invalid("unknown literal type")),
    };
    if !matches!(literal_type.as_str(), "seq" | "node") {
        object(literal, context, &["type", "value"])?;
    }
    adapter_data(
        member(literal, context, "value")?,
        &data_type,
        types,
        context,
    )
}

/// A data value whose type is known from the outside.
fn adapter_data(
    value: &Json,
    data_type: &DataType,
    types: &Declarations,
    context: &str,
) -> Result<Value, AdapterError> {
    let expected = |detail| Err(AdapterError::field("invalid-request", context, detail));
    match data_type {
        DataType::Int => integer(value, context).map(Value::Int),
        DataType::Bool => match value {
            Json::Bool(flag) => Ok(Value::Bool(*flag)),
            _ => expected("expected boolean"),
        },
        DataType::Unit => match value {
            Json::Null => Ok(Value::Unit),
            _ => expected("expected null"),
        },
        DataType::Text => adapter_text(value, context).map(Value::Text),
        DataType::Seq(element) => {
            let Json::Array(items) = value else {
                return expected("expected array");
            };
            Ok(Value::Seq(match &**element {
                DataType::Int => SeqValue::Ints(
                    items
                        .iter()
                        .map(|item| integer(item, context))
                        .collect::<Result<_, _>>()?,
                ),
                DataType::Bool => SeqValue::Bools(
                    items
                        .iter()
                        .map(|item| match item {
                            Json::Bool(flag) => Ok(*flag),
                            _ => Err(AdapterError::field(
                                "invalid-request",
                                context,
                                "expected boolean",
                            )),
                        })
                        .collect::<Result<_, _>>()?,
                ),
                element => SeqValue::Items {
                    element: element.clone(),
                    items: items
                        .iter()
                        .map(|item| adapter_data(item, element, types, context))
                        .collect::<Result<_, _>>()?,
                },
            }))
        }
        DataType::Named(name) => adapter_node(value, name, types, context),
    }
}

/// A value of the declared type `name`: an object with a member for each
/// field, by the field's name, if the type has one case. If it has more, an
/// object with one member, by the name of the case, which is the object of the
/// case's fields.
fn adapter_node(
    value: &Json,
    name: &Arc<str>,
    types: &Declarations,
    context: &str,
) -> Result<Value, AdapterError> {
    let invalid = |detail| AdapterError::field("invalid-request", context, detail);
    let cases = types.cases(name).ok_or_else(|| invalid("unknown type"))?;
    let (index, case, members) = match cases {
        [case] => (0, case, value),
        cases => {
            let one_case = || invalid("expected an object with one case of the type");
            let Json::Object(members) = value else {
                return Err(one_case());
            };
            let [(given, members)] = members.as_slice() else {
                return Err(one_case());
            };
            let index = cases
                .iter()
                .position(|case| case.name == *given)
                .ok_or_else(one_case)?;
            (index, &cases[index], members)
        }
    };
    let Json::Object(given) = members else {
        return Err(invalid("expected an object of the fields of the type"));
    };
    // The JSON reader has refused a repeated member, so as many members as
    // fields, each a field, is every field once.
    let given: alloc::collections::BTreeMap<&str, &Json> = given
        .iter()
        .map(|(name, value)| (name.as_str(), value))
        .collect();
    if given.len() != case.fields.len() {
        return Err(invalid("expected exactly the fields of the type"));
    }
    let fields = case
        .fields
        .iter()
        .map(|(field, data_type)| {
            let value = given
                .get(field.as_str())
                .ok_or_else(|| invalid("expected exactly the fields of the type"))?;
            adapter_data(value, data_type, types, context)
        })
        .collect::<Result<_, _>>()?;
    let case = u32::try_from(index).map_err(|_| invalid("unknown case"))?;
    Ok(Value::Node(Arc::new(Node::new(
        Arc::clone(name),
        case,
        fields,
    ))))
}

/// The declared types of a target program: the member `types`, or none. The
/// reference reads the same form (`DataJson.lean`, `decodeTypes`).
fn adapter_types(program: &Json) -> Result<Declarations, AdapterError> {
    const CONTEXT: &str = "target_program.types";
    let Some(types) = program.member("types") else {
        return Ok(Declarations::default());
    };
    let named = |json, other| -> Result<(String, _), AdapterError> {
        object(json, CONTEXT, &["name", other])?;
        let name = string(member(json, CONTEXT, "name")?, CONTEXT)?;
        Ok((name, member(json, CONTEXT, other)?))
    };
    let types = array(types, CONTEXT)?
        .iter()
        .map(|json| {
            let (name, cases) = named(json, "cases")?;
            let cases = array(cases, CONTEXT)?
                .iter()
                .map(|json| {
                    let (name, fields) = named(json, "fields")?;
                    let fields = array(fields, CONTEXT)?
                        .iter()
                        .map(|json| {
                            let (name, data_type) = named(json, "type")?;
                            let data_type = string(data_type, CONTEXT)?;
                            match PrimKey::parse(&alloc::format!("eq[{data_type}]")) {
                                Some(PrimKey::Eq(data_type)) => Ok((name, data_type)),
                                _ => Err(AdapterError::field(
                                    "invalid-request",
                                    CONTEXT,
                                    "not the spelling of a type",
                                )),
                            }
                        })
                        .collect::<Result<_, _>>()?;
                    Ok(CaseDecl { name, fields })
                })
                .collect::<Result<_, AdapterError>>()?;
            Ok(TypeDecl { name, cases })
        })
        .collect::<Result<Vec<_>, AdapterError>>()?;
    if types.is_empty() {
        return Err(AdapterError::field(
            "invalid-request",
            CONTEXT,
            "a program that declares nothing has no member types",
        ));
    }
    Declarations::new(types).map_err(|fault| {
        AdapterError::field(
            "invalid-request",
            CONTEXT,
            &alloc::format!("the declarations are not well formed: {fault:?}"),
        )
    })
}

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
/// A kernel-shaped quotation would have to be lowered first, which is the
/// compiler's job and not this adapter's, so it is refused.
fn adapter_reference_value(
    value: &Json,
    types: &Declarations,
    context: &str,
) -> Result<Value, AdapterError> {
    let kind = string(member(value, context, "kind")?, context)?;
    match kind.as_str() {
        "literal" => {
            object(value, context, &["kind", "literal"])?;
            adapter_literal(member(value, context, "literal")?, types, context)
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
    let mut members = vec!["format_version", "entry", "words"];
    if program.member("types").is_some() {
        members.push("types");
    }
    object(program, "target_program", &members)?;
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
    let types = adapter_types(program)?;
    let mut words = Vec::new();
    for word in array(
        member(program, "target_program", "words")?,
        "target_program.words",
    )? {
        words.push(adapter_word_entry(word, &types, "target_program.words")?);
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
        initial_stack.push(adapter_reference_value(
            value,
            &types,
            "request.initial_stack",
        )?);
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

    let sealed = seal_image_with_types(image_version, types, words);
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
