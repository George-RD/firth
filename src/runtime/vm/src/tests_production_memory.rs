// The production executor where an allocation fails (`memory.rs`): it reports
// the stack as it was before the instruction. The stacks are written by hand.

/// Runs `main` once for each allocation that can fail, from the first on, and
/// gives the reports of the runs that ended so.
fn failing_each(image: &Image, stack: &[Value]) -> Vec<ProductionReport> {
    let program = ProductionProgram::load(image, &default_registry()).expect("a sound program");
    let mut failed = Vec::new();
    for count in 0..100 {
        ALLOCATIONS_LEFT.with(|left| left.set(Some(count)));
        let report = program.run("main", stack.to_vec(), ProductionLimits::default());
        let unused = ALLOCATIONS_LEFT.with(|left| left.replace(None));
        if unused.is_some() {
            assert_eq!(report.status, ProductionStatus::Complete);
            return failed;
        }
        failed.push(report);
    }
    panic!("more than 100 allocations");
}

/// Where a run ended for want of memory, if it did.
fn out_of_memory_at(report: &ProductionReport) -> Option<usize> {
    match &report.status {
        ProductionStatus::Trap {
            error: VmError::AllocationFailure,
            location,
        } => location.as_ref().map(|location| location.pc),
        status => panic!("ended with {status:?}"),
    }
}

/// Checks that some allocation of the instruction at `pc` can fail, and that
/// `before` is then the stack. Gives the reports.
fn keeps_operands(
    name: &str,
    image: &Image,
    stack: &[Value],
    pc: usize,
    before: &[Value],
) -> Vec<ProductionReport> {
    let failed: Vec<_> = failing_each(image, stack)
        .into_iter()
        .filter(|report| out_of_memory_at(report) == Some(pc))
        .collect();
    assert!(!failed.is_empty(), "{name}: nothing fails at {pc}");
    for report in &failed {
        assert_eq!(report.stack, before, "{name}");
    }
    failed
}

#[test]
fn an_instruction_without_memory_leaves_its_operands() {
    let quoted = |value| {
        Value::quotation(Quotation {
            code: vec![push_capture(0)],
            captures: vec![Value::Int(value)],
            consumed: vec![false],
        })
    };
    let literal = |value| {
        Value::quotation(Quotation {
            code: vec![instruction(
                Op::PushLiteral,
                Some(Operand::Literal(Value::Int(value))),
            )],
            captures: Vec::new(),
            consumed: Vec::new(),
        })
    };
    let push = |value: Value| match value {
        Value::Quotation(quotation) => instruction(
            Op::PushQuote,
            Some(Operand::Quote(quotation.into_quotation())),
        ),
        value => instruction(Op::PushLiteral, Some(Operand::Literal(value))),
    };
    let shared = keeps_operands(
        "a shared quotation",
        &production_image(&[("main", "pushi:7 pushi:1 quote dup compose")]),
        &[],
        4,
        &[Value::Int(7), quoted(1), quoted(1)],
    );
    let literals = keeps_operands(
        "two literals",
        &main_image(vec![
            push(literal(1)),
            push(literal(2)),
            instruction(Op::Compose, None),
        ]),
        &[],
        2,
        &[literal(1), literal(2)],
    );
    // A `compose` that did not happen is not charged: only those before it are.
    for (failed, steps) in [(shared, 4), (literals, 2)] {
        for report in failed {
            assert_eq!((report.cost.kernel, report.fault_kernel), (steps, 0));
        }
    }
    // Two lists of a list each, so what is left of the outer ones is noted.
    let lists = |last: i64| {
        let list = |item| {
            seq_of(
                DataType::Seq(Arc::new(DataType::Int)),
                vec![seq_int(&[item])],
            )
        };
        let element = DataType::Seq(Arc::new(DataType::Seq(Arc::new(DataType::Int))));
        seq_of(element, vec![list(1), list(last)])
    };
    keeps_operands(
        "eq",
        &production_image(&[("main", "prim:eq[Seq(Seq(Seq(Int)))]")]),
        &[Value::Int(7), lists(2), lists(3)],
        0,
        &[Value::Int(7), lists(2), lists(3)],
    );
    // Two lists, each of which can fail to grow and then when it is counted: that of
    // the fields, and the one in which the primitive's inputs are kept.
    let image = node_image(&[("main", "prim:node.make[Pair(Text,@Tree),0]")]);
    let fields = vec![
        text(b"n"),
        node("Chain", 0, Vec::new()),
        seq_of(named("Tree"), Vec::new()),
    ];
    assert_eq!(
        keeps_operands("node.make", &image, &fields, 0, &fields).len(),
        4
    );
}

/// `execute_production` and `execute_production_world` do not write out the
/// stack of a run that memory ended, whichever allocation failed.
#[test]
fn a_run_without_memory_reports_no_stack() {
    let registry = default_registry();
    let limits = ProductionLimits::default();
    let image = production_image(&[("main", "pushi:7 pushi:1 quote dup compose")]);
    let mut ended = 0;
    for count in 0..10 {
        ALLOCATIONS_LEFT.with(|left| left.set(Some(count)));
        let report = execute_production(&image, "main", Vec::new(), &registry, limits);
        if ALLOCATIONS_LEFT.with(|left| left.replace(None)).is_none() {
            let _ = out_of_memory_at(&report);
            assert_eq!(report.stack, []);
            ended += 1;
        }
    }
    assert!(ended > 0);

    /// A host that has no memory for its output.
    struct Full;
    impl Host for Full {
        fn read_line(&mut self, _: &mut Vec<u8>) -> Result<bool, HostError> {
            Ok(false)
        }
        fn read_all(&mut self, _: &mut Vec<u8>) -> Result<(), HostError> {
            Ok(())
        }
        fn write(&mut self, _: Stream, _: &[u8]) -> Result<(), HostError> {
            Err(HostError::Allocation)
        }
        fn arg_count(&self) -> u64 {
            0
        }
        fn arg(&self, _: u64) -> Option<&[u8]> {
            None
        }
        fn read_file(&mut self, _: &[u8], _: &mut Vec<u8>) -> Result<bool, HostError> {
            Ok(false)
        }
        fn write_file(&mut self, _: &[u8], _: &[u8]) -> Result<bool, HostError> {
            Ok(false)
        }
        fn finish(&mut self) -> Result<(), HostError> {
            Ok(())
        }
    }
    let image = main_image(vec![push_text(b"a"), prim("io.write-out")]);
    let report = execute_production_world(&image, "main", &registry, limits, &mut Full);
    assert!(matches!(
        report.status,
        ProductionStatus::Trap {
            error: VmError::HostError(HostError::Allocation),
            ..
        }
    ));
    assert_eq!(report.stack, []);
}

/// A program ends with the `World` and at most an `Int`. Another stack is not
/// written out for `firth-vm exec`, which only says that the image is unsound.
#[test]
fn only_a_programs_final_stack_is_reported() {
    let registry = default_registry();
    let run = |code: Vec<Instruction>| {
        let limits = ProductionLimits::default();
        let mut host = ScriptedHost::default();
        execute_production_program(&main_image(code), "main", &registry, limits, &mut host).stack
    };
    let int = |value| instruction(Op::PushLiteral, Some(Operand::Literal(Value::Int(value))));
    assert_eq!(run(vec![]), [Value::World]);
    assert_eq!(run(vec![int(3)]), [Value::World, Value::Int(3)]);
    assert_eq!(run(vec![push_text(b"a")]), []);
    assert_eq!(run(vec![int(3), int(4)]), []);
}

/// Values inside values are dropped with room for the shorter list only, and
/// with none where nothing is inside them.
#[test]
fn a_dropped_list_is_not_copied() {
    let nested = |value: &Vec<u8>| !value.is_empty();
    let list = |count: usize| {
        let mut list = Vec::new();
        list.resize(count, vec![1_u8]);
        list.shrink_to_fit();
        list
    };
    let mut inside = list(1000);
    let place = inside.as_ptr();
    let mut pending = Vec::new();
    queue_dropped(&mut pending, &mut inside, nested);
    assert_eq!((pending.len(), pending.as_ptr()), (1000, place));
    assert!(inside.is_empty());
    // A list with something before it still to do.
    let mut inside = list(1000);
    let mut pending = list(1);
    queue_dropped(&mut pending, &mut inside, nested);
    assert_eq!((pending.len(), inside.capacity()), (1001, 1));
    let mut pending = Vec::new();
    queue_dropped(&mut pending, &mut vec![Vec::new(); 1000], nested);
    assert_eq!(pending.capacity(), 0);
}
