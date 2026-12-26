//! The limit of real memory that `--memory` sets, and that every run has on macOS:
//! a program that needs more is stopped and reported before the process holds
//! more than 5 % over it (`meta/decisions/run-memory-limit-macos.md`). Each run
//! has a step limit too, or an end to its input, far enough that a VM without the
//! limit passes the bound, and yet stops. On macOS the 5 % are tested on the
//! footprint. What the VM has allocated is bounded there by the steps alone, at
//! about 1.6 times the limit, in `memory_that_is_used_again_counts`.
#![cfg(any(target_os = "linux", target_os = "macos"))]

use std::process::{Command, Stdio};
use std::sync::Arc;

use firth_vm::{CaseDecl, DataType, Declarations, TypeDecl};

mod endless;
use endless::programs as bench;
use endless::{Scratch, decoded, programs};

const LIMIT_MIB: u64 = 128;

/// What a run did, and the most memory it held, in bytes.
struct Run {
    status: Option<i32>,
    written: Vec<u8>,
    /// The first line on standard error.
    said: String,
    most: u64,
}

/// Runs `firth-vm` with `args` over 400 MB of lines, and measures it: resident
/// pages on Linux and the footprint on macOS.
fn measured(args: &[&str]) -> Run {
    measured_with(None, args)
}

/// The same with a setting of the allocator of macOS, `MallocLargeCache`.
fn measured_with(cache: Option<&str>, args: &[&str]) -> Run {
    let measure: &[&str] = if cfg!(target_os = "macos") {
        &["/usr/bin/time", "-l"]
    } else {
        &[
            "python3",
            "-c",
            "import resource, subprocess, sys\n\
             status = subprocess.call(sys.argv[1:])\n\
             most = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss * 1024\n\
             print(most, ' peak memory footprint', file=sys.stderr)\n\
             sys.exit(status)",
        ]
    };
    let mut shell = Command::new("/bin/sh");
    shell.env_remove("MallocLargeCache");
    if let Some(cache) = cache {
        shell.env("MallocLargeCache", cache);
    }
    let output = shell
        .args([
            "-c",
            "yes 2>/dev/null | head -c 400000000 2>/dev/null | \"$@\"",
            "sh",
        ])
        .args(measure)
        .arg(env!("CARGO_BIN_EXE_firth-vm"))
        .args(args)
        .stdin(Stdio::null())
        .output()
        .expect("sh starts");
    let errors = String::from_utf8(output.stderr).expect("UTF-8");
    let most = errors
        .lines()
        .find_map(|line| line.trim().strip_suffix("peak memory footprint"))
        .and_then(|bytes| bytes.trim().parse().ok());
    Run {
        status: output.status.code(),
        written: output.stdout,
        said: errors.lines().next().unwrap_or_default().to_owned(),
        most: most.unwrap_or_else(|| panic!("no measure: {errors}")),
    }
}

/// Runs an image that needs more memory than `LIMIT_MIB`, and checks that it ends
/// there.
fn ends_at_the_limit(name: &str, image: &str, steps: u64, long: &str) {
    ends_at_the_limit_with(None, name, image, steps, long);
}

fn ends_at_the_limit_with(cache: Option<&str>, name: &str, image: &str, steps: u64, long: &str) {
    let run = measured_with(
        cache,
        &[
            "exec",
            image,
            "--memory",
            &LIMIT_MIB.to_string(),
            "--fuel",
            &steps.to_string(),
            "--",
            "abc",
            long,
        ],
    );
    #[allow(clippy::cast_precision_loss)]
    let share = run.most as f64 / (LIMIT_MIB << 20) as f64;
    println!("{name}: {share:.3} of the limit");
    assert_eq!(run.status, Some(70), "{name}: {}", run.said);
    assert_eq!(run.written, b"abc", "{name}");
    assert!(
        run.said.starts_with("firth: memory-limit at "),
        "{name}: {}",
        run.said
    );
    let why = ": a recursion that never ends is a usual cause, or a value that only grows; it \
               may have 128 MiB, the limit that was set with `--memory`; a higher one, or none, \
               gives it more";
    assert!(run.said.ends_with(why), "{name}: {}", run.said);
    assert!(share <= 1.05, "{name} held {share:.3} of its limit");
}

/// Steps after which a VM without a limit holds about twice `LIMIT_MIB`, or more.
fn steps(name: &str) -> u64 {
    match name {
        "joined" | "one text" => 90,
        "name read" | "name written" => 128,
        "both" => 256_000,
        "nested" | "quotations" => 4_096_000,
        "frames" | "texts and frames" => 10_485_760,
        "lines" | "texts" => 16_384_000,
        "values" => 33_554_432,
        "eq" | "extended" => 52_428_800,
        "read-all" => 100,
        _ => panic!("no steps for {name}"),
    }
}

#[test]
fn an_endless_program_is_stopped_near_its_limit() {
    let scratch = Scratch::new("held");
    let long = "a".repeat(24_000);
    for (name, words) in programs() {
        ends_at_the_limit(name, &scratch.image(&words), steps(name), &long);
    }
}

/// One of each four short texts is kept and the others are dropped, so nearly every
/// page of the allocator stays in use, and what the program holds is a small part of
/// what its process does.
#[test]
fn memory_that_dropped_values_leave_in_pieces_counts() {
    let scratch = Scratch::new("pieces");
    let image = scratch.image(&[
        (
            "main",
            "pushi:0 prim:io.arg drop prim:io.write-out prim:seq.empty[Text] word:more",
        ),
        (
            "more",
            "prim:seq.empty[Text] pushi:40000 word:fill drop word:more",
        ),
        (
            "fill",
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap \
             word:one word:one word:one swap roll:2 word:one roll:2 roll:2 word:fill ] if",
        ),
        (
            "one",
            "pushv:text:6161 pushv:text:6262 prim:text.concat prim:seq.push[Text]",
        ),
    ]);
    ends_at_the_limit("pieces", &image, 104_857_600, "");
}

/// 100 texts of 1 MiB, each with room for 2 MiB, fit; then each is filled, and
/// that is a write into room that was there already.
#[test]
fn a_write_into_room_that_was_there_counts() {
    let scratch = Scratch::new("room");
    let main = format!(
        "pushi:0 prim:io.arg drop prim:io.write-out pushv:text:{} {} pushi:100 word:more drop drop",
        "61".repeat(8),
        "dup prim:text.concat ".repeat(17)
    );
    let image = scratch.image(&[
        ("main", &main),
        (
            "more",
            "dup pushi:0 prim:eq[Int] pushq:[ drop prim:seq.empty[Text] swap ] \
             pushq:[ word:step ] if",
        ),
        (
            "step",
            "pick:1 pushv:text:61 prim:text.concat pushv:text:61 prim:text.concat roll:2 roll:2 \
             pushi:1 prim:int.sub word:more word:fill",
        ),
        (
            "fill",
            "roll:2 pick:1 prim:text.concat roll:2 swap prim:seq.push[Text] swap",
        ),
    ]);
    ends_at_the_limit("room", &image, 100_000, "");
}

/// A text of 32 MiB gets room for 64, others take what is left, and then 32 MiB more
/// are written into that room at once. The others take 1 MiB more in each round, so
/// that in one of them the 16 MiB that a check keeps free are there and the 32 are not.
#[test]
fn a_large_write_into_room_that_was_there_must_fit() {
    let scratch = Scratch::new("large-write");
    let main = format!(
        "pushi:0 prim:io.arg drop prim:io.write-out pushv:text:{} {} pushi:16 word:round",
        "61".repeat(8),
        "dup prim:text.concat ".repeat(17)
    );
    let doubled = "dup prim:text.concat ".repeat(5);
    let round = format!(
        "pick:1 pushv:text:61 prim:text.concat {doubled} pushv:text:61 prim:text.concat pick:2 {doubled} \
         pick:3 prim:seq.empty[Text] pick:4 word:fill \
         roll:3 roll:3 prim:text.concat drop drop drop pushi:1 prim:int.add word:round"
    );
    let image = scratch.image(&[
        ("main", &main),
        ("round", &round),
        (
            "fill",
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap pick:2 \
             pushv:text:61 prim:text.concat prim:seq.push[Text] swap word:fill ] if",
        ),
    ]);
    ends_at_the_limit("large write", &image, 100_000, "");
}

/// Each round fills 40 MiB and drops them, and then keeps 20 MiB in the same memory.
/// macOS does not charge a process again for memory its allocator uses again, so a
/// limit on the footprint alone lets these programs go on: the steps are enough for
/// 1.6 times the limit. `MallocLargeCache=0` makes macOS 26 give more memory back.
#[test]
fn memory_that_is_used_again_counts() {
    let scratch = Scratch::new("reuse");
    for (doublings, texts, steps) in [(17, 1, 9_500), (14, 8, 75_000)] {
        let main = format!(
            "pushi:0 prim:io.arg drop prim:io.write-out pushv:text:{} {} prim:seq.empty[Text] \
             word:round",
            "61".repeat(8),
            "dup prim:text.concat ".repeat(doublings)
        );
        let round = format!(
            "pick:1 prim:seq.empty[Text] pushi:{} word:fill drop drop pushi:{} word:fill \
             word:round",
            40 * texts,
            20 * texts
        );
        let image = scratch.image(&[
            ("main", &main),
            ("round", &round),
            (
                "fill",
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap \
                 pick:2 pushv:text:61 prim:text.concat prim:seq.push[Text] swap word:fill ] if",
            ),
        ]);
        for cache in [None, Some("0")] {
            let name = format!("again, {texts} per MiB, cache {cache:?}");
            ends_at_the_limit_with(cache, &name, &image, steps, "");
        }
    }
}

/// A text of 33,000 bytes takes three pages of macOS, 48 KiB. 2,300 of them are
/// dropped, and then 3,140 kept, partly in the same memory, which macOS may not charge
/// again. They hold 147 MiB, and their bytes alone are 99. This says that the run ends,
/// not why: the footprint can end it without the count, as it did in every round on
/// macOS 26 without `MallocLargeCache` and in one of 20 on macOS 15. That such a text
/// counts with its pages is tested where the count is, in `macos-memory/src/lib.rs`.
#[cfg(target_os = "macos")]
#[test]
fn the_pages_of_a_large_text_count() {
    let scratch = Scratch::new("pages");
    let image = scratch.image(&[
        (
            "main",
            "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 prim:io.arg drop \
             prim:seq.empty[Text] pushi:2300 word:fill drop \
             prim:seq.empty[Text] pushi:3140 word:fill drop drop",
        ),
        (
            "fill",
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap \
             pick:2 pushv:text:61 prim:text.concat prim:seq.push[Text] swap word:fill ] if",
        ),
    ]);
    let long = "a".repeat(32_999);
    for cache in [None, Some("0")] {
        let name = format!("pages, cache {cache:?}");
        ends_at_the_limit_with(cache, &name, &image, 1_000_000, &long);
    }
}

/// Reading what is held needs a file descriptor. With too few the option is refused.
/// With one more the reading fails only while the program's own file is open, and the
/// run ends there: it never goes on without a limit.
#[cfg(target_os = "linux")]
#[test]
fn a_reading_that_fails_ends_the_run() {
    let scratch = Scratch::new("unread");
    let image = scratch.image(&[(
        "main",
        "pushi:0 prim:io.arg drop prim:io.read-file drop drop",
    )]);
    // More than the 7 MiB after which a check is made.
    let file = scratch.0.join("file");
    std::fs::write(&file, vec![b'a'; 8_000_000]).expect("written");
    let mut seen = Vec::new();
    for descriptors in 4..64 {
        let output = Command::new("/bin/sh")
            .args([
                "-c",
                "ulimit -n \"$1\" && exec \"$2\" exec \"$3\" --memory 128 -- \"$4\"",
                "sh",
                &descriptors.to_string(),
                env!("CARGO_BIN_EXE_firth-vm"),
                &image,
                file.to_str().expect("UTF-8"),
            ])
            .stdin(Stdio::null())
            .output()
            .expect("sh starts");
        let said = String::from_utf8_lossy(&output.stderr).into_owned();
        let refused = said.contains("firth: --memory needs a system that says how much memory");
        let limited = said.starts_with("firth: memory-limit at main@");
        match output.status.code() {
            Some(69) if refused => seen.push("refused"),
            Some(70) if limited => seen.push("ended"),
            Some(0) => {
                seen.push("finished");
                break;
            }
            // With fewer still the VM cannot start or read its image.
            _ => assert!(seen.is_empty(), "{descriptors}: {said}"),
        }
    }
    seen.dedup();
    assert_eq!(seen, ["refused", "ended", "finished"]);
}

/// A file is not read whole before it is counted, whether it says how large it is
/// or not.
#[test]
fn a_file_larger_than_the_limit_is_not_read_whole() {
    let scratch = Scratch::new("read");
    let image = scratch.image(&[(
        "main",
        "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 prim:io.arg drop prim:io.read-file \
         drop drop",
    )]);
    let file = scratch.0.join("file");
    let name = file.to_str().expect("UTF-8");
    std::fs::File::create(&file)
        .and_then(|made| made.set_len(400_000_000))
        .expect("a file");
    ends_at_the_limit("file", &image, 100, name);
    std::fs::remove_file(&file).expect("it goes");
    let made = Command::new("mkfifo").arg(&file).status();
    assert!(made.expect("mkfifo starts").success());
    let mut writer = Command::new("/bin/sh")
        .args([
            "-c",
            "yes 2>/dev/null | head -c 400000000 >\"$1\" 2>/dev/null",
            "sh",
            name,
        ])
        .spawn()
        .expect("sh starts");
    ends_at_the_limit("pipe", &image, 100, name);
    writer.wait().expect("the writer ends");
}

/// The program needs about 3/4 of its limit, drops nearly half of that and takes it
/// again, three times. Memory that is given back can be had again.
#[test]
fn memory_that_was_given_back_can_be_taken_again() {
    let scratch = Scratch::new("again");
    let image = scratch.image(&[
        (
            "main",
            "prim:seq.empty[Text] pushi:500000 word:fill pushi:3 word:again drop",
        ),
        (
            "again",
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ prim:seq.empty[Text] pushi:500000 \
             word:fill drop pushi:1 prim:int.sub word:again ] if",
        ),
        (
            "fill",
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap \
             pushv:text:61616161 pushv:text:6262 prim:text.concat prim:seq.push[Text] swap \
             word:fill ] if",
        ),
    ]);
    let run = measured(&["exec", &image, "--memory", &LIMIT_MIB.to_string()]);
    assert_eq!(run.status, Some(0), "{}", run.said);
}

/// The bytes held at most by a program of `programs.rs`, run on `n`.
fn most_held(name: &str, words: &[(&str, &str)], n: u32) -> u64 {
    let scratch = Scratch::new(name);
    let main = format!("pushi:{n} word:program drop");
    let mut words = words.to_vec();
    words[0].0 = "program";
    words.push(("main", &main));
    let run = measured(&["exec", &scratch.image(&words)]);
    assert_eq!(run.status, Some(0), "{name}: {}", run.said);
    println!("{name}, {n}: {} KiB", run.most >> 10);
    run.most
}

/// A program that lets go of a long value in each round holds no more after many rounds
/// than after one, though what it lets go of is freed by and by. A round of 60,000
/// integers makes 0.9 MiB, one of 30,000 texts 0.9 and one text of 450,000 bytes 0.9, so
/// that 100 rounds of which nothing is freed hold 80 MiB more.
#[test]
fn values_made_and_dropped_in_each_round_do_not_add_up() {
    for (name, words) in [
        ("integers", bench::CHURN_INTS),
        ("texts", bench::CHURN_TEXTS),
        ("text", bench::CHURN_TEXT),
    ] {
        let [once, often] = [1, 100].map(|rounds| most_held(name, words, rounds));
        let more = often.saturating_sub(once);
        assert!(
            more <= 8 << 20,
            "{name}: {more} bytes more after 100 rounds"
        );
    }
}

/// Versions of a long sequence that is kept share its blocks, and are let go of one after
/// the other or many at a time. What waits to be freed is then mostly references to blocks
/// that stay. After five times as many turns no more is held. A turn makes 4 KiB or more.
/// The measure is never less than the 14 MiB of what starts the VM, so 0.7 KiB that a turn
/// leaves would be found.
#[test]
fn versions_of_a_kept_sequence_do_not_add_up() {
    let mut last = Vec::new();
    // Its element, an item, and how often its first 1,024 items are joined: 128 leaves.
    for (element, item, joined) in [
        ("Int", "pushi:7", 128),
        ("Bool", "pushb:true", 1024),
        ("Text", "pushv:text:61", 32),
        ("Seq(Int)", "prim:seq.empty[Int]", 32),
    ] {
        let push = format!("{item} prim:seq.push[{element}]");
        let set = format!("pushi:7 {item} prim:seq.set[{element}]");
        let length = joined * 1024;
        let slice = format!("pushi:7 pushi:{} prim:seq.slice[{element}]", length - 7);
        let batch = "pushi:7 prim:int.mod";
        // Each turn has the kept sequence and the number of the turn on the stack.
        for (name, turn) in [
            ("push", format!("pick:1 {push} drop")),
            ("set", format!("pick:1 {set} drop")),
            ("slice", format!("pick:1 {slice} drop")),
            // The new version is the one that is kept.
            ("replaced", format!("swap dup {set} swap drop swap")),
            // Seven at a time are held by another sequence.
            (
                "batches",
                format!(
                    "roll:2 pick:2 {push} prim:seq.push[Seq({element})] roll:2 roll:2 \
                     dup {batch} pushi:0 prim:eq[Int] \
                     pushq:[ roll:2 drop prim:seq.empty[Seq({element})] roll:2 roll:2 ] \
                     pushq:[ ] if"
                ),
            ),
        ] {
            let again = format!(
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub {turn} word:turns ] if"
            );
            let filled = format!(
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub swap {push} swap word:filled ] if"
            );
            let joins = format!(
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub roll:2 pick:2 prim:seq.concat[{element}] \
                         roll:2 roll:2 word:joined ] if"
            );
            let program = format!(
                "prim:seq.empty[Seq({element})] prim:seq.empty[{element}] \
                 prim:seq.empty[{element}] pushi:1024 word:filled pushi:{joined} word:joined \
                 drop {push} roll:2 word:turns drop"
            );
            let words = [
                ("program", program.as_str()),
                ("turns", &again),
                ("filled", &filled),
                ("joined", &joins),
            ];
            let name = format!("{name} {element}");
            let [few, many] = [4_000, 20_000].map(|turns| most_held(&name, &words, turns));
            if many > few + (1 << 20) {
                last.push(format!("{name}: {} KiB more", (many - few) >> 10));
            }
        }
    }
    assert!(last.is_empty(), "{last:?}");
}

/// Values nested 1,000,000 deep, of which each holds the next twice, are dropped and freed
/// by a VM that has the stack of any process. Were one reference dropped with the other,
/// each level would call the next.
#[test]
fn a_deep_value_that_is_held_twice_at_each_level_is_dropped() {
    let tree = |name: &str| DataType::Named(Arc::from(name));
    let case = |name: &str, fields: Vec<(&str, DataType)>| CaseDecl {
        name: name.into(),
        fields: fields
            .into_iter()
            .map(|(name, of)| (name.into(), of))
            .collect(),
    };
    let types = Declarations::new(vec![TypeDecl {
        name: "Tree".into(),
        cases: vec![
            case("leaf", vec![]),
            case(
                "fork",
                vec![("left", tree("Tree")), ("right", tree("Tree"))],
            ),
            case(
                "list",
                vec![("trees", DataType::Seq(Arc::new(tree("Tree"))))],
            ),
        ],
    }])
    .expect("types");
    let nest = |level: &str| {
        format!(
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
             pushq:[ pushi:1 prim:int.sub swap {level} swap word:nest ] if"
        )
    };
    for (name, first, level, depth) in [
        (
            "quotations",
            "pushq:[ ]",
            "dup quote swap quote compose",
            1_000_000,
        ),
        (
            "nodes",
            "prim:node.make[Tree,0]",
            "dup prim:node.make[Tree,1]",
            1_000_000,
        ),
        (
            "short lists",
            "prim:node.make[Tree,0]",
            "dup prim:seq.empty[@Tree] swap prim:seq.push[@Tree] swap prim:seq.push[@Tree] \
             prim:node.make[Tree,2]",
            1_000_000,
        ),
        // The two are in one leaf, and the 300 items of a list are made by doubling.
        (
            "long lists",
            "prim:node.make[Tree,0]",
            "prim:seq.empty[@Tree] swap prim:seq.push[@Tree] dup prim:seq.concat[@Tree] \
             prim:node.make[Tree,0] prim:seq.push[@Tree] \
             dup prim:seq.concat[@Tree] dup prim:seq.concat[@Tree] dup prim:seq.concat[@Tree] \
             dup prim:seq.concat[@Tree] dup prim:seq.concat[@Tree] dup prim:seq.concat[@Tree] \
             dup prim:seq.concat[@Tree] prim:node.make[Tree,2]",
            20_000,
        ),
    ] {
        let scratch = Scratch::new("twice");
        let main = format!("{first} pushi:{depth} word:nest drop pushi:20000 word:spin");
        let nest = nest(level);
        let words = decoded(&[("main", &main), ("nest", &nest), bench::SPIN]);
        let run = measured(&["exec", &scratch.image_with(types.clone(), words)]);
        assert_eq!(run.status, Some(0), "{name}: {}", run.said);
    }
}

/// What a program let go of and is not freed yet does not end a run that has room
/// without it. Each limit is the least at which the program completed when all was freed
/// at once, and a sequence was one block (commit 3735328, built as this is), and
/// 8 MiB. What a process of another allocator needs is not known.
#[cfg(all(target_os = "linux", target_env = "gnu"))]
#[test]
fn memory_that_was_let_go_is_there_when_it_is_needed() {
    let long = "61".repeat(32);
    let kept_text = format!(
        "prim:seq.empty[Text] pushv:text:{long} pushi:100000 word:texts drop pushv:text:61 \
         pushv:text:61 pushi:1024 word:grow pushi:63488 word:joined drop prim:seq.push[Text] \
         pushv:text:{long} pushi:100000 word:texts drop dup pushi:100000 prim:seq.at[Text] \
         swap drop pushv:text:62 prim:text.concat drop"
    );
    let joined = (
        "joined",
        "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
         pushq:[ pushi:1 prim:int.sub roll:2 pick:2 prim:text.concat roll:2 roll:2 word:joined ] if",
    );
    let (fill, rows, grow, texts, spin) = (
        bench::FILL,
        bench::ROWS,
        bench::GROW,
        bench::TEXTS,
        bench::SPIN,
    );
    // Its name, the limit in MiB, the code of `main` and the other words.
    type Program<'a> = (&'a str, u32, &'a str, &'a [(&'a str, &'a str)]);
    let programs: &[Program] = &[
        (
            "rows, then integers",
            56,
            "prim:seq.empty[Seq(Int)] pushi:200000 word:rows drop \
             prim:seq.empty[Int] pushi:1100000 word:fill drop",
            &[rows, fill],
        ),
        (
            "rows, then a text",
            93,
            "prim:seq.empty[Seq(Int)] pushi:200000 word:rows drop \
             pushv:text:61 pushi:33554432 word:grow drop",
            &[rows, grow],
        ),
        (
            "rows, four times",
            56,
            "prim:seq.empty[Seq(Int)] pushi:200000 word:rows drop \
             prim:seq.empty[Seq(Int)] pushi:200000 word:rows drop \
             prim:seq.empty[Seq(Int)] pushi:200000 word:rows drop \
             prim:seq.empty[Seq(Int)] pushi:200000 word:rows drop",
            &[rows],
        ),
        (
            "a row that is kept",
            57,
            "prim:seq.empty[Seq(Int)] pushi:100000 word:rows prim:seq.empty[Int] \
             pushi:100000 word:fill prim:seq.push[Seq(Int)] pushi:100000 word:rows \
             pushi:100000 prim:seq.at[Seq(Int)] pushi:7 pushi:7 prim:seq.set[Int] drop",
            &[rows, fill],
        ),
        (
            "a slice of rows",
            56,
            "prim:seq.empty[Seq(Int)] pushi:200000 word:rows pushi:66000 pushi:100000 \
             prim:seq.slice[Seq(Int)] drop pushi:20000 word:spin",
            &[rows, spin],
        ),
        // Dropped values hold the text too when it is written to. A copy of its 62 MiB,
        // with room to grow, is far more than the 8 MiB.
        (
            "a text that garbage holds",
            135,
            &kept_text,
            &[texts, grow, joined],
        ),
    ];
    let scratch = Scratch::new("let-go");
    for (name, mib, main, words) in programs {
        let words = [&[("main", *main)], *words].concat();
        let run = measured(&["exec", &scratch.image(&words), "--memory", &mib.to_string()]);
        assert_eq!(run.status, Some(0), "{name} in {mib} MiB: {}", run.said);
    }
}

/// The status of a program and what it wrote, in a process that may have so many KiB of
/// address space.
#[cfg(target_os = "linux")]
fn within(kib: usize, image: &str) -> (Option<i32>, Vec<u8>) {
    let output = Command::new("/bin/sh")
        .args(["-c", "ulimit -v \"$1\" && exec \"$2\" exec \"$3\"", "sh"])
        .arg(kib.to_string())
        .args([env!("CARGO_BIN_EXE_firth-vm"), image])
        .output()
        .expect("sh starts");
    (output.status.code(), output.stdout)
}

/// A program that has no more address space for the blocks of a sequence ends with the
/// status of its limit (70), and what it wrote is there. Were a block made without a look
/// at whether there is room for it, the allocator would end the process. That shows at some
/// limits only, which for the slices of before came again after 18 MiB: so much they took
/// between two checks, and 16 are asked for.
#[cfg(target_os = "linux")]
#[test]
fn a_sequence_without_address_space_ends_the_run() {
    let hello = "pushv:text:68656c6c6f0a prim:io.write-out";
    // 139,265 integers are 137 leaves, so there is a branch that holds the first. Each slice
    // starts inside that leaf, and takes four steps to make.
    let slice = |at| format!("pick:{at} pushi:1 pushi:139264 prim:seq.slice[Int] ");
    let slices = (0..500).map(slice).collect::<String>() + "pick:500 word:slices";
    let main = format!("{hello} prim:seq.empty[Int] pushi:139265 word:fill word:slices");
    let sliced = [("main", main.as_str()), ("slices", &slices), bench::FILL];
    let main = format!("{hello} prim:seq.empty[Int] pushi:1024 word:fill word:doubled");
    let doubled = [
        ("main", main.as_str()),
        ("doubled", "dup prim:seq.concat[Int] word:doubled"),
        bench::FILL,
    ];
    let mut wrong = Vec::new();
    for (name, words, limits) in [
        ("slices", &sliced[..], 120..156),
        ("doubled", &doubled, 120..156),
        ("doubled", &doubled, 580..592),
    ] {
        let scratch = Scratch::new("no-space");
        let image = scratch.image(words);
        for half_mib in limits {
            let ended = within(half_mib << 9, &image);
            if ended != (Some(70), b"hello\n".to_vec()) {
                wrong.push(format!("{name} in {half_mib} / 2 MiB: {:?}", ended.0));
            }
        }
    }
    assert!(wrong.is_empty(), "{wrong:?}");
}

/// A sequence that was cut from inside a block of a longer one needs no more memory than one
/// made of its items alone, but for 8 MiB: neither when many are kept, nor when versions
/// of one are, each of which copies the block that the write is in. Each is held by nothing
/// else when it is cut.
#[test]
fn a_slice_needs_no_more_than_its_items() {
    // The same `count` items after `hidden` others, and after none.
    let fill = |element: &str, item: &str| {
        format!(
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap {item} \
             prim:seq.push[{element}] swap word:filled ] if"
        )
    };
    let turns = |turn: &str| {
        format!(
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
             pushq:[ pushi:1 prim:int.sub {turn} word:turns ] if"
        )
    };
    let mut last = Vec::new();
    for (name, element, item, hidden, count, turn_count) in [
        ("versions", "Int", "pushi:7", 1_020, 8, 100_000),
        ("versions", "Bool", "pushb:true", 8_190, 6, 100_000),
        ("versions", "Text", "pushv:text:61", 252, 8, 100_000),
        ("slices", "Text", "pushv:text:61", 200, 740, 20_000),
    ] {
        let filled = fill(element, item);
        let held = |hidden: usize| {
            // On the stack are the list that keeps all, one or two sequences, and the turns
            // that are left.
            let cut = format!(
                "pushi:{hidden} pushi:{} prim:seq.slice[{element}]",
                hidden + count
            );
            let empty = format!("prim:seq.empty[{element}]");
            let keep = format!("prim:seq.push[Seq({element})]");
            let (first, turn, last) = if name == "versions" {
                (
                    format!("{empty} pushi:{} word:filled {cut}", hidden + count),
                    format!(
                        "roll:2 pick:2 pushi:0 {item} prim:seq.set[{element}] {keep} roll:2 roll:2"
                    ),
                    "drop",
                )
            } else {
                (
                    format!("{empty} pushi:{hidden} word:filled {empty} pushi:{count} word:filled"),
                    format!(
                        "roll:3 {empty} pick:4 prim:seq.concat[{element}] \
                         pick:3 prim:seq.concat[{element}] {cut} {keep} roll:3 roll:3 roll:3"
                    ),
                    "drop drop",
                )
            };
            let depth = if name == "versions" { 2 } else { 3 };
            let program =
                format!("prim:seq.empty[Seq({element})] {first} roll:{depth} word:turns {last}");
            let turn = turns(&turn);
            let words = [
                ("program", program.as_str()),
                ("turns", &turn),
                ("filled", &filled),
            ];
            // The number of turns is below the list.
            most_held(&format!("{name} {element}"), &words, turn_count)
        };
        let (inside, alone) = (held(hidden), held(0));
        if inside > alone + (8 << 20) {
            last.push(format!(
                "{name} {element}: {} KiB more",
                (inside - alone) >> 10
            ));
        }
    }
    assert!(last.is_empty(), "{last:?}");
}

/// A limit on address space (`ulimit -v`) counts free memory between values that are still
/// held, which cannot serve one large block. The program fills 2^21 integers, keeps a small
/// row for every 1,024th, so for every leaf, lets the integers go and builds a text of
/// 8 MiB. It needs room for all of these together: 17 MiB for the integers, 1 for the
/// rows, 12 for the text and the half that it is made of, 16 that a check asks for, and 8
/// for the process. When a sequence was one block, 39 MiB were enough, since the integers
/// left no gaps. In pages that are held, which `--memory` limits, it needs less than then:
/// 42 MiB in place of 50 or more.
#[cfg(all(target_os = "linux", target_env = "gnu"))]
#[test]
fn address_space_between_kept_values_is_needed_once_more() {
    let words = [
        (
            "main",
            "prim:seq.empty[Seq(Int)] prim:seq.empty[Int] pushi:2097152 word:both drop \
             pushv:text:61 pushi:8388608 word:grow prim:text.len drop drop",
        ),
        (
            "both",
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub \
             swap pick:1 prim:seq.push[Int] swap dup pushi:1024 prim:int.mod pushi:0 \
             prim:eq[Int] pushq:[ roll:2 prim:seq.empty[Int] pick:2 prim:seq.push[Int] \
             prim:seq.push[Seq(Int)] roll:2 roll:2 ] pushq:[ ] if word:both ] if",
        ),
        bench::GROW,
    ];
    let scratch = Scratch::new("address-space");
    let image = scratch.image(&words);
    assert_eq!(within((17 + 1 + 12 + 16 + 8) << 10, &image).0, Some(0));
    let run = measured(&["exec", &image, "--memory", "46"]);
    assert_eq!(run.status, Some(0), "{}", run.said);
}

/// `vm-run` has the same limit, for the production executor. Without it this run
/// ends at 2^22 values, as before.
#[test]
fn vm_run_takes_a_limit_of_memory() {
    let scratch = Scratch::new("vm-run");
    let word = decoded(&[("main", "pushi:1 word:main")]).remove(0);
    let hex =
        |digest: Vec<u8>| -> String { digest.iter().map(|byte| format!("{byte:02x}")).collect() };
    let evidence = hex(firth_vm::evidence_digest(&[]));
    let text = format!(
        r#"{{"request_id":"values","target_program":{{"format_version":1,"entry":"main",
        "words":[{{"name":"main","erased_word_type":"(--)","code":[
        {{"op":"push-literal","literal":{{"kind":"int","value":1}}}},
        {{"op":"call-word","name":"main"}}],"body_digest":"{}",
        "kernel_evidence_digest":"{evidence}","refinement_evidence_digest":"{evidence}",
        "generation":0}}]}},"initial_stack":[],
        "image":{{"image_version":1,"gamma_version":{}}},"gamma_version":"0.{}",
        "executor":"production"}}"#,
        hex(firth_vm::body_digest(&word.code)),
        firth_vm::GAMMA_VERSION,
        firth_vm::GAMMA_VERSION,
    );
    let request = scratch.0.join("request");
    std::fs::write(&request, text).expect("written");
    let answer = |memory: &[&str]| {
        let output = Command::new(env!("CARGO_BIN_EXE_firth-vm"))
            .arg("vm-run")
            .args(memory)
            .stdin(std::fs::File::open(&request).expect("the request"))
            .output()
            .expect("firth-vm starts");
        (
            output.status.code(),
            String::from_utf8_lossy(&output.stdout).into_owned(),
            String::from_utf8_lossy(&output.stderr).into_owned(),
        )
    };
    let (status, limited, said) = answer(&["--memory", "64"]);
    assert_eq!(status, Some(0), "{said}");
    let start = &limited[..limited.len().min(400)];
    assert!(limited.contains("allocation-failure"), "{start}");
    // Its 2^22 values are more than an answer holds.
    let (status, _, said) = answer(&[]);
    assert_eq!(status, Some(1));
    assert!(said.contains("output-too-large"), "{said}");
    let (status, _, said) = answer(&["--memory", "31"]);
    assert_eq!(status, Some(2));
    assert_eq!(said, "--memory 31 is too little: the least is 32, in MiB\n");
}

#[test]
fn a_limit_that_is_no_number_of_mib_or_too_little_is_a_usage_error() {
    let scratch = Scratch::new("usage");
    let image = scratch.image(&[("main", "")]);
    let exec = |args: &[&str]| -> (Option<i32>, String) {
        let output = Command::new(env!("CARGO_BIN_EXE_firth-vm"))
            .args(["exec", &image])
            .args(args)
            .output()
            .expect("firth-vm starts");
        let said = String::from_utf8(output.stderr).expect("UTF-8");
        (output.status.code(), said)
    };
    assert_eq!(
        exec(&["--memory", "31"]),
        (
            Some(64),
            "firth: --memory 31 is too little: the least is 32, in MiB\n".to_owned()
        )
    );
    for wrong in [
        &["--memory"][..],
        &["--memory", "1G"],
        &["--memory", "-1"],
        &["--memory", "64", "--memory", "64"],
    ] {
        let (status, said) = exec(wrong);
        assert_eq!(status, Some(64), "{wrong:?}");
        assert!(said.starts_with("usage: firth-vm exec "), "{said}");
    }
    for right in ["32", "18446744073709551615"] {
        assert_eq!(exec(&["--memory", right]), (Some(0), String::new()));
    }
}

/// 1,100,000 levels are more than the 2^20 frames a run had where its memory was not
/// limited. What each level adds is there at the end, or the program divides by zero.
#[test]
fn a_deep_recursion_ends_with_its_result() {
    let scratch = Scratch::new("deep");
    let image = scratch.image(&[
        (
            "main",
            "pushi:1100000 word:more pushi:1100000 prim:eq[Int] pushq:[ ] \
             pushq:[ pushi:1 pushi:0 prim:int.div drop ] if",
        ),
        (
            "more",
            "dup pushi:0 prim:eq[Int] pushq:[ ] \
             pushq:[ pushi:1 prim:int.sub word:more pushi:1 prim:int.add ] if",
        ),
    ]);
    let run = measured(&["exec", &image]);
    assert_eq!(run.status, Some(0), "{}", run.said);
}

/// The limit of a run without `--memory`: 7/8 of what is free.
#[cfg(target_os = "macos")]
#[test]
fn a_run_without_the_option_has_a_limit() {
    let scratch = Scratch::new("default");
    let image = scratch.image(&programs()[0].1);
    // About 13 GB of frames, for a VM without the limit.
    const STEPS: &str = "400000000";
    let run = measured(&["exec", &image, "--fuel", STEPS, "--", "abc"]);
    assert_eq!(run.status, Some(70), "{}", run.said);
    assert_eq!(run.written, b"abc");
    if run.said.contains("step-limit") {
        // Right only on a machine so large that the steps end first.
        let said = Command::new("/usr/sbin/sysctl")
            .args(["-n", "hw.memsize"])
            .output()
            .expect("sysctl starts");
        let machine = String::from_utf8(said.stdout).expect("text");
        let machine: u64 = machine.trim().parse().expect("a number");
        assert!(run.most <= machine / 8 * 7, "{} of {machine}", run.most);
        return;
    }
    let told = run.said.split_once("it may have ").expect("the limit").1;
    let (mib, rest) = told.split_once(" MiB, ").expect("its size");
    assert_eq!(
        rest,
        "7/8 of the memory that was free when it started; with more free it gets more, and \
         `--memory <MiB>` sets another limit"
    );
    let limit = mib.parse::<u64>().expect("a number") << 20;
    println!("held {} MiB of {mib}", run.most >> 20);
    assert!(run.most <= limit / 100 * 105, "{} of {limit}", run.most);
}

/// The system's own limit is not touched by `--memory`, and one that is lower
/// still holds and is the one that is named.
#[cfg(target_os = "linux")]
#[test]
fn a_limit_of_address_space_stays_as_it_was() {
    let scratch = Scratch::new("space");
    let image = scratch.image(&programs()[0].1);
    let output = Command::new("/bin/sh")
        .args([
            "-c",
            "ulimit -v 60000; exec \"$0\" exec \"$1\" --memory 128 -- abc",
            env!("CARGO_BIN_EXE_firth-vm"),
            &image,
        ])
        .output()
        .expect("sh starts");
    let said = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(70), "{said}");
    assert!(
        said.contains("it may have 58 MiB, the limit that was set with `ulimit -v`"),
        "{said}"
    );
    // The program shows the limits of its own process.
    let image = scratch.image(&[(
        "main",
        "pushi:0 prim:io.arg drop prim:io.read-file drop prim:io.write-out",
    )]);
    let limits = |option: &[&str]| -> String {
        let output = Command::new(env!("CARGO_BIN_EXE_firth-vm"))
            .args(["exec", &image])
            .args(option)
            .args(["--", "/proc/self/limits"])
            .output()
            .expect("firth-vm starts");
        let text = String::from_utf8(output.stdout).expect("UTF-8");
        let line = text
            .lines()
            .find_map(|line| line.strip_prefix("Max address space"));
        line.and_then(|line| line.split_whitespace().next())
            .expect("the limit")
            .to_owned()
    };
    let own = std::fs::read_to_string("/proc/self/limits").expect("its limits");
    let own = own
        .lines()
        .find_map(|line| line.strip_prefix("Max address space"));
    let own = own.and_then(|line| line.split_whitespace().next());
    assert_eq!(Some(limits(&["--memory", "128"]).as_str()), own);
    // Without the option it is as it was: a share of what is free.
    assert!(limits(&[]).parse::<u64>().is_ok());
}

/// NOT TO BE MERGED: what the slices of `a_slice_needs_no_more_than_its_items` take on
/// macOS, by the tools of the system, while the program waits for a line.
#[cfg(target_os = "macos")]
#[test]
fn diagnosis_of_the_slices() {
    let turns = |turn: &str| {
        format!(
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
             pushq:[ pushi:1 prim:int.sub {turn} word:turns ] if"
        )
    };
    let filled = "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap \
                  pushv:text:61 prim:seq.push[Text] swap word:filled ] if";
    // Below the turns are the list, the items before and those of the slice.
    let slice = |before: &str, hidden: usize| {
        format!(
            "prim:seq.empty[Text] {before} prim:seq.concat[Text] pick:3 prim:seq.concat[Text] \
             pushi:{hidden} pushi:{} prim:seq.slice[Text]",
            hidden + 740
        )
    };
    let keep = "prim:seq.push[Seq(Text)] roll:3 roll:3 roll:3";
    let inside = slice("pick:4", 200);
    let alone = slice("prim:seq.empty[Text]", 0);
    for (name, turn) in [
        ("inside a block", format!("roll:3 {inside} {keep}")),
        ("alone", format!("roll:3 {alone} {keep}")),
        (
            "alone, after the others",
            format!("roll:3 {inside} drop {alone} {keep}"),
        ),
    ] {
        let scratch = Scratch::new("slices");
        let turn = turns(&turn);
        let image = scratch.image(&[
            (
                "main",
                "prim:seq.empty[Seq(Text)] prim:seq.empty[Text] pushi:200 word:filled \
                 prim:seq.empty[Text] pushi:740 word:filled pushi:20000 word:turns \
                 pushi:3000 word:spin roll:3 prim:io.read-line drop drop",
            ),
            ("turns", &turn),
            ("filled", filled),
            bench::SPIN,
        ]);
        let mut vm = Command::new(env!("CARGO_BIN_EXE_firth-vm"))
            .args(["exec", &image])
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .spawn()
            .expect("it starts");
        std::thread::sleep(std::time::Duration::from_secs(20));
        assert!(vm.try_wait().expect("a status").is_none(), "it has ended");
        println!("==== {name}");
        let id = vm.id().to_string();
        for tool in [&["vmmap", "--summary"][..], &["heap", "-s"], &["footprint"]] {
            let said = Command::new("sudo").arg("-n").args(tool).arg(&id).output();
            let said = said.expect("sudo starts");
            println!("{tool:?}: {}", String::from_utf8_lossy(&said.stderr));
            for line in String::from_utf8_lossy(&said.stdout).lines().take(120) {
                println!("{line}");
            }
        }
        vm.kill().expect("it is stopped");
        vm.wait().expect("it ends");
    }
}
