//! `firth-vm write-replacement`: makes the file that `firth build` then puts
//! in place of a built program.
//!
//! The file is new, and everything is done through the descriptor that made
//! it, so nothing put at its name meanwhile is written to, waited for or
//! changed. It lets nobody but its owner do more than the file it is to replace
//! did when it was last looked at, just before the end.

use std::ffi::OsString;
use std::fs::{File, Metadata, OpenOptions, Permissions};
use std::io::{Error, Result};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt, fchown};
use std::path::Path;
use std::process::{Command, Stdio};

use crate::{complain, usage};

/// `write-replacement <new path> <old path>`, with the bytes on standard
/// input. It neither renames nor removes a file. When it succeeds and the new
/// file has not all the permissions of the old one, one line on standard error
/// says why.
pub fn write_replacement(args: &[OsString]) -> u8 {
    let [new, old] = args else {
        return usage();
    };
    match replacement(Path::new(new), Path::new(old)) {
        Ok(None) => 0,
        Ok(Some(note)) => complain(&note, 0),
        Err(error) => complain(
            &format!(
                "cannot make the new file {}: {error}",
                new.to_string_lossy()
            ),
            1,
        ),
    }
}

fn replacement(new: &Path, old: &Path) -> Result<Option<String>> {
    // Exclusive: a file, link, pipe or device at this name is an error, and is
    // not opened. The mode bounds what a default access control list of the
    // directory gives, so until the end the file is its owner's alone.
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(new)?;
    std::io::copy(&mut std::io::stdin().lock(), &mut file)?;

    // The old file is only looked at: opening it would wait if a pipe had
    // taken its place.
    let was = std::fs::symlink_metadata(old)?;
    if !was.is_file() {
        return Err(Error::other("what it is to replace is not a file"));
    }
    keep_group_and_owner(&file, &was)?;
    let now = file.metadata()?;
    let (same_owner, same_group) = (was.uid() == now.uid(), was.gid() == now.gid());
    // What only the owner may do needs no look at a list.
    let plain = was.mode() & 0o077 == 0
        || (shows_no_list(old, Stdio::null())
            && shows_no_list(Path::new("/dev/stdin"), file.try_clone()?.into()));
    if !same_state(&was, &std::fs::symlink_metadata(old)?) {
        return Err(Error::other("what it is to replace has changed"));
    }
    let mode = replacement_mode(was.mode(), same_owner, same_group, plain);
    file.set_permissions(Permissions::from_mode(mode))?;
    let before = was.mode() & 0o7777;
    Ok((mode != before).then(|| {
        let why = if !plain {
            "there is an access control list, or `ls` is not GNU's and cannot say"
        } else if mode == before & 0o777 {
            "its set-user-ID, set-group-ID or sticky bit is not kept"
        } else if same_group {
            "its owner could not be kept"
        } else {
            "its group could not be kept"
        };
        format!(
            "its permissions are {mode:03o} and were {before:03o}, so that nobody gains any: {why}"
        )
    }))
}

/// Whether two looks saw one file in one state. The time of the last change of
/// state tells a changed access control list, and another file that has got the
/// number of the old one.
fn same_state(first: &Metadata, second: &Metadata) -> bool {
    let state = |file: &Metadata| {
        (
            (file.dev(), file.ino()),
            (file.mode(), file.uid(), file.gid()),
            (file.ctime(), file.ctime_nsec()),
        )
    };
    state(first) == state(second)
}

/// Gives the new file the group and the owner of the old one, where this
/// process may: a directory can give its new files its own group, whose
/// members the old file did not let in. What could not be kept is seen in the
/// file's metadata afterwards.
fn keep_group_and_owner(file: &File, was: &Metadata) -> Result<()> {
    let now = file.metadata()?;
    if now.gid() != was.gid() {
        let _ = fchown(file, None, Some(was.gid()));
    }
    if now.uid() != was.uid() {
        let _ = fchown(file, Some(was.uid()), None);
    }
    Ok(())
}

/// The mode of a file that replaces one of mode `old`, so that nobody but its
/// owner can do more with it.
///
/// With an access control list on either file (`plain` is false) the group's
/// bits do not say what the group may do: they bound every user and group
/// the list names. The file is then its owner's alone, since the standard
/// library can neither read nor remove a list. Under another group, or another
/// owner, whoever had the rights of the one now has those of everybody, or the
/// reverse, so each gets only what both had.
fn replacement_mode(old: u32, same_owner: bool, same_group: bool, plain: bool) -> u32 {
    let (owner, mut group, mut other) = (old >> 6 & 7, old >> 3 & 7, old & 7);
    if !plain {
        return (owner & 6) << 6;
    }
    if !same_group {
        group &= other;
        other = group;
    }
    if !same_owner {
        group &= owner;
        other &= owner;
    }
    owner << 6 | group << 3 | other
}

/// Whether a file is known to have no access control list. Only a tool can
/// tell without `unsafe` code or another crate: GNU `ls` puts a `+` after the
/// permissions of a file that has one. Others may not, so theirs is no answer.
/// The new file is asked about as `/dev/stdin`, by its descriptor, not its name.
fn shows_no_list(path: &Path, input: Stdio) -> bool {
    let ask = |command: &mut Command| {
        command
            .stderr(Stdio::null())
            .output()
            .ok()
            .filter(|output| output.status.success())
            .map(|output| output.stdout)
    };
    let follow = if path == Path::new("/dev/stdin") {
        "-ldnL"
    } else {
        "-ldn"
    };
    ask(Command::new("ls").arg("--version").stdin(Stdio::null()))
        .is_some_and(|said| said.starts_with(b"ls (GNU coreutils)"))
        && ask(Command::new("ls")
            .args([follow, "--"])
            .arg(path)
            .stdin(input))
        .is_some_and(|line| {
            line.first() == Some(&b'-') && matches!(line.get(10), Some(b' ' | b'.'))
        })
}

#[cfg(test)]
mod tests {
    use super::replacement_mode;

    #[test]
    fn a_replacement_keeps_the_permissions_of_a_plain_file() {
        for mode in [0o600, 0o444, 0o640, 0o644, 0o755, 0o604] {
            assert_eq!(replacement_mode(0o100_000 | mode, true, true, true), mode);
        }
        // No set-user-ID, set-group-ID or sticky bit.
        assert_eq!(replacement_mode(0o107_755, true, true, true), 0o755);
    }

    #[test]
    fn a_replacement_never_gives_more_than_the_old_file() {
        for (old, same_owner, same_group, plain, new) in [
            (0o644, true, true, false, 0o600),
            (0o444, true, true, false, 0o400),
            (0o755, true, true, false, 0o600),
            (0o640, true, false, true, 0o600),
            (0o604, true, false, true, 0o600),
            (0o664, true, false, true, 0o644),
            (0o640, false, true, true, 0o640),
            (0o466, false, true, true, 0o444),
            (0o644, false, false, true, 0o644),
        ] {
            assert_eq!(
                replacement_mode(old, same_owner, same_group, plain),
                new,
                "{old:o}"
            );
        }
    }
}
