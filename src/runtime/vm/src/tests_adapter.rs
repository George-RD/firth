// Witnesses for the bounded JSON transport and the `firth.vm-run.v2` adapter.
//
// The adapter's contract is that nothing outside the accepted grammar reaches
// execution, and that nothing the target contract classifies as a trap is
// reported as success. Both halves are exercised here.

fn adapter_request(entry: &str, code: &str, fuel: u64) -> String {
    let digest = render_hex(&body_digest(&adapter_code_of(code)));
    let evidence = render_hex(&evidence_digest(&[]));
    let mut request = String::from("{\"request_id\":\"r1\",\"target_program\":{");
    request.push_str("\"format_version\":1,\"entry\":\"");
    request.push_str(entry);
    request.push_str("\",\"words\":[{\"name\":\"");
    request.push_str(entry);
    request.push_str("\",\"erased_word_type\":\"(--)\",\"code\":");
    request.push_str(code);
    request.push_str(",\"body_digest\":\"");
    request.push_str(&digest);
    request.push_str("\",\"kernel_evidence_digest\":\"");
    request.push_str(&evidence);
    request.push_str("\",\"refinement_evidence_digest\":\"");
    request.push_str(&evidence);
    request.push_str("\",\"generation\":0}]},\"initial_stack\":[],\"image\":{\"image_version\":1,");
    request.push_str("\"gamma_version\":15},\"gamma_version\":\"0.15\",\"fuel\":");
    request.push_str(&fuel.to_string());
    request.push('}');
    request
}

/// Decodes the same instruction array the request carries, so a test never
/// has to restate a word body in two notations.
fn adapter_code_of(code: &str) -> Vec<Instruction> {
    let json = parse_json_within(code, usize::MAX).expect("test code parses");
    let Json::Array(items) = &json else {
        panic!("test code is an array")
    };
    let mut instructions = Vec::new();
    for item in items {
        instructions
            .push(adapter_instruction(item, &node_types(), "test", 0).expect("test instruction"));
    }
    instructions
}

fn response_of(request: &str) -> Json {
    let rendered = vm_run(request).expect("the adapter accepts the request");
    parse_json(&rendered).expect("the response is a JSON document")
}

fn member_str(value: &Json, name: &str) -> String {
    match value.member(name) {
        Some(Json::Str(text)) => text.clone(),
        other => panic!("{name} is not a string: {other:?}"),
    }
}

#[test]
fn the_json_grammar_rejects_what_it_does_not_accept() {
    assert_eq!(
        parse_json("{\"a\":1,\"a\":2}"),
        Err(JsonError::DuplicateMember)
    );
    assert_eq!(parse_json("1.5"), Err(JsonError::UnsupportedNumber));
    assert_eq!(parse_json("1e3"), Err(JsonError::UnsupportedNumber));
    assert_eq!(parse_json("01"), Err(JsonError::Malformed));
    assert_eq!(parse_json("{\"a\":1} trailing"), Err(JsonError::Malformed));
    assert_eq!(parse_json("[1,]"), Err(JsonError::Malformed));
    assert_eq!(parse_json(""), Err(JsonError::Malformed));
    assert_eq!(parse_json("\"\\ud800\""), Err(JsonError::Malformed));
    assert_eq!(
        parse_json("99999999999999999999"),
        Err(JsonError::UnsupportedNumber)
    );
}

#[test]
fn the_json_grammar_accepts_and_round_trips_what_it_does_accept() {
    let document = "{\"a\":[1,-2,true,false,null],\"b\":{\"c\":\"x\\ny\"}}";
    let parsed = parse_json(document).expect("accepted");
    assert_eq!(render_json(&parsed), document);
    assert_eq!(
        parse_json("\"\\u00e9\""),
        Ok(Json::Str(String::from("\u{e9}")))
    );
    assert_eq!(
        parse_json("  {\n  \"a\" : 1\n}  "),
        Ok(Json::Object(vec![(String::from("a"), Json::Int(1))]))
    );
}

#[test]
fn a_document_nested_to_any_depth_takes_no_native_stack() {
    on_stack_of(256, || {
        const DEPTH: usize = 130_000;
        let document = |end: &str| {
            let (open, close) = (r#"[{"a":"#.repeat(DEPTH), "}]".repeat(DEPTH));
            format!("{open}1{close}{end}")
        };
        let mut parsed = &parse_json(&document("")).expect("a document");
        for _ in 0..DEPTH {
            let Json::Array(items) = parsed else {
                panic!("an array")
            };
            parsed = items[0].member("a").expect("a member");
        }
        assert_eq!(*parsed, Json::Int(1));
        for end in ["]", "x"] {
            assert_eq!(parse_json(&document(end)), Err(JsonError::Malformed));
        }
        // As deep as the size of a document allows, and never closed.
        assert_eq!(
            parse_json(&"[".repeat(MAX_BYTES)),
            Err(JsonError::Malformed)
        );
    });
}

#[test]
fn a_literal_program_runs_and_reports_a_success_observation() {
    let response = response_of(&adapter_request(
        "main",
        "[{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":42}}]",
        64,
    ));
    assert_eq!(member_str(&response, "request_id"), "r1");
    assert_eq!(member_str(&response, "status"), "success");
    assert_eq!(response.member("trap"), Some(&Json::Null));
    assert_eq!(
        response.member("stack"),
        Some(
            &parse_json("[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":42}}]")
                .unwrap()
        )
    );
    assert_eq!(
        response.member("cost"),
        Some(&parse_json("{\"steps\":1,\"total\":1,\"kernel\":1}").unwrap())
    );
    assert_eq!(
        response.member("world_observation"),
        Some(&parse_json("{\"states\":[]}").unwrap())
    );
    assert_eq!(
        response.member_names(),
        vec![
            "request_id",
            "status",
            "stack",
            "trace",
            "cost",
            "trap",
            "world_observation",
            "frames",
            "trap_subcode",
            "verification"
        ]
    );
    assert_eq!(response.member("frames"), Some(&Json::Array(vec![])));
    assert_eq!(response.member("trap_subcode"), Some(&Json::Null));
}

#[test]
fn an_entry_word_other_than_main_runs_without_an_administrative_call() {
    let response = response_of(&adapter_request(
        "literal_int",
        "[{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":42}}]",
        64,
    ));
    assert_eq!(member_str(&response, "status"), "success");
    assert_eq!(
        response.member("cost"),
        Some(&parse_json("{\"steps\":1,\"total\":1,\"kernel\":1}").unwrap())
    );
}

#[test]
fn a_stack_fault_is_reported_as_a_classified_trap_not_a_success() {
    let response = response_of(&adapter_request("main", "[{\"op\":\"drop\"}]", 64));
    assert_eq!(member_str(&response, "status"), "trap");
    assert_eq!(member_str(&response, "trap"), "stack-fault");
}

#[test]
fn an_unknown_word_and_an_unknown_primitive_each_keep_their_class() {
    let response = response_of(&adapter_request(
        "main",
        "[{\"op\":\"call-word\",\"name\":\"missing\"}]",
        64,
    ));
    assert_eq!(member_str(&response, "status"), "trap");
    assert_eq!(member_str(&response, "trap"), "unknown-word");

    let response = response_of(&adapter_request(
        "main",
        "[{\"op\":\"prim\",\"primitive\":\"node.case[Missing]\"}]",
        64,
    ));
    assert_eq!(member_str(&response, "status"), "trap");
    assert_eq!(member_str(&response, "trap"), "unknown-primitive");
}

/// A name that is not a key's spelling never becomes an image: `intSeqAt` is
/// what `seq.at[Int]` was called before keys.
#[test]
fn a_primitive_that_is_not_a_key_is_an_invalid_request() {
    for name in ["missing", "intSeqAt", "seq.at[ Int]"] {
        let request = adapter_request("main", "[{\"op\":\"dup\"}]", 64).replace(
            "{\"op\":\"dup\"}",
            &alloc::format!("{{\"op\":\"prim\",\"primitive\":\"{name}\"}}"),
        );
        let error = vm_run(&request).expect_err("not a key");
        assert_eq!(error.code, "invalid-request");
        assert!(error.message.ends_with("not a primitive key"), "{name}");
    }
}

#[test]
fn fuel_exhaustion_is_reported_as_a_trap_with_its_own_class() {
    let response = response_of(&adapter_request(
        "main",
        "[{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":1}}]",
        0,
    ));
    assert_eq!(member_str(&response, "status"), "trap");
    assert_eq!(member_str(&response, "trap"), "fuel-exhausted");
    assert_eq!(
        response.member("cost"),
        Some(&parse_json("{\"steps\":0,\"total\":0,\"kernel\":0}").unwrap())
    );
}

/// Without a trace the answer is the same but for the trace, and the values on
/// the stack at each step are not in its size: here a text of 32 KiB, over
/// 4,000 steps, is 128 MiB of trace.
#[test]
fn a_request_without_a_trace_is_answered_without_one() {
    let push = "{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":1}}";
    let untraced = |request: &str| request.replacen("\"fuel\":", "\"trace\":false,\"fuel\":", 1);
    let small = adapter_request(
        "main",
        &alloc::format!("[{push},{{\"op\":\"drop\"}},{push}]"),
        9,
    );
    let whole = render_json(&response_of(&small));
    let trace = render_json(response_of(&small).member("trace").expect("trace"));
    assert_eq!(
        render_json(&response_of(&untraced(&small))),
        whole
            .replacen(&trace, "null", 1)
            .replacen("\"frames\":[]", "\"live_frames\":0", 1)
    );
    // A run that a budget ended shows no stack: here fuel, and 256 frames below.
    let stopped = small.replacen("\"fuel\":9", "\"fuel\":2", 1);
    assert_eq!(member_str(&response_of(&stopped), "trap"), "fuel-exhausted");
    assert!(matches!(
        response_of(&stopped).member("stack"),
        Some(Json::Array(_))
    ));
    assert_eq!(
        response_of(&untraced(&stopped)).member("stack"),
        Some(&Json::Null)
    );
    let deep = untraced(&adapter_request(
        "main",
        &alloc::format!("[{push},{{\"op\":\"call-word\",\"name\":\"main\"}},{push}]"),
        9000,
    ));
    let deep = response_of(&deep);
    assert_eq!(member_str(&deep, "trap_subcode"), "call-depth-exceeded");
    assert_eq!(deep.member("stack"), Some(&Json::Null));
    assert_eq!(deep.member("live_frames"), Some(&Json::Int(256)));
    let text = "a".repeat(32 * 1024);
    let large = adapter_request(
        "main",
        &alloc::format!(
            "[{{\"op\":\"push-literal\",\"literal\":{{\"kind\":\"literal\",\"literal\":{{\"type\":\"text\",\"value\":\"{text}\"}}}}}},{}{push}]",
            alloc::format!("{push},{{\"op\":\"drop\"}},").repeat(2000)
        ),
        9000,
    );
    assert_eq!(vm_run(&large).expect_err("traced").code, "output-too-large");
    let answer = response_of(&untraced(&large));
    assert_eq!(member_str(&answer, "status"), "success");
    assert_eq!(answer.member("trace"), Some(&Json::Null));
    let word = small.replacen("\"fuel\":", "\"trace\":1,\"fuel\":", 1);
    assert_eq!(
        vm_run(&word).expect_err("no boolean").code,
        "invalid-request"
    );
}

#[test]
fn a_body_digest_the_compiler_computed_wrongly_is_refused_before_execution() {
    let honest = adapter_request(
        "main",
        "[{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":42}}]",
        64,
    );
    let wrong = honest.replace(
        &render_hex(&body_digest(&adapter_code_of(
            "[{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":42}}]",
        ))),
        &render_hex(&evidence_digest(b"not the canonical body")),
    );
    let error = vm_run(&wrong).expect_err("a mis-signed word is refused");
    assert_eq!(error.code, "invalid-image");
    assert!(error.message.contains("malformed-instruction"), "{error:?}");
}

#[test]
fn a_request_outside_the_schema_is_refused_rather_than_repaired() {
    let base = adapter_request(
        "main",
        "[{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":1}}]",
        64,
    );
    // A version ahead of this one, and the downgrades the version bump guards
    // against: "0.9" and 9 are the registry before the reference ran checked
    // 64-bit integers, "0.10" and 10 the last with `makeWorld`, "0.11" and 11
    // the last without the I/O primitives, "0.12" and 12 the one with flat
    // names, "0.13" and 13 the last with only sequences of integers and booleans,
    // "0.14" and 14 the last without declared types.
    for version in ["0.9", "0.10", "0.11", "0.12", "0.13", "0.14", "0.16"] {
        let stated = alloc::format!("\"gamma_version\":\"{version}\"");
        let error = vm_run(&base.replace("\"gamma_version\":\"0.15\"", &stated))
            .expect_err("another gamma version");
        assert_eq!(error.code, "unsupported-gamma", "{version}");
        assert_eq!(
            error.message, "request.gamma_version: unsupported gamma version",
            "{version}"
        );
    }
    for version in [9, 10, 11, 12, 13, 14, 16] {
        let stated = alloc::format!("\"gamma_version\":{version}}}");
        let error = vm_run(&base.replace("\"gamma_version\":15}", &stated))
            .expect_err("another image gamma version");
        assert_eq!(error.code, "unsupported-gamma", "{version}");
        assert_eq!(
            error.message, "image.gamma_version: unsupported target registry version",
            "{version}"
        );
    }
    assert_eq!(
        vm_run(&base.replace("\"format_version\":1", "\"format_version\":2"))
            .expect_err("format version")
            .code,
        "unsupported-format"
    );
    assert_eq!(
        vm_run(&base.replace("\"entry\":\"main\"", "\"entry\":\"absent\""))
            .expect_err("entry word")
            .code,
        "unknown-entry"
    );
    assert_eq!(
        vm_run(&base.replace("\"fuel\":64", "\"fuel\":-1"))
            .expect_err("negative fuel")
            .code,
        "invalid-request"
    );
    assert_eq!(
        vm_run(&base.replace("\"request_id\":\"r1\"", "\"request_id\":\"\""))
            .expect_err("empty request id")
            .code,
        "invalid-request"
    );
    assert_eq!(
        vm_run(&base.replace("\"fuel\":64", "\"fuel\":64,\"extra\":1"))
            .expect_err("unknown member")
            .code,
        "invalid-request"
    );
    assert_eq!(
        vm_run("not json").expect_err("malformed").code,
        "malformed-json"
    );
    assert_eq!(
        vm_run(&base.replace("{\"op\":\"push-literal\"", "{\"op\":\"push-litteral\""))
            .expect_err("unknown instruction")
            .code,
        "invalid-request"
    );
}

#[test]
fn an_initial_stack_value_with_no_target_representation_is_refused() {
    let base = adapter_request("main", "[]", 64);
    for (encoded, code) in [
        (
            "[{\"kind\":\"literal\",\"literal\":{\"type\":\"node\"}}]",
            "invalid-request",
        ),
        ("[{\"kind\":\"world\",\"id\":0}]", "unsupported-value"),
        (
            "[{\"kind\":\"quotation\",\"body\":[],\"usage\":\"many\"}]",
            "unsupported-value",
        ),
    ] {
        let request = base.replace("\"initial_stack\":[]", &{
            let mut member = String::from("\"initial_stack\":");
            member.push_str(encoded);
            member
        });
        assert_eq!(vm_run(&request).expect_err(encoded).code, code, "{encoded}");
    }

    let accepted = base.replace(
        "\"initial_stack\":[]",
        "\"initial_stack\":[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":7}}]",
    );
    let response = response_of(&accepted);
    assert_eq!(member_str(&response, "status"), "success");
    assert_eq!(
        response.member("stack"),
        Some(
            &parse_json("[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":7}}]")
                .unwrap()
        )
    );
}

#[test]
fn the_adapter_is_deterministic() {
    let request = adapter_request(
        "main",
        "[{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":2}},\
          {\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":40}},\
          {\"op\":\"prim\",\"primitive\":\"int.add\"}]",
        64,
    );
    let first = vm_run(&request).expect("accepted");
    let second = vm_run(&request).expect("accepted");
    assert_eq!(first, second);
    let response = parse_json(&first).expect("document");
    assert_eq!(
        response.member("stack"),
        Some(
            &parse_json("[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":42}}]")
                .unwrap()
        )
    );
    assert_eq!(
        response.member("cost"),
        Some(&parse_json("{\"steps\":3,\"total\":3,\"kernel\":3}").unwrap())
    );
}

#[test]
fn a_refusal_renders_its_stable_code_alongside_its_message() {
    let error = vm_run("not json").expect_err("malformed");
    let rendered = render_adapter_error(&error);
    let parsed = parse_json(&rendered).expect("document");
    assert_eq!(member_str(&parsed, "status"), "error");
    assert_eq!(member_str(&parsed, "code"), "malformed-json");
    assert!(!member_str(&parsed, "error").is_empty());
}

#[test]
fn a_dictionary_call_separates_the_kernel_cost_from_the_target_cost() {
    // Two words, so the request builder above is not enough: the caller's
    // CALL_WORD costs one instruction plus one administrative word entry, and
    // only the instruction is a cost the reference interpreter also charges.
    let callee = word(
        "callee",
        vec![instruction(
            Op::PushLiteral,
            Some(Operand::Literal(Value::Int(7))),
        )],
    );
    let caller = word(
        "main",
        vec![instruction(
            Op::CallWord,
            Some(Operand::Word(String::from("callee"))),
        )],
    );
    let image = seal_image(1, vec![caller, callee]);
    let observed = observe_image(&image, Vec::new(), 64, &default_registry());
    assert_eq!(observed.stack, "7");
    assert_eq!(observed.cost.total, 3);
    assert_eq!(observed.cost.kernel, 2);
    assert_eq!(observed.cost.breakdown.word_entries, 1);
}
