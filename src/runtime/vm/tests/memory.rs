//! What decoding and running an image may allocate, against the size of the
//! image. This is its own test program with one test, since it reads the most
//! memory the process has held.
#![cfg(target_os = "linux")]

use std::sync::Arc;

use firth_vm::{
    DataType, ExecutionOutcome, Instruction, Op, Operand, ProductionLimits, ProductionStatus,
    SeqValue, Value, WordEntry, body_digest, decode, default_registry, encode_image,
    evidence_digest, execute_diagnostic, execute_production, seal_image,
};

/// The most memory this process has held, in kilobytes.
fn peak() -> u64 {
    let status = std::fs::read_to_string("/proc/self/status").expect("the process status");
    let line = status.lines().find(|line| line.starts_with("VmHWM:"));
    let kilobytes = line.and_then(|line| line.split_whitespace().nth(1));
    kilobytes.and_then(|text| text.parse().ok()).expect("VmHWM")
}

fn nested(depth: usize) -> DataType {
    (0..depth).fold(DataType::Int, |element, _| DataType::Seq(Arc::new(element)))
}

/// An image near the size limit whose one literal is as many empty rows as
/// fit, at the deepest type a value may have. Each row takes a byte in the
/// image. A row that owned its type would take over a kilobyte.
#[test]
fn many_rows_of_the_deepest_type_share_it() {
    const ROWS: usize = 1_048_000;
    let row = Value::Seq(SeqValue::Items {
        element: nested(31),
        items: Vec::new().into(),
    });
    let code = vec![Instruction {
        op: Op::PushLiteral,
        operand: Some(Operand::Literal(Value::Seq(SeqValue::Items {
            element: nested(32),
            items: vec![row; ROWS].into(),
        }))),
    }];
    let word = WordEntry {
        name: "main".to_owned(),
        erased_word_type: "(--)".to_owned(),
        body_digest: body_digest(&code),
        code,
        kernel_evidence_digest: evidence_digest(b"kernel"),
        refinement_evidence_digest: evidence_digest(b"refinement"),
        generation: 0,
    };
    let bytes = encode_image(&seal_image(1, vec![word]));
    assert!(bytes.len() > ROWS && bytes.len() < ROWS + 400);

    let image = decode(&bytes).expect("a canonical image");
    let decoded = peak();
    let outcome = execute_diagnostic(&image, 10, &default_registry());
    assert!(matches!(outcome, ExecutionOutcome::Complete(_)));
    drop(outcome);
    let limits = ProductionLimits::default();
    let report = execute_production(&image, "main", Vec::new(), &default_registry(), limits);
    assert_eq!(report.status, ProductionStatus::Complete);
    let run = peak();
    println!("decoded {decoded} kB, run {run} kB");
    assert!(decoded < 256 * 1024, "decoding took {decoded} kB");
    assert!(run < 640 * 1024, "running took {run} kB");
}
