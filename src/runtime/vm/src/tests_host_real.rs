// The real host over streams the test supplies and files in a directory of
// its own. `tests/exec.rs` runs it as a process.

use std::cell::RefCell;
use std::rc::Rc;

/// One read of the input: some bytes, none (the end, as the system reports
/// it) or an error.
enum Read1 {
    Bytes(&'static [u8]),
    End,
    Fails(std::io::ErrorKind),
}

struct Script {
    reads: std::collections::VecDeque<Read1>,
    log: Rc<RefCell<Vec<String>>>,
}

impl std::io::Read for Script {
    fn read(&mut self, buffer: &mut [u8]) -> std::io::Result<usize> {
        self.log.borrow_mut().push(String::from("read"));
        match self.reads.pop_front() {
            Some(Read1::Bytes(bytes)) => {
                buffer[..bytes.len()].copy_from_slice(bytes);
                Ok(bytes.len())
            }
            Some(Read1::End) | None => Ok(0),
            Some(Read1::Fails(kind)) => Err(kind.into()),
        }
    }
}

/// An output that logs what reaches it under its name, or fails.
struct Sink {
    name: &'static str,
    fails: Option<std::io::ErrorKind>,
    log: Rc<RefCell<Vec<String>>>,
}

impl std::io::Write for Sink {
    fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
        if let Some(kind) = self.fails {
            return Err(kind.into());
        }
        self.log.borrow_mut().push(alloc::format!(
            "{} {}",
            self.name,
            String::from_utf8_lossy(bytes)
        ));
        Ok(bytes.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

type TestHost = RealHost<Script, Sink, Sink>;

fn real_host(
    reads: Vec<Read1>,
    out: Option<std::io::ErrorKind>,
    err: Option<std::io::ErrorKind>,
) -> (TestHost, Rc<RefCell<Vec<String>>>) {
    let log = Rc::new(RefCell::new(Vec::new()));
    let sink = |name, fails| Sink {
        name,
        fails,
        log: Rc::clone(&log),
    };
    let host = RealHost::new(
        Script {
            reads: reads.into(),
            log: Rc::clone(&log),
        },
        sink("out", out),
        sink("err", err),
        vec![b"-l".to_vec()],
    );
    (host, log)
}

fn next_line(host: &mut impl Host) -> Result<(Vec<u8>, bool), HostError> {
    let mut line = Vec::new();
    let ok = host.read_line(&mut line)?;
    Ok((line, ok))
}

#[test]
fn the_real_host_joins_reads_into_lines_and_remembers_the_end() {
    // A line over two reads, one of them interrupted; then a last line with
    // no newline, ended by the system's end of input. A terminal would give
    // `late` after that if it were asked again.
    let (mut host, _) = real_host(
        vec![
            Read1::Bytes(b"a"),
            Read1::Fails(std::io::ErrorKind::Interrupted),
            Read1::Bytes(b"b\r\nc"),
            Read1::End,
            Read1::Bytes(b"late\n"),
        ],
        None,
        None,
    );
    assert_eq!(next_line(&mut host), Ok((b"ab\r\n".to_vec(), true)));
    assert_eq!(next_line(&mut host), Ok((b"c".to_vec(), true)));
    assert_eq!(next_line(&mut host), Ok((Vec::new(), false)));
    let mut rest = Vec::new();
    assert_eq!(host.read_all(&mut rest), Ok(()));
    assert!(rest.is_empty());
}

#[test]
fn the_real_host_reads_the_same_lines_as_the_scripted_one() {
    let bytes = b"one\n\n\xfftwo\r\nthree";
    let mut scripted = ScriptedHost::new(input(bytes));
    let (mut real, _) = real_host(vec![Read1::Bytes(bytes)], None, None);
    for _ in 0..6 {
        assert_eq!(next_line(&mut real), next_line(&mut scripted));
    }
}

#[test]
fn a_failed_read_is_a_host_error_and_not_the_end() {
    let (mut host, _) = real_host(
        vec![Read1::Fails(std::io::ErrorKind::PermissionDenied)],
        None,
        None,
    );
    assert_eq!(next_line(&mut host), Err(HostError::Io));
    assert!(host.failure().is_some());
}

/// Standard output is buffered. Its bytes go out before the host waits for
/// input and before anything goes to standard error, so a reader sees the
/// order the program wrote.
#[test]
fn output_goes_out_before_a_wait_for_input_and_before_an_error_message() {
    let (mut host, log) = real_host(vec![Read1::Bytes(b"x\ny\n")], None, None);
    host.write(Stream::Out, b"a").expect("write");
    host.write(Stream::Out, b"b").expect("write");
    assert!(log.borrow().is_empty(), "buffered");
    next_line(&mut host).expect("a line");
    host.write(Stream::Out, b"c").expect("write");
    // The second line is in the buffer already: nothing to wait for.
    next_line(&mut host).expect("a line");
    host.write(Stream::Err, b"d").expect("write");
    host.write(Stream::Out, b"e").expect("write");
    host.finish().expect("finish");
    assert_eq!(
        *log.borrow(),
        ["out ab", "read", "out c", "err d", "out e"].map(String::from)
    );
}

#[test]
fn a_closed_output_is_told_apart_from_a_failed_one() {
    use std::io::ErrorKind::{BrokenPipe, PermissionDenied};
    for (stream, kind, expected) in [
        (Stream::Out, BrokenPipe, HostError::OutputClosed),
        (Stream::Out, PermissionDenied, HostError::Io),
        (Stream::Err, BrokenPipe, HostError::Io),
        (Stream::Err, PermissionDenied, HostError::Io),
    ] {
        let (mut host, _) = real_host(vec![], Some(kind), Some(kind));
        if stream == Stream::Err {
            assert_eq!(host.write(stream, b"x"), Err(expected));
        } else {
            // The buffer takes the bytes, so the loss shows at the end.
            assert_eq!(host.write(stream, b"x"), Ok(()));
            assert_eq!(host.finish(), Err(expected));
        }
    }
}

/// A directory of its own for one test, removed when the test ends.
struct TestDirectory(std::path::PathBuf);

impl TestDirectory {
    fn new(name: &str) -> Self {
        let path = std::env::temp_dir().join(alloc::format!(
            "firth-vm-host-{}-{name}",
            std::process::id()
        ));
        std::fs::create_dir_all(&path).expect("test directory");
        Self(path)
    }

    fn name(&self, file: &str) -> Vec<u8> {
        self.0.join(file).into_os_string().into_encoded_bytes()
    }

    fn entries(&self) -> Vec<String> {
        let mut entries: Vec<_> = std::fs::read_dir(&self.0)
            .expect("test directory")
            .map(|entry| {
                entry
                    .expect("entry")
                    .file_name()
                    .into_string()
                    .expect("UTF-8")
            })
            .collect();
        entries.sort();
        entries
    }
}

impl Drop for TestDirectory {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn whole_file(host: &mut impl Host, name: &[u8]) -> Result<(Vec<u8>, bool), HostError> {
    let mut contents = Vec::new();
    let ok = host.read_file(name, &mut contents)?;
    Ok((contents, ok))
}

#[test]
fn the_real_host_writes_whole_files_and_reads_them_back() {
    let directory = TestDirectory::new("files");
    let (mut host, _) = real_host(vec![], None, None);
    let file = directory.name("f");
    assert_eq!(whole_file(&mut host, &file), Ok((Vec::new(), false)));
    assert_eq!(host.write_file(&file, b"long contents"), Ok(true));
    assert_eq!(host.write_file(&file, b"\xff\n"), Ok(true));
    assert_eq!(whole_file(&mut host, &file), Ok((b"\xff\n".to_vec(), true)));
    // Names no file can have, a directory, and a name in no directory.
    for name in [
        Vec::new(),
        directory.name("f\0"),
        directory.name(""),
        directory.name("."),
        directory.name(".."),
        directory.name("new/"),
        directory.name("none/f"),
        directory.name("f/g"),
        b"/".to_vec(),
    ] {
        let shown = String::from_utf8_lossy(&name).into_owned();
        assert_eq!(host.write_file(&name, b"x"), Ok(false), "{shown}");
        assert_eq!(
            whole_file(&mut host, &name),
            Ok((Vec::new(), false)),
            "{shown}"
        );
    }
    // Nothing else was made, and no temporary file is left.
    assert_eq!(directory.entries(), ["f"]);
}

/// The rename is the last step that can fail. Here it does, since the target
/// is a directory, and the temporary file goes too.
#[test]
fn a_failed_replacement_leaves_no_temporary_file() {
    let directory = TestDirectory::new("failed");
    let target = directory.0.join("target");
    std::fs::create_dir(&target).expect("directory");
    assert!(
        write_and_rename(&target, None, &mut |file| std::io::Write::write_all(
            file, b"x"
        ))
        .is_err()
    );
    assert_eq!(directory.entries(), ["target"]);
}

#[cfg(unix)]
#[test]
fn replacing_a_file_keeps_its_mode_and_the_links_to_it() {
    use std::os::unix::fs::{PermissionsExt, symlink};
    let directory = TestDirectory::new("links");
    let (mut host, _) = real_host(vec![], None, None);
    let path = |name: &str| directory.0.join(name);
    std::fs::write(path("script"), "old").expect("file");
    std::fs::set_permissions(path("script"), std::fs::Permissions::from_mode(0o750)).expect("mode");
    symlink("script", path("link")).expect("link");
    symlink("nowhere", path("dangling")).expect("link");
    assert_eq!(host.write_file(&directory.name("link"), b"new"), Ok(true));
    assert_eq!(std::fs::read(path("script")).expect("file"), b"new");
    assert!(
        std::fs::symlink_metadata(path("link"))
            .expect("link")
            .is_symlink()
    );
    let mode = std::fs::metadata(path("script"))
        .expect("file")
        .permissions();
    assert_eq!(mode.mode() & 0o777, 0o750);
    assert_eq!(
        host.write_file(&directory.name("dangling"), b"x"),
        Ok(false)
    );
    assert_eq!(directory.entries(), ["dangling", "link", "script"]);
    // Something that is not a file is written to, not replaced by one. (Not
    // tried on `/dev/null`, which a defect here would destroy.)
    let made = std::process::Command::new("mkfifo")
        .arg(path("pipe"))
        .status();
    assert!(made.expect("mkfifo starts").success());
    // Open for writing too, so that neither end waits for the other. A reader that
    // waited in `open` was once left there on macOS when the writer had come and gone.
    let mut pipe = std::fs::File::options()
        .read(true)
        .write(true)
        .open(path("pipe"))
        .expect("pipe");
    assert_eq!(host.write_file(&directory.name("pipe"), b"x"), Ok(true));
    let mut read = [0; 1];
    std::io::Read::read_exact(&mut pipe, &mut read).expect("pipe");
    assert_eq!(&read, b"x");
    assert!(!std::fs::metadata(path("pipe")).expect("pipe").is_file());
}

/// The temporary file has a name that can be guessed, so one that replaces a
/// private file must never have been open to others. A new file is made as any
/// other is.
#[cfg(unix)]
#[test]
fn a_replacement_is_private_from_the_start_and_a_new_file_is_not() {
    use std::os::unix::fs::PermissionsExt;
    let directory = TestDirectory::new("private");
    let mode = |file: &std::fs::File| {
        let metadata = file.metadata().expect("file");
        metadata.permissions().mode() & 0o7777
    };
    let usual = mode(&std::fs::File::create(directory.0.join("usual")).expect("file"));
    // Under a umask of 077 the two are alike and this test shows nothing.
    let (replacement, _) = temporary_file(&directory.0, true).expect("temporary file");
    assert_eq!(mode(&replacement), 0o600);
    let (new, _) = temporary_file(&directory.0, false).expect("temporary file");
    assert_eq!(mode(&new), usual);

    let (mut host, _) = real_host(vec![], None, None);
    assert_eq!(host.write_file(&directory.name("new"), b"x"), Ok(true));
    let new = std::fs::File::open(directory.0.join("new")).expect("file");
    assert_eq!(mode(&new), usual);
}

/// The set-user-ID and set-group-ID bits stay on a file that was the writer's.
/// Root can write another user's file: it stays theirs, without the bits,
/// since they did not write what it now holds.
#[cfg(unix)]
#[test]
fn a_replaced_file_keeps_its_owner_and_lends_nobody_new_rights() {
    use std::os::unix::fs::{MetadataExt, PermissionsExt, chown};
    let directory = TestDirectory::new("set-id");
    let (mut host, _) = real_host(vec![], None, None);
    let path = directory.0.join("f");
    std::fs::write(&path, "old").expect("file");
    let own = std::fs::metadata(&path).expect("file");
    let mut cases = vec![(own.uid(), own.gid(), 0o6755)];
    if own.uid() == 0 {
        cases.extend([(1234, own.gid(), 0o755), (0, 4321, 0o755)]);
    }
    for (user, group, mode) in cases {
        chown(&path, Some(user), Some(group)).expect("chown");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o6755)).expect("mode");
        assert_eq!(host.write_file(&directory.name("f"), b"new"), Ok(true));
        let new = std::fs::metadata(&path).expect("file");
        assert_eq!((new.uid(), new.gid()), (user, group));
        assert_eq!(new.mode() & 0o7777, mode);
    }
}

/// Something that happens to a file while it is replaced. Each leaves another
/// time of the last change of state, also where the clock behind it is coarse,
/// or no file.
#[cfg(unix)]
fn change(what: &str, old: &std::path::Path) {
    use std::os::unix::fs::{MetadataExt, PermissionsExt};
    let set = |path: &std::path::Path, mode| {
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).expect("mode");
    };
    let changed = || {
        let state = std::fs::metadata(old).expect("file");
        (state.ctime(), state.ctime_nsec())
    };
    match what {
        "made private" => set(old, 0o600),
        "made private and shared again" => {
            let before = changed();
            while changed() == before {
                set(old, 0o600);
                set(old, 0o640);
            }
        }
        "deleted" => std::fs::remove_file(old).expect("file"),
        _ => {
            let other = old.with_file_name("other");
            std::fs::write(&other, "other").expect("file");
            set(&other, 0o640);
            std::fs::rename(&other, old).expect("rename");
        }
    }
}

/// The new file is its owner's alone until it has its contents: they can be
/// long, and what the old file allowed at the start can be taken away since.
/// Then it gets the permissions the old file has if nothing has changed, and
/// takes the name if nothing has changed after that either.
#[cfg(unix)]
#[test]
fn a_file_that_changes_while_it_is_replaced_is_left_as_it_is() {
    use std::os::unix::fs::PermissionsExt;
    let directory = TestDirectory::new("changes");
    let old = directory.0.join("old");
    let mode = |file: &std::fs::File| {
        let metadata = file.metadata().expect("file");
        metadata.permissions().mode() & 0o7777
    };
    let changes = [
        ("made private", Some("old")),
        ("made private and shared again", Some("old")),
        ("deleted", None),
        ("replaced", Some("other")),
    ];
    for (what, left) in changes {
        for while_written in [true, false] {
            let _ = std::fs::remove_file(&old);
            std::fs::write(&old, "old").expect("file");
            std::fs::set_permissions(&old, std::fs::Permissions::from_mode(0o640)).expect("mode");
            let was = std::fs::metadata(&old).expect("file");
            if !while_written {
                let old = old.clone();
                BEFORE_LAST_LOOK.set(alloc::boxed::Box::new(move || change(what, &old)));
            }
            let mut modes = Vec::new();
            let written = write_and_rename(&old, Some(&was), &mut |file| {
                modes.push(mode(file));
                if while_written {
                    change(what, &old);
                }
                std::io::Write::write_all(file, b"new")?;
                modes.push(mode(file));
                Ok(())
            });
            BEFORE_LAST_LOOK.set(alloc::boxed::Box::new(|| {}));
            assert_eq!(
                written.expect_err("the old file changed").kind(),
                std::io::ErrorKind::WouldBlock,
                "{what} {while_written}"
            );
            assert_eq!(modes, [0o600, 0o600]);
            let found = std::fs::read_to_string(&old).ok();
            assert_eq!(found.as_deref(), left);
            let names: &[&str] = if left.is_some() { &["old"] } else { &[] };
            assert_eq!(directory.entries(), names, "{what} {while_written}");
        }
    }
}

/// A write that finds the old file changed starts again, with the permissions
/// the file has then, or makes a new one if it is gone, and does not go on for
/// ever.
#[cfg(unix)]
#[test]
fn a_write_starts_again_when_the_old_file_changes() {
    use std::os::unix::fs::PermissionsExt;
    let directory = TestDirectory::new("again");
    let old = directory.0.join("old");
    let set = |mode| {
        std::fs::set_permissions(&old, std::fs::Permissions::from_mode(mode)).expect("mode");
    };
    std::fs::write(&old, "old").expect("file");
    set(0o644);
    let mut attempts = 0;
    let written = replace_file_again(&old, &mut |file| {
        attempts += 1;
        if attempts < 3 {
            set(0o604 - attempts);
        }
        std::io::Write::write_all(file, b"new")
    });
    assert!(written.is_ok());
    assert_eq!(attempts, 3);
    let mode = std::fs::metadata(&old).expect("file").permissions().mode();
    assert_eq!(mode & 0o7777, 0o602);
    assert_eq!(std::fs::read(&old).expect("file"), b"new");

    let mut mode = 0;
    let written = replace_file_again(&old, &mut |_| {
        mode += 1;
        set(0o600 + mode);
        Ok(())
    });
    assert_eq!(
        written.expect_err("it changed each time").kind(),
        std::io::ErrorKind::WouldBlock
    );
    assert_eq!(std::fs::read(&old).expect("file"), b"new");

    let mut attempts = 0;
    let written = replace_file_again(&old, &mut |file| {
        attempts += 1;
        if attempts == 1 {
            change("deleted", &old);
        }
        std::io::Write::write_all(file, b"newer")
    });
    assert!(written.is_ok());
    assert_eq!(attempts, 2);
    assert_eq!(std::fs::read(&old).expect("file"), b"newer");
    assert_eq!(directory.entries(), ["old"]);
}

/// Only a name that nothing has says that a file has gone.
#[cfg(unix)]
#[test]
fn a_link_that_leads_nowhere_is_not_a_file_that_has_gone() {
    let directory = TestDirectory::new("gone");
    let (link, name) = (directory.0.join("link"), directory.0.join("none"));
    std::os::unix::fs::symlink(&name, &link).expect("link");
    let not_found = || std::io::Error::from(std::io::ErrorKind::NotFound);
    let refused = || std::io::Error::from(std::io::ErrorKind::PermissionDenied);
    assert_eq!(
        gone(&link, not_found()).kind(),
        std::io::ErrorKind::NotFound
    );
    assert_eq!(
        gone(&name, not_found()).kind(),
        std::io::ErrorKind::WouldBlock
    );
    assert_eq!(
        gone(&name, refused()).kind(),
        std::io::ErrorKind::PermissionDenied
    );
}

/// A file that comes to a name that had none, or comes back to it, is another
/// old file: it is not replaced by one that lets in more.
#[cfg(unix)]
#[test]
fn a_file_that_appears_during_a_write_keeps_its_permissions() {
    use std::os::unix::fs::PermissionsExt;
    let directory = TestDirectory::new("appears");
    let path = directory.0.join("f");
    let private = || {
        std::fs::write(&path, "private").expect("file");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).expect("mode");
    };
    for deleted in [false, true] {
        let _ = std::fs::remove_file(&path);
        if deleted {
            private();
        }
        let mut attempts = 0;
        let written = replace_file_again(&path, &mut |file| {
            attempts += 1;
            match (deleted, attempts) {
                (true, 1) => change("deleted", &path),
                (true, 2) | (false, 1) => private(),
                _ => {}
            }
            std::io::Write::write_all(file, b"new")
        });
        assert!(written.is_ok());
        assert_eq!(attempts, if deleted { 3 } else { 2 });
        let mode = std::fs::metadata(&path).expect("file").permissions().mode();
        assert_eq!(mode & 0o7777, 0o600);
        assert_eq!(std::fs::read(&path).expect("file"), b"new");
        assert_eq!(directory.entries(), ["f"]);
    }
}

/// Both ways to put a new file at a name, since a file system may lack the first.
#[test]
fn a_new_file_never_takes_the_name_of_another() {
    let directory = TestDirectory::new("rename-new");
    let (from, to) = (directory.0.join("from"), directory.0.join("to"));
    for rename in [rename_new, look_and_rename] {
        std::fs::write(&from, "new").expect("file");
        rename(&from, &to).expect("nothing has the name");
        std::fs::write(&from, "newer").expect("file");
        assert_eq!(
            rename(&from, &to).expect_err("a file has the name").kind(),
            std::io::ErrorKind::WouldBlock
        );
        assert_eq!(std::fs::read(&to).expect("file"), b"new");
        assert_eq!(std::fs::read(&from).expect("file"), b"newer");
        std::fs::remove_file(&to).expect("file");
    }
}
