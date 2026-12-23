// The production executor against the conformance executor, and against
// expected results written independently of both (AGENTS.md rule 10).

#[allow(dead_code)]
mod production_programs {
    include!("../examples/production_bench/programs.rs");
}
use production_programs as bench;

fn production_image<S: AsRef<str>>(words: &[(&str, S)]) -> Image {
    decode_fixture_line(&bench::fixture_row(words, &[]))
        .expect("well-formed program")
        .image
}

// `text(bytes)` is the helper in `tests_text.rs`.

/// One corpus case: an image, an entry, an initial stack and, where one
/// was written, the expected final stack.
struct ProductionCase {
    name: String,
    image: Image,
    entry: String,
    stack: Vec<Value>,
    expected: Option<Vec<Value>>,
    /// The trap code a fault case must stop with, written by hand.
    trap: Option<&'static str>,
    /// The faulting instruction (word, pc) a fault case must report,
    /// written by hand.
    location: Option<(&'static str, usize)>,
    /// The stack a fault case must leave (the stack before the faulting
    /// step), written by hand.
    fault_stack: Option<Vec<Value>>,
    /// The world the case runs over, which its initial stack then holds.
    world: Option<WorldState>,
    /// The world it must leave, written by hand.
    left: Option<WorldState>,
}

impl ProductionCase {
    fn traps(mut self, code: &'static str) -> Self {
        self.trap = Some(code);
        self.expected = None;
        self
    }

    fn at(mut self, word: &'static str, pc: usize) -> Self {
        self.location = Some((word, pc));
        self
    }

    fn leaving(mut self, stack: Vec<Value>) -> Self {
        self.fault_stack = Some(stack);
        self
    }

    /// Runs the case over `world`, with the `World` on top of its stack.
    fn over(mut self, world: WorldState) -> Self {
        self.stack.push(Value::World);
        self.world = Some(world);
        self
    }

    fn leaves(mut self, world: WorldState) -> Self {
        self.left = Some(world);
        self
    }
}

// `instruction(op, operand)` is the helper in `tests_basic.rs`.

fn push_capture(index: u64) -> Instruction {
    instruction(Op::PushCapture, Some(Operand::Capture(index)))
}

/// `[ PUSH_CAPTURE 0 PUSH_CAPTURE 0 ... ]` over the captures `[5]`: one
/// quotation body that reads the same capture twice.
fn reads_twice(tail: Vec<Instruction>) -> Quotation {
    let mut code = vec![push_capture(0), push_capture(0)];
    code.extend(tail);
    Quotation {
        code,
        captures: vec![Value::Int(5)],
        consumed: vec![false],
    }
}

/// A linear value: a tag-1 primitive value.
fn linear() -> Value {
    Value::PrimitiveValue {
        tag: 1,
        bytes: Vec::new(),
    }
}

/// A quotation literal over one linear capture.
fn linear_quote(code: Vec<Instruction>) -> Quotation {
    Quotation {
        code,
        captures: vec![linear()],
        consumed: vec![false],
    }
}

/// `PUSH_QUOTE` of a linear quotation literal that reads its capture.
fn linear_literal() -> Instruction {
    instruction(
        Op::PushQuote,
        Some(Operand::Quote(linear_quote(vec![push_capture(0)]))),
    )
}

/// An image of `main` alone, from instructions rather than fixture text
/// (which cannot write a quotation literal with captures).
fn main_image(code: Vec<Instruction>) -> Image {
    decode(&encode_image(&fixture_image(vec![fixture_word(
        "main", code,
    )])))
    .expect("well-formed program")
}

fn raw_case(name: &str, image: Image, stack: Vec<Value>, expected: Vec<Value>) -> ProductionCase {
    ProductionCase {
        name: String::from(name),
        image,
        entry: String::from("main"),
        stack,
        expected: Some(expected),
        trap: None,
        location: None,
        fault_stack: None,
        world: None,
        left: None,
    }
}

fn case<S: AsRef<str>>(
    name: &str,
    words: &[(&str, S)],
    stack: Vec<Value>,
    expected: Option<Vec<Value>>,
) -> ProductionCase {
    ProductionCase {
        name: String::from(name),
        image: production_image(words),
        entry: String::from("main"),
        stack,
        expected,
        trap: None,
        location: None,
        fault_stack: None,
        world: None,
        left: None,
    }
}

/// Every program in this corpus runs on both executors. The kernel
/// fixture rows are the Lean reference's own corpus; the rest are whole
/// programs, faults and uses of the World written for this comparison.
fn production_corpus() -> Vec<ProductionCase> {
    let mut cases = Vec::new();
    for line in include_str!("../fixtures/kernel.tsv")
        .lines()
        .filter(|line| !line.is_empty() && !line.starts_with('#'))
    {
        let fixture = decode_fixture_line(line).expect("valid fixture row");
        // The Lean reference's own result, where the row states one as
        // a stack of scalars (`quotation-many` states only a usage).
        let expected = (fixture.outcome == "terminal")
            .then(|| fixture_stack(&fixture.final_stack).ok())
            .flatten();
        cases.push(ProductionCase {
            name: fixture.name,
            image: fixture.image,
            entry: String::from("main"),
            stack: fixture.initial_stack,
            expected,
            trap: None,
            location: None,
            fault_stack: None,
            world: fixture.worlds.as_ref().map(|(initial, _)| initial.clone()),
            left: fixture.worlds.map(|(_, left)| left),
        });
    }
    for n in [0, 1, 10, 2000] {
        cases.push(case(
            "sum-to",
            bench::SUM_TO,
            vec![Value::Int(n)],
            Some(vec![Value::Int(bench::expected_sum_to(n))]),
        ));
    }
    for n in [1, 2, 7, 40] {
        cases.push(case(
            "sort",
            bench::SORT,
            vec![Value::Int(n)],
            Some(vec![seq_int(&bench::expected_sorted(n))]),
        ));
    }
    for n in [2, 30, 1000] {
        cases.push(case(
            "sieve",
            bench::SIEVE,
            vec![Value::Int(n)],
            Some(vec![Value::Int(bench::expected_prime_count(n))]),
        ));
    }
    for n in [0, 5, 300] {
        cases.push(case(
            "seq-sum",
            bench::SEQ_SUM,
            vec![Value::Int(n)],
            Some(vec![Value::Int(bench::expected_seq_sum(n))]),
        ));
    }
    for n in [0, 3, 200] {
        cases.push(case(
            "deep",
            bench::DEEP,
            vec![Value::Int(n)],
            Some(vec![Value::Int(n)]),
        ));
    }
    for (name, body, expected) in [
        ("set", bench::SET_BODY, seq_int(&[0, 1, 0])),
        ("push", bench::PUSH_BODY, seq_int(&[2, 1, 0, 2, 1, 0])),
        ("read", bench::READ_BODY, seq_int(&[2, 1, 0])),
    ] {
        cases.push(case(
            name,
            &bench::sequence_operation(body),
            vec![Value::Int(3), Value::Int(3)],
            Some(vec![expected]),
        ));
    }
    // Closures as the compiler builds them: values captured by `quote`,
    // joined by `compose`, read back by `PUSH_CAPTURE`, twice when the
    // composed quotation is copied.
    cases.push(case(
        "closure",
        &[(
            "main",
            "pushi:3 quote pushi:4 quote compose pushq:[ prim:int.add ] compose \
                 dup call swap call prim:int.mul",
        )],
        vec![],
        Some(vec![Value::Int(49)]),
    ));
    cases.push(case(
        "closure-in-dip",
        &[(
            "main",
            "pushi:5 pushi:6 quote pushq:[ pushi:1 prim:int.add ] compose dip",
        )],
        vec![],
        Some(vec![Value::Int(7), Value::Int(5)]),
    ));
    // A composed quotation left on the stack is reported as the value
    // the conformance executor builds.
    cases.push(case(
        "composed-result",
        &[(
            "main",
            "pushi:1 quote pushq:[ ] compose pushi:2 quote compose",
        )],
        vec![],
        None,
    ));
    // Faults, each reported with the stack before the faulting step.
    cases.push(
        case(
            "at-out-of-range",
            &[(
                "main",
                "pushi:9 prim:seq.empty[Int] pushi:7 prim:seq.push[Int] pushi:3 prim:seq.at[Int]",
            )],
            vec![],
            None,
        )
        .traps("primitive-fault")
        .at("main", 5),
    );
    cases.push(
        case(
            "set-out-of-range-nested",
            &[(
                "main",
                "pushi:1 prim:seq.empty[Int] pushq:[ pushi:0 pushi:1 prim:seq.set[Int] ] call",
            )],
            vec![],
            None,
        )
        .traps("primitive-fault"),
    );
    cases.push(
        case(
            "divide-by-zero-in-dip",
            &[("main", "pushi:4 pushi:8 pushq:[ pushi:0 prim:int.div ] dip")],
            vec![],
            None,
        )
        .traps("primitive-fault"),
    );
    cases.push(
        case(
            "overflow",
            &[("main", "pushi:9223372036854775807 pushi:1 prim:int.add")],
            vec![],
            None,
        )
        .traps("primitive-fault"),
    );
    cases.push(
        case(
            "unknown-word-in-branch",
            &[("main", "pushb:true pushq:[ word:missing ] pushq:[ ] if")],
            vec![],
            None,
        )
        .traps("unknown-word"),
    );
    cases.push(
        case(
            "unknown-primitive",
            &[("main", "pushi:1 prim:node.case[Missing]")],
            vec![],
            None,
        )
        .traps("unknown-primitive"),
    );
    // Names are looked up when their instruction runs, not at admission.
    cases.push(case(
        "unknown-names-not-reached",
        &[
            (
                "main",
                "pushb:false pushq:[ prim:node.case[Nothing] ] pushq:[ pushi:7 ] if",
            ),
            ("unused", "prim:node.case[Nothing] word:missing"),
        ],
        vec![],
        Some(vec![Value::Int(7)]),
    ));
    cases.push(case("type-fault", &[("main", "pushi:1 call")], vec![], None).traps("type-fault"));
    cases.push(
        case(
            "if-type-fault",
            &[("main", "pushi:1 pushq:[ ] pushq:[ ] if")],
            vec![],
            None,
        )
        .traps("type-fault"),
    );
    cases.push(
        case("stack-fault", &[("main", "pushi:1 roll:3")], vec![], None).traps("stack-fault"),
    );
    // The World: captured, moved through a quotation and used; copied,
    // dropped in a capture or left in one (refused); left on the stack.
    let input = || WorldState {
        stdin: b"ab\ncd".to_vec(),
        ..WorldState::default()
    };
    cases.push(
        case(
            "world-through-quote",
            &[(
                "main",
                "quote call prim:io.read-line drop prim:io.write-out",
            )],
            vec![],
            Some(vec![Value::World]),
        )
        .over(input())
        .leaves(WorldState {
            stdin: b"cd".to_vec(),
            stdout: b"ab\n".to_vec(),
            ..WorldState::default()
        }),
    );
    cases.push(
        case("world-dup", &[("main", "dup")], vec![Value::Int(1)], None)
            .over(input())
            .traps("resource-fault")
            .at("main", 0)
            .leaving(vec![Value::Int(1), Value::World])
            .leaves(input()),
    );
    cases.push(
        case("world-drop", &[("main", "drop")], vec![], None)
            .over(input())
            .traps("resource-fault")
            .at("main", 0)
            .leaving(vec![Value::World])
            .leaves(input()),
    );
    cases.push(
        case(
            "world-capture-dropped",
            &[("main", "quote drop")],
            vec![],
            None,
        )
        .over(input())
        .traps("resource-fault"),
    );
    cases.push(
        case(
            "world-capture-unconsumed",
            &[("main", "quote pushq:[ drop ] compose call")],
            vec![],
            None,
        )
        .over(input())
        .traps("resource-fault"),
    );
    // A World held by `dip` is out of reach, and the effects of the words
    // called before a fault stand.
    cases.push(
        case(
            "world-under-dip",
            &[(
                "main",
                "pushq:[ pushv:text:6869 prim:io.write-out ] dip prim:io.read-all",
            )],
            vec![],
            None,
        )
        .over(input())
        .traps("stack-fault")
        .leaves(input()),
    );
    cases.push(
        case(
            "world-effect-before-a-fault",
            &[
                ("main", "word:say pushi:1 pushi:0 prim:int.div"),
                ("say", "pushv:text:6869 prim:io.write-err"),
            ],
            vec![],
            None,
        )
        .over(input())
        .traps("primitive-fault")
        .at("main", 3)
        .leaving(vec![Value::World, Value::Int(1), Value::Int(0)])
        .leaves(WorldState {
            stderr: b"hi".to_vec(),
            ..input()
        }),
    );
    // An I/O primitive's operands: the World missing, and an argument of
    // another type.
    cases.push(
        case(
            "world-missing",
            &[("main", "prim:io.read-all")],
            vec![],
            None,
        )
        .traps("stack-fault")
        .at("main", 0),
    );
    cases.push(
        case(
            "world-wrong-argument",
            &[("main", "pushi:7 prim:io.write-out")],
            vec![],
            None,
        )
        .over(input())
        .traps("type-fault")
        .at("main", 1)
        .leaving(vec![Value::World, Value::Int(7)])
        .leaves(input()),
    );
    cases.push(
        case(
            "world-left",
            &[("main", "")],
            vec![Value::Int(1)],
            Some(vec![Value::Int(1), Value::World]),
        )
        .over(input())
        .leaves(input()),
    );
    // One quotation body reading the same capture twice: the first read
    // must copy, only the last may move. As an image literal, as an
    // initial-stack value, and composed after a `quote` and copied.
    let literal = reads_twice(Vec::new());
    cases.push(raw_case(
        "capture-read-twice",
        main_image(vec![
            instruction(Op::PushQuote, Some(Operand::Quote(literal.clone()))),
            instruction(Op::Call, None),
        ]),
        vec![],
        vec![Value::Int(5), Value::Int(5)],
    ));
    cases.push(raw_case(
        "capture-read-twice-from-the-stack",
        main_image(vec![instruction(Op::Call, None)]),
        vec![Value::Quotation(literal)],
        vec![Value::Int(5), Value::Int(5)],
    ));
    let adding = reads_twice(vec![instruction(
        Op::Prim,
        Some(Operand::Primitive(key("int.add"))),
    )]);
    cases.push(raw_case(
        "capture-read-twice-composed-and-copied",
        main_image(vec![
            instruction(Op::PushLiteral, Some(Operand::Literal(Value::Int(1)))),
            instruction(Op::Quote, None),
            instruction(Op::PushQuote, Some(Operand::Quote(adding))),
            instruction(Op::Compose, None),
            instruction(Op::Dup, None),
            instruction(Op::Call, None),
            instruction(Op::Roll, Some(Operand::Depth(2))),
            instruction(Op::Call, None),
        ]),
        vec![],
        vec![Value::Int(1), Value::Int(10), Value::Int(1), Value::Int(10)],
    ));
    // `DUP` of a linear value (a tag-1 primitive value) from the initial
    // stack faults at that instruction.
    cases.push(
        raw_case(
            "linear-dup",
            main_image(vec![instruction(Op::Dup, None)]),
            vec![Value::PrimitiveValue {
                tag: 1,
                bytes: Vec::new(),
            }],
            Vec::new(),
        )
        .traps("resource-fault")
        .at("main", 0),
    );
    // `DROP` of a linear value from the initial stack faults at that
    // instruction, not when the run ends.
    cases.push(
        raw_case(
            "linear-drop",
            main_image(vec![instruction(Op::Drop, None)]),
            vec![linear()],
            Vec::new(),
        )
        .traps("resource-fault")
        .at("main", 0),
    );
    // The other instruction-level resource faults, each with the
    // faulting instruction counted by hand. A quotation body reading its
    // linear capture twice: the first read moves it, the second (pc 1 of
    // the body, attributed to `main`) finds it taken.
    cases.push(
        raw_case(
            "linear-capture-read-twice",
            main_image(vec![
                instruction(
                    Op::PushQuote,
                    Some(Operand::Quote(linear_quote(vec![
                        push_capture(0),
                        push_capture(0),
                    ]))),
                ),
                instruction(Op::Call, None),
            ]),
            vec![],
            Vec::new(),
        )
        .traps("resource-fault")
        .at("main", 1),
    );
    // `IF` with linear branches: true at pc 0, the two quotations at
    // pc 1 and 2, `IF` at pc 3.
    cases.push(
        raw_case(
            "linear-if-branch",
            main_image(vec![
                instruction(Op::PushLiteral, Some(Operand::Literal(Value::Bool(true)))),
                linear_literal(),
                linear_literal(),
                instruction(Op::If, None),
            ]),
            vec![],
            Vec::new(),
        )
        .traps("resource-fault")
        .at("main", 3),
    );
    // `IF` with one linear branch that is not the selected one: both
    // branches must be many, so each faults at `IF` (pc 3, after the
    // condition at pc 0 and the branches at pc 1 and 2).
    let many_literal = || {
        instruction(
            Op::PushQuote,
            Some(Operand::Quote(Quotation {
                code: Vec::new(),
                captures: Vec::new(),
                consumed: Vec::new(),
            })),
        )
    };
    for (name, condition, branches) in [
        (
            "linear-if-false-branch-unselected",
            true,
            [many_literal(), linear_literal()],
        ),
        (
            "linear-if-true-branch-unselected",
            false,
            [linear_literal(), many_literal()],
        ),
    ] {
        let [first, second] = branches;
        cases.push(
            raw_case(
                name,
                main_image(vec![
                    instruction(
                        Op::PushLiteral,
                        Some(Operand::Literal(Value::Bool(condition))),
                    ),
                    first,
                    second,
                    instruction(Op::If, None),
                ]),
                vec![],
                Vec::new(),
            )
            .traps("resource-fault")
            .at("main", 3),
        );
    }
    // The World where a quotation is expected.
    cases.push(
        case("world-call", &[("main", "call")], vec![], None)
            .over(input())
            .traps("resource-fault")
            .at("main", 0),
    );
    cases.push(
        case("world-dip", &[("main", "dip")], vec![Value::Int(1)], None)
            .over(input())
            .traps("resource-fault")
            .at("main", 0),
    );
    // A linear quotation literal pushed twice from one origin: `w` pushes
    // it at its pc 0, and the second call of `w` faults there.
    cases.push(
        raw_case(
            "linear-literal-pushed-twice",
            decode(&encode_image(&fixture_image(vec![
                fixture_word(
                    "main",
                    vec![
                        instruction(Op::CallWord, Some(Operand::Word(String::from("w")))),
                        instruction(Op::CallWord, Some(Operand::Word(String::from("w")))),
                    ],
                ),
                fixture_word(
                    "w",
                    vec![instruction(
                        Op::PushQuote,
                        Some(Operand::Quote(linear_quote(vec![push_capture(0)]))),
                    )],
                ),
            ])))
            .expect("well-formed program"),
            vec![],
            Vec::new(),
        )
        .traps("resource-fault")
        .at("w", 0),
    );
    // A quotation that owns a linear capture its body never reads, and
    // whose last instruction would be a tail transfer (a `call`, then a
    // word call): the frame must still end and find the capture
    // unconsumed, so the run traps instead of dropping a linear value.
    let owning = |tail: Instruction| Quotation {
        code: vec![
            instruction(
                Op::PushQuote,
                Some(Operand::Quote(Quotation {
                    code: Vec::new(),
                    captures: Vec::new(),
                    consumed: Vec::new(),
                })),
            ),
            tail,
        ],
        captures: vec![Value::PrimitiveValue {
            tag: 1,
            bytes: Vec::new(),
        }],
        consumed: vec![false],
    };
    cases.push(
        raw_case(
            "linear-capture-left-by-a-tail-call",
            main_image(vec![
                instruction(
                    Op::PushQuote,
                    Some(Operand::Quote(owning(instruction(Op::Call, None)))),
                ),
                instruction(Op::Call, None),
            ]),
            vec![],
            Vec::new(),
        )
        .traps("resource-fault"),
    );
    cases.push(
        raw_case(
            "linear-capture-left-by-a-tail-word",
            decode(&encode_image(&fixture_image(vec![
                fixture_word(
                    "main",
                    vec![
                        instruction(
                            Op::PushQuote,
                            Some(Operand::Quote(owning(instruction(
                                Op::CallWord,
                                Some(Operand::Word(String::from("w"))),
                            )))),
                        ),
                        instruction(Op::Call, None),
                    ],
                ),
                fixture_word("w", vec![instruction(Op::Drop, None)]),
            ])))
            .expect("well-formed program"),
            vec![],
            Vec::new(),
        )
        .traps("resource-fault"),
    );
    // A `dip` body that ends in a tail transfer: the value set aside is
    // still restored when the transferred-to code returns.
    cases.push(case(
        "dip-body-tail-call",
        &[(
            "main",
            "pushi:5 pushi:6 pushq:[ pushq:[ pushi:1 prim:int.add ] call ] dip",
        )],
        vec![],
        Some(vec![Value::Int(6), Value::Int(6)]),
    ));
    cases.push(case(
        "dip-body-tail-word",
        &[
            ("main", "pushi:5 pushi:6 pushq:[ word:inc ] dip"),
            ("inc", "pushi:1 prim:int.add"),
        ],
        vec![],
        Some(vec![Value::Int(6), Value::Int(6)]),
    ));
    // Text: each of the eight primitives once, with results worked out
    // by hand from their meaning. `héllo` is the UTF-8 bytes
    // 68 c3 a9 6c 6c 6f (`é` is c3 a9).
    let hello = "pushv:text:68c3a96c6c6f";
    for (name, code, expected) in [
        ("text-len", format!("{hello} prim:text.len"), Value::Int(6)),
        (
            "text-at",
            format!("{hello} pushi:1 prim:text.at"),
            Value::Int(195),
        ),
        (
            "text-slice",
            format!("{hello} pushi:1 pushi:3 prim:text.slice"),
            text(&[195, 169]),
        ),
        (
            "text-slice-empty-at-end",
            format!("{hello} pushi:6 pushi:6 prim:text.slice"),
            text(&[]),
        ),
        (
            "text-concat",
            String::from("pushv:text:6869 pushv:text:21 prim:text.concat"),
            text(b"hi!"),
        ),
        (
            "text-concat-dup",
            String::from("pushv:text:6162 dup prim:text.concat"),
            text(b"abab"),
        ),
        (
            "text-eq",
            String::from("pushv:text:6162 pushv:text:6162 prim:eq[Text]"),
            Value::Bool(true),
        ),
        (
            "text-eq-prefix",
            String::from("pushv:text:6162 pushv:text:61 prim:eq[Text]"),
            Value::Bool(false),
        ),
        (
            "text-lt-first-byte-decides",
            String::from("pushv:text:6162 pushv:text:62 prim:text.lt"),
            Value::Bool(true),
        ),
        (
            "text-lt-proper-prefix-first",
            String::from("pushv:text:6162 pushv:text:616263 prim:text.lt"),
            Value::Bool(true),
        ),
        (
            "text-lt-unsigned",
            String::from("pushv:text:80 pushv:text:7f prim:text.lt"),
            Value::Bool(false),
        ),
        (
            "text-to-bytes",
            String::from("pushv:text:68c3a9 prim:text.to-bytes"),
            seq_int(&[104, 195, 169]),
        ),
        (
            "text-from-bytes",
            String::from(
                "prim:seq.empty[Int] pushi:104 prim:seq.push[Int] pushi:255 prim:seq.push[Int] \
                     prim:text.from-bytes",
            ),
            text(&[104, 255]),
        ),
    ] {
        cases.push(case(name, &[("main", code)], vec![], Some(vec![expected])));
    }
    // A text kept below a read is untouched by it.
    cases.push(case(
        "text-at-keeps-text",
        &[("main", "pushv:text:6869 dup pushi:0 prim:text.at")],
        vec![],
        Some(vec![text(b"hi"), Value::Int(104)]),
    ));
    // Text faults: the trap code and the faulting instruction (zero-based
    // pc) counted by hand; the stack, cost and trap are compared with the
    // conformance executor, which reports the stack before the step.
    cases.push(
        case(
            "text-at-past-end",
            &[("main", "pushi:1 pushv:text:6869 pushi:2 prim:text.at")],
            vec![],
            None,
        )
        .traps("primitive-fault")
        .at("main", 3)
        .leaving(vec![Value::Int(1), text(b"hi"), Value::Int(2)]),
    );
    cases.push(
        case(
            "text-at-negative",
            &[("main", "pushv:text:6869 pushi:-1 prim:text.at")],
            vec![],
            None,
        )
        .traps("primitive-fault")
        .at("main", 2)
        .leaving(vec![text(b"hi"), Value::Int(-1)]),
    );
    cases.push(
        case(
            "text-slice-start-after-end",
            &[(
                "main",
                "pushi:1 pushv:text:68c3a96c6c6f pushi:3 pushi:1 prim:text.slice",
            )],
            vec![],
            None,
        )
        .traps("primitive-fault")
        .at("main", 4)
        .leaving(vec![
            Value::Int(1),
            text(&[104, 195, 169, 108, 108, 111]),
            Value::Int(3),
            Value::Int(1),
        ]),
    );
    cases.push(
        case(
            "text-slice-end-past-length",
            &[("main", "pushv:text:6869 pushi:0 pushi:3 prim:text.slice")],
            vec![],
            None,
        )
        .traps("primitive-fault")
        .at("main", 3)
        .leaving(vec![text(b"hi"), Value::Int(0), Value::Int(3)]),
    );
    cases.push(
        case(
            "text-slice-in-word",
            &[
                ("main", "pushi:7 pushv:text:6869 word:cut pushi:8"),
                ("cut", "pushi:2 pushi:1 prim:text.slice"),
            ],
            vec![],
            None,
        )
        .traps("primitive-fault")
        .at("cut", 2)
        .leaving(vec![
            Value::Int(7),
            text(b"hi"),
            Value::Int(2),
            Value::Int(1),
        ]),
    );
    cases.push(
        case(
            "text-from-bytes-out-of-range",
            &[(
                "main",
                "pushi:7 prim:seq.empty[Int] pushi:104 prim:seq.push[Int] pushi:256 prim:seq.push[Int] \
                 prim:text.from-bytes",
            )],
            vec![],
            None,
        )
        .traps("primitive-fault")
        .at("main", 6)
        .leaving(vec![Value::Int(7), seq_int(&[104, 256])]),
    );
    cases.push(
        case(
            "text-from-bytes-negative",
            &[(
                "main",
                "prim:seq.empty[Int] pushi:-1 prim:seq.push[Int] prim:text.from-bytes",
            )],
            vec![],
            None,
        )
        .traps("primitive-fault")
        .at("main", 3)
        .leaving(vec![seq_int(&[-1])]),
    );
    // A registry value of the wrong tag is a type fault at the `PRIM`,
    // charged nothing: one case for each tag-checked slot type.
    cases.push(
        case(
            "text-len-of-int-seq",
            &[("main", "pushi:5 prim:seq.empty[Int] prim:text.len")],
            vec![],
            None,
        )
        .traps("type-fault")
        .at("main", 2)
        .leaving(vec![Value::Int(5), seq_int(&[])]),
    );
    cases.push(
        case(
            "int-seq-len-of-text",
            &[("main", "pushv:text:61 prim:seq.len[Int]")],
            vec![],
            None,
        )
        .traps("type-fault")
        .at("main", 1)
        .leaving(vec![text(b"a")]),
    );
    cases.push(
        case(
            "bool-seq-len-of-int-seq",
            &[("main", "pushi:5 prim:seq.empty[Int] prim:seq.len[Bool]")],
            vec![],
            None,
        )
        .traps("type-fault")
        .at("main", 2)
        .leaving(vec![Value::Int(5), seq_int(&[])]),
    );
    // Fuel: the conformance executor runs out of fuel, the production
    // executor reaches its step limit at the same point.
    cases.push(case("fuel", bench::SUM_TO, vec![Value::Int(100_000)], None));
    cases.extend(sharing_corpus());
    cases.extend(fast_corpus());
    cases
}

fn written<T: PartialEq + core::fmt::Debug>(
    field: &str,
    expected: T,
    production: T,
) -> Result<(), String> {
    if expected == production {
        Ok(())
    } else {
        Err(alloc::format!(
            "{field}: written {expected:?}, production {production:?}"
        ))
    }
}

/// Runs `case` on both executors and compares them, then compares the
/// production result with the expected stack where one was written. The
/// production executor must report the same without its fused instructions,
/// and without its fast paths.
fn production_verdict(case: &ProductionCase) -> Result<Agreement, String> {
    let reference = conformance_run(case);
    let (agreement, fused) = production_against(case, &reference, None, Paths::Fused)?;
    for paths in [Paths::Fast, Paths::Handlers] {
        let (_, plain) = production_against(case, &reference, None, paths)?;
        same("report on other paths", &plain, &fused)?;
    }
    Ok(agreement)
}

/// Which of its shorter ways through a program the production executor takes.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Paths {
    /// None: every instruction by itself, every primitive by its handler.
    Handlers,
    /// The fast paths of primitives.
    Fast,
    /// These and the fused instructions, as every run outside the tests.
    Fused,
}

impl ProductionProgram {
    fn on(self, paths: Paths) -> Self {
        match paths {
            Paths::Handlers => self.without_fast_paths(),
            Paths::Fast => self.without_fusing(),
            Paths::Fused => self,
        }
    }
}

const CORPUS_FUEL: u64 = 1_000_000;

/// What the conformance executor makes of a case, and the world it leaves.
type ConformanceRun = (ExecutionOutcome, Option<WorldState>);

fn conformance_run(case: &ProductionCase) -> ConformanceRun {
    let mut host = case.world.clone().map(ScriptedHost::new);
    let outcome = conformance_diagnostic_entry(
        &case.image,
        &case.entry,
        case.stack.clone(),
        CORPUS_FUEL,
        &default_registry(),
        None,
        host.as_mut().map(|host| host as &mut dyn Host),
        MAX_TRACE_EVENTS,
    );
    (outcome, host.map(ScriptedHost::into_state))
}

fn production_against(
    case: &ProductionCase,
    (conformance, reference_left): &ConformanceRun,
    mutant: Option<ProductionMutant>,
    paths: Paths,
) -> Result<(Agreement, ProductionReport), String> {
    let registry = default_registry();
    let mut host = case.world.clone().map(ScriptedHost::new);
    let production = match ProductionProgram::load(&case.image, &registry) {
        Ok(program) => {
            let program = program.on(paths);
            program.run_configured(
                &case.entry,
                case.stack.clone(),
                limits_for_fuel(CORPUS_FUEL),
                host.as_mut().map(|host| host as &mut dyn Host),
                mutant,
            )
        }
        Err(error) => refused(error),
    };
    if let Some(expected) = &case.expected {
        written("status", &ProductionStatus::Complete, &production.status)?;
        written("stack", expected, &production.stack)?;
    }
    if let Some(code) = case.trap {
        let found = match &production.status {
            ProductionStatus::Trap { error, .. } => Some(error.stable_code()),
            _ => None,
        };
        written("trap", Some(code), found)?;
    }
    if let Some(stack) = &case.fault_stack {
        written("fault stack", stack, &production.stack)?;
    }
    if let Some((word, pc)) = case.location {
        let found = match &production.status {
            ProductionStatus::Trap {
                location: Some(location),
                ..
            } => Some((location.word.as_str(), location.pc)),
            _ => None,
        };
        written("location", Some((word, pc)), found)?;
    }
    let left = host.map(ScriptedHost::into_state);
    if case.left.is_some() {
        written("world", &case.left, &left)?;
    }
    same("world", reference_left, &left)?;
    let agreement = compare_production(conformance, &production, false)?;
    Ok((agreement, production))
}

#[test]
fn the_production_executor_agrees_with_the_conformance_executor_on_the_corpus() {
    let corpus = production_corpus();
    let mut one_sided = Vec::new();
    for case in &corpus {
        match production_verdict(case) {
            Ok(Agreement::Agree) => {}
            Ok(Agreement::OneSided(reason)) => one_sided.push((case.name.clone(), reason)),
            Err(mismatch) => panic!("{}: {mismatch}", case.name),
        }
    }
    // `deep 200` and the 2000-element sum are inside the conformance
    // executor's bounds; nothing in the corpus is compared one-sidedly.
    assert!(one_sided.is_empty(), "{one_sided:?}");
    assert_eq!(corpus.len(), 355);
}

#[test]
fn the_corpus_covers_faults_fuel_and_quotation_results() {
    let registry = default_registry();
    let mut traps = Vec::new();
    for case in production_corpus()
        .into_iter()
        .filter(|case| case.world.is_none())
    {
        let report = execute_production(
            &case.image,
            &case.entry,
            case.stack,
            &registry,
            limits_for_fuel(1_000_000),
        );
        if let ProductionStatus::Trap { error, .. } = &report.status {
            traps.push(error.stable_code());
        }
        if case.name == "fuel" {
            assert_eq!(
                report.status,
                ProductionStatus::Limit(ProductionLimit::Steps)
            );
            assert_eq!(report.cost.steps, 1_000_000);
        }
        if case.name == "composed-result" {
            let [Value::Quotation(quotation)] = report.stack.as_slice() else {
                panic!("expected one quotation, got {:?}", report.stack);
            };
            assert_eq!(quotation.captures, vec![Value::Int(1), Value::Int(2)]);
            assert_eq!(quotation.code.len(), 2);
            assert_eq!(
                quotation.code[1].operand,
                Some(Operand::Capture(1)),
                "the second capture is renumbered past the first"
            );
        }
    }
    for code in [
        "primitive-fault",
        "unknown-word",
        "unknown-primitive",
        "type-fault",
        "stack-fault",
        "resource-fault",
    ] {
        assert!(traps.contains(&code), "no {code} trap in {traps:?}");
    }
}

const MUTANTS: [ProductionMutant; 27] = [
    ProductionMutant::FusedBranch,
    ProductionMutant::FusedCharge,
    ProductionMutant::FusedPc,
    ProductionMutant::FusedDip,
    ProductionMutant::FastWraps,
    ProductionMutant::FastAnyElement,
    ProductionMutant::FastAnyType,
    ProductionMutant::FastAnyCase,
    ProductionMutant::FastTakesOperand,
    ProductionMutant::ShallowRoll,
    ProductionMutant::ChargedCapture,
    ProductionMutant::AlwaysMove,
    ProductionMutant::DroppedDipRestore,
    ProductionMutant::TailOutOfLinear,
    ProductionMutant::DroppedFaultLocation,
    ProductionMutant::DroppedResourceLocation,
    ProductionMutant::DroppedSiteLocation(ResourceSite::TakenCapture),
    ProductionMutant::DroppedSiteLocation(ResourceSite::LinearOrigin),
    ProductionMutant::DroppedSiteLocation(ResourceSite::LinearIf),
    ProductionMutant::SkippedLinearDrop,
    ProductionMutant::SelectedBranchOnly,
    ProductionMutant::UnguardedText,
    ProductionMutant::WriteThrough(CopySite::Stack),
    ProductionMutant::WriteThrough(CopySite::Dips),
    ProductionMutant::WriteThrough(CopySite::Captures),
    ProductionMutant::WriteThrough(CopySite::Literals),
    ProductionMutant::ShallowLiteral,
];

/// The first of `MUTANTS` are in a fused instruction, and those after them in
/// a fast path. Without these they are gone.
const FUSED_MUTANTS: usize = 4;
const FAST_MUTANTS: usize = 5;

/// Planted defects (AGENTS.md rule 9): with any one, the corpus
/// comparison fails, and so it does without the fused instructions and the
/// fast paths for those that are not in one.
#[test]
fn a_planted_defect_in_the_production_executor_fails_the_corpus() {
    let corpus: Vec<_> = production_corpus()
        .into_iter()
        .map(|case| (conformance_run(&case), case))
        .collect();
    for (index, mutant) in MUTANTS.into_iter().enumerate() {
        let needs = match index {
            0..FUSED_MUTANTS => Paths::Fused,
            index if index < FUSED_MUTANTS + FAST_MUTANTS => Paths::Fast,
            _ => Paths::Handlers,
        };
        for paths in [Paths::Fused, Paths::Fast, Paths::Handlers] {
            let detected = corpus.iter().any(|(reference, case)| {
                production_against(case, reference, Some(mutant), paths).is_err()
            });
            assert_eq!(detected, paths >= needs, "{mutant:?} on {paths:?}");
        }
    }
}

/// A defect both executors would share is caught only by the expected
/// results: a wrong expected stack fails even though the two agree.
#[test]
fn a_wrong_expected_result_fails_although_the_executors_agree() {
    let mut wrong = case(
        "sum-to",
        bench::SUM_TO,
        vec![Value::Int(10)],
        Some(vec![Value::Int(56)]),
    );
    assert!(production_verdict(&wrong).is_err());
    wrong.expected = None;
    assert_eq!(production_verdict(&wrong), Ok(Agreement::Agree));
}

#[test]
fn the_unit_tests_cross_check_every_conformance_run() {
    let before = CROSS_CHECKS.with(|count| count.get());
    let image = production_image(bench::SUM_TO);
    let outcome =
        execute_diagnostic_with_stack(&image, vec![Value::Int(5)], 1000, &default_registry());
    assert!(matches!(outcome, ExecutionOutcome::Complete(_)));
    assert_eq!(CROSS_CHECKS.with(|count| count.get()), before + 1);
}

#[test]
fn the_cross_check_rejects_a_disagreeing_result() {
    let image = production_image(bench::SUM_TO);
    let registry = default_registry();
    let conformance = conformance_diagnostic_entry(
        &image,
        "main",
        vec![Value::Int(4)],
        1000,
        &registry,
        None,
        None,
        MAX_TRACE_EVENTS,
    );
    let mut production = execute_production(
        &image,
        "main",
        vec![Value::Int(4)],
        &registry,
        limits_for_fuel(1000),
    );
    assert_eq!(
        compare_production(&conformance, &production, false),
        Ok(Agreement::Agree)
    );
    production.cost.kernel += 1;
    assert!(compare_production(&conformance, &production, false).is_err());
    production.cost.kernel -= 1;
    production.stack = vec![Value::Int(11)];
    assert!(compare_production(&conformance, &production, false).is_err());
}

fn production_request(request: &str, executor: &str) -> String {
    let at = request.rfind(",\"fuel\":").expect("a fuel member");
    let mut changed = String::from(&request[..at]);
    changed.push(',');
    changed.push_str(executor);
    changed.push('}');
    changed
}

fn member_int(value: &Json, name: &str) -> i64 {
    match value.member(name) {
        Some(Json::Int(number)) => *number,
        other => panic!("{name} is not an integer: {other:?}"),
    }
}

#[test]
fn vm_run_selects_the_production_executor_by_an_additive_member() {
    let code = "[{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":3}},\
                    {\"op\":\"push-quote\",\"quotation\":{\"kind\":\"quotation\",\"code\":[\
                    {\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":4}},\
                    {\"op\":\"prim\",\"primitive\":\"int.add\"}],\"captures\":[],\"consumed\":[]}},\
                    {\"op\":\"call\"}]";
    let conformance_request = adapter_request("main", code, 100);
    let conformance = response_of(&conformance_request);
    // The pinned request, with `executor` set to the default, is unchanged.
    let explicit = response_of(&production_request(
        &conformance_request,
        "\"executor\":\"conformance\",\"fuel\":100",
    ));
    assert_eq!(render_json(&explicit), render_json(&conformance));

    let production = response_of(&production_request(
        &conformance_request,
        "\"executor\":\"production\"",
    ));
    assert_eq!(member_str(&production, "executor"), "production");
    assert_eq!(member_str(&production, "status"), "success");
    assert!(production.member("trace").is_none());
    assert!(production.member("frames").is_none());
    assert_eq!(
        render_json(production.member("stack").expect("stack")),
        render_json(conformance.member("stack").expect("stack"))
    );
    let (cost, expected) = (
        production.member("cost").expect("cost"),
        conformance.member("cost").expect("cost"),
    );
    for name in ["steps", "total", "kernel"] {
        assert_eq!(member_int(cost, name), member_int(expected, name), "{name}");
    }

    let limited = response_of(&production_request(
        &conformance_request,
        "\"executor\":\"production\",\"limits\":{\"steps\":2}",
    ));
    assert_eq!(member_str(&limited, "status"), "limit");
    assert_eq!(member_str(&limited, "limit"), "step-limit");
    assert_eq!(
        member_int(limited.member("cost").expect("cost"), "steps"),
        2
    );
}

#[test]
fn vm_run_refuses_mixed_or_unknown_executor_members() {
    let request = adapter_request("main", "[{\"op\":\"drop\"}]", 100);
    for changed in [
        // Fuel belongs to the conformance executor.
        production_request(&request, "\"executor\":\"production\",\"fuel\":100"),
        // So does the trace.
        production_request(&request, "\"executor\":\"production\",\"trace\":false"),
        // Limits belong to the production executor.
        production_request(&request, "\"fuel\":100,\"limits\":{\"steps\":1}"),
        production_request(&request, "\"executor\":\"fast\",\"fuel\":100"),
        production_request(
            &request,
            "\"executor\":\"production\",\"limits\":{\"depth\":1}",
        ),
        production_request(
            &request,
            "\"executor\":\"production\",\"limits\":{\"steps\":-1}",
        ),
        production_request(&request, "\"executor\":\"production\",\"limits\":[]"),
    ] {
        let error = vm_run(&changed).expect_err("refused");
        assert_eq!(error.code, "invalid-request", "{changed}");
    }
    // A production fault carries the conformance trap code.
    let trap = response_of(&production_request(&request, "\"executor\":\"production\""));
    assert_eq!(member_str(&trap, "status"), "trap");
    assert_eq!(member_str(&trap, "trap"), "stack-fault");
}

/// The kernel charge of the instruction that faulted, by hand from the costs of
/// `target-spec.md`: a primitive that fails is charged, one instruction whose
/// operand is missing is not.
#[test]
fn a_production_fault_says_what_the_faulting_instruction_was_charged() {
    let int = |value: i64| {
        format!("{{\"op\":\"push-literal\",\"literal\":{{\"kind\":\"int\",\"value\":{value}}}}}")
    };
    let div = "{\"op\":\"prim\",\"primitive\":\"int.div\"}";
    let word = "{\"op\":\"call-word\",\"name\":\"none\"}";
    let drop = "{\"op\":\"drop\"}";
    for (code, trap, kernel, fault) in [
        (
            format!("[{},{},{div}]", int(1), int(0)),
            "primitive-fault",
            3,
            1,
        ),
        (format!("[{},{word}]", int(1)), "unknown-word", 2, 1),
        (format!("[{},{drop},{drop}]", int(1)), "stack-fault", 2, 0),
    ] {
        let answer = response_of(&production_request(
            &adapter_request("main", &code, 9),
            "\"executor\":\"production\"",
        ));
        assert_eq!(member_str(&answer, "trap"), trap, "{code}");
        let cost = answer.member("cost").expect("cost");
        assert_eq!(member_int(cost, "kernel"), kernel, "{code}");
        assert_eq!(member_int(&answer, "fault_kernel_cost"), fault, "{code}");
    }
}

/// The documented default budgets (32 MiB of frames, 64 MiB of slots at
/// their final size) rest on these sizes.
#[test]
fn production_frames_and_slots_have_the_documented_sizes() {
    assert!(core::mem::size_of::<ProdFrame>() <= 32);
    assert!(core::mem::size_of::<ProdSlot>() <= 16);
}

const VERIFICATION: &str = "{\"schema\":\"firth.vm-verification.v1\",\
        \"admission\":\"structural-digest-recheck\",\
        \"image_evidence\":\"legacy-content-identifiers-not-authenticated-proofs\",\
        \"refinements\":\"not-checked\",\
        \"patch_admission\":\"external-verifier-unauthenticated\"}";

/// A whole production response, from its status-specific members, of a run
/// without a world.
fn expected_response(members: &str) -> Json {
    let mut text = String::from("{\"request_id\":\"r1\",\"executor\":\"production\",");
    text.push_str(members);
    text.push_str(",\"world_observation\":{\"states\":[]},\"verification\":");
    text.push_str(VERIFICATION);
    text.push('}');
    parse_json(&text).expect("the expected response parses")
}

/// The production response for each status, every member written by hand
/// from `target-spec.md` ("Production executor"): one charge per literal
/// and per `drop`, nothing charged for the faulting instruction, whose
/// operand was missing.
#[test]
fn production_responses_carry_the_documented_members() {
    let one = "{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":1}}";
    let drop = "{\"op\":\"drop\"}";
    let run = |code: String, members: &str| {
        response_of(&production_request(
            &adapter_request("main", &code, 1),
            members,
        ))
    };
    assert_eq!(
        run(format!("[{one}]"), "\"executor\":\"production\""),
        expected_response(
            "\"status\":\"success\",\"stack\":[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":1}}],\
                 \"cost\":{\"steps\":1,\"total\":1,\"kernel\":1},\"trap\":null,\
                 \"trap_subcode\":null,\"location\":null,\"fault_kernel_cost\":null,\"limit\":null"
        )
    );
    assert_eq!(
        run(
            format!("[{one},{one},{drop},{drop},{drop}]"),
            "\"executor\":\"production\""
        ),
        expected_response(
            "\"status\":\"trap\",\"stack\":[],\
                 \"cost\":{\"steps\":4,\"total\":4,\"kernel\":4},\"trap\":\"stack-fault\",\
                 \"trap_subcode\":\"\",\
                 \"location\":{\"word\":\"main\",\"pc\":4,\"image_version\":1},\"fault_kernel_cost\":0,\"limit\":null"
        )
    );
    assert_eq!(
        run(
            format!("[{one},{one},{one}]"),
            "\"executor\":\"production\",\"limits\":{\"steps\":2}"
        ),
        expected_response(
            "\"status\":\"limit\",\
                 \"stack\":[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":1}},{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":1}}],\
                 \"cost\":{\"steps\":2,\"total\":2,\"kernel\":2},\"trap\":null,\
                 \"trap_subcode\":null,\"location\":null,\"fault_kernel_cost\":null,\"limit\":\"step-limit\""
        )
    );
    let stack = run(
        format!("[{one},{one}]"),
        "\"executor\":\"production\",\"limits\":{\"stack\":1}",
    );
    assert_eq!(member_str(&stack, "status"), "limit");
    assert_eq!(member_str(&stack, "limit"), "stack-limit");
    let frames = run(
        format!("[{one}]"),
        "\"executor\":\"production\",\"limits\":{\"frames\":0}",
    );
    assert_eq!(member_str(&frames, "limit"), "frame-limit");
    assert_eq!(frames.member("stack"), Some(&Json::Array(Vec::new())));
}
