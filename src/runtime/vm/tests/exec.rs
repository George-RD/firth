//! `firth-vm exec` as a process: a program's own bytes, files, arguments and
//! exit status. The expected bytes are written by hand.

#![cfg(feature = "std")]

use std::io::{Read, Write};
use std::path::PathBuf;
use std::process::{Command, Output, Stdio};

#[allow(dead_code)]
#[path = "../examples/production_bench/programs.rs"]
mod programs;

/// `( ρ World -- ρ World )` and `( ρ World -- ρ World Int )`.
const PLAIN: &str = "(forallρ;ρ,v0:World^linear--ρ,v0:World^linear)";
const STATUS: &str = "(forallρ;ρ,v0:World^linear--ρ,v0:World^linear,v1:Int^many)";

/// Copies standard input to standard output, a line at a time.
const CAT: &str = "prim:io.read-line pushq:[ prim:io.write-out word:main ] pushq:[ drop ] if";

/// A directory unique to this process and test, removed on drop.
struct Scratch(PathBuf);

impl Scratch {
    fn new(name: &str) -> Self {
        let directory =
            std::env::temp_dir().join(format!("firth-vm-exec-{}-{name}", std::process::id()));
        std::fs::create_dir_all(&directory).expect("scratch directory");
        Self(directory)
    }

    /// An image file whose words all have the type `word_type`.
    fn image(&self, word_type: &str, words: &[(&str, &str)]) -> String {
        let row = programs::fixture_row(words, &[]);
        let mut words = firth_vm::decode_fixture_line(&row)
            .expect("a well-formed program")
            .image
            .words;
        for word in &mut words {
            word_type.clone_into(&mut word.erased_word_type);
        }
        let bytes = firth_vm::encode_image(&firth_vm::seal_image(1, words));
        self.file("program.image", &bytes)
    }

    fn file(&self, name: &str, bytes: &[u8]) -> String {
        let path = self.0.join(name);
        std::fs::write(&path, bytes).expect("write");
        path.to_str().expect("a UTF-8 path").to_owned()
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn command(args: &[&str]) -> Command {
    let mut command = Command::new(env!("CARGO_BIN_EXE_firth-vm"));
    command
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    command
}

/// Runs `firth-vm` with `args` over this standard input.
fn run(args: &[&str], stdin: &[u8]) -> Output {
    let mut child = command(args).spawn().expect("firth-vm starts");
    let mut input = child.stdin.take().expect("stdin");
    let stdin = stdin.to_vec();
    // On a thread of its own: a program that copies its input fills the
    // output pipe before it has read everything. It need not read it all, so
    // a failed write is no failure of the test.
    let feeder = std::thread::spawn(move || {
        let _ = input.write_all(&stdin);
    });
    let output = child.wait_with_output().expect("firth-vm ends");
    feeder.join().expect("the feeder ends");
    output
}

/// Runs a one-word program of type `word_type`.
fn run_main(name: &str, word_type: &str, main: &str, stdin: &[u8]) -> Output {
    let scratch = Scratch::new(name);
    let image = scratch.image(word_type, &[("main", main)]);
    run(&["exec", &image], stdin)
}

fn assert_ends(output: &Output, status: i32, stdout: &[u8], stderr: &str) {
    assert_eq!(String::from_utf8_lossy(&output.stderr), stderr);
    assert_eq!(output.stdout, stdout);
    assert_eq!(output.status.code(), Some(status));
}

#[test]
fn a_program_copies_its_piped_input_byte_for_byte() {
    for input in [
        &b""[..],
        b"one\ntwo\n",
        b"\n\r\nno newline at the end, and \xff\0",
    ] {
        assert_ends(&run_main("cat", PLAIN, CAT, input), 0, input, "");
    }
    // More than the buffers hold.
    let long = b"0123456789abcdef\n".repeat(20_000);
    let output = run_main("cat-long", PLAIN, CAT, &long);
    assert_eq!(output.status.code(), Some(0));
    assert!(output.stdout == long);
}

#[test]
fn the_status_a_program_returns_is_the_exit_status_from_0_to_63() {
    for status in [0, 1, 63] {
        let output = run_main("status", STATUS, &format!("pushi:{status}"), b"");
        assert_ends(&output, status, b"", "");
    }
    for status in ["64", "256", "-1"] {
        let output = run_main("status-range", STATUS, &format!("pushi:{status}"), b"");
        let message = format!(
            "firth: exit-status-out-of-range: the program returned {status}, \
             and a status is 0 to 63\n"
        );
        assert_ends(&output, 70, b"", &message);
    }
}

#[test]
fn a_program_reads_its_arguments_and_only_its_own() {
    let scratch = Scratch::new("args");
    let image = scratch.image(
        STATUS,
        &[(
            "main",
            "pushi:1 prim:io.arg drop prim:io.write-out prim:io.arg-count",
        )],
    );
    let output = run(&["exec", &image, "--", "--entry", "b c", "--"], b"");
    assert_ends(&output, 3, b"b c", "");
    let output = run(&["exec", &image], b"");
    assert_ends(&output, 0, b"", "");
}

#[cfg(unix)]
#[test]
fn an_argument_is_the_bytes_the_system_passed() {
    use std::os::unix::ffi::OsStrExt;
    let scratch = Scratch::new("arg-bytes");
    let image = scratch.image(
        PLAIN,
        &[("main", "pushi:0 prim:io.arg drop prim:io.write-err")],
    );
    let output = command(&["exec", &image, "--"])
        .arg(std::ffi::OsStr::from_bytes(b"\xff"))
        .output()
        .expect("firth-vm runs");
    assert_eq!(output.stderr, b"\xff");
    assert_eq!(output.status.code(), Some(0));
}

#[test]
fn a_program_reads_and_writes_files() {
    let scratch = Scratch::new("files");
    // `main from to`: copies a file, and returns 1 when it cannot be read.
    // The contents are held by `dip` while the World is used below them.
    let image = scratch.image(
        STATUS,
        &[(
            "main",
            "pushi:0 prim:io.arg drop prim:io.read-file \
             pushq:[ pushq:[ pushi:1 prim:io.arg drop ] dip prim:io.write-file drop pushi:0 ] \
             pushq:[ drop pushi:1 ] if",
        )],
    );
    let from = scratch.file("from", b"x\xff\n");
    let to = scratch.file("to", b"longer than that");
    assert_ends(&run(&["exec", &image, "--", &from, &to], b""), 0, b"", "");
    assert_eq!(std::fs::read(&to).expect("the copy"), b"x\xff\n");
    let absent = scratch.0.join("absent");
    let absent = absent.to_str().expect("a UTF-8 path");
    assert_ends(&run(&["exec", &image, "--", absent, &to], b""), 1, b"", "");
    assert_eq!(std::fs::read(&to).expect("the copy"), b"x\xff\n");
}

#[test]
fn a_trap_is_reported_after_the_programs_own_bytes() {
    let output = run_main(
        "trap",
        PLAIN,
        "pushv:primitive:4:6869 prim:io.write-out pushi:1 pushi:0 prim:int.div drop",
        b"",
    );
    assert_ends(&output, 70, b"hi", "firth: primitive-fault at main@4\n");
}

#[test]
fn a_run_stopped_by_its_limit_is_reported_as_one() {
    let scratch = Scratch::new("fuel");
    let image = scratch.image(PLAIN, &[("main", "word:main")]);
    let output = run(&["exec", &image, "--fuel", "100"], b"");
    assert_eq!(output.status.code(), Some(70));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    assert!(
        message.starts_with("firth: ") && message.contains("limit"),
        "{message}"
    );
}

#[test]
fn what_is_no_program_is_refused_before_it_runs() {
    let scratch = Scratch::new("refused");
    let image = scratch.image(PLAIN, &[("main", ""), ("other", "")]);
    assert_ends(&run(&["exec", &image, "--entry", "other"], b""), 0, b"", "");
    for args in [
        &["exec"][..],
        &["exec", "--", "x"],
        &["exec", &image, "--entry"],
        &["exec", &image, "--fuel", "many"],
        &["exec", &image, "--colour", "no"],
        &["exec", &image, "--entry", "absent"],
        &["exec", "/nonexistent/firth-vm.image"],
    ] {
        let output = run(args, b"");
        assert_eq!(output.status.code(), Some(64), "{args:?}");
        assert!(output.stdout.is_empty(), "{args:?}");
        assert!(!output.stderr.is_empty(), "{args:?}");
    }
    let output = run_main("not-a-program", "(--v0:Int^many)", "pushi:1", b"");
    assert_eq!(output.status.code(), Some(64));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    assert!(message.contains("main is not a program"), "{message}");

    let garbage = scratch.file("garbage", b"not an image");
    let output = run(&["exec", &garbage], b"");
    assert_eq!(output.status.code(), Some(65));
}

/// The VM does not check a word's code against its type, so an image no
/// compiler made can leave another stack than its entry's type states.
#[test]
fn an_image_that_breaks_its_own_type_is_a_tool_failure() {
    let output = run_main("unsound", PLAIN, "pushi:1", b"");
    assert_eq!(output.status.code(), Some(69));
    assert!(output.stdout.is_empty());
    assert!(!output.stderr.is_empty());
}

/// `yes | head -1`: the reader goes away, and the program ends quietly.
#[test]
fn a_closed_standard_output_ends_the_program_quietly() {
    let scratch = Scratch::new("closed");
    let image = scratch.image(
        PLAIN,
        &[("main", "pushv:primitive:4:790a prim:io.write-out word:main")],
    );
    let mut child = command(&["exec", &image]).spawn().expect("firth-vm starts");
    let mut first = [0; 2];
    let mut stdout = child.stdout.take().expect("stdout");
    stdout.read_exact(&mut first).expect("a line");
    drop(stdout);
    assert_eq!(&first, b"y\n");
    let output = child.wait_with_output().expect("firth-vm ends");
    assert_ends(&output, 141, b"", "");

    // A program that ends before its buffer is full finds out at the end.
    let image = scratch.image(
        PLAIN,
        &[("main", "pushv:primitive:4:790a prim:io.write-out")],
    );
    let smoke = scratch.file("smoke.image", &firth_vm::smoke_image());
    for args in [&["exec", &image][..], &["run", &smoke], &["--smoke"]] {
        let (reader, writer) = std::io::pipe().expect("a pipe");
        drop(reader);
        let child = command(args)
            .stdout(writer)
            .spawn()
            .expect("firth-vm starts");
        let output = child.wait_with_output().expect("firth-vm ends");
        assert_eq!(String::from_utf8_lossy(&output.stderr), "", "{args:?}");
        assert_eq!(output.status.code(), Some(141), "{args:?}");
    }
}

#[cfg(target_os = "linux")]
#[test]
fn output_that_cannot_be_written_is_a_host_error() {
    let scratch = Scratch::new("full");
    let image = scratch.image(
        STATUS,
        &[("main", "pushv:primitive:4:790a prim:io.write-out pushi:5")],
    );
    let full = std::fs::OpenOptions::new()
        .write(true)
        .open("/dev/full")
        .expect("/dev/full");
    let child = command(&["exec", &image])
        .stdout(full)
        .spawn()
        .expect("firth-vm starts");
    let output = child.wait_with_output().expect("firth-vm ends");
    assert_eq!(output.status.code(), Some(74));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    assert!(
        message.starts_with("firth: host-error on standard output: "),
        "{message}"
    );
}

/// The prompt has no newline and its reader answers only once it has seen
/// it, so a host that kept it back would leave both sides waiting.
#[test]
fn a_prompt_is_seen_before_the_program_waits_for_the_answer() {
    let scratch = Scratch::new("prompt");
    let image = scratch.image(
        PLAIN,
        &[(
            "main",
            "pushv:primitive:4:3f20 prim:io.write-out prim:io.read-line drop prim:io.write-out",
        )],
    );
    let mut child = command(&["exec", &image]).spawn().expect("firth-vm starts");
    let mut stdout = child.stdout.take().expect("stdout");
    let (seen, prompt) = std::sync::mpsc::channel();
    let reader = std::thread::spawn(move || {
        let mut first = [0; 2];
        stdout.read_exact(&mut first).expect("a prompt");
        seen.send(first).expect("the test waits");
        let mut rest = Vec::new();
        stdout.read_to_end(&mut rest).expect("the answer");
        rest
    });
    let prompt = prompt.recv_timeout(std::time::Duration::from_secs(20));
    let mut stdin = child.stdin.take().expect("stdin");
    stdin.write_all(b"me\n").expect("the program reads");
    drop(stdin);
    assert_eq!(prompt, Ok(*b"? "));
    assert_eq!(reader.join().expect("reader"), b"me\n");
    assert_eq!(child.wait().expect("firth-vm ends").code(), Some(0));
}
