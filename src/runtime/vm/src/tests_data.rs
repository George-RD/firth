// Sequences at every element type, their encoding, and the bounds on them.
// Expected values and bytes are written by hand from `target-spec.md` §2, §3
// and §7.

/// `code` with `operands` on the stack, on both executors, which must agree.
fn run_data(operands: &[Value], code: &str) -> Result<Vec<Value>, VmError> {
    let image = production_image(&[("main", code)]);
    // `execute_diagnostic_entry` cross-checks with the production executor.
    execute_report_with_stack(&image, operands.to_vec(), DEFAULT_FUEL, &default_registry())
        .map(|report| report.stack)
}

/// Both operands of `concat` may be one shared value.
#[test]
fn a_sequence_joined_to_itself() {
    let cases = [
        (seq_int(&[1, 2]), "Int", seq_int(&[1, 2, 1, 2])),
        (
            seq_bool(&[true, false]),
            "Bool",
            seq_bool(&[true, false, true, false]),
        ),
        (
            rows(&[&[1], &[]]),
            "Seq(Int)",
            rows(&[&[1], &[], &[1], &[]]),
        ),
        (seq_text(&[b"a"]), "Text", seq_text(&[b"a", b"a"])),
    ];
    for (value, element, joined) in cases {
        let code = alloc::format!("dup prim:seq.concat[{element}]");
        assert_eq!(
            run_data(core::slice::from_ref(&value), &code),
            Ok(vec![joined.clone()]),
            "{element}"
        );
        // The value joined is as it was, and joining it again starts from it.
        let kept = alloc::format!("dup dup prim:seq.concat[{element}] swap");
        assert_eq!(
            run_data(core::slice::from_ref(&value), &kept),
            Ok(vec![joined, value]),
            "{element}"
        );
    }
}

#[test]
fn every_operation_of_a_sequence_at_nested_types() {
    let int = Value::Int;
    let fault = || Err(VmError::PrimitiveFault);
    let r = || rows(&[&[1, 2], &[], &[3]]);
    let t = || seq_text(&[b"a", b"", b"\xff"]);
    type Case = (Vec<Value>, &'static str, Result<Vec<Value>, VmError>);
    let cases: Vec<Case> = vec![
        (vec![], "prim:seq.empty[Text]", Ok(vec![seq_text(&[])])),
        (vec![], "prim:seq.empty[Seq(Int)]", Ok(vec![rows(&[])])),
        (
            vec![],
            "prim:seq.empty[Unit] pushv:data:0200 prim:seq.push[Unit]",
            Ok(vec![seq_of(DataType::Unit, vec![Value::Unit])]),
        ),
        (vec![t()], "prim:seq.len[Text]", Ok(vec![int(3)])),
        (vec![r()], "prim:seq.len[Seq(Int)]", Ok(vec![int(3)])),
        (
            vec![t(), int(2)],
            "prim:seq.at[Text]",
            Ok(vec![text(b"\xff")]),
        ),
        (
            vec![r(), int(0)],
            "prim:seq.at[Seq(Int)]",
            Ok(vec![seq_int(&[1, 2])]),
        ),
        (vec![r(), int(3)], "prim:seq.at[Seq(Int)]", fault()),
        (vec![r(), int(-1)], "prim:seq.at[Seq(Int)]", fault()),
        (
            vec![r(), int(1), seq_int(&[9])],
            "prim:seq.set[Seq(Int)]",
            Ok(vec![rows(&[&[1, 2], &[9], &[3]])]),
        ),
        (
            vec![r(), int(3), seq_int(&[9])],
            "prim:seq.set[Seq(Int)]",
            fault(),
        ),
        (
            vec![rows(&[&[1]]), seq_int(&[2])],
            "prim:seq.push[Seq(Int)]",
            Ok(vec![rows(&[&[1], &[2]])]),
        ),
        (
            vec![r(), int(1), int(3)],
            "prim:seq.slice[Seq(Int)]",
            Ok(vec![rows(&[&[], &[3]])]),
        ),
        (
            vec![r(), int(3), int(3)],
            "prim:seq.slice[Seq(Int)]",
            Ok(vec![rows(&[])]),
        ),
        (
            vec![r(), int(2), int(1)],
            "prim:seq.slice[Seq(Int)]",
            fault(),
        ),
        (
            vec![r(), int(0), int(4)],
            "prim:seq.slice[Seq(Int)]",
            fault(),
        ),
        (
            vec![r(), int(-1), int(1)],
            "prim:seq.slice[Seq(Int)]",
            fault(),
        ),
        (
            vec![seq_int(&[1, 2, 3, 4]), int(1), int(3)],
            "prim:seq.slice[Int]",
            Ok(vec![seq_int(&[2, 3])]),
        ),
        (
            vec![seq_bool(&[true, false]), int(1), int(2)],
            "prim:seq.slice[Bool]",
            Ok(vec![seq_bool(&[false])]),
        ),
        (
            vec![t(), seq_text(&[b"b"])],
            "prim:seq.concat[Text]",
            Ok(vec![seq_text(&[b"a", b"", b"\xff", b"b"])]),
        ),
        (
            vec![seq_int(&[1]), seq_int(&[2, 3])],
            "prim:seq.concat[Int]",
            Ok(vec![seq_int(&[1, 2, 3])]),
        ),
        (
            vec![r(), r()],
            "prim:eq[Seq(Seq(Int))]",
            Ok(vec![Value::Bool(true)]),
        ),
        // Equal but for an item inside, an item more, and the last item.
        (
            vec![r(), rows(&[&[1, 9], &[], &[3]])],
            "prim:eq[Seq(Seq(Int))]",
            Ok(vec![Value::Bool(false)]),
        ),
        (
            vec![r(), rows(&[&[1, 2], &[]])],
            "prim:eq[Seq(Seq(Int))]",
            Ok(vec![Value::Bool(false)]),
        ),
        (
            vec![t(), t()],
            "prim:eq[Seq(Text)]",
            Ok(vec![Value::Bool(true)]),
        ),
        (
            vec![Value::Unit, Value::Unit],
            "prim:eq[Unit]",
            Ok(vec![Value::Bool(true)]),
        ),
        (
            vec![Value::Bool(true), Value::Bool(false)],
            "prim:eq[Bool]",
            Ok(vec![Value::Bool(false)]),
        ),
        // Another element type is a type fault, for an empty sequence too.
        (
            vec![seq_text(&[])],
            "prim:seq.len[Seq(Int)]",
            Err(VmError::TypeFault),
        ),
        (
            vec![rows(&[])],
            "prim:seq.len[Int]",
            Err(VmError::TypeFault),
        ),
        (
            vec![seq_int(&[])],
            "prim:seq.len[Bool]",
            Err(VmError::TypeFault),
        ),
        (
            vec![t(), int(1)],
            "prim:seq.push[Text]",
            Err(VmError::TypeFault),
        ),
        // No type is declared, so no family is at a named one.
        (
            vec![],
            "prim:seq.empty[@Request]",
            Err(VmError::UnknownPrimitive(key("seq.empty[@Request]"))),
        ),
    ];
    for (operands, code, expected) in cases {
        assert_eq!(run_data(&operands, code), expected, "{operands:?} {code}");
    }
}

/// Changing one holder of a value changes no other, at any level.
#[test]
fn a_change_does_not_show_through_a_shared_element() {
    // The first row is taken out and changed; the rows still hold the old one.
    assert_eq!(
        run_data(
            &[rows(&[&[1, 2], &[3]])],
            "dup pushi:0 prim:seq.at[Seq(Int)] pushi:0 pushi:9 prim:seq.set[Int]",
        ),
        Ok(vec![rows(&[&[1, 2], &[3]]), seq_int(&[9, 2])])
    );
    // One value in a sequence twice and on the stack, then changed there.
    assert_eq!(
        run_data(
            &[],
            "pushv:data:04000102 prim:seq.empty[Seq(Int)] \
             pick:1 prim:seq.push[Seq(Int)] pick:1 prim:seq.push[Seq(Int)] \
             swap pushi:5 prim:seq.push[Int]",
        ),
        Ok(vec![rows(&[&[1], &[1]]), seq_int(&[1, 5])])
    );
    // The outer sequence is copied and one row of the copy replaced.
    assert_eq!(
        run_data(
            &[rows(&[&[1], &[2]])],
            "dup pushi:1 pushv:data:040000 prim:seq.set[Seq(Int)]",
        ),
        Ok(vec![rows(&[&[1], &[2]]), rows(&[&[1], &[]])])
    );
}

/// The planted bug: a write that shows in the other holders, inside a
/// sequence too. The first case above then fails.
#[test]
fn a_write_through_a_shared_element_is_found() {
    let program = ProductionProgram::load(
        &production_image(&[(
            "main",
            "dup pushi:0 prim:seq.at[Seq(Int)] pushi:0 pushi:9 prim:seq.set[Int]",
        )]),
        &default_registry(),
    )
    .expect("loads");
    let run = |mutant| {
        program
            .run_configured(
                "main",
                vec![rows(&[&[1, 2], &[3]])],
                ProductionLimits::default(),
                None,
                mutant,
            )
            .stack
    };
    let right = vec![rows(&[&[1, 2], &[3]]), seq_int(&[9, 2])];
    assert_eq!(run(None), right);
    assert_ne!(
        run(Some(ProductionMutant::WriteThrough(CopySite::Stack))),
        right
    );
}

/// What the production executor copies at nested types: a reference for each
/// item of the sequence that is written to, never what an item holds.
#[test]
fn nested_writes_copy_references_only() {
    let copied = |code: &str, stack: Vec<Value>| {
        let report = execute_production(
            &production_image(&[("main", code)]),
            "main",
            stack,
            &default_registry(),
            ProductionLimits::default(),
        );
        assert_eq!(report.status, ProductionStatus::Complete, "{code}");
        report.copied_bytes
    };
    let long = vec![b'a'; 1000];
    let texts = || vec![seq_text(&[&long, &long, &long])];
    // Held once: in place.
    for code in [
        "pushi:0 prim:seq.at[Text]",
        "pushi:0 pushv:text:61 prim:seq.set[Text]",
        "pushv:text:61 prim:seq.push[Text]",
        "pushi:1 pushi:2 prim:seq.slice[Text]",
        "prim:seq.empty[Text] prim:seq.concat[Text]",
        // Reading a kept sequence copies nothing either.
        "dup pushi:0 prim:seq.at[Text]",
        "dup prim:eq[Seq(Text)]",
        // Taken out of a sequence that is gone, the text is held once.
        "pushi:0 prim:seq.at[Text] pushv:text:61 prim:text.concat",
    ] {
        assert_eq!(copied(code, texts()), 0, "{code}");
    }
    for (code, bytes) in [
        ("dup pushi:0 pushv:text:61 prim:seq.set[Text]", 3 * 16),
        ("dup pushv:text:61 prim:seq.push[Text]", 3 * 16),
        ("dup pushi:1 pushi:2 prim:seq.slice[Text]", 16),
        ("dup prim:seq.empty[Text] prim:seq.concat[Text]", 3 * 16),
        // The sequence keeps the text, so changing it copies the text.
        (
            "dup pushi:0 prim:seq.at[Text] pushv:text:61 prim:text.concat",
            1000,
        ),
    ] {
        assert_eq!(copied(code, texts()), bytes, "{code}");
    }
}

fn encoded(value: &Value) -> Vec<u8> {
    let mut bytes = Vec::new();
    canonical_value(&mut bytes, value);
    bytes
}

#[test]
fn data_values_have_the_specified_encoding() {
    for (value, bytes) in [
        (Value::Unit, vec![6, 2, 0]),
        (text(b"hi"), vec![6, 3, 2, 0x68, 0x69]),
        (seq_int(&[]), vec![6, 4, 0, 0]),
        // Zigzag: 1 is 2, -1 is 1, 64 is 128, which takes two bytes.
        (seq_int(&[1, -1, 64]), vec![6, 4, 0, 3, 2, 1, 0x80, 1]),
        (seq_bool(&[true, false]), vec![6, 4, 1, 2, 1, 0]),
        (seq_text(&[b"a", b""]), vec![6, 4, 3, 2, 1, 0x61, 0]),
        (rows(&[&[1], &[]]), vec![6, 4, 4, 0, 2, 1, 2, 0]),
        (
            seq_of(DataType::Unit, vec![Value::Unit]),
            vec![6, 4, 2, 1, 0],
        ),
    ] {
        assert_eq!(encoded(&value), bytes, "{value:?}");
        let mut size = 0;
        measure_value(&value, &NO_TYPES, 0, &mut size).expect("small");
        assert_eq!(size, bytes.len(), "{value:?}");
        for decode in [
            |reader: &mut Reader<'_>| decode_literal(reader, &NO_TYPES),
            |reader: &mut Reader<'_>| decode_value(reader, &NO_TYPES, 0),
        ] {
            let mut reader = Reader::new(&bytes);
            assert_eq!(decode(&mut reader), Ok(value.clone()));
            assert!(reader.remaining().is_empty());
        }
    }
}

#[test]
fn malformed_data_is_refused() {
    let nested = |depth: usize| {
        let mut bytes = vec![6];
        bytes.extend(vec![4; depth]);
        bytes.extend([0, 0]);
        bytes
    };
    for (bytes, error) in [
        // An integer and a boolean have a tag of their own.
        (vec![6, 0, 2], VmError::InvalidLiteralEncoding),
        (vec![6, 1, 1], VmError::InvalidLiteralEncoding),
        // No type has these codes, and 5 names a type nobody declared.
        (vec![6, 4, 5, 1, 0x41, 0], VmError::InvalidLiteralEncoding),
        (vec![6, 7, 0], VmError::InvalidLiteralEncoding),
        // A second form of the unit, a boolean that is neither, and an
        // integer that is not in its shortest form.
        (vec![6, 2, 1], VmError::InvalidLiteralEncoding),
        (vec![6, 4, 1, 1, 2], VmError::InvalidBoolean(2)),
        (vec![6, 4, 0, 1, 0x80, 0], VmError::NonCanonicalLeb128),
        // Fewer items than it says.
        (vec![6, 4, 0, 2, 2], VmError::Truncated),
        (vec![6, 4, 3, 1, 5, 0x61], VmError::Truncated),
        (nested(MAX_VALUE_TYPE_NESTING + 1), VmError::NestingLimit),
        (nested(1 << 20), VmError::NestingLimit),
    ] {
        assert_eq!(
            decode_literal(&mut Reader::new(&bytes), &NO_TYPES),
            Err(error),
            "{:?}",
            &bytes[..6.min(bytes.len())]
        );
    }
    let deepest = nested(MAX_VALUE_TYPE_NESTING);
    assert!(decode_literal(&mut Reader::new(&deepest), &NO_TYPES).is_ok());
}

/// The deepest type a key can name makes a value one deeper, which every form
/// a value has can hold. One more has no key.
#[test]
fn the_deepest_type_goes_through_every_form() {
    let element = |depth: usize| format!("{}Int{}", "Seq(".repeat(depth), ")".repeat(depth));
    let deepest = element(MAX_NESTING);
    let code = format!("prim:seq.empty[{deepest}]");
    let stack = run_data(&[], &code).expect("runs");
    let [value] = &stack[..] else {
        panic!("one value")
    };
    assert_eq!(
        run_data(&stack, &format!("prim:seq.len[{deepest}]")),
        Ok(vec![Value::Int(0)])
    );
    let bytes = encoded(value);
    assert_eq!(
        decode_literal(&mut Reader::new(&bytes), &NO_TYPES),
        Ok(value.clone())
    );
    let json = rendered_value(value, &NO_TYPES);
    let literal = json.member("literal").expect("a literal");
    assert_eq!(
        adapter_literal(literal, &NO_TYPES, "value").ok(),
        Some(value.clone())
    );
    assert_eq!(
        PrimKey::parse(&format!("seq.empty[{}]", element(MAX_NESTING + 1))),
        None
    );
}

/// The JSON of a stack value, which that of an operand equals.
fn rendered_value(value: &Value, types: &Declarations) -> Json {
    let registry = default_registry();
    let rendering = Rendering::new(&registry, types, MAX_RESPONSE_BYTES);
    let text = render_json(&value_json(value, &rendering));
    if !matches!(value, Value::Int(_) | Value::Bool(_)) {
        assert_eq!(render_json(&operand_value_json(value, &rendering)), text);
    }
    parse_json(&text).expect("JSON")
}

#[test]
fn the_json_form_goes_both_ways() {
    for (value, json) in [
        (Value::Unit, r#"{"type":"unit"}"#),
        (seq_int(&[1, -2]), r#"{"type":"seq-int","value":[1,-2]}"#),
        (seq_bool(&[true]), r#"{"type":"seq-bool","value":[true]}"#),
        (
            seq_text(&[b"a", b"\xff"]),
            r#"{"type":"seq","element":"Text","value":["a",{"bytes":[255]}]}"#,
        ),
        (
            seq_text(&[]),
            r#"{"type":"seq","element":"Text","value":[]}"#,
        ),
        (
            rows(&[&[1], &[]]),
            r#"{"type":"seq","element":"Seq(Int)","value":[[1],[]]}"#,
        ),
        (
            seq_of(DataType::Unit, vec![Value::Unit]),
            r#"{"type":"seq","element":"Unit","value":[null]}"#,
        ),
    ] {
        let parsed = parse_json(json).expect("JSON");
        assert_eq!(
            adapter_literal(&parsed, &NO_TYPES, "value").ok(),
            Some(value.clone()),
            "{json}"
        );
        let whole = format!(r#"{{"kind":"literal","literal":{json}}}"#);
        let whole = parse_json(&whole).expect("JSON");
        assert_eq!(rendered_value(&value, &NO_TYPES), whole);
        assert_eq!(
            adapter_operand_value(&whole, &NO_TYPES, "value", 0).ok(),
            Some(value)
        );
    }
}

#[test]
fn malformed_json_data_is_refused() {
    for json in [
        r#"{"type":"unit","value":null}"#,
        r#"{"type":"seq","element":"Int","value":[1]}"#,
        r#"{"type":"seq","element":"Bool","value":[]}"#,
        r#"{"type":"seq","value":[]}"#,
        r#"{"type":"seq-int","element":"Int","value":[]}"#,
        r#"{"type":"seq","element":"Seq Int","value":[]}"#,
        r#"{"type":"seq","element":"@Request","value":[]}"#,
        r#"{"type":"seq","element":"Text]","value":[]}"#,
        r#"{"type":"seq","element":"Text","value":["a",1]}"#,
        r#"{"type":"seq","element":"Seq(Int)","value":[[1],[true]]}"#,
        r#"{"type":"seq","element":"Seq(Int)","value":[1]}"#,
        r#"{"type":"seq","element":"Unit","value":[0]}"#,
        r#"{"type":"seq","element":"Text","value":"a"}"#,
        r#"{"type":"seq-bool","value":[1]}"#,
    ] {
        let parsed = parse_json(json).expect("JSON");
        let error = adapter_literal(&parsed, &NO_TYPES, "value").expect_err(json);
        assert_eq!(error.code, "invalid-request", "{json}");
    }
}
