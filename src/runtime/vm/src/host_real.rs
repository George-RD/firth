// The operating system as a host. Agreement with the reference is claimed
// only for `ScriptedHost`: links, devices, other processes and full disks
// have no counterpart in `Firth.World`, and what this host does about them
// is stated in `target-spec.md`, "Host interface".

/// The size of the buffers on standard input and standard output.
const STREAM_BUFFER_BYTES: usize = 64 * 1024;

/// A host over three byte streams, a list of arguments and the file system.
/// `RealHost::stdio` is the process's own; tests put other streams in.
pub struct RealHost<I, O: std::io::Write, E> {
    input: std::io::BufReader<I>,
    /// Set the first time the system reports the end of input. Nothing is
    /// read after that, so a terminal is not asked again after Ctrl-D.
    ended: bool,
    output: std::io::BufWriter<O>,
    error: E,
    args: Vec<Vec<u8>>,
    failure: Option<std::io::Error>,
}

impl
    RealHost<
        std::io::StdinLock<'static>,
        std::io::StdoutLock<'static>,
        std::io::StderrLock<'static>,
    >
{
    /// The process's standard streams, with the program's arguments.
    pub fn stdio(args: Vec<Vec<u8>>) -> Self {
        Self::new(
            std::io::stdin().lock(),
            std::io::stdout().lock(),
            std::io::stderr().lock(),
            args,
        )
    }
}

impl<I: std::io::Read, O: std::io::Write, E: std::io::Write> RealHost<I, O, E> {
    pub fn new(input: I, output: O, error: E, args: Vec<Vec<u8>>) -> Self {
        Self {
            input: std::io::BufReader::with_capacity(STREAM_BUFFER_BYTES, input),
            ended: false,
            output: std::io::BufWriter::with_capacity(STREAM_BUFFER_BYTES, output),
            error,
            args,
            failure: None,
        }
    }

    /// The system's own account of the last `HostError`, for a message.
    pub fn failure(&self) -> Option<&std::io::Error> {
        self.failure.as_ref()
    }

    /// Keeps the system's error and classifies it.
    fn fail(&mut self, stream: Option<Stream>, error: std::io::Error) -> HostError {
        let kind = match error.kind() {
            std::io::ErrorKind::OutOfMemory => HostError::Allocation,
            std::io::ErrorKind::BrokenPipe if stream == Some(Stream::Out) => {
                HostError::OutputClosed
            }
            _ => HostError::Io,
        };
        self.failure = Some(error);
        kind
    }

    fn flush_output(&mut self) -> Result<(), HostError> {
        std::io::Write::flush(&mut self.output).map_err(|error| self.fail(Some(Stream::Out), error))
    }

    /// Appends input to `out` up to the end of input or, for a line, up to
    /// and including the next `\n`. Memory is reserved before it is used:
    /// `BufRead::read_until` would abort the process instead.
    fn read_input(&mut self, line: bool, out: &mut Vec<u8>) -> Result<(), HostError> {
        use std::io::BufRead;
        while !self.ended {
            // About to wait for whoever writes standard input. They may be
            // waiting for what the program has written, and the program has
            // no other way to hand it over.
            if self.input.buffer().is_empty() {
                self.flush_output()?;
            }
            let available = match self.input.fill_buf() {
                Ok(available) => available,
                Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(error) => return Err(self.fail(None, error)),
            };
            if available.is_empty() {
                self.ended = true;
                break;
            }
            let newline = if line {
                available.iter().position(|byte| *byte == b'\n')
            } else {
                None
            };
            let taken = newline.map_or(available.len(), |newline| newline + 1);
            append_bytes(out, &available[..taken])?;
            self.input.consume(taken);
            if newline.is_some() {
                break;
            }
        }
        Ok(())
    }
}

impl<I: std::io::Read, O: std::io::Write, E: std::io::Write> Host for RealHost<I, O, E> {
    fn read_line(&mut self, out: &mut Vec<u8>) -> Result<bool, HostError> {
        let start = out.len();
        self.read_input(true, out)?;
        Ok(out.len() != start)
    }

    fn read_all(&mut self, out: &mut Vec<u8>) -> Result<(), HostError> {
        self.read_input(false, out)
    }

    fn write(&mut self, stream: Stream, bytes: &[u8]) -> Result<(), HostError> {
        use std::io::Write;
        match stream {
            Stream::Out => self
                .output
                .write_all(bytes)
                .map_err(|error| self.fail(Some(stream), error)),
            Stream::Err => {
                // Where both streams go to one place, the bytes keep the
                // order the program wrote them in.
                self.flush_output()?;
                self.error
                    .write_all(bytes)
                    .and_then(|()| self.error.flush())
                    .map_err(|error| self.fail(Some(stream), error))
            }
        }
    }

    fn arg_count(&self) -> u64 {
        self.args.len() as u64
    }

    fn arg(&self, index: u64) -> Option<&[u8]> {
        let index = usize::try_from(index).ok()?;
        self.args.get(index).map(Vec::as_slice)
    }

    fn read_file(&mut self, name: &[u8], out: &mut Vec<u8>) -> Result<bool, HostError> {
        let Some(path) = file_path(name) else {
            return Ok(false);
        };
        let start = out.len();
        match std::fs::File::open(path)
            .and_then(|mut file| std::io::Read::read_to_end(&mut file, out))
        {
            Ok(_) => Ok(true),
            Err(error) if error.kind() == std::io::ErrorKind::OutOfMemory => {
                Err(self.fail(None, error))
            }
            Err(_) => {
                out.truncate(start);
                Ok(false)
            }
        }
    }

    fn write_file(&mut self, name: &[u8], contents: &[u8]) -> Result<bool, HostError> {
        let Some(path) = file_path(name) else {
            return Ok(false);
        };
        match replace_file(path, contents) {
            Ok(()) => Ok(true),
            Err(error) if error.kind() == std::io::ErrorKind::OutOfMemory => {
                Err(self.fail(None, error))
            }
            Err(_) => Ok(false),
        }
    }

    fn finish(&mut self) -> Result<(), HostError> {
        self.flush_output()
    }
}

/// The path a file name stands for: its bytes on Unix, and elsewhere its
/// UTF-8 text. `None` for a name no file can have.
fn file_path(name: &[u8]) -> Option<&std::path::Path> {
    if !valid_file_name(name) {
        return None;
    }
    #[cfg(unix)]
    let name = <std::ffi::OsStr as std::os::unix::ffi::OsStrExt>::from_bytes(name);
    #[cfg(not(unix))]
    let name = core::str::from_utf8(name).ok()?;
    Some(std::path::Path::new(name))
}

/// Replaces the contents of the file at `path`, or creates it.
///
/// The new contents go to a temporary file in the same directory, which then
/// takes the name, so a failure at any point leaves the old contents and no
/// reader sees half of the new ones. Three cases need care. A link is
/// followed, and the file it leads to is replaced, not the link. A file the
/// program may not write is refused, although a rename would get past its
/// permissions. Something that is not a file (a terminal, `/dev/null`, a
/// named pipe) is written to directly, since a rename would put a file in its
/// place.
fn replace_file(path: &std::path::Path, contents: &[u8]) -> std::io::Result<()> {
    use std::io::Write;
    // `Path` drops a final `/` or `/.`, but such a name is a directory's.
    let bytes = path.as_os_str().as_encoded_bytes();
    if bytes.ends_with(b"/") || bytes.ends_with(b"/.") {
        return Err(std::io::ErrorKind::IsADirectory.into());
    }
    let resolved;
    let (target, permissions) = match std::fs::symlink_metadata(path) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => (path, None),
        Err(error) => return Err(error),
        Ok(_) => {
            // Refuses a directory, a link that leads nowhere and a file
            // without write permission; nothing is truncated.
            let mut file = std::fs::OpenOptions::new().write(true).open(path)?;
            let metadata = file.metadata()?;
            if !metadata.is_file() {
                return file.write_all(contents);
            }
            resolved = std::fs::canonicalize(path)?;
            (resolved.as_path(), Some(metadata.permissions()))
        }
    };
    write_and_rename(target, permissions, contents)
}

/// Gives `target` these contents and this mode by way of a temporary file,
/// which is gone afterwards whatever happened.
fn write_and_rename(
    target: &std::path::Path,
    permissions: Option<std::fs::Permissions>,
    contents: &[u8],
) -> std::io::Result<()> {
    use std::io::Write;
    let directory = match target.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent,
        Some(_) => std::path::Path::new("."),
        None => return Err(std::io::ErrorKind::IsADirectory.into()),
    };
    let (mut file, temporary) = temporary_file(directory)?;
    let written = permissions
        .map_or(Ok(()), |permissions| file.set_permissions(permissions))
        .and_then(|()| file.write_all(contents))
        .and_then(|()| std::fs::rename(&temporary, target));
    if written.is_err() {
        // The write has failed already; a leftover changes no named file.
        let _ = std::fs::remove_file(&temporary);
    }
    written
}

/// A new file in `directory` under a name nothing had.
fn temporary_file(
    directory: &std::path::Path,
) -> std::io::Result<(std::fs::File, std::path::PathBuf)> {
    let process = std::process::id();
    let mut attempt = 0_u32;
    loop {
        let path = directory.join(alloc::format!(".firth-{process}-{attempt}.tmp"));
        match std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&path)
        {
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists && attempt < 1000 => {
                attempt += 1;
            }
            Err(error) => return Err(error),
            Ok(file) => return Ok((file, path)),
        }
    }
}
