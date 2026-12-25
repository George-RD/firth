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
fn arguments_come_from_a_file_byte_for_byte() {
    let scratch = Scratch::new("args-file");
    // Writes argument 1, and returns how many there are.
    let image = scratch.image(
        STATUS,
        &[(
            "main",
            "pushi:1 prim:io.arg drop prim:io.write-out prim:io.arg-count",
        )],
    );
    for (held, second, count) in [
        (&b""[..], &b""[..], 0),
        (b"\0", b"", 1),
        (b"a\0\xff\n\xc3\0--\0", b"\xff\n\xc3", 3),
        (b"\0\0\0", b"", 3),
    ] {
        let file = scratch.file("args", held);
        let output = run(&["exec", &image, "--args-file", &file], b"");
        assert_eq!(output.stdout, second, "{held:?}");
        assert_eq!(output.status.code(), Some(count), "{held:?}");
    }

    // A file cut short, one that is not there, and two sources of arguments.
    let cut = scratch.file("args", b"a\0b");
    let output = run(&["exec", &image, "--args-file", &cut], b"");
    let message = format!("firth: {cut} does not end its last argument with a zero byte\n");
    assert_ends(&output, 64, b"", &message);
    // The largest file, one argument long, and one byte more.
    let mut most = vec![b'x'; 16 * 1024 * 1024 - 1];
    most.push(0);
    let large = scratch.file("args", &most);
    let output = run(&["exec", &image, "--args-file", &large], b"");
    assert_ends(&output, 1, b"", "");
    most.push(0);
    let large = scratch.file("args", &most);
    let refusal =
        |path: &str| format!("firth: {path} holds more than 16777216 bytes of arguments\n");
    let output = run(&["exec", &image, "--args-file", &large], b"");
    assert_ends(&output, 64, b"", &refusal(&large));
    // One that never ends is not read for ever.
    #[cfg(unix)]
    {
        let output = run(&["exec", &image, "--args-file", "/dev/zero"], b"");
        assert_ends(&output, 64, b"", &refusal("/dev/zero"));
    }
    let whole = scratch.file("args", b"a\0");
    for args in [
        &["exec", &image, "--args-file", "/no/such/file"][..],
        &["exec", &image, "--args-file"],
        &["exec", &image, "--args-file", &whole, "--", "a"],
        &["exec", &image, "--args-file", &whole, "--args-file", &whole],
    ] {
        let output = run(args, b"");
        assert_eq!(output.status.code(), Some(64), "{args:?}");
        assert_eq!(output.stdout, b"", "{args:?}");
    }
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
        "pushv:text:6869 prim:io.write-out pushi:1 pushi:0 prim:int.div drop",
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
    ] {
        let output = run(args, b"");
        assert_eq!(output.status.code(), Some(64), "{args:?}");
        assert!(output.stdout.is_empty(), "{args:?}");
        assert!(!output.stderr.is_empty(), "{args:?}");
    }
    // No fault of the command line: the file may have gone since it was named.
    let output = run(&["exec", "/nonexistent/firth-vm.image"], b"");
    assert_eq!(output.status.code(), Some(69));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    assert!(
        message.starts_with("firth: cannot read the image /nonexistent/firth-vm.image: "),
        "{message}"
    );
    let output = run_main("not-a-program", "(--v0:Int^many)", "pushi:1", b"");
    assert_eq!(output.status.code(), Some(64));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    assert!(message.contains("main is not a program"), "{message}");

    let garbage = scratch.file("garbage", b"not an image");
    let output = run(&["exec", &garbage], b"");
    assert_eq!(output.status.code(), Some(65));
}

/// A program file: two lines of text and an image. The lines name the form's
/// version and the entry.
#[test]
fn a_program_file_starts_at_the_entry_it_names() {
    let scratch = Scratch::new("program-file");
    let say = |text: &str| format!("pushv:text:{text} prim:io.write-out");
    let image = scratch.image(PLAIN, &[("main", &say("6d")), ("other", &say("6f"))]);
    let image = std::fs::read(image).expect("the image");
    let file = |header: &[u8], image: &[u8]| {
        let bytes = [header, image].concat();
        scratch.file("built.image", &bytes)
    };
    let built = file(b"firth program 1\nother\n", &image);
    assert_ends(&run(&["exec", &built], b""), 0, b"o", "");
    let chosen = run(&["exec", &built, "--entry", "main"], b"");
    assert_ends(&chosen, 0, b"m", "");

    // The first three numbers of an image are its format version, its own
    // version and that of the primitives, each one byte today.
    let versions = [
        u8::try_from(firth_vm::FORMAT_VERSION).expect("one byte"),
        1,
        u8::try_from(firth_vm::GAMMA_VERSION).expect("one byte"),
    ];
    assert_eq!(image[..3], versions);
    let other = |at: usize| {
        let mut image = image.clone();
        image[at] += 1;
        image
    };
    let good: &[u8] = b"firth program 1\nmain\n";
    let mut damaged = image.clone();
    *damaged.last_mut().expect("not empty") ^= 1;
    for (header, image, status, why) in [
        (
            &b"firth program 2\nmain\n"[..],
            &image[..],
            65,
            "a program file of version 2,",
        ),
        (b"firth program 1", b"", 65, "is damaged"),
        (b"firth program 1\nmain", b"", 65, "is damaged"),
        (b"firth program 1\n\xff\n", &image, 65, "is damaged"),
        (
            good,
            &other(0),
            65,
            "of the image format, and this VM runs version",
        ),
        (
            good,
            &other(2),
            65,
            "of the primitives, and this VM runs version",
        ),
        // A file without a header says so too.
        (
            b"",
            &other(2),
            65,
            "of the primitives, and this VM runs version",
        ),
        (good, &damaged, 65, "InvalidDigest"),
        (
            good,
            &image[..image.len() - 1],
            65,
            "is not an image this VM runs",
        ),
        (good, &[&image[..], b"x"].concat(), 65, "TrailingBytes"),
        (
            good,
            &[&image[..], &vec![0; 3 << 19][..]].concat(),
            65,
            "InputTooLarge",
        ),
        (good, b"", 65, "is not an image this VM runs"),
        (
            b"firth program 1\nabsent\n",
            &image,
            64,
            "has no word absent",
        ),
    ] {
        let output = run(&["exec", &file(header, image)], b"");
        let message = String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(status), "{why}: {message}");
        assert!(output.stdout.is_empty(), "{why}");
        assert!(
            message.contains(why) && message.contains("built.image"),
            "{why}: {message}"
        );
    }

    // The most a file may hold, with an entry nobody asks for: one byte more
    // is refused, not left unread.
    let limit = 2 * firth_vm::MAX_INPUT_BYTES + 64;
    let start = b"firth program 1\n";
    let mut header = start.to_vec();
    header.resize(limit - image.len() - 1, b'x');
    header.push(b'\n');
    let largest = file(&header, &image);
    let exec = |path: &str| run(&["exec", path, "--entry", "main"], b"");
    assert_ends(&exec(&largest), 0, b"m", "");
    let output = exec(&file(&header, &[&image[..], b"x"].concat()));
    let message = String::from_utf8_lossy(&output.stderr);
    assert_eq!(output.status.code(), Some(65), "{message}");
    assert!(output.stdout.is_empty());
    assert!(message.contains("is too large for an image"), "{message}");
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
        &[("main", "pushv:text:790a prim:io.write-out word:main")],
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
    let image = scratch.image(PLAIN, &[("main", "pushv:text:790a prim:io.write-out")]);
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
        &[("main", "pushv:text:790a prim:io.write-out pushi:5")],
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

/// Text as a `pushv` operand.
fn push(text: &str) -> String {
    let hex: String = text.bytes().map(|byte| format!("{byte:02x}")).collect();
    format!("pushv:text:{hex}")
}

#[cfg(target_os = "linux")]
#[test]
fn a_trap_and_a_lost_output_are_both_reported() {
    let scratch = Scratch::new("trap-full");
    let main = format!(
        "{} prim:io.write-out pushi:1 pushi:0 prim:int.div drop",
        push("x")
    );
    let image = scratch.image(PLAIN, &[("main", &main)]);
    let full = std::fs::OpenOptions::new()
        .write(true)
        .open("/dev/full")
        .expect("/dev/full");
    let output = command(&["exec", &image])
        .stdout(full)
        .spawn()
        .and_then(std::process::Child::wait_with_output)
        .expect("firth-vm runs");
    assert_eq!(output.status.code(), Some(74));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    let lines: Vec<_> = message.lines().collect();
    assert_eq!(lines.len(), 2, "{message}");
    assert_eq!(lines[0], "firth: primitive-fault at main@4");
    assert!(
        lines[1].starts_with("firth: host-error on standard output: "),
        "{message}"
    );
}

/// The write to standard error fails because the flush of standard output
/// before it does, and the end of the run fails at that output again.
#[cfg(target_os = "linux")]
#[test]
fn a_host_error_and_a_lost_output_are_both_reported() {
    let scratch = Scratch::new("error-full");
    let main = format!(
        "{} prim:io.write-out {} prim:io.write-err",
        push("x"),
        push("y")
    );
    let image = scratch.image(PLAIN, &[("main", &main)]);
    let full = std::fs::OpenOptions::new()
        .write(true)
        .open("/dev/full")
        .expect("/dev/full");
    let output = command(&["exec", &image]).stdout(full).output_with_stdout();
    assert_eq!(output.status.code(), Some(74));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    let lines: Vec<_> = message.lines().collect();
    assert_eq!(lines.len(), 2, "{message}");
    assert!(
        lines[0].starts_with("firth: host-error/io at main@3: "),
        "{message}"
    );
    assert!(
        lines[1].starts_with("firth: host-error on standard output: "),
        "{message}"
    );
}

#[test]
fn a_message_is_one_line_whatever_the_names_in_it() {
    let output = run(&["exec", "/nonexistent/a\nb\u{2028}c"], b"");
    assert_eq!(output.status.code(), Some(69));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    assert_eq!(message.lines().count(), 1, "{message}");
    assert!(
        message.contains("/nonexistent/a\\nb\\u{2028}c"),
        "{message}"
    );
}

/// A descriptor open the wrong way round loses every byte. The standard
/// library's own handles call that success.
#[cfg(unix)]
#[test]
fn a_standard_stream_open_in_the_wrong_mode_is_a_host_error() {
    let scratch = Scratch::new("mode");
    let file = scratch.file("file", b"kept");
    let read_only = || std::fs::File::open(&file).expect("the file");
    let write_only = || {
        std::fs::OpenOptions::new()
            .write(true)
            .open(&file)
            .expect("the file")
    };
    let out = scratch.image(
        PLAIN,
        &[("main", &format!("{} prim:io.write-out", push("x")))],
    );
    let output = command(&["exec", &out])
        .stdout(read_only())
        .output_with_stdout();
    assert_eq!(output.status.code(), Some(74));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    assert!(
        message.starts_with("firth: host-error on standard output: "),
        "{message}"
    );

    let err = scratch.image(
        PLAIN,
        &[("main", &format!("{} prim:io.write-err", push("x")))],
    );
    let output = command(&["exec", &err])
        .stderr(read_only())
        .output_with_stdout();
    assert_eq!(output.status.code(), Some(74));

    let cat = scratch.image(PLAIN, &[("main", CAT)]);
    let output = command(&["exec", &cat])
        .stdin(write_only())
        .output_with_stdout();
    assert_eq!(output.status.code(), Some(74));
    let message = String::from_utf8(output.stderr).expect("UTF-8");
    assert!(
        message.starts_with("firth: host-error/io at main@0: "),
        "{message}"
    );
    assert_eq!(std::fs::read(&file).expect("the file"), b"kept");
}

/// `Command::output` would put pipes in place of the streams a test chose.
trait OutputWithStdout {
    fn output_with_stdout(&mut self) -> Output;
}

impl OutputWithStdout for Command {
    fn output_with_stdout(&mut self) -> Output {
        self.spawn()
            .and_then(std::process::Child::wait_with_output)
            .expect("firth-vm runs")
    }
}

/// The exception `target-spec.md` states: Rust's runtime opens the null
/// device in the place of a descriptor closed before the start, and the
/// program cannot tell that from a caller who chose the null device.
#[cfg(unix)]
#[test]
fn a_stream_closed_before_the_start_is_the_null_device() {
    let scratch = Scratch::new("closed-before");
    let image = scratch.image(
        PLAIN,
        &[(
            "main",
            "prim:io.read-all prim:io.write-out pushv:text:78 prim:io.write-err",
        )],
    );
    let output = Command::new("sh")
        .args(["-c", "\"$0\" exec \"$1\" <&- >&- 2>&-; echo $?"])
        .args([env!("CARGO_BIN_EXE_firth-vm"), &image])
        .output()
        .expect("sh runs");
    assert_eq!(output.stdout, b"0\n");
}

/// A program that writes the file its own standard output or standard error
/// goes to writes to the stream: nothing written before or after is lost, and
/// neither is what the file held.
#[cfg(unix)]
#[test]
fn writing_the_file_a_stream_goes_to_writes_to_the_stream() {
    let scratch = Scratch::new("own-output");
    for (name, primitive) in [("out", "io.write-out"), ("err", "io.write-err")] {
        let main = format!(
            "{a} prim:{primitive} pushi:0 prim:io.arg drop {b} prim:io.write-file \
             pushq:[ {c} prim:{primitive} pushi:1 ] pushq:[ pushi:0 ] if",
            a = push("A\n"),
            b = push("B\n"),
            c = push("C\n"),
        );
        let image = scratch.image(STATUS, &[("main", &main)]);
        let log = scratch.file(name, b"prior\n");
        let device = format!("/dev/std{name}");
        let link = format!("{log}-link");
        std::os::unix::fs::symlink(&device, &link).expect("a link");
        // The file under its own name, as the system names the stream, and
        // through a link to that.
        for (path, expected) in [
            (&log, "prior\nA\nB\nC\n"),
            (&device, "prior\nA\nB\nC\nA\nB\nC\n"),
            (&link, "prior\nA\nB\nC\nA\nB\nC\nA\nB\nC\n"),
        ] {
            let stream = std::fs::OpenOptions::new()
                .append(true)
                .open(&log)
                .expect("the file");
            let mut command = command(&["exec", &image, "--", path]);
            if name == "out" {
                command.stdout(stream);
            } else {
                command.stderr(stream);
            }
            let output = command.output_with_stdout();
            assert_eq!(output.status.code(), Some(1), "{path}");
            assert_eq!(std::fs::read_to_string(&log).expect("the file"), expected);
        }
    }
    // Through a pipe the bytes keep their order too.
    let main = format!(
        "{} prim:io.write-out {} {} prim:io.write-file drop {} prim:io.write-out",
        push("A"),
        push("/dev/stdout"),
        push("B"),
        push("C")
    );
    assert_ends(&run_main("own-pipe", PLAIN, &main, b""), 0, b"ABC", "");
}

/// Opening a named pipe waits for its other end, and whoever holds that may
/// be waiting for what the program has written.
#[cfg(unix)]
#[test]
fn a_prompt_is_seen_before_the_program_waits_for_a_named_pipe() {
    let scratch = Scratch::new("pipes");
    let pipe = scratch.0.join("pipe");
    let made = Command::new("mkfifo").arg(&pipe).status();
    assert!(made.expect("mkfifo starts").success());
    let prompt = push("? ");
    let reads = format!(
        "{prompt} prim:io.write-out pushi:0 prim:io.arg drop prim:io.read-file drop prim:io.write-out"
    );
    let writes = format!(
        "{prompt} prim:io.write-out pushi:0 prim:io.arg drop {} prim:io.write-file drop",
        push("me\n")
    );
    for (main, answers) in [(reads, true), (writes, false)] {
        let image = scratch.image(PLAIN, &[("main", &main)]);
        let mut child = command(&["exec", &image, "--", pipe.to_str().expect("a UTF-8 path")])
            .spawn()
            .expect("firth-vm starts");
        let mut stdout = child.stdout.take().expect("stdout");
        let (seen, prompt) = std::sync::mpsc::channel();
        let reader = std::thread::spawn(move || {
            let mut first = [0; 2];
            stdout.read_exact(&mut first).expect("a prompt");
            seen.send(first).expect("the test waits");
            let mut rest = Vec::new();
            stdout.read_to_end(&mut rest).expect("the rest");
            rest
        });
        let prompt = prompt.recv_timeout(std::time::Duration::from_secs(20));
        // The other end of the pipe, in any case, so that both processes end.
        if answers {
            std::fs::write(&pipe, b"me\n").expect("the pipe");
        } else {
            assert_eq!(std::fs::read(&pipe).expect("the pipe"), b"me\n");
        }
        assert_eq!(child.wait().expect("firth-vm ends").code(), Some(0));
        let rest = reader.join().expect("reader");
        assert_eq!(rest, if answers { &b"me\n"[..] } else { b"" });
        assert_eq!(prompt, Ok(*b"? "), "reads: {answers}");
    }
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
            "pushv:text:3f20 prim:io.write-out prim:io.read-line drop prim:io.write-out",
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
