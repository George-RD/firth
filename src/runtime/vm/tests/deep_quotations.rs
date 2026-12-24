//! Quotations nested 300,000 deep in their captures, as a run makes them with
//! `quote`: both executors run them, and what a run leaves is compared,
//! rendered, copied and dropped, on a native stack far too small to do any of
//! that by recursion.

use std::io::Write;
use std::process::{Command, Stdio};

use firth_vm::{
    ExecutionOutcome, Image, MAX_FUEL, ProductionLimit, ProductionLimits, ProductionStatus, Usage,
    Value, VmError, body_digest, decode_fixture_line, default_registry,
    execute_diagnostic_with_stack, execute_production, parse_json_within, render_conformance_stack,
    render_json,
};

#[allow(dead_code)]
#[path = "../examples/production_bench/programs.rs"]
mod programs;

const DEPTH: usize = 300_000;

fn image(words: &[(&str, &str)]) -> Image {
    decode_fixture_line(&programs::fixture_row(words, &[]))
        .expect("well-formed program")
        .image
}

fn on_small_stack<T: Send + 'static>(body: impl FnOnce() -> T + Send + 'static) -> T {
    std::thread::Builder::new()
        .stack_size(128 * 1024)
        .spawn(body)
        .expect("thread starts")
        .join()
        .expect("no native stack overflow")
}

/// `[ ... [ [ 7 ] ] ... ] 1 0 int.div`: a fault with the quotation still on the
/// stack. A step of `quote` makes one level.
fn nest_then_fault() -> Image {
    let thousand = "quote ".repeat(1_000);
    let all = "word:thousand ".repeat(DEPTH / 1_000);
    image(&[
        ("all", all.trim_end()),
        ("main", "pushi:7 word:all pushi:1 pushi:0 prim:int.div"),
        ("thousand", thousand.trim_end()),
    ])
}

/// How deep the captures of `value` nest, down to the integer they hold.
fn depth(value: &Value) -> usize {
    let mut value = value;
    let mut depth = 0;
    while let Value::Quotation(quotation) = value {
        value = &quotation.captures[0];
        depth += 1;
    }
    assert_eq!(*value, Value::Int(7));
    depth
}

#[test]
fn a_fault_over_a_deep_quotation_is_reported_by_both_executors() {
    on_small_stack(|| {
        let image = nest_then_fault();
        let registry = default_registry();
        let production = execute_production(
            &image,
            "main",
            Vec::new(),
            &registry,
            ProductionLimits::default(),
        );
        assert!(
            matches!(
                &production.status,
                ProductionStatus::Trap { error, .. } if *error == VmError::PrimitiveFault
            ),
            "{:?}",
            production.status
        );
        let [quotation, one, zero] = production.stack.as_slice() else {
            panic!("{} values", production.stack.len())
        };
        assert_eq!((one, zero), (&Value::Int(1), &Value::Int(0)));
        assert_eq!(depth(quotation), DEPTH);
        assert_eq!(quotation.usage(&registry), Usage::Many);

        let ExecutionOutcome::Trap(trap) =
            execute_diagnostic_with_stack(&image, Vec::new(), MAX_FUEL, &registry)
        else {
            panic!("the program ends with a fault")
        };
        assert_eq!(trap.error, VmError::PrimitiveFault);
        // The two were built apart, so this compares every level.
        assert!(trap.stack == production.stack);

        let rendered = render_conformance_stack(&trap.stack, &registry);
        assert!(rendered.starts_with("quotation:many:"));
        let end = format!("{{7{},1,0", "}".repeat(DEPTH));
        assert!(rendered.ends_with(&end));

        assert!(format!("{quotation:?}").len() < 500);
        let copy = trap.stack.clone();
        drop(trap);
        assert_eq!(depth(&copy[0]), DEPTH);
        drop(copy);
        drop(production);
    });
}

#[test]
fn deep_quotations_that_differ_only_inside_are_not_equal() {
    let nest = |inside: Value| {
        let mut value = inside;
        for _ in 0..DEPTH {
            value = Value::quotation(firth_vm::Quotation {
                code: Vec::new(),
                captures: vec![value],
                consumed: vec![false],
            });
        }
        value
    };
    on_small_stack(move || {
        assert!(nest(Value::Int(7)) == nest(Value::Int(7)));
        assert!(nest(Value::Int(7)) != nest(Value::Int(8)));
        assert_eq!(nest(Value::World).usage(&default_registry()), Usage::Linear);
        // An opaque value that the registry says is linear.
        let opaque = Value::PrimitiveValue {
            tag: firth_vm::LINEAR_TAG,
            bytes: Vec::new(),
        };
        assert_eq!(nest(opaque).usage(&default_registry()), Usage::Linear);
    });
}

#[test]
fn the_step_limit_stops_a_run_that_nests_without_end() {
    on_small_stack(|| {
        // Two steps for a level, after two at the start.
        let report = execute_production(
            &image(&[("main", "pushi:7 word:q"), ("q", "quote word:q")]),
            "main",
            Vec::new(),
            &default_registry(),
            ProductionLimits {
                max_steps: Some(2 * DEPTH as u64 + 2),
                ..ProductionLimits::default()
            },
        );
        assert_eq!(
            report.status,
            ProductionStatus::Limit(ProductionLimit::Steps)
        );
        assert_eq!(depth(&report.stack[0]), DEPTH);
    });
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// What `firth` asks of `firth-vm vm-run`, for `nest_then_fault`.
fn request(members: &str) -> String {
    let words: Vec<String> = nest_then_fault()
        .words
        .iter()
        .map(|word| {
            let code = match word.name.as_str() {
                "all" => [r#"{"op":"call-word","name":"thousand"}"#; DEPTH / 1_000].join(","),
                "thousand" => [r#"{"op":"quote"}"#; 1_000].join(","),
                _ => String::from(
                    r#"{"op":"push-literal","literal":{"kind":"int","value":7}},{"op":"call-word","name":"all"},{"op":"push-literal","literal":{"kind":"int","value":1}},{"op":"push-literal","literal":{"kind":"int","value":0}},{"op":"prim","primitive":"int.div"}"#,
                ),
            };
            format!(
                r#"{{"name":"{}","erased_word_type":"{}","code":[{code}],"body_digest":"{}","kernel_evidence_digest":"{}","refinement_evidence_digest":"{}","generation":{}}}"#,
                word.name,
                word.erased_word_type,
                hex(&body_digest(&word.code)),
                hex(&word.kernel_evidence_digest),
                hex(&word.refinement_evidence_digest),
                word.generation,
            )
        })
        .collect();
    format!(
        r#"{{"request_id":"deep","target_program":{{"format_version":1,"entry":"main","words":[{}]}},"initial_stack":[],"image":{{"image_version":1,"gamma_version":15}},"gamma_version":"0.15",{members}}}"#,
        words.join(",")
    )
}

/// `vm-run` answers with every level, on the stack its own process gives it.
#[test]
fn vm_run_writes_a_deep_quotation_out() {
    // The outermost has its usage and the digest of its code too.
    let level = r#"{"kind":"quotation","code":[{"op":"push-capture","index":0}],"captures":["#;
    let inside = format!(
        r#""captures":[{}{{"kind":"int","value":7}}{}],"consumed":[false]}},{{"kind":"literal","#,
        level.repeat(DEPTH - 1),
        r#"],"consumed":[false]}"#.repeat(DEPTH - 1)
    );
    for members in [
        r#""executor":"production","limits":{}"#,
        r#""fuel":1000000,"trace":false"#,
    ] {
        let mut child = Command::new(env!("CARGO_BIN_EXE_firth-vm"))
            .arg("vm-run")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("CLI starts");
        let mut stdin = child.stdin.take().expect("stdin");
        stdin
            .write_all(request(members).as_bytes())
            .expect("write request");
        drop(stdin);
        let output = child.wait_with_output().expect("CLI ends");
        assert!(
            output.status.success(),
            "{members}: {:?} {}",
            output.status,
            String::from_utf8_lossy(&output.stderr)
        );
        let answer = String::from_utf8(output.stdout).expect("utf-8");
        assert!(answer.contains(r#""trap":"primitive-fault""#), "{members}");
        assert!(
            answer.contains(r#"[{"kind":"quotation","usage":"many","body_digest":"#),
            "{members}"
        );
        assert!(answer.contains(&inside), "{members}");
    }
}

#[test]
fn a_deep_document_is_read_and_written_on_a_small_stack() {
    on_small_stack(|| {
        let text = format!(
            "{}[1,{{}}]{}",
            r#"[{"a":"#.repeat(DEPTH),
            r#","b":null},2]"#.repeat(DEPTH)
        );
        let document = parse_json_within(&text, text.len()).expect("well-formed");
        assert!(render_json(&document) == text);
    });
}
