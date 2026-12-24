// The I/O primitives on a scripted world, on both executors. Every expected
// stack and world here is written by hand from `target-spec.md`, "Host
// interface", not taken from a run (AGENTS.md rule 10).

/// A world with this input and nothing else.
fn input(stdin: &[u8]) -> WorldState {
    WorldState {
        stdin: stdin.to_vec(),
        ..WorldState::default()
    }
}

fn readable(contents: &[u8]) -> FileEntry {
    FileEntry {
        contents: Some(contents.to_vec()),
        writable: true,
    }
}

/// Files `b` (`old`), `ro` (`keep`, not writable) and `secret` (not
/// readable), and the arguments `-l` and a byte that is no UTF-8.
fn world_with_files() -> WorldState {
    WorldState {
        args: vec![b"-l".to_vec(), vec![0xff]],
        files: [
            (b"b".to_vec(), readable(b"old")),
            (
                b"ro".to_vec(),
                FileEntry {
                    writable: false,
                    ..readable(b"keep")
                },
            ),
            (
                b"secret".to_vec(),
                FileEntry {
                    contents: None,
                    writable: true,
                },
            ),
        ]
        .into(),
        ..WorldState::default()
    }
}

/// `world_with_files` after `name` was written.
fn after_write(name: &[u8], contents: &[u8]) -> WorldState {
    let mut world = world_with_files();
    world.files.insert(name.to_vec(), readable(contents));
    world
}

fn push_text(bytes: &[u8]) -> Instruction {
    instruction(Op::PushLiteral, Some(Operand::Literal(text(bytes))))
}

/// A main word and what it must do: the stack above the `World`, and the
/// world it leaves.
struct WorldCase {
    name: &'static str,
    code: Vec<Instruction>,
    from: WorldState,
    stack: Vec<Value>,
    left: WorldState,
}

fn world_cases() -> Vec<WorldCase> {
    let mut cases = Vec::new();
    let mut add = |name, code, from: WorldState, stack, left| {
        cases.push(WorldCase {
            name,
            code,
            from,
            stack,
            left,
        });
    };
    let yes = || Value::Bool(true);
    let no = || Value::Bool(false);
    let line = || vec![prim("io.read-line")];
    add(
        "a line keeps its newline and leaves the rest",
        line(),
        input(b"ab\ncd"),
        vec![text(b"ab\n"), yes()],
        input(b"cd"),
    );
    add(
        "a last line without a newline is a line",
        line(),
        input(b"cd"),
        vec![text(b"cd"), yes()],
        input(b""),
    );
    add(
        "an empty line is not the end",
        line(),
        input(b"\n"),
        vec![text(b"\n"), yes()],
        input(b""),
    );
    add(
        "the end of input",
        line(),
        input(b""),
        vec![text(b""), no()],
        input(b""),
    );
    add(
        "a carriage return is an ordinary byte",
        line(),
        input(b"\r\n\r"),
        vec![text(b"\r\n"), yes()],
        input(b"\r"),
    );
    add(
        "all the input, whatever its bytes",
        vec![prim("io.read-all")],
        input(b"a\n\xff\0"),
        vec![text(b"a\n\xff\0")],
        input(b""),
    );
    add(
        "nothing is left after all the input",
        vec![
            prim("io.read-all"),
            instruction(Op::Drop, None),
            prim("io.read-line"),
        ],
        input(b"a\nb"),
        vec![text(b""), no()],
        input(b""),
    );
    add(
        "writes append, each to its own stream",
        vec![
            push_text(b"a\n"),
            prim("io.write-out"),
            push_text(b"\xff"),
            prim("io.write-err"),
            push_text(b"b"),
            prim("io.write-out"),
        ],
        WorldState {
            stdout: b"0".to_vec(),
            stderr: b"1".to_vec(),
            ..WorldState::default()
        },
        vec![],
        WorldState {
            stdout: b"0a\nb".to_vec(),
            stderr: b"1\xff".to_vec(),
            ..WorldState::default()
        },
    );
    add(
        "the number of arguments",
        vec![prim("io.arg-count")],
        world_with_files(),
        vec![Value::Int(2)],
        world_with_files(),
    );
    for (name, index, argument, ok) in [
        ("the first argument", 0, &b"-l"[..], true),
        ("an argument that is no UTF-8", 1, b"\xff", true),
        ("past the last argument", 2, b"", false),
        ("a negative argument index", -1, b"", false),
        ("the least argument index", i64::MIN, b"", false),
    ] {
        add(
            name,
            vec![push_int(index), prim("io.arg")],
            world_with_files(),
            vec![text(argument), Value::Bool(ok)],
            world_with_files(),
        );
    }
    for (name, file, contents, ok) in [
        ("a file", &b"b"[..], &b"old"[..], true),
        ("a file that is not writable", b"ro", b"keep", true),
        ("no such file", b"a", b"", false),
        ("an unreadable file", b"secret", b"", false),
        ("the empty name", b"", b"", false),
        ("a name with a zero byte", b"b\0", b"", false),
    ] {
        add(
            name,
            vec![push_text(file), prim("io.read-file")],
            world_with_files(),
            vec![text(contents), Value::Bool(ok)],
            world_with_files(),
        );
    }
    for (name, file, ok) in [
        ("a new file", &b"a"[..], true),
        ("a file already there", b"b", true),
        ("a file that could not be read", b"secret", true),
        ("a read-only file is kept", b"ro", false),
        ("the empty name is not written", b"", false),
        ("a name with a zero byte is not written", b"b\0", false),
    ] {
        add(
            name,
            vec![push_text(file), push_text(b"n"), prim("io.write-file")],
            world_with_files(),
            vec![Value::Bool(ok)],
            if ok {
                after_write(file, b"n")
            } else {
                world_with_files()
            },
        );
    }
    cases
}

/// Runs `main` on both executors over a copy of `host`, checks that they
/// agree on the outcome and gives the production report.
fn run_on_both<H: Host + Clone>(code: &[Instruction], host: &H) -> [(ProductionReport, H); 2] {
    let image = main_image(code.to_vec());
    let registry = default_registry();
    let mut reference = host.clone();
    let conformance = execute_world(&image, "main", 1000, &registry, &mut reference);
    let mut own = host.clone();
    // Unlike `execute_production_world`, this gives the stack of a run that memory ended.
    let production = ProductionProgram::load(&image, &registry)
        .expect("a sound program")
        .run_world("main", limits_for_fuel(1000), &mut own);
    assert_eq!(
        compare_production(&conformance, &production, false),
        Ok(Agreement::Agree)
    );
    [(production.clone(), reference), (production, own)]
}

/// The cases that do not end as written when `host` makes the world's host.
fn failing_cases<H: Host + Clone>(
    host: impl Fn(WorldState) -> H,
    state: impl Fn(H) -> WorldState,
) -> Vec<&'static str> {
    let mut failing = Vec::new();
    for case in world_cases() {
        let mut stack = vec![Value::World];
        stack.extend(case.stack);
        for (report, left) in run_on_both(&case.code, &host(case.from.clone())) {
            let good = report.status == ProductionStatus::Complete
                && report.stack == stack
                && report.cost.kernel == case.code.len() as u64
                && state(left) == case.left;
            if !good && !failing.contains(&case.name) {
                failing.push(case.name);
            }
        }
    }
    failing
}

#[test]
fn each_io_primitive_does_what_the_specification_states() {
    assert_eq!(
        failing_cases(ScriptedHost::new, ScriptedHost::into_state),
        Vec::<&str>::new()
    );
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum HostDefect {
    DropsTheLastByteWritten,
    StripsTheNewline,
    ReportsTheEndAsALine,
    AppendsToAFile,
    WritesAReadOnlyFile,
}

/// A scripted host with one planted defect.
#[derive(Clone)]
struct DefectiveHost {
    inner: ScriptedHost,
    defect: HostDefect,
}

impl Host for DefectiveHost {
    fn read_line(&mut self, out: &mut Vec<u8>) -> Result<bool, HostError> {
        let ok = self.inner.read_line(out)?;
        if self.defect == HostDefect::StripsTheNewline && out.last() == Some(&b'\n') {
            out.pop();
        }
        Ok(ok || self.defect == HostDefect::ReportsTheEndAsALine)
    }

    fn read_all(&mut self, out: &mut Vec<u8>) -> Result<(), HostError> {
        self.inner.read_all(out)
    }

    fn write(&mut self, stream: Stream, bytes: &[u8]) -> Result<(), HostError> {
        let kept = if self.defect == HostDefect::DropsTheLastByteWritten {
            bytes.len().saturating_sub(1)
        } else {
            bytes.len()
        };
        self.inner.write(stream, &bytes[..kept])
    }

    fn arg_count(&self) -> u64 {
        self.inner.arg_count()
    }

    fn arg(&self, index: u64) -> Option<&[u8]> {
        self.inner.arg(index)
    }

    fn read_file(&mut self, name: &[u8], out: &mut Vec<u8>) -> Result<bool, HostError> {
        self.inner.read_file(name, out)
    }

    fn write_file(&mut self, name: &[u8], contents: &[u8]) -> Result<bool, HostError> {
        let mut whole = Vec::new();
        if self.defect == HostDefect::AppendsToAFile {
            self.inner.read_file(name, &mut whole)?;
        }
        whole.extend_from_slice(contents);
        if self.defect == HostDefect::WritesAReadOnlyFile
            && let Some(entry) = self.inner.state.files.get_mut(name)
        {
            entry.writable = true;
        }
        self.inner.write_file(name, &whole)
    }

    fn finish(&mut self) -> Result<(), HostError> {
        self.inner.finish()
    }
}

/// The table above rejects each planted defect (rule 9), and on a case that
/// is about it.
#[test]
fn the_world_cases_reject_every_planted_host_defect() {
    for (defect, case) in [
        (
            HostDefect::DropsTheLastByteWritten,
            "writes append, each to its own stream",
        ),
        (
            HostDefect::StripsTheNewline,
            "a line keeps its newline and leaves the rest",
        ),
        (HostDefect::ReportsTheEndAsALine, "the end of input"),
        (HostDefect::AppendsToAFile, "a file already there"),
        (HostDefect::WritesAReadOnlyFile, "a read-only file is kept"),
    ] {
        let failing = failing_cases(
            |world| DefectiveHost {
                inner: ScriptedHost::new(world),
                defect,
            },
            |host| host.inner.into_state(),
        );
        assert!(failing.contains(&case), "{defect:?}: {failing:?}");
    }
}

/// Runs a write under every small allocation budget and gives the budgets
/// under which the run reported an allocation failure at the write although
/// the bytes had gone out; and how many failed at the write at all.
fn effects_reported_as_undone() -> (Vec<usize>, usize) {
    let image = main_image(vec![prim("io.write-out")]);
    let mut wrong = Vec::new();
    let mut refused = 0;
    for budget in 0..16 {
        let mut host = ScriptedHost::default();
        let outcome = conformance_diagnostic_entry(
            &image,
            "main",
            vec![Value::World, text(b"once")],
            8,
            &default_registry(),
            Some(budget),
            Some(&mut host),
            MAX_TRACE_EVENTS,
        );
        let stdout = host.into_state().stdout;
        match outcome {
            ExecutionOutcome::Complete(report) => {
                assert_eq!(report.stack, vec![Value::World]);
                assert_eq!(stdout, b"once");
            }
            ExecutionOutcome::Trap(trap) => {
                assert_eq!(trap.error, VmError::AllocationFailure);
                assert_eq!(trap.stack, vec![Value::World, text(b"once")]);
                refused += usize::from(trap.location.is_some());
                if !stdout.is_empty() || trap.io_ops != 0 {
                    wrong.push(budget);
                }
            }
        }
    }
    (wrong, refused)
}

/// An allocation failure rolls the instruction back, so it must come before
/// the effect. The planted defect calls the host first.
#[test]
fn room_for_the_results_is_reserved_before_the_effect() {
    let (wrong, refused) = effects_reported_as_undone();
    assert!(wrong.is_empty(), "{wrong:?}");
    assert!(refused > 0, "no budget failed at the write");
    IO_MUTANT.with(|mutant| mutant.set(Some(IoMutant::EffectBeforeReserve)));
    let (wrong, _) = effects_reported_as_undone();
    IO_MUTANT.with(|mutant| mutant.set(None));
    assert!(!wrong.is_empty(), "the planted defect was not noticed");
}

/// The exception to that rule: a failure after an effect inside a called
/// quotation is rolled back to the call. The stack is then the one before
/// the call, and `io_ops` alone tells that the outside has changed.
#[test]
fn a_rolled_back_call_reports_the_effect_it_cannot_undo() {
    let body = vec![prim("io.write-out"), push_text(b"xx"), prim("io.write-out")];
    let image = main_image(vec![
        instruction(
            Op::PushQuote,
            Some(Operand::Quote(Quotation {
                code: body,
                consumed: Vec::new(),
                captures: Vec::new(),
            })),
        ),
        instruction(Op::Call, None),
    ]);
    let mut seen = 0;
    for budget in 0..16 {
        let mut host = ScriptedHost::default();
        let outcome = conformance_diagnostic_entry(
            &image,
            "main",
            vec![Value::World, text(b"once")],
            16,
            &default_registry(),
            Some(budget),
            Some(&mut host),
            MAX_TRACE_EVENTS,
        );
        let stdout = host.into_state().stdout;
        if let ExecutionOutcome::Trap(trap) = outcome
            && stdout == b"once"
        {
            assert_eq!(trap.error, VmError::AllocationFailure);
            assert_eq!(trap.location.map(|at| at.pc), Some(1));
            assert_eq!(trap.stack[..2], [Value::World, text(b"once")]);
            assert_eq!(trap.stack.len(), 3);
            assert_eq!(trap.io_ops, 1);
            seen += 1;
        }
    }
    assert!(seen > 0, "no budget failed between the two writes");
}

/// Operands are checked before the host is called or the call counted, also
/// under a definition whose declared shape is not the primitive's own.
#[test]
fn an_operand_of_another_type_never_reaches_the_host() {
    let int = || Slot::Value(Value::Int(0));
    let words = || Slot::Value(text(b"f"));
    for (op, operands) in [
        (IoOp::WriteOut, vec![int()]),
        (IoOp::WriteErr, vec![int()]),
        (IoOp::Arg, vec![words()]),
        (IoOp::ReadFile, vec![int()]),
        (IoOp::WriteFile, vec![int(), words()]),
        (IoOp::WriteFile, vec![words(), int()]),
    ] {
        let mut stack = vec![Slot::WorldMarker];
        stack.extend(operands);
        let mut host = ScriptedHost::default();
        let mut io_ops = 0;
        let result = run_io(op, &mut stack, None, &mut host, &mut io_ops);
        assert_eq!(result, Err(VmError::TypeFault), "{op:?}");
        assert_eq!(io_ops, 0, "{op:?}");
        assert_eq!(host.into_state(), WorldState::default(), "{op:?}");
    }
}

/// An effect asks for no more stack than its results take beyond its
/// operands: with exactly that much free, the stack does not move.
#[test]
fn an_effect_reserves_only_what_it_adds() {
    let words = || Slot::Value(text(b"f"));
    for (op, operands, results) in [
        (IoOp::ReadLine, vec![], 2),
        (IoOp::ReadAll, vec![], 1),
        (IoOp::WriteOut, vec![words()], 0),
        (IoOp::WriteErr, vec![words()], 0),
        (IoOp::ArgCount, vec![], 1),
        (IoOp::Arg, vec![Slot::Value(Value::Int(0))], 2),
        (IoOp::ReadFile, vec![words()], 2),
        (IoOp::WriteFile, vec![words(), words()], 1),
    ] {
        let before = 1 + operands.len();
        let after = 1 + results;
        let mut stack = Vec::with_capacity(before.max(after));
        stack.push(Slot::WorldMarker);
        stack.extend(operands);
        let capacity = stack.capacity();
        let mut host = ScriptedHost::default();
        run_io(op, &mut stack, None, &mut host, &mut 0).expect("the effect");
        assert_eq!(stack.len(), after, "{op:?}");
        assert_eq!(stack.capacity(), capacity, "{op:?}");
    }
}

/// Memory that runs out while the host copies bytes is the host's failure,
/// for every primitive that copies: the host was called.
#[test]
fn memory_the_host_lacks_is_a_host_error() {
    let world = WorldState {
        stdin: b"x\n".to_vec(),
        args: vec![b"a".to_vec()],
        files: [(
            b"f".to_vec(),
            FileEntry {
                contents: Some(b"y".to_vec()),
                writable: true,
            },
        )]
        .into(),
        ..WorldState::default()
    };
    let zero = instruction(Op::PushLiteral, Some(Operand::Literal(Value::Int(0))));
    for code in [
        vec![prim("io.read-line")],
        vec![prim("io.read-all")],
        vec![zero, prim("io.arg")],
        vec![push_text(b"f"), prim("io.read-file")],
        vec![push_text(b"z"), prim("io.write-out")],
        vec![push_text(b"f"), push_text(b"z"), prim("io.write-file")],
    ] {
        let host = ScriptedHost::new(world.clone());
        NO_MEMORY.with(|failing| failing.set(true));
        let reports = run_on_both(&code, &host);
        NO_MEMORY.with(|failing| failing.set(false));
        for (report, _) in reports {
            let ProductionStatus::Trap { error, .. } = &report.status else {
                panic!("expected a trap, got {:?}", report.status)
            };
            assert_eq!(*error, VmError::HostError(HostError::Allocation));
            assert_eq!(report.io_ops, 1);
            assert_eq!(report.stack.len(), code.len());
        }
    }
}

/// A host that fails ends the run with a trap of its own class, charged and
/// located, with the stack as it was. What was written before stays written.
#[test]
fn a_host_failure_is_a_classified_trap_and_undoes_nothing() {
    let code = [
        push_text(b"kept"),
        prim("io.write-out"),
        push_text(b"lost"),
        prim("io.write-err"),
    ];
    let failing_after = |bytes| ScriptedHost {
        fail_writes_after: Some(bytes),
        ..ScriptedHost::default()
    };
    for (report, left) in run_on_both(&code, &failing_after(7)) {
        let ProductionStatus::Trap { error, location } = &report.status else {
            panic!("expected a trap, got {:?}", report.status)
        };
        assert_eq!(*error, VmError::HostError(HostError::Io));
        assert_eq!(error.stable_code(), "host-error");
        assert_eq!(error.stable_subcode(), "io");
        assert_eq!(location.as_ref().map(|at| at.pc), Some(3));
        assert_eq!(report.stack, vec![Value::World, text(b"lost")]);
        assert_eq!(report.cost.kernel, 4);
        assert_eq!(report.io_ops, 2);
        let left = left.into_state();
        assert_eq!((left.stdout, left.stderr), (b"kept".to_vec(), Vec::new()));
    }
    // One byte more is allowed, and the same program completes.
    for (report, _) in run_on_both(&code, &failing_after(8)) {
        assert_eq!(report.status, ProductionStatus::Complete);
    }
}

/// A host with more arguments than an `Int` counts.
#[derive(Clone)]
struct CrowdedHost(u64);

impl Host for CrowdedHost {
    fn read_line(&mut self, _: &mut Vec<u8>) -> Result<bool, HostError> {
        Ok(false)
    }
    fn read_all(&mut self, _: &mut Vec<u8>) -> Result<(), HostError> {
        Ok(())
    }
    fn write(&mut self, _: Stream, _: &[u8]) -> Result<(), HostError> {
        Ok(())
    }
    fn arg_count(&self) -> u64 {
        self.0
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

#[test]
fn an_argument_count_that_is_no_int_is_a_fault() {
    for (report, _) in run_on_both(&[prim("io.arg-count")], &CrowdedHost(i64::MAX as u64)) {
        assert_eq!(report.stack, vec![Value::World, Value::Int(i64::MAX)]);
    }
    for (report, _) in run_on_both(&[prim("io.arg-count")], &CrowdedHost(1 << 63)) {
        assert!(matches!(
            report.status,
            ProductionStatus::Trap {
                error: VmError::PrimitiveFault,
                ..
            }
        ));
        assert_eq!(report.stack, vec![Value::World]);
    }
}

/// A registry entry that gives an effect the shape of a pure primitive
/// cannot have it: `run_io` looks for the `World` itself.
#[test]
fn an_effect_registered_without_a_world_does_not_happen() {
    let mut registry = default_registry();
    registry.definitions.push(PrimitiveDefinition {
        key: key("node.make[Sneaky,0]"),
        cost: 1,
        body: PrimitiveBody::Io(IoOp::WriteOut),
        input: Vec::new(),
        output: Vec::new(),
    });
    let image = main_image(vec![prim("node.make[Sneaky,0]")]);
    for (stack, error) in [
        (vec![], VmError::StackFault),
        (vec![text(b"x")], VmError::StackFault),
        (vec![Value::Int(1), text(b"x")], VmError::TypeFault),
    ] {
        let production = execute_production(
            &image,
            "main",
            stack.clone(),
            &registry,
            ProductionLimits::default(),
        );
        assert_eq!(production.io_ops, 0);
        assert!(
            matches!(&production.status, ProductionStatus::Trap { error: found, .. } if *found == error)
        );
        let ExecutionOutcome::Trap(trap) =
            execute_diagnostic_with_stack(&image, stack, 8, &registry)
        else {
            panic!("expected a trap")
        };
        assert_eq!((trap.error, trap.io_ops), (error, 0));
    }
}

#[test]
fn a_program_type_takes_the_world_alone_and_gives_it_back() {
    for (word_type, program) in [
        (
            "(forallρ;ρ,v0:World^linear--ρ,v0:World^linear)",
            Some(ProgramType::Plain),
        ),
        (
            "(forallρ;ρ,v0:World^linear--ρ,v0:World^linear,v1:Int^many)",
            Some(ProgramType::WithStatus),
        ),
        ("(w:World^linear--w:World^linear)", Some(ProgramType::Plain)),
        (
            "(w:World^linear--w:World^linear,s:Int)",
            Some(ProgramType::WithStatus),
        ),
        ("(w:World^linear--w:World^linear,s:Int^linear)", None),
        ("(--)", None),
        ("(forallρ;ρ--ρ)", None),
        ("(forallρ;ρ,v0:World^linear--ρ)", None),
        ("(forallρ;ρ--ρ,v0:World^linear)", None),
        (
            "(forallρ;ρ,v0:World^linear--ρ,v0:World^linear,v1:Bool^many)",
            None,
        ),
        (
            "(forallρ;ρ,v0:World^linear--ρ,v1:Int^many,v0:World^linear)",
            None,
        ),
        (
            "(forallρ;ρ,v1:Int^many,v0:World^linear--ρ,v1:Int^many,v0:World^linear)",
            None,
        ),
        (
            "(forallρ;ρ,v0:World^linear--ρ,v0:World^linear,v1:Int^many,v2:Int^many)",
            None,
        ),
        ("World^linear--World^linear", None),
    ] {
        assert_eq!(program_type(word_type), program, "{word_type}");
    }
}

/// `adapter_request` with a `world` member.
fn world_request(code: &str, world: &str) -> String {
    let base = adapter_request("main", code, 64);
    let mut request = String::from(&base[..base.len() - 1]);
    request.push_str(",\"world\":");
    request.push_str(world);
    request.push('}');
    request
}

const SCRIPT: &str = r#"{"stdin":"a\nb","args":["-l",{"bytes":[255]}],"files":[{"name":"f","contents":"x"},{"name":"ro","contents":"y","writable":false},{"name":"s","unreadable":true}],"stdout":"","stderr":""}"#;

/// Copies the first line to standard output and gives back whether there
/// was one.
const COPY_LINE: &str = r#"[{"op":"prim","primitive":"io.read-line"},{"op":"drop"},{"op":"prim","primitive":"io.write-out"}]"#;

#[test]
fn vm_run_runs_a_program_over_a_world_and_reports_the_one_it_leaves() {
    let request = world_request(COPY_LINE, SCRIPT);
    let left = SCRIPT
        .replace(r#""stdin":"a\nb""#, r#""stdin":"b""#)
        .replace(r#""stdout":"""#, r#""stdout":"a\n""#);
    let states = parse_json(&alloc::format!("{{\"states\":[{left}]}}")).expect("document");
    let stack = parse_json(r#"[{"kind":"world"}]"#).expect("document");
    for request in [
        request.clone(),
        request.replace(",\"fuel\":64", ",\"executor\":\"production\""),
    ] {
        let response = response_of(&request);
        assert_eq!(member_str(&response, "status"), "success");
        assert_eq!(response.member("stack"), Some(&stack));
        assert_eq!(response.member("world_observation"), Some(&states));
    }
    // A run that traps reports the world its effects left.
    let trapping = COPY_LINE.replace("}]", "},{\"op\":\"dup\"}]");
    let response = response_of(&world_request(&trapping, SCRIPT));
    assert_eq!(member_str(&response, "trap"), "resource-fault");
    assert_eq!(response.member("world_observation"), Some(&states));
}

#[test]
fn a_world_state_is_read_back_as_written_and_nothing_else_is_accepted() {
    let state =
        decode_world_state(&parse_json(SCRIPT).expect("document"), "world").expect("a world state");
    assert_eq!(state.stdin, b"a\nb");
    assert_eq!(state.args, vec![b"-l".to_vec(), vec![255]]);
    assert_eq!(state.files[&b"s"[..]].contents, None);
    assert!(!state.files[&b"ro"[..]].writable);
    assert_eq!(render_json(&world_state_json(&state)), SCRIPT);
    for (from, to) in [
        // A member missing, unknown or of another kind.
        (r#","stderr":"""#, ""),
        (r#""stdin""#, r#""input""#),
        (r#""args":["#, r#""env":[],"args":["#),
        (r#""stdout":"""#, r#""stdout":1"#),
        ("[255]", "[256]"),
        // A file with neither contents nor `unreadable`, or both.
        (r#","contents":"x""#, ""),
        (r#""contents":"x""#, r#""contents":"x","unreadable":true"#),
        (r#""unreadable":true"#, r#""unreadable":false"#),
        (r#""writable":false"#, r#""writable":0"#),
        (r#""writable":false"#, r#""mode":0"#),
        // Names out of order, twice, empty or with a zero byte.
        (r#""name":"f""#, r#""name":"z""#),
        (r#""name":"f""#, r#""name":"ro""#),
        (r#""name":"f""#, r#""name":"""#),
        (r#""name":"f""#, "\"name\":\"f\\u0000\""),
    ] {
        assert!(SCRIPT.contains(from), "{from}");
        let changed = SCRIPT.replacen(from, to, 1);
        assert_eq!(
            vm_run(&world_request(COPY_LINE, &changed))
                .expect_err(&changed)
                .code,
            "invalid-request",
            "{changed}"
        );
    }
    // The World is alone on the initial stack.
    let request = world_request("[]", SCRIPT).replace(
        "\"initial_stack\":[]",
        "\"initial_stack\":[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":7}}]",
    );
    assert_eq!(
        vm_run(&request).expect_err("a value below it").code,
        "invalid-request"
    );
}
