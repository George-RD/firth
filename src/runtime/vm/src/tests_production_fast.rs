// The fast paths of the production executor (`production_fast.rs`): what each
// takes and what each leaves to the primitive's handler.

/// One primitive on operands that are already on the stack, with the result
/// or the trap written by hand from the primitive's specification.
fn fast_corpus() -> Vec<ProductionCase> {
    const MIN: i64 = i64::MIN;
    const MAX: i64 = i64::MAX;
    let int = Value::Int;
    let boolean = Value::Bool;
    let trees = |items: Vec<Value>| seq_of(named("Tree"), items);
    let chains = |items: Vec<Value>| seq_of(named("Chain"), items);
    let mut cases = Vec::new();
    let mut done = |key: &str, stack: Vec<Value>, result: Value| {
        let image = node_image(&[("main", &format!("prim:{key}"))]);
        cases.push(raw_case(key, image, stack, vec![result]));
    };
    for (key, left, right, result) in [
        ("int.add", MAX, -1, MAX - 1),
        ("int.sub", MIN, -1, MIN + 1),
        ("int.mul", -3, 5, -15),
        // Euclidean: the remainder is never negative.
        ("int.div", 7, 2, 3),
        ("int.div", -7, 2, -4),
        ("int.div", 7, -2, -3),
        ("int.div", -7, -2, 4),
        ("int.mod", 7, 2, 1),
        ("int.mod", -7, 2, 1),
        ("int.mod", 7, -2, 1),
        ("int.mod", -7, -2, 1),
        ("int.mod", MIN, -1, 0),
        ("int.mod", MIN, MAX, MAX - 1),
    ] {
        done(key, vec![int(left), int(right)], int(result));
    }
    for (key, below, same, above) in [
        ("cmp.lt", true, false, false),
        ("cmp.le", true, true, false),
        ("cmp.gt", false, false, true),
        ("cmp.ge", false, true, true),
        ("eq[Int]", false, true, false),
    ] {
        done(key, vec![int(MIN), int(MAX)], boolean(below));
        done(key, vec![int(-1), int(-1)], boolean(same));
        done(key, vec![int(1), int(0)], boolean(above));
    }
    for (left, right) in [(false, false), (false, true), (true, false), (true, true)] {
        let both = vec![boolean(left), boolean(right)];
        done("bool.and", both.clone(), boolean(left && right));
        done("bool.or", both, boolean(left || right));
        done("bool.not", vec![boolean(left)], boolean(!left));
    }
    done("text.len", vec![text(b"\xffab")], int(3));
    done("text.at", vec![text(b"\xffab"), int(0)], int(255));
    done("seq.len[Int]", vec![seq_int(&[4, 5])], int(2));
    done("seq.len[Bool]", vec![seq_bool(&[true])], int(1));
    done("seq.len[Text]", vec![seq_text(&[])], int(0));
    done("seq.len[@Tree]", vec![trees(vec![leaf()])], int(1));
    done("seq.at[Int]", vec![seq_int(&[4, 5]), int(1)], int(5));
    done("seq.at[Text]", vec![seq_text(&[b"a"]), int(0)], text(b"a"));
    done(
        "seq.at[@Tree]",
        vec![trees(vec![leaf(), many(1, vec![])]), int(1)],
        many(1, vec![]),
    );
    done("node.case[Tree]", vec![many(1, vec![])], int(1));
    done("node.get[Tree,1,0]", vec![many(66, vec![leaf()])], int(66));
    done("node.get[Side,1,0]", vec![side(1, 66)], int(66));
    done(
        "node.get[Tree,1,1]",
        vec![many(66, vec![leaf()])],
        trees(vec![leaf()]),
    );

    let mut faults = |key: &str, stack: Vec<Value>, code| {
        let image = node_image(&[("main", &format!("prim:{key}"))]);
        cases.push(
            raw_case(key, image, stack.clone(), vec![])
                .traps(code)
                .at("main", 0)
                .leaving(stack),
        );
    };
    for (key, left, right) in [
        ("int.add", MAX, 1),
        ("int.add", MIN, -1),
        ("int.sub", MIN, 1),
        ("int.sub", 0, MIN),
        ("int.mul", MIN, -1),
        ("int.mul", MAX, 2),
        ("int.div", MIN, -1),
        ("int.div", 1, 0),
        ("int.mod", 1, 0),
    ] {
        faults(key, vec![int(left), int(right)], "primitive-fault");
    }
    for key in [
        "int.add", "int.sub", "int.mul", "int.div", "int.mod", "cmp.lt", "cmp.le", "cmp.gt",
        "cmp.ge", "eq[Int]",
    ] {
        faults(key, vec![boolean(true), int(1)], "type-fault");
        faults(key, vec![int(1), boolean(true)], "type-fault");
        faults(key, vec![boolean(true), boolean(true)], "type-fault");
        faults(key, vec![int(1)], "stack-fault");
    }
    for key in ["bool.and", "bool.or"] {
        faults(key, vec![int(1), boolean(true)], "type-fault");
        faults(key, vec![boolean(true), int(1)], "type-fault");
        faults(key, vec![boolean(true)], "stack-fault");
    }
    faults("bool.not", vec![int(1)], "type-fault");
    faults("bool.not", vec![], "stack-fault");
    faults("text.len", vec![seq_int(&[1])], "type-fault");
    faults("text.at", vec![seq_int(&[1]), int(0)], "type-fault");
    for at in [-1, 1, MAX, MIN] {
        faults("text.at", vec![text(b"a"), int(at)], "primitive-fault");
        faults(
            "seq.at[Int]",
            vec![seq_int(&[1]), int(at)],
            "primitive-fault",
        );
        let texts = vec![seq_text(&[b"a"]), int(at)];
        faults("seq.at[Text]", texts, "primitive-fault");
    }
    // Sequences of another element type, empty ones too.
    for (key, value) in [
        ("seq.len[Int]", seq_bool(&[true])),
        ("seq.len[Bool]", seq_int(&[1])),
        ("seq.len[Text]", trees(vec![leaf()])),
        ("seq.len[@Tree]", chains(vec![])),
        ("seq.len[@Chain]", trees(vec![leaf()])),
        ("seq.len[Seq(Int)]", seq_int(&[1])),
        ("seq.len[Int]", text(b"a")),
    ] {
        faults(key, vec![value], "type-fault");
    }
    for (key, value) in [
        ("seq.at[Int]", seq_bool(&[true])),
        ("seq.at[@Tree]", chains(vec![chain(&[])])),
        ("seq.at[Text]", rows(&[&[1]])),
    ] {
        faults(key, vec![value, int(0)], "type-fault");
    }
    faults("seq.at[Int]", vec![text(b"a"), int(0)], "type-fault");
    // Another declared type, and another case of the same one.
    faults("node.case[Tree]", vec![chain(&[1])], "type-fault");
    faults("node.case[Chain]", vec![leaf()], "type-fault");
    faults("node.case[Tree]", vec![int(0)], "type-fault");
    faults("node.case[Tree]", vec![trees(vec![leaf()])], "type-fault");
    faults("node.get[Tree,1,0]", vec![chain(&[1])], "type-fault");
    faults("node.get[Tree,1,0]", vec![seq_int(&[1])], "type-fault");
    faults("node.get[Chain,1,0]", vec![many(1, vec![])], "type-fault");
    faults("node.get[Tree,1,0]", vec![leaf()], "primitive-fault");
    faults(
        "node.get[Tree,1,0]",
        vec![two(leaf(), leaf())],
        "primitive-fault",
    );
    // The other case has a field of the same type there.
    faults("node.get[Side,1,0]", vec![side(0, 66)], "primitive-fault");

    // Fused instructions inside a frame that another one has pushed, so that
    // each can be the one a frame limit stops.
    cases.push(case(
        "fused-dip-in-dip",
        &[(
            "main",
            "pushi:1 pushi:2 pushi:3 \
             pushq:[ pushq:[ pushi:1 prim:int.add ] dip prim:int.mul ] dip prim:int.sub",
        )],
        vec![],
        // (1 + 1) * 2 - 3
        Some(vec![int(1)]),
    ));
    cases.push(case(
        "fused-if-in-if",
        &[(
            "main",
            "pushb:true pushq:[ pushb:false pushq:[ pushi:1 ] pushq:[ pushi:5 ] if \
             pushi:2 prim:int.mul ] pushq:[ ] if pushi:3 prim:int.add",
        )],
        vec![],
        // 5 * 2 + 3
        Some(vec![int(13)]),
    ));
    cases
}

/// The primitives that fault on some operands of their own types.
const PARTIAL: [FastPrim; 8] = [
    FastPrim::Add,
    FastPrim::Sub,
    FastPrim::Mul,
    FastPrim::Div,
    FastPrim::Mod,
    FastPrim::TextAt,
    FastPrim::SeqAt,
    FastPrim::NodeGet,
];

const FAST_PRIMS: [FastPrim; 19] = [
    FastPrim::Add,
    FastPrim::Sub,
    FastPrim::Mul,
    FastPrim::Div,
    FastPrim::Mod,
    FastPrim::Lt,
    FastPrim::Le,
    FastPrim::Gt,
    FastPrim::Ge,
    FastPrim::EqInt,
    FastPrim::And,
    FastPrim::Or,
    FastPrim::Not,
    FastPrim::TextLen,
    FastPrim::TextAt,
    FastPrim::SeqLen,
    FastPrim::SeqAt,
    FastPrim::NodeCase,
    FastPrim::NodeGet,
];

/// What `counts` lacks: every fast path must have run, every one must have
/// been left for operands of another type and, where the primitive faults on
/// some of its own, for those. A primitive that fell back and then succeeded
/// is one the fast path should have taken.
fn fast_counts_missing(counts: &FastCounts) -> Vec<(FastPrim, &'static str)> {
    let seen = |op, outcome| counts.contains_key(&(op, outcome));
    let mut missing = Vec::new();
    for op in FAST_PRIMS {
        for outcome in ["fast", "type-fault"] {
            if !seen(op, outcome) {
                missing.push((op, outcome));
            }
        }
        if PARTIAL.contains(&op) && !seen(op, "primitive-fault") {
            missing.push((op, "primitive-fault"));
        }
        if seen(op, "done") {
            missing.push((op, "done"));
        }
    }
    missing
}

#[test]
fn the_corpus_runs_every_fast_path_and_every_way_out_of_it() {
    FAST_COUNTS.take();
    for case in fast_corpus() {
        assert_eq!(production_verdict(&case), Ok(Agreement::Agree));
    }
    let mut counts = FAST_COUNTS.take();
    assert_eq!(fast_counts_missing(&counts), vec![]);
    // The check itself: one arm that did not run, and one that should have.
    counts.remove(&(FastPrim::Mod, "primitive-fault"));
    counts.insert((FastPrim::Not, "done"), 1);
    assert_eq!(
        fast_counts_missing(&counts),
        vec![(FastPrim::Mod, "primitive-fault"), (FastPrim::Not, "done")]
    );
}

/// The longest run that the sweeps below repeat, which bounds their time.
const LONGEST_SWEPT: u64 = 200;

/// Calls `visit` with a run of each case short enough to sweep, and the steps
/// it takes. The run is given its limits, a mutant and the paths it is on.
fn swept(
    cases: &[ProductionCase],
    mut visit: impl FnMut(
        &ProductionCase,
        u64,
        &dyn Fn(ProductionLimits, Option<ProductionMutant>, Paths) -> ProductionReport,
    ),
) {
    for case in cases {
        let load = || ProductionProgram::load(&case.image, &default_registry());
        if load().is_err() {
            continue;
        }
        let programs = [Paths::Handlers, Paths::Fast, Paths::Fused]
            .map(|paths| load().expect("loads").on(paths));
        let run = |limits, mutant, paths: Paths| {
            let mut host = case.world.clone().map(ScriptedHost::new);
            let host = host.as_mut().map(|host| host as &mut dyn Host);
            let program = &programs[paths as usize];
            program.run_configured(&case.entry, case.stack.clone(), limits, host, mutant)
        };
        let steps = run(limits_for_fuel(LONGEST_SWEPT + 1), None, Paths::Handlers)
            .cost
            .steps;
        if steps <= LONGEST_SWEPT {
            visit(case, steps, &run);
        }
    }
}

/// The runs of `cases` that disagree with the conformance executor when both
/// stop after `limit` instructions, for every limit up to the length of the
/// run, and how many runs that was.
fn step_limit_sweep(
    cases: &[ProductionCase],
    mutant: Option<ProductionMutant>,
) -> (Vec<String>, u64) {
    let registry = default_registry();
    let (mut differ, mut runs) = (Vec::new(), 0);
    swept(cases, |case, steps, run| {
        for limit in 0..=steps {
            let mut host = case.world.clone().map(ScriptedHost::new);
            let conformance = conformance_diagnostic_entry(
                &case.image,
                &case.entry,
                case.stack.clone(),
                limit,
                &registry,
                None,
                host.as_mut().map(|host| host as &mut dyn Host),
                MAX_TRACE_EVENTS,
            );
            runs += 1;
            let production = run(limits_for_fuel(limit), mutant, Paths::Fused);
            if let Err(mismatch) = compare_production(&conformance, &production, false) {
                differ.push(format!("{} at {limit}: {mismatch}", case.name));
            }
        }
    });
    (differ, runs)
}

/// The runs of the corpus and of the fuzzer stop at few places. Here every
/// instruction of the corpus is one that a run stops before.
#[test]
fn every_step_limit_stops_both_executors_at_the_same_instruction() {
    let corpus = production_corpus();
    let (differ, runs) = step_limit_sweep(&corpus, None);
    assert!(differ.is_empty(), "{}", differ.join("\n"));
    assert!((2_000..50_000).contains(&runs), "{runs} runs");
    for mutant in [
        ProductionMutant::FastPastLimit,
        ProductionMutant::FusedPastLimit,
    ] {
        let (differ, _) = step_limit_sweep(&corpus, Some(mutant));
        assert!(!differ.is_empty(), "{mutant:?} was not detected");
    }
}

/// The runs that report something else than the same executor does running
/// every instruction by itself, for every frame limit and every stack limit
/// that stops the run, and how many runs that was. The conformance executor
/// has neither limit.
fn space_limit_sweep(
    cases: &[ProductionCase],
    mutant: Option<ProductionMutant>,
) -> (Vec<String>, u64) {
    let (mut differ, mut runs) = (Vec::new(), 0);
    swept(cases, |case, _, run| {
        for kind in [ProductionLimit::Frames, ProductionLimit::Stack] {
            for limit in 0.. {
                let mut limits = limits_for_fuel(LONGEST_SWEPT);
                match kind {
                    ProductionLimit::Frames => limits.max_frames = limit,
                    _ => limits.max_stack = limit,
                }
                let plain = run(limits, None, Paths::Handlers);
                runs += 1;
                if run(limits, mutant, Paths::Fused) != plain {
                    differ.push(format!("{} at {kind:?} {limit}", case.name));
                }
                if plain.status != ProductionStatus::Limit(kind) {
                    break;
                }
            }
        }
    });
    (differ, runs)
}

#[test]
fn every_frame_and_stack_limit_stops_fused_instructions_where_it_stops_plain_ones() {
    let corpus = production_corpus();
    let (differ, runs) = space_limit_sweep(&corpus, None);
    assert!(differ.is_empty(), "{}", differ.join("\n"));
    assert!((700..50_000).contains(&runs), "{runs} runs");
    for mutant in [ProductionMutant::FusedRoom, ProductionMutant::FusedFrames] {
        let (differ, _) = space_limit_sweep(&corpus, Some(mutant));
        assert!(!differ.is_empty(), "{mutant:?} was not detected");
    }
}

/// The three primitives of the program below in a registry that changes what
/// they do and cost: `int.add` subtracts, `int.sub` costs three and `int.mul`
/// nothing.
fn changed_registry() -> PrimitiveRegistry {
    fn subtract(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
        let right = context.pop_int()?;
        let left = context.pop_int()?;
        context.push_int(left - right)
    }
    let mut registry = default_registry();
    for definition in &mut registry.definitions {
        match definition.key {
            PrimKey::Int(IntOp::Add) => definition.body = PrimitiveBody::Pure(subtract),
            PrimKey::Int(IntOp::Sub) => definition.cost = 3,
            PrimKey::Int(IntOp::Mul) => definition.cost = 0,
            _ => {}
        }
    }
    registry
}

/// A primitive that the registry changes has no fast path, and is charged
/// what the registry says.
#[test]
fn a_primitive_of_another_registry_runs_its_own_handler_at_its_own_cost() {
    let image = production_image(&[
        (
            "main",
            "pushi:10 pushi:4 prim:int.add pushi:1 prim:int.sub pushi:7 prim:int.mul word:end",
        ),
        ("end", "dup drop"),
    ]);
    let registry = changed_registry();
    let program = ProductionProgram::load(&image, &registry).expect("loads");
    let limits = limits_for_fuel(100);
    let run = |mutant| program.run_configured("main", Vec::new(), limits, None, mutant);
    let report = run(None);
    // ((10 - 4) - 1) * 7. Ten instructions, of which `int.sub` costs two more
    // than one and `int.mul` one less; the target pays one for the word.
    assert_eq!(report.status, ProductionStatus::Complete);
    assert_eq!(report.stack, vec![Value::Int(35)]);
    let cost = ProductionCost {
        steps: 10,
        total: 12,
        kernel: 11,
        word_entries: 1,
        primitives: 3,
    };
    assert_eq!(report.cost, cost);
    let conformance = conformance_diagnostic_entry(
        &image,
        "main",
        Vec::new(),
        100,
        &registry,
        None,
        None,
        MAX_TRACE_EVENTS,
    );
    assert_eq!(
        compare_production(&conformance, &report, false),
        Ok(Agreement::Agree)
    );
    for mutant in [
        ProductionMutant::FastReplaced,
        ProductionMutant::LostExtraCost,
    ] {
        let verdict = compare_production(&conformance, &run(Some(mutant)), false);
        assert!(verdict.is_err(), "{mutant:?} was not detected");
    }
}

/// The totals stop at `u64::MAX`, as the conformance executor's do.
#[test]
fn a_cost_past_the_largest_number_stops_there() {
    let mut registry = default_registry();
    for definition in &mut registry.definitions {
        if definition.key == PrimKey::Bool(BoolOp::Not) {
            definition.cost = u64::MAX - 1;
        }
    }
    let image = production_image(&[("main", "prim:bool.not dup drop prim:bool.not")]);
    let stack = vec![Value::Bool(true)];
    let program = ProductionProgram::load(&image, &registry).expect("loads");
    for (limit, total) in [(1, u64::MAX - 1), (2, u64::MAX), (4, u64::MAX)] {
        let report = program.run("main", stack.clone(), limits_for_fuel(limit));
        assert_eq!((report.cost.total, report.cost.kernel), (total, total));
        let conformance = conformance_diagnostic_entry(
            &image,
            "main",
            stack.clone(),
            limit,
            &registry,
            None,
            None,
            MAX_TRACE_EVENTS,
        );
        assert_eq!(
            compare_production(&conformance, &report, false),
            Ok(Agreement::Agree)
        );
    }
}

/// A primitive that fails to allocate is not charged, also when its cost would
/// have taken the total past `u64::MAX`.
#[test]
fn a_failed_allocation_takes_back_a_cost_past_the_largest_number() {
    let mut registry = default_registry();
    for definition in &mut registry.definitions {
        if definition.key == PrimKey::Bool(BoolOp::Not) {
            definition.cost = u64::MAX;
            definition.body = PrimitiveBody::Pure(|_| Err(VmError::AllocationFailure));
        }
    }
    let image = production_image(&[("main", "dup drop prim:bool.not")]);
    let stack = vec![Value::Bool(true)];
    let report = ProductionProgram::load(&image, &registry)
        .expect("loads")
        .run("main", stack.clone(), limits_for_fuel(10));
    assert_eq!((report.cost.steps, report.cost.total), (2, 2));
    let conformance = conformance_diagnostic_entry(
        &image,
        "main",
        stack,
        10,
        &registry,
        None,
        None,
        MAX_TRACE_EVENTS,
    );
    assert_eq!(
        compare_production(&conformance, &report, false),
        Ok(Agreement::Agree)
    );
}

/// Equality of data written the plain way, which recurses.
fn plainly_equal(left: &Value, right: &Value) -> bool {
    let all = |left: &[Value], right: &[Value]| {
        left.len() == right.len()
            && left
                .iter()
                .zip(right)
                .all(|(left, right)| plainly_equal(left, right))
    };
    match (left, right) {
        (Value::Node(left), Value::Node(right)) => {
            left.name == right.name && left.case == right.case && all(&left.fields, &right.fields)
        }
        (
            Value::Seq(SeqValue::Items { element, items }),
            Value::Seq(SeqValue::Items {
                element: other,
                items: others,
            }),
        ) => element == other && all(items, others),
        (Value::Node(_) | Value::Seq(SeqValue::Items { .. }), _)
        | (_, Value::Node(_) | Value::Seq(SeqValue::Items { .. })) => false,
        (left, right) => left == right,
    }
}

/// A tree of at most `depth` levels, some of whose parts are held in two
/// places. Few are possible, so that two are often equal or nearly.
fn small_tree(rng: &mut Rng, depth: u64) -> Value {
    match rng.below(if depth == 0 { 1 } else { 4 }) {
        0 => leaf(),
        1 => {
            let part = small_tree(rng, depth - 1);
            two(part.clone(), part)
        }
        2 => two(small_tree(rng, depth - 1), small_tree(rng, depth - 1)),
        _ => {
            let kids = (0..rng.below(3)).map(|_| small_tree(rng, depth - 1));
            let kids = kids.collect();
            many(rng.below(2) as i64, kids)
        }
    }
}

/// `same_data` on both forms of a value against the plain definition, and
/// that this rejects a comparison that forgets what is left outside a part.
#[test]
fn equality_of_data_is_the_plain_one() {
    fn disagreements(equal: impl Fn(&Value, &Value) -> bool) -> (u64, u64) {
        let mut rng = Rng(0x005E_ED0F_DA7A);
        let (mut wrong, mut equals) = (0, 0);
        for _ in 0..20_000 {
            let (left, right) = (small_tree(&mut rng, 3), small_tree(&mut rng, 3));
            let expected = plainly_equal(&left, &right);
            equals += u64::from(expected);
            wrong += u64::from(equal(&left, &right) != expected);
        }
        (wrong, equals)
    }
    let (wrong, equals) = disagreements(|left, right| left == right);
    assert_eq!(wrong, 0);
    assert!((1_000..19_000).contains(&equals), "{equals} equal pairs");
    let shared = |value: &Value| share_data(value.clone()).expect("data");
    let (wrong, _) = disagreements(|left, right| shared(left).data_eq(&shared(right)));
    assert_eq!(wrong, 0);
    let forgets = |left: &Value, right: &Value| match (left, right) {
        (Value::Node(left), Value::Node(right)) if left.case == 2 && right.case == 2 => {
            left.fields[0] == right.fields[0]
        }
        (left, right) => left == right,
    };
    assert!(disagreements(forgets).0 > 0);
}

/// A pair of parts that both values hold many times is compared once, the last
/// time it comes too. Counted, not timed.
#[test]
fn equality_of_data_compares_a_shared_pair_once() {
    const LEVELS: usize = 200;
    let doubled = || (0..LEVELS).fold(leaf(), |part, _| two(part.clone(), part));
    let (left, right) = (doubled(), doubled());
    let shared = |value: &Value| share_data(value.clone()).expect("data");
    let (left_slot, right_slot) = (shared(&left), shared(&right));
    let pairs = |equal: &dyn Fn() -> bool| {
        COMPARED_PAIRS.set(0);
        assert!(equal());
        COMPARED_PAIRS.get()
    };
    // Each level once, and the leaf. `==` on `Value` starts inside the top one.
    let forms: [(&dyn Fn() -> bool, usize); 2] = [
        (&|| left == right, LEVELS),
        (&|| left_slot.data_eq(&right_slot), LEVELS + 1),
    ];
    for (equal, once) in forms {
        assert_eq!(pairs(equal), once);
        COMPARES_LAST_AGAIN.set(true);
        let planted = pairs(equal);
        COMPARES_LAST_AGAIN.set(false);
        assert!(planted > once, "{planted} pairs");
    }
}

/// A part that ends a list inside a value is recorded, since it can come again
/// after that list.
#[test]
fn equality_of_data_records_the_last_part_of_an_inner_list() {
    let boxed_twice = || {
        let part = many(7, vec![]);
        two(many(1, vec![part.clone()]), part)
    };
    let (left, right) = (boxed_twice(), boxed_twice());
    let pairs = || {
        COMPARED_PAIRS.set(0);
        assert!(left == right);
        COMPARED_PAIRS.get()
    };
    // The box, its label and its list, then the part, its label and its list.
    assert_eq!(pairs(), 6);
    FORGETS_PENDING.set(true);
    let planted = pairs();
    FORGETS_PENDING.set(false);
    assert_eq!(planted, 9);
}

/// What a fast path reads out of a value has the type the primitive gives, or
/// the handler reports the fault, also where another primitive of the registry
/// put something else there.
#[test]
fn a_fast_path_checks_the_type_of_what_it_reads() {
    // `node.make[Chain,1]` with the default handler takes a `Bool` for the
    // `Int` that is its first field.
    fn loosened(key: &PrimKey, types: &Declarations) -> Option<PrimitiveDefinition> {
        let mut definition = (default_registry().family)(key, types)?;
        if matches!(key, PrimKey::Node(NodeOp::Make, _, 1)) {
            definition.input[0] = PrimitiveType::Data(DataType::Bool);
        }
        Some(definition)
    }
    // `seq.empty[Text]` gives a sequence that holds an integer.
    fn integers_as_texts(context: &mut PrimitiveContext<'_>) -> Result<(), VmError> {
        context.push_slot(ProdSlot::Seq(Rc::new(ProdSeq::Items {
            element: DataType::Text,
            items: vec![ProdSlot::Int(1)],
        })))
    }
    let mut registry = default_registry();
    registry.family = loosened;
    let empty = PrimKey::Seq(SeqOp::Empty, DataType::Text);
    let mut definition = (registry.family)(&empty, &node_types()).expect("a primitive");
    definition.body = PrimitiveBody::Pure(integers_as_texts);
    registry.definitions.push(definition);
    for (code, pc) in [
        (
            "pushb:true prim:node.make[Chain,0] prim:node.make[Chain,1] prim:node.get[Chain,1,0]",
            3,
        ),
        ("prim:seq.empty[Text] pushi:0 prim:seq.at[Text]", 2),
    ] {
        let image = node_image(&[("main", code)]);
        let load = || ProductionProgram::load(&image, &registry).expect("loads");
        let limits = limits_for_fuel(100);
        let run = |mutant| load().run_configured("main", Vec::new(), limits, None, mutant);
        let report = run(None);
        let ProductionStatus::Trap {
            error: VmError::PrimitiveFault,
            location: Some(location),
        } = &report.status
        else {
            panic!("{code}: {:?}", report.status);
        };
        assert_eq!(location.pc, pc, "{code}");
        let plain = load().without_fast_paths().run("main", Vec::new(), limits);
        assert_eq!(report, plain, "{code}");
        let conformance = conformance_diagnostic_entry(
            &image,
            "main",
            Vec::new(),
            100,
            &registry,
            None,
            None,
            MAX_TRACE_EVENTS,
        );
        let ExecutionOutcome::Trap(trap) = conformance else {
            panic!("{code}: the conformance executor completes");
        };
        assert_eq!(trap.error, VmError::PrimitiveFault, "{code}");
        assert_eq!(trap.location.as_ref(), Some(location), "{code}");
        let planted = run(Some(ProductionMutant::FastAnyResult));
        assert_eq!(planted.status, ProductionStatus::Complete, "{code}");
    }
}

/// A fused instruction on a full stack that cannot grow reports what its first
/// part does by itself: the allocation failure, before anything is charged.
#[test]
fn a_fused_instruction_does_not_run_on_a_full_stack() {
    const FULL: usize = 512;
    // The first instructions of each are fused, on a stack with this value on
    // top.
    for (code, top, steps) in [
        ("pushi:1 prim:int.add", Value::Int(4), 2),
        ("pushq:[ ] pushq:[ ] if", Value::Bool(true), 3),
        ("pushq:[ ] dip", Value::Int(4), 2),
    ] {
        let image = production_image(&[("main", code)]);
        let mut stack = vec![Value::Int(0); FULL - 1];
        stack.push(top);
        let run = |paths, grows: bool, mutant| {
            let program = ProductionProgram::load(&image, &default_registry())
                .expect("loads")
                .on(paths);
            NO_STACK_GROWTH.set(!grows);
            let limits = ProductionLimits::default();
            let report = program.run_configured("main", stack.clone(), limits, None, mutant);
            NO_STACK_GROWTH.set(false);
            report
        };
        let report = run(Paths::Fused, false, None);
        let ProductionStatus::Trap {
            error: VmError::AllocationFailure,
            location: Some(location),
        } = &report.status
        else {
            panic!("{code}: {:?}", report.status);
        };
        assert_eq!((location.pc, report.cost.steps), (0, 0), "{code}");
        assert_eq!(report.stack, stack, "{code}");
        assert_eq!(report, run(Paths::Fast, false, None), "{code}");
        let grown = run(Paths::Fused, true, None);
        assert_eq!(grown.status, ProductionStatus::Complete, "{code}");
        assert_eq!(grown.cost.steps, steps, "{code}");
        // The frame of a fused `IF` in tail position needs no room; that of a
        // `DIP` does, so it runs by itself here whatever the stack holds.
        if !code.ends_with("dip") {
            let planted = run(Paths::Fused, false, Some(ProductionMutant::FusedGrowth));
            assert_eq!(planted.status, ProductionStatus::Complete, "{code}");
        }
    }
}

/// `fault_kernel` is the kernel cost of the whole run less that of a run that
/// stops just before the faulting instruction, for every case of the corpus
/// that faults and for primitives that cost none, three and nearly all of
/// `u64`.
#[test]
fn the_charge_of_a_fault_is_what_its_instruction_added() {
    type Run<'a> = &'a dyn Fn(u64, Option<ProductionMutant>) -> ProductionReport;
    // Whether the fault was charged, if `run` ends in one, and whether the
    // report says what it was charged, with the mutant and without.
    let check = |run: Run<'_>, name: &str| {
        let report = run(CORPUS_FUEL, None);
        if !matches!(report.status, ProductionStatus::Trap { .. }) {
            return None;
        }
        let steps = report.cost.steps;
        let at_end = report.unlocated_at_end || steps == 0;
        // A run that may take only the steps charged stops before a fault that
        // was not.
        let charged = !at_end && run(steps, None).status == report.status;
        let expected = if charged {
            report.cost.kernel - run(steps - 1, None).cost.kernel
        } else {
            0
        };
        assert_eq!(report.fault_kernel, expected, "{name}");
        let planted = run(CORPUS_FUEL, Some(ProductionMutant::LostFaultCharge));
        assert_eq!(planted.fault_kernel == expected, expected == 0, "{name}");
        Some(expected)
    };
    let (mut charged, mut free) = (0, 0);
    for case in production_corpus() {
        let Ok(program) = ProductionProgram::load(&case.image, &default_registry()) else {
            continue;
        };
        let run = |fuel, mutant| {
            let mut host = case.world.clone().map(ScriptedHost::new);
            let host = host.as_mut().map(|host| host as &mut dyn Host);
            let limits = limits_for_fuel(fuel);
            program.run_configured(&case.entry, case.stack.clone(), limits, host, mutant)
        };
        match check(&run, &case.name) {
            Some(0) => free += 1,
            Some(_) => charged += 1,
            None => {}
        }
    }
    assert!(charged > 40 && free > 40, "{charged} charged, {free} not");

    // The first division is charged `cost`, and so is the second, which faults.
    let code = "pushi:6 pushi:2 prim:int.div pushi:0 prim:int.div";
    let image = production_image(&[("main", code)]);
    for (cost, expected) in [
        (0, 0),
        (3, 3),
        (u64::MAX / 4, u64::MAX / 4),
        // The kernel cost stops at the largest number, three below which the
        // literals and the first division have brought it.
        (u64::MAX - 6, 3),
    ] {
        let mut registry = default_registry();
        for definition in &mut registry.definitions {
            if definition.key == PrimKey::Int(IntOp::Div) {
                definition.cost = cost;
            }
        }
        let program = ProductionProgram::load(&image, &registry).expect("loads");
        let run = |fuel, mutant| {
            program.run_configured("main", Vec::new(), limits_for_fuel(fuel), None, mutant)
        };
        assert_eq!(check(&run, code), Some(expected), "cost {cost}");
    }
}
