//! The production executor through the public API and the `vm-run` CLI:
//! recursion far past the conformance executor's 256 frames on a small
//! native stack, limits that stop a run with their own status, a run past the
//! conformance fuel cap, and constant-time element updates.

use std::io::Write;
use std::process::{Command, Stdio};

use firth_vm::{
    ExecutionOutcome, Image, MAX_FUEL, ProductionLimit, ProductionLimits, ProductionProgram,
    ProductionReport, ProductionStatus, Value, VmError, decode_fixture_line, default_registry,
    execute_diagnostic_with_stack, execute_production,
};

#[allow(dead_code)]
#[path = "../examples/production_bench/programs.rs"]
mod programs;

fn image<S: AsRef<str>>(words: &[(&str, S)]) -> Image {
    decode_fixture_line(&programs::fixture_row(words, &[]))
        .expect("well-formed program")
        .image
}

fn run(image: &Image, stack: Vec<Value>, limits: ProductionLimits) -> ProductionReport {
    execute_production(image, "main", stack, &default_registry(), limits)
}

/// Runs `body` on a thread with a 128 KiB native stack: far too small for
/// natively recursive execution of thousands of frames.
fn on_small_stack<T: Send + 'static>(body: impl FnOnce() -> T + Send + 'static) -> T {
    std::thread::Builder::new()
        .stack_size(128 * 1024)
        .spawn(body)
        .expect("thread starts")
        .join()
        .expect("no native stack overflow")
}

#[test]
fn non_tail_recursion_far_past_256_frames_completes() {
    let report = on_small_stack(|| {
        run(
            &image(programs::DEEP),
            vec![Value::Int(200_000)],
            ProductionLimits::default(),
        )
    });
    assert_eq!(report.status, ProductionStatus::Complete);
    assert_eq!(report.stack, vec![Value::Int(200_000)]);
    // The conformance executor refuses the same program past 256 frames,
    // which is the bound this test shows the production executor does not
    // have.
    let ExecutionOutcome::Trap(trap) = execute_diagnostic_with_stack(
        &image(programs::DEEP),
        vec![Value::Int(1_000)],
        MAX_FUEL,
        &default_registry(),
    ) else {
        panic!("the conformance executor has a call-depth bound");
    };
    assert_eq!(trap.error, VmError::CallDepthExceeded);
}

#[test]
fn runaway_recursion_stops_at_the_frame_budget() {
    let report = on_small_stack(|| {
        run(
            &image(programs::RUNAWAY),
            Vec::new(),
            ProductionLimits::default(),
        )
    });
    assert_eq!(
        report.status,
        ProductionStatus::Limit(ProductionLimit::Frames)
    );
    // One value per frame: the stack the run had when it stopped before
    // entering one frame more than the budget, not a crash and not a trap.
    assert_eq!(report.stack.len(), firth_vm::DEFAULT_PRODUCTION_MAX_FRAMES);

    let small = run(
        &image(programs::RUNAWAY),
        Vec::new(),
        ProductionLimits {
            max_frames: 10,
            ..ProductionLimits::default()
        },
    );
    assert_eq!(
        small.status,
        ProductionStatus::Limit(ProductionLimit::Frames)
    );
    // Ten frames, each of which pushed its value; the tenth `CALL_WORD` is
    // not run, so it is not charged.
    assert_eq!(small.stack, vec![Value::Int(1); 10]);
    assert_eq!(small.cost.steps, 19);
}

#[test]
fn the_step_limit_is_a_reported_stop() {
    let spin = image(&[("main", "word:main")]);
    let report = run(
        &spin,
        Vec::new(),
        ProductionLimits {
            max_steps: Some(1_000),
            ..ProductionLimits::default()
        },
    );
    assert_eq!(
        report.status,
        ProductionStatus::Limit(ProductionLimit::Steps)
    );
    assert_eq!(report.cost.steps, 1_000);
    assert_eq!(report.cost.word_entries, 1_000);
}

#[test]
fn the_stack_limit_is_a_reported_stop() {
    let grow = image(&[("main", "pushi:1 word:main")]);
    let report = run(
        &grow,
        Vec::new(),
        ProductionLimits {
            max_stack: 1_000,
            ..ProductionLimits::default()
        },
    );
    assert_eq!(
        report.status,
        ProductionStatus::Limit(ProductionLimit::Stack)
    );
    assert_eq!(report.stack.len(), 1_000);
}

#[test]
fn without_a_step_limit_a_run_goes_past_the_conformance_fuel_cap() {
    let n = 200_000;
    let report = run(
        &image(programs::SUM_TO),
        vec![Value::Int(n)],
        ProductionLimits::default(),
    );
    assert_eq!(report.status, ProductionStatus::Complete);
    assert_eq!(report.stack, vec![Value::Int(programs::expected_sum_to(n))]);
    assert!(report.cost.steps > 2 * MAX_FUEL, "{}", report.cost.steps);
}

/// The bytes of sequence payload a run of `body`, `count` times on a
/// sequence of `size` elements held once, copied (`copied_bytes`), with the
/// final sequence checked.
fn copied_by(program: &ProductionProgram, size: i64, count: i64, body: &str) -> u64 {
    let report = program.run(
        "main",
        vec![Value::Int(size), Value::Int(count)],
        ProductionLimits::default(),
    );
    assert_eq!(report.status, ProductionStatus::Complete);
    let [Value::PrimitiveValue { bytes, .. }] = report.stack.as_slice() else {
        panic!("expected one sequence, got {:?}", report.stack.len());
    };
    let grown = if body == programs::PUSH_BODY {
        count
    } else {
        0
    };
    assert_eq!(bytes.len() as i64, 8 * (size + grown));
    report.copied_bytes
}

/// Whether `body` copies none of the sequence's bytes at any size. This is
/// what the test checks, not a proof of constant time: `copied_bytes` does
/// not count the allocator moving a sequence when `push` grows it (amortised
/// by `Vec` growth), and an operation can be slow without copying.
fn copies_nothing(body: &str) -> Result<(), String> {
    let program = ProductionProgram::load(
        &image(&programs::sequence_operation(body)),
        &default_registry(),
    )
    .expect("loads");
    for size in [1_000, 10_000, 100_000] {
        let copied = copied_by(&program, size, 100, body);
        if copied != 0 {
            return Err(format!("{copied} bytes copied at {size} elements"));
        }
    }
    Ok(())
}

/// `set` and `push` on a sequence held once copy none of it, at 1e3, 1e4 and
/// 1e5 elements. A read that keeps its sequence (`pick`, then `seq.at[Int]`,
/// which consumes what it reads) copies the whole sequence each time, so the
/// same check rejects it: that is the known-bad input showing the check can
/// fail.
#[test]
fn element_updates_copy_nothing_at_any_size() {
    copies_nothing(programs::SET_BODY).expect("set copies nothing");
    copies_nothing(programs::PUSH_BODY).expect("push copies nothing");
    assert!(copies_nothing(programs::READ_BODY).is_err());
    let read = ProductionProgram::load(
        &image(&programs::sequence_operation(programs::READ_BODY)),
        &default_registry(),
    )
    .expect("loads");
    for size in [1_000, 10_000] {
        assert_eq!(
            copied_by(&read, size, 100, programs::READ_BODY),
            100 * 8 * size as u64
        );
    }
}

/// A `set` loop on a sequence held in a quotation's capture, as compiled
/// programs hold their locals: each iteration calls the quotation (its one
/// read of the capture is the last, so the sequence is moved out), sets
/// element 0, and quotes the sequence again (`quote` moves its input). By
/// that design nothing is copied: 0 bytes at every size.
#[test]
fn a_set_loop_on_a_captured_sequence_copies_nothing() {
    let words = [
        (
            "main",
            "prim:seq.empty[Int] roll:2 word:fill quote swap word:lp",
        ),
        programs::FILL,
        (
            "lp",
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
             pushq:[ pushi:1 prim:int.sub swap call pushi:0 pick:2 prim:seq.set[Int] \
                     quote swap word:lp ] if",
        ),
    ];
    let program = ProductionProgram::load(&image(&words), &default_registry()).expect("loads");
    for size in [1_000, 10_000, 100_000] {
        let report = program.run(
            "main",
            vec![Value::Int(size), Value::Int(100)],
            ProductionLimits::default(),
        );
        assert_eq!(report.status, ProductionStatus::Complete);
        assert_eq!(report.stack.len(), 1, "one quotation left");
        assert_eq!(report.copied_bytes, 0, "at {size} elements");
    }
}

/// The bytes a run of `code` over `stack` copies, with its final stack.
fn text_copies(code: &str, stack: Vec<Value>) -> (u64, Vec<Value>) {
    let report = run(
        &image(&[("main", code)]),
        stack,
        ProductionLimits::default(),
    );
    assert_eq!(report.status, ProductionStatus::Complete, "{code}");
    (report.copied_bytes, report.stack)
}

fn text_of(size: usize) -> Value {
    Value::PrimitiveValue {
        tag: 4,
        bytes: vec![b'a'; size],
    }
}

/// The guarded text primitives (`text.at`, `text.slice`, `text.concat`, and the
/// infallible `text.len`, `eq[Text]`, `text.lt`) copy none of a text they take,
/// at any size. `text.to-bytes` and `text.from-bytes` copy their input for undo:
/// that is the known-bad input showing the count can fail, and its size is
/// what each handler reads anyway.
#[test]
fn guarded_text_primitives_copy_nothing_at_any_size() {
    for size in [1_000, 100_000] {
        let int = |value: i64| Value::Int(value);
        for (code, stack, expected) in [
            ("prim:text.len", vec![text_of(size)], vec![int(size as i64)]),
            ("prim:text.at", vec![text_of(size), int(1)], vec![int(97)]),
            (
                "prim:text.slice",
                vec![text_of(size), int(1), int(3)],
                vec![text_of(2)],
            ),
            (
                "prim:text.concat",
                vec![text_of(size), text_of(1)],
                vec![text_of(size + 1)],
            ),
            (
                "prim:eq[Text]",
                vec![text_of(size), text_of(size)],
                vec![Value::Bool(true)],
            ),
            (
                "prim:text.lt",
                vec![text_of(size), text_of(size)],
                vec![Value::Bool(false)],
            ),
        ] {
            assert_eq!(text_copies(code, stack), (0, expected), "{code} at {size}");
        }
        let (copied, _) = text_copies("prim:text.to-bytes", vec![text_of(size)]);
        assert_eq!(copied, size as u64, "text.to-bytes copies its input");
        // A `Seq Int` of `size` elements holding 97 is 8 bytes an element;
        // `text.from-bytes` copies all of it and gives `size` bytes of `a`.
        let sequence = Value::PrimitiveValue {
            tag: 2,
            bytes: (0..size).flat_map(|_| 97_i64.to_le_bytes()).collect(),
        };
        let (copied, stack) = text_copies("prim:text.from-bytes", vec![sequence]);
        assert_eq!(copied, 8 * size as u64, "text.from-bytes copies its input");
        assert!(
            stack == vec![text_of(size)],
            "text.from-bytes gives {size} bytes of a"
        );
    }
}

#[test]
fn a_zero_frame_budget_stops_before_the_first_instruction() {
    let report = run(
        &image(programs::SUM_TO),
        vec![Value::Int(3)],
        ProductionLimits {
            max_frames: 0,
            ..ProductionLimits::default()
        },
    );
    assert_eq!(
        report.status,
        ProductionStatus::Limit(ProductionLimit::Frames)
    );
    assert_eq!(report.cost.steps, 0);
    assert_eq!(report.stack, vec![Value::Int(3)]);
}

#[test]
fn the_vm_run_cli_runs_a_production_request_without_a_trace() {
    let digest = |code: &[firth_vm::Instruction]| {
        firth_vm::body_digest(code)
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect::<String>()
    };
    let program = image(programs::DEEP);
    let code = &program.words[0].code;
    let evidence: String = firth_vm::evidence_digest(&[])
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect();
    let deep = "[{\"op\":\"dup\"},{\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":0}},\
        {\"op\":\"prim\",\"primitive\":\"eq[Int]\"},\
        {\"op\":\"push-quote\",\"quotation\":{\"kind\":\"quotation\",\"code\":[],\"captures\":[],\"consumed\":[]}},\
        {\"op\":\"push-quote\",\"quotation\":{\"kind\":\"quotation\",\"code\":[\
        {\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":1}},\
        {\"op\":\"prim\",\"primitive\":\"int.sub\"},{\"op\":\"call-word\",\"name\":\"main\"},\
        {\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":1}},\
        {\"op\":\"prim\",\"primitive\":\"int.add\"}],\"captures\":[],\"consumed\":[]}},{\"op\":\"if\"}]";
    let request = format!(
        "{{\"request_id\":\"deep\",\"target_program\":{{\"format_version\":1,\"entry\":\"main\",\
         \"words\":[{{\"name\":\"main\",\"erased_word_type\":\"(--)\",\"code\":{deep},\
         \"body_digest\":\"{}\",\"kernel_evidence_digest\":\"{evidence}\",\
         \"refinement_evidence_digest\":\"{evidence}\",\"generation\":0}}]}},\
         \"initial_stack\":[{{\"kind\":\"literal\",\"literal\":{{\"type\":\"int\",\"value\":50000}}}}],\
         \"image\":{{\"image_version\":1,\"gamma_version\":13}},\"gamma_version\":\"0.13\",\
         \"executor\":\"production\",\"limits\":{{\"frames\":100000}}}}",
        digest(code)
    );
    let mut child = Command::new(env!("CARGO_BIN_EXE_firth-vm"))
        .arg("vm-run")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("CLI starts");
    child
        .stdin
        .take()
        .expect("stdin")
        .write_all(request.as_bytes())
        .expect("write request");
    let output = child.wait_with_output().expect("CLI ends");
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let response = String::from_utf8(output.stdout).expect("utf-8");
    assert!(
        response.starts_with(
            "{\"request_id\":\"deep\",\"executor\":\"production\",\"status\":\"success\",\
             \"stack\":[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":50000}}],"
        ),
        "{response}"
    );
    assert!(!response.contains("\"trace\""), "{response}");
}
