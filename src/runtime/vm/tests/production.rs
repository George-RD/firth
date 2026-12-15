//! The production executor through the public API and the `vm-run` CLI:
//! recursion far past the conformance executor's 256 frames on a small
//! native stack, limits that stop a run with their own status, a run past the
//! conformance fuel cap, and constant-time element updates.

use std::io::Write;
use std::process::{Command, Stdio};
use std::time::Instant;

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

/// Best-of-three nanoseconds per loop iteration of `body` on a sequence of
/// `size` elements held once (the run with `count` iterations minus the run
/// with none).
fn per_iteration(program: &ProductionProgram, size: i64, count: i64) -> f64 {
    let time = |count: i64| {
        (0..3)
            .map(|_| {
                let start = Instant::now();
                let report = program.run(
                    "main",
                    vec![Value::Int(size), Value::Int(count)],
                    ProductionLimits::default(),
                );
                assert_eq!(report.status, ProductionStatus::Complete);
                start.elapsed().as_secs_f64()
            })
            .fold(f64::MAX, f64::min)
    };
    (time(count) - time(0)).max(0.0) / count as f64 * 1e9
}

/// `set` and `push` on a sequence held once cost the same at 1e3 and 1e5
/// elements. The same measurement of a read that copies its sequence (the
/// only way to read and keep a sequence, since `intSeqAt` consumes it) grows
/// with the size, which shows the measurement can tell the two apart.
#[test]
fn element_updates_take_constant_time() {
    let registry = default_registry();
    let load = |body| {
        ProductionProgram::load(&image(&programs::sequence_operation(body)), &registry)
            .expect("loads")
    };
    // Timing in a shared test process is noisy, so a size pair is measured
    // up to three times; a cost that grows with the size fails every time.
    for body in [programs::SET_BODY, programs::PUSH_BODY] {
        let program = load(body);
        let mut seen = Vec::new();
        let flat = (0..3).any(|_| {
            let small = per_iteration(&program, 1_000, 50_000);
            let large = per_iteration(&program, 100_000, 50_000);
            seen.push((small as u64, large as u64));
            large < small * 4.0 + 200.0
        });
        assert!(flat, "{body}: ns at 1e3 and 1e5: {seen:?}");
    }
    let program = load(programs::READ_BODY);
    let mut seen = Vec::new();
    let grows = (0..3).any(|_| {
        let small = per_iteration(&program, 1_000, 2_000);
        let large = per_iteration(&program, 100_000, 2_000);
        seen.push((small as u64, large as u64));
        large > small * 4.0 + 200.0
    });
    assert!(
        grows,
        "a copying read did not grow: ns at 1e3 and 1e5: {seen:?}"
    );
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
        {\"op\":\"prim\",\"primitive\":\"eqInt\"},\
        {\"op\":\"push-quote\",\"quotation\":{\"kind\":\"quotation\",\"code\":[],\"captures\":[],\"consumed\":[]}},\
        {\"op\":\"push-quote\",\"quotation\":{\"kind\":\"quotation\",\"code\":[\
        {\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":1}},\
        {\"op\":\"prim\",\"primitive\":\"subInt\"},{\"op\":\"call-word\",\"name\":\"main\"},\
        {\"op\":\"push-literal\",\"literal\":{\"kind\":\"int\",\"value\":1}},\
        {\"op\":\"prim\",\"primitive\":\"addInt\"}],\"captures\":[],\"consumed\":[]}},{\"op\":\"if\"}]";
    let request = format!(
        "{{\"request_id\":\"deep\",\"target_program\":{{\"format_version\":1,\"entry\":\"main\",\
         \"words\":[{{\"name\":\"main\",\"erased_word_type\":\"(--)\",\"code\":{deep},\
         \"body_digest\":\"{}\",\"kernel_evidence_digest\":\"{evidence}\",\
         \"refinement_evidence_digest\":\"{evidence}\",\"generation\":0}}]}},\
         \"initial_stack\":[{{\"kind\":\"literal\",\"literal\":{{\"type\":\"int\",\"value\":50000}}}}],\
         \"image\":{{\"image_version\":1,\"gamma_version\":8}},\"gamma_version\":\"0.8\",\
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
