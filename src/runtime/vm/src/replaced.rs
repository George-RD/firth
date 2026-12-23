//! The group, the owner, the access control list and the mode of a file that
//! replaces another, for `io.write-file` and for `firth-vm write-replacement`.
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
use std::string::String;

/// Gives `new` the group and the owner of the file at `old`, where this process
/// may, and then its access control list, or none if it has none, and its mode.
/// Where one of these cannot be done, `new` gets less, so that nobody gains.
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
    // A directory can give its new files its own group, whose members the old
    // file did not let in. What could not be kept is seen in the metadata.
    let made = new.metadata()?;
    if made.gid() != was.gid() {
        let _ = fchown(new, None, Some(was.gid()));
    }
    // Whether the owner can be kept decides the mode. But only a file's owner
    // is sure to be allowed to change its list and its mode, so here the
    // file comes back at once, and goes to the old owner at the end.
    let other_owner = made.uid() != was.uid();
    if other_owner {
        let _ = fchown(new, Some(was.uid()), None);
    }
    let now = new.metadata()?;
    let (same_owner, same_group) = (was.uid() == now.uid(), was.gid() == now.gid());
    if now.uid() != made.uid() {
        fchown(new, Some(made.uid()), None)?;
    }

    let list = lists::of(old);
    check_unchanged(old, was)?;
    // Until the mode is set, no list on the new file lets anybody in: the mode
    // 600 made its mask empty. A list that is given brings its own mask, and
    // is given only when the file has the group and will have the owner that
    // go with it.
    let refused = match list {
        Ok(None) if lists::remove(new).is_ok() => None,
        Ok(None) => Some("an access control list from its directory could not be removed"),
        Ok(Some(_)) if !(same_owner && same_group) => {
            Some("it has an access control list, and its owner or group could not be kept")
        }
        Ok(Some(list)) if lists::give(new, &list).is_ok() => None,
        Ok(Some(_)) => Some("its access control list could not be kept"),
        Err(_) => Some("its access control list could not be read"),
    };
    let before = was.mode() & 0o7777;
    let mut mode = if refused.is_some() {
        before & 0o700
    } else {
        replacement_mode(before, same_owner, same_group)
    };
    if set_ids && !other_owner && made.gid() == was.gid() && refused.is_none() {
        mode |= before & 0o6000;
    }
    // Where there is a list, the group's bits of the old mode are its mask, so
    // this leaves the mask as it is.
    new.set_permissions(Permissions::from_mode(mode))?;
    if other_owner && same_owner {
        fchown(new, Some(was.uid()), None)?;
    }
    Ok((mode != before).then(|| {
        let why = if let Some(why) = refused {
            why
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

/// The mode of a file that replaces one of mode `old`, so that nobody but its
/// owner can do more with it. Under another group, or another owner, whoever
/// had the rights of the one now has those of everybody, or the reverse, so
/// each gets only what both had.
fn replacement_mode(old: u32, same_owner: bool, same_group: bool) -> u32 {
    let (owner, mut group, mut other) = (old >> 6 & 7, old >> 3 & 7, old & 7);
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

/// POSIX access control lists, as Linux keeps them.
#[cfg(target_os = "linux")]
mod lists {
    use rustix::fs::{XattrFlags, fgetxattr, fremovexattr, fsetxattr, lgetxattr};
    use rustix::io::{Errno, Result};
    use std::fs::File;
    use std::path::Path;
    use std::vec::Vec;

    const NAME: &str = "system.posix_acl_access";
    /// The most bytes Linux keeps under one name (`XATTR_SIZE_MAX`).
    const LONGEST: usize = 65536;

    /// `None` where there is no list, or the file system has no lists.
    fn found<T>(answer: Result<T>) -> Result<Option<T>> {
        match answer {
            Ok(found) => Ok(Some(found)),
            Err(Errno::NODATA | Errno::OPNOTSUPP) => Ok(None),
            Err(error) => Err(error),
        }
    }

    /// The list of the file at `path`, which is not followed if it is a link.
    pub fn of(path: &Path) -> Result<Option<Vec<u8>>> {
        let mut list = std::vec![0; LONGEST];
        let length = found(lgetxattr(path, NAME, list.as_mut_slice()))?;
        Ok(length.map(|length| {
            list.truncate(length);
            list
        }))
    }

    pub fn give(file: &File, list: &[u8]) -> Result<()> {
        fsetxattr(file, NAME, list, XattrFlags::empty())
    }

    pub fn remove(file: &File) -> Result<()> {
        // An empty buffer asks for the length alone.
        let nowhere: &mut [u8] = &mut [];
        match found(fgetxattr(file, NAME, nowhere))? {
            Some(_) => fremovexattr(file, NAME),
            None => Ok(()),
        }
    }
}

/// Elsewhere lists are neither read nor kept: `src/runtime/vm/target-spec.md`,
/// Host interface, says what that means.
#[cfg(not(target_os = "linux"))]
mod lists {
    use std::fs::File;
    use std::io::Result;
    use std::path::Path;

    pub fn of(_path: &Path) -> Result<Option<std::vec::Vec<u8>>> {
        Ok(None)
    }

    pub fn give(_file: &File, _list: &[u8]) -> Result<()> {
        Err(std::io::ErrorKind::Unsupported.into())
    }

    pub fn remove(_file: &File) -> Result<()> {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::replacement_mode;

    #[test]
    fn a_replacement_keeps_the_mode() {
        for mode in [0o600, 0o444, 0o640, 0o644, 0o755, 0o604] {
            assert_eq!(replacement_mode(mode, true, true), mode);
        }
        // No set-user-ID, set-group-ID or sticky bit.
        assert_eq!(replacement_mode(0o7755, true, true), 0o755);
    }

    #[test]
    fn a_replacement_never_gives_more_than_the_old_file() {
        for (old, same_owner, same_group, new) in [
            (0o640, true, false, 0o600),
            (0o604, true, false, 0o600),
            (0o664, true, false, 0o644),
            (0o640, false, true, 0o640),
            (0o466, false, true, 0o444),
            (0o644, false, false, 0o644),
        ] {
            assert_eq!(
                replacement_mode(old, same_owner, same_group),
                new,
                "{old:o}"
            );
        }
    }
}
