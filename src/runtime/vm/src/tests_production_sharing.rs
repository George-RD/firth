// Shared values in the production executor: that sharing cannot be observed
// (a value copied and then changed leaves its copies as they were), and that
// it copies bytes only where a shared value is written to. Results and byte
// counts are written from the design, not taken from a run.

/// A quotation that calls the quotation it captures, which has the body
/// `inner` and owns a linear value.
fn nested_linear(inner: Vec<Instruction>) -> Quotation {
    Quotation {
        code: vec![push_capture(0), instruction(Op::Call, None)],
        captures: vec![Value::quotation(linear_quote(inner))],
        consumed: vec![false],
    }
}

/// Programs that copy a value, change one copy and leave both on the stack.
/// They are part of `production_corpus`, so each also runs on the conformance
/// executor, which shares nothing.
fn sharing_corpus() -> Vec<ProductionCase> {
    let of = |name: &str, main: &str, stack: Vec<Value>, expected: Vec<Value>| {
        case(name, &[("main", main)], stack, Some(expected))
    };
    let ints = || vec![seq_int(&[1, 2])];
    let mut cases = vec![
        of(
            "shared-set",
            "dup pushi:0 pushi:9 prim:seq.set[Int]",
            ints(),
            vec![seq_int(&[1, 2]), seq_int(&[9, 2])],
        ),
        // The lower copy is changed and the upper one kept.
        of(
            "shared-set-below",
            "dup swap pushi:1 pushi:9 prim:seq.set[Int]",
            ints(),
            vec![seq_int(&[1, 2]), seq_int(&[1, 9])],
        ),
        of(
            "shared-push",
            "dup pushi:3 prim:seq.push[Int] pick:1 pushi:4 prim:seq.push[Int]",
            ints(),
            vec![seq_int(&[1, 2]), seq_int(&[1, 2, 3]), seq_int(&[1, 2, 4])],
        ),
        of(
            "shared-bools",
            "dup pushi:0 pushb:true prim:seq.set[Bool] pick:1 pushb:true prim:seq.push[Bool]",
            vec![seq_bool(&[false])],
            vec![
                seq_bool(&[false]),
                seq_bool(&[true]),
                seq_bool(&[false, true]),
            ],
        ),
        of(
            "shared-concat",
            "dup pushv:text:21 prim:text.concat pick:1 pick:2 prim:text.concat",
            vec![text(b"ab")],
            vec![text(b"ab"), text(b"ab!"), text(b"abab")],
        ),
        of(
            "shared-slice",
            "dup pushi:1 pushi:2 prim:text.slice pick:1 pushi:0 pushi:1 prim:text.slice",
            vec![text(b"ab")],
            vec![text(b"ab"), text(b"b"), text(b"a")],
        ),
        // One quotation called twice: the capture it writes to is as it was
        // the second time.
        of(
            "shared-capture",
            "quote pushq:[ pushi:5 prim:seq.push[Int] ] compose dup call swap call",
            ints(),
            vec![seq_int(&[1, 2, 5]), seq_int(&[1, 2, 5])],
        ),
        // A copy of a quotation, extended: the other still ends where it did.
        of(
            "shared-compose",
            "quote dup pushq:[ pushi:5 prim:seq.push[Int] ] compose call swap call",
            ints(),
            vec![seq_int(&[1, 2, 5]), seq_int(&[1, 2])],
        ),
    ];
    // A literal is written to each time round and is the same the next time.
    cases.push(case(
        "shared-literal",
        &[
            ("main", "word:make word:make"),
            (
                "make",
                "pushv:data:04000102 pushi:0 pushi:9 prim:seq.set[Int] \
                 pushi:4 prim:seq.push[Int] pushv:data:04000102",
            ),
        ],
        vec![],
        Some(vec![
            seq_int(&[9, 4]),
            seq_int(&[1]),
            seq_int(&[9, 4]),
            seq_int(&[1]),
        ]),
    ));
    // Both branches capture the sequence, and the caller keeps it as well.
    cases.push(case(
        "shared-if",
        &[(
            "main",
            "dup pushb:true pick:1 quote \
             pushq:[ pushi:0 pushi:9 prim:seq.set[Int] ] compose \
             roll:2 quote pushq:[ ] compose if",
        )],
        ints(),
        Some(vec![seq_int(&[1, 2]), seq_int(&[9, 2])]),
    ));
    // A copy that `dip` has set aside stays as it was.
    cases.push(of(
        "shared-dip",
        "dup pushq:[ pushi:0 pushi:9 prim:seq.set[Int] ] dip",
        vec![seq_int(&[1])],
        vec![seq_int(&[9]), seq_int(&[1])],
    ));
    // A capture is read, the copy written to, and the capture read again.
    cases.push(raw_case(
        "shared-capture-reread",
        main_image(vec![
            instruction(
                Op::PushQuote,
                Some(Operand::Quote(Quotation {
                    code: vec![
                        push_capture(0),
                        i_(0),
                        i_(9),
                        p_("seq.set[Int]"),
                        push_capture(0),
                    ],
                    captures: vec![seq_int(&[1])],
                    consumed: vec![false],
                })),
            ),
            instruction(Op::Call, None),
        ]),
        vec![],
        vec![seq_int(&[9]), seq_int(&[1])],
    ));
    // A linear value owned by a quotation that a literal, or a quotation of
    // the initial stack, captures. It is moved out once, and left on the
    // stack, which is a fault at the end of the run; a second read of it is
    // a fault where it stands.
    for (name, literal) in [("literal", true), ("initial", false)] {
        let quote = |reads: usize| nested_linear(vec![push_capture(0); reads]);
        let build = |reads: usize| {
            let (mut code, mut stack) = (vec![instruction(Op::Call, None), i_(1)], vec![]);
            if literal {
                code.insert(
                    0,
                    instruction(Op::PushQuote, Some(Operand::Quote(quote(reads)))),
                );
            } else {
                stack.push(Value::quotation(quote(reads)));
            }
            raw_case(
                &alloc::format!("nested-linear-{name}-{reads}"),
                main_image(code),
                stack,
                vec![],
            )
            .traps("resource-fault")
        };
        cases.push(build(1).leaving(vec![linear(), Value::Int(1)]));
        cases.push(build(2).at("main", 1).leaving(vec![linear()]));
    }
    // A fault after a shared value was taken leaves it on the stack.
    cases.push(
        case(
            "shared-set-out-of-range",
            &[("main", "dup pushi:2 pushi:9 prim:seq.set[Int]")],
            ints(),
            None,
        )
        .traps("primitive-fault")
        .at("main", 3)
        .leaving(vec![
            seq_int(&[1, 2]),
            seq_int(&[1, 2]),
            Value::Int(2),
            Value::Int(9),
        ]),
    );
    cases.push(
        case(
            "shared-from-bytes-fault",
            &[("main", "dup prim:text.from-bytes")],
            vec![seq_int(&[1, 256])],
            None,
        )
        .traps("primitive-fault")
        .at("main", 1)
        .leaving(vec![seq_int(&[1, 256]), seq_int(&[1, 256])]),
    );
    for n in [0, 1, 2, 9] {
        let reversed: Vec<i64> = (0..n).rev().collect();
        cases.push(case(
            "compiled-sort",
            bench::COMPILED_SORT,
            vec![seq_int(&reversed)],
            Some(vec![seq_int(&bench::expected_sorted(n))]),
        ));
    }
    for n in [2, 30, 200] {
        cases.push(case(
            "compiled-sieve",
            bench::COMPILED_SIEVE,
            vec![Value::Int(n)],
            Some(vec![Value::Int(bench::expected_prime_count(n))]),
        ));
    }
    cases
}

/// The bytes a run of `words` over `stack` copies, with the final stack
/// checked.
fn copied_running(
    words: &[(&str, &str)],
    stack: Vec<Value>,
    expected: &[Value],
    mutant: Option<ProductionMutant>,
) -> u64 {
    let program =
        ProductionProgram::load(&production_image(words), &default_registry()).expect("loads");
    let report = program.run_configured("main", stack, ProductionLimits::default(), None, mutant);
    assert_eq!(report.status, ProductionStatus::Complete);
    assert!(report.stack == expected, "wrong result");
    report.copied_bytes
}

/// `lp`: `xs k -- xs'`, `write` applied k times. As in a compiled program,
/// `if` captures the sequence in both branches.
fn loop_through_if(write: &str) -> String {
    alloc::format!(
        "dup pushi:0 prim:cmp.gt pick:2 quote roll:2 quote compose \
         pushq:[ pushi:1 prim:int.sub swap {write} swap word:lp ] compose \
         roll:2 quote pushq:[ ] compose if"
    )
}

/// The compiled examples at three sizes each, with the bytes they copy.
fn copies_of_programs(mutant: Option<ProductionMutant>) -> Vec<(String, i64, u64)> {
    let mut counts = Vec::new();
    let mut count = |name: &str, n: i64, words: &[(&str, &str)], stack, expected: Value| {
        let copied = copied_running(words, stack, &[expected], mutant);
        counts.push((String::from(name), n, copied));
    };
    for n in [100, 1_000, 5_000] {
        count(
            "sieve",
            n,
            bench::COMPILED_SIEVE,
            vec![Value::Int(n)],
            Value::Int(bench::expected_prime_count(n)),
        );
    }
    for n in [10, 40, 80] {
        let reversed: Vec<i64> = (0..n).rev().collect();
        count(
            "sort",
            n,
            bench::COMPILED_SORT,
            vec![seq_int(&reversed)],
            seq_int(&bench::expected_sorted(n)),
        );
    }
    counts
}

/// The compiled `sieve` and `sort` copy no byte of their sequences at any
/// size: a read shares, and the branch an `if` does not run is gone before
/// the other writes. With either defect planted, both programs copy, and more
/// at each size.
#[test]
fn compiled_sieve_and_sort_copy_nothing() {
    for (name, n, copied) in copies_of_programs(None) {
        assert_eq!(copied, 0, "{name} at {n}");
    }
    for mutant in [ProductionMutant::CopiedBytes, ProductionMutant::KeptBranch] {
        let counts = copies_of_programs(Some(mutant));
        for pair in counts.windows(2).filter(|pair| pair[0].0 == pair[1].0) {
            assert!(
                0 < pair[0].2 && pair[0].2 < pair[1].2,
                "{mutant:?} not detected: {pair:?}"
            );
        }
    }
}

/// `set` and `push` on a sequence that both branches of an `if` capture copy
/// nothing, at any size and with any number of turns.
#[test]
fn writes_through_an_if_copy_nothing() {
    const TURNS: i64 = 50;
    let run = |write: &str, size: usize, mutant| {
        let lp = loop_through_if(write);
        let mut expected = vec![5_i64; size];
        if write.contains("seq.push") {
            expected.extend([7; TURNS as usize]);
        } else {
            expected[0] = 7;
        }
        copied_running(
            &[("main", "word:lp"), ("lp", &lp)],
            vec![seq_int(&vec![5; size]), Value::Int(TURNS)],
            &[seq_int(&expected)],
            mutant,
        )
    };
    // With a branch kept, each of the 50 turns copies something. Up to 1,024 integers
    // are one block, and all are copied. 10,000 are nine leaves and 784 in the last
    // block, and that block is copied, and with a write to item 0 its leaf.
    let set = [100, 1_000, 784 + 1_024].map(|integers| 50 * integers);
    // The last block grows by one a turn: 0 + 1 + ... + 49 = 1,225. From 1,000 it is
    // full after 24 turns, so 1,000 to 1,024 are copied and then 1 to 25.
    let push = [50 * 100 + 1_225, 25 * 1_012 + 325, 50 * 784 + 1_225];
    for (write, kept) in [
        ("pushi:0 pushi:7 prim:seq.set[Int]", set),
        ("pushi:7 prim:seq.push[Int]", push),
    ] {
        for (size, integers) in [100, 1_000, 10_000].into_iter().zip(kept) {
            assert_eq!(run(write, size, None), 0, "{write} at {size}");
            let copied = run(write, size, Some(ProductionMutant::KeptBranch));
            assert_eq!(
                copied,
                8 * integers,
                "{write} at {size}, with a branch kept"
            );
        }
    }
}

/// Every read of a value the program keeps copies nothing, at any size.
#[test]
fn reads_of_a_kept_value_copy_nothing() {
    for size in [1_000_usize, 10_000, 100_000] {
        let n = size as i64;
        let ints = seq_int(&vec![5; size]);
        let bools = seq_bool(&vec![true; size]);
        let chars = text(&vec![b'a'; size]);
        for (code, value, result) in [
            ("dup prim:seq.len[Int]", &ints, Value::Int(n)),
            ("dup pushi:3 prim:seq.at[Int]", &ints, Value::Int(5)),
            ("dup prim:seq.len[Bool]", &bools, Value::Int(n)),
            ("dup pushi:3 prim:seq.at[Bool]", &bools, Value::Bool(true)),
            ("dup prim:text.len", &chars, Value::Int(n)),
            ("dup pushi:3 prim:text.at", &chars, Value::Int(97)),
            ("dup dup prim:eq[Text]", &chars, Value::Bool(true)),
            ("dup dup prim:text.lt", &chars, Value::Bool(false)),
            ("dup quote call prim:text.len", &chars, Value::Int(n)),
        ] {
            let run = |mutant| {
                copied_running(
                    &[("main", code)],
                    vec![value.clone()],
                    &[value.clone(), result.clone()],
                    mutant,
                )
            };
            assert_eq!(run(None), 0, "{code} at {size}");
            assert!(
                run(Some(ProductionMutant::CopiedBytes)) >= size as u64,
                "a copying read is not detected: {code}"
            );
        }
    }
}

/// If a quotation that owns a linear value were ever shared, reading the
/// value would stop the run where it stands, not go on with a second one.
#[test]
fn a_shared_linear_capture_is_never_copied() {
    let program = ProductionProgram::load(
        &main_image(vec![
            instruction(
                Op::PushQuote,
                Some(Operand::Quote(nested_linear(vec![push_capture(0); 2]))),
            ),
            instruction(Op::Call, None),
        ]),
        &default_registry(),
    )
    .expect("loads");
    let run = |mutant| {
        program.run_configured(
            "main",
            Vec::new(),
            ProductionLimits::default(),
            None,
            mutant,
        )
    };
    assert_eq!(run(None).stack, [linear()]);
    let shared = run(Some(ProductionMutant::ShallowLiteral));
    assert!(matches!(
        shared.status,
        ProductionStatus::Trap {
            error: VmError::ResourceFault,
            location: Some(_),
        }
    ));
    assert_eq!(shared.stack, []);
}

/// When the bytes of a shared value cannot be copied, the write to it is an
/// allocation failure that is not charged, and the stack is as it was before
/// it. The instructions before the primitive cost one each.
#[test]
fn a_write_whose_copy_fails_leaves_its_inputs() {
    let int = Value::Int;
    let run = |code: &str, value: &Value, mutant| {
        let program =
            ProductionProgram::load(&production_image(&[("main", code)]), &default_registry())
                .expect("loads");
        NO_MEMORY.with(|failing| failing.set(true));
        let report = program.run_configured(
            "main",
            vec![value.clone()],
            ProductionLimits::default(),
            None,
            mutant,
        );
        NO_MEMORY.with(|failing| failing.set(false));
        report
    };
    for (code, value, operands) in [
        (
            "dup pushi:0 pushi:9 prim:seq.set[Int]",
            seq_int(&[1, 2]),
            vec![int(0), int(9)],
        ),
        (
            "dup pushi:9 prim:seq.push[Int]",
            seq_int(&[1, 2]),
            vec![int(9)],
        ),
        (
            "dup pushv:text:21 prim:text.concat",
            text(b"ab"),
            vec![text(b"!")],
        ),
        (
            "dup pushi:0 pushi:1 prim:text.slice",
            text(b"ab"),
            vec![int(0), int(1)],
        ),
    ] {
        let steps = 1 + operands.len();
        let mut stack = vec![value.clone(), value.clone()];
        stack.extend(operands);
        let report = run(code, &value, None);
        let ProductionStatus::Trap {
            error: VmError::AllocationFailure,
            location: Some(location),
        } = &report.status
        else {
            panic!("{code}: {:?}", report.status);
        };
        assert_eq!(location.pc, steps, "{code}");
        assert_eq!(report.stack, stack, "{code}");
        assert_eq!(report.cost.steps, steps as u64, "{code}");
        assert_eq!(report.cost.kernel, steps as u64, "{code}");
        assert_eq!(report.cost.primitives, 0, "{code}");
        let lost = run(code, &value, Some(ProductionMutant::LostInputs));
        assert_ne!(lost.stack, stack, "lost inputs are not detected: {code}");
    }
}

/// `copied_bytes` counts each copy the design makes. A 10-element sequence is
/// 80 bytes. Writing to a literal copies it once, since the program keeps the
/// literal, and writing again to the result does not. The captures of a literal
/// quotation are the program's in the same way, so writing to each of two
/// reads of one copies it twice.
#[test]
fn copied_bytes_counts_the_writes_to_shared_values() {
    let sequence = seq_int(&(0..10).collect::<Vec<_>>());
    let set = || {
        [
            instruction(Op::PushLiteral, Some(Operand::Literal(Value::Int(0)))),
            instruction(Op::PushLiteral, Some(Operand::Literal(Value::Int(9)))),
            instruction(
                Op::Prim,
                Some(Operand::Primitive(PrimKey::Seq(SeqOp::Set, DataType::Int))),
            ),
        ]
    };
    let mut written = (0..10).collect::<Vec<_>>();
    written[0] = 9;
    let written = seq_int(&written);
    let run = |code: Vec<Instruction>, expected: &[&Value]| {
        let report = execute_production(
            &main_image(code),
            "main",
            Vec::new(),
            &default_registry(),
            ProductionLimits::default(),
        );
        assert_eq!(report.status, ProductionStatus::Complete);
        assert_eq!(report.stack.iter().collect::<Vec<_>>(), expected);
        report.copied_bytes
    };
    let literal = || instruction(Op::PushLiteral, Some(Operand::Literal(sequence.clone())));
    assert_eq!(
        run(
            vec![literal(), instruction(Op::Dup, None)],
            &[&sequence, &sequence]
        ),
        0
    );
    let mut twice = vec![literal()];
    twice.extend(set());
    twice.extend(set());
    assert_eq!(run(twice, &[&written]), 80);
    let mut body = vec![push_capture(0)];
    body.extend(set());
    body.push(push_capture(0));
    body.extend(set());
    let quoted = vec![
        instruction(
            Op::PushQuote,
            Some(Operand::Quote(Quotation {
                code: body,
                captures: vec![sequence.clone()],
                consumed: vec![false],
            })),
        ),
        instruction(Op::Call, None),
    ];
    assert_eq!(run(quoted, &[&written, &written]), 160);
}

/// A loaded program runs again from the same literals, whatever the run
/// before wrote.
#[test]
fn a_run_does_not_change_the_program() {
    let program = ProductionProgram::load(
        &production_image(&[("main", "pushv:text:6162 pushv:text:21 prim:text.concat")]),
        &default_registry(),
    )
    .expect("loads");
    for _ in 0..2 {
        let report = program.run("main", Vec::new(), ProductionLimits::default());
        assert_eq!(report.stack, vec![text(b"ab!")]);
    }
}

/// A handler outside the default registry gets the bytes it pops as its own:
/// it may change them, and when it then fails the stack is as it was.
#[test]
fn an_unknown_handler_cannot_change_a_shared_value() {
    fn spoil(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
        let Value::Text(mut bytes) = context.pop_value()? else {
            return Err(VmError::TypeFault);
        };
        Arc::make_mut(&mut bytes)[0] += 1;
        if bytes[0] == b'y' {
            return Err(VmError::PrimitiveFault);
        }
        context.push_value(seq_int(&[i64::from(bytes[0])]))
    }
    let mut registry = default_registry();
    for definition in &mut registry.definitions {
        if definition.key == PrimKey::Text(TextOp::ToBytes) {
            definition.body = PrimitiveBody::Pure(spoil);
        }
    }
    let run = |first: u8| {
        execute_production(
            &production_image(&[("main", "dup prim:text.to-bytes")]),
            "main",
            vec![text(&[first, b'!'])],
            &registry,
            ProductionLimits::default(),
        )
    };
    let done = run(b'a');
    assert_eq!(done.status, ProductionStatus::Complete);
    assert_eq!(done.stack, vec![text(b"a!"), seq_int(&[98])]);
    assert_eq!(done.copied_bytes, 2);
    let failed = run(b'x');
    assert!(matches!(
        failed.status,
        ProductionStatus::Trap {
            error: VmError::PrimitiveFault,
            ..
        }
    ));
    assert_eq!(failed.stack, vec![text(b"x!"), text(b"x!")]);
}
