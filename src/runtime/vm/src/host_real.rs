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
    /// What standard output and standard error are open on, where known: a
    /// file name that leads to the same place is written through them.
    streams: [Option<FileId>; 2],
}

/// Tells one file, pipe or device from another: its device and inode.
type FileId = (u64, u64);

#[cfg(unix)]
#[allow(clippy::unnecessary_wraps)]
fn file_id(metadata: &std::fs::Metadata) -> Option<FileId> {
    use std::os::unix::fs::MetadataExt;
    Some((metadata.dev(), metadata.ino()))
}

#[cfg(not(unix))]
fn file_id(_: &std::fs::Metadata) -> Option<FileId> {
    None
}

/// The stream whose descriptor `path` leads to by name. `file_id` does not tell on
/// macOS: `/dev/stdout` is a link to `/dev/fd/1`, which has the inode of the file
/// that is open there and a device of its own. Only directories are left to
/// `canonicalize`, which can give `/dev/fd/1` the name of that file.
#[cfg(target_os = "macos")]
fn descriptor_at(path: &std::path::Path) -> Option<Stream> {
    let mut path = std::path::absolute(path).ok()?;
    // As many links, one to the next, as macOS follows.
    for _ in 0..=32 {
        path = std::fs::canonicalize(path.parent()?)
            .ok()?
            .join(path.file_name()?);
        match path.to_str() {
            Some("/dev/fd/1") => return Some(Stream::Out),
            Some("/dev/fd/2") => return Some(Stream::Err),
            _ => path = path.parent()?.join(std::fs::read_link(&path).ok()?),
        }
    }
    None
}

/// The process's standard output or standard error, as itself: the handles
/// of `std::io` report success for a descriptor that cannot be written, and
/// the bytes are gone.
#[cfg(unix)]
fn standard_stream(stream: Stream) -> std::io::Result<std::fs::File> {
    use std::os::fd::AsFd;
    let descriptor = match stream {
        Stream::Out => std::io::stdout().as_fd().try_clone_to_owned(),
        Stream::Err => std::io::stderr().as_fd().try_clone_to_owned(),
    };
    descriptor.map(std::fs::File::from)
}

#[cfg(unix)]
impl RealHost<std::fs::File, std::fs::File, std::fs::File> {
    /// The process's standard streams, with the program's arguments.
    pub fn stdio(args: Vec<Vec<u8>>) -> std::io::Result<Self> {
        use std::os::fd::AsFd;
        // As in `standard_stream`: `std::io::stdin` reports the end of input
        // for a descriptor that cannot be read.
        let input = std::fs::File::from(std::io::stdin().as_fd().try_clone_to_owned()?);
        let output = standard_stream(Stream::Out)?;
        let error = standard_stream(Stream::Err)?;
        let streams = [file_id(&output.metadata()?), file_id(&error.metadata()?)];
        let mut host = Self::new(input, output, error, args);
        host.streams = streams;
        Ok(host)
    }
}

/// Off Unix, the handles of the standard library.
#[cfg(not(unix))]
#[allow(clippy::unnecessary_wraps)]
fn standard_stream(stream: Stream) -> std::io::Result<Box<dyn std::io::Write>> {
    Ok(match stream {
        Stream::Out => Box::new(std::io::stdout()),
        Stream::Err => Box::new(std::io::stderr()),
    })
}

#[cfg(not(unix))]
impl RealHost<std::io::Stdin, Box<dyn std::io::Write>, Box<dyn std::io::Write>> {
    /// The process's standard streams, with the program's arguments.
    pub fn stdio(args: Vec<Vec<u8>>) -> std::io::Result<Self> {
        Ok(Self::new(
            std::io::stdin(),
            standard_stream(Stream::Out)?,
            standard_stream(Stream::Err)?,
            args,
        ))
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
            streams: [None, None],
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

    /// The stream that is open on what `path` leads to, if either is.
    fn stream_at(&self, path: &std::path::Path) -> Option<Stream> {
        let file = file_id(&std::fs::metadata(path).ok()?)?;
        let stream = [Stream::Out, Stream::Err]
            .into_iter()
            .zip(self.streams)
            .find_map(|(stream, open)| (open == Some(file)).then_some(stream));
        #[cfg(target_os = "macos")]
        let stream = stream.or_else(|| descriptor_at(path));
        stream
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
        // A named pipe or a terminal waits for somebody, as in `read_input`.
        self.flush_output()?;
        let start = out.len();
        match std::fs::File::open(path).and_then(|file| append_file(file, out)) {
            Ok(()) => Ok(true),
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
        self.flush_output()?;
        // Putting a new file where a stream's file was would lose what the
        // program has written to the stream and what it writes after this.
        // Past the buffer, so that bytes reported as not written stay so.
        let written = match self.stream_at(path) {
            Some(Stream::Out) => self.output.get_mut().write_all(contents),
            Some(Stream::Err) => self.error.write_all(contents),
            None => replace_file_again(path, &mut |file| std::io::Write::write_all(file, contents)),
        };
        match written {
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

/// Appends the rest of `file` to `out`: room for the size it says it has at once,
/// and its bytes in pieces, each counted before it is written (`reserve`).
fn append_file(mut file: std::fs::File, out: &mut Vec<u8>) -> std::io::Result<()> {
    let full = || std::io::Error::from(std::io::ErrorKind::OutOfMemory);
    let size = file.metadata().map_or(0, |metadata| metadata.len());
    reserve(out, usize::try_from(size).unwrap_or(usize::MAX)).map_err(|_| full())?;
    let mut piece = [0; STREAM_BUFFER_BYTES];
    loop {
        match std::io::Read::read(&mut file, &mut piece) {
            Ok(0) => return Ok(()),
            Ok(read) => append_bytes(out, &piece[..read]).map_err(|_| full())?,
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => {}
            Err(error) => return Err(error),
        }
    }
}

/// The longest file name, in bytes, that Linux takes; macOS takes fewer.
#[cfg(unix)]
const MAX_FILE_NAME: usize = 4095;

/// The path a file name stands for: its bytes on Unix, and elsewhere its
/// UTF-8 text. `None` for a name no file can have. One that is too long is
/// refused here, since the standard library copies a name before the system sees
/// it, and that copy ends the process where there is no memory for it.
fn file_path(name: &[u8]) -> Option<&std::path::Path> {
    if !valid_file_name(name) {
        return None;
    }
    #[cfg(unix)]
    if name.len() > MAX_FILE_NAME {
        return None;
    }
    #[cfg(unix)]
    let name = <std::ffi::OsStr as std::os::unix::ffi::OsStrExt>::from_bytes(name);
    #[cfg(not(unix))]
    let name = core::str::from_utf8(name).ok()?;
    Some(std::path::Path::new(name))
}

/// Writes the new contents, from the start each time it is called.
type Fill<'a> = &'a mut dyn FnMut(&mut std::fs::File) -> std::io::Result<()>;

/// `replace_file`, and again, a few times, when another process changed the old
/// file meanwhile, so that the later write wins.
fn replace_file_again(path: &std::path::Path, fill: Fill) -> std::io::Result<()> {
    let mut attempts = 10;
    loop {
        attempts -= 1;
        match replace_file(path, fill) {
            Err(error) if error.kind() == std::io::ErrorKind::WouldBlock && attempts > 0 => {}
            result => return result,
        }
    }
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
fn replace_file(path: &std::path::Path, fill: Fill) -> std::io::Result<()> {
    // `Path` drops a final `/` or `/.`, but such a name is a directory's.
    let bytes = path.as_os_str().as_encoded_bytes();
    if bytes.ends_with(b"/") || bytes.ends_with(b"/.") {
        return Err(std::io::ErrorKind::IsADirectory.into());
    }
    let resolved;
    let (target, old) = match std::fs::symlink_metadata(path) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => (path, None),
        Err(error) => return Err(error),
        Ok(_) => {
            // Refuses a directory, a link that leads nowhere and a file
            // without write permission; nothing is truncated.
            let mut file = std::fs::OpenOptions::new()
                .write(true)
                .open(path)
                .map_err(|error| gone(path, error))?;
            let metadata = file.metadata()?;
            if !metadata.is_file() {
                return fill(&mut file);
            }
            resolved = std::fs::canonicalize(path).map_err(|error| gone(path, error))?;
            (resolved.as_path(), Some(metadata))
        }
    };
    write_and_rename(target, old.as_ref(), fill)
}

/// The error of a call on a file that was there: that it has changed, if nothing
/// has the name now. A link that leads nowhere still has it.
fn gone(path: &std::path::Path, error: std::io::Error) -> std::io::Error {
    let kind = |error: &std::io::Error| error.kind() == std::io::ErrorKind::NotFound;
    if kind(&error) && std::fs::symlink_metadata(path).is_err_and(|error| kind(&error)) {
        return std::io::ErrorKind::WouldBlock.into();
    }
    error
}

/// Gives `target` the contents that `fill` writes, and the permissions of the
/// file it replaces, less what would let others do more than before
/// (`replaced`), by way of a temporary file, which is gone afterwards whatever
/// happened.
fn write_and_rename(
    target: &std::path::Path,
    old: Option<&std::fs::Metadata>,
    fill: Fill,
) -> std::io::Result<()> {
    let directory = match target.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent,
        Some(_) => std::path::Path::new("."),
        None => return Err(std::io::ErrorKind::IsADirectory.into()),
    };
    let (mut file, temporary) = temporary_file(directory, old.is_some())?;
    #[cfg(unix)]
    let maker = std::os::unix::fs::MetadataExt::uid(&file.metadata()?);
    // The contents come first. Whoever could open the file before them would
    // read all that is written after the old file was closed to them. Who can
    // open it at which moment is written down in `replaced`.
    let written = fill(&mut file)
        .and_then(|()| old.map_or(Ok(()), |old| keep_mode(&file, target, old)))
        .and_then(|()| {
            #[cfg(test)]
            BEFORE_LAST_LOOK.with_borrow_mut(|happens| happens());
            old.map_or(Ok(()), |old| unchanged(target, old))
        })
        .and_then(|()| match old {
            Some(_) => std::fs::rename(&temporary, target),
            None => rename_new(&temporary, target),
        });
    if written.is_err() {
        // In a directory with the sticky bit only its owner may remove it.
        #[cfg(unix)]
        replaced::take_back(&file, maker);
        // The write has failed already; a leftover changes no named file.
        let _ = std::fs::remove_file(&temporary);
    }
    written
}

/// Gives the new file at `from` the name `to`, or says that it has changed if
/// something has that name by now: it may let in fewer than the new file does.
fn rename_new(from: &std::path::Path, to: &std::path::Path) -> std::io::Result<()> {
    #[cfg(target_os = "linux")]
    if replaced::rename_new(from, to)? {
        return Ok(());
    }
    look_and_rename(from, to)
}

/// `rename_new` in two steps: what gets the name between them is replaced.
fn look_and_rename(from: &std::path::Path, to: &std::path::Path) -> std::io::Result<()> {
    match std::fs::symlink_metadata(to) {
        Ok(_) => Err(std::io::ErrorKind::WouldBlock.into()),
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error),
        Err(_) => std::fs::rename(from, to),
    }
}

#[cfg(test)]
std::thread_local! {
    /// What a test lets happen between the permissions and the last look.
    static BEFORE_LAST_LOOK: core::cell::RefCell<alloc::boxed::Box<dyn FnMut()>> =
        core::cell::RefCell::new(alloc::boxed::Box::new(|| {}));
}

/// Gives a new file the permissions of the one at `target` that it replaces.
#[cfg(unix)]
fn keep_mode(
    file: &std::fs::File,
    target: &std::path::Path,
    old: &std::fs::Metadata,
) -> std::io::Result<()> {
    replaced::keep_permissions(file, target, old, true).map(|_| ())
}

#[cfg(not(unix))]
fn keep_mode(
    file: &std::fs::File,
    _target: &std::path::Path,
    old: &std::fs::Metadata,
) -> std::io::Result<()> {
    file.set_permissions(old.permissions())
}

/// Refuses to replace a file that has changed since `old` was seen: its owner
/// may have taken a permission away that the new file still gives.
fn unchanged(target: &std::path::Path, old: &std::fs::Metadata) -> std::io::Result<()> {
    #[cfg(unix)]
    return replaced::check_unchanged(target, old);
    #[cfg(not(unix))]
    {
        let _ = (target, old);
        Ok(())
    }
}

/// A new file in `directory` under a name nothing had. One that is to replace
/// a file is its owner's alone from the start, until `keep_mode`: whoever opened
/// it before could read all that is written later.
fn temporary_file(
    directory: &std::path::Path,
    replaces: bool,
) -> std::io::Result<(std::fs::File, std::path::PathBuf)> {
    let process = std::process::id();
    let mut attempt = 0_u32;
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    if replaces {
        std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    }
    #[cfg(not(unix))]
    let _ = replaces;
    loop {
        let path = directory.join(alloc::format!(".firth-{process}-{attempt}.tmp"));
        match options.open(&path) {
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists && attempt < 1000 => {
                attempt += 1;
            }
            Err(error) => return Err(error),
            Ok(file) => return Ok((file, path)),
        }
    }
}
