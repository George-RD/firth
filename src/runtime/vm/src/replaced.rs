//! The group, the owner and the mode of a file that replaces another, for
//! `io.write-file` and for `firth-vm write-replacement`.
//!
//! Whoever makes the new file makes it with mode 600, by an exclusive open.
//! Everything here is done through that descriptor. Nobody but the file's
//! owner can then do more with it than the old file let them when it was last
//! looked at.

use std::format;
use std::fs::{File, Metadata, Permissions};
use std::io::{Error, ErrorKind, Result};
use std::os::unix::fs::{MetadataExt, PermissionsExt, fchown};
use std::path::Path;
use std::process::{Command, Stdio};
use std::string::String;
use std::sync::OnceLock;

/// Gives `new` the group and the owner of the file at `old`, where this process
/// may, and then its mode, less what would let others do more than before.
/// `was` is what the caller saw at `old`. The set-user-ID and set-group-ID bits
/// go, unless `set_ids` says to keep them and the new file had the old one's
/// owner and group from the start.
///
/// Says why, if the mode is not the old one. An error of kind `WouldBlock`
/// says that the old file has changed since `was`.
pub fn keep_permissions(
    new: &File,
    old: &Path,
    was: &Metadata,
    set_ids: bool,
) -> Result<Option<String>> {
    let made = new.metadata()?;
    let set_ids = set_ids && (was.uid(), was.gid()) == (made.uid(), made.gid());
    keep_group_and_owner(new, was)?;
    let now = new.metadata()?;
    let (same_owner, same_group) = (was.uid() == now.uid(), was.gid() == now.gid());
    // What only the owner may do needs no look at a list.
    let plain = was.mode() & 0o077 == 0 || show_no_list(old, new)?;
    check_unchanged(old, was)?;
    let mut mode = replacement_mode(was.mode(), same_owner, same_group, plain);
    if set_ids && plain {
        mode |= was.mode() & 0o6000;
    }
    new.set_permissions(Permissions::from_mode(mode))?;
    let before = was.mode() & 0o7777;
    Ok((mode != before).then(|| {
        let why = if !plain {
            "there is an access control list, or `ls` is not GNU's and cannot say"
        } else if mode & 0o777 == before & 0o777 {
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

/// An error, of kind `WouldBlock`, unless the file at `path` is the one `was`
/// describes, in the same state.
pub fn check_unchanged(path: &Path, was: &Metadata) -> Result<()> {
    if same_state(was, &std::fs::symlink_metadata(path)?) {
        return Ok(());
    }
    Err(Error::new(
        ErrorKind::WouldBlock,
        "what it is to replace has changed",
    ))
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

/// Whether both files are known to have no access control list. Only a tool
/// can tell without `unsafe` code or another crate: GNU `ls` puts a `+` after
/// the permissions of a file that has one. Others may not, so theirs is no
/// answer. The new file is asked about as `/dev/stdin`, by its descriptor, not
/// its name.
fn show_no_list(old: &Path, new: &File) -> Result<bool> {
    static GNU: OnceLock<bool> = OnceLock::new();
    let ask = |command: &mut Command| {
        command
            .stderr(Stdio::null())
            .output()
            .ok()
            .filter(|output| output.status.success())
            .map(|output| output.stdout)
    };
    let gnu = GNU.get_or_init(|| {
        ask(Command::new("ls").arg("--version").stdin(Stdio::null()))
            .is_some_and(|said| said.starts_with(b"ls (GNU coreutils)"))
    });
    if !gnu {
        return Ok(false);
    }
    // One line for each, in this order (`-U`), whatever the names hold (`-b`).
    let shown = ask(Command::new("ls")
        .args(["-ldnLUb", "--"])
        .arg(old)
        .arg("/dev/stdin")
        .stdin(new.try_clone()?));
    Ok(shown.is_some_and(|lines| {
        let mut lines = lines.split_inclusive(|byte| *byte == b'\n');
        let mut plain = || {
            lines.next().is_some_and(|line| {
                line.first() == Some(&b'-') && matches!(line.get(10), Some(b' ' | b'.'))
            })
        };
        plain() && plain() && lines.next().is_none()
    }))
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
