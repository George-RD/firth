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
//! So a step counts only if it is slow at the same place in every process. That takes for
//! granted that a run is deterministic: that the VM decides when to pause, to free and to
//! check its memory by the steps and the bytes that it counts, and never by a clock, an
//! address or a random number. A long step whose place depended on one of these would not be
//! seen here.
//!
//! `--at <program> <size>` runs one program, counted from 0, at the smallest size and at
//! 2^size. Above 2^22 only steps of 20 microseconds or more are noted.
//!
//! `--planted <defect>` runs the program that shows it on a VM with that defect, at the
//! smallest size and at the one where it shows, which must fail. There the step takes at
//! least 2.5 times `BOUND` on the machine that this was written on, since others are faster.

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
use programs::{FILL, GROW, LEAVES, ROWS, SPIN};

const PROCESSES: usize = 5;
const SIZES: [u32; 3] = [14, 20, 22];
const ALWAYS: usize = 2;
/// The nanoseconds from which on a step is noted. In a program that is larger than the last
/// of `SIZES` too many steps take that long, since their parts are not in the cache.
const LEAST: u64 = 2_000;
const LEAST_BEYOND: u64 = 20_000;
const BOUND: Duration = Duration::from_millis(1);
const TIMES: u32 = 10;
/// The kinds of step with that bound: all but the other primitives, which may take time
/// with what they make. The step of a call that doubles the list of the frames is one of
/// them, and no program here has more than 2^14 frames.
const BOUNDED: [&str; 6] = ["push", "set", "at", "drop", "pause", "other"];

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
        "128 n bytes of integers freed below a small block, and then that block",
        &[
            (
                "main",
                "pushi:64 prim:int.div dup prim:seq.empty[Int] swap prim:seq.empty[Int] \
                 pushi:1024 word:fill swap word:leaves prim:seq.empty[Int] pushi:1000 word:fill \
                 roll:2 drop roll:2 word:spin drop pushi:9000 word:spin drop pushi:1",
            ),
            LEAVES,
            FILL,
            SPIN,
        ],
        |_| 1,
    ),
    (
        "a write that lets go of 300 references to n rows, in one leaf",
        &[
            (
                "main",
                "prim:seq.empty[Seq(Int)] swap word:rows prim:seq.empty[Seq(Seq(Int))] pushi:300 \
                 word:same prim:seq.empty[Seq(Seq(Seq(Int)))] swap \
                 prim:seq.push[Seq(Seq(Seq(Int)))] pushi:0 prim:seq.empty[Seq(Seq(Int))] \
                 prim:seq.set[Seq(Seq(Seq(Int)))] drop pushi:20000 word:spin pushi:1",
            ),
            (
                "same",
                "dup pushi:0 prim:eq[Int] pushq:[ drop swap drop ] \
                 pushq:[ pushi:1 prim:int.sub swap pick:2 prim:seq.push[Seq(Seq(Int))] swap \
                 word:same ] if",
            ),
            ROWS,
            SPIN,
        ],
        |_| 1,
    ),
    (
        "n / 4 rows dropped by 64 at a time, then 300 appends",
        &[
            (
                "main",
                "pushi:256 prim:int.div word:made prim:seq.empty[Int] pushi:300 word:fill \
                 prim:seq.len[Int]",
            ),
            // All are made first, and then each call drops its own.
            (
                "made",
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub prim:seq.empty[Seq(Int)] pushi:64 word:rows swap \
                 word:made drop ] if",
            ),
            FILL,
            ROWS,
        ],
        |_| 300,
    ),
    (
        "n / 2048 sequences of 33,792 integers dropped, each filled by turns with one that stays",
        &[
            (
                "main",
                "prim:seq.empty[Int] pushi:1024 word:fill prim:seq.empty[Seq(Int)] roll:2 \
                 pushi:2048 prim:int.div word:pairs dup prim:seq.len[Seq(Int)] pushi:8 \
                 prim:int.div word:dropped prim:seq.empty[Int] pushi:3000 word:fill \
                 prim:seq.len[Int] swap drop swap drop",
            ),
            // The first of each pair stays on the stack, below the block that all are made
            // of and the list of the others.
            (
                "pairs",
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub roll:2 prim:seq.empty[Int] prim:seq.empty[Int] \
                 pushi:33 word:turns roll:4 swap prim:seq.push[Seq(Int)] roll:2 swap roll:3 \
                 word:pairs ] if",
            ),
            (
                "turns",
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub roll:2 pick:3 prim:seq.concat[Int] \
                 roll:2 pick:3 prim:seq.concat[Int] roll:2 word:turns ] if",
            ),
            // Each drop frees a sequence, and few steps lie between two of them.
            (
                "dropped",
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub roll:3 drop roll:3 drop roll:3 drop roll:3 drop \
                 roll:3 drop roll:3 drop roll:3 drop roll:3 drop word:dropped ] if",
            ),
            FILL,
        ],
        |_| 3000,
    ),
    (
        "n / 64 rows on the stack, each dropped by its own step, then 300 appends",
        &[
            (
                "main",
                "pushi:64 prim:int.div dup prim:seq.empty[Seq(Int)] swap word:rows swap dup \
                 word:stacked swap drop pushi:3000 word:spin pushi:16 prim:int.div \
                 word:dropped prim:seq.empty[Int] pushi:300 word:fill prim:seq.len[Int]",
            ),
            // Not in the order in which they lie in memory. Their number stays on top.
            (
                "stacked",
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub pick:2 pick:1 pushi:7919 prim:int.mul pick:3 \
                 prim:int.mod prim:seq.at[Seq(Int)] roll:3 roll:3 roll:3 word:stacked ] if",
            ),
            (
                "dropped",
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub swap drop swap drop swap drop swap drop swap drop \
                 swap drop swap drop swap drop swap drop swap drop swap drop swap drop swap drop \
                 swap drop swap drop swap drop word:dropped ] if",
            ),
            FILL,
            ROWS,
            SPIN,
        ],
        |_| 300,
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
fn one(program: usize, size: u32, shown: Option<&Shown>) {
    let (name, words, expected) = PROGRAMS[program];
    let image = decode_fixture_line(&programs::fixture_row(words, &[]))
        .expect("well-formed program")
        .image;
    if shown.is_none_or(|shown| shown.planted.is_some()) {
        firth_vm::keep_freed_memory();
    }
    let least = if size > SIZES[SIZES.len() - 1] {
        LEAST_BEYOND
    } else {
        LEAST
    };
    step_times::start(shown.and_then(|shown| shown.planted), least);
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

/// A defect, the program that shows it, and the size at which it does.
struct Shown {
    name: &'static str,
    /// None for a VM that does not call `keep_freed_memory`.
    planted: Option<Planted>,
    program: usize,
    size: u32,
}

const PLANTED: [Shown; 7] = [
    Shown {
        name: "doubling",
        planted: Some(Planted::Doubling),
        program: 0,
        size: 22,
    },
    Shown {
        name: "freed-at-once",
        planted: Some(Planted::FreedAtOnce),
        program: 2,
        size: 20,
    },
    Shown {
        name: "freed-with-its-leaf",
        planted: Some(Planted::FreedAtOnce),
        program: 7,
        size: 20,
    },
    // These show with the allocator of glibc.
    Shown {
        name: "given-back",
        planted: None,
        program: 6,
        size: 20,
    },
    Shown {
        name: "unjoined",
        planted: Some(Planted::Unjoined),
        program: 8,
        size: 20,
    },
    Shown {
        name: "unjoined-leaves",
        planted: Some(Planted::Unjoined),
        program: 9,
        size: 22,
    },
    Shown {
        name: "unjoined-at-pause",
        planted: Some(Planted::UnjoinedAtPause),
        program: 10,
        size: 22,
    },
];

fn planted(name: &str) -> Option<&'static Shown> {
    PLANTED.iter().find(|shown| shown.name == name)
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let mut only = None;
    let defect = match args[..] {
        ["one", program, size, ref rest @ ..] => {
            let number = |text: &str| text.parse::<u32>().expect("a number");
            one(
                number(program) as usize,
                number(size),
                rest.first().and_then(|name| planted(name)),
            );
            return ExitCode::SUCCESS;
        }
        [] | ["--large"] => None,
        ["--at", program, size] => {
            only = Some((
                program.parse::<usize>().expect("the place of a program"),
                size.parse::<u32>().expect("a power of two"),
            ));
            None
        }
        ["--planted", name] if planted(name).is_some() => Some(name),
        _ => {
            let names: Vec<&str> = PLANTED.iter().map(|shown| shown.name).collect();
            eprintln!(
                "usage: step_times [--large | --at <program> <size> | --planted {}]",
                names.join("|")
            );
            return ExitCode::from(64);
        }
    };
    println!(
        "The longest step in microseconds, each the fastest of {PROCESSES} processes{}. \
         `-` is less than {}, and {} above 2^22.\n",
        defect.map_or(String::new(), |name| format!(", planted: {name}")),
        LEAST / 1000,
        LEAST_BEYOND / 1000
    );
    let shows = defect.and_then(planted);
    let shown = only.or(shows.map(|shown| (shown.program, shown.size)));
    let sizes = match (shown, &args[..]) {
        (Some((_, size)), _) => &[SIZES[0], size][..],
        (None, ["--large"]) => &SIZES[..],
        _ => &SIZES[..ALWAYS],
    };
    let heads: Vec<String> = sizes.iter().map(|size| format!("n = 2^{size}")).collect();
    println!("| program | step | {} |", heads.join(" | "));
    println!("|---|---|{}", "---:|".repeat(sizes.len()));
    let mut failed = false;
    for (program, (name, ..)) in PROGRAMS.iter().enumerate() {
        if shown.is_some_and(|(only, _)| only != program) {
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
            let least = times[0].max(LEAST);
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
