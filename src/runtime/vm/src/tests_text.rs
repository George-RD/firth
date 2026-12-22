// The text primitives (`Text`, tag 4) and the portable text form. Every
// expected value is written out by hand: `héllo` is the six UTF-8 bytes
// 68 c3 a9 6c 6c 6f, so its length is 6 and its byte 2 is 0xa9 = 169.

fn text(bytes: &[u8]) -> Value {
    Value::PrimitiveValue {
        tag: TEXT_TAG,
        bytes: bytes.to_vec(),
    }
}

fn int_seq(values: &[i64]) -> Value {
    Value::PrimitiveValue {
        tag: SEQ_INT_TAG,
        bytes: values
            .iter()
            .flat_map(|value| value.to_le_bytes())
            .collect(),
    }
}

/// Pushes `operands` as literals, then runs one primitive.
fn run_text_primitive(operands: &[Value], name: &str) -> Result<Vec<Value>, VmError> {
    let mut code: Vec<Instruction> = operands
        .iter()
        .map(|value| instruction(Op::PushLiteral, Some(Operand::Literal(value.clone()))))
        .collect();
    code.push(instruction(Op::Prim, Some(Operand::Primitive(key(name)))));
    execute(&test_image(vec![word("main", code)]))
}

const HELLO: &[u8] = &[0x68, 0xc3, 0xa9, 0x6c, 0x6c, 0x6f];

#[test]
fn text_len_counts_bytes_not_characters() {
    assert_eq!(
        run_text_primitive(&[text(HELLO)], "text.len"),
        Ok(vec![Value::Int(6)])
    );
    assert_eq!(
        run_text_primitive(&[text(b"")], "text.len"),
        Ok(vec![Value::Int(0)])
    );
}

#[test]
fn text_at_reads_an_unsigned_byte_and_faults_outside_the_text() {
    assert_eq!(
        run_text_primitive(&[text(HELLO), Value::Int(2)], "text.at"),
        Ok(vec![Value::Int(169)])
    );
    assert_eq!(
        run_text_primitive(&[text(HELLO), Value::Int(0)], "text.at"),
        Ok(vec![Value::Int(104)])
    );
    assert_eq!(
        run_text_primitive(&[text(&[255]), Value::Int(0)], "text.at"),
        Ok(vec![Value::Int(255)])
    );
    for index in [6, -1, i64::MAX, i64::MIN] {
        assert_eq!(
            run_text_primitive(&[text(HELLO), Value::Int(index)], "text.at"),
            Err(VmError::PrimitiveFault),
            "index {index}"
        );
    }
}

#[test]
fn text_slice_takes_a_half_open_range_and_faults_unless_it_is_in_order() {
    let slice = |start, end| {
        run_text_primitive(
            &[text(HELLO), Value::Int(start), Value::Int(end)],
            "text.slice",
        )
    };
    assert_eq!(slice(1, 3), Ok(vec![text(&[0xc3, 0xa9])]));
    assert_eq!(slice(0, 6), Ok(vec![text(HELLO)]));
    assert_eq!(slice(6, 6), Ok(vec![text(b"")]));
    assert_eq!(slice(2, 2), Ok(vec![text(b"")]));
    for (start, end) in [
        (3, 1),
        (-1, 2),
        (0, 7),
        (7, 7),
        (0, i64::MAX),
        (i64::MIN, 0),
    ] {
        assert_eq!(
            slice(start, end),
            Err(VmError::PrimitiveFault),
            "{start}..{end}"
        );
    }
}

#[test]
fn text_concat_puts_the_lower_operand_first() {
    assert_eq!(
        run_text_primitive(&[text(b"hi"), text(b"!")], "text.concat"),
        Ok(vec![text(b"hi!")])
    );
    assert_eq!(
        run_text_primitive(&[text(b""), text(b"")], "text.concat"),
        Ok(vec![text(b"")])
    );
}

#[test]
fn text_eq_and_lt_compare_bytes_as_unsigned_values() {
    let compare =
        |left: &[u8], right: &[u8], name| run_text_primitive(&[text(left), text(right)], name);
    assert_eq!(
        compare(b"abc", b"abc", "eq[Text]"),
        Ok(vec![Value::Bool(true)])
    );
    assert_eq!(
        compare(b"abc", b"abd", "eq[Text]"),
        Ok(vec![Value::Bool(false)])
    );
    assert_eq!(
        compare(b"ab", b"abc", "eq[Text]"),
        Ok(vec![Value::Bool(false)])
    );
    // A proper prefix comes first; the longer text is not below it.
    assert_eq!(
        compare(b"ab", b"abc", "text.lt"),
        Ok(vec![Value::Bool(true)])
    );
    assert_eq!(
        compare(b"abc", b"ab", "text.lt"),
        Ok(vec![Value::Bool(false)])
    );
    assert_eq!(compare(b"", b"a", "text.lt"), Ok(vec![Value::Bool(true)]));
    assert_eq!(compare(b"a", b"a", "text.lt"), Ok(vec![Value::Bool(false)]));
    // 127 is below 128: a signed comparison would put 128 (-128) first.
    assert_eq!(
        compare(&[127], &[128], "text.lt"),
        Ok(vec![Value::Bool(true)])
    );
    assert_eq!(
        compare(&[128], &[127], "text.lt"),
        Ok(vec![Value::Bool(false)])
    );
    assert_eq!(
        compare(b"b", b"ab", "text.lt"),
        Ok(vec![Value::Bool(false)])
    );
}

#[test]
fn text_round_trips_through_its_bytes_and_wrong_bytes_fault() {
    assert_eq!(
        run_text_primitive(&[text(&[0, 255])], "text.to-bytes"),
        Ok(vec![int_seq(&[0, 255])])
    );
    assert_eq!(
        run_text_primitive(&[text(HELLO)], "text.to-bytes"),
        Ok(vec![int_seq(&[104, 195, 169, 108, 108, 111])])
    );
    assert_eq!(
        run_text_primitive(&[int_seq(&[104, 105])], "text.from-bytes"),
        Ok(vec![text(b"hi")])
    );
    assert_eq!(
        run_text_primitive(&[int_seq(&[])], "text.from-bytes"),
        Ok(vec![text(b"")])
    );
    for bad in [256, -1, i64::MIN, i64::MAX] {
        assert_eq!(
            run_text_primitive(&[int_seq(&[104, bad])], "text.from-bytes"),
            Err(VmError::PrimitiveFault),
            "byte {bad}"
        );
    }
}

#[test]
fn a_text_primitive_refuses_an_operand_of_another_kind() {
    assert_eq!(
        run_text_primitive(&[int_seq(&[1])], "text.len"),
        Err(VmError::TypeFault)
    );
    assert_eq!(
        run_text_primitive(&[text(b"a"), text(b"b")], "text.at"),
        Err(VmError::TypeFault)
    );
    assert_eq!(
        run_text_primitive(&[text(b"a")], "text.from-bytes"),
        Err(VmError::TypeFault)
    );
}

#[test]
fn every_byte_string_is_a_text_literal() {
    for bytes in [
        vec![],
        vec![0xff, 0xfe],
        HELLO.to_vec(),
        vec![0xed, 0xa0, 0x80],
    ] {
        let image = test_image(vec![word(
            "main",
            vec![instruction(
                Op::PushLiteral,
                Some(Operand::Literal(text(&bytes))),
            )],
        )]);
        assert_eq!(execute(&image), Ok(vec![text(&bytes)]));
    }
}

fn text_request(initial: &str) -> String {
    adapter_request("main", "[]", 8).replace("\"initial_stack\":[]", &{
        let mut member = String::from(
            "\"initial_stack\":[{\"kind\":\"literal\",\"literal\":{\"type\":\"text\",\"value\":",
        );
        member.push_str(initial);
        member.push_str("}}]");
        member
    })
}

fn text_result(initial: &str) -> Json {
    let response = response_of(&text_request(initial));
    assert_eq!(member_str(&response, "status"), "success");
    let Some(Json::Array(stack)) = response.member("stack") else {
        panic!("a stack")
    };
    assert_eq!(stack.len(), 1);
    let Some(literal) = stack[0].member("literal") else {
        panic!("a literal")
    };
    assert_eq!(member_str(literal, "type"), "text");
    literal.member("value").expect("a value").clone()
}

#[test]
fn portable_text_is_a_string_when_utf8_and_a_byte_list_otherwise() {
    // Valid UTF-8 goes in and comes back as a string, escaped or not.
    assert_eq!(
        text_result("\"h\\u00e9llo\""),
        Json::Str(String::from("h\u{e9}llo"))
    );
    assert_eq!(
        text_result("\"\u{1F600}\""),
        Json::Str(String::from("\u{1F600}"))
    );
    assert_eq!(text_result("\"\""), Json::Str(String::new()));
    // Bytes that are UTF-8 are reported as the string they spell.
    assert_eq!(
        text_result("{\"bytes\":[104,105]}"),
        Json::Str(String::from("hi"))
    );
    // Bytes that are not UTF-8 (a lone continuation byte, an encoded
    // surrogate) are reported as the same list of bytes.
    assert_eq!(
        text_result("{\"bytes\":[255,0]}"),
        parse_json("{\"bytes\":[255,0]}").unwrap()
    );
    assert_eq!(
        text_result("{\"bytes\":[237,160,128]}"),
        parse_json("{\"bytes\":[237,160,128]}").unwrap()
    );
    for (bad, code) in [
        ("{\"bytes\":[256]}", "invalid-request"),
        ("{\"bytes\":[-1]}", "invalid-request"),
        ("{\"bytes\":[1],\"extra\":1}", "invalid-request"),
        ("7", "invalid-request"),
        ("\"\\ud800\"", "malformed-json"),
    ] {
        let error = vm_run(&text_request(bad)).expect_err(bad);
        assert_eq!(error.code, code, "{bad}");
    }
}
