#[test]
fn fuel_precedes_instruction_validation() {
    let image = test_image(vec![word("main", vec![instruction(Op::Drop, None)])]);
    let ExecutionOutcome::Trap(trap) = execute_diagnostic(&image, 0, &default_registry()) else {
        panic!("expected fuel trap")
    };
    assert_eq!(trap.error, VmError::FuelExhausted);
    assert_eq!(trap.location.as_ref().map(|location| location.pc), Some(0));
    assert_eq!(trap.cost.total, 0);
    assert_eq!(trap.trace.len(), 0);

    let ExecutionOutcome::Trap(trap) = execute_diagnostic(&image, 1, &default_registry()) else {
        panic!("expected validation trap")
    };
    assert_eq!(trap.error, VmError::StackFault);
    assert_eq!(trap.location.as_ref().map(|location| location.pc), Some(0));
    assert_eq!(trap.cost.total, 0);
    assert!(trap.trace.is_empty());
}

#[test]
fn lean_reference_fixture_vectors_agree_through_the_conformance_boundary() {
    // The corpus is frozen apart from the eight text rows, one per text
    // primitive, the rows of sequences and equality, and the rows of programs over a world. Every row but one fixes its stack and frames completely and
    // must agree exactly. Row `quote` states its result only as `quotation-many`, a usage projection that fixes no
    // body or capture, so the comparison is unsupported: asserting
    // agreement on it would be exactly the false agreement being closed.
    let fixture = include_str!("../fixtures/kernel.tsv");
    let registry = default_registry();
    let mut rows = 0;
    let mut unsupported_rows = Vec::new();
    for line in fixture
        .lines()
        .filter(|line| !line.is_empty() && !line.starts_with('#'))
    {
        let case = decode_fixture_line(line).expect("valid fixture row");
        let reference = fixture_reference(&case).expect("frozen outcome vocabulary");
        let observed = match &case.worlds {
            Some((initial, _)) => {
                observe_world(&case.image, "main", initial.clone(), 64, &registry)
            }
            None => observe_image(&case.image, case.initial_stack.clone(), 64, &registry),
        };
        let verdict = compare_conformance(&reference, &observed);
        if case.name == "quote" {
            let ConformanceVerdict::UnsupportedComparison(unsupported) = &verdict else {
                panic!("row quote must be unsupported, not {verdict:?}");
            };
            assert_eq!(unsupported.len(), 1);
            assert_eq!(unsupported[0].field, "stack");
            assert_eq!(unsupported[0].reference, "quotation-many");
            assert!(unsupported[0].target.starts_with("quotation:many:"));
            assert!(!verdict.is_agreement());
            unsupported_rows.push(case.name.clone());
        } else {
            assert_eq!(verdict, ConformanceVerdict::Agree, "{}", case.name);
        }
        rows += 1;
    }
    assert_eq!(rows, 99, "the frozen corpus lost or gained a row");
    assert_eq!(unsupported_rows, vec![String::from("quote")]);
}

/// The world a row states is compared: a row whose expected world is one byte
/// off disagrees with the run, and on that field alone.
#[test]
fn a_fixture_row_with_a_wrong_byte_in_its_world_disagrees() {
    let mut rows = 0;
    for line in include_str!("../fixtures/kernel.tsv").lines() {
        let case = decode_fixture_line(line).expect("valid fixture row");
        let Some((initial, _)) = case.worlds.clone() else {
            continue;
        };
        let mut reference = fixture_reference(&case).expect("frozen outcome vocabulary");
        let world = reference.world.as_mut().expect("the world it leaves");
        world.stdout.push(b'!');
        let observed = observe_world(&case.image, "main", initial, 64, &default_registry());
        let ConformanceVerdict::Disagree(mismatches) = compare_conformance(&reference, &observed)
        else {
            panic!("{}: a wrong byte was not noticed", case.name)
        };
        assert_eq!(mismatches.len(), 1, "{}", case.name);
        assert_eq!(mismatches[0].field, "world");
        rows += 1;
    }
    assert_eq!(rows, 19);
}

fn encoded_call_image(word_name: &str, call_name: &str) -> Vec<u8> {
    let mut bytes = Vec::new();
    put_unsigned(&mut bytes, u64::from(FORMAT_VERSION));
    put_unsigned(&mut bytes, 1);
    put_unsigned(&mut bytes, GAMMA_VERSION);
    put_unsigned(&mut bytes, 0);
    put_unsigned(&mut bytes, 1);
    put_string(&mut bytes, word_name);
    put_string(&mut bytes, "(--)");
    put_unsigned(&mut bytes, 1);
    bytes.push(11);
    put_string(&mut bytes, call_name);
    bytes.extend(sha256(&canonical_code(&[instruction(
        Op::CallWord,
        Some(Operand::Word(String::from(call_name))),
    )])));
    bytes.extend(sha256(&[]));
    bytes.extend(sha256(&[1]));
    put_unsigned(&mut bytes, 0);
    let word = WordEntry {
        name: String::from(word_name),
        erased_word_type: String::from("(--)"),
        code: vec![instruction(
            Op::CallWord,
            Some(Operand::Word(String::from(call_name))),
        )],
        body_digest: sha256(&canonical_code(&[instruction(
            Op::CallWord,
            Some(Operand::Word(String::from(call_name))),
        )]))
        .to_vec(),
        kernel_evidence_digest: sha256(&[]).to_vec(),
        refinement_evidence_digest: sha256(&[1]).to_vec(),
        generation: 0,
    };
    let dictionary_digest = sha256(&canonical_dictionary(&[word]));
    bytes.extend(dictionary_digest);
    bytes.extend(sha256(&canonical_image_identity(
        FORMAT_VERSION,
        1,
        GAMMA_VERSION,
        &NO_TYPES,
        &dictionary_digest,
    )));
    bytes
}

#[test]
fn push_literal_accepts_only_scalars_and_canonical_sequences() {
    let image = test_image(vec![word(
        "main",
        vec![instruction(
            Op::PushLiteral,
            Some(Operand::Literal(Value::Quotation(Quotation {
                code: vec![],
                captures: vec![],
                consumed: vec![],
            }))),
        )],
    )]);
    assert_eq!(execute(&image), Err(VmError::InvalidLiteralEncoding));

    let mut bytes = smoke_image();
    // After the three versions and the number of types, which is 0 too.
    let literal_tag = 4 + bytes[4..]
        .iter()
        .position(|byte| *byte == 0)
        .expect("literal opcode");
    bytes[literal_tag + 1] = 3;
    assert_eq!(decode(&bytes), Err(VmError::InvalidLiteralEncoding));

    // A unit, a text (any bytes) and a sequence are literals, and a primitive
    // value is not.
    let texts = |items| SeqValue::Items {
        element: DataType::Text,
        items: Arc::new(items),
    };
    let accepted = [
        Value::Unit,
        Value::Text(vec![0xff, 0x00]),
        Value::Seq(SeqValue::Ints(vec![7, -1])),
        Value::Seq(SeqValue::Bools(vec![false, true])),
        Value::Seq(texts(vec![Value::Text(vec![0xff])])),
    ];
    for value in accepted {
        let result = execute(&one_word(vec![push(value.clone())]));
        assert_eq!(result, Ok(vec![value]));
    }
    // Not a value of the language: a sequence with an item of another type,
    // one with a second form, and one at a type nobody declared.
    let refused = [
        Value::PrimitiveValue {
            tag: 99,
            bytes: vec![],
        },
        Value::PrimitiveValue {
            tag: LINEAR_TAG,
            bytes: vec![],
        },
        Value::Seq(texts(vec![Value::Text(vec![]), Value::Int(1)])),
        Value::Seq(texts(vec![Value::Unit])),
        Value::Seq(SeqValue::Items {
            element: DataType::Int,
            items: vec![Value::Int(1)].into(),
        }),
        Value::Seq(SeqValue::Items {
            element: DataType::Named(Arc::from("Request")),
            items: vec![].into(),
        }),
        // The inner sequence says it holds booleans, the outer integers.
        Value::Seq(SeqValue::Items {
            element: DataType::Seq(Arc::new(DataType::Int)),
            items: vec![Value::Seq(SeqValue::Bools(vec![]))].into(),
        }),
    ];
    for value in refused {
        // Its digests are of an encoding that cannot say what is wrong.
        let result = execute(&one_word(vec![push(value.clone())]));
        assert_eq!(result, Err(VmError::InvalidLiteralEncoding), "{value:?}");
    }
}

/// An image of the one word `main`.
fn one_word(code: Vec<Instruction>) -> Image {
    test_image(vec![word("main", code)])
}

fn push(value: Value) -> Instruction {
    instruction(Op::PushLiteral, Some(Operand::Literal(value)))
}

/// Pushes `operands` as literals, then runs one primitive.
fn run_data_primitive(operands: Vec<Value>, name: &str) -> Result<Vec<Value>, VmError> {
    let mut code: Vec<Instruction> = operands.into_iter().map(push).collect();
    code.push(instruction(Op::Prim, Some(Operand::Primitive(key(name)))));
    execute(&one_word(code))
}

#[test]
fn sequence_indexes_past_the_end_fault_at_every_magnitude() {
    let at = |sequence: Value, index: i64, name: &str| {
        run_data_primitive(vec![sequence, Value::Int(index)], name)
    };
    let ints = seq_int(&[7, 8, 9]);
    assert_eq!(at(ints.clone(), 2, "seq.at[Int]"), Ok(vec![Value::Int(9)]));
    // 2^61 is the first index whose byte offset is past a usize.
    for index in [3, (1_i64 << 61) - 1, 1_i64 << 61, i64::MAX, -1] {
        for (sequence, name) in [
            (ints.clone(), "seq.at[Int]"),
            (seq_bool(&[true, false]), "seq.at[Bool]"),
            (seq_text(&[b"a", b"b"]), "seq.at[Text]"),
        ] {
            assert_eq!(
                at(sequence, index, name),
                Err(VmError::PrimitiveFault),
                "{name} at {index}"
            );
        }
    }
}

#[test]
fn set_replaces_one_element_and_keeps_the_length() {
    let set = |sequence: Value, index: i64, item: Value, name: &str| {
        run_data_primitive(vec![sequence, Value::Int(index), item], name)
    };
    // Hand-written: element 1 of [7, 8, 9] becomes i64::MIN; the rest stay.
    assert_eq!(
        set(seq_int(&[7, 8, 9]), 1, Value::Int(i64::MIN), "seq.set[Int]"),
        Ok(vec![seq_int(&[7, i64::MIN, 9])])
    );
    assert_eq!(
        set(seq_int(&[7, 8, 9]), 2, Value::Int(-1), "seq.set[Int]"),
        Ok(vec![seq_int(&[7, 8, -1])])
    );
    assert_eq!(
        set(
            seq_bool(&[true, true, false]),
            1,
            Value::Bool(false),
            "seq.set[Bool]"
        ),
        Ok(vec![seq_bool(&[true, false, false])])
    );
    assert_eq!(
        set(seq_text(&[b"a", b"b"]), 0, text(b"xyz"), "seq.set[Text]"),
        Ok(vec![seq_text(&[b"xyz", b"b"])])
    );
}

#[test]
fn set_outside_the_sequence_faults_at_every_magnitude() {
    for index in [3, (1_i64 << 61) - 1, 1_i64 << 61, i64::MAX, -1, i64::MIN] {
        for (sequence, item, name) in [
            (seq_int(&[7, 8, 9]), Value::Int(0), "seq.set[Int]"),
            (
                seq_bool(&[true, false, true]),
                Value::Bool(true),
                "seq.set[Bool]",
            ),
            (seq_text(&[b"a", b"b", b"c"]), text(b"d"), "seq.set[Text]"),
            (seq_int(&[]), Value::Int(0), "seq.set[Int]"),
        ] {
            assert_eq!(
                run_data_primitive(vec![sequence, Value::Int(index), item], name),
                Err(VmError::PrimitiveFault),
                "{name} {index}"
            );
        }
    }
    assert_eq!(
        run_data_primitive(
            vec![seq_int(&[]), Value::Int(0), Value::Int(0)],
            "seq.set[Int]"
        ),
        Err(VmError::PrimitiveFault)
    );
}

#[test]
fn negative_integers_push_onto_and_read_back_from_a_sequence() {
    let pushed = run_data_primitive(vec![seq_int(&[]), Value::Int(i64::MIN)], "seq.push[Int]")
        .expect("push a negative element");
    assert_eq!(pushed, vec![seq_int(&[i64::MIN])]);
    assert_eq!(
        run_data_primitive(vec![pushed[0].clone(), Value::Int(0)], "seq.at[Int]"),
        Ok(vec![Value::Int(i64::MIN)])
    );
}

#[test]
fn malformed_and_noncanonical_encodings_are_rejected() {
    let mut bytes = smoke_image();
    let type_start = bytes
        .windows(4)
        .position(|window| window == b"(--)")
        .expect("type");
    bytes[type_start + 3] = b' ';
    assert_eq!(decode(&bytes), Err(VmError::InvalidWordType));

    let mut bytes = smoke_image();
    let literal = bytes
        .iter()
        .position(|byte| *byte == 0)
        .expect("literal opcode");
    bytes.splice(literal + 2..literal + 3, [0x80, 0x00]);
    assert_eq!(decode(&bytes), Err(VmError::NonCanonicalLeb128));
}
