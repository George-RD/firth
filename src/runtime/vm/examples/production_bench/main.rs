//! Benchmarks of the production executor against the conformance executor.
//!
//! `cargo run --release --example production_bench` runs the built-in set:
//! a scalar loop, an insertion sort, a sieve, a sequence sum, writes to a long sequence,
//! rows built and let go, and three loops that let a long value go in each turn (see
//! `programs.rs`), each checked against its independently computed result,
//! and, for `set`, `push`, a read of a sequence that is kept and a `set` on a
//! copy of one, on a sequence of 1e3 to 1e6 elements, the bytes copied per iteration (`ProductionReport::copied_bytes`,
//! deterministic) and the time per iteration (measured, noisy). Kernel steps
//! a second count executed instructions (`steps`) over execution time;
//! loading and checking the image is not timed.
//!
//! Every timing is the fastest of `REPEATS` runs, in CPU time of the thread
//! where the system says it (Linux, `/proc/thread-self/schedstat`) and in wall
//! time elsewhere; one of the two is chosen once for all of a process's timings,
//! and the first line printed says which. CPU time leaves out the
//! time other programs ran, but not what they do to the caches and the clock
//! rate, so the figures are indicative only. A per-iteration time is the difference of two such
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
//! A request whose program runs over a world is timed on the production
//! executor alone. `--stdin FILE` before a request gives its world the bytes
//! of a file as standard input, which need not fit in the request, and
//! `--stdout FILE` the standard output that the run must leave.
//! `tools/loop/run_production_bench.py` compiles `wc` and `calc` and runs
//! them so, in CI.

use std::sync::OnceLock;
use std::time::{Duration, Instant};

use firth_vm::{
    ExecutionOutcome, Image, ProductionLimits, ProductionProgram, ProductionReport,
    ProductionStatus, ScriptedHost, SeqValue, Value, decode_fixture_line, decode_vm_run_request,
    default_registry, execute_diagnostic_entry,
};

#[allow(dead_code)]
mod programs;

/// The conformance executor's largest budget (`firth_vm::MAX_FUEL`).
const CONFORMANCE_FUEL: u64 = 1_000_000;
const REPEATS: usize = 5;
/// The least time one measurement takes.
const MEASURED: Duration = Duration::from_millis(50);

fn image<S: AsRef<str>>(words: &[(&str, S)]) -> Image {
    decode_fixture_line(&programs::fixture_row(words, &[]))
        .expect("well-formed program")
        .image
}

/// The time this thread has run, if the system says it.
fn cpu_time() -> Option<Duration> {
    schedstat_time(&std::fs::read_to_string("/proc/thread-self/schedstat").ok()?)
}

/// The CPU time in the text of a `schedstat` file, whose counts are the time
/// run, the time waited and the turns on a processor. A time of zero is a time:
/// the system adds to it only at a tick or a switch, so a process that has just
/// started can read it. `None` where there have been no turns: a kernel that
/// keeps no counts writes `0 0 0`, and a thread that reads this has had one.
fn schedstat_time(text: &str) -> Option<Duration> {
    let mut counts = text
        .split_whitespace()
        .map(|count| count.parse::<u64>().ok());
    let run = counts.next()??;
    let turns = counts.nth(1)??;
    (turns > 0).then(|| Duration::from_nanos(run))
}

/// What the timings of a process are read from.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Clock {
    /// The CPU time of the thread.
    Cpu,
    /// Wall time, since the instant held.
    Wall(Instant),
}

impl Clock {
    /// The one clock of this process, chosen when it is first asked for.
    fn get() -> Self {
        static CLOCK: OnceLock<Clock> = OnceLock::new();
        *CLOCK.get_or_init(|| Clock::choose(cpu_time()))
    }

    /// CPU time if the first reading of it gave one.
    fn choose(cpu_time: Option<Duration>) -> Self {
        match cpu_time {
            Some(_) => Clock::Cpu,
            None => Clock::Wall(Instant::now()),
        }
    }

    /// The time now, to subtract from a later one of the same clock. A CPU time
    /// that can no longer be read ends the bench: wall time would not compare.
    fn now(self) -> Duration {
        match self {
            Clock::Cpu => cpu_time().expect("the CPU time of this thread, as read before"),
            Clock::Wall(origin) => origin.elapsed(),
        }
    }

    fn name(self) -> &'static str {
        match self {
            Clock::Cpu => "CPU time",
            Clock::Wall(_) => "wall time (the system does not say the CPU time of a thread)",
        }
    }
}

/// The result of `run` and its time, the fastest of `REPEATS` measurements.
/// The system adds to a thread's CPU time only every few milliseconds, so one
/// measurement repeats a short run until `MEASURED` has gone by.
fn best<T>(mut run: impl FnMut() -> T) -> (T, Duration) {
    let clock = Clock::get();
    let mut fastest = Duration::MAX;
    let mut result = None;
    for _ in 0..REPEATS {
        let start = clock.now();
        let mut runs = 0;
        let time = loop {
            result = Some(run());
            runs += 1;
            let time = clock.now().saturating_sub(start);
            if time >= MEASURED {
                break time;
            }
        };
        fastest = fastest.min(time / runs);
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
    Value::Seq(SeqValue::ints(values.to_vec()))
}

/// Runs one benchmark at each size on the production executor, and on the
/// conformance executor where the run fits its fuel cap.
fn benchmark(name: &str, words: &[(&str, &str)], sizes: &[i64], expected: impl Fn(i64) -> Value) {
    let image = image(words);
    for &size in sizes {
        let (report, time) = production_of(name, &image, size, &expected);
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
        benchmark_row(name, size, steps, time, &conformance);
    }
}

/// The same on the production executor alone: programs of so many or such large steps
/// that the other would take minutes.
fn benchmark_production(name: &str, words: &[(&str, &str)], size: i64, expected: i64) {
    let (report, time) = production_of(name, &image(words), size, |_| Value::Int(expected));
    benchmark_row(name, size, report.cost.steps, time, "not run");
}

/// The report of a benchmark that gives what is expected, and its time.
fn production_of(
    name: &str,
    image: &Image,
    size: i64,
    expected: impl Fn(i64) -> Value,
) -> (ProductionReport, Duration) {
    let (report, time) = production(image, vec![Value::Int(size)]);
    assert_eq!(report.status, ProductionStatus::Complete, "{name} {size}");
    assert_eq!(
        report.stack,
        vec![expected(size)],
        "{name} {size}: wrong result"
    );
    (report, time)
}

fn benchmark_row(name: &str, size: i64, steps: u64, time: Duration, conformance: &str) {
    println!(
        "| {name:<12} | {size:>8} | {steps:>11} | {:>9} ms {:>7} M/s | {conformance} |",
        format!("{:.1}", time.as_secs_f64() * 1e3),
        rate(steps, time),
    );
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

/// One request, with the standard input and output given for it.
#[derive(Default)]
struct Timed {
    path: String,
    stdin: Option<String>,
    stdout: Option<String>,
}

fn arguments() -> Result<Vec<Timed>, String> {
    let mut requests = Vec::new();
    let mut next = Timed::default();
    let mut arguments = std::env::args().skip(1);
    while let Some(argument) = arguments.next() {
        let place = match argument.as_str() {
            "--stdin" => &mut next.stdin,
            "--stdout" => &mut next.stdout,
            option if option.starts_with("--") => return Err(format!("unknown option {option}")),
            _ => {
                next.path = argument;
                requests.push(std::mem::take(&mut next));
                continue;
            }
        };
        let file = arguments.next();
        *place = Some(file.ok_or_else(|| format!("{argument} takes a file"))?);
    }
    if next.stdin.is_some() || next.stdout.is_some() {
        return Err(String::from("no request follows the last option"));
    }
    Ok(requests)
}

fn requests(requests: &[Timed]) {
    let registry = default_registry();
    println!("| request | steps | bytes copied | production | conformance |");
    println!("|---|---:|---:|---:|---:|");
    for Timed {
        path,
        stdin,
        stdout,
    } in requests
    {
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
        let bytes = |file: &String| std::fs::read(file).expect("readable file");
        if let Some(mut world) = request.world {
            if let Some(stdin) = stdin {
                world.stdin = bytes(stdin);
            }
            let ((report, left), time) = best(|| {
                let mut host = ScriptedHost::new(world.clone());
                let report = program.run_world(&request.entry, limits, &mut host);
                (report, host.into_state())
            });
            assert_eq!(report.status, ProductionStatus::Complete, "{path}");
            if let Some(stdout) = stdout {
                assert!(left.stdout == bytes(stdout), "{path}: wrong output");
            }
            row(path, &report, time, "not run");
            continue;
        }
        assert!(
            stdin.is_none() && stdout.is_none(),
            "{path}: the program runs over no world"
        );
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
        row(path, &report, time, &conformance);
    }
}

fn row(path: &str, report: &ProductionReport, time: Duration, conformance: &str) {
    println!(
        "| {path} | {} | {} | {:.1} ms {} M/s ({:?}) | {conformance} |",
        report.cost.steps,
        report.copied_bytes,
        time.as_secs_f64() * 1e3,
        rate(report.cost.steps, time),
        report.status
    );
}

fn main() {
    let timed = arguments().unwrap_or_else(|error| {
        eprintln!("production_bench: {error}");
        std::process::exit(64);
    });
    let clock = Clock::get().name();
    firth_vm::keep_freed_memory();
    println!("Times are {clock}, the fastest of {REPEATS} runs.\n");
    if !timed.is_empty() {
        requests(&timed);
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
    // Long sequences, and values that each turn makes and lets go of.
    const LONG: i64 = 1 << 20;
    let sum = programs::expected_seq_sum(LONG);
    benchmark_production("seq-sum", programs::SEQ_SUM, LONG, sum);
    benchmark_production("replace", programs::REPLACE, LONG, 5);
    benchmark_production("rows-dropped", programs::ROWS_DROPPED, 1 << 17, 4);
    benchmark_production("churn-ints", programs::CHURN_INTS, 1_000, 60_000);
    benchmark_production("churn-texts", programs::CHURN_TEXTS, 100, 30_000);
    benchmark_production("churn-text", programs::CHURN_TEXT, 1_000, 450_000);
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
                // A `set` on a copy copies a leaf, the last block and the path between
                // them, and it runs fewer iterations at the larger sizes, but at least
                // 200. At 1e6 elements building the sequence takes longer than they do,
                // so the time is lost in the noise there.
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_cpu_time_of_zero_is_a_time() {
        let zero = schedstat_time("0 51041 1\n");
        assert_eq!(zero, Some(Duration::ZERO));
        assert_eq!(Clock::choose(zero), Clock::Cpu);
        assert_eq!(schedstat_time("7 0 2\n"), Some(Duration::from_nanos(7)));
    }

    #[test]
    fn no_counts_are_no_cpu_time() {
        for text in ["0 0 0\n", "", "7\n", "7 0\n", "a 0 1\n", "7 0 a\n"] {
            assert_eq!(schedstat_time(text), None, "{text:?}");
        }
        assert!(matches!(Clock::choose(None), Clock::Wall(_)));
    }
}
