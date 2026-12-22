//! `firth-vm exec`: runs a program, a word that takes the `World` and gives
//! it back, on the production executor over the process's own streams, files
//! and arguments.

use std::ffi::OsString;
use std::fs::File;
use std::io::{Read, Write};

use firth_vm::{
    Host, HostError, ProductionLimits, ProductionReport, ProductionStatus, ProgramType, RealHost,
    Value, VmError, decode, default_registry, execute_production_program, program_type,
};

use crate::{EXIT_OUTPUT_CLOSED, EXIT_TOOL_FAILURE, read_bounded};

const USAGE: &str = "usage: firth-vm exec <image-path> [--entry <word>] [--fuel <n>] \
     [--args-file <path> | -- <arg>...]";

// The statuses it shares with the `firth` command; 0 to 63 are the program's.
const EXIT_USAGE: u8 = 64;
const EXIT_REFUSED: u8 = 65;
const EXIT_TRAPPED: u8 = 70;
const EXIT_HOST_ERROR: u8 = 74;

/// The largest status a program can return; the ones above are this command's
/// own.
const MAX_PROGRAM_STATUS: i64 = 63;

struct Request {
    image: OsString,
    entry: String,
    limits: ProductionLimits,
    args: Args,
}

/// The most a file of arguments may hold. Linux passes a process at most 6 MiB
/// of them, whatever its limits, so no command line there is too long for this.
const MAX_ARGS_BYTES: u64 = 16 * 1024 * 1024;

/// The program's arguments, or the file that holds them.
enum Args {
    Given(Vec<Vec<u8>>),
    File(OsString),
}

/// The arguments a file holds: each one's bytes and then a zero byte, the form
/// of `/proc/<pid>/cmdline`. `None` when the last has no zero byte after it.
fn split_args(bytes: &[u8]) -> Option<Vec<Vec<u8>>> {
    let Some((last, rest)) = bytes.split_last() else {
        return Some(Vec::new());
    };
    (*last == 0).then(|| rest.split(|byte| *byte == 0).map(<[u8]>::to_vec).collect())
}

/// The arguments in the file at `path`, or what is wrong with it.
fn read_args(path: &OsString) -> Result<Vec<Vec<u8>>, String> {
    let shown = path.to_string_lossy();
    let mut bytes = Vec::new();
    File::open(path)
        .and_then(|file| file.take(MAX_ARGS_BYTES + 1).read_to_end(&mut bytes))
        .map_err(|error| format!("cannot read the arguments {shown}: {error}"))?;
    if bytes.len() as u64 > MAX_ARGS_BYTES {
        return Err(format!(
            "{shown} holds more than {MAX_ARGS_BYTES} bytes of arguments"
        ));
    }
    split_args(&bytes)
        .ok_or_else(|| format!("{shown} does not end its last argument with a zero byte"))
}

/// Says why the run ended, on one line whatever the names in `message` hold.
/// Standard error may be closed, and then there is nobody to tell.
fn say(message: &str) {
    let mut line = String::from("firth: ");
    for character in message.chars() {
        if character.is_control() || matches!(character, '\u{2028}' | '\u{2029}') {
            line.extend(character.escape_default());
        } else {
            line.push(character);
        }
    }
    let _ = writeln!(std::io::stderr().lock(), "{line}");
}

/// The system's account of the last thing the host failed at.
fn reason<I: std::io::Read, O: Write, E: Write>(host: &RealHost<I, O, E>) -> String {
    host.failure()
        .map_or_else(|| String::from("the host failed"), ToString::to_string)
}

pub fn exec(args: &[OsString]) -> u8 {
    let Some(request) = parse(args) else {
        let _ = writeln!(std::io::stderr().lock(), "{USAGE}");
        return EXIT_USAGE;
    };
    let args = match request.args {
        Args::Given(args) => args,
        Args::File(path) => match read_args(&path) {
            Ok(args) => args,
            Err(message) => {
                say(&message);
                return EXIT_USAGE;
            }
        },
    };
    let shown = request.image.to_string_lossy();
    let bytes = match File::open(&request.image).and_then(read_bounded) {
        Ok(bytes) => bytes,
        Err(error) => {
            say(&format!("cannot read the image {shown}: {error}"));
            return EXIT_USAGE;
        }
    };
    let image = match decode(&bytes) {
        Ok(image) => image,
        Err(error) => {
            say(&format!("{shown} is not an image this VM runs: {error:?}"));
            return EXIT_REFUSED;
        }
    };
    let entry = &request.entry;
    let Some(word) = image.words.iter().find(|word| word.name == *entry) else {
        say(&format!("{shown} has no word {entry}"));
        return EXIT_USAGE;
    };
    let Some(program) = program_type(&word.erased_word_type) else {
        say(&format!(
            "{entry} is not a program: it must take a World and give it back, alone or below \
             an Int, but its type is {}",
            word.erased_word_type
        ));
        return EXIT_USAGE;
    };
    let mut host = match RealHost::stdio(args) {
        Ok(host) => host,
        Err(error) => {
            say(&format!("host-error on the standard streams: {error}"));
            return EXIT_HOST_ERROR;
        }
    };
    let report = execute_production_program(
        &image,
        entry,
        &default_registry(),
        request.limits,
        &mut host,
    );
    let (status, mut message) = outcome(&report, program);
    if status == EXIT_HOST_ERROR
        && let Some(message) = &mut message
    {
        message.push_str(": ");
        message.push_str(&reason(&host));
    }
    // The program's bytes go out before anything is said about how it ended,
    // and losing them outranks how it ended.
    let finished = host.finish();
    if let Err(error) = finished
        && status != EXIT_OUTPUT_CLOSED
    {
        if error == HostError::OutputClosed {
            return EXIT_OUTPUT_CLOSED;
        }
        if let Some(message) = message {
            say(&message);
        }
        say(&format!("host-error on standard output: {}", reason(&host)));
        return EXIT_HOST_ERROR;
    }
    if let Some(message) = message {
        say(&message);
    }
    status
}

/// The exit status of a run, and what to say about it on standard error.
fn outcome(report: &ProductionReport, program: ProgramType) -> (u8, Option<String>) {
    match &report.status {
        ProductionStatus::Complete => match (program, report.stack.as_slice()) {
            (ProgramType::Plain, [Value::World]) => (0, None),
            (ProgramType::WithStatus, [Value::World, Value::Int(status)]) => {
                match u8::try_from(*status) {
                    Ok(code) if *status <= MAX_PROGRAM_STATUS => (code, None),
                    _ => (
                        EXIT_TRAPPED,
                        Some(format!(
                            "exit-status-out-of-range: the program returned {status}, and a status \
                         is 0 to {MAX_PROGRAM_STATUS}"
                        )),
                    ),
                }
            }
            // The entry's type rules this out for an image the compiler
            // made; the VM does not check a type against its code.
            _ => (
                EXIT_TOOL_FAILURE,
                Some(String::from(
                    "the image is not sound: its entry did not leave the stack its type states",
                )),
            ),
        },
        ProductionStatus::Limit(limit) => (EXIT_TRAPPED, Some(String::from(limit.canonical()))),
        ProductionStatus::Trap { error, location } => {
            let status = match error {
                VmError::HostError(HostError::OutputClosed) => return (EXIT_OUTPUT_CLOSED, None),
                VmError::HostError(_) => EXIT_HOST_ERROR,
                _ => EXIT_TRAPPED,
            };
            let mut message = String::from(error.stable_code());
            if !error.stable_subcode().is_empty() {
                message.push('/');
                message.push_str(error.stable_subcode());
            }
            if let Some(location) = location {
                message.push_str(&format!(" at {}@{}", location.word, location.pc));
            }
            (status, Some(message))
        }
    }
}

fn parse(args: &[OsString]) -> Option<Request> {
    let split = args.iter().position(|argument| argument == "--");
    let (own, program) = match split {
        Some(at) => (&args[..at], &args[at + 1..]),
        None => (args, &[][..]),
    };
    let (image, options) = own.split_first()?;
    if image.to_string_lossy().starts_with("--") {
        return None;
    }
    let mut entry = None;
    let mut fuel = None;
    let mut file = None;
    let mut options = options.iter();
    while let Some(option) = options.next() {
        let value = options.next()?;
        if option == "--args-file" && file.is_none() && split.is_none() {
            file = Some(value.clone());
            continue;
        }
        let value = value.to_str()?;
        match option.to_str()? {
            "--entry" if entry.is_none() => entry = Some(String::from(value)),
            "--fuel" if fuel.is_none() => fuel = Some(value.parse().ok()?),
            _ => return None,
        }
    }
    Some(Request {
        image: image.clone(),
        entry: entry.unwrap_or_else(|| String::from("main")),
        limits: ProductionLimits {
            max_steps: fuel,
            ..ProductionLimits::default()
        },
        args: match file {
            Some(path) => Args::File(path),
            None => Args::Given(program.iter().map(argument_bytes).collect::<Option<_>>()?),
        },
    })
}

/// An argument's own bytes; off Unix, its UTF-8 text, or `None` for one that
/// has none.
#[cfg(unix)]
#[allow(clippy::unnecessary_wraps)]
fn argument_bytes(argument: &OsString) -> Option<Vec<u8>> {
    use std::os::unix::ffi::OsStrExt;
    Some(argument.as_bytes().to_vec())
}

#[cfg(not(unix))]
fn argument_bytes(argument: &OsString) -> Option<Vec<u8>> {
    argument.to_str().map(|text| text.as_bytes().to_vec())
}
