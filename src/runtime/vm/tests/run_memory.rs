//! The memory limit of `firth-vm exec`: every program here needs more memory
//! than any machine has, in its own way, and each must end with the message of
//! that limit and not with the abort of a failed allocation.
#![cfg(target_os = "linux")]

use std::io::Write;
use std::process::{Command, Output, Stdio};
use std::sync::Arc;

use firth_vm::{
    CaseDecl, DataType, Declarations, Instruction, LINEAR_TAG, Op, Operand, Quotation, TypeDecl,
    Value, WordEntry,
};

#[allow(dead_code)]
#[path = "../examples/production_bench/programs.rs"]
mod programs;

const PLAIN: &str = "(forallρ;ρ,v0:World^linear--ρ,v0:World^linear)";

struct Scratch(std::path::PathBuf);

impl Scratch {
    fn new(name: &str) -> Self {
        let directory =
            std::env::temp_dir().join(format!("firth-vm-memory-{}-{name}", std::process::id()));
        std::fs::create_dir_all(&directory).expect("scratch directory");
        Self(directory)
    }

    fn image(&self, words: &[(&str, &str)]) -> String {
        self.image_with(Declarations::default(), decoded(words))
    }

    fn image_with(&self, types: Declarations, mut words: Vec<WordEntry>) -> String {
        for word in &mut words {
            PLAIN.clone_into(&mut word.erased_word_type);
            word.body_digest = firth_vm::body_digest(&word.code);
        }
        let path = self.0.join("image");
        let image = firth_vm::seal_image_with_types(1, types, words);
        std::fs::write(&path, firth_vm::encode_image(&image)).expect("write");
        path.to_str().expect("a UTF-8 path").to_owned()
    }
}

fn decoded(words: &[(&str, &str)]) -> Vec<WordEntry> {
    firth_vm::decode_fixture_line(&programs::fixture_row(words, &[]))
        .expect("a well-formed program")
        .image
        .words
}

fn push_quote(quotation: Quotation) -> Instruction {
    Instruction {
        op: Op::PushQuote,
        operand: Some(Operand::Quote(quotation)),
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Runs the image over the output of `yes` with `ulimit -v` at `kibibytes`.
fn run(image: &str, kibibytes: u64, args: &[&str]) -> Output {
    run_with("-v", image, kibibytes, args)
}

/// `run` with another of the limits of `ulimit`.
fn run_with(limit: &str, image: &str, kibibytes: u64, args: &[&str]) -> Output {
    Command::new("/bin/sh")
        .args([
            "-c",
            "ulimit \"$1\" \"$2\"; shift 2; yes 2>/dev/null | \"$@\"",
            "sh",
            limit,
        ])
        .arg(kibibytes.to_string())
        .args([env!("CARGO_BIN_EXE_firth-vm"), "exec", image, "--"])
        .args(args)
        .stdin(Stdio::null())
        .output()
        .expect("sh starts")
}

/// Checks that a run ended at its memory limit, with what the program wrote.
fn ended_by_memory(output: &Output, limit: &str, kibibytes: u64, name: &str) {
    let said = String::from_utf8_lossy(&output.stderr);
    let at = format!("{name}, {kibibytes} KiB: {said}");
    assert_eq!(output.status.code(), Some(70), "{at}");
    assert_eq!(output.stdout, b"abc", "{at}");
    assert!(said.starts_with("firth: memory-limit at "), "{at}");
    let why = format!(
        ": a recursion that never ends is a usual cause, or a value that only grows; it may \
         have {} MiB, the limit that was set with `ulimit {limit}`; a higher one, or none, \
         gives it more\n",
        kibibytes / 1024
    );
    assert!(said.ends_with(&why), "{at}");
}

/// Writes the first argument, and then goes on for ever in `more`.
fn programs() -> Vec<(&'static str, Vec<(&'static str, &'static str)>)> {
    let start = "pushi:0 prim:io.arg drop prim:io.write-out word:more";
    vec![
        // Frames alone.
        (
            "frames",
            vec![("main", start), ("more", "word:more pushi:1 drop")],
        ),
        // Values alone.
        (
            "values",
            vec![("main", start), ("more", "pushi:1 word:more")],
        ),
        // A new text of 6 bytes at each step.
        (
            "texts",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop dup roll:2 swap prim:io.write-out swap word:more",
                ),
                ("more", "dup dup prim:text.concat swap word:more"),
            ],
        ),
        // A new text and a frame at each level.
        (
            "texts and frames",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop dup roll:2 swap prim:io.write-out swap word:more",
                ),
                (
                    "more",
                    "dup dup prim:text.concat swap word:more pushi:1 drop",
                ),
            ],
        ),
        // One text, doubled.
        (
            "one text",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop dup roll:2 swap prim:io.write-out swap word:more",
                ),
                ("more", "dup prim:text.concat word:more"),
            ],
        ),
        // New quotations: side by side, each in the next, and joined.
        (
            "quotations",
            vec![("main", start), ("more", "pushi:1 quote word:more")],
        ),
        (
            "nested",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 word:more",
                ),
                ("more", "quote word:more"),
            ],
        ),
        (
            "joined",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 quote word:more",
                ),
                ("more", "dup compose word:more"),
            ],
        ),
        // One quotation held once, which grows by one part at a time.
        (
            "extended",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 quote word:more",
                ),
                ("more", "pushi:1 quote compose word:more"),
            ],
        ),
        // Two lists of texts, twice each text, that are compared after every 100,000
        // more: what `eq` keeps grows with them and no other part does so then.
        (
            "eq",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out prim:seq.empty[Text] \
                     prim:seq.empty[Text] word:more",
                ),
                (
                    "more",
                    "pushi:100000 word:fill pick:1 pick:1 prim:eq[Seq(Text)] drop word:more",
                ),
                (
                    "fill",
                    "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub roll:2 word:twice \
                     roll:2 word:twice roll:2 word:fill ] if",
                ),
                (
                    "twice",
                    "pushv:text:61 pushv:text:62 prim:text.concat dup roll:2 swap \
                     prim:seq.push[Text] swap prim:seq.push[Text]",
                ),
            ],
        ),
        // Files whose name is a text that doubles. None has such a name.
        (
            "name read",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 prim:io.arg drop word:more",
                ),
                (
                    "more",
                    "dup prim:text.concat swap pick:1 prim:io.read-file drop drop swap word:more",
                ),
            ],
        ),
        (
            "name written",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 prim:io.arg drop word:more",
                ),
                (
                    "more",
                    "dup prim:text.concat swap pick:1 pushv:text:61 prim:io.write-file drop swap \
                     word:more",
                ),
            ],
        ),
        // Texts of about 24,000 bytes, whose failure is reported, and between them
        // sixteen quotations, whose failure is not. Between two checks by steps
        // there is room for more than 16 MiB of the texts.
        (
            "both",
            vec![
                ("main", start),
                (
                    "more",
                    "pushi:1 prim:io.arg drop swap pushi:1 quote quote quote quote quote quote \
                     quote quote quote quote quote quote quote quote quote quote swap word:more",
                ),
            ],
        ),
        // The whole of an endless input, and its lines.
        (
            "read-all",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out prim:io.read-all drop",
                ),
                ("more", "drop"),
            ],
        ),
        (
            "lines",
            vec![
                ("main", start),
                ("more", "prim:io.read-line drop swap word:more"),
            ],
        ),
    ]
}

#[test]
fn a_run_that_needs_all_memory_ends_with_the_memory_limit() {
    let scratch = Scratch::new("all");
    for (name, words) in programs() {
        let image = scratch.image(&words);
        // Limits at many distances from the sizes that vectors grow to.
        let (runs, between) = match name {
            "both" => (100, 131),
            "joined" => (45, 7_300),
            "eq" => (12, 20_000),
            "name read" | "name written" => (18, 20_000),
            _ => (12, 7_300),
        };
        for step in 0..runs {
            let kibibytes = 40_000 + step * between;
            let long = "a".repeat(24_000 + 97 * step as usize);
            let output = run(&image, kibibytes, &["abc", &long]);
            ended_by_memory(&output, "-v", kibibytes, name);
        }
    }
}

/// The limit of data is one of memory too, and is named where it is the lower.
#[test]
fn a_limit_of_data_is_the_limit() {
    let scratch = Scratch::new("data");
    let image = scratch.image(&programs()[0].1);
    let output = run_with("-d", &image, 60_000, &["abc"]);
    ended_by_memory(&output, "-d", 60_000, "frames");
}

/// `firth-vm exec` limits itself: this run waits for a line while its limit is
/// read, so no memory is taken.
#[test]
fn a_run_without_a_limit_gets_one() {
    let scratch = Scratch::new("own");
    let image = scratch.image(&[("main", "prim:io.read-line drop drop")]);
    let mut vm = Command::new(env!("CARGO_BIN_EXE_firth-vm"))
        .args(["exec", &image])
        .stdin(Stdio::piped())
        .spawn()
        .expect("the VM starts");
    let machine = std::fs::read_to_string("/proc/meminfo").expect("meminfo");
    let total: u64 = machine
        .lines()
        .find_map(|line| line.strip_prefix("MemTotal:")?.strip_suffix("kB"))
        .and_then(|kibibytes| kibibytes.trim().parse().ok())
        .expect("the memory of the machine");
    let mut found = None;
    for _ in 0..400 {
        std::thread::sleep(std::time::Duration::from_millis(25));
        let limits =
            std::fs::read_to_string(format!("/proc/{}/limits", vm.id())).expect("its limits");
        found = limits
            .lines()
            .find_map(|line| line.strip_prefix("Max address space"))
            .and_then(|line| line.split_whitespace().next()?.parse::<u64>().ok());
        if found.is_some() {
            break;
        }
    }
    vm.stdin
        .take()
        .expect("its input")
        .write_all(b"x\n")
        .expect("it reads");
    assert_eq!(vm.wait().expect("it ends").code(), Some(0));
    let limit = found.expect("a limit of address space");
    assert!(limit <= total * 1024 / 8 * 7, "{limit}");
}

/// A list of 2^24 shared texts, 256 MiB, is put in a value of a declared type
/// and dropped, again and again. That needs no memory beside the list, so the run
/// goes on to its step limit.
#[test]
fn a_large_list_in_a_value_is_freed_with_little_memory() {
    let scratch = Scratch::new("drop");
    let texts = DataType::Seq(Arc::new(DataType::Text));
    // Beside the list a value that has something inside, so that both are
    // still to do at once.
    let types = Declarations::new(vec![TypeDecl {
        name: "B".into(),
        cases: vec![CaseDecl {
            name: "b".into(),
            fields: vec![("x".into(), texts.clone()), ("y".into(), texts)],
        }],
    }])
    .expect("a type");
    let mut main = String::from(
        "prim:seq.empty[Text] pushv:text:61 prim:seq.push[Text] prim:seq.empty[Text] \
         pushv:text:61 prim:seq.push[Text]",
    );
    main.push_str(&" dup prim:seq.concat[Text]".repeat(24));
    main.push_str(" prim:node.make[B,0] drop word:main");
    let image = scratch.image_with(types, decoded(&[("main", &main)]));
    let output = Command::new("/bin/sh")
        .args([
            "-c",
            "ulimit -v 500000; exec \"$0\" exec \"$1\" --fuel 1000",
            env!("CARGO_BIN_EXE_firth-vm"),
            &image,
        ])
        .output()
        .expect("sh starts");
    let said = String::from_utf8_lossy(&output.stderr);
    assert_eq!(said, "firth: step-limit\n");
    assert_eq!(output.status.code(), Some(70));
}

/// Writes the first argument, and then runs `code` 4,096 times in one word.
fn repeated(code: Vec<Instruction>) -> Vec<WordEntry> {
    let mut words = decoded(&[
        ("main", "pushi:0 prim:io.arg drop prim:io.write-out"),
        ("more", "dup compose dup compose dup compose dup compose"),
    ]);
    let more = words.pop().expect("more").code;
    let main = &mut words[0].code;
    main.push(push_quote(Quotation {
        code,
        captures: Vec::new(),
        consumed: Vec::new(),
    }));
    for _ in 0..3 {
        main.extend(more.iter().cloned());
    }
    main.push(Instruction {
        op: Op::Call,
        operand: None,
    });
    words
}

/// A literal that owns a linear value, pushed 4,096 times, each at another place
/// of one long quotation. What the run notes of each does not grow with its code.
/// No source gives such an image, but the VM runs any that is well formed.
#[test]
fn a_linear_literal_is_not_encoded_at_each_push() {
    let scratch = Scratch::new("linear");
    let literal = Quotation {
        code: vec![Instruction {
            op: Op::PushLiteral,
            operand: Some(Operand::Literal(Value::text(vec![b'a'; 200_000]))),
        }],
        captures: vec![Value::PrimitiveValue {
            tag: LINEAR_TAG,
            bytes: Vec::new(),
        }],
        consumed: vec![false],
    };
    let words = repeated(vec![push_quote(literal)]);
    let image = scratch.image_with(Declarations::default(), words);
    let output = run(&image, 60_000, &["abc"]);
    let said = String::from_utf8_lossy(&output.stderr);
    // All are pushed: the fault has no place, since it is found when `main` has
    // ended and left them on the stack.
    assert_eq!(output.stdout, b"abc", "{said}");
    assert_eq!(said, "firth: resource-fault\n");
}

/// A literal of 40 chains of 28 quotations, each around a linear value, pushed
/// again and again with 300 more quotations between. Each push copies all of them,
/// in one step.
#[test]
fn quotations_nested_in_a_linear_literal_are_counted() {
    let scratch = Scratch::new("chains");
    let around = |captures: Vec<Value>| Quotation {
        code: Vec::new(),
        consumed: vec![false; captures.len()],
        captures,
    };
    let chain = || {
        let linear = Value::PrimitiveValue {
            tag: LINEAR_TAG,
            bytes: Vec::new(),
        };
        (0..28).fold(linear, |inside, _| Value::Quotation(around(vec![inside])))
    };
    let mut code = vec![push_quote(around((0..40).map(|_| chain()).collect()))];
    let more = format!("pushi:1{}", " quote".repeat(300));
    code.extend(decoded(&[("more", &more)]).remove(0).code);
    let image = scratch.image_with(Declarations::default(), repeated(code));
    for step in 0..42 {
        let kibibytes = 70_000 + step * 3_100;
        let output = run(&image, kibibytes, &["abc"]);
        ended_by_memory(&output, "-v", kibibytes, "chains");
    }
}

/// What a program did before it ran out of memory stays done: the file it wrote
/// is there. That a file is replaced by a rename, so that it is never half
/// written, is tested with the host (`tests_host_real.rs`).
#[test]
fn a_file_written_before_the_memory_limit_stays() {
    let scratch = Scratch::new("file");
    let image = scratch.image(&[
        (
            "main",
            "pushi:0 prim:io.arg drop dup roll:2 swap prim:io.write-out pushi:1 prim:io.arg drop roll:2 prim:io.write-file drop word:more",
        ),
        ("more", "word:more pushi:1 drop"),
    ]);
    let directory = scratch.0.join("out");
    std::fs::create_dir(&directory).expect("a directory");
    let file = directory.join("file");
    let output = run(&image, 60_000, &["abc", file.to_str().expect("UTF-8")]);
    let said = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(70), "{said}");
    assert_eq!(output.stdout, b"abc");
    let files: Vec<_> = std::fs::read_dir(&directory)
        .expect("the directory")
        .map(|entry| entry.expect("an entry").file_name())
        .collect();
    assert_eq!(files, ["file"]);
    let written = std::fs::read(&file).expect("the file");
    assert!(written == b"abc", "{written:?}");
}
