//! The longest time of one step on long sequences.
//!
//! `cargo run --release --features steptime --example step_times` runs each program
//! below at two sizes, and with `--large` at a third, in `PROCESSES` processes of their
//! own. The system interrupts a program now and then, so of each step the fastest of its
//! times counts, and of those the longest is printed for each kind of step. It fails if a
//! step whose time must not depend on the size takes more than `BOUND` at one of the larger
//! sizes and more than `TIMES` as long as at the smallest: a step that does work for
//! each item takes 64 or 256 times as long there.
//!
//! `--planted doubling` and `--planted freed-at-once` run the program that shows it on a
//! VM with that defect, which must fail.

use std::collections::BTreeMap;
use std::process::{Command, ExitCode};
use std::time::Duration;

use firth_vm::step_times::{self, Planted};
use firth_vm::{
    ProductionLimits, ProductionStatus, Value, decode_fixture_line, default_registry,
    execute_production,
};

#[allow(dead_code)]
#[path = "../production_bench/programs.rs"]
mod programs;
use programs::{FILL, GROW, ROWS, SPIN};

const PROCESSES: usize = 5;
const SIZES: [u32; 3] = [14, 20, 22];
const ALWAYS: usize = 2;
const BOUND: Duration = Duration::from_millis(1);
const TIMES: u32 = 10;
/// The steps with that bound. Another primitive may take time with what it makes.
const BOUNDED: [&str; 5] = ["push", "set", "at", "drop", "pause"];

type Words = &'static [(&'static str, &'static str)];

/// Its name, its words, and the one integer that it leaves for n.
type Program = (&'static str, Words, fn(i64) -> i64);

const PROGRAMS: &[Program] = &[
    (
        "n appends",
        &[
            (
                "main",
                "prim:seq.empty[Int] swap word:fill prim:seq.len[Int]",
            ),
            FILL,
        ],
        |n| n,
    ),
    ("a write to each of n items", programs::REPLACE, |_| 5),
    (
        "the last read of n rows, then n appends",
        &[
            (
                "main",
                "dup prim:seq.empty[Seq(Int)] swap word:rows pushi:5 prim:seq.at[Seq(Int)] drop \
                 prim:seq.empty[Int] swap word:fill prim:seq.len[Int]",
            ),
            FILL,
            ROWS,
        ],
        |n| n,
    ),
    (
        "a write that lets go of n rows",
        &[
            (
                "main",
                "prim:seq.empty[Seq(Seq(Int))] swap prim:seq.empty[Seq(Int)] swap word:rows \
                 prim:seq.push[Seq(Seq(Int))] pushi:0 prim:seq.empty[Seq(Int)] \
                 prim:seq.set[Seq(Seq(Int))] prim:seq.len[Seq(Seq(Int))] pushi:20000 word:spin",
            ),
            ROWS,
            SPIN,
        ],
        |_| 1,
    ),
    (
        "a write to a row of n integers that n dropped rows held",
        &[
            (
                "main",
                "dup dup prim:seq.empty[Seq(Int)] swap word:rows pushi:300 word:rows swap \
                 prim:seq.empty[Int] swap word:fill prim:seq.push[Seq(Int)] pick:1 word:rows \
                 swap pushi:300 prim:int.add prim:seq.at[Seq(Int)] pushi:7 pushi:9 \
                 prim:seq.set[Int] pushi:7 prim:seq.at[Int]",
            ),
            FILL,
            ROWS,
        ],
        |_| 9,
    ),
    (
        "a text of 16 n bytes dropped",
        &[
            (
                "main",
                "pushi:16 prim:int.mul pushv:text:61 swap word:grow drop pushi:20000 word:spin \
                 pushi:1",
            ),
            GROW,
            SPIN,
        ],
        |_| 1,
    ),
    (
        "n rows freed below a small block, and then that block",
        &[
            (
                "main",
                "dup prim:seq.empty[Seq(Int)] swap word:rows prim:seq.empty[Int] pushi:300 \
                 word:fill swap drop swap word:spin drop pushi:9000 word:spin pushi:1",
            ),
            FILL,
            ROWS,
            SPIN,
        ],
        |_| 1,
    ),
    (
        "n quotations, one in the other, dropped",
        &[
            (
                "main",
                "dup pushq:[ ] swap word:nest drop word:spin pushi:1",
            ),
            (
                "nest",
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub swap quote swap word:nest ] if",
            ),
            SPIN,
        ],
        |_| 1,
    ),
];

/// Runs one program and prints its slow steps, one on a line.
fn one(program: usize, size: u32, planted: Option<Planted>) {
    let (name, words, expected) = PROGRAMS[program];
    let image = decode_fixture_line(&programs::fixture_row(words, &[]))
        .expect("well-formed program")
        .image;
    firth_vm::keep_freed_memory();
    step_times::start(planted);
    let n = 1_i64 << size;
    let report = execute_production(
        &image,
        "main",
        vec![Value::Int(n)],
        &default_registry(),
        ProductionLimits::default(),
    );
    assert_eq!(report.status, ProductionStatus::Complete, "{name}");
    assert_eq!(report.stack, [Value::Int(expected(n))], "{name}");
    for slow in step_times::take() {
        println!("{} {} {}", slow.step, slow.kind, slow.nanoseconds);
    }
}

type Steps = BTreeMap<(u64, String), u64>;

/// The steps of one process.
fn slow_steps(program: usize, size: u32, planted: Option<&str>) -> Steps {
    let ran = Command::new(std::env::current_exe().expect("this program"))
        .args(["one", &program.to_string(), &size.to_string()])
        .args(planted)
        .output()
        .expect("a process");
    assert!(
        ran.status.success(),
        "{}: {}",
        PROGRAMS[program].0,
        String::from_utf8_lossy(&ran.stderr)
    );
    let text = String::from_utf8(ran.stdout).expect("text");
    text.lines()
        .map(|line| {
            let mut fields = line.split(' ');
            let mut next = || fields.next().expect("a field");
            let step = next().parse().expect("a step");
            let kind = String::from(next());
            ((step, kind), next().parse().expect("a time"))
        })
        .collect()
}

/// A defect and the program that shows it.
fn planted(name: &str) -> Option<(Planted, usize)> {
    match name {
        "doubling" => Some((Planted::Doubling, 0)),
        "freed-at-once" => Some((Planted::FreedAtOnce, 2)),
        _ => None,
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let defect = match args[..] {
        ["one", program, size, ref rest @ ..] => {
            let number = |text: &str| text.parse::<u32>().expect("a number");
            one(
                number(program) as usize,
                number(size),
                rest.first()
                    .and_then(|name| planted(name))
                    .map(|(defect, _)| defect),
            );
            return ExitCode::SUCCESS;
        }
        [] | ["--large"] => None,
        ["--planted", name] if planted(name).is_some() => Some(name),
        _ => {
            eprintln!("usage: step_times [--large | --planted doubling|freed-at-once]");
            return ExitCode::from(64);
        }
    };
    println!(
        "The longest step in microseconds, each the fastest of {PROCESSES} processes{}. \
         `-` is less than {}.\n",
        defect.map_or(String::new(), |name| format!(", planted: {name}")),
        step_times::LEAST / 1000
    );
    let sizes = if args[..] == ["--large"] {
        &SIZES[..]
    } else {
        &SIZES[..ALWAYS]
    };
    let heads: Vec<String> = sizes.iter().map(|size| format!("n = 2^{size}")).collect();
    println!("| program | step | {} |", heads.join(" | "));
    println!("|---|---|{}", "---:|".repeat(sizes.len()));
    let mut failed = false;
    let shows = defect.and_then(planted).map(|(_, program)| program);
    for (program, (name, ..)) in PROGRAMS.iter().enumerate() {
        if shows.is_some_and(|shows| shows != program) {
            continue;
        }
        let mut longest: BTreeMap<String, [u64; SIZES.len()]> = BTreeMap::new();
        for (at, &size) in sizes.iter().enumerate() {
            let mut steps = slow_steps(program, size, defect);
            for _ in 1..PROCESSES {
                let again = slow_steps(program, size, defect);
                steps.retain(|step, time| {
                    again.get(step).is_some_and(|other| {
                        *time = (*time).min(*other);
                        true
                    })
                });
            }
            for ((_, kind), time) in steps {
                let longest = &mut longest.entry(kind).or_default()[at];
                *longest = (*longest).max(time);
            }
        }
        for (kind, times) in longest {
            let least = times[0].max(step_times::LEAST);
            let slow = BOUNDED.contains(&kind.as_str())
                && times.iter().any(|time| {
                    Duration::from_nanos(*time) > BOUND && *time > u64::from(TIMES) * least
                });
            failed |= slow;
            let cells: Vec<String> = times[..sizes.len()]
                .iter()
                .map(|time| match time {
                    0 => String::from("-"),
                    time => format!("{:.0}", *time as f64 / 1e3),
                })
                .collect();
            println!(
                "| {name} | {kind}{} | {} |",
                if slow { " **grows with n**" } else { "" },
                cells.join(" | ")
            );
        }
    }
    if failed {
        println!("\nA step takes time with the size of a sequence.");
    }
    ExitCode::from(u8::from(failed))
}
