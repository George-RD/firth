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
use std::vec::Vec;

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
    let known_group = !unknown(was.gid(), "/proc/sys/kernel/overflowgid");
    if known_group && made.gid() != was.gid() {
        let _ = fchown(new, None, Some(was.gid()));
    }
    // Whether the owner can be kept decides the mode. But only a file's owner
    // is sure to be allowed to change its list and its mode, so here the
    // file comes back at once, and goes to the old owner at the end.
    let known_owner = !unknown(was.uid(), "/proc/sys/kernel/overflowuid");
    let other_owner = made.uid() != was.uid();
    if known_owner && other_owner {
        let _ = fchown(new, Some(was.uid()), None);
    }
    let now = new.metadata()?;
    let same_owner = known_owner && was.uid() == now.uid();
    let same_group = known_group && was.gid() == now.gid();
    if now.uid() != made.uid() {
        fchown(new, Some(made.uid()), None)?;
    }

    let list = lists::of(old);
    check_unchanged(old, was)?;
    let refused = keep_list(list, same_owner && same_group, |list| lists::set(new, list));
    let before = was.mode() & 0o7777;
    let mut mode = replacement_mode(before, same_owner, same_group, refused.is_none());
    let kept_from_the_start = same_owner && same_group && !other_owner && made.gid() == was.gid();
    if set_ids && kept_from_the_start && refused.is_none() {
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

/// Gives a new file the list of the old one, by `set`, or removes its own if the
/// old one has none. `owned` says that the new file has the group and will have
/// the owner that go with the list. Says why, if this is not done.
///
/// Until the mode is set, no list on the new file lets anybody in: the mode 600
/// made its mask empty. A list that is given brings its own mask.
fn keep_list<E>(
    list: core::result::Result<Option<Vec<u8>>, E>,
    owned: bool,
    set: impl FnOnce(Option<&[u8]>) -> core::result::Result<(), E>,
) -> Option<&'static str> {
    match list {
        Err(_) => Some("its access control list could not be read"),
        Ok(Some(_)) if !owned => {
            Some("it has an access control list, and its owner or group could not be kept")
        }
        Ok(Some(list)) => set(Some(&list))
            .err()
            .map(|_| "its access control list could not be kept"),
        Ok(None) => set(None)
            .err()
            .map(|_| "an access control list from its directory could not be removed"),
    }
}

/// Whether the system shows this id for owners or groups it cannot name, such
/// as those outside a container's user namespace. A file that is given to it
/// goes to whoever has the id here, so it counts as one that cannot be kept,
/// also where it is a real one. `setting` is where Linux keeps it.
fn unknown(id: u32, setting: &str) -> bool {
    let shown = std::fs::read_to_string(setting).ok();
    cfg!(target_os = "linux")
        && id
            == shown
                .and_then(|shown| shown.trim().parse().ok())
                .unwrap_or(65534)
}

/// An error, of kind `WouldBlock`, unless the file at `path` is the one `was`
/// describes, in the same state.
pub fn check_unchanged(path: &Path, was: &Metadata) -> Result<()> {
    match std::fs::symlink_metadata(path) {
        Ok(now) if same_state(was, &now) => Ok(()),
        Err(error) if error.kind() != ErrorKind::NotFound => Err(error),
        Ok(_) | Err(_) => Err(changed()),
    }
}

/// The error that says that the old file is not what it was.
fn changed() -> Error {
    Error::new(ErrorKind::WouldBlock, "what it is to replace has changed")
}

/// Gives the file back to who made it, if it has another owner now.
pub fn take_back(file: &File, maker: u32) {
    if file.metadata().is_ok_and(|now| now.uid() != maker) {
        let _ = fchown(file, Some(maker), None);
    }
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
/// owner can do more with it. If the lists are not as they should be (`listed` is
/// false) the file is its owner's alone. Under another group, or another owner, whoever
/// had the rights of the one now has those of everybody, or the reverse, so
/// each gets only what both had.
fn replacement_mode(old: u32, same_owner: bool, same_group: bool, listed: bool) -> u32 {
    let (owner, mut group, mut other) = (old >> 6 & 7, old >> 3 & 7, old & 7);
    if !listed {
        return owner << 6;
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

    /// Gives the file this list, or none.
    pub fn set(file: &File, list: Option<&[u8]>) -> Result<()> {
        if let Some(list) = list {
            return fsetxattr(file, NAME, list, XattrFlags::empty());
        }
        // An empty buffer asks for the length alone.
        let nowhere: &mut [u8] = &mut [];
        match found(fgetxattr(file, NAME, nowhere))? {
            Some(_) => fremovexattr(file, NAME),
            None => Ok(()),
        }
    }

    #[cfg(test)]
    mod tests {
        use super::{Errno, found};

        #[test]
        fn only_two_answers_say_that_there_is_no_list() {
            assert_eq!(found(Ok(28)), Ok(Some(28)));
            for none in [Errno::NODATA, Errno::OPNOTSUPP] {
                assert_eq!(found::<usize>(Err(none)), Ok(None));
            }
            for error in [Errno::IO, Errno::NOSYS, Errno::PERM, Errno::RANGE] {
                assert_eq!(found::<usize>(Err(error)), Err(error));
            }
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

    pub fn set(_file: &File, _list: Option<&[u8]>) -> Result<()> {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::{check_unchanged, keep_list, keep_permissions, replacement_mode, unknown};
    use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
    use std::vec;

    #[test]
    fn a_replacement_keeps_the_mode() {
        for mode in [0o600, 0o444, 0o640, 0o644, 0o755, 0o604] {
            assert_eq!(replacement_mode(mode, true, true, true), mode);
        }
        // No set-user-ID, set-group-ID or sticky bit.
        assert_eq!(replacement_mode(0o7755, true, true, true), 0o755);
    }

    #[test]
    fn a_replacement_never_gives_more_than_the_old_file() {
        for (old, same_owner, same_group, listed, new) in [
            (0o640, true, false, true, 0o600),
            (0o604, true, false, true, 0o600),
            (0o664, true, false, true, 0o644),
            (0o640, false, true, true, 0o640),
            (0o466, false, true, true, 0o444),
            (0o644, false, false, true, 0o644),
            (0o644, true, true, false, 0o600),
            (0o4755, true, true, false, 0o700),
            (0o477, false, false, false, 0o400),
        ] {
            assert_eq!(
                replacement_mode(old, same_owner, same_group, listed),
                new,
                "{old:o}"
            );
        }
    }
    /// Whatever goes wrong with a list is said, and leaves the file to its owner.
    #[test]
    fn a_list_that_is_not_as_it_should_be_is_no_success() {
        let list = || Ok(Some(vec![2, 0, 0, 0]));
        assert_eq!(keep_list::<()>(Ok(None), true, |_| Ok(())), None);
        assert_eq!(keep_list::<()>(list(), true, |_| Ok(())), None);
        let mut given = None;
        let kept = keep_list::<()>(list(), true, |list| {
            given = list.map(<[u8]>::to_vec);
            Ok(())
        });
        assert_eq!((kept, given), (None, Some(vec![2, 0, 0, 0])));
        let untouched = |_: Option<&[u8]>| -> Result<(), ()> { panic!("no list is set") };
        assert_eq!(
            keep_list(Err(()), true, untouched),
            Some("its access control list could not be read")
        );
        assert_eq!(
            keep_list(list(), false, untouched),
            Some("it has an access control list, and its owner or group could not be kept")
        );
        assert_eq!(
            keep_list(list(), true, |_| Err(())),
            Some("its access control list could not be kept")
        );
        assert_eq!(
            keep_list(Ok(None), true, |_| Err(())),
            Some("an access control list from its directory could not be removed")
        );
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn the_id_for_whom_the_system_cannot_name_is_not_kept() {
        let setting = "/proc/sys/kernel/overflowgid";
        let shown = std::fs::read_to_string(setting).expect("the setting");
        let shown: u32 = shown.trim().parse().expect("a number");
        assert!(unknown(shown, setting));
        assert!(!unknown(shown - 1, setting));
        assert!(unknown(65534, "/proc/sys/kernel/no such setting"));
    }

    /// `write-replacement` has no other look at the old file after this one.
    #[test]
    fn a_file_that_has_changed_gives_the_new_one_nothing() {
        let directory =
            std::env::temp_dir().join(std::format!("firth-vm-replaced-{}", std::process::id()));
        std::fs::create_dir_all(&directory).expect("test directory");
        let (old, new) = (directory.join("old"), directory.join("new"));
        std::fs::write(&old, "old").expect("file");
        let shared = std::fs::Permissions::from_mode(0o644);
        std::fs::set_permissions(&old, shared).expect("mode");
        let was = std::fs::symlink_metadata(&old).expect("file");
        let made = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&new)
            .expect("file");
        let private = std::fs::Permissions::from_mode(0o600);
        std::fs::set_permissions(&old, private).expect("mode");
        let refused = keep_permissions(&made, &old, &was, true);
        let mode = made.metadata().expect("file").permissions().mode();
        std::fs::remove_file(&old).expect("file");
        let gone = check_unchanged(&old, &was);
        std::fs::remove_dir_all(&directory).expect("test directory");
        let kind = |error: std::io::Error| error.kind();
        assert_eq!(refused.map_err(kind), Err(std::io::ErrorKind::WouldBlock));
        assert_eq!(mode & 0o7777, 0o600);
        assert_eq!(gone.map_err(kind), Err(std::io::ErrorKind::WouldBlock));
    }
}
