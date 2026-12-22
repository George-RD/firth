//! Benchmarks of the production executor against the conformance executor.
//!
//! `cargo run --release --example production_bench` runs the built-in set:
//! a scalar loop, an insertion sort, a sieve and a sequence sum (see
//! `programs.rs`), each checked against its independently computed result,
//! and, for `set`, `push`, a read of a sequence that is kept and a `set` on a
//! copy of one, on a sequence of 1e3 to 1e6 elements, the bytes copied per iteration (`ProductionReport::copied_bytes`,
//! deterministic) and the time per iteration (measured, noisy). Kernel steps
//! a second count executed instructions (`steps`) over execution time;
//! loading and checking the image is not timed.
//!
//! Every timing is the fastest of `REPEATS` runs on whatever machine runs
//! the bench, with no isolation from other load, so the figures are
//! indicative only. A per-iteration time is the difference of two such
//! timings over the iteration count; where that difference is under a tenth
//! of the baseline run it is reported as noise rather than as a number.
//!
//! `cargo run --release --example production_bench -- request.json ...`
//! also times `firth.vm-execution.v1` requests (as `firth-vm vm-run` takes
//! them, for example compiled from `examples/programs`) on both executors,
//! within the request's own budget: its `fuel` for both executors, or its
//! `limits` for the production executor and the conformance executor's
//! largest budget for the other. Where both executors complete, or both
//! trap, their results must agree; any other pair of outcomes is reported.

use std::time::{Duration, Instant};

use firth_vm::{
    ExecutionOutcome, Image, ProductionLimits, ProductionProgram, ProductionReport,
    ProductionStatus, SEQ_INT_TAG, Value, decode_fixture_line, decode_vm_run_request,
    default_registry, execute_diagnostic_entry,
};

#[allow(dead_code)]
mod programs;

/// The conformance executor's largest budget (`firth_vm::MAX_FUEL`).
const CONFORMANCE_FUEL: u64 = 1_000_000;
const REPEATS: usize = 5;

fn image<S: AsRef<str>>(words: &[(&str, S)]) -> Image {
    decode_fixture_line(&programs::fixture_row(words, &[]))
        .expect("well-formed program")
        .image
}

fn best<T>(mut run: impl FnMut() -> T) -> (T, Duration) {
    let mut fastest = Duration::MAX;
    let mut result = None;
    for _ in 0..REPEATS {
        let start = Instant::now();
        let value = run();
        fastest = fastest.min(start.elapsed());
        result = Some(value);
    }
    (result.expect("at least one run"), fastest)
}

fn production(image: &Image, stack: Vec<Value>) -> (ProductionReport, Duration) {
    let program = ProductionProgram::load(image, &default_registry()).expect("loads");
    best(|| program.run("main", stack.clone(), ProductionLimits::default()))
}

fn conformance(image: &Image, stack: Vec<Value>) -> Option<(u64, Vec<Value>, Duration)> {
    let registry = default_registry();
    let (outcome, time) = best(|| {
        execute_diagnostic_entry(
            image,
            "main",
            stack.clone(),
            CONFORMANCE_FUEL,
            &registry,
            None,
        )
    });
    match outcome {
        ExecutionOutcome::Complete(report) => Some((report.cost.instructions, report.stack, time)),
        ExecutionOutcome::Trap(_) => None,
    }
}

fn rate(steps: u64, time: Duration) -> String {
    format!("{:.2}", steps as f64 / time.as_secs_f64() / 1e6)
}

fn seq_int(values: &[i64]) -> Value {
    Value::PrimitiveValue {
        tag: SEQ_INT_TAG,
        bytes: values
            .iter()
            .flat_map(|value| value.to_le_bytes())
            .collect(),
    }
}

/// Runs one benchmark at each size on the production executor, and on the
/// conformance executor where the run fits its fuel cap.
fn benchmark(name: &str, words: &[(&str, &str)], sizes: &[i64], expected: impl Fn(i64) -> Value) {
    let image = image(words);
    for &size in sizes {
        let (report, time) = production(&image, vec![Value::Int(size)]);
        assert_eq!(report.status, ProductionStatus::Complete, "{name} {size}");
        assert_eq!(
            report.stack,
            vec![expected(size)],
            "{name} {size}: wrong result"
        );
        let steps = report.cost.steps;
        let conformance = if steps <= CONFORMANCE_FUEL {
            let (conformance_steps, stack, conformance_time) =
                conformance(&image, vec![Value::Int(size)]).expect("conformance completes");
            assert_eq!(
                conformance_steps, steps,
                "{name} {size}: step counts differ"
            );
            assert_eq!(stack, report.stack, "{name} {size}: results differ");
            format!(
                "{:>9} ms {:>7} M/s",
                format!("{:.1}", conformance_time.as_secs_f64() * 1e3),
                rate(steps, conformance_time)
            )
        } else {
            String::from("past the conformance fuel cap")
        };
        println!(
            "| {name:<9} | {size:>8} | {steps:>11} | {:>9} ms {:>7} M/s | {conformance} |",
            format!("{:.1}", time.as_secs_f64() * 1e3),
            rate(steps, time),
        );
    }
}

/// Bytes copied and time taken per iteration of `body` on a sequence of
/// `size` elements held once: the run with `count` iterations minus the run
/// with none, over `count`. The time is `None` when the difference is within
/// the noise (under a tenth of the run with none).
fn per_operation(body: &str, size: i64, count: i64) -> (u64, Option<f64>) {
    let image = image(&programs::sequence_operation(body));
    let (with, with_time) = production(&image, vec![Value::Int(size), Value::Int(count)]);
    let (without, without_time) = production(&image, vec![Value::Int(size), Value::Int(0)]);
    assert_eq!(with.status, ProductionStatus::Complete);
    assert_eq!(without.status, ProductionStatus::Complete);
    let copied = (with.copied_bytes - without.copied_bytes) / count as u64;
    let difference = with_time.as_secs_f64() - without_time.as_secs_f64();
    let time =
        (difference > without_time.as_secs_f64() / 10.0).then(|| difference / count as f64 * 1e9);
    (copied, time)
}

fn requests(paths: &[String]) {
    let registry = default_registry();
    println!("| request | steps | bytes copied | production | conformance |");
    println!("|---|---:|---:|---:|---:|");
    for path in paths {
        let text = std::fs::read_to_string(path).expect("readable request");
        let request = decode_vm_run_request(&text).expect("valid request");
        // The request's own budget: `limits` for a production request, its
        // `fuel` (as a step limit) for a conformance one.
        let (limits, fuel) = match request.production {
            Some(limits) => (limits, CONFORMANCE_FUEL),
            None => (
                ProductionLimits {
                    max_steps: Some(request.fuel),
                    ..ProductionLimits::default()
                },
                request.fuel,
            ),
        };
        let program = ProductionProgram::load(&request.image, &registry).expect("loads");
        let (report, time) =
            best(|| program.run(&request.entry, request.initial_stack.clone(), limits));
        let steps = report.cost.steps;
        let (outcome, conformance_time) = best(|| {
            execute_diagnostic_entry(
                &request.image,
                &request.entry,
                request.initial_stack.clone(),
                fuel,
                &registry,
                None,
            )
        });
        let conformance = match (&outcome, &report.status) {
            (ExecutionOutcome::Complete(done), ProductionStatus::Complete) => {
                assert_eq!(done.cost.instructions, steps, "{path}: step counts differ");
                assert_eq!(done.stack, report.stack, "{path}: results differ");
                format!("{} M/s", rate(steps, conformance_time))
            }
            (ExecutionOutcome::Trap(trap), ProductionStatus::Trap { error, .. })
                if trap.code != "fuel-exhausted" =>
            {
                assert_eq!(trap.code, error.stable_code(), "{path}: trap codes differ");
                assert_eq!(trap.stack, report.stack, "{path}: trap stacks differ");
                format!("trap {} (agrees)", trap.code)
            }
            (ExecutionOutcome::Trap(trap), _) => format!("trap {}", trap.code),
            (ExecutionOutcome::Complete(_), _) => String::from("complete"),
        };
        println!(
            "| {path} | {steps} | {} | {:.1} ms {} M/s ({:?}) | {conformance} |",
            report.copied_bytes,
            time.as_secs_f64() * 1e3,
            rate(steps, time),
            report.status
        );
    }
}

fn main() {
    let paths: Vec<String> = std::env::args().skip(1).collect();
    if !paths.is_empty() {
        requests(&paths);
        return;
    }
    println!("| program | n | steps | production | conformance |");
    println!("|---|---:|---:|---:|---:|");
    benchmark("sum-to", programs::SUM_TO, &[70_000, 2_000_000], |n| {
        Value::Int(programs::expected_sum_to(n))
    });
    benchmark("sort", programs::SORT, &[150, 1_000], |n| {
        seq_int(&programs::expected_sorted(n))
    });
    benchmark("sieve", programs::SIEVE, &[8_000, 200_000], |n| {
        Value::Int(programs::expected_prime_count(n))
    });
    benchmark("seq-sum", programs::SEQ_SUM, &[4_000, 20_000], |n| {
        Value::Int(programs::expected_seq_sum(n))
    });
    println!();
    println!(
        "Bytes copied (deterministic) and nanoseconds (measured, noisy) per loop iteration \
         (about 13 kernel steps) on a sequence of n elements:"
    );
    println!("| operation | 1e3 | 1e4 | 1e5 | 1e6 |");
    println!("|---|---:|---:|---:|---:|");
    for (name, body, count) in [
        ("set", programs::SET_BODY, 1_000_000),
        // Each iteration appends, so the sequence ends at n + 1e6 elements.
        ("push (grows by 1e6)", programs::PUSH_BODY, 1_000_000),
        ("read, kept", programs::READ_BODY, 1_000_000),
        ("set on a copy", programs::SET_COPY_BODY, 0),
    ] {
        let cells: Vec<String> = [1_000, 10_000, 100_000, 1_000_000]
            .iter()
            .map(|&size| {
                // A `set` on a copy costs the sequence's size, so it runs fewer
                // iterations at the larger sizes, but at least 200, so the
                // copies outweigh building the sequence (the baseline the
                // noise cutoff is judged against) even at 1e6 elements.
                let count = if count == 0 {
                    (20_000_000 / size).clamp(200, 100_000)
                } else {
                    count
                };
                let (copied, time) = per_operation(body, size, count);
                match time {
                    Some(time) => format!("{copied} B, {time:.0} ns"),
                    None => format!("{copied} B, noise"),
                }
            })
            .collect();
        println!("| {name} | {} |", cells.join(" | "));
    }
}
