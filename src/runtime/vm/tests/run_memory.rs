//! The memory limit of `firth-vm exec`: every program here needs more memory
//! than any machine has, in its own way, and each must end with the message of
//! that limit and not with the abort of a failed allocation.
#![cfg(target_os = "linux")]

use std::process::{Command, Output, Stdio};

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
        let mut words = firth_vm::decode_fixture_line(&programs::fixture_row(words, &[]))
            .expect("a well-formed program")
            .image
            .words;
        for word in &mut words {
            PLAIN.clone_into(&mut word.erased_word_type);
        }
        let path = self.0.join("image");
        let image = firth_vm::encode_image(&firth_vm::seal_image(1, words));
        std::fs::write(&path, image).expect("write");
        path.to_str().expect("a UTF-8 path").to_owned()
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Runs the image over the output of `yes` with `ulimit -v` at `kibibytes`.
fn run(image: &str, kibibytes: u64, args: &[&str]) -> Output {
    Command::new("/bin/sh")
        .args([
            "-c",
            "ulimit -v \"$1\"; shift; yes 2>/dev/null | \"$@\"",
            "sh",
        ])
        .arg(kibibytes.to_string())
        .args([env!("CARGO_BIN_EXE_firth-vm"), "exec", image, "--"])
        .args(args)
        .stdin(Stdio::null())
        .output()
        .expect("sh starts")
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
        let (runs, between) = if name == "both" {
            (100, 131)
        } else {
            (12, 7_300)
        };
        for step in 0..runs {
            let kibibytes = 40_000 + step * between;
            let long = "a".repeat(24_000 + 97 * step as usize);
            let output = run(&image, kibibytes, &["abc", &long]);
            let said = String::from_utf8_lossy(&output.stderr);
            let at = format!("{name}, {kibibytes} KiB: {said}");
            assert_eq!(output.status.code(), Some(70), "{at}");
            assert_eq!(output.stdout, b"abc", "{at}");
            assert!(said.starts_with("firth: memory-limit at "), "{at}");
            let limit = format!(
                ": it may have {} MiB, the limit that was set with `ulimit -v`; a higher one, \
                 or none, gives it more\n",
                kibibytes / 1024
            );
            assert!(said.ends_with(&limit), "{at}");
        }
    }
}

/// What a program did before it ran out of memory stays: its file is whole, and
/// has no temporary one beside it.
#[test]
fn a_file_written_before_the_memory_limit_is_whole() {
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
