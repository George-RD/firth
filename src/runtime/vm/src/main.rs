#[cfg(feature = "std")]
mod exec;
#[cfg(feature = "std")]
mod memory_limit;
#[cfg(all(feature = "std", unix))]
mod replacement;

use std::env;
use std::ffi::{OsStr, OsString};
use std::fs::File;
use std::io::{Read, Write};
use std::process::ExitCode;

use firth_vm::{
    AdapterLimits, ConformanceStatus, DEFAULT_FUEL, MAX_FUEL, MAX_INPUT_BYTES, Value, decode,
    default_registry, execute, observe_image_bytes, render_adapter_error,
    render_conformance_admission, render_conformance_cost, render_conformance_trap,
    render_conformance_world, smoke_image, vm_run_bytes_within,
};

const USAGE: &str = "usage: firth-vm --smoke | firth-vm run <image-path> [--fuel <n>] | \
     firth-vm vm-run [--max-request <bytes>] [--max-response <bytes>] [--memory <MiB>] | \
     firth-vm exec <image-path> [--entry <word>] [--fuel <n>] \
     [--memory <MiB>] [--args-file <path> | -- <arg>...] | \
     firth-vm free-memory | firth-vm write-replacement <new-path> <old-path>";

/// Counts what is allocated, which the footprint of macOS misses in part.
#[cfg(all(feature = "std", target_os = "macos"))]
#[global_allocator]
static ALLOCATOR: firth_vm_macos_memory::Counting = firth_vm_macos_memory::Counting;

// The statuses every command shares (`target-spec.md`, "Running a program");
// `exec` has more, and the others use 1 for a failure and 2 for usage.
const EXIT_TOOL_FAILURE: u8 = 69;
const EXIT_OUTPUT_CLOSED: u8 = 141;

/// Reads at most one byte past `limit`, so an oversize or unbounded
/// source is classified by the decoder as `InputTooLarge` instead of being
/// buffered in full first.
fn read_bounded(source: impl Read, limit: usize) -> std::io::Result<Vec<u8>> {
    let mut bytes = Vec::new();
    source
        .take((limit as u64).saturating_add(1))
        .read_to_end(&mut bytes)?;
    Ok(bytes)
}

fn main() -> ExitCode {
    #[cfg(feature = "std")]
    firth_vm::keep_freed_memory();
    let args: Vec<OsString> = env::args_os().skip(1).collect();
    // A panic is a defect of the VM, not an outcome of the program; the
    // default hook has said on standard error what it was.
    ExitCode::from(std::panic::catch_unwind(|| run(&args)).unwrap_or(EXIT_TOOL_FAILURE))
}

fn run(args: &[OsString]) -> u8 {
    let Some((command, rest)) = args.split_first() else {
        return usage();
    };
    match command.to_str() {
        Some("--smoke") if rest.is_empty() => smoke(),
        Some("run") => run_image(rest),
        Some("vm-run") => vm_run_adapter(rest),
        #[cfg(feature = "std")]
        Some("exec") => exec::exec(rest),
        #[cfg(feature = "std")]
        Some("free-memory") if rest.is_empty() => free_memory(),
        #[cfg(all(feature = "std", unix))]
        Some("write-replacement") => replacement::write_replacement(rest),
        _ => usage(),
    }
}

/// Writes `text` to standard output and returns `status`, or the status that
/// says the text was lost. (`println!` would panic.)
fn answer(text: &str, status: u8) -> u8 {
    match write_output(text.as_bytes()) {
        Ok(()) => status,
        Err(error) if error.kind() == std::io::ErrorKind::BrokenPipe => EXIT_OUTPUT_CLOSED,
        Err(_) => EXIT_TOOL_FAILURE,
    }
}

/// `std::io::stdout` would report bytes as written that a descriptor open
/// only for reading refused, so on Unix the descriptor itself is written.
fn write_output(bytes: &[u8]) -> std::io::Result<()> {
    #[cfg(unix)]
    let mut output = {
        use std::os::fd::AsFd;
        File::from(std::io::stdout().as_fd().try_clone_to_owned()?)
    };
    #[cfg(not(unix))]
    let mut output = std::io::stdout().lock();
    output.write_all(bytes).and_then(|()| output.flush())
}

/// Writes one line to standard error and returns `status`. When standard
/// error is closed there is nobody to tell.
fn complain(line: &str, status: u8) -> u8 {
    let _ = writeln!(std::io::stderr().lock(), "{line}");
    status
}

fn usage() -> u8 {
    complain(USAGE, 2)
}

fn smoke() -> u8 {
    match decode(&smoke_image()).and_then(|image| execute(&image)) {
        Ok(stack) if stack == [Value::Int(42)] => answer("42\n", 0),
        Ok(_) => complain("smoke result has an unexpected stack", 1),
        Err(error) => complain(&format!("smoke failed: {error:?}"), 1),
    }
}

/// Prints the memory that is free, in bytes, for a caller that the system does
/// not tell: `firth` on macOS.
#[cfg(feature = "std")]
fn free_memory() -> u8 {
    match memory_limit::free() {
        Some(bytes) => answer(&format!("{bytes}\n"), 0),
        None => complain(
            "this system does not say how much memory is free",
            EXIT_TOOL_FAILURE,
        ),
    }
}

/// Loads a canonical image file and reports the execution through the same
/// conformance boundary the differential comparison uses, so the CLI cannot
/// report anything the contract does not fix.
fn run_image(args: &[OsString]) -> u8 {
    let Some((path, fuel)) = parse_run_arguments(args) else {
        return usage();
    };
    let bytes = match File::open(path).and_then(|file| read_bounded(file, MAX_INPUT_BYTES)) {
        Ok(bytes) => bytes,
        Err(_) => return complain(&format!("cannot read image: {}", path.to_string_lossy()), 1),
    };
    let observation = observe_image_bytes(&bytes, Vec::new(), fuel, &default_registry());
    let report = format!(
        "status: {}\nstack: {}\nframes: {}\nworld: {}\ntrap: {}\ncost: {}\nadmission: {}\n",
        observation.status.canonical(),
        observation.stack,
        observation.frames,
        render_conformance_world(observation.world.as_ref()),
        render_conformance_trap(observation.trap.as_ref()),
        render_conformance_cost(&observation.cost),
        render_conformance_admission(&observation.admission),
    );
    answer(
        &report,
        u8::from(observation.status != ConformanceStatus::Terminal),
    )
}

/// The `firth.vm-run.v2` adapter entry point: one request object on stdin,
/// one `firth.observation.v1` object on stdout. A refused request prints its
/// classified error on stderr and exits 1, so a caller can never mistake a
/// refusal for an observation.
fn vm_run_adapter(args: &[OsString]) -> u8 {
    let Some((limits, memory)) = parse_adapter_limits(args) else {
        return usage();
    };
    // Before the request is read, which counts too.
    #[cfg(feature = "std")]
    if let Some(mebibytes) = memory {
        match memory_limit::given_bytes(mebibytes) {
            Ok(bytes) if memory_limit::limit_given(bytes).is_some() => {}
            Ok(_) => return complain(memory_limit::NOT_MEASURED, 1),
            Err(message) => return complain(&message, 2),
        }
    }
    #[cfg(not(feature = "std"))]
    if memory.is_some() {
        return usage();
    }
    let input = match read_bounded(std::io::stdin().lock(), limits.max_request_bytes) {
        Ok(input) => input,
        Err(error) if error.kind() == std::io::ErrorKind::OutOfMemory => {
            // As Rust begins it when an allocation ends the process.
            return complain("memory allocation of the request failed", 1);
        }
        Err(_) => return complain("cannot read the request from stdin", 1),
    };
    match vm_run_bytes_within(&input, limits) {
        Ok(response) => answer(&format!("{response}\n"), 0),
        Err(error) => complain(&render_adapter_error(&error), 1),
    }
}

/// Each option at most once: two numbers of bytes, and the MiB of `--memory`.
fn parse_adapter_limits(args: &[OsString]) -> Option<(AdapterLimits, Option<u64>)> {
    let (mut request, mut response, mut memory) = (None, None, None);
    for pair in args.chunks(2) {
        let [flag, bytes] = pair else { return None };
        if flag == "--memory" {
            if memory.replace(bytes.to_str()?.parse().ok()?).is_some() {
                return None;
            }
            continue;
        }
        let limit = match flag.to_str()? {
            "--max-request" => &mut request,
            "--max-response" => &mut response,
            _ => return None,
        };
        if limit.replace(bytes.to_str()?.parse().ok()?).is_some() {
            return None;
        }
    }
    let default = AdapterLimits::default();
    let limits = AdapterLimits {
        max_request_bytes: request.unwrap_or(default.max_request_bytes),
        max_response_bytes: response.unwrap_or(default.max_response_bytes),
    };
    Some((limits, memory))
}

/// A fuel budget above `MAX_FUEL` is a usage error, the same bound the
/// `vm-run` adapter refuses with `invalid-request`.
fn parse_run_arguments(args: &[OsString]) -> Option<(&OsStr, u64)> {
    match args {
        [path] => Some((path, DEFAULT_FUEL)),
        [path, flag, fuel] if flag == "--fuel" => {
            let fuel: u64 = fuel.to_str()?.parse().ok()?;
            (fuel <= MAX_FUEL).then_some((path, fuel))
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::{OsString, USAGE};

    fn arguments(values: &[&str]) -> Vec<OsString> {
        values.iter().map(OsString::from).collect()
    }

    fn run(args: Vec<OsString>) -> u8 {
        super::run(&args)
    }

    #[test]
    fn smoke_is_successful() {
        assert_eq!(run(arguments(&["--smoke"])), 0);
    }

    #[test]
    fn missing_command_is_usage_error() {
        assert_eq!(run(arguments(&[])), 2);
    }

    #[test]
    fn extra_command_is_usage_error() {
        assert_eq!(run(arguments(&["--smoke", "extra"])), 2);
    }

    #[test]
    fn run_without_an_image_path_is_a_usage_error() {
        assert_eq!(run(arguments(&["run"])), 2);
    }

    #[test]
    fn run_with_an_unparseable_fuel_budget_is_a_usage_error() {
        assert_eq!(run(arguments(&["run", "image.bin", "--fuel", "lots"])), 2);
    }

    #[test]
    fn run_with_a_fuel_budget_above_the_bound_is_a_usage_error() {
        assert_eq!(
            run(arguments(&[
                "run",
                "image.bin",
                "--fuel",
                &(firth_vm::MAX_FUEL + 1).to_string()
            ])),
            2
        );
    }

    #[test]
    fn usage_names_every_supported_command() {
        assert!(USAGE.contains("--smoke"));
        assert!(USAGE.contains("run <image-path>"));
        assert!(USAGE.contains("vm-run"));
        assert!(USAGE.contains("exec <image-path>"));
        assert!(USAGE.contains("write-replacement <new-path> <old-path>"));
    }

    #[test]
    fn vm_run_takes_each_limit_once_and_nothing_else() {
        for wrong in [
            &["vm-run", "request.json"][..],
            &["vm-run", "--max-request"],
            &["vm-run", "--max-request", "-1"],
            &["vm-run", "--max-request", "1", "--max-request", "1"],
            &["vm-run", "--max-response", "many"],
        ] {
            assert_eq!(run(arguments(wrong)), 2, "{wrong:?}");
        }
    }
}
